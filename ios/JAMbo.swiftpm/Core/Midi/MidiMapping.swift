import Foundation

// MIDI-маппинг (S13b): источник (CC или нота на канале) → цель (ручка сетки по
// позиции, нажатие ручки — PRESS, кнопка интерфейса по имени). Хранится в своём устройстве (MidiDevice.mappings).

public enum MidiSourceType: String, Codable, Sendable {
    case cc
    case note
}

/// Источник: CC или нота, канал 0–15, номер 0–127.
public struct MidiSource: Codable, Equatable, Hashable, Sendable {
    public var type: MidiSourceType
    public var ch: Int
    public var num: Int

    public init(type: MidiSourceType, ch: Int, num: Int) {
        self.type = type
        self.ch = ch
        self.num = num
    }

    /// Метка у цели на экране: «CC 20», «N 36».
    public var short: String { return (type == .cc ? "CC " : "N ") + String(num) }
    /// В списке маппингов: «CC 20 · CH 1».
    public var label: String { return (type == .cc ? "CC " : "NOTE ") + "\(num) · CH \(ch + 1)" }
}

/// Цель: ручка сетки 4×4 (позиция 0–15, ряд за рядом), нажатие ручки (S13b, решение пользователя) или кнопка по имени.
public enum MidiTarget: Codable, Equatable, Hashable, Sendable {
    case eq(EqMidiTarget)
    case knob(Int)
    case press(Int)
    case button(String)

    // Запись — как у синтезированной (имя случая и "_0"), но одной общей функцией CaseCoding: объём сборки (18.11).
    public init(from decoder: Decoder) throws {
        let (name, p) = try CaseCoding.decode(decoder)
        switch name {
        case "eq": self = .eq(try p.decode(EqMidiTarget.self, forKey: CaseKey.payload))
        case "knob": self = .knob(try p.decode(Int.self, forKey: CaseKey.payload))
        case "press": self = .press(try p.decode(Int.self, forKey: CaseKey.payload))
        case "button": self = .button(try p.decode(String.self, forKey: CaseKey.payload))
        default: throw CaseCoding.bad(decoder)
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .eq(let t):
            var c = encoder.container(keyedBy: CaseKey.self)
            var p = c.nestedContainer(keyedBy: CaseKey.self, forKey: CaseKey("eq"))
            try p.encode(t, forKey: CaseKey.payload)
        case .knob(let s): try CaseCoding.encode(encoder, "knob", int: s)
        case .press(let s): try CaseCoding.encode(encoder, "press", int: s)
        case .button(let n): try CaseCoding.encode(encoder, "button", string: n)
        }
    }

    /// KNOB строка.место (группа.ручка, как в описании сетки; 8.11 — группы в строках, прежде в столбцах); у нажатия — KNOB 2.1 PRESS.
    public var label: String {
        switch self {
        case .eq(let t): return t.label
        case .knob(let s): return MidiTarget.knobName(s)
        case .press(let s): return MidiTarget.knobName(s) + " PRESS"
        case .button(let n): return n
        }
    }

    static func knobName(_ s: Int) -> String {
        return "KNOB \(s / 4 + 1).\(s % 4 + 1)"
    }

    /// Кроссфейдер перехода MIX (S13, решение пользователя): строка, закреплённая в списке маппингов; по умолчанию GLOBAL.
    public static let crossfader = MidiTarget.button("XFADER")

    /// Ячейки, строки и стрелки сетки паттернов — их маппинги в условии Clip launcher (по умолчанию) или GLOBAL
    /// (запуск паттернов и при закрытой сетке; решение пользователя), без Current page.
    public var isClip: Bool {
        guard case .button(let n) = self else { return false }
        return n.hasPrefix("CLIP ") || n.hasPrefix("ROW ") || n.hasPrefix("GRID ")
    }

    public var eq: EqMidiTarget? {
        if case .eq(let t) = self { return t }
        return nil
    }

    /// Ключ для словарей и хранения состояния toggle.
    public var key: String {
        switch self {
        case .eq(let t): return t.label
        case .knob(let s): return "knob:\(s)"
        case .press(let s): return "press:\(s)"
        case .button(let n): return "btn:" + n
        }
    }
}

