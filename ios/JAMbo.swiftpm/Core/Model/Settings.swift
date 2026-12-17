import Foundation

// Настройки приложения: хранятся отдельно от проектов (UserDefaults, JSON), общие для проектов.

public struct RecordSettings: Codable, Equatable, Sendable {
    /// ON — нота на ближайший шаг, OFF — на шаг, в котором нажали.
    public var quantize: Bool = true
    /// OFF — шаги, по которым проходит запись, очищаются; ON — ноты добавляются.
    public var overdub: Bool = false
    /// Запись автоматизации с REC (S13).
    public var autoRec: Bool = true
    /// ARRANGE REC START (решение пользователя 2.11): запись аранжировки из сетки на PLAY — с начала таймлайна (true)
    /// или с плейхеда (false, по умолчанию).
    public var arrFromStart: Bool = false

    public init() {}


    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        quantize = c.value("quantize", true)
        overdub = c.value("overdub", false)
        autoRec = c.value("autoRec", true)
        arrFromStart = c.value("arrFromStart", false)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(quantize, "quantize")
        try c.write(overdub, "overdub")
        try c.write(autoRec, "autoRec")
        try c.write(arrFromStart, "arrFromStart")
    }
}

/// SETTINGS → SIDECHAIN: какие посылы приглушаются вместе с дорожкой (по умолчанию только Drive).
public struct SidechainSends: Codable, Equatable, Sendable {
    public var rev: Bool = false
    public var dly: Bool = false
    public var drv: Bool = true

    public init() {}
}

/// Хранилище AppSettings: копирование при записи. Копии настроек в UI не копируют каждое поле по значению.
public struct SettingsMore: Equatable, Sendable {
    public var appearance: String = "SYSTEM"
    public var midi = MidiSettings()
    public var sync = SyncSettings()
    var pianoOctaves: Int = 1
    var velocity: Bool = false
    var record: RecordSettings = RecordSettings()
    var sliceMap: SliceMap = .chromatic
    var scSends: SidechainSends = SidechainSends()
    var latchFx: Bool = false
    var latchMod: Bool = false
    var rollGrid: Int = Roll.gridDef
    var rollSound: Bool = true
    var levelRelative: Bool = false
    var morphReturn: Int = 0
    var morphHoldMode: Bool = false
    var randomDrums: Bool = false
    var randomChords: Bool = false
    var randomSwing: Bool = false
    var randomStepsAll: Bool = false
    var randomSamples: Bool = false
    var showPartType: Bool = false
    var mixKey: Bool = true
    var mixCrossfader: Bool = true
    var mixHold: Bool = false
    var masterHold: Bool = false
    var clearSampleLocks: Bool = true
    var warpProjectBpm: Bool = false
    var stretchBeat: Bool = false
    var pitchShiftTap: Bool = false
    var startEndShiftTap: Bool = false
    var drumPaint: Bool = true
    var arrangeCompact: Bool = false
    var arrangeScale: Bool = false
    var arrangeFollow: Bool = true
    var arrangeRepeats: Bool = true
    var fxPictures: Bool = true
    var backgroundAudio: Bool = true
    var multicore: Bool = true
    var displayScale: Int = 48
    var knobColumns: Bool = false
    var importedPatternLabels: Bool = true
    var metronomeVol: Double = 100

    public init() {}
}

