import Foundation

// Снимок звука для колбэка: ручки дорожек (с ними звучащие ноты меняются сразу), громкость микшера, mute/solo,
// сэмплы дорожек (звук дорожки и папка) с маркерами нарезки. Строится в основном потоке после каждой правки
// (дёшево: без шагов); держит ссылки на SampleData, пока колбэк может их читать.

/// Параметры голоса в снимках: номер в массиве (p-lock шагов — по тем же номерам).
/// Маска p-lock голоса: бит на VoiceParam.
public typealias VoiceMask = UInt32

public enum VoiceParam {
    public static let ids = ["pitch", "start", "end", "level", "attack", "decay", "filter", "reso", "pan",
                             "harm", "timbre", "morph", "reverb", "delay", "drive", "p4", "rate",
                             AnalogMod.modId, AnalogMod.octId, Params.filterTypeId, Params.width.id, SubShape.id]
    public static let count = 22
    public static let pitch = 0
    public static let start = 1
    public static let end = 2
    public static let level = 3
    public static let attack = 4
    public static let decay = 5
    public static let filter = 6
    public static let reso = 7
    public static let pan = 8
    /// Синт: ручки 1.1–1.3 (0…100).
    public static let harm = 9
    public static let timbre = 10
    public static let morph = 11
    /// Посылы Reverb, Delay, Drive (0…100; посыл голоса — после Pan).
    public static let reverb = 12
    public static let delay = 13
    public static let drive = 14
    /// 1.4 синта (S12).
    public static let p4 = 15
    /// RATE сэмпла (1.4 сэмплера): скорость −100…100 % (PTCH — со сменой высоты, TSTR — с таймстретчем).
    public static let rate = 16
    /// ANALOG: режим модуляции (AnalogMod.mode) и октава B (1 — на октаву ниже); скрытые, без LFO/ENV.
    public static let amod = 17
    public static let aoct = 18
    /// Тип фильтра (FilterType: 0 LP, 1 HP, 2 BP, 3 LADDER — только у SUB); скрытый, без LFO/ENV.
    public static let ftype = 19
    public static let width = 20
    public static let subShape = 21

    /// Widen the existing stereo side before PAN while preserving the mid.
    @inline(__always)
    static func widenStereo(_ left: inout Float, _ right: inout Float, _ amount: Float) {
        if amount == 0 { return }
        let sideBoost = (left - right) * (0.25 * amount)
        left += sideBoost
        right -= sideBoost
    }

    /// The difference from a first-order all-pass supplies a side signal. Adding and subtracting it
    /// leaves the mono sum unchanged. The caller reduces the side as PAN approaches either extreme.
    @inline(__always)
    static func monoWidthSide(_ sample: Float, gain: Float, state: inout Float) -> Float {
        if gain == 0 { return 0 }
        let coefficient: Float = -0.84
        let filtered = coefficient * sample + state
        let next = sample - coefficient * filtered
        state = abs(next) > 1e-20 ? next : 0
        return (sample - filtered) * gain
    }

    @inline(__always)
    static func widthGain(_ v: Double) -> Float {
        return Float(Swift.max(0, Swift.min(1, v / 100)))
    }
}

public struct SoundData {
    public static let maxTracks = Params.maxTracks
    public static let maxEntries = 1024
    public static let maxSlices = 8192

