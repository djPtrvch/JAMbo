import Foundation

extension TechnoRole {
    public init(_ slice: SliceRhythm.Role) {
        switch slice {
        case .kick: self = .kick
        case .snare: self = .snare
        case .hat: self = .hat
        case .perc: self = .perc
        case .bass: self = .bass
        case .lead: self = .lead
        case .pad: self = .pad
        }
    }
}

extension TechnoGeneration {
    func slices(_ pieces: [SliceRhythm.Piece], cuts: [Int: SliceRhythm.Cut], lens: [Int],
                harmony: TechnoHarmony, avoid: [Int]?, using rng: inout TechnoRandom) -> Pattern {
        let playable = pieces.filter { (0...127).contains($0.note) || cuts[$0.note] != nil }
        var best = lens.map { _ in [Event]() }
        if playable.isEmpty { return best }
        let usesKit = playable.contains { $0.role != nil && $0.role != .pad }
        for _ in 0..<(avoid == nil ? 1 : 8) {
            var out = lens.map { _ in [Event]() }
            if !usesKit {
                let unassigned = playable.filter { $0.role == nil }
                // Штатные брейки: порядок кусков, замены и сбивка.
                out = SliceRhythm.breakPattern(unassigned, lens: lens, using: &rng)
            }
            var local = self
            local.hypnoticParts = false
            let count = lens.count * 16
            if local.context.frames.count < count {
                local.context.frames += Array(repeating: TechnoContext.Frame(), count: count - local.context.frames.count)
            }
            let order: [SliceRhythm.Role] = [.kick, .snare, .hat, .perc, .bass, .lead, .pad]
            for sliceRole in order {
                let own = playable.filter { $0.role == sliceRole }
                guard !own.isEmpty else { continue }
                let role = TechnoRole(sliceRole)
                let melodicRole: TechnoRole = role == .lead && rng.chance(0.5) ? .keys : role
                let pattern = local.pattern(role: melodicRole, lens: lens, harmony: harmony, single: true, using: &rng)
                for (p, events) in pattern.enumerated() {
                    for e in events {
                        guard let pc = own.randomElement(using: &rng) else { continue }
                        // Start/End и прочие p-lock общие на шаг. Нотированные куски могут делить шаг.
                        let simultaneous = out[p].filter { $0.step == e.step }
                        if simultaneous.count >= SeqData.maxNotes || simultaneous.contains(where: {
                            $0.note == pc.note || cuts[$0.note] != nil || cuts[pc.note] != nil
                        }) { continue }
                        var event = e
                        event.note = pc.note
                        event.len = role.percussive ? 1 : min(e.len, pc.steps, lens[p] - e.step)
                        if role == .kick { event.vel = DrumRhythm.velFull }
                        if !simultaneous.isEmpty {
                            // Chance и Ratchet первого (приоритетного) события применятся ко всему шагу.
                            event.ratchet = nil
                            event.chance = nil
                        }
                        out[p].append(event)
                        let s = p * 16 + e.step
                        let bit = 1 << role.rawValue
                        local.context.frames[s].attacks |= bit
                        if role == .perc { local.context.frames[s].percussionCount += 1 }
                    }
                }
            }
            best = out.map { $0.sorted { ($0.step, $0.note) < ($1.step, $1.note) } }
            if !Self.repeats(Self.signature(best), avoid) { break }
        }
        return best
    }
}

extension Track {
    @discardableResult
    mutating func writeTechnoPart(_ role: TechnoRole, pages range: ClosedRange<Int>, harmony: TechnoHarmony,
                                  single: Bool, generation: TechnoGeneration, avoid: [Int]?,
                                  using rng: inout TechnoRandom) -> [Int] {
        let lens = range.map { pageLen($0, from: range.lowerBound) }
        let pattern = generation.pattern(role: role, lens: lens, harmony: harmony, arp: arp,
                                         single: single, avoid: avoid, using: &rng)
        if role == .arp {
            writeArpSteps(Arp.technoStepNotes(pattern), pages: range)
        } else {
            writeSlices(pattern, pages: range)
        }
        return TechnoGeneration.signature(pattern)
    }