public struct AppSettings: Codable, Equatable, Sendable {
    /// Один элемент массива; формат сохранённых настроек определяют Codable-методы ниже.
    private var more: [SettingsMore] = [SettingsMore()]
    /// SYSTEM, LIGHT или DARK.
    public var appearance: String {
        get { return more[0].appearance }
        set { more[0].appearance = newValue }
    }
    /// Октав гаммы на клавишах клавиатуры: 1 или 2.
    public var pianoOctaves: Int {
        get { return more[0].pianoOctaves }
        set { more[0].pianoOctaves = newValue }
    }
    /// Чувствительность клавиш к нажатию.
    public var velocity: Bool {
        get { return more[0].velocity }
        set { more[0].velocity = newValue }
    }
    public var record: RecordSettings {
        get { return more[0].record }
        _modify { yield &more[0].record }
    }
    /// SETTINGS → SAMPLER → SLICE NOTES: ноты маркеров нарезки по порядку.
    public var sliceMap: SliceMap {
        get { return more[0].sliceMap }
        set { more[0].sliceMap = newValue }
    }
    /// SETTINGS → SIDECHAIN: посылы Reverb, Delay, Drive приглушаются огибающей.
    public var scSends: SidechainSends {
        get { return more[0].scSends }
        _modify { yield &more[0].scSends }
    }
    /// FX и MOD в режиме toggle (SHIFT + двойной тап по кнопке): тап включает страницу, следующий — выключает.
    public var latchFx: Bool {
        get { return more[0].latchFx }
        set { more[0].latchFx = newValue }
    }
    public var latchMod: Bool {
        get { return more[0].latchMod }
        set { more[0].latchMod = newValue }
    }
    /// Пианоролл (S8): GRID — шагов в клетке (1, 2, 4); звук ноты при нажатии.
    public var rollGrid: Int {
        get { return more[0].rollGrid }
        set { more[0].rollGrid = newValue }
    }
    public var rollSound: Bool {
        get { return more[0].rollSound }
        set { more[0].rollSound = newValue }
    }
    /// SETTINGS → LEVEL (S9): регулятор справа у дорожки — ABSOLUTE (громкость MIX) или RELATIVE (подстройка
    /// Track.trim вниз от громкости MIX).
    public var levelRelative: Bool {
        get { return more[0].levelRelative }
        set { more[0].levelRelative = newValue }
    }
    /// SETTINGS → MORPH (S9): возврат после выключения режима — MorphReturn.beats[morphReturn] долей (0 — сразу).
    /// ALL TRACKS и MODE SWITCH / HOLD убраны (9.11, решение пользователя): тап — выбранная дорожка, SHIFT + MORPH
    /// держат — все дорожки; прежние ключи morphAll и morphHold в настройках не читаются.
    public var morphReturn: Int {
        get { return more[0].morphReturn }
        set { more[0].morphReturn = newValue }
    }
    /// SETTINGS → MORPH → MODE (9.11, решение пользователя): false — TAP (по умолчанию: тап по MORPH включает и
    /// выключает режим), true — HOLD (режим на выбранной дорожке, пока держат MORPH; отпустили — выключен). SHIFT +
    /// MORPH держат — все дорожки, в обоих режимах. Ключ новый: прежний morphHold значил другое и не читается.
    public var morphHoldMode: Bool {
        get { return more[0].morphHoldMode }
        set { more[0].morphHoldMode = newValue }
    }
    /// SETTINGS → RANDOM (SHIFT + CHORD): случайный ритм ударных и прогрессия — вкл./выкл.; AUTO SWING — Swing
    /// дорожки по стилю ритма; ритм сразу на все ударные дорожки. Стиль — всегда общий (STYLE ALL TRACKS убран 4.11).
    public var randomDrums: Bool {
        get { return more[0].randomDrums }
        set { more[0].randomDrums = newValue }
    }
    public var randomChords: Bool {
        get { return more[0].randomChords }
        set { more[0].randomChords = newValue }
    }
    public var randomSwing: Bool {
        get { return more[0].randomSwing }
        set { more[0].randomSwing = newValue }
    }
    public var randomStepsAll: Bool {
        get { return more[0].randomStepsAll }
        set { more[0].randomStepsAll = newValue }
    }
    /// SETTINGS → RANDOM → SAMPLES: случайный рисунок нарезанного сэмпла (SliceRhythm).
    public var randomSamples: Bool {
        get { return more[0].randomSamples }
        set { more[0].randomSamples = newValue }
    }
    /// SETTINGS → RANDOM → SHOW PART TYPE: в окне CHORD — раздел PART (BASS, LEAD, PAD): тип случайной партии
    /// дорожки, выбор вместо определённого самим.
    public var showPartType: Bool {
        get { return more[0].showPartType }
        set { more[0].showPartType = newValue }
    }
    /// SETTINGS → MIX (S9, действуют с переходами S10): гамма и нота нового проекта при переходе; кроссфейдер
    /// (ON — темп по кроссфейдеру, OFF — темп старого паттерна).
    public var mixKey: Bool {
        get { return more[0].mixKey }
        set { more[0].mixKey = newValue }
    }
    public var mixCrossfader: Bool {
        get { return more[0].mixCrossfader }
        set { more[0].mixCrossfader = newValue }
    }
    public var mixHold: Bool {
        get { return more[0].mixHold }
        set { more[0].mixHold = newValue }
    }
    public var masterHold: Bool {
        get { return more[0].masterHold }
        set { more[0].masterHold = newValue }
    }
    /// SETTINGS → SAMPLER (S11b): загрузка звуков из библиотеки на дорожку снимает её сэмпл-локи (шаги со своим
    /// сэмплом играют звук дорожки своей нотой); пресет-локи остаются.
    public var clearSampleLocks: Bool {
        get { return more[0].clearSampleLocks }
        set { more[0].clearSampleLocks = newValue }
    }
    /// SETTINGS → SAMPLER → WARP TO PROJECT BPM (решение пользователя): у сэмплов с метками варпинга BPM файла всегда
    /// равен темпу проекта и идёт за ним (свой BPM не действует); при входе в WARP у сэмпла без меток и своего BPM
    /// файла BPM файла ставится равным темпу проекта; по умолчанию — нет.
    public var warpProjectBpm: Bool {
        get { return more[0].warpProjectBpm }
        set { more[0].warpProjectBpm = newValue }
    }
    /// SETTINGS → SAMPLER → STRETCH: алгоритм таймстретча RATE в режиме Stretch — NORMAL (фазовый вокодер, по
    /// умолчанию) или BEAT (WSOLA, для ударных лупов).
    public var stretchBeat: Bool {
        get { return more[0].stretchBeat }
        set { more[0].stretchBeat = newValue }
    }
    /// SETTINGS → SAMPLER → PITCH SHIFT и START / END SHIFT (9.11, решение пользователя; прежний PITCH SMOOTH /
    /// SEMITONES убран): как SHIFT даёт ступенчатый ход Pitch (полутоны) и Start / End (доли сэмпла). false — HOLD
    /// (по умолчанию): с зажатой SHIFT поворот ступенчатый; true — TAP: SHIFT + тап по ручке переключает её ход у
    /// дорожки (Params.stepModeId), поворот без SHIFT.
    public var pitchShiftTap: Bool {
        get { return more[0].pitchShiftTap }
        set { more[0].pitchShiftTap = newValue }
    }
    public var startEndShiftTap: Bool {
        get { return more[0].startEndShiftTap }
        set { more[0].startEndShiftTap = newValue }
    }
    /// SETTINGS → RECORD → DRUM STEP PAINT (17.11, решение пользователя): на ударной дорожке палец по шагам ставит
    /// триг на каждом пройденном шаге (выкл. — длинная нота, как на остальных дорожках). По умолчанию ON.
    public var drumPaint: Bool {
        get { return more[0].drumPaint }
        set { more[0].drumPaint = newValue }
    }
    /// Бутерброд → MIDI (S13): вход, обратная связь, ноты.
    public var midi: MidiSettings {
        get { return more[0].midi }
        set { more[0].midi = newValue }
    }
    /// Бутерброд → SYNC (S13e): квант, MIDI-клок, настройки Ableton Link.
    public var sync: SyncSettings {
        get { return more[0].sync }
        set { more[0].sync = newValue }
    }
    /// Режим строк при FIX (кнопки EXPANDED / COMPACT под измерителем аранжировщика): EXPANDED (по умолчанию) — 8
    /// строк на окно, дорожки прокручиваются; COMPACT — все дорожки на высоту окна.
    public var arrangeCompact: Bool {
        get { return more[0].arrangeCompact }
        set { more[0].arrangeCompact = newValue }
    }
    /// SETTINGS → ARRANGE → TRACKS (решение пользователя): FIX (по умолчанию) — высота строк по кнопкам EXPANDED и
    /// COMPACT под измерителем, масштаба по вертикали нет; SCALE — строки масштабируются двумя пальцами по вертикали
    /// (от EXPANDED), кнопок нет.
    public var arrangeScale: Bool {
        get { return more[0].arrangeScale }
        set { more[0].arrangeScale = newValue }
    }
    /// Действующий режим строк: при SCALE — от EXPANDED.
    public var arrangeExpanded: Bool { return arrangeScale || !arrangeCompact }
    /// SETTINGS → ARRANGE → FOLLOW PLAYHEAD (решение пользователя): при игре окно едет за плейхедом.
    public var arrangeFollow: Bool {
        get { return more[0].arrangeFollow }
        set { more[0].arrangeFollow = newValue }
    }
    /// SETTINGS → ARRANGE → ROW REPEATS (решение пользователя): в аранжировку клип строки ложится на длину × повторы
    /// строки (×4 у клипа в такт — блок в 4 такта); выключено — один проход. По умолчанию — да.
    public var arrangeRepeats: Bool {
        get { return more[0].arrangeRepeats }
        set { more[0].arrangeRepeats = newValue }
    }
    /// SETTINGS → APPEARANCE → FX ANIMATION (решение пользователя): картинки FX в окне сэмпла, пока регулируют ручки FX;
    /// по умолчанию — да.
    public var fxPictures: Bool {
        get { return more[0].fxPictures }
        set { more[0].fxPictures = newValue }
    }
    /// SETTINGS → AUDIO ENGINE → BACKGROUND AUDIO: звук играет, когда приложение свёрнуто или экран
    /// заблокирован; по умолчанию — да. Нужен ключ UIBackgroundModes: audio (Info.plist рядом с Package.swift).
    public var backgroundAudio: Bool {
        get { return more[0].backgroundAudio }
        set { more[0].backgroundAudio = newValue }
    }
    /// SETTINGS → AUDIO ENGINE → MULTICORE (17.11): дорожки синта на нескольких ядрах (RenderPool); по умолчанию — да.
    public var multicore: Bool {
        get { return more[0].multicore }
        set { more[0].multicore = newValue }
    }
    /// SETTINGS → APPEARANCE → SCALE: шкала дисплеев окон модулей мастера, dB (48, 32, 16).
    public var displayScale: Int {
        get { return more[0].displayScale }
        set { more[0].displayScale = newValue }
    }
    public static let displayScales: [Int] = [48, 32, 16]
    /// SETTINGS → APPEARANCE → KNOB GROUPS (16.11, решение пользователя): группы ручек сеток 4×4 — строками (false,
    /// по умолчанию) или столбцами (true, как до 8.11). Только раскладка на экране: ручка хранится по группе и месту
    /// (p-lock, LFO/ENV, автоматизация, MIDI KNOB группа.место не меняются).
    public var importedPatternLabels: Bool {
        get { return more[0].importedPatternLabels }
        set { more[0].importedPatternLabels = newValue }
    }

