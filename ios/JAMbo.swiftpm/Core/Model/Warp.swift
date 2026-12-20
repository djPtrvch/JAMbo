import Foundation

// WARP (варпинг сэмпла, docs/ai/sound-sampler.md): метки — место в сэмпле (доля длины) и его доля (в четвертях от
// начала сэмпла). Карта времени: между метками — линейно, до первой и после последней — по BPM файла. Действует только
// в Rate Stretch: голос идёт по долям в темпе проекта. Метки — у дорожки по ключу сэмпла, как маркеры нарезки.

/// Метка варпинга: доля длины сэмпла 0…1 и её доля (четверти от начала сэмпла).
public struct WarpMark: Codable, Equatable, Sendable {
    public var at: Double
    public var beat: Double

    public init(at: Double, beat: Double) {
        self.at = at
        self.beat = beat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        at = try c.read(Double.self, "at")
        beat = try c.read(Double.self, "beat")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(at, "at")
        try c.write(beat, "beat")
    }
}

/// Варпинг сэмпла: свой BPM файла (nil — определённый сам) и метки по возрастанию at и beat.
public struct WarpInfo: Codable, Equatable, Sendable {
    public var bpm: Double? = nil
    public var marks: [WarpMark] = []
    /// Обход карты из старых проектов. Ручная правка меток активирует карту.
    public var off: Bool? = nil
    /// Положение 1.1.1 в четвертях карты до сдвига сетки.
    public var gridOrigin: Double? = nil

    public init(bpm: Double? = nil, marks: [WarpMark] = []) {
        self.bpm = bpm
        self.marks = marks
    }

    public var isEmpty: Bool { return bpm == nil && marks.isEmpty && gridOrigin == nil }
    public var isOff: Bool { return off == true }
}

/// Карта времени сэмпла: отсчёты ↔ доли.
public struct WarpMap: Sendable {
    /// Метки: отсчёт и доля (по возрастанию обоих).
    public let pos: [Double]
    public let beats: [Double]
    /// Отсчётов на долю в темпе файла.
    public let perBeat: Double
    public let gridOrigin: Double

    /// Самые узкие допуски: между метками не меньше 1/64 доли и 1 мс.
    public static let minBeat: Double = 1.0 / 64
    public static let minFrames: Double = 48
    public static let bpmMin: Double = 20
    public static let bpmMax: Double = 400
    /// BPM файла, если не определился (короткий звук) и не задан.
    public static let fallbackBpm: Double = 120

    public init(_ info: WarpInfo, frames: Int, bpm: Double) {
        pos = info.marks.map { $0.at * Double(frames) }
        let origin = info.gridOrigin ?? 0
        gridOrigin = origin
        beats = info.marks.map { $0.beat - origin }
        perBeat = AudioCore.sampleRate * 60 / Swift.max(1, bpm)
    }

    public static func sourceBpm(_ info: WarpInfo?, detected: Double) -> Double? {
        if let b = info?.bpm, (bpmMin...bpmMax).contains(b) { return b }
        return (bpmMin...bpmMax).contains(detected) ? detected : nil
    }

    /// 120 используется как масштаб редактора при неизвестном темпе.
    public static func bpm(_ info: WarpInfo?, detected: Double) -> Double {
        return sourceBpm(info, detected: detected) ?? fallbackBpm
    }

    /// Доля отсчёта p.
    public func beat(_ p: Double) -> Double {
        let n = pos.count
        if n == 0 { return p / perBeat - gridOrigin }
        if p <= pos[0] { return beats[0] - (pos[0] - p) / perBeat }
        if p >= pos[n - 1] { return beats[n - 1] + (p - pos[n - 1]) / perBeat }
        var k = 1
        while pos[k] < p { k += 1 }
        let f: Double = (p - pos[k - 1]) / Swift.max(1e-9, pos[k] - pos[k - 1])
        return beats[k - 1] + f * (beats[k] - beats[k - 1])
    }