/// Тип управления: кнопка (MOMENTARY — пока нажата, TOGGLE — нажатие включает, следующее выключает, LATCH —
/// переключатель на контроллере: 127 — включено, 0 — выключено, кнопка приложения принимает это состояние),
/// ABSOLUTE — значение 0–127, RELATIVE — энкодер шлёт шаги.
public enum MidiControl: String, Codable, CaseIterable, Sendable {
    case momentary
    case toggle
    case latch
    case abs
    case rel

    public var title: String {
        switch self {
        case .momentary: return "Button momentary"
        case .toggle: return "Button toggle"
        case .latch: return "Button latch"
        case .abs: return "Continuous absolute"
        case .rel: return "Continuous relative"
        }
    }
}

/// Как энкодер кодирует шаг: Offset 64 (65 вверх, 63 вниз), 2’s complement (1 вверх, 127 вниз), Signed bit (1 вверх, 65 вниз).
public enum MidiEncoder: String, Codable, CaseIterable, Sendable {
    case offset
    case twos
    case signed

    public func step(_ v: Int) -> Int {
        switch self {
        case .offset: return v - 64
        case .twos: return v < 64 ? v : v - 128
        case .signed: return (v & 64) != 0 ? -(v & 63) : (v & 63)
        }
    }
}

public enum MidiCond: String, Codable, Sendable {
    case global
    case page
    case clip
    case eq
}

/// Страница сетки ручек условия Current page.
public enum MidiPage: String, Codable, CaseIterable, Sendable {
    case track
    case fx
    case mod
    case mix
    case master

    public var title: String { return self == .master ? "MST" : rawValue.uppercased() }
}

/// Место параметра глобального маппинга ручки (решение пользователя, S13): страница и дорожка, где назначили. GLOBAL —
/// всегда этот параметр (громкость T3 в MIX — только она, что бы ни было на экране); у MIX и MST дорожка не важна.
public struct MidiPlace: Codable, Equatable, Hashable, Sendable {
    public var page: MidiPage
    public var track: Int

    public init(page: MidiPage, track: Int) {
        self.page = page
        self.track = track
    }

    /// Сетка ручек показывает этот параметр сейчас.
    public func matches(_ ctx: MidiContext) -> Bool {
        if page != ctx.page { return false }
        return page == .mix || page == .master || track == ctx.track
    }
}

/// Порт обратной связи: выходы своего устройства (standard, по умолчанию; у JAMboPAD — два пэда, два выхода), нет,
/// выход по uniqueID или все выходы контроллера по его имени (прежние маппинги JAMboPAD).
public enum MidiPort: Codable, Equatable, Sendable {
    case standard
    case none
    case device(Int32)
    case devices([Int32])
    case controller(String)

    public var explicitOutputs: [Int32] {
        switch self {
        case .device(let id): return [id]
        case .devices(let ids): return ids
        default: return []
        }
    }

    public static func selectedOutputs(_ ids: Set<Int32>) -> MidiPort {
        if ids.isEmpty { return .none }
        if ids.count == 1, let id = ids.first { return .device(id) }
        return .devices(ids.sorted())
    }

    public init(from decoder: Decoder) throws {
        let (name, p) = try CaseCoding.decode(decoder)
        switch name {
        case "standard": self = .standard
        case "none": self = .none
        case "device": self = .device(try p.decode(Int32.self, forKey: CaseKey.payload))
        case "devices": self = Self.selectedOutputs(Set(try p.decode([Int32].self, forKey: CaseKey.payload)))
        case "controller": self = .controller(try p.decode(String.self, forKey: CaseKey.payload))
        default: throw CaseCoding.bad(decoder)
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .standard: try CaseCoding.encode(encoder, "standard")
        case .none: try CaseCoding.encode(encoder, "none")
        case .device(let id): try CaseCoding.encode(encoder, "device", int: Int(id))
        case .devices(let ids):
            var c = encoder.container(keyedBy: CaseKey.self)
            var p = c.nestedContainer(keyedBy: CaseKey.self, forKey: CaseKey("devices"))
            try p.encode(ids, forKey: CaseKey.payload)
        case .controller(let n): try CaseCoding.encode(encoder, "controller", string: n)
        }
    }
}

