import Foundation

enum TechnoPitch: CaseIterable {
    case legacy, single, pedal, moroder, acid, ostinato, interval, dissonant, response
    case rootless, diatonicPlaning, parallelPlaning, sustained, drone, pedalDrone, slow, clone
    case arpOrder, arpPedal, arpInterval

    static func families(_ role: TechnoRole, hypnotic: Bool = true) -> [Self] {
        switch role {
        case .bass: return hypnotic ? [.legacy, .single, .pedal, .moroder, .acid, .ostinato]
            : [.legacy, .single, .pedal, .moroder, .acid]
        case .lead: return [.legacy, .single, .pedal, .ostinato, .interval, .dissonant, .response]
        case .keys: return [.rootless, .diatonicPlaning, .parallelPlaning]
        case .pad: return [.sustained, .drone, .pedalDrone, .slow, .clone]
        case .arp: return [.legacy, .arpOrder, .arpPedal, .arpInterval]
        default: return [.single]
        }
    }

    static func choose(_ role: TechnoRole, profile: TechnoProfile, rhythm: TechnoRhythm? = nil,
                       hypnotic: Bool = true, using rng: inout TechnoRandom) -> Self {
        let options = families(role, hypnotic: hypnotic)
        let preferred: [Self]
        switch profile {
        case .hypnotic: preferred = [.legacy, .ostinato, .pedal, .drone, .arpPedal]
        case .dub: preferred = [.single, .drone, .clone, .parallelPlaning, .slow]
        case .deep: preferred = [.pedal, .response, .diatonicPlaning, .pedalDrone, .arpOrder]
        case .driving: preferred = [.moroder, .interval, .arpInterval]
        case .broken: preferred = [.response, .interval, .dissonant, .arpInterval]
        case .acid: preferred = [.acid, .pedal, .ostinato, .arpPedal]
        }
        let weights = options.map { family -> Double in
            let bonus = preferred.contains(family) ? (family == .acid ? 11.0 : 3.0) : 0
            guard hypnotic && !role.percussive else { return 1 + bonus }
            switch (role, family) {
            case (.bass, .moroder) where rhythm == .sustained: return 0
            case (.bass, .acid) where rhythm == .sustained: return 0
            case (.bass, .single), (.lead, .single), (.bass, .pedal), (.lead, .pedal):
                return (rhythm == .sustained ? 10 : 5) + bonus
            case (.bass, .moroder): return (rhythm == .rolling || rhythm == .offbeat ? 8 : 4) + bonus
            case (_, .ostinato), (.lead, .interval), (.lead, .dissonant),
                 (.pad, .drone), (.pad, .pedalDrone), (.pad, .clone),
                 (.arp, .arpOrder), (.arp, .arpPedal):
                return 5 + bonus
            default: return 1 + bonus
            }
        }
        return options[rng.pick(weights)]
    }
}

/// Интервалы в полутонах. При параллельном переносе структура сохраняется точно.
enum TechnoVoicing: CaseIterable {
    case minorTriad, minor7, minor9, sus2, sus4, open, quartal

    var intervals: [Int] {
        switch self {
        case .minorTriad: return [0, 3, 7]
        case .minor7: return [0, 3, 7, 10]
        case .minor9: return [0, 3, 7, 10, 14]
        case .sus2: return [0, 2, 7]
        case .sus4: return [0, 5, 7]
        case .open: return [0, 7, 12, 16]
        case .quartal: return [0, 5, 10]
        }
    }
}

struct TechnoHarmony {
    var scale: Int
    var root: Int
    var octave: Int
    var degrees: [Int]
    var kind: Int
    var shared: Bool = false

    var intervals: [Int] { Scales.all[Scales.wrap(scale, Scales.all.count)].steps }

    func fits(_ note: Int) -> Bool { intervals.contains(Scales.wrap(note - root, 12)) }

    func fit(_ note: Int) -> Int {
        var pitch = note
        while pitch > 127 { pitch -= 12 }
        while pitch < 0 { pitch += 12 }
        if fits(pitch) { return pitch }
        for d in 1...11 {
            if pitch - d >= 0 && fits(pitch - d) { return pitch - d }
            if pitch + d <= 127 && fits(pitch + d) { return pitch + d }
        }
        return Scales.wrap(root, 12)
    }

    func note(_ index: Int) -> Int {
        return fit(Scales.note(scale: scale, root: root, octave: octave, degree: index))
    }

