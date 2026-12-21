import Foundation

/// Границы целевых областей в дБ относительно суммарной энергии 20 Гц…20 кГц.
public struct TonalProfile: Codable, Equatable, Sendable {
    public let version: Int
    public let lower: [Float]
    public let upper: [Float]

    public var isCurrent: Bool { version == TonalBalance.profileVersion }
    public var hasRanges: Bool {
        isCurrent && lower.count == TonalBalance.pointCount && upper.count == TonalBalance.pointCount
    }
}

/// Один стереоспектр для BROAD и FINE. Каналы складываются по мощности, поэтому противофаза не теряется.
public final class TonalBalance {
    public static let size = 16_384
    public static let interval = 0.1
    public static let floorDB: Float = -60
    public static let broadEdges: [Double] = [20, 250, 2_000, 8_000, 20_000]
    public static let fineCount = 121
    public static let pointCount = broadEdges.count - 1 + fineCount
    static let profileVersion = 1

    public static func frequency(at fraction: Double) -> Double { 20 * pow(1_000, fraction) }
    public static func position(at frequency: Double) -> Double { log10(frequency / 20) / 3 }

    private let fft = PvFFT(size: size)
    private let window: [Float]
    private let input = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let readBuffer = UnsafeMutablePointer<Float>.allocate(capacity: size)
    private let re = UnsafeMutablePointer<Float>.allocate(capacity: size / 2 + 1)
    private let im = UnsafeMutablePointer<Float>.allocate(capacity: size / 2 + 1)
    private var powers = [Float](repeating: 0, count: size / 2)
    private var sums = [Double](repeating: 0, count: size / 2 + 1)
    private let edges: [(Double, Double)]
    private var average = [Float](repeating: 0, count: pointCount)
    private var hasAverage = false
    private var silence = 0.0

    public init() {
        window = (0..<Self.size).map { i in
            Float(0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(Self.size)))
        }
        let broad = Array(zip(Self.broadEdges, Self.broadEdges.dropFirst()))
        let halfBand = pow(2.0, 1.0 / 12)
        let fine = (0..<Self.fineCount).map { i -> (Double, Double) in
            let f = Self.frequency(at: Double(i) / Double(Self.fineCount - 1))
            return (max(20, f / halfBand), min(20_000, f * halfBand))
        }
        let scale = Double(Self.size) / AudioCore.sampleRate
        // Бин описывает интервал шириной Δf вокруг своего центра.
        edges = (broad + fine).map { ($0.0 * scale + 0.5, $0.1 * scale + 0.5) }
    }

    deinit {
        input.deallocate()
        readBuffer.deallocate()
        re.deallocate()
        im.deallocate()
    }

    /// Снять согласованное окно из двух колец гониометра. Если колбэк обогнал чтение, пропустить окно.
    public func read(_ scope: MasterScope, end: Int, elapsed: Double) -> [Float]? {
        powers.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        scope.gonioL.read(into: readBuffer, count: Self.size, end: end)
        add(readBuffer, count: Self.size)
        scope.gonioR.read(into: readBuffer, count: Self.size, end: end)
        add(readBuffer, count: Self.size)
        guard scope.tonalReady.load() != 0,
              scope.gonioL.framesWritten - end <= scope.gonioL.capacity - Self.size else { return nil }
        return measure(elapsed)
    }

    func analyze(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int, elapsed: Double) -> [Float]? {
        powers.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        add(l, count: count)
        if l != r { add(r, count: count) }
        return measure(elapsed)
    }

    private func add(_ source: UnsafePointer<Float>, count: Int) {
        window.withUnsafeBufferPointer { pvMul(source, $0.baseAddress!, input, count) }
        if count < Self.size { (input + count).update(repeating: 0, count: Self.size - count) }
        fft.forward(input, re, im)
        let bins = Self.size / 2
        powers.withUnsafeMutableBufferPointer { buffer in
            let p = buffer.baseAddress!
            pvMa(re, re, p, p, bins)
            pvMa(im, im, p, p, bins)
        }
    }

    private func integral(_ edge: Double) -> Double {
        let i = Int(edge)
        return sums[i] + (edge - Double(i)) * Double(powers[i])
    }

    private func measure(_ elapsed: Double) -> [Float]? {
        for i in powers.indices { sums[i + 1] = sums[i] + Double(powers[i]) }
        let total = integral(edges[3].1) - integral(edges[0].0)
        // Порог численной тишины: не нормализуем затухающий остаток фильтров до полного масштаба.
        let quiet = Double(Self.size * Self.size) * 1e-12 / 8
        guard total.isFinite, total > quiet else {
            silence += elapsed
            if silence >= 6 { hasAverage = false }
            return hasAverage ? average.map(Self.decibels) : nil
        }
        silence = 0
        // EMA в долях мощности, τ = 2 с (95 % нового значения за 6 с).
        let weight = hasAverage ? Float(1 - exp(-elapsed / 2)) : 1
        for i in edges.indices {
            let (a, b) = edges[i]
            let part = Float(max(0, integral(b) - integral(a)) / total)
            average[i] += weight * (part - average[i])
        }
        hasAverage = true
        return average.map(Self.decibels)
    }

    private static func decibels(_ power: Float) -> Float {
        power > 0 ? max(floorDB, 10 * log10(power)) : floorDB
    }

    /// 10-й и 90-й процентили сглаженного баланса по времени, гистограмма с шагом 1 дБ.
    /// Размер рабочей памяти не зависит от длительности файла.
    public static func reference(_ sample: SampleData) -> TonalProfile? {
        let analyzer = TonalBalance()
        let buckets = Int(-floorDB) + 1
        var histogram = [Int](repeating: 0, count: pointCount * buckets)
        let hop = Int(AudioCore.sampleRate * interval)
        let last = max(0, sample.frames - size)
        var offset = 0
        var measured = 0
        while true {
            if Task.isCancelled { return nil }
            let count = min(size, sample.frames - offset)
            if let db = analyzer.analyze(sample.left + offset, sample.right + offset, count: count, elapsed: interval),
               analyzer.silence == 0 {
                measured += 1
                for (i, value) in db.enumerated() {
                    let bin = min(buckets - 1, Int((value - floorDB).rounded()))
                    histogram[i * buckets + bin] += 1
                }
            }
            if offset == last { break }
            offset = min(last, offset + hop)
        }
        guard measured > 0 else { return TonalProfile(version: profileVersion, lower: [], upper: []) }
        func percentile(_ q: Double, at point: Int) -> Float {
            let rank = Int((Double(measured) * q).rounded(.up))
            var count = 0
            for bin in 0..<buckets {
                count += histogram[point * buckets + bin]
                if count >= rank { return floorDB + Float(bin) }
            }
            return 0
        }
        return TonalProfile(version: profileVersion,
                            lower: (0..<pointCount).map { percentile(0.1, at: $0) },
                            upper: (0..<pointCount).map { percentile(0.9, at: $0) })
    }
}