    /// Отсчёт доли b.
    public func position(_ b: Double) -> Double {
        let n = beats.count
        if n == 0 { return (b + gridOrigin) * perBeat }
        if b <= beats[0] { return pos[0] - (beats[0] - b) * perBeat }
        if b >= beats[n - 1] { return pos[n - 1] + (b - beats[n - 1]) * perBeat }
        var k = 1
        while beats[k] < b { k += 1 }
        let f: Double = (b - beats[k - 1]) / Swift.max(1e-9, beats[k] - beats[k - 1])
        return pos[k - 1] + f * (pos[k] - pos[k - 1])
    }


}

extension Track {
    public func warpInfo(_ key: String) -> WarpInfo {
        if key.isEmpty { return WarpInfo() }
        return warps[key] ?? WarpInfo()
    }

    mutating func putWarp(_ key: String, _ w: WarpInfo) {
        if key.isEmpty { return }
        warps[key] = w.isEmpty ? nil : w
    }

    /// BPM файла (nil — определённый сам), в пределах 20…400.
    public mutating func setWarpBpm(_ key: String, _ bpm: Double?, frames: Int = 0, detectedBpm: Double = 0) {
        var w = warpInfo(key)
        let before = w
        w.bpm = bpm.flatMap { $0.isFinite ? Swift.min(WarpMap.bpmMax, Swift.max(WarpMap.bpmMin, $0)) : nil }
        if frames > 0 && before.gridOrigin != nil {
            let oldMap = WarpMap(before, frames: frames, bpm: WarpMap.bpm(before, detected: detectedBpm))
            let newMap = WarpMap(w, frames: frames, bpm: WarpMap.bpm(w, detected: detectedBpm))
            w.gridOrigin = newMap.beat(oldMap.position(0)) + newMap.gridOrigin
        }
        putWarp(key, w)
    }

    /// Новая метка в отсчёте at (доля длины) — на её нынешней доле (звук не меняется); номер метки или nil (слишком
    /// близко к соседней).
    @discardableResult
    public mutating func addWarp(_ key: String, at: Double, frames: Int, detectedBpm: Double) -> Int? {
        var w = warpInfo(key)
        if w.marks.isEmpty && w.gridOrigin == nil { w.gridOrigin = 0 }
        let a: Double = Swift.min(1, Swift.max(0, at))
        let map = WarpMap(w, frames: frames, bpm: WarpMap.bpm(w, detected: detectedBpm))
        let p: Double = a * Double(frames)
        for m in w.marks where Swift.abs(m.at * Double(frames) - p) < WarpMap.minFrames { return nil }
        let k: Int = w.marks.firstIndex { $0.at > a } ?? w.marks.count
        w.marks.insert(WarpMark(at: a, beat: map.beat(p) + map.gridOrigin), at: k)
        w.off = nil
        putWarp(key, w)
        return k
    }

    /// Метка начала сэмпла (доля длины 0; нет — ставится на нынешней доле, звук не меняется); её номер — 0.
    @discardableResult
    public mutating func warpStart(_ key: String, frames: Int, detectedBpm: Double) -> Int {
        var w = warpInfo(key)
        if let f = w.marks.first, f.at * Double(frames) < WarpMap.minFrames { return 0 }
        if w.marks.isEmpty && w.gridOrigin == nil { w.gridOrigin = 0 }
        let map = WarpMap(w, frames: frames, bpm: WarpMap.bpm(w, detected: detectedBpm))
        w.marks.insert(WarpMark(at: 0, beat: map.beat(0) + map.gridOrigin), at: 0)
        putWarp(key, w)
        return 0
    }

