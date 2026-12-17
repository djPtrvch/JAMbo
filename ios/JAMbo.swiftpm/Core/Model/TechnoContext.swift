import Foundation

/// События соседних дорожек, спроецированные на шаги генерируемого клипа.
package struct TechnoContext {
    struct Frame {
        var attacks: Int = 0
        var accent: Int = 0
        var percussionCount: Int = 0
        var harmony: [Int: Double] = [:]
        var clone: [Int: Int] = [:]
        var registers: [Int] = []

        func has(_ role: TechnoRole) -> Bool { attacks & (1 << role.rawValue) != 0 }
    }

    var frames: [Frame] = []
    var transport: [Int] = []
    var hatDensity: Double {
        var count = 0
        for frame in frames where frame.has(.hat) { count += 1 }
        return Double(count) / Double(max(1, frames.count))
    }

    var kickActivity: (total: Int, displaced: Int) {
        var total = 0
        var displaced = 0
        for i in frames.indices where frames[i].has(.kick) {
            total += 1
            if i % 4 != 0 { displaced += 1 }
        }
        return (total, displaced)
    }

    package init(kicks: [Set<Int>]? = nil) {
        guard let kicks = kicks else { return }
        frames = Array(repeating: Frame(), count: kicks.count * 16)
        let bit = 1 << TechnoRole.kick.rawValue
        for (page, steps) in kicks.enumerated() {
            for step in steps where step >= 0 && step < 16 {
                frames[page * 16 + step].attacks = bit
            }
        }
    }

    func frame(_ step: Int) -> Frame {
        return frames.indices.contains(step) ? frames[step] : Frame()
    }

    func weight(_ role: TechnoRole, step: Int) -> Double {
        let f = frame(step)
        switch role {
        case .hat:
            return f.has(.hat) ? 0.3 : 1
        case .perc:
            let overlap = 1 + Double(f.percussionCount) * 2
            return (f.has(.snare) || f.has(.clap) ? 0.65 : 1) / overlap
        case .bass:
            return f.has(.snare) || f.has(.clap) ? 0.7 : 1
        case .lead, .keys, .arp:
            return f.accent & (1 << TechnoRole.bass.rawValue) != 0 ? 0.6 : 1
        default:
            return 1
        }
    }

    package func degree(at step: Int, length: Int, scale: Int, root: Int) -> Int? {
        let intervals = Scales.all[Scales.wrap(scale, Scales.all.count)].steps
        var scores = Array(repeating: 0.0, count: 12)
        let end = min(frames.count, step + length)
        guard step >= 0, end > step else { return nil }
        for s in step..<end {
            for (pc, weight) in frames[s].harmony { scores[pc] += weight }
        }
        var best = 0.0
        var second = 0.0
        var degree = 0
        for (index, interval) in intervals.enumerated() {
            let pc = Scales.wrap(root + interval, 12)
            let score = scores[pc] + scores[(pc + 7) % 12] * 0.30
                + (scores[(pc + 3) % 12] + scores[(pc + 4) % 12]) * 0.18
            if score > best {
                second = best
                best = score
                degree = index + 1
            } else if score > second {
                second = score
            }
        }
        return second < best * 0.9 ? degree : nil
    }
}

package struct TechnoSource {
    var role: TechnoRole
    package var sliceRoles: [Int: TechnoRole] = [:]
    package var cuts: [Int: TechnoRole] = [:]
    package var defaultCutRole: TechnoRole?

    package init(role: TechnoRole, sliceRoles: [Int: TechnoRole] = [:],
                 cuts: [Int: TechnoRole] = [:], defaultCutRole: TechnoRole? = nil) {
        self.role = role
        self.sliceRoles = sliceRoles
        self.cuts = cuts
        self.defaultCutRole = defaultCutRole
    }
}