    public var knobColumns: Bool {
        get { return more[0].knobColumns }
        set { more[0].knobColumns = newValue }
    }
    /// Громкость метронома, % (0…200; 100 — прежний уровень).
    public var metronomeVol: Double {
        get { return more[0].metronomeVol }
        set { more[0].metronomeVol = newValue }
    }

    public init() {}

    /// Чтение из JSON: неизвестные и недостающие поля — значения по умолчанию.
    public static func decode(_ data: Data?) -> AppSettings {
        guard let data = data, let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    public func encode() -> Data? {
        return try? JSONEncoder().encode(self)
    }


    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        appearance = c.value("appearance", "SYSTEM")
        pianoOctaves = c.value("pianoOctaves", 1)
        velocity = c.value("velocity", false)
        record = c.value("record", RecordSettings())
        sliceMap = c.value("sliceMap", .chromatic)
        scSends = c.value("scSends", SidechainSends())
        latchFx = c.value("latchFx", false)
        latchMod = c.value("latchMod", false)
        let g: Int = c.value("rollGrid", Roll.gridDef)
        rollGrid = Roll.grids.contains(g) ? g : Roll.gridDef
        rollSound = c.value("rollSound", true)
        levelRelative = c.value("levelRelative", false)
        morphHoldMode = c.value("morphHoldMode", false)
        let mr: Int = c.value("morphReturn", 0)
        morphReturn = mr >= 0 && mr < MorphReturn.beats.count ? mr : 0
        mixKey = c.value("mixKey", true)
        mixCrossfader = c.value("mixCrossfader", true)
        mixHold = c.value("mixHold", false)
        masterHold = c.value("masterHold", false)
        clearSampleLocks = c.value("clearSampleLocks", true)
        warpProjectBpm = c.value("warpProjectBpm", false)
        stretchBeat = c.value("stretchBeat", false)
        pitchShiftTap = c.value("pitchShiftTap", false)
        startEndShiftTap = c.value("startEndShiftTap", false)
        midi = c.value("midi", MidiSettings())
        drumPaint = c.value("drumPaint", true)
        sync = c.value("sync", SyncSettings())
        arrangeCompact = c.value("arrangeCompact", false)
        arrangeRepeats = c.value("arrangeRepeats", true)
        fxPictures = c.value("fxPictures", true)
        backgroundAudio = c.value("backgroundAudio", true)
        multicore = c.value("multicore", true)
        arrangeScale = c.value("arrangeScale", false)
        arrangeFollow = c.value("arrangeFollow", true)
        let ds: Int = c.value("displayScale", 48)
        displayScale = AppSettings.displayScales.contains(ds) ? ds : 48
        knobColumns = c.value("knobColumns", false)
        importedPatternLabels = c.value("importedPatternLabels", true)
        randomDrums = c.value("randomDrums", false)
        randomChords = c.value("randomChords", false)
        randomSwing = c.value("randomSwing", false)
        randomStepsAll = c.value("randomStepsAll", false)
        randomSamples = c.value("randomSamples", false)
        showPartType = c.value("showPartType", false)
        let mv: Double = c.value("metronomeVol", 100)
        metronomeVol = Swift.min(200, Swift.max(0, mv))
    }