    func pageDegrees(lens: [Int], context: TechnoContext, slow: Bool = false) -> [Int] {
        let progress = degrees.isEmpty ? [1] : degrees
        let playing = lens.indices.filter { lens[$0] > 0 }
        return lens.indices.map { p in
            let offset = p * 16
            let pi = playing.firstIndex(of: p) ?? 0
            let time = context.transport.indices.contains(offset) ? context.transport[offset] : offset * 2
            let segment = shared ? (max(0, time) / 64) % progress.count
                : MelodyRhythm.technoChord(page: pi, pages: playing.count, chords: progress.count)
            let first = playing.isEmpty ? p : playing[pi - pi % 2]
            let next = first + 1
            let length = lens[first] + (lens[first] == 16 && lens.indices.contains(next) ? lens[next] : 0)
            let degree = shared ? progress[segment] : context.degree(
                at: slow ? first * 16 : offset, length: slow ? length : lens[p], scale: scale, root: root
            ) ?? progress[segment]
            return Chords.degreeIndex(degree, scale: scale)
        }
    }

    func near(_ notes: [Int], previous: [Int]) -> [Int] {
        guard let top = previous.max(), !notes.isEmpty else { return notes.sorted() }
        var best = notes.sorted()
        var distance = Int.max
        for inversion in 0..<notes.count {
            let sorted = notes.sorted()
            let moved = sorted.enumerated().map { $0.element + ($0.offset < inversion ? 12 : 0) }
            for shift in [-12, 0, 12] {
                let v = moved.map { $0 + shift }.sorted()
                if v.first ?? 0 < 0 || v.last ?? 128 > 127 { continue }
                if let hi = v.last, let lo = v.first {
                    let d = abs(hi - top) + abs(lo - (previous.min() ?? lo)) / 2
                    if d < distance { best = v; distance = d }
                }
            }
        }
        return best
    }
}

struct TechnoPitchPlan {
    var rows: [[[Int]]] = []
    var figure: [Int] = [0]

    static func build(role: TechnoRole, family: TechnoPitch, harmony h: TechnoHarmony, pageDegrees: [Int],
                      arp: TrackArp, hypnotic: Bool = true, using rng: inout TechnoRandom) -> Self {
        var plan = Self()
        let n = h.intervals.count
        switch role {
        case .bass:
            plan.rows = pageDegrees.map { d in [h.note(d), h.note(d + n), h.note(d - 1), h.fit(h.note(d) + 7)].map { [$0] } }
            switch family {
            case .single: plan.figure = [0]
            case .moroder: plan.figure = pickFigure("01 001 0100 00101", using: &rng)
            case .pedal: plan.figure = pickFigure("0030 0102 00030", using: &rng)
            case .acid: plan.figure = pickFigure(hypnotic ? "00102 001 000120 03010" : "001023 001 000120 0301002", using: &rng)
            case .ostinato: plan.figure = pickFigure("00100 00023 0300010", using: &rng)
            default:
                plan.figure = Array(repeating: 0, count: 8)
                if rng.chance(0.5) { plan.figure[rng.integer(1, 8 - 1)] = rng.chance(0.5) ? 1 : 2 }
            }
        case .lead:
            let offsets: [Int]
            switch family {
            case .single: offsets = [0]
            case .dissonant: offsets = [0, 1, 6, 10, 11]
            case .interval: offsets = [0, 2, 3, 5, 7, 10, 12].shuffled(using: &rng)
            case .legacy:
                let legacy = MelodyRhythm.hypnoticPitches(count: rng.integer(2, 3), n: n, using: &rng)
                plan.rows = pageDegrees.map { d in
                    legacy.map { off in
                        var degree = d + off
                        while degree > n + n / 2 { degree -= n }
                        return [h.note(degree)]
                    }
                }
                let length = rng.integer(3, 7)
                plan.figure = (0..<length).map { _ in
                    rng.chance(0.55) ? 0 : rng.integer(1, legacy.count - 1)
                }
                if !plan.figure.contains(where: { $0 > 0 }) { plan.figure[length - 1] = 1 }
                return plan
            default: offsets = [0, 2, 5, 7, 12]
            }
            if hypnotic {
                let tones = Array(offsets.dropFirst().shuffled(using: &rng).prefix(2))
                let row = [offsets[0]] + tones
                plan.rows = pageDegrees.map { d in row.map { [h.fit(h.note(d) + $0)] } }
                switch family {
                case .single: break
                case .pedal: plan.figure = pickFigure("01020 0001002 0100100", using: &rng)
                case .interval: plan.figure = pickFigure("012 00121 01210", using: &rng)
                case .dissonant: plan.figure = pickFigure("001 01002 0010012", using: &rng)
                case .response: plan.figure = pickFigure("01002 0010020", using: &rng)
                default: plan.figure = pickFigure("0010 01002 0200100", using: &rng)
                }
                return plan
            }
            plan.rows = pageDegrees.map { d in
                let base = h.note(d)
                return offsets.map { [h.fit(base + $0)] }
            }
            switch family {
            case .single: plan.figure = [0]
            case .pedal: plan.figure = pickFigure("0102030 0104 02010", using: &rng)
            case .response: plan.figure = pickFigure("02103 01304 0120", using: &rng)
            default:
                let length = rng.integer(2, 7)
                plan.figure = [0] + (1..<length).map { _ in
                    rng.chance(0.55) ? 0 : rng.integer(1, offsets.count - 1)
                }
                if !plan.figure.contains(where: { $0 > 0 }) { plan.figure[length - 1] = 1 }
            }
        case .keys:
            plan.rows = keyRows(family, h: h, degrees: pageDegrees, using: &rng).map { [$0] }
        case .arp:
            let kind = h.kind == 1 ? [0, 4, 6, 8] : [0, 4, 6]
            plan.rows = pageDegrees.map { d in
                let tones = kind.map { h.note(d + $0) }
                return Arp.sequence(tones, dir: Arp.clampDir(arp.dir), octaves: arp.octaves).map { [$0] }
            }
            let width = max(1, plan.rows.first?.count ?? 1)
            if Arp.clampDir(arp.dir) == Arp.random || family == .legacy {
                plan.figure = MelodyRhythm.technoFigure(cycle: rng.integer(3, 7), width: width,
                                                        random: Arp.clampDir(arp.dir) == Arp.random, using: &rng)
            } else if family == .arpPedal {
                plan.figure = (0..<width).flatMap { $0 == 0 ? [0] : [$0, 0] }
            } else if family == .arpInterval {
                let indices = Array(0..<width)
                plan.figure = indices.filter { $0 % 2 == 0 } + indices.filter { $0 % 2 != 0 }
            } else {
                plan.figure = Array(0..<width)
            }
        default: break
        }
        return plan
    }

