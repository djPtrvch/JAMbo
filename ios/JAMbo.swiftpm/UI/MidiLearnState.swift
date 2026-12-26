import Core
import CoreGraphics
import Foundation
import Observation

/// Страница окна MIDI MAP: главная (строки) или выбор на месте списка.
enum MidiMapPage: Equatable {
    case main
    case port
    case event
    case control
    case encoder
    case channel
    case range
    case feedback
    case cond
    case action

    var title: String {
        switch self {
        case .main: return "MIDI map"
        case .port: return "Input port"
        case .event: return "Event type"
        case .control: return "Control type"
        case .encoder: return "Encoder"
        case .channel: return "Channel"
        case .range: return "Range"
        case .feedback: return "Feedback port"
        case .cond: return "Condition"
        case .action: return "Action"
        }
    }
}

/// MIDI LEARN (S13b) и окно MIDI MAP (S13c): режим, выбранная цель, TURN / PRESS (что выбирает тап по ручке),
/// последний источник; окно — цель, закреплённое условие, страница, положение (до перезапуска); открытое устройство меню MIDI.
@Observable
final class MidiLearnState {
    // Свойства простых типов — вручную, без макроса (как в AppModel, AppModelObserved.swift; S14, объём сборки).
    private func put<T>(_ slot: ReferenceWritableKeyPath<MidiLearnState, T>, _ value: T, _ notify: Bool) {
        if notify {
            _$observationRegistrar.willSet(self, keyPath: slot)
            self[keyPath: slot] = value
            _$observationRegistrar.didSet(self, keyPath: slot)
        } else {
            self[keyPath: slot] = value
        }
    }

    @ObservationIgnored private var _on: Bool = false
    var on: Bool {
        get { access(keyPath: \._on); return _on }
        set { put(\._on, newValue, observedChanged(_on, newValue)) }
    }
    @ObservationIgnored private var _target: MidiTarget? = nil
    var target: MidiTarget? {
        get { access(keyPath: \._target); return _target }
        set { put(\._target, newValue, observedChanged(_target, newValue)) }
    }
    @ObservationIgnored private var _press: Bool = false
    var press: Bool {
        get { access(keyPath: \._press); return _press }
        set { put(\._press, newValue, observedChanged(_press, newValue)) }
    }
    @ObservationIgnored private var _last: String = ""
    var last: String {
        get { access(keyPath: \._last); return _last }
        set { put(\._last, newValue, observedChanged(_last, newValue)) }
    }
    /// Открытая вкладка меню MIDI.
    @ObservationIgnored private var _tab: MidiTab = .general
    var tab: MidiTab {
        get { access(keyPath: \._tab); return _tab }
        set { put(\._tab, newValue, observedChanged(_tab, newValue)) }
    }
    /// Окно MIDI MAP: цель (nil — закрыто), условие, маппинг которого правит окно, страница, положение.
    @ObservationIgnored private var _mapTarget: MidiTarget? = nil
    var mapTarget: MidiTarget? {
        get { access(keyPath: \._mapTarget); return _mapTarget }
        set { put(\._mapTarget, newValue, observedChanged(_mapTarget, newValue)) }
    }
    var mapInput: Int32? = nil