    @discardableResult
    mutating func writeTechnoDrums(_ role: TechnoRole, pages range: ClosedRange<Int>, note: Int, timbre: TechnoTimbre,
                                   harmony: TechnoHarmony, generation: TechnoGeneration, avoid: [Int]?,
                                   using rng: inout TechnoRandom) -> [Int] {
        let lens = range.map { pageLen($0, from: range.lowerBound) }
        var pattern: TechnoGeneration.Pattern = []
        for _ in 0..<(avoid == nil ? 1 : 8) {
            pattern = generation.pattern(role: role, lens: lens, harmony: harmony, timbre: timbre, using: &rng)
            for p in pattern.indices {
                for i in pattern[p].indices {
                    if timbre == .tonalTom {
                        let iv = Scales.wrap(pattern[p][i].note - harmony.root, 12)
                        pattern[p][i].note = (0...127).contains(note + iv) && harmony.fits(note + iv) ? note + iv : note
                    } else { pattern[p][i].note = note }
                }
            }
            if !TechnoGeneration.repeats(TechnoGeneration.signature(pattern), avoid) { break }
        }
        if timbre == .tonalTom {
            writeSlices(pattern, pages: range)
        } else {
            let hits = pattern.map { page in
                page.map { DrumRhythm.Hit(step: $0.step, vel: $0.vel, ratchet: $0.ratchet, chance: $0.chance) }
            }
            writeDrums(hits, note: note, pages: range)
        }
        return TechnoGeneration.signature(pattern)
    }

    @discardableResult
    mutating func writeTechnoSlices(_ pieces: [SliceRhythm.Piece], cuts: [Int: SliceRhythm.Cut], note: Int,
                                    pages range: ClosedRange<Int>, harmony: TechnoHarmony, generation: TechnoGeneration,
                                    avoid: [Int]?, using rng: inout TechnoRandom) -> [Int]? {
        let lens = range.map { pageLen($0, from: range.lowerBound) }
        let pattern = generation.slices(pieces, cuts: cuts, lens: lens, harmony: harmony, avoid: avoid, using: &rng)
        guard pattern.contains(where: { !$0.isEmpty }) else { return nil }
        writeSlices(pattern, pages: range, cuts: cuts, cutNote: note)
        return TechnoGeneration.signature(pattern)
    }
}

/// Партия одной дорожки ансамбля (считается до правки проекта).
public enum EnsembleJob {
    case drums(note: Int, role: DrumRhythm.Role)
    case slices(pieces: [SliceRhythm.Piece], cuts: [Int: SliceRhythm.Cut], note: Int)
    case part(role: MelodyRhythm.Role, octave: Int, root: Int, single: Bool)
}

extension Project {
    public mutating func writeTechnoJob(_ job: EnsembleJob, track i: Int, pages range: ClosedRange<Int>,
                                 degrees: [Int], kind: Int, octave: Int,
                                       generation: TechnoGeneration, shared: Bool, swing: Double?,
                                       results: inout [Int: [Int]], using rng: inout TechnoRandom) {
        let id = tracks[i].id
        let previous = results[id]
        let name = files[tracks[i].sample] ?? ""
        let timbre = TechnoTimbre(name: name)
        var harmony = TechnoHarmony(scale: scale, root: root, octave: octave,
                                     degrees: degrees, kind: kind, shared: shared)
        var applySwing = true
        switch job {
        case .drums(let note, let role):
            results[id] = tracks[i].writeTechnoDrums(TechnoRole(role), pages: range, note: note, timbre: timbre,
                                                      harmony: harmony, generation: generation, avoid: previous,
                                                      using: &rng)
        case .slices(let pieces, let cuts, let note):
            if let signature = tracks[i].writeTechnoSlices(pieces, cuts: cuts, note: note, pages: range,
                                                             harmony: harmony, generation: generation,
                                                             avoid: previous, using: &rng) {
                results[id] = signature
            } else {
                applySwing = false
            }
        case .part(let role, let oct, let root, let single):
            harmony.octave = oct
            harmony.root = root
            applySwing = role != .pad && role != .arp
            results[id] = tracks[i].writeTechnoPart(TechnoRole(role), pages: range, harmony: harmony, single: single,
                                                     generation: generation, avoid: previous, using: &rng)
        }
        if applySwing, let swing = swing { tracks[i].params["swing"] = swing }
    }

