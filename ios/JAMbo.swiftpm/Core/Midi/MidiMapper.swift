import Foundation

// Разбор маппингов (S13b): условия, самое точное из действующих, правка маппинга цели
// (источник ведёт только к одной цели), разбор значения по типу управления. Без CoreMIDI и UI — проверяется тестами.

/// Что на экране сейчас (для условий): открыта ли сетка паттернов и какую страницу показывает сетка ручек.
public struct MidiContext: Equatable, Sendable {
    public var clipOpen: Bool
    public var page: MidiPage
    /// Выбранная дорожка (место глобальных маппингов ручек).
    public var track: Int

    public var eqScope: EqMidiScope?
    public var eqOpen: Bool

    public init(clipOpen: Bool, page: MidiPage, track: Int = 0, eqScope: EqMidiScope? = nil, eqOpen: Bool? = nil) {
        self.clipOpen = clipOpen
        self.page = page
        self.track = track
        self.eqScope = eqScope
        self.eqOpen = eqOpen ?? (eqScope != nil)
    }

    /// Действующие условия, от самого точного: сетка паттернов, страница ручек, global.
    public var conds: [String] {
        var out: [String] = []
        if clipOpen { out.append("clip") }
        out.append("page:" + page.rawValue)
        out.append("global")
        return out
    }

    var routingKeys: [String] {
        let keys = conds
        return eqOpen ? keys.map { "eq/" + $0 } + ["eq/eq:band", "eq/eq"] + keys : keys
    }
}

/// Значение сообщения по маппингу: кнопка (нажата / отпущена), значение в диапазоне (ABSOLUTE) или шаг энкодера.
public enum MidiInput: Equatable, Sendable {
    case button(Bool)
    case value(Double)
    case step(Double)
}

extension MidiSettings {
    /// Маппинг цели: в закреплённом окном MIDI MAP условии (pinned), иначе в самом точном действующем.
    /// dev — только маппинг этого устройства (у цели в каждом устройстве свой).
    public func mapping(for t: MidiTarget, _ ctx: MidiContext, pinned: String? = nil, dev: String? = nil, input: Int32? = nil) -> MidiMapping? {
        let legacyEq = t.eq.map { [$0.scope == nil ? "eq" : "eq:band"] } ?? []
        let conds = pinned.map { [$0] } ?? (ctx.conds + legacyEq)
        let maps: [MidiMapping] = mappings
        for c in conds {
            let matches = maps.filter {
                $0.target == t && $0.condKey == c && $0.fits(ctx) &&
                    (dev == nil || $0.dev == dev) && (input == nil || $0.input == input)
            }
            if let m = matches.first(where: \.usesAllInputs) ?? matches.first { return m }
        }
        return nil
    }

    /// Маппинги источника с этого входа в самом точном действующем условии. mapped — источник назначен хоть где-то
    /// (тогда нота не играет, даже если условие сейчас не действует). Маппинг без своего входа (Input port: Device)
    /// слушает входы своего устройства. All Devices принимает тот же источник с любого входа.
    public func resolve(_ src: MidiSource, input: Int32, owners: [String]? = nil, _ ctx: MidiContext) -> (mapped: Bool, active: [MidiMapping]) {
        let all: [MidiMapping] = mappings.filter { m in
            guard m.src == src else { return false }
            if m.usesAllInputs { return true }
            if let i = m.input { return i == input }
            return owners.map { $0.contains(m.dev) } ?? true
        }
        if all.isEmpty { return (false, []) }
        for c in ctx.routingKeys {
            let maps: [MidiMapping] = all.filter { $0.routingKey == c && ($0.target.eq?.active(in: ctx) ?? true) }
            if let exact = maps.last(where: { $0.input == input }) { return (true, [exact]) }
            // Импортированные профили могут пересекаться. Один вход вызывает одну цель.
            if let matching = maps.last(where: \.usesAllInputs) ?? maps.last { return (true, [matching]) }
        }
        return (true, [])
    }

