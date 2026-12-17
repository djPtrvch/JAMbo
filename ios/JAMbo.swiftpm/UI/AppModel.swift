import Foundation
import Observation

/// Что выбрано в строке дорожек: дорожка, канал микшера MIX или мастер MST.
enum Channel: Equatable {
    case track
    case mix
    case master
}

/// Состояние интерфейса и проекта. Аудио меняется только через события (AudioCore.events) и снимки паттернов.
final class AppModel: Observable {
    private let observationRegistrar = ObservationRegistrar()

    nonisolated func access<Member>(keyPath: KeyPath<AppModel, Member>) {
        observationRegistrar.access(self, keyPath: keyPath)
    }

    // Для ранее синтезированных свойств наблюдается путь к свойству, а записывается путь к хранилищу.
    private func setTracked<Member>(
        _ storage: ReferenceWritableKeyPath<AppModel, Member>,
        _ keyPath: KeyPath<AppModel, Member>,
        _ value: Member,
        notify: Bool
    ) {
        if notify {
            observationRegistrar.willSet(self, keyPath: keyPath)
            self[keyPath: storage] = value
            observationRegistrar.didSet(self, keyPath: keyPath)
        } else {
            self[keyPath: storage] = value
        }
    }

    // Простые свойства из AppModelObserved.swift читают и записывают значение по пути к хранилищу.
    func put<T>(_ slot: ReferenceWritableKeyPath<AppModel, T>, _ value: T, _ notify: Bool) {
        if notify {
            observationRegistrar.willSet(self, keyPath: slot)
            self[keyPath: slot] = value
            observationRegistrar.didSet(self, keyPath: slot)
        } else {
            self[keyPath: slot] = value
        }
    }