    mutating func place(positions: [Int], context: TechnoContext, role: TechnoRole) {
        guard !positions.isEmpty, !context.frames.isEmpty else { return }
        let notes = rows.flatMap { row in row.flatMap { $0 } }
        let low = notes.min() ?? 0
        let high = notes.max() ?? 127
        // Октавный перенос един для всей фразы, включая голосоведение KEYS.
        let shifts = (role == .bass ? [0, -12] : [0, 12, -12]).filter {
            (0...127).contains(low + $0) && (0...127).contains(high + $0)
        }
        let scores = shifts.map { shift in
            var clashes = 0
            for (i, step) in positions.enumerated() {
                let row = rows[step / 16]
                guard !row.isEmpty else { continue }
                let chord = row[figure[i % figure.count] % row.count]
                let neighbors = context.frame(step).registers
                for note in chord where neighbors.contains(where: { abs($0 - note - shift) <= 3 }) {
                    clashes += 1
                }
            }
            return clashes * 4 + (shift == 0 ? 0 : positions.count)
        }
        guard let index = scores.indices.min(by: { scores[$0] < scores[$1] }), shifts[index] != 0 else { return }
        let shift = shifts[index]
        rows = rows.map { $0.map { $0.map { $0 + shift } } }
    }

    private static func pickFigure(_ table: String, using rng: inout TechnoRandom) -> [Int] {
        MelodyRhythm.hexRows(table).randomElement(using: &rng) ?? [0]
    }

    private static func keyRows(_ family: TechnoPitch, h: TechnoHarmony, degrees: [Int],
                                using rng: inout TechnoRandom) -> [[Int]] {
        let shape = TechnoVoicing.allCases.randomElement(using: &rng) ?? .sus4
        let viable = TechnoVoicing.allCases.filter { v in
            degrees.allSatisfy { d in v.intervals.allSatisfy { h.fits(h.note(d) + $0) } }
        }
        let parallel = viable.contains(shape) ? shape : viable.randomElement(using: &rng)
        let n = h.intervals.count
        var prev: [Int] = []
        var prevTop: Int?
        return degrees.map { d in
            let notes: [Int]
            if family == .rootless {
                let offs = MelodyRhythm.technoKeysVoices[Scales.wrap(h.kind, MelodyRhythm.technoKeysVoices.count)]
                let v = MelodyRhythm.closeVoicing(d, offs, n: n, prevTop: prevTop)
                prevTop = v.last
                notes = v.map { h.note($0) }
            } else if family == .parallelPlaning, let parallel = parallel {
                // Только общий октавный перенос оставляет интервалы параллельного аккорда точными.
                let base = h.note(d)
                var v = parallel.intervals.map { base + $0 }
                if (v.last ?? 0) > 127 { v = v.map { $0 - 12 } }
                let target = prev.last ?? v.last ?? 0
                let candidates = [-12, 0, 12].map { shift in v.map { $0 + shift } }
                    .filter { ($0.first ?? -1) >= 0 && ($0.last ?? 128) < 128 }
                notes = candidates.min { abs(($0.last ?? 0) - target) < abs(($1.last ?? 0) - target) } ?? v
            } else {
                let base = h.note(d)
                let v = shape.intervals.map { h.fit(base + $0) }
                notes = h.near(v, previous: prev)
            }
            prev = Array(Set(notes)).sorted()
            return prev
        }
    }
}