    /// Один диапазон CC для обоих JAMboPAD. Собственное назначение всегда имеет приоритет.
    public func sharedPadTarget(_ src: MidiSource, peers: [(Int32, [String])], _ ctx: MidiContext) -> String? {
        var targets: Set<String> = []
        for (input, ports) in peers {
            var owners = ports
            let pad = JamboPad().name
            if !owners.contains(pad) { owners.append(pad) }
            let match = resolve(src, input: input, owners: owners, ctx)
            guard let m = match.active.first, m.input == input,
                  case .button(let name) = m.target, Self.isPadButton(name) else { continue }
            targets.insert(name)
        }
        return targets.count == 1 ? targets.first : nil
    }

    public static func isPadButton(_ name: String) -> Bool {
        for prefix in ["STEP ", "MUTE ", "T"] where name.hasPrefix(prefix) {
            if let index = Int(name.dropFirst(prefix.count)), (1...16).contains(index) { return true }
        }
        return false
    }

    /// Условие нового маппинга: ячейки и строки сетки — Clip launcher (или GLOBAL, закреплённое окном); кроссфейдер —
    /// Global; закреплённое окном; в сетке паттернов — Clip launcher, иначе Global.
    func defaultCond(_ t: MidiTarget, _ ctx: MidiContext, pinned: String?) -> (MidiCond, MidiPage) {
        if t.isClip { return (pinned == "global" ? .global : .clip, ctx.page) }
        if t == MidiTarget.crossfader && pinned == nil { return (.global, ctx.page) }
        if let p = pinned {
            if p.hasPrefix("page:"), let page = MidiPage(rawValue: String(p.dropFirst(5))) { return (.page, page) }
            if t.eq != nil && p == "eq:band" { return (.eq, ctx.page) }
            if let c = MidiCond(rawValue: p) { return (c, ctx.page) }
        }
        if t.eq != nil { return (ctx.clipOpen ? .clip : .page, ctx.page) }
        return (ctx.clipOpen ? .clip : .global, ctx.page)
    }

    /// Первый свободный CC на канале 1 (новый маппинг из окна MIDI MAP).
    public func freeSource() -> MidiSource {
        let maps: [MidiMapping] = mappings
        var n: Int = 0
        while n < 128 {
            let src = MidiSource(type: .cc, ch: 0, num: n)
            if !maps.contains(where: { $0.src == src }) { return src }
            n += 1
        }
        return MidiSource(type: .cc, ch: 0, num: 0)
    }

    /// Устройство черновика: первое включённое (нет — новое своё MY DEVICE).
    var draftDev: String {
        return devices.first { $0.on }?.name ?? "MY DEVICE"
    }

    /// Черновик маппинга цели без маппинга (окно MIDI MAP до первой правки).
    public func draft(_ t: MidiTarget, continuous: Bool, _ ctx: MidiContext, pinned: String? = nil) -> MidiMapping {
        var m = MidiMapping(src: freeSource(), target: t, continuous: continuous)
        m.dev = draftDev
        let (c, p) = defaultCond(t, ctx, pinned: pinned)
        m.cond = c
        m.page = p
        return m
    }

    /// Изменить маппинг цели (LEARN, окно MIDI MAP): правка поверх нынешнего маппинга (или черновика). У цели в одном
    /// условии один маппинг; источник, занятый другой целью в том же условии, переходит к этой. Возвращает ключ
    /// условия получившегося маппинга.
    @discardableResult
    public mutating func update(_ t: MidiTarget, continuous: Bool, _ ctx: MidiContext, pinned: String? = nil,
                                dev: String? = nil, input: Int32? = nil, _ change: (inout MidiMapping) -> Void) -> String {
        let cur: MidiMapping? = mapping(for: t, ctx, pinned: pinned, dev: dev, input: input)
        var m: MidiMapping = cur ?? draft(t, continuous: continuous, ctx, pinned: pinned)
        change(&m)
        m.target = t
        if t.isClip && m.cond == .page { m.cond = .clip }
        m.fixPlace(ctx, force: false)
        let all: [MidiMapping] = mappings
        let curIndex: Int? = cur.flatMap { c in all.firstIndex(where: { $0 == c }) }
        let perInput: Bool
        if case .button(let name) = t { perInput = Self.isPadButton(name) }
        else { perInput = false }
        var kept: [MidiMapping] = []
        var i: Int = 0
        while i < all.count {
            let x: MidiMapping = all[i]
            let sameInput = x.usesAllInputs == m.usesAllInputs && (!perInput && input == nil || x.input == m.input)
            let mine = x.target == t && (i == curIndex || (sameInput && x.condKey == m.condKey && x.place == m.place && x.dev == m.dev))
            if !mine && !x.clashes(m) { kept.append(x) }
            i += 1
        }
        kept.append(m)
        mappings = kept
        return m.condKey
    }

