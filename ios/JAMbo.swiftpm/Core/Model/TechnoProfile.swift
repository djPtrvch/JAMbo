// Профиль выбирается на одну генерацию. В проекте хранятся только получившиеся шаги.

public struct TechnoRandom: RandomNumberGenerator {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var x = state
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return x ^ (x >> 31)
    }

    public mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }

    mutating func integer(_ lower: Int, _ upper: Int) -> Int {
        Int.random(in: lower...upper, using: &self)
    }

    mutating func pick(_ weights: [Double]) -> Int {
        var draw = Double.random(in: 0..<weights.reduce(0, +), using: &self)
        for (i, weight) in weights.enumerated() {
            draw -= weight
            if draw < 0 { return i }
        }
        return weights.count - 1
    }
}

public enum TechnoRole: Int, CaseIterable {
    case kick, snare, clap, hat, perc, bass, lead, keys, arp, pad

    public init(_ drum: DrumRhythm.Role) {
        switch drum {
        case .kick: self = .kick
        case .snare: self = .snare
        case .clap: self = .clap
        case .hat: self = .hat
        case .perc: self = .perc
        }
    }

    public init(_ part: MelodyRhythm.Role) {
        switch part {
        case .bass: self = .bass
        case .lead: self = .lead
        case .keys: self = .keys
        case .arp: self = .arp
        case .pad: self = .pad
        }
    }

    var percussive: Bool { rawValue <= Self.perc.rawValue }

    func kickWeight(_ profile: TechnoProfile) -> Double {
        switch self {
        case .bass: return profile == .dub ? 0.35 : 0.25
        case .lead: return 0.55
        case .keys: return 0.5
        case .arp: return 0.6
        default: return 1
        }
    }

    func energy(at step: Int) -> Double {
        let weights: [[Double]] = Self.energyWeights
        let band = step % 4 == 0 ? 0 : step % 4 == 2 ? 1 : 2
        // У Side-to-Side вдвое больше позиций, чем в каждом из остальных классов.
        return weights[rawValue][band] / (band == 2 ? 2 : 1)
    }

    private static let energyWeights: [[Double]] = [
        [80, 5, 15], [65, 10, 25], [65, 10, 25], [15, 40, 45], [15, 25, 60],
        [15, 50, 35], [20, 30, 50], [15, 45, 40], [25, 30, 45], [40, 35, 25],
    ]

    var velocity: (normal: ClosedRange<Int>, accent: ClosedRange<Int>) {
        switch self {
        case .kick: return (95...117, 117...127)
        case .snare, .clap: return (80...105, 105...127)
        case .hat: return (45...90, 90...115)
        case .perc: return (50...95, 95...120)
        case .bass: return (75...100, 100...120)
        case .lead: return (60...95, 95...120)
        case .keys: return (65...100, 100...120)
        case .pad: return (65...95, 95...110)
        case .arp: return (55...95, 95...120)
        }
    }
}

public enum TechnoProfile: Int, CaseIterable {
    case hypnotic, dub, deep, driving, broken, acid

    static let weights: [Double] = [25, 15, 20, 20, 10, 10]

    public static func choose(_ context: TechnoContext? = nil, using rng: inout TechnoRandom) -> Self {
        var weights = Self.weights
        if let activity = context?.kickActivity, activity.total > 0 {
            let displaced = Double(activity.displaced) / Double(activity.total)
            weights[Self.broken.rawValue] *= displaced > 0.3 ? 4 : 0.25
            if displaced > 0.3 { weights[Self.driving.rawValue] *= 0.25 }
        }
        if let c = context, c.hatDensity > 0.55 {
            weights[Self.driving.rawValue] *= 1.8
            weights[Self.dub.rawValue] *= 0.45
        }
        return allCases[rng.pick(weights)]
    }

    public var swing: ClosedRange<Int> {
        switch self {
        case .hypnotic, .acid: return 50...54
        case .dub: return 52...57
        case .deep: return 53...58
        case .driving: return 50...53
        case .broken: return 50...56
        }
    }

    var percussionDensity: ClosedRange<Int> {
        switch self {
        case .hypnotic, .broken: return 3...8
        case .dub: return 2...5
        case .deep, .acid: return 3...7
        case .driving: return 5...10
        }
    }

    func energy(at step: Int) -> Double {
        let band = step % 4 == 0 ? 0 : step % 4 == 2 ? 1 : 2
        return Self.energyWeights[rawValue][band]
    }

    private static let energyWeights: [[Double]] = [
        [1, 1, 1.2], [0.85, 1.35, 0.75], [0.7, 1.3, 1.15],
        [1.35, 1, 0.95], [0.65, 1, 1.55], [1, 1.15, 1.35],
    ]

    public func progression(slow: Bool = false, using rng: inout TechnoRandom) -> [Int] {
        let staticChance: Double = self == .hypnotic || self == .acid ? 0.88 : 0.7
        let draw = Double.random(in: 0..<1, using: &rng)
        if draw < staticChance { return [1] }
        let next = rng.chance(0.5) ? 7 : 6
        // Дальнейшие случайные решения ансамбля получают прежнюю последовательность.
        return slow && draw < (self == .hypnotic || self == .acid ? 0.96 : 0.90) ? [1] : [1, next]
    }
}

enum TechnoTimbre {
    case generic, closedHat, openHat, shaker, ride, tom, conga, tonalTom

    init(name: String) {
        let words = DrumRhythm.words(name)
        let joined = words.joined()
        if words.contains("shaker") { self = .shaker }
        else if words.contains("ride") { self = .ride }
        else if words.contains("oh") || joined.contains("openhat") || joined.contains("openhihat") { self = .openHat }
        else if words.contains("ch") || joined.contains("closedhat") || joined.contains("closedhihat") { self = .closedHat }
        else if joined.contains("tom") && (words.contains("tuned") || words.contains("tonal")) { self = .tonalTom }
        else if words.contains(where: { $0.hasPrefix("tom") }) { self = .tom }
        else if words.contains(where: { $0.hasPrefix("conga") }) { self = .conga }
        else { self = .generic }
    }
}
