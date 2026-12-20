import Foundation

// Единая таблица параметров: подписи ручек, диапазоны, значения по умолчанию, форматы.
// Меняем подписи и диапазоны только здесь.

public enum KnobKind: Sendable {
    case smooth
    case stepped
}

/// Класс, а не структура (1.11, облегчение сборки): описание копируется во многих видах и функциях; копия класса —
/// одна ссылка. Поля неизменяемые — поведение то же. В колбэке не используется (там — ModScale).
public final class ParamDef: @unchecked Sendable {
    public let id: String
    public let label: String
    public let kind: KnobKind
    public let min: Double
    public let max: Double
    public let def: Double
    /// Степенная шкала от нуля: значение = min + (max − min)·n^curve.
    public let curve: Double?
    /// Экспоненциальная шкала (частоты).
    public let exp: Bool
    /// Дуга от центра (Pan, Pitch, Filter).
    public let bipolar: Bool
    /// Подписи пунктов ступенчатой ручки (значение = индекс).
    public let options: [String]
    /// Пункты ступенчатой ручки с непрерывным значением (WAVE у ANALOG): значение — середина
    /// пункта на min…max.
    public let steps: Int?
    /// Шаг значения (0,1 dB у мастера).
    public let step: Double?
    /// Последняя доля хода — AUTO (значение MasterChain.autoValue); шкала до неё — как обычно.
    public let autoTop: Double?
    /// Первая доля хода — OFF (значение 0); шкала после неё — как обычно.
    public let offBottom: Double?
    /// P-lock на ручку не ставится (ручки мастера): с зажатым шагом крутится само значение.
    public let noLock: Bool
    public let format: (Double) -> String

    public init(id: String, label: String, kind: KnobKind = .smooth, min: Double, max: Double, def: Double,
                curve: Double? = nil, exp: Bool = false, bipolar: Bool = false, options: [String] = [], steps: Int? = nil,
                step: Double? = nil, autoTop: Double? = nil, offBottom: Double? = nil, noLock: Bool = false,
                format: @escaping (Double) -> String) {
        self.id = id
        self.label = label
        self.kind = kind
        self.min = min
        self.max = max
        self.def = def
        self.curve = curve
        self.exp = exp
        self.bipolar = bipolar
        self.options = options
        self.steps = steps
        self.step = step
        self.autoTop = autoTop
        self.offBottom = offBottom
        self.noLock = noLock
        self.format = format
    }

    /// Та же шкала без AUTO, OFF и шага.
    private var plain: ParamDef {
        return ParamDef(id: id, label: label, kind: kind, min: min, max: max, def: def, curve: curve, exp: exp,
                        bipolar: bipolar, options: options, steps: steps, format: format)
    }

    /// Значение → положение ручки 0…1.
    public func toNorm(_ value: Double) -> Double {
        let v = Params.effectiveDuckValue(id, value)
        if let o = offBottom { return v <= 0 ? 0 : o + (1 - o) * plain.toNorm(Swift.max(min, v)) }
        if let a = autoTop { return v >= MasterChain.autoValue ? 1 : (1 - a) * plain.toNorm(Swift.min(max, v)) }
        if exp { return log(v / min) / log(max / min) }
        let lin: Double = Swift.min(1, Swift.max(0, (v - min) / (max - min)))
        // Пункты ступенчатой ручки — от начала хода до конца: первый — 0, последний — 1 (решение пользователя;
        // значение — середина пункта).
        if let s = steps { return s > 1 ? Double(Params.stepIndex(lin, s)) / Double(s - 1) : 0 }
        if let c = curve { return pow(lin, 1 / c) }
        return lin
    }

    /// Положение ручки 0…1 → значение (ступенчатые округляются).
    public func fromNorm(_ n0: Double) -> Double {
        let n: Double = Swift.min(1, Swift.max(0, n0))
        if let o = offBottom { return n < o ? 0 : plain.fromNorm((n - o) / (1 - o)) }
        if let a = autoTop { return n >= 1 - a ? MasterChain.autoValue : plain.fromNorm(n / (1 - a)) }
        if let st = step { return (plain.fromNorm(n) / st).rounded() * st }
        if let s = steps {
            let i: Int = s > 1 ? Int((n * Double(s - 1)).rounded()) : 0
            return min + (Double(i) + 0.5) / Double(s) * (max - min)
        }
        if kind == .stepped { return (n * (max - min)).rounded() + min }
        if exp { return min * pow(max / min, n) }
        if let c = curve { return min + pow(n, c) * (max - min) }
        return min + n * (max - min)
    }
}

public enum Fmt {
    public static func pct(_ v: Double) -> String { return "\(Int(v.rounded()))%" }