    /// Запись — по тем же ключам, что прежде (коробка more в файле не видна).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(appearance, "appearance")
        try c.write(pianoOctaves, "pianoOctaves")
        try c.write(velocity, "velocity")
        try c.write(record, "record")
        try c.write(sliceMap, "sliceMap")
        try c.write(scSends, "scSends")
        try c.write(latchFx, "latchFx")
        try c.write(latchMod, "latchMod")
        try c.write(rollGrid, "rollGrid")
        try c.write(rollSound, "rollSound")
        try c.write(levelRelative, "levelRelative")
        try c.write(morphReturn, "morphReturn")
        try c.write(morphHoldMode, "morphHoldMode")
        try c.write(mixKey, "mixKey")
        try c.write(mixCrossfader, "mixCrossfader")
        try c.write(mixHold, "mixHold")
        try c.write(masterHold, "masterHold")
        try c.write(clearSampleLocks, "clearSampleLocks")
        try c.write(pitchShiftTap, "pitchShiftTap")
        try c.write(startEndShiftTap, "startEndShiftTap")
        try c.write(midi, "midi")
        try c.write(drumPaint, "drumPaint")
        try c.write(sync, "sync")
        try c.write(arrangeCompact, "arrangeCompact")
        try c.write(fxPictures, "fxPictures")
        try c.write(backgroundAudio, "backgroundAudio")
        try c.write(multicore, "multicore")
        try c.write(arrangeRepeats, "arrangeRepeats")
        try c.write(stretchBeat, "stretchBeat")
        try c.write(metronomeVol, "metronomeVol")
        try c.write(arrangeScale, "arrangeScale")
        try c.write(arrangeFollow, "arrangeFollow")
        try c.write(displayScale, "displayScale")
        try c.write(knobColumns, "knobColumns")
        if !importedPatternLabels { try c.write(false, "importedPatternLabels") }
        try c.write(randomDrums, "randomDrums")
        try c.write(randomChords, "randomChords")
        try c.write(randomSwing, "randomSwing")
        try c.write(randomStepsAll, "randomStepsAll")
        try c.write(randomSamples, "randomSamples")
        try c.write(showPartType, "showPartType")
        try c.write(warpProjectBpm, "warpProjectBpm")
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension SidechainSends {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        rev = try c.read(Bool.self, "rev")
        dly = try c.read(Bool.self, "dly")
        drv = try c.read(Bool.self, "drv")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(rev, "rev")
        try c.write(dly, "dly")
        try c.write(drv, "drv")
    }
}