/// Что делает нажатие ручки (цель PRESS; строка Action окна MIDI MAP): сброс к значению по умолчанию (как двойной
/// тап, по умолчанию), параметр этой позиции — Max при нажатии, Min при отпускании, или кнопка интерфейса.
public enum MidiPressAction: Codable, Equatable, Sendable {
    case reset
    case param
    case button(String)

    public init(from decoder: Decoder) throws {
        let (name, p) = try CaseCoding.decode(decoder)
        switch name {
        case "reset": self = .reset
        case "param": self = .param
        case "button": self = .button(try p.decode(String.self, forKey: CaseKey.payload))
        default: throw CaseCoding.bad(decoder)
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .reset: try CaseCoding.encode(encoder, "reset")
        case .param: try CaseCoding.encode(encoder, "param")
        case .button(let n): try CaseCoding.encode(encoder, "button", string: n)
        }
    }
}

public struct MidiMapping: Codable, Equatable, Sendable {
    public var src: MidiSource
    public var target: MidiTarget
    public var control: MidiControl = .momentary
    public var enc: MidiEncoder = .offset
    /// Диапазон 0–1: min — при 0, max — при 127 (min > max — инвертировано).
    public var min: Double = 0
    public var max: Double = 1
    /// Вход, с которого слушать: nil — входы устройства, если не выбраны All Devices.
    public var input: Int32? = nil
    public var allInputs: Bool? = nil

    public var usesAllInputs: Bool { input == nil && allInputs == true }
    public var cond: MidiCond = .global
    public var page: MidiPage = .track
    public var port: MidiPort = .standard
    /// Только у цели PRESS.
    public var press: MidiPressAction = .reset
    /// Ручка в условии GLOBAL — параметр этого места (nil — у остальных).
    public var place: MidiPlace? = nil
    /// Устройство (MidiDevice.name); не пишется — маппинги лежат внутри устройства.
    public var dev: String = ""

    public init(src: MidiSource, target: MidiTarget, continuous: Bool) {
        self.src = src
        self.target = target
        self.control = continuous ? .abs : .momentary
    }


    /// Недостающие поля — по умолчанию; без источника или цели — ошибка (маппинг пропускается).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        src = try c.read(MidiSource.self, "src")
        target = try c.read(MidiTarget.self, "target")
        control = c.value("control", .momentary)
        enc = c.value("enc", .offset)
        min = c.value("min", 0)
        max = c.value("max", 1)
        input = c.optional("input")
        allInputs = c.optional("allInputs")
        cond = c.value("cond", .global)
        page = c.value("page", .track)
        port = c.value("port", .standard)
        press = c.value("press", .reset)
        place = c.optional("place")
        if target.isClip && cond == .page { cond = .clip }
    }

    /// Ключ условия: global, clip или page:<страница>.
    public var condKey: String {
        if cond == .eq, let t = target.eq, t.scope != nil { return "eq:band" }
        return cond == .page ? "page:" + page.rawValue : cond.rawValue
    }

    var routingKey: String { target.eq == nil ? condKey : "eq/" + condKey }

    /// Маппинг относится к цели в этом контексте: у глобальной ручки — только на своём месте.
    public func fits(_ ctx: MidiContext) -> Bool {
        guard let p = place else { return true }
        return p.matches(ctx)
    }

    /// Ручка GLOBAL — параметр места ctx; другие условия места не хранят.
    mutating func fixPlace(_ ctx: MidiContext, force: Bool) {
        guard case .knob = target, cond == .global else {
            place = nil
            return
        }
        if force || place == nil { place = MidiPlace(page: ctx.page, track: ctx.track) }
    }

    /// Маппинги делят источник: то же устройство, тот же источник, то же условие и пересекающиеся входы.
    public func clashes(_ o: MidiMapping) -> Bool {
        guard src == o.src && routingKey == o.routingKey else { return false }
        if let a = target.eq, let b = o.target.eq, a.scope != b.scope { return false }
        if usesAllInputs || o.usesAllInputs { return usesAllInputs && o.usesAllInputs }
        guard dev == o.dev else { return false }
        if let a = input, let b = o.input { return a == b }
        // Общая раскладка пэдов допускает более точные маппинги отдельных входов.
        if dev == JamboPad().name, (input == nil) != (o.input == nil) {
            let shared = input == nil ? target : o.target
            if case .button(let name) = shared, MidiSettings.isPadButton(name) { return false }
        }
        return true
    }

    /// Шаг энкодера (RELATIVE) в долях хода ручки: 1/128 на щелчок, с учётом Invert.
    public func relStep(_ v: Int) -> Double {
        let dir: Double = max >= min ? 1 : -1
        return dir * Double(enc.step(v)) / 128
    }

    /// Значение после шага энкодера — в пределах диапазона.
    public func clamp(_ v: Double) -> Double {
        let lo: Double = Swift.min(min, max)
        let hi: Double = Swift.max(min, max)
        return Swift.min(hi, Swift.max(lo, v))
    }

    /// Положение 0–1 входа (ABSOLUTE и кнопки) → значение в диапазоне.
    public func value(at: Double) -> Double {
        return min + at * (max - min)
    }
}