    public static func ms(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.2fs", v / 1000) }
        return "\(Int(v.rounded()))ms"
    }

    public static func hz(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.1fk", v / 1000) }
        if v >= 100 { return "\(Int(v.rounded()))" }
        return String(format: "%.1f", v)
    }

    /// Частота ручки Filter (9.11): 0…100 — 20 Гц … 20 кГц по экспоненте, у всех типов одна шкала.
    public static func filterHz(_ v: Double) -> Double {
        return 20 * pow(1000, Swift.min(100, Swift.max(0, v)) / 100)
    }

    /// Фильтр открыт (выключен): LP и LADDER — у правого края, HP — у левого; у BP — никогда.
    public static func filterOpen(_ v: Double, type: Int) -> Bool {
        if type == FilterType.hp { return v <= 0.5 }
        if type == FilterType.bp || type == FilterType.diode { return false }
        return v >= 99.5
    }

    /// Значение ручки Filter по типу фильтра: «LP 1.2k», открытый — «LP OFF».
    public static func filter(_ v: Double, type: Int) -> String {
        let name: String = FilterType.names[Swift.min(FilterType.names.count - 1, Swift.max(0, type))]
        if filterOpen(v, type: type) && type != FilterType.ladder { return name + " OFF" }
        return name + " " + hz(filterHz(v))
    }

    public static func pan(_ v: Double) -> String {
        let r = Int(v.rounded())
        if r == 0 { return "C" }
        return r < 0 ? "L\(-r)" : "R\(r)"
    }

    public static func pitch(_ v: Double) -> String {
        return (v > 0 ? "+" : "") + String(format: "%.1fst", v)
    }
}

public enum Params {
    public static let stepsPerPage = 16
    public static let maxPages = 8
    public static let trackCount = 8
    /// Строк сетки паттернов (ячеек в столбце); на экране — gridRows.
    public static let patternSlots = 16
    public static let gridRows = 8
    public static let maxTracks = 16
    public static let bpmMin = 40.0
    public static let bpmMax = 240.0
    /// Сэмпл звучит в исходной высоте на C3.
    public static let sampleRoot = 48
    /// Громкость дорожки в микшере, dB: от тишины (−∞ на минимуме) до 0 dB, по умолчанию −10.
    public static let volMin = -60.0
    public static let volDef = -10.0

    /// Громкость (dB) → усиление; на минимуме — 0.
    public static func volGain(_ db: Double) -> Double {
        return db <= volMin + 0.05 ? 0 : pow(10, db / 20)
    }

    public static func volText(_ v: Double) -> String {
        return v <= volMin + 0.05 ? "−∞\ndB" : String(format: "%.1f\ndB", v)
    }

    /// Ручки микшера (MIX): громкости дорожек 1…16 (id mix.vol1…16), несуществующие — серые.
    public static let mixGrid: [ParamDef] = (0..<16).map { i in
        ParamDef(id: "mix.vol\(i + 1)", label: "\(i + 1)", min: volMin, max: 0, def: volDef, format: volText)
    }
    /// Дорожка ручки громкости MIX по id (mix.vol1 → 0), иначе nil.
    public static func mixTrack(_ id: String) -> Int? {
        guard id.hasPrefix("mix.vol"), let n = Int(id.dropFirst(7)), n >= 1 && n <= 16 else { return nil }
        return n - 1
    }
    public static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public static func noteName(_ n: Int) -> String {
        let octave = Int((Double(n) / 12).rounded(.down)) - 1
        return noteNames[((n % 12) + 12) % 12] + "\(octave)"
    }

    private static func smooth(_ id: String, _ label: String, _ min: Double, _ max: Double, _ def: Double,
                               curve: Double? = nil, exp: Bool = false, bipolar: Bool = false,
                               _ format: @escaping (Double) -> String) -> ParamDef {
        return ParamDef(id: id, label: label, min: min, max: max, def: def, curve: curve, exp: exp, bipolar: bipolar,
                        format: format)
    }

    private static func stepped(_ id: String, _ label: String, _ options: [String], def: Double = 0) -> ParamDef {
        let opts = options
        return ParamDef(id: id, label: label, kind: .stepped, min: 0, max: Double(options.count - 1), def: def, options: options) { v in
            let i = Int(v.rounded())
            return i >= 0 && i < opts.count ? opts[i] : ""
        }
    }

    /// Пустая ячейка сетки (id ""): неактивная серая ручка.
    public static let empty = ParamDef(id: "", label: "", min: 0, max: 1, def: 0) { _ in "" }