    public var trackCount: Int = 0
    public var delayIntoReverb = false
    /// Переход MIX: у дорожек нового проекта свои id, но на месте t играет то же (клип PREV старой дорожки t) —
    /// голоса не гаснут, а переходят к новым id по месту.
    public var rebind: Bool = false
    /// Звук у клипа (клип PREV перехода MIX, импортированные клипы): у дорожки t первый звук — активного клипа в
    /// модели, второй — клипа altSlot[t] (ожидающего запуска или следующей строки), на номере t + maxTracks в таблицах
    /// звука (ручки, звук, сэмплы, таблица, MOD, Sidechain, EQ дорожки). Какой звук действует — по клипу, который
    /// сейчас играет в колбэке (slotRef — Launcher.slot): ячейка altSlot — второй (alt — второй звук есть).
    public var alt: UnsafeMutablePointer<UInt8>
    public var altSlot: UnsafeMutablePointer<Int>
    public var slotRef: UnsafeMutablePointer<Int>
    /// Сэмплов в таблице entries (оба звука).
    public var entryTotal: Int = 0
    /// Сэмплы предпрослушки библиотеки (S11b): записи extraStart ..< extraStart + extraCount, ни у одной дорожки.
    public var extraStart: Int = 0
    public var extraCount: Int = 0
    /// На дорожку: постоянный номер (перестановка — голоса гаснут), ручки голоса, громкость, слышна ли (mute/solo),
    /// звук дорожки (ключ; 0 — нет), сэмплы дорожки — отрезок таблицы entries.
    public var trackId: UnsafeMutablePointer<Int>
    public var params: UnsafeMutablePointer<Float>
    public var gain: UnsafeMutablePointer<Float>
    /// Подстройка громкости дорожки (LEVEL RELATIVE; при ABSOLUTE — 1), множитель: и к громкости, и к p-lock
    /// громкости MIX.
    public var trim: UnsafeMutablePointer<Float>
    public var open: UnsafeMutablePointer<UInt8>
    /// MIDI OUT дорожки (меню звука → MIDI): 1 — ноты уходят на устройство, свой звук молчит.
    public var midiOut: UnsafeMutablePointer<UInt8>
    public var sound: UnsafeMutablePointer<UInt64>
    public var entryStart: UnsafeMutablePointer<Int32>
    public var entryCount: UnsafeMutablePointer<Int32>
    /// Сэмплы: ключ, данные, кадров, каналов, маркеры нарезки (отрезок таблицы slices; доля длины и нота).
    public var eHash: UnsafeMutablePointer<UInt64>
    public var eLeft: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    public var eRight: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    public var eFrames: UnsafeMutablePointer<Int>
    public var eFades: UnsafeMutablePointer<SampleFades>
    public var eChannels: UnsafeMutablePointer<Int32>
    public var eSliceStart: UnsafeMutablePointer<Int32>
    public var eSliceCount: UnsafeMutablePointer<Int32>
    /// Темп файла для TSTR (BPM; 0 — неизвестен или дорожка в PTCH: скорость — только RATE).
    public var eBpm: UnsafeMutablePointer<Double>
    /// Атаки сэмпла для TSTR NORMAL (указатель SampleData.onsets — живёт, пока снимок держит сэмпл; nil — нет).
    public var eOnsets: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>
    public var eOnsetCount: UnsafeMutablePointer<Int>
    public var sliceAt: UnsafeMutablePointer<Double>
    /// Варпинг (WARP, только TSTR; SoundWarp.swift): метки сэмпла — отрезок таблиц warpU (доля в отсчётах темпа файла)
    /// и warpP (отсчёт сэмпла). Создаются после init снимка.
    public var eWarpStart: UnsafeMutablePointer<Int32>? = nil
    public var eWarpCount: UnsafeMutablePointer<Int32>? = nil
    public var warpU: UnsafeMutablePointer<Double>? = nil
    public var warpP: UnsafeMutablePointer<Double>? = nil
    public var sliceNote: UnsafeMutablePointer<Int32>
    /// Таблица WTABLE дорожки (указатели WtTable; кадров 0 — таблица ещё не готова, WTABLE молчит).
    var tableRef: UnsafeMutablePointer<WtRef>
    /// Сэмпл GRANULAR звука (указатели SampleData из keep; нет — пусто, движок молчит).
    var grainRef: UnsafeMutablePointer<GrainSrc>
    /// Общие FX (Params.fxIds, без p-lock), глубина Sidechain дорожки (0…100), переключатели SETTINGS → SIDECHAIN
    /// (посылы Reverb, Delay, Drive: 1 — приглушаются).
    public var fx: UnsafeMutablePointer<Float>
    /// FX клипов дорожек (17.11, эффекты на каждой дорожке; решение пользователя — хранятся в клипах): (дорожка ·
    /// patternSlots + клип) · fxCount; у клипа без своего значения — общее (fx). Колбэк берёт строку клипа, который
    /// играет (slotRef).
    public var clipFx: UnsafeMutablePointer<Float>
    public var scAmount: UnsafeMutablePointer<Float>
    public var scSend: UnsafeMutablePointer<Float>
    /// MOD: параметры LFO/ENV дорожки (Params.modIds), назначения на цели (ModTarget: источник 0 — нет, 1–4; степень;
    /// шкала ручки по звуку дорожки), есть ли у дорожки назначения; назначения на FX (Params.fxIds) и дорожка-источник.
    public var mod: UnsafeMutablePointer<Float>
    /// LFO1–3 по темпу (звук·3 + n; 1 — да).
    public var lfoSync: UnsafeMutablePointer<UInt8>
    /// Режим RATE звука (Params.rateModeId; алгоритм — SETTINGS → SAMPLER → STRETCH): 0 — PTCH, 1 — TSTR NORMAL
    /// (вокодер), 2 — TSTR BEAT (WSOLA).
    public var rateMode: UnsafeMutablePointer<UInt8>
    /// Слежение ударных за нотами (14.11, Params.stepModeId("pitch") у KICK, SNARE, HAT, CLAP, PERC): 1 — высота от
    /// ноты (PitchKey), 0 — нота высоту не меняет.
    public var pitchKey: UnsafeMutablePointer<UInt8>
    /// Алгоритм таймстретча (SETTINGS → SAMPLER → STRETCH): 1 — NORMAL, 2 — BEAT (▶ WARP — у любой дорожки).
    public var stretchAlgo: UInt8 = 1
    public var asSrc: UnsafeMutablePointer<Int8>
    public var asAmt: UnsafeMutablePointer<Float>
    public var scale: UnsafeMutablePointer<ParamScale>
    public var asAny: UnsafeMutablePointer<UInt8>
    public var fxSrc: UnsafeMutablePointer<Int8>
    public var fxAmt: UnsafeMutablePointer<Float>
    public var fxTrack: UnsafeMutablePointer<Int32>
    public var fxScale: UnsafeMutablePointer<ParamScale>
    /// Мастер: значения в порядке MasterChain.Index (bypass — 1, RELEASE AUTO — отдельным флагом).
    public var master: UnsafeMutablePointer<Double>
    /// EQ каналов (EqSpec.fill): дорожки 0…maxTracks−1, мастер — EqSpec.masterChannel; по EqSpec.stride значений.
    public var eq: UnsafeMutablePointer<Double>
    /// Порядок дорожек в микшере (S7b): источник динамической полосы EQ — раньше дорожки, которая его слушает
    /// (выход — в этом же блоке); в кольце источников одна дорожка слышит прошлый блок.
    public var eqOrder: UnsafeMutablePointer<Int>
    /// EQ дорожки слушает другую дорожку (динамическая полоса с источником T1…T16, не своим): считается по порядку
    /// eqOrder; без этого EQ дорожки — задание MULTICORE до микшера (17.11).
    public var eqDep: UnsafeMutablePointer<UInt8>
    /// Референс аранжировщика (S15g; RefPlayer): буферы (nil — нет), кадров, сдвиг начала файла от начала таймлайна
    /// (кадры), громкость (усиление), A/B (true — слышен референс).
    public var refLeft: UnsafeMutablePointer<Float>? = nil
    public var refRight: UnsafeMutablePointer<Float>? = nil
    public var refFrames: Int = 0
    public var refOffset: Double = 0
    public var refGain: Float = 1
    public var refB: Bool = false