    @ObservationIgnored private var _pinned: String? = nil
    var pinned: String? {
        get { access(keyPath: \._pinned); return _pinned }
        set { put(\._pinned, newValue, observedChanged(_pinned, newValue)) }
    }
    @ObservationIgnored private var _mapPage: MidiMapPage = .main
    var mapPage: MidiMapPage {
        get { access(keyPath: \._mapPage); return _mapPage }
        set { put(\._mapPage, newValue, observedChanged(_mapPage, newValue)) }
    }
    @ObservationIgnored private var _mapPos: CGPoint? = nil
    var mapPos: CGPoint? {
        get { access(keyPath: \._mapPos); return _mapPos }
        set { put(\._mapPos, newValue, observedChanged(_mapPos, newValue)) }
    }
    /// Окно открыто из списка маппингов — после закрытия снова меню MIDI (reopenMenu ловит экран).
    @ObservationIgnored private var _mapBack: Bool = false
    var mapBack: Bool {
        get { access(keyPath: \._mapBack); return _mapBack }
        set { put(\._mapBack, newValue, observedChanged(_mapBack, newValue)) }
    }
    @ObservationIgnored private var _reopenMenu: Bool = false
    var reopenMenu: Bool {
        get { access(keyPath: \._reopenMenu); return _reopenMenu }
        set { put(\._reopenMenu, newValue, observedChanged(_reopenMenu, newValue)) }
    }
    /// MIDI → DEVICES: открытая страница устройства (nil — список).
    @ObservationIgnored private var _device: String? = nil
    var device: String? {
        get { access(keyPath: \._device); return _device }
        set { put(\._device, newValue, observedChanged(_device, newValue)) }
    }
    /// IMPORT устройства: выбор файла (общий fileImporter RootView), файл с занятым именем — вопрос REPLACE / ADD COPY,
    /// итог (ошибки) — окно с OK; EXPORT — файл для окна сохранения в «Файлы».
    @ObservationIgnored var importing: Bool = false
    @ObservationIgnored private var _pending: MidiDevice? = nil
    var pending: MidiDevice? {
        get { access(keyPath: \._pending); return _pending }
        set { put(\._pending, newValue, observedChanged(_pending, newValue)) }
    }
    @ObservationIgnored private var _note: String? = nil
    var note: String? {
        get { access(keyPath: \._note); return _note }
        set { put(\._note, newValue, observedChanged(_note, newValue)) }
    }
    @ObservationIgnored private var _exported: URL? = nil
    var exported: URL? {
        get { access(keyPath: \._exported); return _exported }
        set { put(\._exported, newValue, observedChanged(_exported, newValue)) }
    }
    /// JAMboPAD: настройка MIDI OUT подключённых пэдов по стороне (0 RIGHT, 1 LEFT) — из ответа HELLO и после
    /// своих правок; нет стороны — пэд не подключён (или не ответил).
    @ObservationIgnored private var _pads: [Int: PadOut] = [:]
    var pads: [Int: PadOut] {
        get { access(keyPath: \._pads); return _pads }
        set { put(\._pads, newValue, observedChanged(_pads, newValue)) }
    }
    /// Переименование устройства (системное окно ввода).
    @ObservationIgnored private var _renaming: String? = nil
    var renaming: String? {
        get { access(keyPath: \._renaming); return _renaming }
        set { put(\._renaming, newValue, observedChanged(_renaming, newValue)) }
    }
    /// Последний тап по цели в LEARN (двойной — окно MIDI MAP).
    @ObservationIgnored var lastTap: (target: MidiTarget, at: Double)? = nil
}

/// Режим 3,5 мм MIDI OUT и передача собственных сообщений пэда.
struct PadOut: Equatable {
    var thru: Int
    var controls: Bool
    /// Версия прошивки (major << 16 | minor << 8 | patch; 0 — неизвестна).
    var version: Int = 0

    /// Прошивка умеет DIN_OUT — разъём пэда можно выбрать выходом нот.
    var jack: Bool { return version >= JamboPad.dinOutVersion }
}

/// Ход маппингов вне интерфейса: состояния TOGGLE, нажатые MIDI-кнопки (отпускание — той же кнопке), жест энкодера.
struct MidiButtonInput: Hashable {
    let endpoint: Int32
    let message: MidiSource
}

struct PadPage: Equatable {
    let channel: Channel
    let trackID: Int
    let slot: Int
    let block: Int?
    let page: Int
}

enum MidiStepKey: Hashable {
    case input(MidiButtonInput)
    case virtual(String)

    var endpoint: Int32? {
        if case .input(let key) = self { return key.endpoint }
        return nil
    }
}

struct MidiStepPress {
    let index: Int
    let at: Double
    let page: PadPage
    var consumed = false
}

struct MidiPreviewRange: Equatable {
    let context: PagePreviewContext
    let range: ClosedRange<Int>
}

struct MidiPageTap {
    let row: Int
    let selection: MidiPreviewRange?
    let context: PagePreviewContext
    let count: Int
    let at: Double
}