    /// LEARN: движение контроллера назначает источник цели и устройство входа (dev) (тип управления, диапазон и порт остаются; у новой —
    /// по виду сообщения: CC на непрерывную цель — ABSOLUTE, иначе — кнопка).
    public mutating func learn(_ t: MidiTarget, src: MidiSource, input: Int32, dev: String? = nil, continuous: Bool,
                               _ ctx: MidiContext, pinned: String? = nil) {
        let matchInput: Int32?
        if case .button(let name) = t, Self.isPadButton(name) { matchInput = input }
        else { matchInput = nil }
        let had = mapping(for: t, ctx, pinned: pinned, dev: dev, input: matchInput) != nil
        update(t, continuous: continuous, ctx, pinned: pinned, dev: dev, input: matchInput) { m in
            m.src = src
            m.input = input
            if let d = dev { m.dev = d }
            if !had { m.control = continuous && src.type == .cc ? .abs : .momentary }
            // LEARN на экране — параметр, который сейчас показывает ручка.
            m.fixPlace(ctx, force: true)
        }
    }

    /// APPLY TO ALL PAGES (решение пользователя): маппинги 16 ручек (только .knob) в условии Current page страницы
    /// page — копией на все остальные страницы сетки ручек (TRACK, FX, MOD, MIX, MST), с теми же источником, типом,
    /// диапазоном и портами. Ручка на каждой странице управляет параметром своей позиции на этой странице. Копия
    /// заменяет маппинг той же ручки на странице и маппинги других целей с тем же источником в её условии.
    /// Возвращает число скопированных ручек.
    @discardableResult
    public mutating func applyKnobsToAllPages(from page: MidiPage, device: String? = nil,
                                               track: Int? = nil) -> Int {
        let source = mappings.filter { m in
            guard case .knob = m.target, device == nil || m.dev == device else { return false }
            if m.cond == .page { return m.page == page }
            guard m.cond == .global, let track else { return false }
            guard let place = m.place else { return true }
            return place.matches(MidiContext(clipOpen: false, page: page, track: track))
        }
        return applyToAllPages(source, from: page)
    }

    /// Copies the EQ controls assigned on this page, including Global fallbacks, as Current page mappings.
    @discardableResult
    public mutating func applyEqToAllPages(from page: MidiPage, device: String) -> Int {
        let assigned = mappings.filter { $0.target.eq != nil && $0.target.eq?.scope == nil && $0.dev == device }
        let source = assigned.filter { m in
            if m.cond == .page { return m.page == page }
            if m.cond == .global { return true }
            return m.cond == .eq && !assigned.contains {
                $0.cond == .global && $0.target == m.target && $0.usesAllInputs == m.usesAllInputs
            }
        }
        return applyToAllPages(source, from: page)
    }

    private mutating func applyToAllPages(_ source: [MidiMapping], from page: MidiPage) -> Int {
        let assigned = source.filter { m in
            m.cond == .page || !source.contains {
                $0.cond == .page && $0.target == m.target && $0.dev == m.dev && $0.usesAllInputs == m.usesAllInputs
            }
        }
        var result = mappings
        for pg in MidiPage.allCases {
            for k in assigned where pg != page || k.cond != .page {
                var copy = k
                copy.cond = .page
                copy.page = pg
                copy.place = nil
                result.removeAll { x in
                    (x.target == copy.target && x.condKey == copy.condKey && x.dev == copy.dev &&
                        x.usesAllInputs == copy.usesAllInputs) || x.clashes(copy)
                }
                result.append(copy)
            }
        }
        mappings = result
        return assigned.count
    }

