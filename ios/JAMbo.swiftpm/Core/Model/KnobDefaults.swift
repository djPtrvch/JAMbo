import Foundation

// Свои значения по умолчанию ручек (решение пользователя): SHIFT + удержание ручки — запомнить значение, двойной тап —
// сбросить к нему (уже на нём — к заводскому); SAVE DEFAULT в PRESETS окон модулей мастера — все параметры модуля,
// в PRESETS EQ — полосы EQ дорожки или мастера. Общие для проектов (UserDefaults). Действуют при сбросе, в новом
// проекте (NEW) и на новой дорожке (ADD TRACK); сохранённые проекты не меняются.

public struct KnobDefaults: Codable, Equatable, Sendable {
    /// Ключ «область/id»: звук дорожки — sampler или synthN (у движков одни id с разным смыслом), mod, fx, mst.
    public var values: [String: Double] = [:]
    /// Свой EQ по умолчанию (SAVE DEFAULT в PRESETS EQ): полосы EQ дорожки и EQ мастера; nil — нет своего.
    public var eqTrack: [EqBand?]? = nil
    public var eqMaster: [EqBand?]? = nil
    /// 2 — Filter на всём ходу и тип фильтра (9.11); nil — прежняя двухполярная ручка (переводится при чтении).
    public var filterV: Int? = 2
    public var subWaveV: Int? = 2

    public init() {}

    /// Ничего своего не запомнено.
    public var isEmpty: Bool { return values.isEmpty && eqTrack == nil && eqMaster == nil }

    /// SAVE DEFAULT в PRESETS EQ: полосы EQ мастера или дорожки.
    public mutating func setEq(_ bands: [EqBand?], master: Bool) {
        if master { eqMaster = bands } else { eqTrack = bands }
    }

    /// Полосы по умолчанию как пресет (для Eq.apply).
    static func eqPreset(_ bands: [EqBand?]) -> EqPreset {
        return EqPreset(name: "", bands: bands)
    }

    /// Область ручек звука дорожки.
    public static func soundScope(_ sound: String) -> String {
        if let e = SynthKey.engine(sound) { return "synth\(e)" }
        return "sampler"
    }

    public static func key(_ scope: String, _ id: String) -> String {
        return scope + "/" + id
    }

    /// Вместе со значением ручки запоминается то, от чего зависит его смысл: Dly Time — Dly Sync, Speed — синхронизация LFO,
    /// RATE — режим PTCH / TSTR, Filter — тип фильтра.
    public static func companion(_ id: String) -> String? {
        if id == "dly.time" { return "dly.sync" }
        if id == "rate" { return Params.rateModeId }
        if id == "filter" { return Params.filterTypeId }
        for (l, sid) in Params.lfoSyncIds.enumerated() where id == "lfo\(l + 1).speed" { return sid }
        return nil
    }

    public func value(_ scope: String, _ id: String) -> Double? {
        return values[KnobDefaults.key(scope, id)]
    }

    /// Новая дорожка: звук, MOD, EQ и эффекты её новых клипов.
    public func apply(to t: inout Track) {
        applySound(to: &t)
        for id in Params.modIds + Params.lfoSyncIds {
            if let v = value("mod", id) { t.params[id] = v }
        }
        if let b = eqTrack { t.eq.apply(KnobDefaults.eqPreset(b), tracks: 0) }
        let fx = trackFxValues()
        if !fx.isEmpty {
            for k in t.clips.indices {
                guard let clip = t.clips[k] else { continue }
                t.clips[k]?.fx = (clip.fx ?? [:]).merging(fx) { current, _ in current }
            }
        }
    }

    /// Эффекты новой дорожки или клипа. Duck остаётся общим для проекта.
    func trackFxValues() -> [String: Double] {
        var result: [String: Double] = [:]
        for id in Params.fxIds where Project.trackFx(id) { result[id] = value("fx", id) }
        return result
    }

    /// Ручки звука дорожки (сэмплер или движок синта) — по своим значениям его области.
    public func applySound(to t: inout Track) {
        let scope: String = KnobDefaults.soundScope(t.sample)
        for p in Params.grid(sound: t.sample) where !p.id.isEmpty {
            if let v = value(scope, p.id) { t.params[p.id] = v }
            if p.id == "rate", let m = value(scope, Params.rateModeId) { t.params[Params.rateModeId] = m }
            if p.id == "filter", let m = value(scope, Params.filterTypeId) { t.params[Params.filterTypeId] = m }
        }
    }

    /// Новый проект: FX, мастер и дорожки.
    public func apply(to p: inout Project) {
        for id in Params.fxIds {
            if let v = value("fx", id) { p.fx[id] = v }
        }
        // Ручки MST и параметры модулей мастера (SAVE DEFAULT в PRESETS окон SAT, COMP, CLIP, LIM).
        let ids: [String] = Params.masterGrid.map { $0.id } + MasterChain.ids.map { $0.id }
        for id in ids where !id.isEmpty {
            if let v = value("mst", id) { p.master[id] = v }
        }
        if let b = eqMaster { p.masterEq.apply(KnobDefaults.eqPreset(b), tracks: 0) }
        for i in p.tracks.indices { apply(to: &p.tracks[i]) }
    }

    public func encode() -> Data? {
        return try? JSONEncoder().encode(self)
    }

    public static func decode(_ data: Data?) -> KnobDefaults {
        guard let d = data, var k = try? JSONDecoder().decode(KnobDefaults.self, from: d) else { return KnobDefaults() }
        if k.filterV == nil {
            k.migrateFilter()
            k.filterV = 2
        }
        if (k.subWaveV ?? 0) < 2 {
            let key = KnobDefaults.key(soundScope(SynthKey.key(Jambo.sub)), "harm")
            if let wave = k.values[key] { k.values[key] = SubMigration.value(wave, stepped: k.subWaveV == nil) }
            k.subWaveV = 2
        }
        return k
    }

    /// Прежняя ручка Filter (до 9.11) — тип по её стороне и частота (FilterMigration).
    mutating func migrateFilter() {
        for (key, v) in values where key.hasSuffix("/filter") {
            let type: Int = FilterMigration.soundType(base: v, others: [])
            values[key] = FilterMigration.value(v, type: type)
            values[String(key.dropLast("filter".count)) + Params.filterTypeId] = Double(type)
        }
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension KnobDefaults {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        values = try c.read([String: Double].self, "values")
        eqTrack = try c.readOptional([EqBand?].self, "eqTrack")
        eqMaster = try c.readOptional([EqBand?].self, "eqMaster")
        filterV = try c.readOptional(Int.self, "filterV")
        subWaveV = c.optional("subWaveV")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(values, "values")
        try c.writeOptional(eqTrack, "eqTrack")
        try c.writeOptional(eqMaster, "eqMaster")
        try c.writeOptional(filterV, "filterV")
        try c.writeOptional(subWaveV, "subWaveV")
    }
}