extension Project {
    /// Сопоставление в половинах шестнадцатой сохраняет оба шага дорожки со скоростью ×2.
    package func technoContext(target: Int, pages range: ClosedRange<Int>, sources: [Int: TechnoSource],
                       excluding: Set<Int> = []) -> TechnoContext {
        let per = Params.stepsPerPage
        let track = tracks[target]
        let clip = track.openClip
        let block = track.editedBlock.map { track.blocks[$0] }
        let from = block?.start ?? 0
        let offset = range.lowerBound >= clip.range.lowerBound
            ? clip.playLen(from: clip.range.lowerBound, to: max(clip.range.lowerBound, range.lowerBound - 1)) : 0
        let prefix = range.lowerBound > clip.range.lowerBound ? offset : 0
        let blockPhase = block?.offset ?? 0
        let unit = 1 << (1 - min(1, max(-4, clip.speed)))
        let last = range.last { clip.pageLen($0, from: range.lowerBound) > 0 }
        guard let last = last else { return TechnoContext() }
        let count = (last - range.lowerBound) * per + clip.pageLen(last, from: range.lowerBound)
        var context = TechnoContext()
        context.frames = Array(repeating: TechnoContext.Frame(), count: count)
        context.transport = (0..<context.frames.count).map { from * 2 + (prefix + $0) * unit - blockPhase * 2 }
        for i in tracks.indices where i != target && !excluding.contains(i) {
            guard let source = sources[i] else { continue }
            let t = tracks[i]
            if block != nil {
                for b in t.blocks {
                    let grid = t.clips.indices.contains(b.clip) ? t.clips[b.clip] : nil
                    guard let c = b.pattern ?? grid, b.start * 2 < (context.transport.last ?? 0) + unit,
                          b.end * 2 > (context.transport.first ?? 0) else { continue }
                    Self.addTechnoSource(c, source: source, start: b.start * 2, offset: b.offset * 2, end: b.end * 2,
                                         targetUnit: unit, to: &context)
                }
            } else {
                Self.addTechnoSource(t.openClip, source: source, start: 0, offset: 0, end: Int.max,
                                     targetUnit: unit, to: &context)
            }
        }
        return context
    }

    private static func addTechnoSource(_ clip: Clip, source: TechnoSource, start: Int, offset: Int, end: Int,
                                        targetUnit: Int, to context: inout TechnoContext) {
        let speed = min(1, max(-4, clip.speed))
        let unit = 1 << (1 - speed)
        let count = clip.playLen
        let total = SeqData.passTicks(count, speed) * 2
        struct Note {
            var role: TechnoRole
            var pitch: Int
            var onset: Int
            var sustain: Int
            var velocity: Double
        }
        var events: [Note] = []
        for offset in 0..<count {
            guard let s = clip.step(clip.playIndex(offset)), s.on else { continue }
            let startLock = s.locks["start"]
            for (j, pitch) in s.notes.enumerated() where (0...127).contains(pitch) {
                let role: TechnoRole
                if !source.sliceRoles.isEmpty || !source.cuts.isEmpty {
                    if let st = startLock, let r = source.cuts[Int((st * 1000).rounded())] { role = r }
                    else if let r = source.sliceRoles[pitch] ?? (startLock == nil ? source.defaultCutRole : nil) { role = r }
                    else { continue }
                    // Высота нарезки адресует кусок, поэтому для гармонии она не используется.
                    if !role.percussive { continue }
                } else {
                    role = source.role
                }
                let sustain = min(count, max(1, s.noteLen(j))) * unit
                let velocity = s.noteVel(j) ?? s.locks["level"] ?? 90
                events.append(Note(role: role, pitch: pitch, onset: offset * unit, sustain: sustain, velocity: velocity))
            }
        }
        if events.isEmpty { return }

        // Для каждого прохода вычисляем один раз диапазон действия события.
        let first = context.transport.first ?? 0
        let last = (context.transport.last ?? 0) + targetUnit
        let anchor = start - offset
        let firstLoop = max(0, (first - anchor) / total - 1)
        let lastLoop = min((end - anchor - 1) / total, (last - anchor) / total)
        guard firstLoop <= lastLoop else { return }
        var hasPerc = Array(repeating: false, count: context.frames.count)
        for loop in firstLoop...lastLoop {
            for e in events {
                let attack = anchor + loop * total + e.onset
                if attack < start || attack >= end || attack >= last { continue }
                let attackFrame = attack >= first ? (attack - first) / targetUnit : -1
                if context.frames.indices.contains(attackFrame) {
                    let bit = 1 << e.role.rawValue
                    context.frames[attackFrame].attacks |= bit
                    if e.velocity >= 100 { context.frames[attackFrame].accent |= bit }
                    if e.role == .perc { hasPerc[attackFrame] = true }
                    if e.role == .lead || e.role == .keys || e.role == .arp {
                        context.frames[attackFrame].clone[e.pitch, default: 0] += 1
                    }
                }
                if e.role.percussive { continue }
                let finish = min(end, attack + e.sustain)
                let lo = max(0, attackFrame)
                let hi = min(context.frames.count, max(0, (finish - first + targetUnit - 1) / targetUnit))
                if lo >= hi { continue }
                let weight: Double = e.role == .bass ? 3 : e.role == .keys || e.role == .pad ? 1 : 0
                for s in lo..<hi {
                    context.frames[s].registers.append(e.pitch)
                    if weight > 0 { context.frames[s].harmony[e.pitch % 12, default: 0] += weight }
                }
            }
        }
        for s in hasPerc.indices where hasPerc[s] { context.frames[s].percussionCount += 1 }
    }
}