    /// Обрабатывает ансамбль на рабочей копии Project до штатной публикации AppModel.edit.
    @discardableResult
    public mutating func writeTechnoEnsemble(_ jobs: [(Int, ClosedRange<Int>, EnsembleJob)], sources: [Int: TechnoSource],
                                      octaves: [Int], autoSwing: Bool, results: inout [Int: [Int]],
                                      using rng: inout TechnoRandom) -> [Int] {
        // Равный приоритет сохраняет порядок дорожек. KIT готовится целиком, начиная с его бочки.
        let ordered = jobs.sorted { a, b in
            let x = a.2.technoOrder
            let y = b.2.technoOrder
            return x == y ? a.0 < b.0 : x < y
        }
        let profile = TechnoProfile.choose(using: &rng)
        let rngBeforeProgression = rng
        var degrees = profile.progression(using: &rng)
        // Пользуемся той же долей статичной гармонии, что и в одиночной партии.
        // KIT и ударные сохраняют исходную гармонию и выборы генератора.
        var harmonicRng = rngBeforeProgression
        var melodicDegrees = profile.progression(slow: true, using: &harmonicRng)
        if ordered.contains(where: { job in
            let clip = tracks[job.0].openClip
            let local = clip.playLen(from: job.1.lowerBound, to: job.1.upperBound)
            // Гармония из двух аккордов требует, чтобы проход повторялся в фазе общей четырёхтактовой фразы.
            return SeqData.passTicks(local, clip.speed) % 64 != 0
        }) {
            degrees = [1]
            melodicDegrees = [1]
        }
        let kind = rng.integer(0, MelodyRhythm.technoKinds.count - 1)
        let swing = autoSwing ? Double(rng.integer(profile.swing.lowerBound, profile.swing.upperBound)) : nil
        let turn = rng.chance(0.55) ? ordered.randomElement(using: &rng)?.0 : nil
        let percussion = ordered.filter { $0.2.isPlainPercussion }
        var hands: [Int] = []
        if let first = percussion.first, rng.chance(0.24) {
            let time = tracks[first.0].openClip.speed
            if let second = percussion.dropFirst().first(where: {
                tracks[$0.0].openClip.speed == time && $0.1 == first.1
            }) {
                hands = [first.0, second.0]
            }
        }
        var pending = Set(ordered.map { $0.0 })
        // Сохранённый бас или гармоническая дорожка может задать тон всему новому ансамблю.
        if let reference = ordered.first(where: { $0.2.technoOrder >= TechnoRole.bass.rawValue }),
           sources.contains(where: { !pending.contains($0.key) &&
               ($0.value.role == .bass || $0.value.role == .keys || $0.value.role == .pad) }) {
            let kept = technoContext(target: reference.0, pages: reference.1, sources: sources, excluding: pending)
            if let tonic = kept.degree(at: 0, length: kept.frames.count, scale: scale, root: root) {
                degrees = [tonic]
                melodicDegrees = degrees
            }
        }
        for (i, range, job) in ordered {
            pending.remove(i)
            let context = technoContext(target: i, pages: range, sources: sources, excluding: pending)
            var generation = TechnoGeneration(profile: profile, context: context, turnaround: turn == i,
                                               percussionVoice: i)
            if let hand = hands.firstIndex(of: i) {
                generation.percussionVoice = hand
                generation.splitParadiddle = true
                generation.turnaround = false
            }
            let progression: [Int]
            if case .part = job { progression = melodicDegrees } else { progression = degrees }
            writeTechnoJob(job, track: i, pages: range, degrees: progression,
                           kind: kind, octave: octaves[i], generation: generation, shared: true,
                           swing: swing, results: &results, using: &rng)
        }
        let hasParts = ordered.contains { job in
            if case .part = job.2 { return true }
            return false
        }
        return hasParts ? melodicDegrees : degrees
    }
}

private extension EnsembleJob {
    var technoOrder: Int {
        switch self {
        case .drums(_, let role):
            return TechnoRole(role).rawValue
        case .slices(let pieces, _, _):
            return pieces.compactMap { $0.role.map { TechnoRole($0).rawValue } }.min() ?? TechnoRole.perc.rawValue
        case .part(let role, _, _, _):
            return TechnoRole(role).rawValue
        }
    }

    var isPlainPercussion: Bool {
        if case .drums(_, .perc) = self { return true }
        return false
    }
}