struct MidiPagePress {
    let context: PagePreviewContext
    let at: Double
    var held = false
}

struct MidiStepCopy {
    let index: Int
    let tapIndex: Int
    let page: PadPage
    let old: Step
    let copied: Step
}

struct MidiAssignmentInput: Hashable {
    let track: Int
    let parameter: String
    let source: Int
    let midi: MidiSource
}

struct MidiRuntime {
    var eqPickup: [MidiSource: (scope: EqMidiScope, target: MidiTarget, pickup: MidiPickup)] = [:]
    var toggles = MidiToggles()
    /// Последний применённый абсолютный CC для подавления коротких пачек дублей.
    var absoluteCC: (key: MidiButtonInput, mapping: MidiMapping, context: MidiContext, value: Int, at: Double)?
    var publishedTempo: Double?
    var down: Set<String> = []
    var noteInputs: Set<MidiButtonInput> = []
    var heldInputs: [MidiButtonInput: String] = [:]
    var padEqLights: [UInt8] = []
    var padBluetoothInputs: Set<Int32> = []
    var padKeys: [Int32: MidiSource] = [:]
    var padShortcutMode: UInt8?
    var widthPickup: [MidiSource: MidiPickup] = [:]
    var gesture: DispatchWorkItem? = nil
    /// Чей поворот идёт (энкодер) — другой начинает новую запись UNDO.
    var gestureKey: String = ""
    /// STEP n: момент нажатия по индексу шага (быстрое отпускание ставит или снимает триг).
    var stepDown: [MidiStepKey: MidiStepPress] = [:]
    var lengthCopies: [Int32: MidiStepCopy] = [:]
    var cellDown: [String: (trackID: Int, slot: Int, hold: DispatchWorkItem)] = [:]
    var pagesDown: [Int: MidiPagePress] = [:]
    var pageTap: MidiPageTap? = nil
    var chordPressedAt: Double?
    /// Последнее нажатие ручки по позиции (двойное — двойной тап).
    var pressTap: [Int: KnobTap] = [:]
    /// Незавершённое SHIFT + нажатие ручки в режиме TOUCH.
    var pressShift: [Int: KnobShiftPress] = [:]
    /// Обратная связь (S13d): отправленные значения, последнее сообщение с источника (без эха), поколение выходов MidiHost.
    var feedback = MidiFeedback()
    var feedbackHold: [MidiSource: Double] = [:]
    var assignmentPickup: [MidiAssignmentInput: MidiPickup] = [:]
    var feedbackGen: Int = -1
    /// Контроллеры (JAMboPAD): отправленное состояние и поколение выходов при отправке.
    var padProject: [UInt8] = []
    var padChannelLight: JamboPad.ChannelLight = .track
    var padTrackFlashes: [UInt8] = []
    var padSoloResetOutputs: Set<Int32> = []
    var padPage: PadPage? = nil
    var padContext: UInt8 = 0
    var scaleSent = false
    var controllerState: ControllerState? = nil
    var controllerGen: Int = -1
    /// Сторона пэда по uniqueID выхода (из ответа HELLO на входе той же сущности).
    var padSide: [Int32: Int] = [:]
    var padInputSide: [Int32: Int] = [:]
    var lengthBlocked: Set<Int32> = []
    /// MIDI-клок (S13e): SEND — планировщик; RECEIVE — входящий клок, шаг последней поправки фазы, игра на
    /// прошлом кадре (старт своей кнопкой — шаг 0 на ближайшем тике).
    var clockPlan = ClockPlan()
    var clockLastTickSent: Double?
    var clockPending: [ClockPlan.Event] = []
    var clockFollowOffset: Double?
    var follower = ClockFollower()
    /// Вход, с которого пришёл последний тик клока (RECEIVE; при одновременной отдаче клок на это устройство не уходит).
    var clockSource: Int32 = 0
    var clockRefStep: Int = -1
    var clockWasPlaying: Bool = false
    /// AudioHost.restarts при последней привязке шагов к клоку.
    var clockAudioRestarts: Int = 0
}
