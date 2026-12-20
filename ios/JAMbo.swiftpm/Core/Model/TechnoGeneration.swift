import Foundation

public struct TechnoGeneration {
    var profile: TechnoProfile
    var context = TechnoContext()
    var turnaround = false
    var percussionVoice = 0
    var splitParadiddle = false
    // SLICES использует прежние мелодические планы для распределения кусков.
    var hypnoticParts = true

    public init(profile: TechnoProfile, context: TechnoContext = TechnoContext(),
                 turnaround: Bool = false, percussionVoice: Int = 0, splitParadiddle: Bool = false) {
        self.profile = profile
        self.context = context
        self.turnaround = turnaround
        self.percussionVoice = percussionVoice
        self.splitParadiddle = splitParadiddle
    }

    typealias Event = SliceRhythm.Event
    typealias Pattern = [[Event]]

    /// Подпись всей фразы. Сдвиг Level на единицу не считается новой партией.
    static func signature(_ pattern: Pattern) -> [Int] {
        var result: [Int] = []
        for (page, events) in pattern.enumerated() {
            for e in events {
                result.append(page * 16 + e.step)
                result.append(e.note)
                result.append(e.len * 16 + (e.ratchet ?? 0))
                let level = e.vel ?? 90
                result.append(level < 61 ? 0 : level < 97 ? 1 : 2)
            }
        }
        return result
    }

    static func repeats(_ signature: [Int], _ previous: [Int]?) -> Bool {
        guard let previous = previous, signature.count == previous.count else { return false }
        var accentsChanged = 0
        for i in signature.indices where signature[i] != previous[i] {
            if i % 4 != 3 { return false }
            accentsChanged += 1
        }
        return accentsChanged * 16 < max(16, signature.count)
    }

    func pattern(role: TechnoRole, lens: [Int], harmony: TechnoHarmony, arp: TrackArp = TrackArp(),
                 single: Bool = false, timbre: TechnoTimbre = .generic, avoid: [Int]? = nil,
                 rhythm forcedRhythm: TechnoRhythm? = nil, pitch forcedPitch: TechnoPitch? = nil,
                 using rng: inout TechnoRandom) -> Pattern {
        var result = Pattern(repeating: [], count: lens.count)
        let hypnotic = hypnoticParts && !role.percussive
        let phraseDegrees = harmony.pageDegrees(lens: lens, context: context, slow: hypnotic)
        let limits = Self.noteLimits(lens)
        for _ in 0..<(avoid == nil ? 1 : 8) {
            let rhythm = forcedRhythm ?? (splitParadiddle && role == .perc ? .paradiddle
                : TechnoRhythm.choose(role, profile: profile, timbre: timbre, hypnotic: hypnotic, using: &rng))
            let pitch = forcedPitch ?? TechnoPitch.choose(role, profile: profile, rhythm: rhythm, hypnotic: hypnotic, using: &rng)
            if role == .pad {
                result = pad(lens: lens, harmony: harmony, degrees: phraseDegrees,
                             family: pitch, single: single, using: &rng)
            } else {
                result = run(role: role, rhythm: rhythm, pitch: pitch, lens: lens, harmony: harmony,
                             degrees: phraseDegrees, limits: limits, arp: arp, timbre: timbre, using: &rng)
            }
            Self.check(&result, lens: lens, limits: limits, harmony: harmony)
            if let avoid, Self.repeats(Self.signature(result), avoid) { continue }
            break
        }
        return result
    }

    /// Перед записью проверяем границы и высоту. Ноты кусков адресуют маркеры и проверяются отдельно.
    private static func check(_ pattern: inout Pattern, lens: [Int], limits: [Int], harmony: TechnoHarmony) {
        for p in pattern.indices where !pattern[p].isEmpty {
            var counts = Array(repeating: 0, count: lens[p])
            var kept = 0
            for i in pattern[p].indices {
                let event = pattern[p][i]
                let level = event.vel ?? 90
                if event.step < 0 || event.step >= lens[p] || event.note < 0 || event.note > 127 ||
                    !harmony.fits(event.note) || event.len < 1 ||
                    event.len > limits[p] - p * 16 - event.step ||
                    !(level >= 1 && level <= 127) || counts[event.step] >= SeqData.maxNotes { continue }
                counts[event.step] += 1
                if kept != i { pattern[p][kept] = event }
                kept += 1
            }
            pattern[p].removeLast(pattern[p].count - kept)
        }
    }