    /// Swing дорожки (S12): не на сетке — ползунок в меню клавиатуры; без p-lock и LFO/ENV.
    public static let swing = ParamDef(id: "swing", label: "Swing", min: 50, max: 75, def: 50, format: Fmt.pct)
    public static let trigCondition = stepped(TrigCondition.id, "Trig Condition", TrigCondition.labels)

    /// Группы ручек дорожки сэмплера — строки сетки сверху вниз (8.11, решение пользователя: прежде столбцы; у синта
    /// группа 1 — synthGrids): 1 — сэмпл, 2 — огибающая и фильтр, 3 — посылы, 4 — Pan, Velocity, Ratchet, Chance
    /// (Velocity и Chance поменяны местами 8.11). 1.4 у сэмпла — RATE.
    public static let trackColumns: [[ParamDef]] = [
        [
            smooth("pitch", "Pitch", -24, 24, 0, bipolar: true, Fmt.pitch),
            smooth("start", "Start", 0, 100, 0, Fmt.pct),
            smooth("end", "End", 0, 100, 100, Fmt.pct),
            rate,
        ],
        [
            smooth("attack", "Attack", 0, 2000, 0, curve: 3, Fmt.ms),
            smooth("decay", "Decay", 0, 4000, 500, curve: 3, Fmt.ms),
            filterLp,
            smooth("reso", "Resonance", 0, 100, 0, Fmt.pct),
        ],
        [
            smooth("reverb", "Reverb", 0, 100, 0, Fmt.pct),
            smooth("delay", "Delay", 0, 100, 0, Fmt.pct),
            smooth("drive", "Drive", 0, 100, 0, Fmt.pct),
            smooth("sidechain", "Duck", 0, 100, 0, Fmt.pct),
        ],
        [
            smooth("pan", "Pan", -64, 63, 0, bipolar: true, Fmt.pan),
            // Velocity (S12; прежний Level, id тот же): множитель уровня нот дорожки, на ручке — проценты, хранится 0…127.
            smooth("level", "Velocity", 0, 127, 127) { v in "\(Int((v / 127 * 100).rounded()))%" },
            stepped("ratchet", "Ratchet", ["1", "2", "3", "4"]),
            smooth("prob", "Chance", 0, 100, 100, Fmt.pct),
        ],
    ]

    /// RATE сэмпла (как в Octatrack): скорость −100…100 %, правый край — 100 % (обычная игра), в центре — стоп,
    /// левее центра — реверс. Режим (rateModeId, SHIFT + тап по ручке): PTCH — скорость меняет высоту, как на виниле;
    /// TSTR — таймстретч: высота прежняя, сэмпл идёт в темпе проекта (темп файла — TempoDetect.loopBpm), RATE —
    /// множитель скорости.
    public static let rate = ParamDef(id: "rate", label: "Rate Pitch", min: -100, max: 100, def: 100, bipolar: true,
                                      format: Fmt.pct)
    public static let rateTstr = ParamDef(id: "rate", label: "Rate Stretch", min: -100, max: 100, def: 100, bipolar: true,
                                          format: Fmt.pct)
    /// Режим RATE дорожки (значение звука дорожки, не на сетке, без p-lock): 0 — PTCH (по умолчанию), 1 — TSTR.
    public static let rateModeId = "rate.mode"

    /// Ступенчатый ход Pitch, Start, End сэмпла в режиме TAP (SETTINGS → SAMPLER, 9.11): скрытое значение дорожки
    /// "pitch.step", "start.step", "end.step" (1 — по полутонам / долям сэмпла), SHIFT + тап по ручке; подписи ручки —
    /// Pitch Semi, Start Step, End Step.
    public static func stepModeId(_ id: String) -> String { return id + ".step" }
    public static let pitchSemi = ParamDef(id: "pitch", label: "Pitch Semi", min: -24, max: 24, def: 0, bipolar: true,
                                           format: Fmt.pitch)
    public static let startStep = ParamDef(id: "start", label: "Start Step", min: 0, max: 100, def: 0, format: Fmt.pct)
    public static let endStep = ParamDef(id: "end", label: "End Step", min: 0, max: 100, def: 100, format: Fmt.pct)

    /// Filter (9.11): частота на всём ходу (Fmt.filterHz), тип — FilterType (SHIFT + тап по ручке). У каждого типа
    /// своё значение по умолчанию — открытый фильтр (BP — середина).
    public static let filterLp = ParamDef(id: "filter", label: "Filter", min: 0, max: 100, def: 100) { v in
        Fmt.filter(v, type: FilterType.lp)
    }
    public static let filterHp = ParamDef(id: "filter", label: "Filter", min: 0, max: 100, def: 0) { v in
        Fmt.filter(v, type: FilterType.hp)
    }
    public static let filterBp = ParamDef(id: "filter", label: "Filter", min: 0, max: 100, def: 50) { v in
        Fmt.filter(v, type: FilterType.bp)
    }
    public static let filterLadder = ParamDef(id: "filter", label: "Filter", min: 0, max: 100, def: 100) { v in
        Fmt.filter(v, type: FilterType.ladder)
    }