/// Для массива маппингов: ошибочные элементы пропускаются, остальные читаются.
struct LossyMapping: Decodable {
    let value: MidiMapping?

    init(from decoder: Decoder) throws {
        value = try? MidiMapping(from: decoder)
    }
}

/// Ключ записи случаев перечислений: имя случая и "_0" (значение), как у синтезированной Codable.
struct CaseKey: CodingKey {
    let stringValue: String
    var intValue: Int? { return nil }

    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }

    static let payload = CaseKey("_0")
}

/// Запись перечислений со значениями одной функцией вместо синтезированной (у той — свои CodingKeys на каждый
/// случай со всеми соответствиями: объём сборки). Формат прежний: {"knob":{"_0":3}}, {"standard":{}}.
enum CaseCoding {
    static func encode(_ encoder: Encoder, _ name: String, int: Int? = nil, string: String? = nil) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        var n = c.nestedContainer(keyedBy: CaseKey.self, forKey: CaseKey(name))
        if let i = int { try n.encode(i, forKey: CaseKey.payload) }
        if let t = string { try n.encode(t, forKey: CaseKey.payload) }
    }

    /// Имя случая и его значения; ключ должен быть ровно один.
    static func decode(_ decoder: Decoder) throws -> (String, KeyedDecodingContainer<CaseKey>) {
        let c = try decoder.container(keyedBy: CaseKey.self)
        guard c.allKeys.count == 1, let k = c.allKeys.first else { throw bad(decoder) }
        return (k.stringValue, try c.nestedContainer(keyedBy: CaseKey.self, forKey: k))
    }

    static func bad(_ decoder: Decoder) -> Error {
        return DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath,
                                                                 debugDescription: "unknown case"))
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension MidiSource {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        type = try c.read(MidiSourceType.self, "type")
        ch = try c.read(Int.self, "ch")
        num = try c.read(Int.self, "num")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(type, "type")
        try c.write(ch, "ch")
        try c.write(num, "num")
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension MidiPlace {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        page = try c.read(MidiPage.self, "page")
        track = try c.read(Int.self, "track")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(page, "page")
        try c.write(track, "track")
    }
}

extension MidiMapping {
    /// Запись — как прежняя синтезированная, по тем же ключам (общий CaseKey; объём сборки, 18.11).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(src, "src")
        try c.write(target, "target")
        try c.write(control, "control")
        try c.write(enc, "enc")
        try c.write(min, "min")
        try c.write(max, "max")
        try c.writeOptional(input, "input")
        try c.writeOptional(allInputs, "allInputs")
        try c.write(cond, "cond")
        try c.write(page, "page")
        try c.write(port, "port")
        try c.write(press, "press")
        try c.writeOptional(place, "place")
    }
}

/// An EQ mapping follows either one numbered band or the selected band of any project EQ.
public struct EqMidiScope: Codable, Equatable, Hashable, Sendable {
    public let channel: Int
    public let band: Int

    public init(channel: Int, band: Int) {
        self.channel = channel
        self.band = band
    }
}

public struct EqMidiTarget: Codable, Equatable, Hashable, Sendable {
    public let param: EqMidiParam
    public let scope: EqMidiScope?

    public init(_ param: EqMidiParam, scope: EqMidiScope? = nil) {
        self.param = param
        self.scope = scope
    }

    var label: String {
        guard let scope = scope else { return "EQ \(param.rawValue)" }
        let channel = scope.channel == EqSpec.masterChannel ? "MST" : "T\(scope.channel + 1)"
        return "EQ \(param.rawValue) · \(channel) / \(scope.band + 1)"
    }