    private static func noteLimits(_ lens: [Int]) -> [Int] {
        var limits = lens
        var next = 0
        for p in lens.indices.reversed() {
            if lens[p] != 16 || next == 0 { next = p * 16 + lens[p] }
            limits[p] = next
            if lens[p] == 0 { next = 0 }
        }
        return limits
    }

    private func run(role: TechnoRole, rhythm: TechnoRhythm, pitch: TechnoPitch, lens: [Int],
                     harmony: TechnoHarmony, degrees: [Int], limits: [Int], arp: TrackArp, timbre: TechnoTimbre,
                     using rng: inout TechnoRandom) -> Pattern {
        let every = role == .arp ? Arp.gridSteps[Arp.clampRate(arp.rate)] : 1
        var plan = TechnoRhythmPlan(family: rhythm, role: role, profile: profile, timbre: timbre,
                                    voice: percussionVoice, turnaround: turnaround, splitParadiddle: splitParadiddle,
                                    hypnotic: hypnoticParts && !role.percussive)
        if rhythm == .gears {
            plan.gear = TechnoRhythmPlan.hatGear(profile: profile, timbre: timbre, context: context, using: &rng)
        }
        let steps: [Int]
        if plan.hypnotic {
            var rhythmRng = TechnoRandom(seed: rng.next())
            steps = plan.positions(lens: lens, every: every, context: context, using: &rhythmRng)
        } else {
            steps = plan.positions(lens: lens, every: every, context: context, using: &rng)
        }
        var pitchPlan = TechnoPitchPlan.build(role: role, family: pitch, harmony: harmony, pageDegrees: degrees,
                                              arp: arp, hypnotic: plan.hypnotic, using: &rng)
        if plan.hypnotic && role != .arp {
            pitchPlan.place(positions: steps, context: context, role: role)
        }
        let contour = TechnoContour(role: role, rhythm: rhythm, pitch: pitch, profile: profile,
                                    timbre: timbre, hypnotic: plan.hypnotic, using: &rng)
        let gates = gateCycle(role: role, rhythm: rhythm, pitch: pitch, every: every, arp: arp, using: &rng)
        return MelodyRhythm.technoRun(lens: lens, limits: limits, positions: steps, pitches: pitchPlan, role: role,
                                      rhythm: rhythm, family: pitch, harmony: harmony, context: context,
                                      contour: contour, gates: gates, turnaround: turnaround, timbre: timbre, gear: plan.gear,
                                      hypnotic: plan.hypnotic,
                                      using: &rng)
    }

    private func gateCycle(role: TechnoRole, rhythm: TechnoRhythm, pitch: TechnoPitch, every: Int,
                           arp: TrackArp, using rng: inout TechnoRandom) -> [Int] {
        if role.percussive { return [1] }
        if role == .arp { return [max(1, Int((Arp.clampGate(arp.gate) * Double(every)).rounded()))] }
        let cycles: String
        if hypnoticParts {
            switch (role, rhythm) {
            case (.keys, .sustained) where profile == .dub: return [6, 4, 8]
            case (.keys, _): return [1]
            case (.bass, .rolling): return [1]
            case (.bass, .sustained): return [1, 1, 2, 1, 3]
            case (.lead, .sustained): return [1, 2, 1, 4]
            default:
                // Удлинение отмечает одну позицию независимого цикла.
                cycles = pitch == .acid ? "11211 121111" : "1 11121 1112111"
            }
        } else if role == .keys && profile == .dub { cycles = "421 836 144 251" }
        else if rhythm == .sustained { cycles = "642 841 3142" }
        else if pitch == .acid { cycles = "1131 2141 1231" }
        else if role == .bass && rhythm == .rolling { cycles = "1 1121" }
        else { cycles = "1121 2131 121 312 421 1" }
        return MelodyRhythm.hexRows(cycles).randomElement(using: &rng) ?? [1]
    }