    /// Номер звука дорожки t в таблицах звука: t или t + maxTracks (играет клип altSlot со вторым звуком).
    @inline(__always)
    public func s(_ t: Int) -> Int {
        return alt[t] != 0 && slotRef[t] == altSlot[t] ? t + SoundData.maxTracks : t
    }

    /// Параметры EQ дорожки t (второй звук — за каналами EqSpec.channels).
    @inline(__always)
    public func eqParams(_ t: Int) -> UnsafeMutablePointer<Double> {
        let u = s(t)
        let ch: Int = u == t ? t : EqSpec.channels + t
        return eq + ch * EqSpec.stride
    }

    @inline(__always)
    public func param(_ t: Int, _ p: Int) -> Float {
        return params[s(t) * VoiceParam.count + p]
    }

    /// Сэмпл дорожки t с ключом hash (−1 — нет).
    @inline(__always)
    public func entry(_ t: Int, _ hash: UInt64) -> Int {
        if hash == 0 || t < 0 || t >= trackCount { return -1 }
        let u = s(t)
        let a = Int(entryStart[u])
        let n = Int(entryCount[u])
        var k = 0
        while k < n {
            if eHash[a + k] == hash { return a + k }
            k += 1
        }
        return -1
    }

    /// Сэмпл с ключом hash на любой дорожке (предпрослушка).
    @inline(__always)
    public func anyEntry(_ hash: UInt64) -> Int {
        var t = 0
        while t < trackCount {
            let e = entry(t, hash)
            if e >= 0 { return e }
            t += 1
        }
        var k = extraStart
        while k < extraStart + extraCount {
            if eHash[k] == hash { return k }
            k += 1
        }
        return -1
    }

