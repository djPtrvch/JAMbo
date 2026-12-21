import Foundation

extension MelodyRhythm {
    /// Евклидов ритм k ударов на n шагах со сдвигом rot (DrumRhythm.euclid) — ячейкой: true — удар.
    static func euclidCell(_ k: Int, _ n: Int, rot: Int) -> [Bool] {
        var out: [Bool] = Array(repeating: false, count: Swift.max(1, n))
        for s in DrumRhythm.euclid(k, n, rot: rot) { out[s] = true }
        return out
    }

    /// Ступени лида от корня аккорда: 0 — корень, n — октава, 4 — квинта, 6 — септима, 1 — секунда.
    static func hypnoticPitches(count m: Int, n: Int, using g: inout TechnoRandom) -> [Int] {
        let pool: [Int] = [n, 4, 6, 1]
        let weights: [Double] = [0.4, 0.3, 0.15, 0.15]
        var out: [Int] = [0]
        var tries: Int = 0
        while out.count < m && tries < 20 {
            let d = pool[g.pick(weights)]
            if !out.contains(d) { out.append(d) }
            tries += 1
        }
        return out
    }

    /// Ячейка старого гипнотического рисунка: тактовый евклид или короткий независимый цикл.
    static func technoMask(perBar: Int, dense: Bool, leaveSpace: Bool = false, using g: inout TechnoRandom) -> [Bool] {
        let width = max(1, perBar)
        let r = Double.random(in: 0..<1, using: &g)
        if width < 4 || (dense && r < 0.2) { return Array(repeating: true, count: width) }
        if dense ? r < 0.6 : r < 0.4 {
            let lo = max(2, width * (dense ? 9 : 5) / 16)
            let hi = max(lo, width * (dense ? 13 : 9) / 16)
            let k = g.integer(lo, hi)
            return euclidCell(k, width, rot: g.integer(0, width - 1))
        }
        let n = [3, 5, 6, 7].filter { $0 < width }.randomElement(using: &g) ?? 3
        let k = g.integer(max(2, (n + 1) / 2), leaveSpace ? n * 2 / 3 : n - 1)
        return euclidCell(k, n, rot: g.integer(0, n - 1))
    }

    /// Фигура из cycle нот (номера в ряду ширины width): random — наугад; иначе ряд подряд (50 %), педаль на первом
    /// звуке (0, 1, 0, 2…; 25 %) или через звук (0, 2, 1, 3…; 25 %).
    static func technoFigure(cycle: Int, width: Int, random: Bool, using g: inout TechnoRandom) -> [Int] {
        let w: Int = Swift.max(1, width)
        let r: Double = Double.random(in: 0..<1, using: &g)
        var fig: [Int] = []
        for j in 0..<cycle {
            if random {
                fig.append(g.integer(0, w - 1))
            } else if r < 0.5 || w < 3 {
                fig.append(j % w)
            } else if r < 0.75 {
                fig.append(j % 2 == 0 ? 0 : 1 + (j / 2) % (w - 1))
            } else {
                fig.append((j / 2 + (j % 2 == 1 ? 2 : 0)) % w)
            }
        }
        return fig
    }

