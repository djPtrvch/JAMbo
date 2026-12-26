import Foundation

// Голоса сэмплера и микшер дорожек (в колбэке).
// Голос: сэмпл (Start/End или маркер нарезки, кубическая интерполяция, край — 4 мс) → Attack/Decay
// (длинная нота держит уровень до конца, Decay — как Release) → Velocity → фильтр (LP/HP + Resonance) →
// Pan → шина дорожки → громкость микшера и гейт mute/solo → выход.
// Без выделений памяти после создания: голоса — массивы указателей.

/// Из колбэка в интерфейс: полоса воспроизведения (позиция считается в интерфейсе по времени от начала ноты).
public enum VoiceOut: Sendable {
    case none
    /// Голос v начал звучать в кадре frame: дорожка (−1 — предпрослушка), сэмпл, отрезок a…b (доли), скорость.
    case start(voice: Int, track: Int, hash: UInt64, frame: Int64, a: Double, b: Double, rate: Double, frames: Int)
    case end(voice: Int)
}

public final class Sampler: RenderJobs {
    /// Больше 48 голосов — самый старый гаснет за ~5 мс; ячеек с запасом на гаснущие.
    public static let maxVoices = 48
    static let slots = 64
    static let maxFrames = 4096
    public static let previewGain: Float = 0.7

    public let out = SPSCQueue<VoiceOut>(capacity: 2048, filler: .none)
    /// Ноты дорожек с MIDI OUT (SamplerMidi.swift) — для MidiOutPump.
    public let midiOut = SPSCQueue<MidiNoteOut>(capacity: 2048, filler: MidiNoteOut())
    public var sound: SoundData?
    /// Голоса синта (ставит AudioCore.installSynth); звук «mi:<n>» — ноты уходят туда, шины и микшер — общие.
    public internal(set) var synth: SynthVoices?
    /// Ключи звуков синта по движку (сравнение в колбэке без строк).
    let synthHash = UnsafeMutablePointer<UInt64>.allocate(capacity: SynthEngines.count)
    let sr: Double