    let audio = AudioHost()
    /// Ход игры из колбэка (позиции шагов, мигание) — отдельно, чтобы не перерисовывать всё.
    let live = LiveState()
    private var _project: Project = Project() {
        didSet { projectChanged() }
    }
    private(set) var project: Project {
        get { access(keyPath: \.project); return _project }
        set { setTracked(\._project, \.project, newValue, notify: _project != newValue) }
        _modify {
            access(keyPath: \.project)
            observationRegistrar.willSet(self, keyPath: \.project)
            defer { observationRegistrar.didSet(self, keyPath: \.project) }
            yield &_project
        }
    }
    /// Проекты на диске; текущий проект (куда сохраняет SAVE, что сохранено); автосохранение — не раньше этого
    /// времени (0 — изменений нет), запись на диск — в своей очереди.
    let projects = ProjectStore(dir: ProjectStore.appDir())
    var _session: ProjectSession = ProjectSession(id: "", name: "")
    var autosaveDue: Double = 0
    let saveQueue = DispatchQueue(label: "jambo.save", qos: .utility)
    /// Открытая вкладка SETTINGS (не в настройках: при запуске — первая, RECORD).
    var _settingsTab: SettingsTab = .record
    /// Список проектов в меню PROJECTS (перечитывается при открытии меню и после действий).
    var _projectList: [ProjectInfo] = []
    /// Огибающие сэмплов SOURCE для иконки GRANULAR (по ключу сэмпла; ключ — по содержимому, правка — новый ключ).
    var grainPeakCache: [String: [Double]] = [:]
    /// Стерео ли дорожка на метрах (trackStereo; по индексу дорожки) — до следующей правки проекта.
    var stereoCache: [Int: Bool] = [:]
    /// TRIM, NORMALIZE, MONO: какая часть прежнего сэмпла (доли длины) стала копией — редактор переводит на неё
    /// масштаб и место (SampleEditor, смена ключа); nil — смена сэмпла не правкой.
    var editorRemap: (Double, Double)? = nil
    /// Держат флажок нарезки: последняя клавиша (маркер, нота, время) — второй тап той же клавиши снимает ноту.
    var flagKeyTap: (idx: Int, note: Int, t: Double) = (-1, -1, 0)
    /// Запись библиотеки после правки нарезки или варпинга уже назначена (одна на секунду, не на каждое движение).
    var marksSaveDue: Bool = false
    private var _selectedTrack: Int = 0 {
        didSet { updateGrainSeconds() }
    }
    private(set) var selectedTrack: Int {
        get { access(keyPath: \.selectedTrack); return _selectedTrack }
        set { setTracked(\._selectedTrack, \.selectedTrack, newValue, notify: _selectedTrack != newValue) }
        _modify {
            access(keyPath: \.selectedTrack)
            observationRegistrar.willSet(self, keyPath: \.selectedTrack)
            defer { observationRegistrar.didSet(self, keyPath: \.selectedTrack) }
            yield &_selectedTrack
        }
    }
    private var _channel: Channel = .track
    private(set) var channel: Channel {
        get { access(keyPath: \._channel); return _channel }
        set { put(\._channel, newValue, observedChanged(_channel, newValue)) }
    }
    var _viewPage: Int = 0
    private var lastTrackPage: [Int: (slot: Int, page: Int)] = [:]
    /// Секвенсор показывает все играющие страницы (если открытая среди них); удержание миниатюры — одну.
    var _spanView: Bool = true
    private var _playing: Bool = false
    private(set) var playing: Bool {
        get { access(keyPath: \._playing); return _playing }
        set {
            put(\._playing, newValue, observedChanged(_playing, newValue))
            if inBackground { syncBackgroundAudio() }
        }
    }
    /// Приложение в фоне (звук держится, только пока идёт игра).
    var inBackground = false
    private var _metronome: Bool = false
    private(set) var metronome: Bool {
        get { access(keyPath: \._metronome); return _metronome }
        set { put(\._metronome, newValue, observedChanged(_metronome, newValue)) }
    }
    /// Зажатые шаги (индекс p·16 + s) — белый контур; с ними ручки ставят p-lock.
    var _heldSteps: Set<Int> = []
    /// Зажатые шаги, на которых уже что-то сделали (p-lock) — триг на отпускании не переключается.
    var usedSteps: Set<Int> = []
    /// Зажата SHIFT.
    var _shiftHeld: Bool = false
    /// Зажата FX: ручки — общие эффекты; MOD — LFO1–3 и ENV дорожки; из двух — нажатая последней.
    var _fxHeld: Bool = false
    var _modHeld: Bool = false
    var _lastPage: GridPage = .fx
    /// Зажатые LFO1–3 (1–3) и ENV (4); нажатая последней.
    var _heldSources: Set<Int> = []
    var _lastSource: Int = 1
    /// Ручки, которые сейчас держит палец (обводка кнопок назначенных источников).
    var _knobFingers: Set<Int> = []
    /// Картинка FX в окне сэмпла: колонка (0–3) ручки FX, тронутой последней; поворот ручки FX с MIDI — показ на 0,5 с.
    var _fxPicCol: Int = 0
    var _fxMidiShow: Bool = false
    var fxMidiTask: LaterTask? = nil
    /// MORPH: режим включён; кнопка зажата; на удержании нажали UNDO (отпускание не переключает режим).
    var _morph: Bool = false
    var _morphHeld: Bool = false
    var _morphUsed: Bool = false
    /// SHIFT + MORPH держат — все дорожки (отпустили — MORPH выключается).
    var _morphAllHeld: Bool = false
    /// SHIFT отпустили раньше MORPH: дальше — выбранная дорожка, отпускание MORPH выключает режим (18.11).
    var morphOffOnRelease: Bool = false
    /// Плавный возврат после выключения MORPH (SETTINGS → MORPH → RETURN; nil — нет).
    var morphGlide: MorphGlide? = nil
    /// KEY VELOCITY (S12): толчки iPad (акселерометр).
    let tapSensor = TapSensor()
    /// MIDI (S13): CoreMIDI, устройства.
    let midi = MidiHost()
    let midiLearn = MidiLearnState()
    var midiRun = MidiRuntime()
    /// MIDI OUT дорожек (свой поток; создаётся с первым выходом — AppModelTrackMidi).
    var midiOutPump: MidiOutPump? = nil
    /// Сэмплы, ноту которых уже определяли (AppModelRoots).
    var rootTried: Set<String> = []
    /// Последний тап по LFO1–3 / ENV (двойной тап — снять назначение с удерживаемой ручки).
    var lastSourceTap: (source: Int, at: Date)? = nil
    /// Открытое меню страницы (двойной тап по миниатюре).
    var _pageMenu: PageMenuState? = nil
    /// Скопированные страницы (copy в меню страницы).
    var pageClipboard: [[Step]]? = nil
    /// Октава клавиатуры у каждой дорожки своя (по умолчанию у всех одна — со второй: C2; не в проекте) — нота трига,
    /// пока нот не выбрали; от неё же — ноты маркеров нарезки дорожки.
    /// Октава клавиатуры выбранной дорожки.
    /// Не выше topOctave: при смене ноты, гаммы, CHORD или числа октав — сама опускается.
    var octave: Int { return min(track.keyOctave, topOctave) }
    /// Настройки приложения (клавиатура, запись) — в UserDefaults, общие для проектов.
    private var _settings: AppSettings = AppModel.loadSettings()
    private(set) var settings: AppSettings {
        get { access(keyPath: \.settings); return _settings }
        set { setTracked(\._settings, \.settings, newValue, notify: _settings != newValue) }
        _modify {
            access(keyPath: \.settings)
            observationRegistrar.willSet(self, keyPath: \.settings)
            defer { observationRegistrar.didSet(self, keyPath: \.settings) }
            yield &_settings
        }
    }
    /// REC: ноты клавиатуры пишутся в секвенсор, пока идёт игра.
    var _recOn: Bool = false
    /// AUTO в аранжировщике: окно автоматизации; REC + PLAY + AUTO при игре по таймлайну — запись ручек в кривые.
    var _arrAuto: Bool = false
    /// Кнопка записи аранжировки под STEPS сетки: пока играет сетка, запуски клипов пишутся на таймлайн блоками.
    var _arrRecArm: Bool = false
    /// Докуда при игре можно прокрутить таймлайн (шаги; 0 — не играет): плейхед за концом аранжировки (arrViewEnd).
    var _arrPlayEnd: Int = 0
    /// Конец таймлайна для прокрутки: аранжировка или место плейхеда при игре.
    var arrViewEnd: Int { return max(project.arrangeEnd, arrPlayEnd) }
    /// ARRANGE зажата (с тапом REC — запись аранжировки; отпустили без REC — обычный тап).
    var arrBlockDragging: Bool = false
    var arrangeHeld: Bool = false
    var arrangeHoldUsed: Bool = false
    /// Игра по таймлайну (PLAY в окне аранжировщика): сетка и аранжировщик разделены — клипы в сетке не запускаются.
    var _arrPlay: Bool = false
    /// Карандаш под измерителем аранжировщика (решение пользователя): рисование кривой в окне AUTO пальцем.
    var _arrDraw: Bool = false
    /// Ручка, кривая которой открыта в окне AUTO (id параметра).
    var _arrAutoId: String = ""
    /// Запись ручек в аранжировку (S15f3): кусок на ручку (ключ — дорожка·ArrAutoTarget.count + цель), кривые под рукой,
    /// отложенный конец куска (энкодер MIDI — без касания).
    var autoTakes: [Int: AutoTake] = [:]
    var autoHeld: Set<Int> = []
    /// Ручка под пальцем → её кривая (снять удержание и при смене режима до отпускания).
    var autoSlotKeys: [Int: Int] = [:]
    var autoFlush: DispatchWorkItem? = nil
    /// У каждой дорожки свои режим аккордов, прогрессия и выбранные ноты (не в проекте).
    var _chordMode: [Bool] = [Bool](repeating: false, count: Params.maxTracks)
    /// Тип аккорда клавиш в режиме CHORD (Scales.chordKinds: Triad, 7th, 9th, sus2, sus4, add9) — у каждой дорожки
    /// свой; живёт до закрытия приложения (в проекте не хранится).
    var _chordKind: [Int] = [Int](repeating: 0, count: Params.maxTracks)
    /// Тип случайной партии, выбранный в окне CHORD (MelodyRhythm.partNames; −1 — определяется сам) — у каждой
    /// дорожки свой, действует при SETTINGS → RANDOM → SHOW PART TYPE; в проекте не хранится.
    var _partType: [Int] = [Int](repeating: -1, count: Params.maxTracks)
    /// Окно CHORD (долгое нажатие на CHORD): тип аккорда и пресеты прогрессий.
    var _chordMenuOpen: Bool = false
    /// Последняя случайная прогрессия (SHIFT + CHORD) — следующая будет другой.
    var lastRandomProgression: [Int]? = nil
    /// Настройки арпеджиатора, уже отправленные в колбэк (по номеру дорожки).
    var sentArp: [TrackArp?] = [TrackArp?](repeating: nil, count: SeqData.maxTracks)
    /// Тик последней ноты арпеджио дорожки (при игре на шаг пишется одна нота); касания Capture нот арпеджио.
    var lastArpTick: [Int] = [Int](repeating: Int.min, count: SeqData.maxTracks)
    var arpCaptureId: Int = -2_000_000_000
    /// Шаги основы прошлого случайного ритма по id дорожки (SHIFT + CHORD на ударном движке).
    var lastRandomDrums: [Int: [Int]] = [:]
    var lastTechno: [Int: [Int]] = [:]
    var _selNotes: [[Int]] = [[Int]](repeating: [], count: Params.maxTracks)
    /// Зажатые клавиши и аккорды: касание → ноты.
    var _pressedKeys: [Int: [Int]] = [:]
    /// Сетка паттернов открыта; ячейка для правки выбранной дорожки (жёлтый контур); верх окна строк.
    var _patternView: Bool = false
    /// Аранжировщик (S15) на месте центра: открыт; курсор без игры (шаги); выбранный блок; меню; вид (масштаб, прокрутка).
    var _arrangeView: Bool = false
    var _arrCursor: Int = 0
    var _arrSel: ArrSel? = nil
    /// Выделение рамкой (S15, решение пользователя): блоки на разных дорожках (от двух) и рамка, пока её тянут.
    var _arrGroup: [ArrSel] = []
    var _arrMarquee: CGRect? = nil
    /// KNOBS (под UNDO): в аранжировщике на месте таймлайна — окно дорожки с ручками (запись ручек — REC + PLAY + AUTO).
    var _arrKnobs: Bool = false
    /// Высота строки дорожек, секвенсора и клавиатуры: окно AUTO поверх низа аранжировщика при выключенной STEPS.
    var _arrLowerH: CGFloat = 0
    /// Высота строки кнопок (RootView.units): строка папки, вторая строка аранжировщика, верх EQ и окон мастера.
    var _barH: CGFloat = 40
    var _arrMenu: ArrMenuState? = nil
    var _arrPort: ArrPort = ArrPort()
    /// INSERT (S15d): режим вставки; только что вставленный блок (его правый край — длина со сдвигом).
    var _arrInsert: Bool = false
    var _arrInserted: ArrSel? = nil
    /// REF (S15g): A/B (true — слышен референс; не хранится в проекте), огибающая файла для строки REF.
    var _arrRefB: Bool = false
    /// EQ и коррекция наушников открыты из аранжировщика со строкой REF: A/B держится, закрыли EQ — назад в
    /// аранжировщик (14.11); refBSent — A/B в последнем снимке звука.
    var arrRefHold: Bool = false
    var refBSent: Bool = false
    /// EXPORT SONG (AppModelSongExport): формат, ход, экспорт в работе.
    var _songFormat: SongFormat = SongFormat()
    var _songExport: SongExportState = SongExportState()
    var songExporter: SongExporter? = nil
    var _refWave: RefWave? = nil
    /// Файл, темп которого уже ищется (второй поиск не запускается).
    var refBpmKey: String = ""
    var arrBlockClipboard: ArrBlock? = nil
    /// Рамка измерителя справа в окне дорожки («root»): в аранжировщике он стоит ровно там же и того же размера.
    var meterFrame: CGRect = .zero
    var arrTrackClipboard: [ArrBlock]? = nil
    /// Пианоролл на месте центра (S8): открыт, меню бутерброда, режим VEL.
    var _rollView: Bool = false
    var _rollMenuOpen: Bool = false
    var _rollVel: Bool = true
    /// EQ на месте центра (EQ выбранной дорожки, при MIX и MST — мастера); выбранная полоса (−1 — нет); меню полосы.
    var _eqView: Bool = false
    var _eqBand: Int = -1
    /// LISTEN держат; полоса, которую слушают (−1 — нет).
    var _eqListenHeld: Bool = false
    var _eqListenBand: Int = -1
    var _eqMenu: EqMenuState? = nil
    /// Меню STEREO / MID / SIDE: рамка поля M/S («root»); nil — закрыто.
    var _eqMsMenu: CGRect? = nil
    /// Меню TRANSLATION (тап по полю в окне коррекции наушников): рамка поля («root»).
    var _translationMenu: CGRect? = nil
    /// Меню под полем — головы (HEAD), а не пункты SPACE; ставится до translationMenu.
    var translationMenuHeads = false
    /// Меню DYN (источник, THRESHOLD, RANGE): рамка поля DYN; ввод числом из меню (EqView открывает окно).
    var _eqDynMenu: CGRect? = nil
    /// Сдвиг меню DYN пальцем (перетаскивание за заголовок); сбрасывается при открытии.
    var _eqDynShift: CGSize = .zero
    var _eqInputAsk: EqInput? = nil
    /// Меню PRESETS EQ (рамка кнопки и низ поля EQ, «root»); пресеты EQ — общие для каналов и проектов.
    var _eqPresetMenu: EqPresetMenuState? = nil
    private var _eqPresets: EqPresetBook = AppModel.loadEqPresets()
    var eqPresets: EqPresetBook {
        get { access(keyPath: \.eqPresets); return _eqPresets }
        set { setTracked(\._eqPresets, \.eqPresets, newValue, notify: _eqPresets != newValue) }
        _modify {
            access(keyPath: \.eqPresets)
            observationRegistrar.willSet(self, keyPath: \.eqPresets)
            defer { observationRegistrar.didSet(self, keyPath: \.eqPresets) }
            yield &_eqPresets
        }
    }
    /// Сравнение у каждой дорожки своё: id дорожки → id сравниваемой (спектр после её EQ); меню выбора.
    var _eqCompares: [Int: Int] = [:]
    var _eqCompareMenu: Bool = false
    /// Коррекция наушников: окно открыто вместо EQ мастера (тап по MASTER EQ), её полосы и пресеты — своя настройка
    /// приложения, не проекта (UserDefaults).
    var _eqPhones: Bool = false
    private var _phonesEq: Eq = AppModel.loadPhonesEq()
    var phonesEq: Eq {
        get { access(keyPath: \.phonesEq); return _phonesEq }
        set { setTracked(\._phonesEq, \.phonesEq, newValue, notify: _phonesEq != newValue) }
        _modify {
            access(keyPath: \.phonesEq)
            observationRegistrar.willSet(self, keyPath: \.phonesEq)
            defer { observationRegistrar.didSet(self, keyPath: \.phonesEq) }
            yield &_phonesEq
        }
    }
    private var _phonesPresets: EqPresetBook = AppModel.loadPhonesPresets()
    var phonesPresets: EqPresetBook {
        get { access(keyPath: \.phonesPresets); return _phonesPresets }
        set { setTracked(\._phonesPresets, \.phonesPresets, newValue, notify: _phonesPresets != newValue) }
        _modify {
            access(keyPath: \.phonesPresets)
            observationRegistrar.willSet(self, keyPath: \.phonesPresets)
            defer { observationRegistrar.didSet(self, keyPath: \.phonesPresets) }
            yield &_phonesPresets
        }
    }
    /// Имя профиля коррекции (последний загруженный или импортированный пресет) — имя файла EXPORT.
    var _phonesName: String = UserDefaults.standard.string(forKey: AppModel.phonesNameKey) ?? "Phones EQ"
    /// IMPORT профилей коррекции (тот же fileImporter, текстовые файлы); итог импорта — окно с OK.
    var _importingPhones: Bool = false
    var _phonesNote: String? = nil
    /// Headphone Monitor (AppModelMonitor): настройки цепочки, CORRECT CURVE по профилям, пресеты Translation, громкость файла
    /// референса (LUFS) и подгонка к миксу, dB.
    private var _monitor: MonitorSettings = AppModel.loadMonitor()
    var monitor: MonitorSettings {
        get { access(keyPath: \.monitor); return _monitor }
        set { setTracked(\._monitor, \.monitor, newValue, notify: true) }
        _modify {
            access(keyPath: \.monitor)
            observationRegistrar.willSet(self, keyPath: \.monitor)
            defer { observationRegistrar.didSet(self, keyPath: \.monitor) }
            yield &_monitor
        }
    }
    private var _correctCurves: [String: Data] = AppModel.loadCorrectCurves()
    var correctCurves: [String: Data] {
        get { access(keyPath: \.correctCurves); return _correctCurves }
        set { setTracked(\._correctCurves, \.correctCurves, newValue, notify: _correctCurves != newValue) }
        _modify {
            access(keyPath: \.correctCurves)
            observationRegistrar.willSet(self, keyPath: \.correctCurves)
            defer { observationRegistrar.didSet(self, keyPath: \.correctCurves) }
            yield &_correctCurves
        }
    }
    let translations: [TranslationPreset] = AppModel.loadTranslations()
    var refLufs: (key: String, lufs: Double, peak: Double)? = nil
    var refLufsPending: String = ""
    var refMatchDb: Double = 0
    /// Подгонка громкости референса, которая сейчас звучит (подгонка и REF TRIM), в десятых dB — подпись в строке
    /// REF (14.11): измеритель и LUFS в B показывают файл без неё.
    var _refHeardTenths: Int = 0
    /// Room: пространства из ресурсов (по пунктам TRANSLATION) и загруженное (имя и отклик для компенсации).
    /// Комнаты: сборки и пакетов голов (AppModelHeads; после IMPORT — заново).
    var rooms: [RoomInfo] = AppModel.loadRooms() + AppModel.loadPackRooms()
    /// Выбор файлов — пакеты голов (IMPORT в меню HEAD); итог — в окне профилей коррекции (headsNote — его заголовок).
    var importingHeads = false
    var headsNote = false
    var roomLoaded: (name: String, resp: RoomResponse)? = nil
    /// RAW: импульсы выбранной комнаты (с окраской уха и выровненные, с наборами HEAD TRACK) — смешиваются по RAW
    /// в фоне; идёт сборка — следующая после неё.
    var roomSet: RoomSet? = nil
    var roomBuilding = false
    /// Профиль пункта SPACE сохранён удержанием — на секунду SAVED в меню.
    var _spaceSaved: String? = nil
    /// HEAD (AppModelHead): отслеживание головы включено, лицо видно (кнопка горит), трекер.
    var _headOn: Bool = false
    var _headFace: Bool = false
    var headTracker: HeadTracker? = nil
    /// UNDO окна коррекции (AppModelMonitor): записи и жест (0 — нет, 1 — идёт, 2 — запись сделана).
    var _monitorUndo: [MonitorSnap] = []
    var _monitorRedo: [MonitorSnap] = []
    var monitorGesture: Int = 0
    /// EXPORT: готовый временный файл профиля (окно сохранения в «Файлы»).
    var _phonesExported: URL? = nil
    var _gridTop: Int = 0
    /// Открытые меню сетки: ячейки (свайп вверх), строки (удержание), бутерброд сетки.
    var _cellMenu: CellMenuState? = nil
    var _rowMenu: Int? = nil
    /// Выделение рамкой в сетке паттернов (строки и клипы) — для TO ARRANGE.
    var _gridSel: GridSelection = GridSelection()
    /// Строк в окне сетки паттернов: 8; STEPS выключена — сколько поместится той же высоты (RootView).
    var _gridRowsShown: Int = Params.gridRows
    /// Перенос клипа из сетки на кнопку ARRANGE и в аранжировку (AppModelCarry); палец — в координатах «root».
    var _clipCarry: ClipCarry? = nil
    var _carryPoint: CGPoint = .zero
    /// Выделение, положенное поверх блоков, — ждёт выбора в меню (HERE, INSERT, TO END): что и с какого шага.
    var _arrDropPending: (sel: GridSelection, start: Int)? = nil
    /// Рамки кнопки ARRANGE и таймлайна аранжировщика (координаты «root»).
    var arrangeButtonFrame: CGRect = .zero
    /// Рамки кнопок верхней панели («root»): по ним выравниваются строки окон EQ и библиотеки.
    var _topFrames: TopFrames = TopFrames()
    var arrTimelineFrame: CGRect = .zero
    var _gridMenuOpen: Bool = false
    /// Ячейка коротко вспыхивает красным (действие недоступно).
    var _deniedCell: CellRef? = nil
    var clipClipboard: Clip? = nil
    var rowClipboard: RowClip? = nil
    /// Лидер (клип, запущенный последним): его гамма и нота — общие; дорожки, запущенные в этом кадре.
    var lead: Int = 0
    var startOrder: [Int] = [Int](repeating: 0, count: Params.maxTracks)
    var startSeq: Int = 0
    var pendingStarts: [Int] = []
    /// Переход MIX (S10): состояние (nil — нет перехода), параметры мастера кроссфейдера для колбэка (BYPASS — долей),
    /// CHANGE KEY OFF — гамма и нота старого проекта держатся, пока идёт игра.
    var _mix: MixTransition? = nil
    var mixMaster: [Double]? = nil
    var keyHold: Bool = false
    /// CROSSFADER OFF: темп старого проекта держится, пока идёт игра; здесь — темп нового проекта (для записи).
    var bpmHold: Double? = nil
    /// CROSSFADER OFF (решение пользователя): громкость выхода, модули мастера и EQ мастера старого проекта держатся,
    /// пока идёт игра (громкости дорожек — у клипов своего проекта); здесь — настройки нового проекта (для записи и
    /// после остановки).
    var globalsHold: MixGlobals? = nil
    /// Следующий снимок звука — после MIX: голоса остаются на своих местах (SoundData.rebind).
    var rebindNext: Bool = false
    /// Следующие клипы дорожек в последнем снимке звука (nextSlots).
    var publishedNext: [Int] = []
    /// Анимация MIX: клипы опускаются в PREV из строк окна (дорожка → строка окна), пока mixDropDone false.
    var _mixDrop: [Int: Int] = [:]
    var _mixDropDone: Bool = true
    /// Открытое меню выбора (SCALE, ROOT) и меню клавиатуры.
    var _choice: ChoiceState? = nil
    var _pianoMenuOpen: Bool = false
    /// Дубль записи: номер истории после первой ноты (−1 — дубля нет), дорожки и записанные шаги дубля.
    var recTake: Int = -1
    var takeTracks: Set<Int> = []
    var takeWritten: Set<Int> = []
    var lastRec: (track: Int, tick: Int) = (-1, -1)
    /// Зажатые клавиши: дорожка, ноты, записанный шаг (длина — при отпускании) и время нажатия.
    var keyHolds: [Int: KeyHold] = [:]
    /// Capture: ноты, сыгранные без REC, по дорожкам; ▲ ▼ мигают после Capture.
    var captureLog: [[CapturedKey]] = [[CapturedKey]](repeating: [], count: Params.maxTracks)
    var octaveChord = OctaveChord()
    var _captureFlash: Bool = false
    private var _appearance: Appearance = AppModel.loadAppearance()
    private(set) var appearance: Appearance {
        get { access(keyPath: \.appearance); return _appearance }
        set { setTracked(\._appearance, \.appearance, newValue, notify: _appearance != newValue) }
        _modify {
            access(keyPath: \.appearance)
            observationRegistrar.willSet(self, keyPath: \.appearance)
            defer { observationRegistrar.didSet(self, keyPath: \.appearance) }
            yield &_appearance
        }
    }
    /// Сэмплы (в памяти и на диске); растёт при загрузке — окна перерисовываются.
    let store = SampleStore()
    /// Таблицы WTABLE (строятся в фоне при первом использовании, дальше — из кэша).
    let wavetables = WavetableStore(userDir: WtWav.appDir())
    /// Последняя готовая таблица каждой дорожки (звучит, пока новая строится).
    var heldTables: [Int: WtTable] = [:]
    /// Таблицы, по готовности которых снимок звука публикуется заново.
    var pendingTables: Set<String> = []
    /// Таблица достроилась — перерисовать кадр в окне синта.
    var _wavetableSerial: Int = 0
    var _samplesVersion: Int = 0
    /// Редактор сэмпла (на месте центра), меню звука (для дорожки или зажатых шагов), выбор файлов.
    var _editorOpen: Bool = false
    /// Редактор в режиме WARP (метки варпинга вместо маркеров нарезки) и его GRID (в четвертях: 1/16 — 0,25).
    var _editorWarp: Bool = false
    var _warpGrid: Double = 0.25
    /// Выделенная метка варпинга (её тянут и из любого места полосы флажков).
    var _warpSel: Int? = nil
    var _soundMenu: SoundMenuState? = nil
    var _importTarget: ImportTarget? = nil
    var _importing: Bool = false
    /// Выбор файла — для IMPORT проекта (.jambo), а не сэмплов; итог IMPORT (меню PROJECTS показывает LOAD / MIX).
    var _importingProject: Bool = false
    var _projectImport: ProjectImport? = nil
    /// Браузер библиотеки (S11b) на месте центра: режим (nil — закрыт), дерево, открытая папка, выбор нескольких
    /// (nil — нет), строка внизу (что загружено, ошибка); выбор файлов — для IMPORT в библиотеку.
    var _browser: BrowserMode? = nil
    private var _library: Library = Library()
    var library: Library {
        get { access(keyPath: \.library); return _library }
        set { setTracked(\._library, \.library, newValue, notify: _library != newValue) }
        _modify {
            access(keyPath: \.library)
            observationRegistrar.willSet(self, keyPath: \.library)
            defer { observationRegistrar.didSet(self, keyPath: \.library) }
            yield &_library
        }
    }
    var _libFolder: String = Library.root
    var _libPicked: Set<String>? = nil
    var _libNote: String = ""
    /// Предупреждение импорта в библиотеку (архив больше предела, пропущенные большие файлы) — окно с OK.
    var _libWarning: String? = nil
    var _importingLibrary: Bool = false
    var libraryLoaded: Bool = false
    /// IMPORT таблиц WAV без метки размера кадра — по очереди спрашивается размер (S11b4).
    var _libTableAsk: [TableImport] = []
    /// IMPORT: сколько пресетов добавлено (для строки внизу).
    var libImportedPresets: Int = 0
    /// Сэмпл библиотеки на ▶ (в снимке звука — вне дорожек).
    var libPreviewKey: String? = nil
    let libraryStore = LibraryStore(url: LibraryStore.appFile())
    /// Рамка левой колонки (меню звука ложится на неё).
    var _leftFrame: CGRect = .zero
    /// Колонка миниатюр страниц (в координатах «root») — по ней встаёт меню страницы.
    var _pagesFrame: CGRect = .zero
    /// Клавиши клавиатуры (в координатах экрана): меню CHORD и бутерброда — от левого нижнего угла первой клавиши.
    var _keysFrame: CGRect = .zero
    /// Строка дорожек (в координатах «root»): верх окна CHORD и предел меню бутерброда под CHORD.
    var _tracksFrame: CGRect = .zero
    /// Звучащие голоса сэмплов (полоса воспроизведения): из колбэка; число — чтобы включать анимацию.
    var heads: [Int: VoiceHead] = [:]
    var _headCount: Int = 0
    /// Запись стемов (S11d): готовые и пишущиеся каналы (дорожки, StemRing.master) — не в проекте и не в UNDO.
    var _stemArmed: Set<Int> = []
    var _stemRecording: Set<Int> = []
    let stems = StemCollector()
    var stemNames: [Int: String] = [:]
    /// REC в редакторе сэмпла (S11e).
    let sampleRec = SampleRec()
    var _previewOn: Bool = false
    /// Маркер нарезки, который держат в редакторе (не двигая): клавиша назначает ему ноту; отказ — красный.
    var _heldFlag: Int? = nil
    /// Флажок держат 0,5 с, не двигая: в строке редактора — роли куска (LOW, MID, HIGH, LONG); сразу — не мешает
    /// перетаскиванию.
    var _roleFlag: Int? = nil
    /// Номер удержания флажка (отложенный показ ролей — только для того же удержания).
    var flagHoldId: Int = 0
    /// Клавиша назначила ноту флажку, который держат (его отпускание — не тап).
    var flagUsed: Bool = false
    var _refusedFlag: (idx: Int, until: Double) = (-1, 0)
    /// MIX: меню дорожки у ручки громкости, переименование, скопированная дорожка.
    var _trackMenu: TrackMenuState? = nil
    var _renaming: Int? = nil
    var renameDraft = ""
    var trackClipboard: Track? = nil
    var _hasTrackClip: Bool = false
    private var _audioStarted: Bool = false
    private var audioStarted: Bool {
        get { access(keyPath: \._audioStarted); return _audioStarted }
        set { put(\._audioStarted, newValue, observedChanged(_audioStarted, newValue)) }
    }
    private var pump: Timer?
    /// Измеритель и метры MIX (читают виды по таймеру анимации; не наблюдается).
    let meters = MeterState()
    /// Измеритель справа спит (17.11): канал молчит, подписи не меняются — анимация на паузе, оживает на звук.
    var _meterAsleep: Bool = false
    /// Кадров подряд без изменений на измерителе и подписи, по которым они сравниваются.
    var meterQuietFrames: Int = 0
    var meterSeen: (ch: Int, lufs: Float, peak: Float) = (-1, 0, 0)
    /// Играющий шаг на экране (17.11): меняется, только когда меняется сам шаг, — виды не пересчитываются от хода
    /// других дорожек (openPlayPos и trackPlayPos читают их, drain обновляет).
    var _openPosShown: Int = -1
    var _trackPosShown: Int = -1
    /// P-lock играющего шага по параметрам (17.11): ячейка на параметр, создаётся при первом чтении (playLock).
    var playLockCells: [String: LockCell] = [:]
    /// Индикация COMP / CLIP / LIM при MST.
    let dynMeters = MasterMeters()
    /// История громкости мастера (окно под осциллоскопом при MIX).
    let loudHist = LoudHistory()
    let bandStereo = BandStereo()
    /// Скоп мастера: точки съёма SAT (всегда), COMP, CLIP, LIM (по умолчанию выключены; в проекте
    /// не хранится).
    let scope = ScopeState()
    var _scopeOn: [Bool] = [true, false, false, false]
    /// Вид полос MIX слева (MixMode.level, pan, freq, mask); в проекте не хранится.
    var _mixMode: Int = 0
    /// Окно микшера при MIX (16.11): открыто ли (тап по окну полос — открыть, ✕ — закрыть).
    var _mixerOpen: Bool = false
    /// Последний тап по MIX или MST (двойной — закрыть окно микшера или модуля мастера).
    var mixTapAt: (channel: Channel, at: Date)? = nil
    var _midiPreviewRange: MidiPreviewRange? = nil
    var channelBeforeHold: (channel: Channel, context: PagePreviewContext, page: Int,
                                                span: Bool, preview: MidiPreviewRange?)? = nil
    var channelHolds: [(channel: Channel, midi: Bool)] = []
    /// FREQ, MASK и LOUD при MIX.
    let mixAn = MixAnalysis()
    /// Окно модуля мастера на месте центра (MasterScope.sat…lim; nil — закрыто) и его меню (название, PRESETS);
    /// ввод числом или имени пресета. Открытость и FREEZE не в проекте.
    var _masterWin: Int? = nil
    var _masterMenu: MasterMenuState? = nil
    var _masterInput: MasterInputTarget? = nil
    /// UNITY окна CLIP или LIM (16.11): только пока окно открыто, не в проекте.
    var _masterUnity: Bool = false
    /// Последний ручной RELEASE компрессора и лимитера (тап по полю RELEASE — AUTO и обратно), не в проекте.
    var releaseManual: [String: Double] = [:]
    /// AUTO MAKEUP компрессора (тап по полю MAKEUP): 0 — нет, 1 — замер, 2 — выставлен (пока MAKEUP = makeupApplied),
    /// 3 — тишина (NO SIGNAL); последнее ручное значение, выставленное, номер замера. Не в проекте.
    var _makeupState: Int = 0
    var makeupManual: Double? = nil
    var makeupApplied: Double = -1
    var makeupRun: Int = 0
    /// Пресеты модулей мастера — общие для проектов (UserDefaults).
    private var _masterPresets: MasterPresetBook = AppModel.loadMasterPresets()
    var masterPresets: MasterPresetBook {
        get { access(keyPath: \.masterPresets); return _masterPresets }
        set { setTracked(\._masterPresets, \.masterPresets, newValue, notify: _masterPresets != newValue) }
        _modify {
            access(keyPath: \.masterPresets)
            observationRegistrar.willSet(self, keyPath: \.masterPresets)
            defer { observationRegistrar.didSet(self, keyPath: \.masterPresets) }
            yield &_masterPresets
        }
    }
    /// Свои значения ручек по умолчанию (UserDefaults) и ручка, на которой на секунду видно SAVED.
    private var _knobDefaults: KnobDefaults = KnobDefaults.decode(UserDefaults.standard.data(forKey: AppModel.knobDefaultsKey))
    var knobDefaults: KnobDefaults {
        get { access(keyPath: \.knobDefaults); return _knobDefaults }
        set { setTracked(\._knobDefaults, \.knobDefaults, newValue, notify: _knobDefaults != newValue) }
        _modify {
            access(keyPath: \.knobDefaults)
            observationRegistrar.willSet(self, keyPath: \.knobDefaults)
            defer { observationRegistrar.didSet(self, keyPath: \.knobDefaults) }
            yield &_knobDefaults
        }
    }
    var _defaultFlash: Int? = nil
    /// SAVE DEFAULT в PRESETS EQ или модуля мастера — на секунду SAVED жёлтым.
    var _defaultSaved: DefaultSaved? = nil