    public static let filterDiode = ParamDef(id: "filter", label: "Filter", min: 0, max: 100, def: 100) { v in
        Fmt.filter(v, type: FilterType.diode)
    }

    /// Тип фильтра звука (FilterType; значение звука дорожки и пресета, не на сетке, без p-lock шага).
    public static let filterTypeId = "filter.type"

    /// Описание ручки Filter для типа фильтра.
    public static func filterDef(_ type: Int) -> ParamDef {
        if type == FilterType.hp { return filterHp }
        if type == FilterType.bp { return filterBp }
        if type == FilterType.ladder { return filterLadder }
        if type == FilterType.diode { return filterDiode }
        return filterLp
    }

    /// Сетка 4×4 ряд за рядом (индекс = ряд·4 + столбец): группа — строка (8.11; прежде — столбец).
    public static let trackGrid: [ParamDef] = (0..<16).map { i in trackColumns[i / 4][i % 4] }

    /// Колонка 1 синта (вместо Pitch, Start, End): Harmonics, Timbre, Morph — 0…100 %, по умолчанию 50 (SYNTH_GRID).
    public static let synthColumn: [ParamDef] = [
        smooth("harm", "Harmonics", 0, 100, 50, Fmt.pct),
        smooth("timbre", "Timbre", 0, 100, 50, Fmt.pct),
        smooth("morph", "Morph", 0, 100, 50, Fmt.pct),
        smooth("p4", "Knob 4", 0, 100, 50, Fmt.pct),
    ]

    /// Пункт ступенчатой ручки по положению 0…1.
    public static func stepIndex(_ n: Double, _ steps: Int) -> Int {
        return Swift.min(steps - 1, Swift.max(0, Int((n * Double(steps)).rounded(.down))))
    }