    /// Разворачивает последовательный ряд Note/CC по всем позициям группы.
    @discardableResult
    public mutating func applyNumberedButtons(_ mapping: MidiMapping, prefix: String, index: Int, count: Int) -> Bool {
        let first = mapping.src.num - index + 1
        guard first >= 0, first + count <= 128 else { return false }
        var result = mappings
        for i in 0..<count {
            var copy = mapping
            copy.target = .button(prefix + String(i + 1))
            copy.src.num = first + i
            result.removeAll { x in
                (x.target == copy.target && x.condKey == copy.condKey && x.dev == copy.dev &&
                    x.input == copy.input && x.usesAllInputs == copy.usesAllInputs)
                    || x.clashes(copy)
            }
            result.append(copy)
        }
        mappings = result
        return true
    }

    /// Снять маппинг цели в нынешнем контексте (UNMAP).
    public mutating func unmap(_ t: MidiTarget, _ ctx: MidiContext, pinned: String? = nil, input: Int32? = nil) {
        guard let cur = mapping(for: t, ctx, pinned: pinned, input: input), let i = mappings.firstIndex(of: cur) else { return }
        mappings.remove(at: i)
    }
}

/// Состояния TOGGLE по целям (включено ли) — живут, пока не изменились маппинги.
public struct MidiToggles: Sendable {
    private var on: [String: Bool] = [:]

    public init() {}

    public mutating func reset() {
        on = [:]
    }

    /// Значение сообщения. isCc — CC (иначе нота); value — CC или сила ноты; press — нажатие (CC ≥ 64, Note On).
    /// Кнопочные типы (и ноты): MOMENTARY и LATCH — нажата / отпущена (у LATCH это состояние переключателя
    /// контроллера); TOGGLE — нажатие переключает, отпускание не важно (nil).
    public mutating func input(_ m: MidiMapping, isCc: Bool, value: Int, press: Bool) -> MidiInput? {
        let button: Bool = m.control == .momentary || m.control == .toggle || m.control == .latch || !isCc
        if !button {
            if m.control == .abs { return .value(m.value(at: Double(value) / 127)) }
            return .step(m.relStep(value))
        }
        if m.control != .toggle { return .button(press) }
        if !press { return nil }
        let k: String = m.target.key
        let state: Bool = !(on[k] ?? false)
        on[k] = state
        return .button(state)
    }
}

extension MidiInput {
    /// На кнопке: нажатия и отпускания по порядку. ABSOLUTE — как MOMENTARY (press — CC ≥ 64); RELATIVE — шаг вверх
    /// жмёт и отпускает.
    public func presses(press: Bool) -> [Bool] {
        switch self {
        case .button(let s): return [s]
        case .value: return [press]
        case .step(let d): return d > 0 ? [true, false] : []
        }
    }

    /// На непрерывной цели (ручка, темп): новое значение 0–1 из нынешнего cur. Кнопочные типы — края диапазона.
    public func knobValue(_ m: MidiMapping, cur: Double) -> Double {
        switch self {
        case .button(let s): return s ? m.max : m.min
        case .value(let v): return v
        case .step(let d): return m.clamp(cur + d)
        }
    }
}


/// Перед изменением глубины абсолютный контроллер должен подойти к текущему значению или пересечь его.
public struct MidiPickup: Sendable {
    private var previous: Double? = nil
    private var acquired = false

    public init() {}

    public mutating func accept(_ value: Double, target: Double, tolerance: Double) -> Bool {
        if acquired { return true }
        let crossed = previous.map { ($0 < target && value > target) || ($0 > target && value < target) } ?? false
        acquired = abs(value - target) <= tolerance || crossed
        previous = value
        return acquired
    }
}