    /// Циклы высоты, Velocity и Gate продвигаются только на принятых шагах ритмической ячейки.
    static func technoRun(lens: [Int], limits: [Int], positions: [Int], pitches: TechnoPitchPlan, role: TechnoRole,
                          rhythm: TechnoRhythm, family: TechnoPitch, harmony: TechnoHarmony, context: TechnoContext,
                          contour: TechnoContour, gates: [Int], turnaround: Bool, timbre: TechnoTimbre, gear: Int,
                          hypnotic: Bool, using rng: inout TechnoRandom) -> TechnoGeneration.Pattern {
        var out = TechnoGeneration.Pattern(repeating: [], count: lens.count)
        let last = lens.lastIndex { $0 > 0 }
        let mutation = hypnotic ? 0 : rng.pick([2, 1, 1, 1])
        for (i, s) in positions.enumerated() {
            let page = s / 16
            let st = s % 16
            let marker = i == 0 || (!hypnotic && page % 4 == 0 && st <= 2 && rng.chance(0.48))
            let ending = turnaround && page == last && st >= lens[page] - 4
            var notes: [Int]
            if role.percussive {
                let d = timbre == .tonalTom && role == .perc && i % 4 == 3 ? 7 : 0
                let base = Scales.baseNote(root: harmony.root, octave: harmony.octave)
                notes = [harmony.fits(base + d) ? harmony.fit(base + d) : harmony.fit(base)]
            } else {
                let row = pitches.rows[page]
                if row.isEmpty { continue }
                let f = pitches.figure
                var index = f[i % f.count] % row.count
                if !hypnotic && role != .keys && (family == .response || rhythm == .response) && page % 2 == 1 {
                    index = f[(i + 1) % f.count] % row.count
                }
                if !hypnotic && role == .lead && page % 4 == 2 && i % f.count == f.count - 1 && row.count > 1 {
                    if mutation == 0 { index = (index + 1) % row.count }
                    if mutation == 1 { index = f[(i + f.count - 1) % f.count] % row.count }
                }
                notes = row[index]
                if !hypnotic && role == .lead && page % 4 == 2 && i % f.count == f.count - 1 && mutation == 2 {
                    let pivot = row[0].first ?? notes[0]
                    notes = notes.map { harmony.fit(2 * pivot - $0) }
                }
                if !hypnotic && role == .lead && (ending || page % 4 == 2 && i % f.count == f.count - 1 && mutation == 3) {
                    notes = notes.map { harmony.fit($0 + ($0 <= 115 ? 12 : -12)) }
                }
                if !hypnotic && (role == .lead || role == .keys) && rng.chance(0.25), let low = notes.min(), low < 116 {
                    let overlap = context.frame(s).registers.filter { abs($0 - low) <= 3 }
                    if !overlap.isEmpty { notes = notes.map { harmony.fit($0 + 12) } }
                }
            }
            let boundary = limits[page]
            let next = i + 1 < positions.count ? positions[i + 1] : boundary
            let baseGate = gates[i % gates.count]
            var gate = baseGate
            if hypnotic {
                if rhythm != .rolling && i == positions.count - 1 && ending &&
                    (role == .bass || role == .lead) && boundary - s >= 3 {
                    gate = 3
                }
            } else if ending && role != .arp && !role.percussive && rng.chance(0.3) {
                gate += 1
            }
            let grace = (role == .snare || role == .clap) && st != 4 && st != 12 && st != 6
            let ghost = grace || (role == .perc && contour.values[i % contour.values.count] <= 3 && rng.chance(0.45))
            let velocity = contour.velocity(role, index: i, marker: marker || ending && i % 2 == 0,
                                            ghost: ghost, hypnotic: hypnotic, using: &rng)
            let spacing = hypnotic && role == .lead && i + 1 < positions.count ? 1 : 0
            let len = max(1, min(next - s - spacing, boundary - s, gate))
            var ratchet: Int?
            if role.percussive && role != .kick && timbre != .openHat && timbre != .ride && (st % 2 == 1 || ending) {
                let chance = ending ? 0.25 : gear == 4 ? 0.15 : rhythm == .gears ? 0 : 0.08
                if rng.chance(chance) { ratchet = rng.integer(1, 3) }
            }
            let chance: Double? = role == .hat && st % 4 != 2 && !marker && timbre != .ride ? 75 : nil
            for note in Array(Set(notes)).sorted().prefix(SeqData.maxNotes) {
                out[page].append(SliceRhythm.Event(step: st, note: note, len: len, vel: velocity,
                                                  ratchet: ratchet, chance: chance))
            }
        }
        return out
    }

    static func technoBass(lens: [Int], degrees: [Int], scale: Int, root: Int, octave: Int,
                           kicks: [Set<Int>]?, using g: inout Rng) -> [[SliceRhythm.Event]] {
        let h = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: 0)
        var generation = TechnoGeneration(profile: .hypnotic, context: TechnoContext(kicks: kicks))
        generation.hypnoticParts = false
        var rng = TechnoRandom(seed: g.next())
        return generation.pattern(role: .bass, lens: lens, harmony: h, rhythm: .legacy, pitch: .legacy, using: &rng)
    }

    static func hypnoticLead(lens: [Int], degrees: [Int], scale: Int, root: Int, octave: Int,
                             kicks: [Set<Int>]? = nil, using g: inout Rng) -> [[SliceRhythm.Event]] {
        let h = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: 0)
        var generation = TechnoGeneration(profile: .hypnotic, context: TechnoContext(kicks: kicks))
        generation.hypnoticParts = false
        var rng = TechnoRandom(seed: g.next())
        return generation.pattern(role: .lead, lens: lens, harmony: h, rhythm: .legacy, pitch: .legacy, using: &rng)
    }

    static func technoKeys(lens: [Int], degrees: [Int], kind: Int, scale: Int, root: Int, octave: Int,
                           kicks: [Set<Int>]?, using g: inout Rng) -> [[SliceRhythm.Event]] {
        let h = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: kind)
        var generation = TechnoGeneration(profile: .hypnotic, context: TechnoContext(kicks: kicks))
        generation.hypnoticParts = false
        var rng = TechnoRandom(seed: g.next())
        return generation.pattern(role: .keys, lens: lens, harmony: h, rhythm: .legacy, pitch: .rootless, using: &rng)
    }
}

extension Arp {
    /// Запись на целой сетке с теми же RATE, GATE, DIRECTION и OCTAVES.
    public static func technoSteps(lens: [Int], degrees: [Int], kind: Int, scale: Int, root: Int, octave: Int,
                                   dir: Int, octaves: Int, rate: Int, gate: Double, kicks: [Set<Int>]?,
                                   using g: inout Rng) -> [ArpStepNote] {
        var arp = TrackArp()
        arp.dir = dir
        arp.octaves = octaves
        arp.rate = rate
        arp.gate = gate
        let h = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: kind)
        var generation = TechnoGeneration(profile: .hypnotic, context: TechnoContext(kicks: kicks))
        generation.hypnoticParts = false
        var rng = TechnoRandom(seed: g.next())
        let pattern = generation.pattern(role: .arp, lens: lens, harmony: h, arp: arp,
                                         rhythm: .legacy, pitch: .legacy, using: &rng)
        return technoStepNotes(pattern)
    }

    static func technoStepNotes(_ pattern: TechnoGeneration.Pattern) -> [ArpStepNote] {
        pattern.enumerated().flatMap { p, events in
            events.map { ArpStepNote(step: p * 16 + $0.step, note: $0.note, len: $0.len, vel: $0.vel) }
        }
    }
}