    /// Доля метки idx — в пределах соседей (не ближе 1/64 доли).
    public mutating func moveWarp(_ key: String, _ idx: Int, beat: Double) {
        var w = warpInfo(key)
        guard idx >= 0, idx < w.marks.count else { return }
        let lo: Double = idx > 0 ? w.marks[idx - 1].beat + WarpMap.minBeat : -Double.greatestFiniteMagnitude
        let hi: Double = idx + 1 < w.marks.count ? w.marks[idx + 1].beat - WarpMap.minBeat : Double.greatestFiniteMagnitude
        if lo > hi { return }
        w.off = nil
        w.marks[idx].beat = Swift.min(hi, Swift.max(lo, beat + (w.gridOrigin ?? 0)))
        putWarp(key, w)
    }

    /// Верхний флажок: метка idx — в другое место сэмпла (at, доля длины) и на долю beat; место и доля — в пределах
    /// соседей (не ближе 1 мс и 1/64 доли).
    public mutating func placeWarp(_ key: String, _ idx: Int, at: Double, beat: Double, frames: Int) {
        var w = warpInfo(key)
        guard idx >= 0, idx < w.marks.count, frames > 0 else { return }
        let gap: Double = WarpMap.minFrames / Double(frames)
        let aLo: Double = idx > 0 ? w.marks[idx - 1].at + gap : 0
        let aHi: Double = idx + 1 < w.marks.count ? w.marks[idx + 1].at - gap : 1
        let bLo: Double = idx > 0 ? w.marks[idx - 1].beat + WarpMap.minBeat : -Double.greatestFiniteMagnitude
        let bHi: Double = idx + 1 < w.marks.count ? w.marks[idx + 1].beat - WarpMap.minBeat : Double.greatestFiniteMagnitude
        if aLo > aHi || bLo > bHi { return }
        w.marks[idx].at = Swift.min(aHi, Swift.max(aLo, at))
        w.off = nil
        w.marks[idx].beat = Swift.min(bHi, Swift.max(bLo, beat + (w.gridOrigin ?? 0)))
        putWarp(key, w)
    }

    public mutating func deleteWarp(_ key: String, _ idx: Int) {
        var w = warpInfo(key)
        guard idx >= 0, idx < w.marks.count else { return }
        w.marks.remove(at: idx)
        putWarp(key, w)
    }

    /// CLEAR WARP: снять деформацию, сохранив темп и позицию 1.1.1.
    public mutating func clearWarp(_ key: String, frames: Int, detectedBpm: Double) {
        var w = warpInfo(key)
        let map = WarpMap(w, frames: frames, bpm: WarpMap.bpm(w, detected: detectedBpm))
        if w.gridOrigin != nil || !w.marks.isEmpty { w.gridOrigin = map.position(0) / map.perBeat }
        w.bpm = WarpMap.sourceBpm(w, detected: detectedBpm)
        w.marks = []
        w.off = nil
        putWarp(key, w)
    }

    public mutating func setWarpDownbeat(_ key: String, at: Double, frames: Int, detectedBpm: Double) {
        var w = warpInfo(key)
        let map = WarpMap(w, frames: frames, bpm: WarpMap.bpm(w, detected: detectedBpm))
        w.bpm = WarpMap.sourceBpm(w, detected: detectedBpm)
        w.gridOrigin = map.beat(at * Double(frames)) + map.gridOrigin
        putWarp(key, w)
    }

    /// AUTO WARP: у постоянного темпа достаточно исходного BPM и начала сетки.
    public mutating func autoWarp(_ key: String, analysis: WarpAnalysis) {
        var w = WarpInfo(bpm: analysis.bpm)
        w.gridOrigin = analysis.firstFrame * analysis.bpm / (60 * AudioCore.sampleRate)
        putWarp(key, w)
    }

}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension WarpInfo {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        bpm = try c.readOptional(Double.self, "bpm")
        marks = try c.read([WarpMark].self, "marks")
        off = try c.readOptional(Bool.self, "off")
        gridOrigin = try c.readOptional(Double.self, "gridOrigin")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.writeOptional(bpm, "bpm")
        try c.write(marks, "marks")
        try c.writeOptional(off, "off")
        try c.writeOptional(gridOrigin, "gridOrigin")
    }
}