    // Голоса (по ячейке).
    let active = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let fading = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let own = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let track = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let trackId = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let note = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let liveId = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let serial = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let srcL = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: slots)
    let srcR = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: slots)
    let srcFades = UnsafeMutablePointer<SampleFadeMix>.allocate(capacity: slots)
    let srcFrames = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let stereo = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let start = UnsafeMutablePointer<Int64>.allocate(capacity: slots)
    let pos = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let endPos = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    /// Начало отрезка (Start или маркер): реверс (RATE левее центра) идёт от endPos к beginPos.
    let beginPos = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let edge = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let noteRatio = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    /// Скорость указателя по сэмплу (со знаком; в TSTR — скорость времени, без высоты).
    let rate = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    /// RATE в TSTR: 1 — таймстретч NORMAL (StretchPV.swift), 2 — BEAT (Stretch.swift), 0 — без него; высота внутри
    /// кадра или зерна (нота и Pitch); темп файла (0 — скорость только от RATE).
    let tstr = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let grainRatio = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let srcBpm = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    /// Атаки сэмпла голоса (NORMAL: куски между атаками тянутся отдельно).
    let onsetAt = UnsafeMutablePointer<UnsafeMutablePointer<Double>?>.allocate(capacity: slots)
    let onsetCount = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    /// Варпинг голоса (SoundWarp.swift): меток, их копия (голос·warpCap: u и отсчёт сэмпла), указатель u.
    static let warpCap = 1024
    let warpN = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let warpU = UnsafeMutablePointer<Double>.allocate(capacity: slots * warpCap)
    let warpP = UnsafeMutablePointer<Double>.allocate(capacity: slots * warpCap)
    let uPos = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let stretch = Stretcher(slots: slots)
    let vocoder = Vocoder(slots: slots)
    let attackF = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let decaySec = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let decayK = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let holdEnd = UnsafeMutablePointer<Int64>.allocate(capacity: slots)
    let released = UnsafeMutablePointer<UInt8>.allocate(capacity: slots)
    let env = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let stopAt = UnsafeMutablePointer<Int64>.allocate(capacity: slots)
    let fadeAt = UnsafeMutablePointer<Int64>.allocate(capacity: slots)
    let fadeK = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let fadeG = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let level = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let pan = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let width = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let widthPhase = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    /// Посылы голоса (Reverb, Delay, Drive; 0…1, сглаженные).
    let send = UnsafeMutablePointer<Float>.allocate(capacity: slots * 3)
    let hz = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let qDb = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    let ftype = UnsafeMutablePointer<Int>.allocate(capacity: slots)
    let coef = UnsafeMutablePointer<Biquad>.allocate(capacity: slots)
    /// Состояние фильтра (прямая форма I: x1, x2, y1, y2 на канал; не раздувается, когда частота быстро едет).
    let z = UnsafeMutablePointer<Float>.allocate(capacity: slots * 8)
    /// Доля фильтра в выходе (1; при скачке — к сухому сигналу и обратно, Biquad.glide).
    let fdip = UnsafeMutablePointer<Float>.allocate(capacity: slots)
    let lockMask = UnsafeMutablePointer<VoiceMask>.allocate(capacity: slots)
    let lockVal = UnsafeMutablePointer<Float>.allocate(capacity: slots * VoiceParam.count)
    var nextSerial = 0

    // Шины дорожек, микшер.
    let busL = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * maxFrames)
    let busR = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * maxFrames)
    let used = UnsafeMutablePointer<UInt8>.allocate(capacity: SoundData.maxTracks)
    let volCur = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks)
    let gateCur = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks)
    /// Шины посылов дорожек: (дорожка·3 + посыл)·maxFrames; sendUsed — шины дорожки очищены в этом блоке.
    let sendL = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * 3 * maxFrames)
    let sendR = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * 3 * maxFrames)
    let sendUsed = UnsafeMutablePointer<UInt8>.allocate(capacity: SoundData.maxTracks)
    /// Глубина Sidechain дорожки (сглаженная) и переключатели посылов.
    let duckCur = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks)
    let flagCur = UnsafeMutablePointer<Float>.allocate(capacity: 3)
    /// Шины эффектов и Sidechain (ставит AudioCore; nil — без эффектов, как в тестах сэмплера).
    public var fx: FxRack?
    /// EQ дорожек (до Sidechain и громкости микшера; TrackEqs).
    public var eqs: TrackEqs?
    /// Многоядерный режим (ставит AudioCore): EQ дорожек, которые не слушают другие, — задания до микшера (17.11).
    public var pool: RenderPool?
    /// Задания EQ блока: дорожки; eqDone — EQ дорожки уже посчитан (микшер его пропускает).
    let eqJobs = UnsafeMutablePointer<Int>.allocate(capacity: SoundData.maxTracks)
    let eqDone = UnsafeMutablePointer<UInt8>.allocate(capacity: SoundData.maxTracks)
    var eqJobData: SoundData?
    var eqJobN: Int = 0
    var eqJobSends: Bool = false
    /// Выходы дорожек после громкости микшера, до mute (дорожка·maxFrames) — источники динамических полос EQ.
    public let outL = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * maxFrames)
    public let outR = UnsafeMutablePointer<Float>.allocate(capacity: SoundData.maxTracks * maxFrames)
    /// Сдвиги динамических полос для экрана (ставит AudioCore).
    public var eqDyn: EqDynLevels?
    /// Прослушивание полосы EQ дорожки (после её EQ, во всех линиях).
    public var eqListen: EqListen?
    /// P-lock громкостей играющего шага MIX (Sequencer.mixLockMask / mixLockGain; ставит AudioCore).
    public var mixLockMask: UnsafeMutablePointer<UInt16>?
    public var mixLockGain: UnsafeMutablePointer<Float>?
    /// Точки съёма спектров EQ (ставит AudioCore).
    public var spectra: Spectra?
    /// Пики дорожек для измерителя и метров MIX, громкость показанной дорожки (ставит AudioCore).
    public var levels: Levels?
    /// Замеры колбэка по разделам (S14a; задаёт AudioCore).
    public var profile: RenderProfile?
    /// Запись стемов (S11d): гейт mute/solo по отсчётам (дорожка·maxFrames) — пишет микшер; nil — запись не идёт.
    var stemGate: UnsafeMutablePointer<Float>?
    /// Сигнал показанной дорожки (после громкости, до mute/solo) — для LUFS.
    let meterL = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    let meterR = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    /// Модуляция LFO/ENV (ставит AudioCore); modFrame — кадр ноты, которую сейчас запускают.
    public var mod: ModEngine?
    var modFrame: Int64 = 0
    /// Темп (время Delay по долям такта) — ставит AudioCore на блок.
    public var bpm: Double = 120

    // Предпрослушка (▶ редактора): сэмпл в исходной высоте сразу на выход.
    var pvL: UnsafeMutablePointer<Float>?
    var pvR: UnsafeMutablePointer<Float>?
    var pvFades = SampleFadeMix()
    var pvFrames = 0
    var pvPos: Double = 0
    var pvEnd: Double = 0
    var pvGain: Float = 0
    var pvStop: Bool = false
    var pvStereo = false
    /// Ячейка полосы предпрослушки в сообщениях VoiceOut.
    public static let previewVoice = 99
    /// ▶ WARP (SoundWarp.swift): нота идёт сейчас (весь сэмпл, режим stretch), голос — её (liveId warpLive).
    var warpPv: Bool = false
    private var warpFXTracks: UInt16 = 0
    private(set) var renderedWarpPreview = false
    static let warpLive = -9

    // Ноты для retrigger и живых нот.
    let one = UnsafeMutablePointer<Int16>.allocate(capacity: 1)
    let scratch = UnsafeMutablePointer<Float>.allocate(capacity: VoiceParam.count)

    public init(sampleRate: Double) {
        sr = sampleRate
        eqJobs.initialize(repeating: 0, count: SoundData.maxTracks)
        eqDone.initialize(repeating: 0, count: SoundData.maxTracks)
        let s = Sampler.slots
        active.initialize(repeating: 0, count: s)
        fading.initialize(repeating: 0, count: s)
        own.initialize(repeating: 0, count: s)
        track.initialize(repeating: 0, count: s)
        trackId.initialize(repeating: 0, count: s)
        note.initialize(repeating: 0, count: s)
        liveId.initialize(repeating: -1, count: s)
        serial.initialize(repeating: 0, count: s)
        srcL.initialize(repeating: nil, count: s)
        srcR.initialize(repeating: nil, count: s)
        srcFades.initialize(repeating: SampleFadeMix(), count: s)
        srcFrames.initialize(repeating: 0, count: s)
        stereo.initialize(repeating: 0, count: s)
        start.initialize(repeating: 0, count: s)
        pos.initialize(repeating: 0, count: s)
        endPos.initialize(repeating: 0, count: s)
        beginPos.initialize(repeating: 0, count: s)
        tstr.initialize(repeating: 0, count: s)
        grainRatio.initialize(repeating: 1, count: s)
        srcBpm.initialize(repeating: 0, count: s)
        onsetAt.initialize(repeating: nil, count: s)
        onsetCount.initialize(repeating: 0, count: s)
        warpN.initialize(repeating: 0, count: s)
        warpU.initialize(repeating: 0, count: s * Sampler.warpCap)
        warpP.initialize(repeating: 0, count: s * Sampler.warpCap)
        uPos.initialize(repeating: 0, count: s)
        edge.initialize(repeating: 1, count: s)
        noteRatio.initialize(repeating: 1, count: s)
        rate.initialize(repeating: 1, count: s)
        attackF.initialize(repeating: 48, count: s)
        decaySec.initialize(repeating: 0.5, count: s)
        decayK.initialize(repeating: 0, count: s)
        holdEnd.initialize(repeating: 0, count: s)
        released.initialize(repeating: 0, count: s)
        env.initialize(repeating: 0, count: s)
        stopAt.initialize(repeating: 0, count: s)
        fadeAt.initialize(repeating: Int64.max, count: s)
        fadeK.initialize(repeating: 1, count: s)
        fadeG.initialize(repeating: 1, count: s)
        level.initialize(repeating: 1, count: s)
        pan.initialize(repeating: 0, count: s)
        width.initialize(repeating: 0, count: s)
        widthPhase.initialize(repeating: 0, count: s)
        send.initialize(repeating: 0, count: s * 3)
        sendL.initialize(repeating: 0, count: SoundData.maxTracks * 3 * Sampler.maxFrames)
        sendR.initialize(repeating: 0, count: SoundData.maxTracks * 3 * Sampler.maxFrames)
        sendUsed.initialize(repeating: 0, count: SoundData.maxTracks)
        duckCur.initialize(repeating: 0, count: SoundData.maxTracks)
        flagCur.initialize(repeating: -1, count: 3)
        hz.initialize(repeating: 20000, count: s)
        qDb.initialize(repeating: 0.7, count: s)
        ftype.initialize(repeating: -1, count: s)
        coef.initialize(repeating: Biquad(), count: s)
        z.initialize(repeating: 0, count: s * 8)
        fdip.initialize(repeating: 1, count: s)
        lockMask.initialize(repeating: 0, count: s)
        lockVal.initialize(repeating: 0, count: s * VoiceParam.count)
        busL.initialize(repeating: 0, count: SoundData.maxTracks * Sampler.maxFrames)
        busR.initialize(repeating: 0, count: SoundData.maxTracks * Sampler.maxFrames)
        outL.initialize(repeating: 0, count: SoundData.maxTracks * Sampler.maxFrames)
        outR.initialize(repeating: 0, count: SoundData.maxTracks * Sampler.maxFrames)
        used.initialize(repeating: 0, count: SoundData.maxTracks)
        volCur.initialize(repeating: -1, count: SoundData.maxTracks)
        gateCur.initialize(repeating: -1, count: SoundData.maxTracks)
        one.initialize(to: 0)
        scratch.initialize(repeating: 0, count: VoiceParam.count)
        // Номера без движка — 0: такой звук не синт.
        synthHash.initialize(repeating: 0, count: SynthEngines.count)
        for e in SynthEngines.all { synthHash[e.id] = SoundKey.hash(SynthKey.key(e.id)) }
    }

    deinit {
        for p in [active, fading, own, stereo, released, used, sendUsed, tstr] as [UnsafeMutablePointer<UInt8>] { p.deallocate() }
        for p in [send, sendL, sendR, duckCur, flagCur, meterL, meterR] { p.deallocate() }
        for p in [track, trackId, note, liveId, serial, srcFrames, ftype, onsetCount, warpN] as [UnsafeMutablePointer<Int>] { p.deallocate() }
        for p in [pos, endPos, beginPos, edge, noteRatio, rate, grainRatio, srcBpm, attackF, decaySec, hz, qDb, warpU, warpP, uPos] as [UnsafeMutablePointer<Double>] { p.deallocate() }
        for p in [start, holdEnd, stopAt, fadeAt] as [UnsafeMutablePointer<Int64>] { p.deallocate() }
        for p in [decayK, env, fadeK, fadeG, level, pan, width, widthPhase, z, fdip, lockVal, busL, busR, outL, outR, volCur, gateCur, scratch] as [UnsafeMutablePointer<Float>] {
            p.deallocate()
        }
        srcFades.deallocate()
        srcL.deallocate()
        onsetAt.deallocate()
        srcR.deallocate()
        coef.deallocate()
        lockMask.deallocate()
        one.deallocate()
        synthHash.deallocate()
    }


    /// Сколько голосов звучит (для тестов и диагностики).
    public var activeCount: Int {
        var n = 0
        for v in 0..<Sampler.slots where active[v] != 0 { n += 1 }
        return n
    }

    // MARK: — звук

    @inline(__always)
    private static func cubic(_ p: UnsafeMutablePointer<Float>, _ n: Int, _ x: Double) -> Float {
        if x < 0 { return 0 }
        let i = Int(x)
        let f = Float(x - Double(i))
        let ym1: Float = i >= 1 && i - 1 < n ? p[i - 1] : 0
        let y0: Float = i < n ? p[i] : 0
        let y1: Float = i + 1 < n ? p[i + 1] : 0
        let y2: Float = i + 2 < n ? p[i + 2] : 0
        let c1: Float = 0.5 * (y1 - ym1)
        let c2: Float = ym1 - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3: Float = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        return ((c3 * f + c2) * f + c1) * f + y0
    }

    /// Блок: голоса в шины дорожек, микшер (громкость, mute/solo) и предпрослушка — прибавляются к left/right.
    public func render(blockStart: Int64, frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let n = Swift.min(frames, Sampler.maxFrames)
        guard let d = sound else { return }
        var warpTracks: UInt16 = 0
        vocoder.block = n
        for t in 0..<SoundData.maxTracks { used[t] = 0 }
        for v in 0..<Sampler.slots where active[v] != 0 {
            let t = track[v]
            if t >= d.trackCount { finish(v); continue }
            if used[t] == 0 {
                (busL + t * Sampler.maxFrames).update(repeating: 0, count: n)
                (busR + t * Sampler.maxFrames).update(repeating: 0, count: n)
                clearSends(t, n)
                used[t] = 1
            }
            if liveId[v] == Sampler.warpLive { warpTracks |= UInt16(1) << t }
            renderVoice(v, d, blockStart, n)
        }
        let pf: RenderProfile? = profile
        pf?.lap(RenderProfile.voices)
        synth?.render(d, blockStart: blockStart, frames: n, busL: busL, busR: busR, sendL: sendL, sendR: sendR,
                      used: used, stride: Sampler.maxFrames)
        pf?.lap(RenderProfile.synth)
        wakeEqs(d, n)
        pf?.lap(RenderProfile.eq)
        fx?.prepare(blockStart: blockStart, frames: n)
        pf?.lap(RenderProfile.fx)
        mix(d, n, left, right)
        pf?.lap(RenderProfile.mix)
        fx?.process(frames: n, bpm: bpm, left: left, right: right)
        trackWarpPreview(warpTracks, count: d.trackCount)
        pf?.lap(RenderProfile.fx)
    }

    /// Посылы WARP могут звучать после окончания голоса. Ждём перехода эффектов в штатный режим сна.
    private func trackWarpPreview(_ tracks: UInt16, count: Int) {
        warpFXTracks |= tracks
        renderedWarpPreview = warpFXTracks != 0
        guard renderedWarpPreview else { return }
        guard let fx else {
            warpFXTracks = 0
            return
        }
        var pending = warpFXTracks
        while pending != 0 {
            let t = pending.trailingZeroBitCount
            let bit = UInt16(1) << t
            if t >= count || (fx.revIdle(t) && fx.dlyIdle(t) && fx.odIdle(t)) {
                warpFXTracks &= ~bit
            }
            pending &= ~bit
        }
    }

    /// Шины посылов дорожки t — с нуля (n отсчётов).
    @inline(__always)
    private func clearSends(_ t: Int, _ n: Int) {
        var k = 0
        while k < 3 {
            (sendL + (t * 3 + k) * Sampler.maxFrames).update(repeating: 0, count: n)
            (sendR + (t * 3 + k) * Sampler.maxFrames).update(repeating: 0, count: n)
            k += 1
        }
    }

    private func renderVoice(_ v: Int, _ d: SoundData, _ blockStart: Int64, _ n: Int) {
        guard let l = srcL[v], let r = srcR[v] else { finish(v); return }
        let t = track[v]
        let mask = lockMask[v]
        let base = v * VoiceParam.count
        // Ручки дорожки меняют звучащую ноту сразу; p-lock шага держит своё.
        let modE: ModEngine? = mod != nil && mod!.modulated(t) ? mod : nil
        @inline(__always) func val(_ p: Int) -> Double {
            var x: Double = Double(d.param(t, p))
            if mask & (VoiceMask(1) << VoiceMask(p)) != 0 { x = Double(lockVal[base + p]) }
            if let mm = modE { x = mm.value(t, p, x, blockStart) }
            return x
        }
        // RATE: PTCH — множитель скорости со сменой высоты; TSTR — скорость времени (темп проекта к темпу файла),
        // высота — внутри зерна.
        let ts: Bool = tstr[v] != 0
        let rateK: Double = liveId[v] == Sampler.warpLive ? 1 : val(VoiceParam.rate) / 100
        let pitchR: Double = noteRatio[v] * pow(2, val(VoiceParam.pitch) / 12)
        let tempoK: Double = srcBpm[v] > 0 ? bpm / srcBpm[v] : 1
        let rateT: Double = ts ? tempoK * rateK : pitchR * rateK
        let levelT = Float(pow(val(VoiceParam.level) / 127, 1.5))
        let sb = v * 3
        let send0T = Float(val(VoiceParam.reverb) / 100), send1T = Float(val(VoiceParam.delay) / 100)
        let send2T = Float(val(VoiceParam.drive) / 100)
        let sends0L = sendL + t * 3 * Sampler.maxFrames, sends0R = sendR + t * 3 * Sampler.maxFrames
        let mf = Sampler.maxFrames
        let panT = Float(Swift.max(-1, Swift.min(1, val(VoiceParam.pan) / 64)))
        let fk = Biquad.knob(val(VoiceParam.filter), reso: val(VoiceParam.reso), type: val(VoiceParam.ftype), ladder: false)
        let sub = 32
        let ks: Double = 1 - exp(-Double(sub) / (0.01 * sr))
        let kf: Double = 1 - exp(-Double(sub) / (0.015 * sr))
        let sampleFades = srcFades + v
        let hasSampleFades = sampleFades.pointee.enabled
        let frames = srcFrames[v]
        let st = stereo[v] != 0
        let widthT = VoiceParam.widthGain(val(VoiceParam.width))
        let zb = v * 8
        var i = 0
        while i < n {
            let m = Swift.min(sub, n - i)
            // Сглаживание ручек по кусочкам (10 мс, фильтр — 15 мс).
            rate[v] += (rateT - rate[v]) * ks
            grainRatio[v] += (pitchR - grainRatio[v]) * ks
            level[v] += (levelT - level[v]) * Float(ks)
            pan[v] += (panT - pan[v]) * Float(ks)
            width[v] += (widthT - width[v]) * Float(ks)
            if widthT == 0 && width[v] < 1e-5 { width[v] = 0 }
            let spread = width[v]
            send[sb] += (send0T - send[sb]) * Float(ks)
            send[sb + 1] += (send1T - send[sb + 1]) * Float(ks)
            send[sb + 2] += (send2T - send[sb + 2]) * Float(ks)
            let sg0 = send[sb], sg1 = send[sb + 1], sg2 = send[sb + 2]
            let hasSend: Bool = sg0 > 1e-6 || sg1 > 1e-6 || sg2 > 1e-6
            let h0 = hz[v]
            let q0 = qDb[v]
            // Частота — плавно; скачок (HP ↔ LP, выкл., частота дальше 4 раз) — выход на сухой сигнал за 20 мс (с HP — 80 мс; S-кривая), фильтр
            // сразу на цель, обратно на фильтр (проезд частоты через низы давал всплеск).
            let g0: Float = fdip[v]
            let swap: Bool = Biquad.glide(&ftype[v], &hz[v], fk.type, fk.hz, kf)
            let dg: Float = Float(Double(m) / (Biquad.fadeTime * sr))
            let dgOut: Float = ftype[v] == 1 ? Float(Double(m) / (Biquad.fadeHpTime * sr)) : dg
            var retype: Bool = false
            if swap && g0 <= 0 {
                ftype[v] = fk.type
                hz[v] = fk.hz
                for k in 0..<8 { z[zb + k] = 0 }
                retype = true
            }
            fdip[v] = swap && !retype ? Swift.max(0, g0 - dgOut) : Swift.min(1, g0 + dg)
            qDb[v] += (fk.q - qDb[v]) * kf
            if retype || abs(hz[v] - h0) > 1e-6 || abs(qDb[v] - q0) > 1e-6 {
                coef[v].set(type: ftype[v], hz: hz[v], qDb: qDb[v], sampleRate: sr)
            }
            let c: Biquad = coef[v]
            // Доля фильтра в выходе — по отсчётам куска (S-кривая перехода, Biquad.mix).
            var fq: Float = retype ? 0 : Biquad.mix(g0)
            let dfq: Float = (Biquad.mix(fdip[v]) - fq) / Float(m)
            let pn = pan[v]
            // Панорама: моно — cos/sin; стерео — перекрёстно в сторону панорамы.
            let x: Float = st ? (pn <= 0 ? pn + 1 : pn) : (pn + 1) / 2
            let gc = cos(x * Float.pi / 2)
            let gs = sin(x * Float.pi / 2)
            let sideGain = 0.5 * spread * Swift.min(gc, gs)
            var rt: Double = rate[v]
            let skip: Int = Int(Swift.max(0, Swift.min(Int64(m), start[v] - (blockStart + Int64(i)))))
            // WARP: указатель u идёт со скоростью rate, отсчёт сэмпла — по карте; скорость куска — по карте.
            if ts && warpN[v] > 0 && m > skip { rt = warpChunk(v, rt, m - skip) }
            // PTCH около остановки (|RATE| < 5 %) — тише до нуля, как у останавливающейся пластинки.
            let lv: Float = ts ? level[v] : level[v] * Float(Swift.min(1, Swift.abs(rt) * 20))
            let beat: Bool = tstr[v] == 2
            if ts {
                if beat {
                    stretch.fill(v, l, r, frames, st, pos[v], rt, grainRatio[v], m, skip, beginPos[v], endPos[v])
                } else {
                    vocoder.fill(v, l, r, frames, st, pos[v], rt, grainRatio[v], m, skip, beginPos[v], endPos[v],
                                 onsetAt[v], onsetCount[v], blockStart + Int64(i))
                }
            }
            let tsL = beat ? stretch.outL : vocoder.outL, tsR = beat ? stretch.outR : vocoder.outR
            for j in 0..<m {
                let frame = blockStart + Int64(i + j)
                if frame < start[v] { continue }
                let ended: Bool = rt >= 0 ? pos[v] >= endPos[v] || pos[v] >= Double(frames) : pos[v] <= beginPos[v]
                if frame >= stopAt[v] || ended {
                    finish(v)
                    return
                }
                // Огибающая: атака линейно, удержание, затем Decay как Release (экспонента, τ = Decay/4).
                var e: Float
                if frame >= holdEnd[v] {
                    if released[v] == 0 {
                        released[v] = 1
                        let tt = Double(frame - start[v])
                        env[v] = tt < attackF[v] ? Float(tt / attackF[v]) : 1
                    }
                    env[v] *= decayK[v]
                    e = env[v]
                } else {
                    let tt = Double(frame - start[v])
                    e = tt < attackF[v] ? Float(tt / attackF[v]) : 1
                    env[v] = e
                }
                if frame >= fadeAt[v] { fadeG[v] *= fadeK[v] }
                let remain: Double = rt > 1e-9 ? (endPos[v] - pos[v]) / rt
                    : (rt < -1e-9 ? (pos[v] - beginPos[v]) / -rt : 1e12)
                let eg = Float(Swift.min(1, remain / edge[v]))
                var g: Float = e * eg * lv * fadeG[v]
                if hasSampleFades { g *= sampleFades.pointee.gain(at: pos[v], frames: frames) }
                var a: Float = (ts ? tsL[j] : Sampler.cubic(l, frames, pos[v])) * g
                var b: Float = st ? (ts ? tsR[j] : Sampler.cubic(r, frames, pos[v])) * g : 0
                // Фильтр (прямая форма I).
                let ya: Float = c.b0 * a + c.b1 * z[zb] + c.b2 * z[zb + 1] - c.a1 * z[zb + 2] - c.a2 * z[zb + 3]
                z[zb + 1] = z[zb]
                z[zb] = a
                z[zb + 3] = z[zb + 2]
                z[zb + 2] = ya
                fq += dfq
                a += (ya - a) * fq
                if st {
                    let yb: Float = c.b0 * b + c.b1 * z[zb + 4] + c.b2 * z[zb + 5] - c.a1 * z[zb + 6] - c.a2 * z[zb + 7]
                    z[zb + 5] = z[zb + 4]
                    z[zb + 4] = b
                    z[zb + 7] = z[zb + 6]
                    z[zb + 6] = yb
                    b += (yb - b) * fq
                }
                let k = t * Sampler.maxFrames + i + j
                let oa: Float
                let ob: Float
                if st {
                    VoiceParam.widenStereo(&a, &b, spread)
                    if pn <= 0 {
                        oa = a + b * gc
                        ob = b * gs
                    } else {
                        oa = a * gc
                        ob = b + a * gs
                    }
                } else {
                    let side = VoiceParam.monoWidthSide(a, gain: sideGain, state: &widthPhase[v])
                    oa = a * gc + side
                    ob = a * gs - side
                }
                busL[k] += oa
                busR[k] += ob
                // Посылы голоса — после Pan.
                if hasSend {
                    let q = i + j
                    sends0L[q] += oa * sg0
                    sends0R[q] += ob * sg0
                    sends0L[mf + q] += oa * sg1
                    sends0R[mf + q] += ob * sg1
                    sends0L[2 * mf + q] += oa * sg2
                    sends0R[2 * mf + q] += ob * sg2
                }
                pos[v] += rt
            }
            // Денормалы в состоянии фильтра.
            for k in 0..<8 where abs(z[zb + k]) < 1e-20 { z[zb + k] = 0 }
            i += m
        }
    }
}