    private func pad(lens: [Int], harmony: TechnoHarmony, degrees: [Int], family: TechnoPitch, single: Bool,
                     using rng: inout TechnoRandom) -> Pattern {
        let n = harmony.intervals.count
        let upper = Array(MelodyRhythm.technoKinds[Scales.wrap(harmony.kind, MelodyRhythm.technoKinds.count)].dropFirst())
        var previousTop: Int?
        var out = Pattern(repeating: [], count: lens.count)
        var s = 0
        while s < lens.count * 16 {
            let page = s / 16
            let degree = degrees[page]
            if lens[page] == 0 { s += 16; continue }
            let root = harmony.note(degree)
            var notes = [root]
            if family == .clone {
                let clone = cloneTones(at: s, maxLength: 32, root: root, harmony: harmony)
                if !clone.isEmpty { notes = Array(clone.prefix(single ? 1 : 3)) }
            }
            if family == .pedalDrone && !single && harmony.fits(root + 7) { notes.append(harmony.fit(root + 7)) }
            if (family == .sustained || family == .slow || family == .clone && notes == [root]) && !single {
                let v = MelodyRhythm.closeVoicing(degree, upper, n: n, prevTop: previousTop)
                notes += v.map { d in
                    var raised = d + n
                    while raised <= degree { raised += n }
                    return harmony.note(raised)
                }
                previousTop = v.last
            }
            let contiguous = Self.contiguousEnd(lens, from: s)
            var end = min(contiguous, s + (family == .sustained ? 16 : 32))
            for p in (page + 1)..<lens.count where p * 16 < end && degrees[p] != degree {
                end = p * 16
            }
            let vel = Double(page == 0 ? rng.integer(95, 107) : rng.integer(75, 94))
            out[page] = Array(Set(notes)).sorted().prefix(SeqData.maxNotes).map {
                Event(step: s % 16, note: $0, len: end - s, vel: vel)
            }
            s = ((end + 15) / 16) * 16
        }
        return out
    }

    private func cloneTones(at step: Int, maxLength: Int, root: Int, harmony: TechnoHarmony) -> [Int] {
        var counts: [Int: Int] = [:]
        let end = min(step + maxLength, context.frames.count)
        guard step < end else { return [] }
        for s in step..<end {
            for (note, count) in context.frames[s].clone where harmony.fits(note) {
                let iv = Scales.wrap(note - root, 12)
                if [0, 3, 4, 7, 10].contains(iv) { counts[iv, default: 0] += count }
            }
        }
        let intervals = counts.keys.sorted { a, b in
            let ca = counts[a] ?? 0
            let cb = counts[b] ?? 0
            return ca == cb ? a < b : ca > cb
        }
        return intervals.map { harmony.fit(root + $0 + 12) }
    }

    static func contiguousEnd(_ lens: [Int], from s: Int) -> Int {
        var p = s / 16
        while p + 1 < lens.count && lens[p] == 16 && lens[p + 1] > 0 { p += 1 }
        return p * 16 + lens[p]
    }
}

struct TechnoContour {
    var values: [Int]
    var jitter: Int
    var offset = 0

    init(role: TechnoRole, rhythm: TechnoRhythm, pitch: TechnoPitch, profile: TechnoProfile, timbre: TechnoTimbre,
         hypnotic: Bool, using rng: inout TechnoRandom) {
        if hypnotic && (role == .bass || role == .lead) {
            let cycles = pitch == .acid ? "c898a c88a8" : "a8898 b89788 a87889b"
            values = MelodyRhythm.hexRows(cycles).randomElement(using: &rng) ?? [8]
            jitter = 0
            offset = rng.integer(-5, 5)
            return
        }
        let tables = MelodyRhythm.hexRows("f2f2 26f6 136f f631 f36 f2638 f161 8888")
        let hands = [15, 3, 15, 15, 3, 15, 3, 3]
        if rhythm == .paradiddle { values = hands }
        else if rhythm == .grouping { values = rng.chance(0.5) ? tables[4] : tables[5] }
        else if pitch == .acid { values = rng.chance(0.5) ? tables[0] : tables[6] }
        else if timbre == .ride { values = [8, 7, 8, 6] }
        else if profile == .deep || timbre == .shaker { values = tables[1 + rng.integer(0, 2)] }
        else { values = tables.randomElement(using: &rng) ?? [8] }
        if rhythm != .paradiddle {
            let shift = rng.integer(0, values.count - 1)
            values = Array(values[shift...] + values[..<shift])
        }
        jitter = Set(values).count == 1 ? 0 : rng.integer(3, 8)
    }

    func velocity(_ role: TechnoRole, index: Int, marker: Bool, ghost: Bool, hypnotic: Bool, using rng: inout TechnoRandom) -> Double? {
        if role == .kick { return nil }
        if ghost { return Double(rng.integer(30, 60)) }
        let value = values[index % values.count]
        if hypnotic && (role == .bass || role == .lead) {
            return Double((role == .bass ? 77 : 69) + value * 2 + offset)
        }
        let ranges = role.velocity
        let lo = value >= 12 || marker ? ranges.accent.lowerBound : ranges.normal.lowerBound
        let hi = value >= 12 || marker ? ranges.accent.upperBound : ranges.normal.upperBound
        let delta = rng.integer(-jitter, jitter)
        return Double(max(lo, min(hi, lo + (hi - lo) * value / 15 + delta)))
    }
}