    func active(in ctx: MidiContext) -> Bool {
        return ctx.eqOpen && (scope == nil || scope == ctx.eqScope)
    }
}

/// Normalized EQ MIDI values. Frequency and Q use the same logarithmic axes as the editor.
public enum EqMidiParam: String, Codable, Hashable, Sendable {
    case type = "TYPE", freq = "FREQ", gain = "GAIN", q = "Q", ms = "M/S", dyn = "DYN"
    case threshold = "THRESHOLD", range = "RANGE"

    private func choices(_ tracks: Int) -> Int? {
        switch self {
        case .type: return EqSpec.typeOrder.count
        case .ms: return EqSpec.msModes.count
        case .dyn: return tracks + 2
        default: return nil
        }
    }

    public func norm(_ band: EqBand, tracks: Int) -> Double? {
        switch self {
        case .type: return Double(EqSpec.typeOrder.firstIndex(of: band.type) ?? 0) / Double(EqSpec.typeOrder.count - 1)
        case .freq: return log(band.freq / EqSpec.freqMin) / log(EqSpec.freqMax / EqSpec.freqMin)
        case .gain: return EqSpec.hasGain(band.type) ? (band.gain + EqSpec.gainMax) / (2 * EqSpec.gainMax) : nil
        case .q: return log(band.q / EqSpec.qMin) / log(EqSpec.qMax / EqSpec.qMin)
        case .ms: return Double(band.ms) / Double(EqSpec.msModes.count - 1)
        case .dyn: return EqSpec.hasGain(band.type) ? Double(band.dyn + 1) / Double(tracks + 1) : nil
        case .threshold: return EqSpec.hasGain(band.type) ? (band.thr - EqSpec.dynThrMin) / -EqSpec.dynThrMin : nil
        case .range: return EqSpec.hasGain(band.type) ? (band.range + EqSpec.dynRangeMax) / (2 * EqSpec.dynRangeMax) : nil
        }
    }

    public func norm(_ input: MidiInput, mapping: MidiMapping, current: Double, tracks: Int) -> Double {
        if case .step(let delta) = input, let n = choices(tracks) {
            return mapping.clamp(current + (delta * 128).rounded() / Double(n - 1))
        }
        if case .step(let delta) = input {
            let step = (delta * 128).rounded() * 0.1
            switch self {
            case .freq:
                let ratio = EqSpec.freqMax / EqSpec.freqMin
                let hz = max(EqSpec.freqMin, EqSpec.freqMin * pow(ratio, current) + step)
                return mapping.clamp(log(hz / EqSpec.freqMin) / log(ratio))
            case .gain: return mapping.clamp(current + step / (2 * EqSpec.gainMax))
            case .q:
                let ratio = EqSpec.qMax / EqSpec.qMin
                let q = max(EqSpec.qMin, EqSpec.qMin * pow(ratio, current) + step)
                return mapping.clamp(log(q / EqSpec.qMin) / log(ratio))
            case .threshold: return mapping.clamp(current + step / -EqSpec.dynThrMin)
            case .range: return mapping.clamp(current + step / (2 * EqSpec.dynRangeMax))
            default: break
            }
        }
        return input.knobValue(mapping, cur: current)
    }

    public func set(_ value: Double, eq: inout Eq, band: Int, tracks: Int) {
        let u = min(1, max(0, value))
        let stop = choices(tracks).map { Int((u * Double($0 - 1)).rounded()) } ?? 0
        switch self {
        case .type: eq.setType(band, EqSpec.typeOrder[stop])
        case .freq: eq.setBand(band, freq: EqSpec.freqMin * pow(EqSpec.freqMax / EqSpec.freqMin, u))
        case .gain: eq.setBand(band, gain: (2 * u - 1) * EqSpec.gainMax)
        case .q: eq.setBand(band, q: EqSpec.qMin * pow(EqSpec.qMax / EqSpec.qMin, u))
        case .ms: eq.setMs(band, stop)
        case .dyn: eq.setDyn(band, stop - 1)
        case .threshold: eq.setDynParams(band, thr: EqSpec.dynThrMin * (1 - u))
        case .range: eq.setDynParams(band, range: (2 * u - 1) * EqSpec.dynRangeMax)
        }
    }
}