    init() {
        trace("model init")
        project = startProject()
        installSynth()
        wavetables.preloadBuiltins()
        syncTapSensor()
        startMidi()
        publishAudio()
        publishMonitor()
        syncRoom()
        audio.core.events.push(.tempo(project.bpm))
        audio.core.events.push(.metronomeGain(Float(settings.metronomeVol / 100)))
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            self?.drain()
        }
        RunLoop.main.add(timer, forMode: .common)
        pump = timer
    }

    // MARK: — звук

    /// Звук запускается первым касанием (и при возврате из фона).
    func ensureAudio() {
        if audioStarted { return }
        audioStarted = true
        audio.multicore = settings.multicore
        audio.start()
    }

    /// Приложение стало активным: возврат из фона (первый запуск звука — первым касанием).
    func activate() {
        inBackground = false
        if audioStarted { audio.start() }
    }

    func pauseAudio() {
        endInputRecForBackground()
        if audioStarted { audio.stop() }
    }

    /// Уход в фон: BACKGROUND AUDIO включён и идёт игра — звук играет дальше (запись входа всё равно кончается), иначе —
    /// пауза: сессия отпускается, другие приложения (видео, музыка) играют без помех (9.11).
    func enterBackground() {
        inBackground = true
        syncBackgroundAudio()
    }

    /// В фоне: звук — только пока идёт игра (остановили по MIDI или кончилась аранжировка — сессия отпускается).
    func syncBackgroundAudio() {
        if settings.backgroundAudio && playing {
            endInputRecForBackground()
            if audioStarted && audio.suspended { audio.start() }
        } else {
            pauseAudio()
        }
    }

    /// Сообщения колбэка → состояние интерфейса (60 раз в секунду).
    private func drain() {
        audio.core.releaseRetired()
        defer { applyPendingLead() }
        if autosaveDue > 0 && Date.timeIntervalSinceReferenceDate >= autosaveDue { autosave() }
        if morphGlide != nil { stepMorphGlide() }
        if mix != nil { updateMix() }
        arrTrackPlayEnd()
        if arrangeView && playing { arrFollowPlayhead() }
        syncEditBlock()
        drainVoices()
        drainArp()
        drainStems()
        tickMeters()
        tickMidiFeedback()
        tickControllers()
        tickMidiClock()
        tickClockFollow()
        tickMidiOut()
        // Число дорожек — на момент вызова: после DELETE TRACK события удалённой ещё приходят.
        live.audible = { [weak self] t in
            guard let s = self, t < s.project.tracks.count else { return false }
            return s.project.audible(t)
        }
        live.stepAt = { [weak self] t, k, pos in
            guard let s = self, t < s.project.tracks.count, k >= 0, k < s.project.tracks[t].clips.count else { return nil }
            return s.project.tracks[t].clips[k]?.step(pos)
        }
        live.drain(audio.core.sequencer.out, now: Date.timeIntervalSinceReferenceDate, onStep: { [weak self] t, pos in
            self?.recPassStep(t, pos)
        }, onPlay: { [weak self] e in
            self?.playEvent(e)
        })
        // Запись аранжировки из сетки: mute и solo пишутся (заглушённый участок — пусто на таймлайне).
        if live.recorder.active { live.recordAudible(project, x: arrNowX) }
        // Звук у клипа: колбэку — звук клипа, который дорожка запустит следующей (ожидание, строка).
        if nextSlots != publishedNext { publishAudio() }
        let op: Int = rawOpenPlayPos
        if op != _openPosShown { openPosShown = op }
        let tp: Int = rawTrackPlayPos
        if tp != _trackPosShown { trackPosShown = tp }
        refreshPlayLocks()
    }

    // MARK: — транспорт

    func togglePlay() {
        ensureAudio()
        // PLAY во время записи стемов: клипы доигрывают проход, стемы дописываются, затем стоп (.ended).
        if playing && !stemRecording.isEmpty {
            audio.core.events.push(.stopAfterStems)
            return
        }
        playing.toggle()
        endRecTake()
        // Аранжировщик (S15): PLAY в его окне — дорожки по таймлайну с курсора; стоп — курсор остаётся, где был.
        if playing {
            // Петля включена — PLAY в аранжировщике играет её сначала.
            let a: Arrangement = project.arrange
            // PLAY в окне ARRANGE — таймлайн (живая запись оттуда убрана — решение пользователя 2.11); запись аранжировки
            // из сетки — с плейхеда или с начала (SETTINGS → RECORD → ARRANGE REC START).
            let tl: Bool = arrangeView
            var from: Int = tl && a.loop && a.hasLoop ? a.loopFrom : arrCursor
            // Курсор за концом аранжировки (ушёл при игре из сетки) — с начала, иначе игра сразу кончается.
            if tl && !(a.loop && a.hasLoop) && project.arrangeEnd > 0 && from >= project.arrangeEnd {
                from = 0
                arrCursor = 0
            }
            if arrRecArm && !tl && settings.record.arrFromStart {
                from = 0
                arrCursor = 0
            }
            arrPlay = tl
            audio.core.events.push(.arrange(on: tl, from: from))
            live.stopped()
            live.begin(project, arrange: tl)
            syncArrRecord(from: from)
        } else {
            arrCursor = live.arrPos
            arrPlay = false
            syncArrRecord()
            live.stopped()
        }
        audio.core.events.push(.play(playing))
        if !playing { releaseHolds() }
    }

    /// Старт по MIDI-клоку (S13e): шаг 0 — в кадре frame.
    func startPlay(atFrame frame: Int64) {
        if playing { return }
        ensureAudio()
        playing = true
        let tl: Bool = arrangeView
        if arrRecArm && !tl && settings.record.arrFromStart { arrCursor = 0 }
        arrPlay = tl
        endRecTake()
        live.stopped()
        live.begin(project, arrange: tl)
        syncArrRecord(from: arrCursor)
        audio.core.events.push(.arrange(on: tl, from: arrCursor))
        audio.core.events.push(.playAt(frame: frame))
    }

    /// Ход игры из колбэка: клип запущен или дорожка остановлена; транспорт остановился сам (AT THE END: STOP).
    func playEvent(_ e: SeqOut) {
        switch e {
        case .clip(let t, let slot, let stopped, _):
            guard t < project.tracks.count else { return }
            // Ячейка блока аранжировки (своя копия клипа): активная ячейка сетки не меняется.
            if slot >= Params.patternSlots {
                if project.tracks[t].stopped != stopped { mutatePlay({ p in p.tracks[t].stopped = stopped }, publish: false) }
                if stopped { leadStopped(t) } else { started(t) }
                return
            }
            // Другой клип — снимок звука заново: нарезка звучит в гамме и ноте этого клипа.
            let other: Bool = project.tracks[t].slot != slot
            mutatePlay({ p in
                if p.tracks[t].slot != slot { p.tracks[t].activate(slot) }
                p.tracks[t].stopped = stopped
            }, publish: other)
            if stopped {
                leadStopped(t)
            } else {
                started(t)
            }
            if t == selectedTrack {
                heldSteps.removeAll()
                viewPage = min(viewPage, seq.pages.count - 1)
            }
        case .ended:
            if playing {
                playing = false
                arrCursor = live.arrPos
                arrPlay = false
                syncArrRecord()
                releaseHolds()
                endRecTake()
                live.stopped()
            }
        default:
            break
        }
    }

    func toggleMetronome() {
        ensureAudio()
        metronome.toggle()
        audio.core.events.push(.metronome(metronome))
    }

    /// Громкость метронома, % (SETTINGS → RECORD); без UNDO — настройка приложения.
    func setMetronomeVol(_ v: Double) {
        let x: Double = Swift.min(200, Swift.max(0, v.rounded()))
        if x == settings.metronomeVol { return }
        updateSettings { $0.metronomeVol = x }
        audio.core.events.push(.metronomeGain(Float(x / 100)))
    }

    /// Темп с MIDI-клока (S13e): BPM проекта — округлённый темп клока, без UNDO (звук идёт по точному — его шлёт
    /// AppModelSync).
    func setClockBpm(_ bpm: Double) {
        let b: Double = min(Params.bpmMax, max(Params.bpmMin, bpm.rounded()))
        if b == project.bpm { return }
        project.bpm = b
        // WARP TO PROJECT BPM: BPM файла сэмплов с метками — новый темп.
        if settings.warpProjectBpm { publishAudio() }
    }

    func setBpm(_ value: Double) {
        let bpm: Double = min(Params.bpmMax, max(Params.bpmMin, (value * 10).rounded() / 10))
        if bpm == project.bpm { return }
        bpmHold = nil
        edit { p in p.bpm = bpm }
        audio.core.events.push(.tempo(bpm))
    }

    // MARK: — правки и UNDO

    var history = History<Project>()
    /// Есть что отменить или вернуть (для серых UNDO / REDO).
    private var _canUndo: Bool = false
    private(set) var canUndo: Bool {
        get { access(keyPath: \._canUndo); return _canUndo }
        set { put(\._canUndo, newValue, observedChanged(_canUndo, newValue)) }
    }
    private var _canRedo: Bool = false
    private(set) var canRedo: Bool {
        get { access(keyPath: \._canRedo); return _canRedo }
        set { put(\._canRedo, newValue, observedChanged(_canRedo, newValue)) }
    }

    /// Дискретное действие: одна запись в UNDO (внутри жеста — запись в конце жеста).
    func edit(_ change: (inout Project) -> Void) {
        let before = project
        // Место правки — до неё (DELETE TRACK и т. п. меняют выбор): UNDO покажет его (AppModelUndoPlace).
        let place: UndoPlace = undoPlaceNow()
        change(&project)
        // Новые блоки аранжировки (перенос из сетки, запись, вставка) — со своей копией клипа (решение пользователя).
        if AppModel.needsOwnPatterns(project) { project.ownArrPatterns() }
        if project == before { return }
        history.record(before: before, after: project, place: place)
        changed()
    }

    /// Правка режима MORPH (8.11, решение пользователя): без UNDO — ни своей записи, ни в записи жеста.
    func editMorph(_ change: (inout Project) -> Void) {
        change(&project)
        history.shiftGesture(change)
        changed()
    }

    /// Есть блок аранжировки без своей копии клипа.
    static func needsOwnPatterns(_ p: Project) -> Bool {
        for t in p.tracks where t.blocks.contains(where: { $0.pattern == nil }) { return true }
        return false
    }

    /// Ход игры (активная ячейка, остановка, гамма лидера) — не правка: без UNDO.
    func mutatePlay(_ change: (inout Project) -> Void, publish: Bool) {
        change(&project)
        if publish { publishAudio() }
    }

    /// Правка без новой записи в UNDO (продолжение дубля записи — UNDO отменяет весь дубль).
    func applyInTake(_ change: (inout Project) -> Void) {
        change(&project)
        publishAudio()
    }

    /// Непрерывный жест (поворот ручки, протягивание, BPM): одна запись на весь жест.
    func beginGesture() {
        if phonesShown { monitorGesture = 1 }
        history.beginGesture(project)
    }

    func endGesture() {
        monitorGesture = 0
        history.endGesture(project, place: undoPlaceNow())
        refreshHistory()
    }

    func undo() {
        if phonesShown { return monitorUndoStep() }
        guard let prev = history.undo(project) else { return }
        restore(prev)
        showUndoPlace(history.lastPlace)
    }

    func redo() {
        if phonesShown { return monitorRedoStep() }
        guard let next = history.redo(project) else { return }
        restore(next)
        showUndoPlace(history.lastPlace)
    }

    /// Вернуть проект к снимку: что сейчас играет (остановленные дорожки), mute, solo — UNDO не меняет.
    private func restore(_ snap: Project) {
        arrGroup = []
        var p = snap
        for i in 0..<p.tracks.count {
            // Что играет, UNDO не меняет: активная ячейка и остановка — как сейчас.
            if let cur = project.tracks.first(where: { $0.id == p.tracks[i].id }) {
                p.tracks[i].stopped = cur.stopped
                // Mute и solo — без UNDO (9.11): как сейчас.
                p.tracks[i].mute = cur.mute
                p.tracks[i].solo = cur.solo
                // Арпеджиатор — без UNDO (как ход игры): остаётся как сейчас.
                p.tracks[i].arp = cur.arp
                p.tracks[i].keyOctave = cur.keyOctave
                if p.tracks[i].clipFilled(cur.slot) || cur.blank { p.tracks[i].moveSlot(cur.slot) }
                p.tracks[i].open = cur.open
                // Звук — по активной ячейке (клип со своим звуком — его).
                p.tracks[i].settleSound()
            }
        }
        // MORPH — без UNDO (8.11): накрученное в режиме остаётся, снимок меняет только то, к чему MORPH вернётся.
        p.keepMorph(from: project)
        let bpmChanged = p.bpm != project.bpm
        let oldIds: [Int] = project.tracks.map { $0.id }
        project = p
        if playing { followTrackOrder(oldIds) }
        heldSteps.removeAll()
        selectedTrack = min(selectedTrack, project.tracks.count - 1)
        viewPage = min(viewPage, seq.pages.count - 1)
        if bpmChanged { audio.core.events.push(.tempo(project.bpm)) }
        changed()
    }

    /// UNDO / REDO перестановки дорожек во время игры: ход дорожек в колбэке переезжает в новый порядок.
    private func followTrackOrder(_ oldIds: [Int]) {
        var cur: [Int] = oldIds
        let want: [Int] = project.tracks.map { $0.id }
        if cur.count != want.count || Set(cur) != Set(want) { return }
        for i in 0..<want.count {
            guard let j = cur.firstIndex(of: want[i]), j != i else { continue }
            let x: Int = cur.remove(at: j)
            cur.insert(x, at: i)
            audio.core.events.push(.moveTrack(from: j, to: i))
            live.moveTrack(j, i)
        }
    }

    func changed() {
        publishAudio()
        refreshHistory()
    }

    /// LOAD и NEW (S9c): проект целиком вместо текущего. Игра останавливается (во время
    /// игры — переход MIX, S10), UNDO сбрасывается, окна закрываются, выбрана первая дорожка.
    func loadProject(_ p: Project) {
        if playing {
            playing = false
            audio.core.events.push(.play(false))
        }
        mix = nil
        mixMaster = nil
        keyHold = false
        bpmHold = nil
        globalsHold = nil
        mixDrop = [:]
        live.stopped()
        resetForProject()
        var own: Project = p
        // Прежние проекты: блоки аранжировки — со своей копией клипа сетки на момент открытия.
        own.ownArrPatterns()
        project = own
        audio.core.events.push(.tempo(p.bpm))
        publishAudio()
        loadSamples(p.sampleKeys)
    }

    /// Другой проект (LOAD, NEW, MIX): окна и меню закрываются, UNDO сбрасывается, выбрана первая дорожка.
    func resetForProject() {
        resetMidiProject()
        endRecTake()
        morphGlide = nil
        morph = false
        morphHeld = false
        morphAllHeld = false
        morphOffOnRelease = false
        shiftHeld = false
        closeEditor()
        closeMasterWindow()
        closeRoll()
        closeBrowser()
        eqView = false
        eqMenu = nil
        eqMsMenu = nil
        translationMenu = nil
        eqDynMenu = nil
        eqPresetMenu = nil
        pageMenu = nil
        soundMenu = nil
        trackMenu = nil
        renaming = nil
        cellMenu = nil
        rowMenu = nil
        gridSel = GridSelection()
        clipCarry = nil
        gridMenuOpen = false
        history.reset()
        refreshHistory()
        lastTrackPage.removeAll()
        selectedTrack = 0
        channel = .track
        viewPage = 0
        gridTop = 0
        heldSteps.removeAll()
        heldSources.removeAll()
        lead = 0
        startOrder = [Int](repeating: 0, count: Params.maxTracks)
        pendingStarts.removeAll()
    }

    func refreshHistory() {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
        rememberEditorMarks()
    }

    /// Выбранная дорожка. Номер ограничен числом дорожек (16.11): после DELETE TRACK, UNDO добавления дорожки и т. п.
    /// пересчёт звука (publishAudio внутри edit) идёт раньше, чем выбор поправлен, — без ограничения выход за массив.
    var track: Track { return project.tracks[min(selectedTrack, project.tracks.count - 1)] }

    /// Действие ручки на другом месте (глобальный MIDI-маппинг, S13): на время body сетка ручек «показывает» place —
    /// страницу и дорожку, без зажатых шагов (p-lock не ставится) и MORPH; затем всё возвращается. Интерфейс видит
    /// только итог (всё — в одном проходе главного потока).
    func withKnobPlace(_ place: MidiPlace, _ body: () -> Void) {
        guard place.page == .mix || place.page == .master || place.track < project.tracks.count else { return }
        let saved = (selectedTrack, channel, fxHeld, modHeld, lastPage, heldSteps, morph)
        switch place.page {
        case .mix: channel = .mix
        case .master: channel = .master
        default:
            channel = .track
            selectedTrack = place.track
        }
        fxHeld = place.page == .fx
        modHeld = place.page == .mod
        lastPage = place.page == .mod ? .mod : .fx
        heldSteps = []
        morph = false
        body()
        (selectedTrack, channel, fxHeld, modHeld, lastPage, heldSteps, morph) = saved
    }

    /// Последовательность в секвенсоре и миниатюрах: выбранная дорожка, при MIX и MST — их свои (Project.chanSeqs).
    var seq: Track {
        switch channel {
        case .track: return track
        case .mix: return project.chanSeqs[Project.mixSeq]
        case .master: return project.chanSeqs[Project.mstSeq]
        }
    }

    /// Правка показанной последовательности.
    func editSeq(_ change: (inout Track) -> Void) {
        switch channel {
        case .track: editTrack(change)
        case .mix: edit { p in change(&p.chanSeqs[Project.mixSeq]) }
        case .master: edit { p in change(&p.chanSeqs[Project.mstSeq]) }
        }
    }

    /// Страницы в секвенсоре: несколько играющих — все подряд (16 × N шагов в один ряд), иначе открытая.
    var viewPages: ClosedRange<Int> {
        let t = seq
        let v: Int = max(0, min(viewPage, t.pages.count - 1))
        if let edit = midiPreviewRange, edit.context == PagePreviewContext(channel: channel, trackID: track.id,
                                                                            slot: t.open, block: t.editedBlock),
           edit.range.lowerBound == v, edit.range.upperBound < t.pages.count {
            return edit.range
        }
        if spanView && t.playTo > t.playFrom && t.playTo < t.pages.count && t.playFrom <= v && v <= t.playTo {
            return t.playFrom...t.playTo
        }
        return v...v
    }

    /// Ячейка для правки выбранной дорожки (жёлтый контур): её клип открыт в секвенсоре и миниатюрах страниц.
    var editSlot: Int { return track.open }

    /// Открыть клип k дорожки i для правки (не правка проекта — без UNDO).
    func openClip(_ i: Int, _ k: Int) {
        guard i < project.tracks.count, project.tracks[i].open != k else { return }
        mutatePlay({ p in p.tracks[i].open = k }, publish: false)
        if i == selectedTrack {
            heldSteps.removeAll()
            viewPage = project.tracks[i].clipRange(k)?.lowerBound ?? 0
        }
    }

    /// Позиция играющего шага в открытом клипе выбранной дорожки (−1 — открыт не играющий клип); при MIX и MST —
    /// шаг их последовательности.
    var openPlayPos: Int {
        _ = openPosShown
        return rawOpenPlayPos
    }

    /// То же без наблюдения (для drain).
    var rawOpenPlayPos: Int {
        if channel == .mix { return live.playPos[SeqData.maxTracks + Project.mixSeq] }
        if channel == .master { return live.playPos[SeqData.maxTracks + Project.mstSeq] }
        return rawTrackPlayPos
    }

    /// Позиция играющего шага в открытом клипе выбранной дорожки (и при MIX, MST — клавиатура, окно синта).
    var trackPlayPos: Int {
        _ = trackPosShown
        return rawTrackPlayPos
    }

    /// То же без наблюдения (для drain).
    var rawTrackPlayPos: Int {
        let t = track
        let s: Int = selectedTrack
        let cell: Int = s < live.cell.count ? live.cell[s] : -1
        // STEPS аранжировщика: ход — только пока играет этот блок.
        if let i = t.editedBlock { return cell == SeqData.slots + i ? live.playPos[s] : -1 }
        if t.open != t.slot || cell >= SeqData.slots { return -1 }
        return live.playPos[s]
    }

    /// Ноты трига: выбранные на клавиатуре (S1c), иначе корневая клавиша текущего режима.
    var trigNotes: [Int] {
        let sel = selNotes[selectedTrack]
        if chordOn, sel.count <= 1 {
            let rootNote = sel.first ?? keyNote(0)
            return Scales.chord(scale: project.scale, root: project.root, midiNote: rootNote,
                                kind: chordKind[selectedTrack]).sorted()
        }
        return sel.isEmpty ? [keyNote(0)] : sel.sorted()
    }

    /// Правка выбранной дорожки.
    func editTrack(_ change: (inout Track) -> Void) {
        let i = selectedTrack
        let defaults = knobDefaults
        edit { p in p.tracks[i].editingWithClipDefaults(defaults, change) }
    }

    /// Номер выбранной дорожки после правки списка (удаление, перестановка).
    func selectTrackIndex(_ i: Int) {
        selectedTrack = max(0, min(i, project.tracks.count - 1))
        heldSteps.removeAll()
        viewPage = min(viewPage, seq.pages.count - 1)
    }

    func select(track i: Int) {
        guard project.tracks.indices.contains(i) else { return }
        let entering = channel != .track || selectedTrack != i
        if entering { rememberTrackPage() }
        finishTrackRename()
        selectedTrack = i
        channel = .track
        hideMasterPopups()
        heldSteps.removeAll()
        if entering && seq.editedBlock == nil {
            showTrackPattern(i)
        } else {
            viewPage = min(viewPage, seq.pages.count - 1)
        }
    }

    private func rememberTrackPage() {
        guard channel == .track, project.tracks.indices.contains(selectedTrack), track.editedBlock == nil else { return }
        lastTrackPage[track.id] = (track.open, viewPage)
    }

    private func showTrackPattern(_ i: Int) {
        let t = project.tracks[i]
        let liveSlot: Int? = playing && !timelineLock ? live.cell[i] : nil
        let k = t.editorSlotOnSelection(playingSlot: liveSlot)
        openClip(i, k)
        let prior = lastTrackPage[t.id]
        let clip = project.tracks[i].openClip
        var page = prior?.slot == k ? (prior?.page ?? 0) : 0
        if liveSlot == k {
            let position = live.playPos[i]
            let activePage = position / Params.stepsPerPage
            page = position >= 0 && clip.range.contains(activePage) ? activePage : clip.playFrom
        }
        viewPage = min(page, clip.pages.count - 1)
        spanView = false
    }

    func select(channel c: Channel) {
        if c != channel {
            rememberTrackPage()
            finishTrackRename()
        }
        channel = c
        heldSteps.removeAll()
        viewPage = min(viewPage, seq.pages.count - 1)
        // MIX и MST заменяют LFO1–3 и ENV своими кнопками.
        if c != .track && !heldSources.isEmpty {
            heldSources.removeAll()
            midiRun.assignmentPickup.removeAll()
            midiRun.feedbackHold.removeAll()
        }
        // Выход из MST окно модуля мастера не закрывает (17.11): оно скрыто и снова видно при MST; закрывает его
        // двойной тап по MST. Всплывающие меню и ввод окна закрываются.
        if c != .master { hideMasterPopups() }
    }

    /// Свайп по дорожке: вниз — mute, вверх — solo; включённый mute или solo выключается любым свайпом. Без UNDO.
    func swipe(track i: Int, down: Bool) {
        guard i < project.tracks.count else { return }
        mutatePlay({ p in
            if p.tracks[i].mute || p.tracks[i].solo {
                p.tracks[i].mute = false
                p.tracks[i].solo = false
            } else if down {
                p.tracks[i].mute = true
            } else {
                p.tracks[i].solo = true
            }
        }, publish: true)
    }

    // MARK: — тема

    func setAppearance(_ value: Appearance) {
        appearance = value
        UserDefaults.standard.set(value.rawValue, forKey: "appearance")
    }

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        change(&settings)
        MasterDraw.scale = CGFloat(settings.displayScale)
        UserDefaults.standard.set(settings.encode(), forKey: "settings")
        syncTapSensor()
    }

    /// Акселерометр работает, только пока KEY VELOCITY включён.
    func syncTapSensor() {
        if settings.velocity { tapSensor.start() } else { tapSensor.stop() }
    }

    private static func loadSettings() -> AppSettings {
        let s: AppSettings = AppSettings.decode(UserDefaults.standard.data(forKey: "settings"))
        MasterDraw.scale = CGFloat(s.displayScale)
        return s
    }

    private static func loadAppearance() -> Appearance {
        let raw = UserDefaults.standard.string(forKey: "appearance") ?? ""
        return Appearance(rawValue: raw) ?? .system
    }
}