    /// Сетка синта по номеру движка (ENGINE_GRIDS): подписи 1.1–1.4 из таблицы движков, ступенчатые — по пунктам
    /// движка (значение — середина пункта); у незанятого номера — пустая.
    public static let synthGrids: [[ParamDef]] = SynthEngines.byId.map { eo in
        guard let e = eo else { return [] }
        let col: [ParamDef] = synthColumn.enumerated().map { k, p in
            let label = SynthEngines.capitalized(e.knobs[k])
            let o: [String] = e.options[k]
            if !o.isEmpty {
                return ParamDef(id: p.id, label: label, kind: .stepped, min: p.min, max: p.max, def: p.def,
                                steps: o.count) { v in o[stepIndex(v / 100, o.count)] }
            }
            if e.id == Jambo.sub {
                let def = e.initKnobs[k]
                if k == 0 {
                    return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: def, format: SubShape.waveLabel)
                }
                return smooth(p.id, label, p.min, p.max, def, Fmt.pct)
            }
            // Свой формат: PITCH у KICK — Гц, RATIO у FM — ×2.00, DETUNE у WTABLE — центы.
            if k == 0 && e.id == Jambo.drum {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    "\(Int(Jambo.drumPitch(v / 100).rounded())) Hz"
                }
            }
            if k == 0 && e.id == Jambo.fm {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    "×" + String(format: "%.2f", Jambo.fmRatio(v / 100))
                }
            }
            // Ударные: высота и TONE — в Гц, SPREAD CLAP — мс, TUNE HAT — в полутонах от 808.
            if k == 0 && (e.id == Jambo.snare || e.id == Jambo.perc) {
                let snare: Bool = e.id == Jambo.snare
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    let hz: Double = snare ? Jambo.snareTune(v / 100) : Jambo.percTune(v / 100)
                    return "\(Int(hz.rounded())) Hz"
                }
            }
            if k == 0 && e.id == Jambo.hat {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def, bipolar: true) { v in
                    let st: Int = Int((v / 100 * 24 - 12).rounded())
                    return st > 0 ? "+\(st) st" : "\(st) st"
                }
            }
            if k == 0 && e.id == Jambo.clap {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    "\(Int(Jambo.clapTone(v / 100).rounded())) Hz"
                }
            }
            if k == 2 && e.id == Jambo.clap {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    let ms: Double = Jambo.clapGapMin + (Jambo.clapGapMax - Jambo.clapGapMin) * pow(v / 100, 1.2)
                    return String(format: "%.1f ms", ms)
                }
            }
            if let f = TexGran.format(e.id, k) {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def, format: f)
            }
            if k == 3 && e.id == Jambo.wtable {
                return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def) { v in
                    "\(Int((v / 100 * Jambo.wtDetune).rounded())) ct"
                }
            }
            return ParamDef(id: p.id, label: label, min: p.min, max: p.max, def: p.def, format: p.format)
        }
        return (0..<16).map { i in
            if i / 4 == 0 { return col[i % 4] }
            let p = trackGrid[i]
            // Свой предел Decay (у KICK — 1000 мс).
            if p.id == "decay", let max = e.decayMax {
                return ParamDef(id: p.id, label: p.label, kind: p.kind, min: p.min, max: max, def: p.def,
                                curve: p.curve, exp: p.exp, bipolar: p.bipolar, options: p.options, steps: p.steps,
                                format: p.format)
            }
            return p
        }
    }

    /// Сетка ручек дорожки по её звуку: синт — сетка движка, иначе сэмплер.
    public static func grid(sound: String) -> [ParamDef] {
        if let e = SynthKey.engine(sound) { return synthGrids[e] }
        return trackGrid
    }

    // MARK: — MOD: LFO1–3 и ENV (по дорожкам)

    public static let lfoWaves = ["Sine", "Triangle", "Saw", "Square", "Random"]

    /// Скорость LFO по темпу (SHIFT + тап по Speed): период в четвертях, от медленного к быстрому — ход ручки Speed
    /// делится на пункты поровну.
    public static let lfoDivs: [(name: String, beats: Double)] = [
        ("8 bars", 32), ("4 bars", 16), ("2 bars", 8), ("1 bar", 4), ("1/2", 2), ("1/4D", 1.5), ("1/4", 1),
        ("1/4T", 2.0 / 3), ("1/8D", 0.75), ("1/8", 0.5), ("1/8T", 1.0 / 3), ("1/16", 0.25), ("1/16T", 1.0 / 6),
        ("1/32", 0.125),
    ]
    /// Флажки синхронизации LFO1–3 (значения звука дорожки, 1 — по темпу; не на сетке, без p-lock).
    public static let lfoSyncIds: [String] = ["lfo1.sync", "lfo2.sync", "lfo3.sync"]
    public static let lfoSpeedMin = 0.05
    public static let lfoSpeedMax = 20.0

    /// Пункт lfoDivs для значения Speed (по месту на ходе ручки, шкала экспоненциальная).
    public static func lfoDivIndex(_ v: Double) -> Int {
        let x: Double = log(Swift.max(lfoSpeedMin, v) / lfoSpeedMin) / log(lfoSpeedMax / lfoSpeedMin)
        let n: Int = lfoDivs.count
        return Swift.min(n - 1, Swift.max(0, Int((x * Double(n - 1)).rounded())))
    }

    /// Ручка Speed LFOn по темпу: то же значение, подпись — пункт lfoDivs.
    public static func lfoSpeedSync(_ n: Int) -> ParamDef {
        let p: ParamDef = lfoColumn(n)[1]
        return ParamDef(id: p.id, label: p.label, min: p.min, max: p.max, def: p.def, exp: true) { v in
            lfoDivs[lfoDivIndex(v)].name
        }
    }

    static func lfoHz(_ v: Double) -> String { return v < 1 ? String(format: "%.2fHz", v) : String(format: "%.1fHz", v) }

    static func lfoColumn(_ n: Int) -> [ParamDef] {
        return [
            stepped("lfo\(n).wave", "LFO\(n) Wave", lfoWaves),
            smooth("lfo\(n).speed", "LFO\(n) Speed", lfoSpeedMin, lfoSpeedMax, [0.1, 0.5, 1][n - 1], exp: true, lfoHz),
            smooth("lfo\(n).invert", "LFO\(n) Invert", 0, 1, 0) { v in
                let p = Int(((1 - 2 * v) * 100).rounded())
                return p == 0 ? "flat" : "\(p > 0 ? "+" : "")\(p)%"
            },
            // Полярность: 0 — биполярная (−1…+1 вокруг значения ручки), 1 — однополярная (0…+1), между — плавно.
            smooth("lfo\(n).polar", "LFO\(n) Polarity", 0, 1, 0) { v in
                v < 0.005 ? "BI" : (v > 0.995 ? "UNI" : "UNI \(Int((v * 100).rounded()))%")
            },
        ]
    }

    public static let modColumns: [[ParamDef]] = [
        lfoColumn(1), lfoColumn(2), lfoColumn(3),
        [
            smooth("env.attack", "ENV Attack", 1, 4000, 10, exp: true, Fmt.ms),
            smooth("env.decay", "ENV Decay", 1, 4000, 100, exp: true, Fmt.ms),
            smooth("env.sustain", "ENV Sustain", 0, 100, 40, Fmt.pct),
            smooth("env.release", "ENV Release", 1, 4000, 300, exp: true, Fmt.ms),
        ],
    ]

    /// Сетка MOD 4×4 ряд за рядом; порядок в снимках для колбэка — modColumns подряд (LFO1, LFO2, LFO3, ENV).
    public static let modGrid: [ParamDef] = (0..<16).map { i in modColumns[i / 4][i % 4] }
    public static let modIds: [String] = modColumns.flatMap { $0 }.map { $0.id }
    public static let modCount = 16

    // MARK: — FX (параметры эффектов)

    /// Время Delay в долях такта: подпись и длительность в четвертях.
    public static let delayDivs: [(name: String, beats: Double)] = [
        ("1/32", 0.125), ("1/16T", 1.0 / 6), ("1/16", 0.25), ("1/16D", 0.375), ("1/8T", 1.0 / 3), ("1/8", 0.5),
        ("1/8D", 0.75), ("1/4T", 2.0 / 3), ("1/4", 1), ("1/4D", 1.5), ("1/2", 2), ("1 bar", 4),
    ]
    /// Alternate control behind PAN. A missing value leaves existing stereo content unchanged.
    public static let width = smooth("width", "Width", 0, 100, 0, Fmt.pct)

    /// Existing Drive tone scale stored in projects, p-locks and MIDI ranges.
    public static func driveHighCutHz(_ value: Double) -> Double {
        return 500 * pow(24, value / 100)
    }

    /// LOW CUT Drive не выше — обход (OFF); в новом проекте — 80 Гц, LOW CUT реверба — 120 Гц.
    public static let driveLowCutOff = 25.0
    public static let driveLowCutNew = 80.0
    public static let revHpfNew = 120.0

    /// FILTER дилея: влево — LP 20 кГц → 500 Гц, вправо — HP 20 → 1500 Гц, в центре выключен.
    public static func delayFilterFreq(_ v: Double) -> (type: Int, hz: Double) {
        let a = abs(v) / 100
        if a < 0.02 { return (0, 0) }
        if v < 0 { return (-1, 20000 * pow(500.0 / 20000, a)) }
        return (1, 20 * pow(1500.0 / 20, a))
    }

    public static let fxColumns: [[ParamDef]] = [
        [
            // По умолчанию 40 % (решение пользователя).
            smooth("rev.size", "Rev Size", 0, 100, 30, Fmt.pct),
            smooth("rev.decay", "Rev Decay", 0.1, 20, 1.5, exp: true) { v in String(format: "%.1fs", v) },
            smooth("rev.tone", "Rev Tone", -100, 100, 0, bipolar: true) { v in
                let r = Int(v.rounded())
                return r > 0 ? "+\(r)" : "\(r)"
            },
            smooth("rev.hpf", "Rev Low Cut", 20, 2000, 20, exp: true, Fmt.hz),
        ],
        [
            stepped("dly.time", "Dly Time", delayDivs.map { $0.name }, def: 5),
            smooth("dly.feedback", "Dly Feedback", 0, 100, 40, Fmt.pct),
            // Spread и Filter поменяны местами (решение пользователя); порядок в снимках — fxIds.
            smooth("dly.spread", "Dly Spread", 0, 100, 0, Fmt.pct),
            smooth("dly.filter", "Dly Filter", -100, 100, 0, bipolar: true) { v in
                let f = delayFilterFreq(v)
                return f.type == 0 ? "OFF" : "\(f.type < 0 ? "Hi-Cut" : "Low-Cut")\n\(Fmt.hz(f.hz))"
            },
        ],
        [
            // На дорожке Drive — посыл, здесь — сила искажения.
            smooth("od.drive", "Drive Amount", 0, 100, 26, Fmt.pct),
            stepped("od.type", "Drive Type", ["Soft", "Hard", "Tube", "Fuzz", "Fold", "Crush"]),
            smooth("od.lowcut", "Drive Low Cut", 20, 1000, 20, exp: true) { v in v <= driveLowCutOff ? "OFF" : Fmt.hz(v) },
            smooth("od.tone", "Drive High Cut", 0, 100, 50) { Fmt.hz(driveHighCutHz($0)) },
        ],
        [
            smooth("sc.attack", "Duck Attack", DuckShape.minAttack, DuckShape.maxAttack, 5, exp: true) { Fmt.ms(DuckShape.attackMs($0)) },
            smooth("sc.release", "Duck Release", DuckShape.minRelease, DuckShape.maxRelease, 150, exp: true) { Fmt.ms(DuckShape.releaseMs($0)) },
            stepped("sc.source", "Duck Source", (0..<maxTracks).map { "\($0 + 1)" }),
            smooth("sc.curve", "Duck Curve", 0, 100, 50) { Fmt.pct(DuckShape.curve($0)) },
        ],
    ]

    /// Эффективные параметры Duck, в том числе у старых значений и p-lock.
    public static func effectiveDuckValue(_ id: String, _ value: Double) -> Double {
        switch id {
        case "sc.attack": return DuckShape.attackMs(value)
        case "sc.release": return DuckShape.releaseMs(value)
        case "sc.curve": return DuckShape.curve(value)
        default: return value
        }
    }

    /// Сетка FX 4×4 ряд за рядом.
    public static let fxGrid: [ParamDef] = (0..<16).map { i in fxColumns[i / 4][i % 4] }
    /// Без ручки: дополнительная пред-задержка реверба (p-lock и MIDI по ключу работают); Dly Sync — время Delay
    /// по темпу (1, по умолчанию) или в мс (0); переключает SHIFT + тап по Dly Time.
    public static let hiddenFx: [ParamDef] = [
        smooth("rev.predelay", "Rev Predelay", 0, 200, 0, Fmt.ms),
        smooth("dly.sync", "Dly Sync", 0, 1, 1) { v in v >= 0.5 ? "SYNC" : "FREE" },
    ]
    /// Порядок FX в снимках для колбэка (номера FxRack): не зависит от места ручек на сетке.
    public static let fxIds: [String] = [
        "rev.size", "dly.time", "od.drive", "sc.attack", "rev.decay", "dly.feedback", "od.type", "sc.release",
        "rev.tone", "dly.filter", "od.tone", "sc.source", "rev.hpf", "dly.spread", "od.lowcut", "sc.curve",
        "rev.predelay", "dly.sync",
    ]
    public static let fxCount = 18

    /// Время Delay без синхронизации: значение Dly Time 0…11 (ход ручки тот же) → 10…2000 мс по экспоненте.
    public static let dlyFreeMin = 10.0
    public static let dlyFreeMax = 2000.0
    public static let dlyFreeTop = 11.0

    public static func dlyFreeMs(_ v: Double) -> Double {
        let x: Double = Swift.min(dlyFreeTop, Swift.max(0, v)) / dlyFreeTop
        return dlyFreeMin * pow(dlyFreeMax / dlyFreeMin, x)
    }

    /// Значение Dly Time для времени ms без синхронизации.
    public static func dlyFreeValue(ms: Double) -> Double {
        let m: Double = Swift.min(dlyFreeMax, Swift.max(dlyFreeMin, ms))
        return dlyFreeTop * log(m / dlyFreeMin) / log(dlyFreeMax / dlyFreeMin)
    }

    /// Ручка Dly Time без синхронизации: плавная, подпись — мс.
    public static let dlyTimeFree: ParamDef = smooth("dly.time", "Dly Time", 0, dlyFreeTop, 5) { v in
        let ms: Double = dlyFreeMs(v)
        return ms >= 1000 ? String(format: "%.2fs", ms / 1000) : "\(Int(ms.rounded()))ms"
    }

    /// Ближайший пункт Delay (по времени) для ms при темпе bpm.
    public static func nearestDelayDiv(ms: Double, bpm: Double) -> Int {
        var best = 0
        var bd = Double.greatestFiniteMagnitude
        for (k, d) in delayDivs.enumerated() {
            let t: Double = d.beats * 60000 / Swift.max(1, bpm)
            let e: Double = abs(log(t / Swift.max(1, ms)))
            if e < bd {
                bd = e
                best = k
            }
        }
        return best
    }

    /// FX нового проекта (LOW CUT реверба 120 Гц, Drive 80 Гц).
    public static func fxDefaults() -> [String: Double] {
        var d: [String: Double] = [:]
        for p in fxGrid + hiddenFx { d[p.id] = p.def }
        d["rev.hpf"] = revHpfNew
        d["od.lowcut"] = driveLowCutNew
        return d
    }

    // MARK: — Мастер (MST): колонки SAT, COMP, CLIP, LIM; без p-lock

    /// dB мастера: знак «+» выше нуля, единица — второй строкой.
    static func masterDb(_ v: Double) -> String {
        return (v > 0.04 ? "+" : "") + String(format: "%.1f\ndB", v)
    }

    static func masterMs(_ v: Double) -> String {
        if v >= MasterChain.autoValue { return "AUTO" }
        if v >= 1000 { return String(format: "%.1f s", v / 1000) }
        if v < 10 { return String(format: "%.1f ms", v) }
        return "\(Int(v.rounded())) ms"
    }

    private static func master(_ id: String, _ label: String, _ min: Double, _ max: Double, _ def: Double,
                               exp: Bool = false, step: Double? = nil, autoTop: Double? = nil, offBottom: Double? = nil,
                               _ format: @escaping (Double) -> String) -> ParamDef {
        return ParamDef(id: id, label: label, min: min, max: max, def: def, exp: exp, step: step, autoTop: autoTop,
                        offBottom: offBottom, noLock: true, format: format)
    }

    public static let satTypes = ["TAPE", "TUBE", "EDGE"]

    public static let masterColumns: [[ParamDef]] = [
        [
            master("sat.drive", "Drive", 0, 24, 0, step: 0.1, masterDb),
            ParamDef(id: "sat.type", label: "Type", kind: .stepped, min: 0, max: 2, def: 0, options: satTypes,
                     noLock: true) { v in satTypes[Swift.min(2, Swift.max(0, Int(v.rounded())))] },
            master("sat.tone", "Tone", -100, 100, 0) { v in masterDb(v / 100 * 6) },
            master("sat.mix", "Mix", 0, 100, 100, Fmt.pct),
        ],
        [
            master("cmp.threshold", "Threshold", -40, 0, -10, step: 0.1, masterDb),
            master("cmp.attack", "Attack", 0.1, 100, MasterChain.newAttack, exp: true, masterMs),
            master("cmp.release", "Release", 20, 2000, 400, exp: true, autoTop: 0.08, masterMs),
            master("cmp.makeup", "Makeup", 0, 18, 0, step: 0.1, masterDb),
        ],
        [
            master("clip.drive", "Input", 0, 12, 0, step: 0.1, masterDb),
            master("clip.ceiling", "Ceiling", -12, 0, -1, step: 0.1, masterDb),
            master("clip.softness", "Softness", 0, 100, 30, Fmt.pct),
            master("clip.bass", "Bass", 20, 300, 0, exp: true, offBottom: 0.05) { v in
                v <= 0 ? "OFF" : "\(Int(v.rounded())) Hz"
            },
        ],
        [
            master("lim.input", "Input", 0, 24, 0, step: 0.1, masterDb),
            master("lim.ceiling", "Ceiling", -24, 0, -1, step: 0.1, masterDb),
            master("lim.lookahead", "Lookahead", 0.5, 6, 3) { v in String(format: "%.1f ms", v) },
            master("lim.release", "Release", 10, 1000, 150, exp: true, autoTop: 0.08, masterMs),
        ],
    ]

    /// Частота окна модуля мастера: «OFF» у нижнего края (FOCUS, SC HPF — 20 Hz), иначе Hz или kHz.
    static func masterHz(_ v: Double) -> String {
        if v <= 20.5 { return "OFF" }
        if v >= 1000 { return String(format: "%.2f kHz", v / 1000) }
        return "\(Int(v.rounded())) Hz"
    }

    /// Параметры окон модулей мастера без ручек : только поля окна и пресеты,
    /// p-lock и LFO/ENV не принимают.
    public static let masterExtra: [ParamDef] = [
        master("sat.focus", "Focus", 20, 2000, 20, exp: true, masterHz),
        master("cmp.ratio", "Ratio", 1, 20, 2, exp: true, step: 0.01) { v in
            v < 9.95 ? String(format: "%.1f:1", v) : "\(Int(v.rounded())):1"
        },
        master("cmp.knee", "Knee", 0, 24, 6, step: 0.1) { v in String(format: "%.1f dB", v) },
        master("cmp.mix", "Mix", 0, 100, 100, Fmt.pct),
        master("cmp.schpf", "SC Low Cut", 20, 500, 90, exp: true, masterHz),
    ]

    /// Сетка MST 4×4 ряд за рядом.
    public static let masterGrid: [ParamDef] = (0..<16).map { i in masterColumns[i / 4][i % 4] }

    public static let byId: [String: ParamDef] = {
        var d: [String: ParamDef] = [:]
        for p in trackGrid + synthColumn + modGrid + fxGrid + hiddenFx + masterGrid + masterExtra where !p.id.isEmpty { d[p.id] = p }
        d[TrigCondition.id] = trigCondition
        d[width.id] = width
        return d
    }()

    public static func defaults() -> [String: Double] {
        var d: [String: Double] = [:]
        for p in trackGrid + synthColumn + modGrid + [swing] where !p.id.isEmpty { d[p.id] = p.def }
        return d
    }
}