    /// Индекс буфера в новом снимке; используется звучащими голосами и предпрослушкой.
    @inline(__always)
    func bufferEntry(_ data: UnsafeMutablePointer<Float>) -> Int {
        let n = entryTotal
        var k = 0
        while k < n {
            if eLeft[k] == data { return k }
            k += 1
        }
        return -1
    }
}

public final class SoundSnapshot: @unchecked Sendable {
    public let data: SoundData
    /// Ссылки на сэмплы и таблицы (колбэк их не трогает; освобождаются вместе со снимком в основном потоке).
    private let keep: [SampleData]
    private let keepTables: [WtTable]
    /// Свой буфер slotRef (снимок без ядра — в тестах).
    private let ownSlots: UnsafeMutablePointer<Int>?
    /// Ячейки второго звука (id дорожки → ячейка) — keepAlt следующего снимка.
    public private(set) var altKeep: [Int: Int] = [:]
    public static var liveCount = 0

    /// samples — загруженные сэмплы по ключу; map, scale, root — ноты маркеров по порядку (SLICE NOTES).
    /// tables — готовые таблицы WTABLE по ключу (Track.table). slots — активные ячейки дорожек в колбэке
    /// (Launcher.slot; nil — свой буфер, все на первой ячейке). master — параметры мастера кроссфейдера перехода MIX
    /// (MixBlend.master; nil — из проекта). extra — сэмплы предпрослушки библиотеки (вне дорожек).
    /// octaves — октава клавиатуры каждой дорожки (ноты маркеров нарезки идут от её первой клавиши); нет — octave.
    /// next — клип, который дорожка, вероятно, запустит следующим (ожидает запуска или следующая строка; −1 или нет —
    /// неизвестно). keepAlt — ячейка второго звука прошлого снимка (id дорожки → ячейка): если дорожка играет её, клип
    /// остаётся на втором звуке (без переключения звука посреди игры).
    public init(_ project: Project, samples: [String: SampleData], map: SliceMap, octave: Int = 3, octaves: [Int] = [],
                tables: [String: WtTable] = [:], scSends: SidechainSends = SidechainSends(), delayIntoReverb: Bool = false,
                levelRelative: Bool = true, stretchBeat: Bool = false, slots: UnsafeMutablePointer<Int>? = nil, master: [Double]? = nil,
                extra: [String] = [], next: [Int] = [], keepAlt: [Int: Int] = [:], rebind: Bool = false,
                refB: Bool = false) {
        let tracks = SoundData.maxTracks
        let tracks2 = tracks * 2
        var own: UnsafeMutablePointer<Int>? = nil
        if slots == nil {
            let b = UnsafeMutablePointer<Int>.allocate(capacity: tracks)
            b.initialize(repeating: 0, count: tracks)
            own = b
        }
        let slotRef: UnsafeMutablePointer<Int> = slots ?? own!
        let entries = SoundData.maxEntries
        let slices = SoundData.maxSlices
        let pc = VoiceParam.count
        var d = SoundData(
            alt: .allocate(capacity: tracks), altSlot: .allocate(capacity: tracks), slotRef: slotRef,
            trackId: .allocate(capacity: tracks), params: .allocate(capacity: tracks2 * pc),
            gain: .allocate(capacity: tracks2), trim: .allocate(capacity: tracks), open: .allocate(capacity: tracks),
            midiOut: .allocate(capacity: tracks), sound: .allocate(capacity: tracks2),
            entryStart: .allocate(capacity: tracks2), entryCount: .allocate(capacity: tracks2),
            eHash: .allocate(capacity: entries), eLeft: .allocate(capacity: entries), eRight: .allocate(capacity: entries),
            eFrames: .allocate(capacity: entries), eFades: .allocate(capacity: entries),
            eChannels: .allocate(capacity: entries),
            eSliceStart: .allocate(capacity: entries), eSliceCount: .allocate(capacity: entries),
            eBpm: .allocate(capacity: entries), eOnsets: .allocate(capacity: entries),
            eOnsetCount: .allocate(capacity: entries),
            sliceAt: .allocate(capacity: slices), sliceNote: .allocate(capacity: slices),
            tableRef: .allocate(capacity: tracks2),
            grainRef: .allocate(capacity: tracks2),
            fx: .allocate(capacity: Params.fxCount),
            clipFx: .allocate(capacity: tracks * Params.patternSlots * Params.fxCount), scAmount: .allocate(capacity: tracks2), scSend: .allocate(capacity: 3),
            mod: .allocate(capacity: tracks2 * Params.modCount), lfoSync: .allocate(capacity: tracks2 * 3),
            rateMode: .allocate(capacity: tracks2), pitchKey: .allocate(capacity: tracks2), asSrc: .allocate(capacity: tracks2 * ModTarget.count),
            asAmt: .allocate(capacity: tracks2 * ModTarget.count), scale: .allocate(capacity: tracks2 * ModTarget.count),
            asAny: .allocate(capacity: tracks2), fxSrc: .allocate(capacity: Params.fxCount),
            fxAmt: .allocate(capacity: Params.fxCount), fxTrack: .allocate(capacity: Params.fxCount),
            fxScale: .allocate(capacity: Params.fxCount),
            master: .allocate(capacity: MasterChain.Index.count),
            eq: .allocate(capacity: (EqSpec.channels + tracks) * EqSpec.stride),
            eqOrder: .allocate(capacity: tracks),
            eqDep: .allocate(capacity: tracks)
        )
        d.rebind = rebind
        d.stretchAlgo = stretchBeat ? 2 : 1
        SoundSnapshot.allocWarp(&d)
        var wl = 0
        MasterChain.fill(d.master, project)
        if let m = master, m.count == MasterChain.Index.count {
            for k in 0..<m.count { d.master[k] = m[k] }
        }
        // Два звука дорожки: активного клипа и следующего (next). Активный клип остаётся на той стороне, где играл
        // (keepAlt), следующий — на другой; клипы с одинаковым звуком — на первой стороне, второго звука нет.
        let n0 = Swift.min(project.tracks.count, tracks)
        d.alt.initialize(repeating: 0, count: tracks)
        d.altSlot.initialize(repeating: -1, count: tracks)
        var slotOf: [Int] = [Int](repeating: 0, count: tracks * 2)
        var sounds: [TrackSound?] = [TrackSound?](repeating: nil, count: tracks * 2)
        var chosen: [Int: Int] = [:]
        for t in 0..<n0 {
            let tr: Track = project.tracks[t]
            let a: Int = tr.slot
            let q0: Int = t < next.count ? next[t] : -1
            let q: Int = q0 != a && tr.clipFilled(q0) ? q0 : -1
            let nextSound: TrackSound? = q >= 0 ? tr.sound(slot: q) : nil
            if keepAlt[tr.id] == a {
                // Активный клип уже на втором звуке: там и остаётся, следующий (или звук дорожки) — на первом.
                d.alt[t] = 1
                d.altSlot[t] = a
                sounds[tracks + t] = tr.sound
                slotOf[tracks + t] = a
                sounds[t] = nextSound ?? (tr.home ?? tr.sound)
                slotOf[t] = q >= 0 ? q : -1
                chosen[tr.id] = a
            } else {
                sounds[t] = tr.sound
                slotOf[t] = a
                if let ns = nextSound, ns != tr.sound {
                    d.alt[t] = 1
                    d.altSlot[t] = q
                    sounds[tracks + t] = ns
                    slotOf[tracks + t] = q
                    chosen[tr.id] = q
                }
            }
        }
        for ch in 0..<(EqSpec.channels + tracks) {
            var eq: Eq? = nil
            if ch == EqSpec.masterChannel {
                eq = project.masterEq
            } else if ch < tracks {
                eq = sounds[ch]?.eq
            } else if ch >= EqSpec.channels {
                eq = sounds[tracks + ch - EqSpec.channels]?.eq
            }
            EqSpec.fill(d.eq + ch * EqSpec.stride, eq)
        }
        d.mod.initialize(repeating: 0, count: tracks2 * Params.modCount)
        d.lfoSync.initialize(repeating: 0, count: tracks2 * 3)
        d.rateMode.initialize(repeating: 0, count: tracks2)
        d.pitchKey.initialize(repeating: 0, count: tracks2)
        d.asSrc.initialize(repeating: 0, count: tracks2 * ModTarget.count)
        d.asAmt.initialize(repeating: 0, count: tracks2 * ModTarget.count)
        d.scale.initialize(repeating: ParamScale(), count: tracks2 * ModTarget.count)
        d.asAny.initialize(repeating: 0, count: tracks2)
        for (k, id) in Params.fxIds.enumerated() {
            let a = project.fxAssigns[id]
            (d.fxSrc + k).initialize(to: Int8(a?.lfo ?? 0))
            (d.fxAmt + k).initialize(to: Float(a?.amount ?? 0))
            (d.fxTrack + k).initialize(to: Int32(a?.track ?? 0))
            (d.fxScale + k).initialize(to: Params.byId[id].map { ParamScale($0) } ?? ParamScale())
        }
        for (k, id) in Params.fxIds.enumerated() {
            (d.fx + k).initialize(to: Float(project.fx[id] ?? Params.byId[id]?.def ?? 0))
        }
        SoundSnapshot.fillClipFx(d, project, tracks)
        d.scAmount.initialize(repeating: 0, count: tracks2)
        d.delayIntoReverb = delayIntoReverb
        d.scSend[0] = scSends.rev ? 1 : 0
        d.scSend[1] = scSends.dly ? 1 : 0
        d.scSend[2] = scSends.drv ? 1 : 0
        d.tableRef.initialize(repeating: WtRef(), count: tracks2)
        d.grainRef.initialize(repeating: GrainSrc(), count: tracks2)
        var keepTables: [WtTable] = []
        d.trackId.initialize(repeating: -1, count: tracks)
        d.params.initialize(repeating: 0, count: tracks2 * pc)
        d.gain.initialize(repeating: 0, count: tracks2)
        d.trim.initialize(repeating: 1, count: tracks)
        d.open.initialize(repeating: 0, count: tracks)
        d.midiOut.initialize(repeating: 0, count: tracks)
        d.sound.initialize(repeating: 0, count: tracks2)
        d.entryStart.initialize(repeating: 0, count: tracks2)
        d.entryCount.initialize(repeating: 0, count: tracks2)
        d.eHash.initialize(repeating: 0, count: entries)
        d.eLeft.initialize(repeating: nil, count: entries)
        d.eRight.initialize(repeating: nil, count: entries)
        d.eFrames.initialize(repeating: 0, count: entries)
        d.eFades.initialize(repeating: SampleFades(), count: entries)
        d.eChannels.initialize(repeating: 1, count: entries)
        d.eSliceStart.initialize(repeating: 0, count: entries)
        d.eSliceCount.initialize(repeating: 0, count: entries)
        d.eBpm.initialize(repeating: 0, count: entries)
        d.eOnsets.initialize(repeating: nil, count: entries)
        d.eOnsetCount.initialize(repeating: 0, count: entries)
        d.sliceAt.initialize(repeating: 0, count: slices)
        d.sliceNote.initialize(repeating: 0, count: slices)
        var keep: [SampleData] = []
        var e = 0
        var sl = 0
        d.trackCount = Swift.min(project.tracks.count, tracks)
        let order: [Int] = EqSpec.mixOrder(project, d.trackCount)
        for t in 0..<tracks { d.eqOrder[t] = t < order.count ? order[t] : t }
        d.eqDep.initialize(repeating: 0, count: tracks)
        for t in 0..<d.trackCount where EqSpec.listensToTrack(project, t, d.trackCount) { d.eqDep[t] = 1 }
        for t in 0..<d.trackCount {
            let tr = project.tracks[t]
            d.trackId[t] = tr.id
            // LEVEL ABSOLUTE — громкость ровно как в MIX: подстройка не действует.
            let tg: Float = levelRelative ? Float(Params.volGain(tr.trim)) : 1
            d.trim[t] = tg
            // Громкость каждого из двух звуков — клипа, который им звучит (TrackSound.vol), иначе дорожки.
            d.gain[t] = Float(Params.volGain(tr.vol(slot: slotOf[t]))) * tg
            d.gain[tracks + t] = Float(Params.volGain(tr.vol(slot: slotOf[tracks + t]))) * tg
            d.open[t] = project.audible(t) ? 1 : 0
            d.midiOut[t] = tr.midi.sends ? 1 : 0
        }
        // Сэмплы — свой звук шагов дорожек (во всех клипах).
        var stepSounds: [[String]] = [[String]](repeating: [], count: tracks)
        for t in 0..<d.trackCount {
            var seen = Set<String>()
            for c in project.tracks[t].clips {
                guard let c = c else { continue }
                for page in c.pages {
                    for st in page {
                        if let k = st.sound, !k.isEmpty, !k.contains(":"), !seen.contains(k) {
                            seen.insert(k)
                            stepSounds[t].append(k)
                        }
                    }
                }
            }
        }
        for u in 0..<tracks2 {
            let t = u % tracks
            guard t < d.trackCount, let snd = sounds[u] else { continue }
            if u >= tracks && d.alt[t] == 0 { continue }
            for (p, id) in VoiceParam.ids.enumerated() {
                d.params[u * pc + p] = Float(snd.params[id] ?? (id == "harm" && SynthKey.engine(snd.sample) == Jambo.sub ? 100.0 / 3 : Params.byId[id]?.def ?? 0))
            }
            d.scAmount[u] = Float(snd.params["sidechain"] ?? 0)
            for (k, id) in Params.modIds.enumerated() {
                d.mod[u * Params.modCount + k] = Float(snd.params[id] ?? Params.byId[id]?.def ?? 0)
            }
            for (l, id) in Params.lfoSyncIds.enumerated() { d.lfoSync[u * 3 + l] = (snd.params[id] ?? 0) >= 0.5 ? 1 : 0 }
            let tstr: Bool = (snd.params[Params.rateModeId] ?? 0) >= 0.5
            d.rateMode[u] = tstr ? (stretchBeat ? 2 : 1) : 0
            d.pitchKey[u] = (snd.params[Params.stepModeId("pitch")] ?? 0) >= 0.5 ? 1 : 0
            // Шкалы целей — по сетке звука дорожки (у синта свои пределы и ступени).
            var grid: [String: ParamDef] = [:]
            for p in Params.grid(sound: snd.sample) where !p.id.isEmpty { grid[p.id] = p }
            for (j, id) in ModTarget.ids.enumerated() {
                let i = u * ModTarget.count + j
                if let def = grid[id] ?? Params.byId[id] { d.scale[i] = ParamScale(def) }
                if let a = snd.assigns[id] {
                    d.asSrc[i] = Int8(a.lfo)
                    d.asAmt[i] = Float(a.amount)
                    d.asAny[u] = 1
                }
            }
            d.sound[u] = SoundKey.hash(snd.sample)
            // Гамма и нота нарезки — клипа, который играет этот звук (решение пользователя: своя у каждого клипа).
            let clipKey: (scale: Int, root: Int) = project.clipKey(t, slot: slotOf[u])
            if let wt = tables[snd.table] {
                keepTables.append(wt)
                d.tableRef[u] = WtRef(frames: wt.frames, sizes: UnsafePointer(wt.sizes), data: UnsafePointer(wt.data))
            }
            if let g = snd.grain, let s = samples[g] {
                keep.append(s)
                d.grainRef[u] = GrainSrc(left: s.left, right: s.channels > 1 ? s.right : nil, frames: s.frames,
                                         channels: s.channels, period: s.period)
            }
            d.entryStart[u] = Int32(e)
            var keys = snd.folder.sampleKeys
            if !snd.sample.isEmpty && !keys.contains(snd.sample) { keys.append(snd.sample) }
            // Свой звук шагов (S11b): сэмпл может быть уже не в папке (библиотека заменяет папку) — звучит дальше.
            for k in stepSounds[t] where !keys.contains(k) { keys.append(k) }
            for key in keys where e < entries {
                guard let s = samples[key] else { continue }
                keep.append(s)
                d.eHash[e] = SoundKey.hash(key)
                d.eLeft[e] = s.left
                d.eRight[e] = s.right
                d.eFrames[e] = s.frames
                d.eChannels[e] = Int32(s.channels)
                d.eFades[e] = (project.sampleFades[key] ?? SampleFades()).limited(to: s.frames)
                // Темп файла — только у дорожки в TSTR (определяется один раз на сэмпл).
                // С метками варпинга — и у дорожки в PTCH (▶ WARP играет в Rate Stretch).
                let wi: WarpInfo? = snd.warps?[key]
                if d.rateMode[u] != 0 || wi != nil {
                    SoundSnapshot.putWarp(&d, e, &wl, wi, s)
                }
                if d.rateMode[u] == 1 {
                    let o: OnsetList = s.onsets
                    d.eOnsets[e] = o.at
                    d.eOnsetCount[e] = o.count
                } else {
                    d.eOnsets[e] = nil
                    d.eOnsetCount[e] = 0
                }
                // Метки без ноты (только для случайной нарезки) сэмпл на ноты не нарезают.
                let marks: [SliceMark] = key.isEmpty ? [] : (snd.slices[key] ?? []).filter { !$0.isFree }
                let oct: Int = t < octaves.count ? octaves[t] : octave
                let notes = Slices.notes(marks, map: map, scale: clipKey.scale, root: clipKey.root, octave: oct)
                d.eSliceStart[e] = Int32(sl)
                var n = 0
                for (k, m) in marks.enumerated() where sl + n < slices {
                    d.sliceAt[sl + n] = m.at
                    d.sliceNote[sl + n] = Int32(notes[k])
                    n += 1
                }
                d.eSliceCount[e] = Int32(n)
                sl += n
                e += 1
            }
            d.entryCount[u] = Int32(e) - d.entryStart[u]
        }
        d.extraStart = e
        for key in extra where e < entries {
            guard let s = samples[key] else { continue }
            keep.append(s)
            d.eHash[e] = SoundKey.hash(key)
            d.eLeft[e] = s.left
            d.eRight[e] = s.right
            d.eFrames[e] = s.frames
            d.eChannels[e] = Int32(s.channels)
            d.eFades[e] = (project.sampleFades[key] ?? SampleFades()).limited(to: s.frames)
            d.eSliceStart[e] = Int32(sl)
            d.eSliceCount[e] = 0
            e += 1
        }
        d.extraCount = e - d.extraStart
        d.entryTotal = e
        // Референс (S15g): буферы держит снимок (keep), пока колбэк их читает.
        if let r = project.arrange.ref, let s = samples[r.key] {
            keep.append(s)
            d.refLeft = s.left
            d.refRight = s.right
            d.refFrames = s.frames
            d.refOffset = r.offset * AudioCore.sampleRate
            d.refGain = Float(Params.volGain(r.gain))
        }
        d.refB = refB
        data = d
        self.keep = keep
        self.keepTables = keepTables
        ownSlots = own
        altKeep = chosen
        SoundSnapshot.liveCount += 1
    }

    deinit {
        SoundSnapshot.liveCount -= 1
        ownSlots?.deallocate()
        data.alt.deallocate()
        data.altSlot.deallocate()
        data.trackId.deallocate()
        data.params.deallocate()
        data.gain.deallocate()
        data.trim.deallocate()
        data.open.deallocate()
        data.midiOut.deallocate()
        data.sound.deallocate()
        data.entryStart.deallocate()
        data.entryCount.deallocate()
        data.eHash.deallocate()
        data.eLeft.deallocate()
        data.eRight.deallocate()
        data.eFrames.deallocate()
        data.eFades.deallocate()
        data.eChannels.deallocate()
        data.eSliceStart.deallocate()
        data.eSliceCount.deallocate()
        data.eBpm.deallocate()
        data.eOnsets.deallocate()
        data.eOnsetCount.deallocate()
        data.sliceAt.deallocate()
        SoundSnapshot.freeWarp(data)
        data.sliceNote.deallocate()
        data.tableRef.deallocate()
        data.grainRef.deallocate()
        data.fx.deallocate()
        data.clipFx.deallocate()
        data.scAmount.deallocate()
        data.scSend.deallocate()
        data.mod.deallocate()
        data.asSrc.deallocate()
        data.asAmt.deallocate()
        data.scale.deallocate()
        data.asAny.deallocate()
        data.lfoSync.deallocate()
        data.rateMode.deallocate()
        data.pitchKey.deallocate()
        data.fxSrc.deallocate()
        data.fxAmt.deallocate()
        data.fxTrack.deallocate()
        data.fxScale.deallocate()
        data.master.deallocate()
        data.eq.deallocate()
        data.eqOrder.deallocate()
        data.eqDep.deallocate()
    }
}

extension SoundSnapshot {
    /// FX клипов дорожек: у клипа без своего значения (нет клипа, нет fx, нет ключа) — общее (d.fx).
    static func fillClipFx(_ d: SoundData, _ project: Project, _ tracks: Int) {
        let c: Int = Params.fxCount
        let slots: Int = Params.patternSlots
        let ids: [String] = Params.fxIds
        let n0: Int = Swift.min(project.tracks.count, tracks)
        var t: Int = 0
        while t < tracks {
            var k: Int = 0
            while k < slots {
                let row: UnsafeMutablePointer<Float> = d.clipFx + (t * slots + k) * c
                row.initialize(from: d.fx, count: c)
                if t < n0, k < project.tracks[t].clips.count, let f = project.tracks[t].clips[k]?.fx {
                    var p: Int = 0
                    while p < c {
                        if let v = f[ids[p]] { row[p] = Float(v) }
                        p += 1
                    }
                }
                k += 1
            }
            t += 1
        }
    }
}
