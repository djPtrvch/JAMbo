import Foundation

enum TechnoRhythm: Int, CaseIterable {
    case legacy, weighted, euclidean, polymeter, dotted, flappy, grouping, paradiddle, response
    case straight, playful, double, dropout, broken, syncopated
    case backbeat, sparseBackbeat, syncopatedBackbeat, ghostBackbeat
    case offbeat, eighths, sixteenths, rolling, sustained, gears

    static func families(_ role: TechnoRole, timbre: TechnoTimbre) -> [Self] {
        switch role {
        case .kick: return [.legacy, .straight, .playful, .double, .dropout, .broken, .syncopated]
        case .snare, .clap: return [.legacy, .backbeat, .sparseBackbeat, .syncopatedBackbeat, .ghostBackbeat, .response]
        case .hat:
            switch timbre {
            case .openHat: return [.offbeat, .gears, .polymeter, .weighted]
            case .ride: return [.offbeat, .eighths, .grouping]
            case .shaker: return [.sixteenths, .flappy, .grouping, .gears]
            default: return [.legacy, .offbeat, .eighths, .sixteenths, .flappy, .euclidean, .polymeter, .gears, .grouping]
            }
        case .perc:
            if timbre == .tom || timbre == .tonalTom { return [.dotted, .grouping, .response, .weighted, .euclidean] }
            if timbre == .conga { return [.paradiddle, .grouping, .response, .flappy, .syncopated] }
            if timbre == .shaker { return [.sixteenths, .flappy, .grouping, .gears] }
            return [.legacy, .euclidean, .polymeter, .paradiddle, .grouping, .dotted, .flappy, .response, .weighted, .syncopated]
        case .bass: return [.legacy, .offbeat, .rolling, .dotted, .weighted, .sustained, .syncopated, .polymeter]
        case .lead: return [.legacy, .weighted, .euclidean, .polymeter, .offbeat, .response, .sustained, .syncopated]
        case .keys: return [.legacy, .offbeat, .syncopated, .sustained, .euclidean, .polymeter, .response]
        case .arp: return [.legacy, .weighted, .euclidean, .polymeter, .grouping, .response, .sixteenths]
        case .pad: return [.sustained]
        }
    }

    static func choose(_ role: TechnoRole, profile: TechnoProfile, timbre: TechnoTimbre,
                       hypnotic: Bool = true, using rng: inout TechnoRandom) -> Self {
        let options = families(role, timbre: timbre)
        let preferred: [Self]
        switch profile {
        case .hypnotic: preferred = [.legacy, .straight, .polymeter, .dotted, .paradiddle]
        case .dub: preferred = [.straight, .dropout, .sparseBackbeat, .offbeat, .sustained]
        case .deep: preferred = [.legacy, .straight, .weighted, .syncopated, .response, .grouping, .flappy]
        case .driving: preferred = [.straight, .double, .rolling, .sixteenths, .gears, .backbeat]
        case .broken: preferred = [.broken, .syncopated, .syncopatedBackbeat, .polymeter, .response]
        case .acid: preferred = [.straight, .playful, .dotted, .offbeat, .polymeter, .rolling]
        }
        let weights = options.map { family -> Double in
            if role == .kick && family == .broken { return profile == .broken ? 12 : 0.3 }
            if role == .kick && (family == .straight || family == .legacy) && profile != .broken { return 7 }
            let bonus = preferred.contains(family) ? 3.0 : 0
            guard hypnotic && !role.percussive else { return 1 + bonus }
            switch (role, family) {
            case (.bass, .rolling), (.bass, .dotted), (.bass, .offbeat), (.bass, .polymeter),
                 (.lead, .euclidean), (.lead, .polymeter), (.lead, .syncopated),
                 (.keys, .legacy), (.keys, .offbeat), (.keys, .syncopated),
                 (.arp, .euclidean), (.arp, .polymeter), (.arp, .grouping):
                return 6 + bonus
            case (.keys, .sustained): return profile == .dub ? 7 : 1
            case (_, .sustained): return 1
            case (_, .response): return 1 + bonus / 2
            default: return 2 + bonus
            }
        }
        return options[rng.pick(weights)]
    }
}

struct TechnoRhythmPlan {
    var family: TechnoRhythm
    var role: TechnoRole
    var profile: TechnoProfile
    var timbre: TechnoTimbre = .generic
    var voice: Int = 0
    var turnaround: Bool = false
    var splitParadiddle: Bool = false
    var gear = 0
    var hypnotic = true

    static func hatGear(profile: TechnoProfile, timbre: TechnoTimbre, context: TechnoContext,
                        using rng: inout TechnoRandom) -> Int {
        if timbre == .openHat { return 1 }
        let weights: [Double]
        if context.hatDensity > 0.45 { weights = [5, 3, 1, 1] }
        else if profile == .driving { weights = [1, 2, 4, 5] }
        else { weights = [3, 4, 2, 1] }
        return 1 + rng.pick(weights)
    }

    func positions(lens: [Int], every: Int, context: TechnoContext, using rng: inout TechnoRandom) -> [Int] {
        let per = Params.stepsPerPage
        let valid = lens.indices.flatMap { p in
            (0..<max(0, min(per, lens[p]))).filter { $0 % every == 0 }.map { p * per + $0 }
        }
        guard let first = valid.first, let last = valid.last else { return [] }
        let cell = cell(every: every, context: context, using: &rng)
        if hypnotic && !role.percussive {
            return cyclicPositions(valid: valid, first: first, every: every, cell: cell,
                                   context: context, using: &rng)
        }
        var chosen: [Int] = []
        let phrase = rng.pick([2, 3, 2, 2])
        let twoPages = lens.filter { $0 > 0 }.count == 2
        for page in lens.indices where lens[page] > 0 {
            let at = page * per
            let pool = valid.filter { $0 / per == page }
            var events = pool.filter { cell[(($0 - first) / every) % cell.count] }
            if family == .response, page % 2 == 1 || voice % 2 == 1 {
                let responsePool = pool.filter { !events.contains($0) }
                if !responsePool.isEmpty {
                    let count = max(1, events.count / 2)
                    events = Array(events.dropLast(min(count, events.count)))
                    events += weighted(responsePool, count: count, context: context, using: &rng)
                }
            }
            if page != first / per && !splitParadiddle {
                vary(&events, pool: pool, page: page, phrase: phrase, last: last / per, twoPages: twoPages,
                     context: context, using: &rng)
            }
            if role == .kick && !events.contains(at) { events.append(at) }
            chosen += events
        }

        let target = role.percussive ? 1 : max(1, chosen.count / 3)
        if role == .bass && family == .offbeat {
            chosen.removeAll { context.frame($0).has(.kick) }
        } else if !role.percussive {
            let acceptance = role.kickWeight(profile)
            chosen.removeAll { context.frame($0).has(.kick) && !rng.chance(acceptance) }
        } else if (role == .hat || role == .perc) && !splitParadiddle {
            let keep = chosen.filter { rng.chance(max(0.45, context.weight(role, step: $0))) }
            if !keep.isEmpty { chosen = keep }
        }

        if chosen.count < target {
            let free = valid.filter { !context.frame($0).has(.kick) && !chosen.contains($0) }
            let backup = free.isEmpty ? valid.filter { !chosen.contains($0) } : free
            chosen += weighted(backup, count: max(1, target - chosen.count), context: context, using: &rng)
        }
        return chosen.sorted()
    }

    private func cyclicPositions(valid: [Int], first: Int, every: Int, cell: [Bool],
                                 context: TechnoContext, using rng: inout TechnoRandom) -> [Int] {
        let primary = valid.filter { cell[(($0 - first) / every) % cell.count] }
        let hasConflict = primary.contains { context.frame($0).has(.kick) || context.weight(role, step: $0) < 1 }
        if !primary.isEmpty && !hasConflict { return primary }
        // Оцениваем всю фазу ячейки по дорожкам. Сохраняем плотность и избегаем случайных дыр в повторе.
        let minimum = max(1, primary.count * 3 / 4)
        let candidates = cell.indices.compactMap { phase -> (steps: [Int], weight: Double)? in
            // Rolling оставляет паузы на долях, остальные ячейки можно сместить целиком.
            if family == .rolling && phase % 4 != 0 { return nil }
            let steps = valid.filter { cell[(($0 - first) / every + phase) % cell.count] }
            guard steps.count >= minimum else { return nil }
            var score = 0.0
            for s in steps {
                let f = context.frame(s)
                if f.has(.kick) {
                    if family == .offbeat && role == .bass { score += 4 }
                    else { score += role == .bass ? 2 : 1 }
                }
                score += 1 - context.weight(role, step: s)
            }
            let cost = score / Double(steps.count)
            let preference = phase == 0 ? 3.0 : family == .offbeat && phase % 2 != 0 ? 0.25 : 1
            return (steps, preference / pow(1 + cost, family == .sustained ? 3 : 5))
        }
        if candidates.isEmpty { return [first] }
        if role == .bass && family == .offbeat {
            let free = candidates.filter { $0.steps.allSatisfy { !context.frame($0).has(.kick) } }
            if !free.isEmpty { return free[rng.pick(free.map(\.weight))].steps }
        }
        return candidates[rng.pick(candidates.map(\.weight))].steps
    }

    private func vary(_ events: inout [Int], pool: [Int], page: Int, phrase: Int, last: Int, twoPages: Bool,
                      context: TechnoContext, using rng: inout TechnoRandom) {
        let ending = turnaround && page == last
        let phase = page % 4
        let response = phrase == 2 ? phase % 2 == 1 : phase == 3
        let variation = phrase == 1 ? (twoPages || phase == 1) : phase == 2
        if !ending && !response && !(variation && phrase != 3) { return }
        let maxChanges = max(1, events.count / (ending || response ? 2 : 5))
        for _ in 0..<maxChanges {
            let removable = events.indices.filter { k in
                let s = events[k] % 16
                if role == .kick && (s == 0 || family == .straight) { return false }
                if (role == .snare || role == .clap) && (s == 4 || s == 12) { return false }
                return !ending || s >= (pool.last ?? events[k]) % 16 - 4
            }
            let free = pool.filter { s in
                !events.contains(s) && (!ending || s >= (pool.last ?? s) - 4)
            }
            if events.count > 1, rng.chance(0.5), let i = removable.randomElement(using: &rng) {
                events.remove(at: i)
            } else if role != .kick || ending || family == .playful || family == .broken {
                events += weighted(free, count: 1, context: context, using: &rng)
            }
        }
        if family == .gears && ending && role == .hat && timbre != .openHat {
            if gear <= 2 {
                let nextGear = pool.filter { !events.contains($0) && (gear == 2 || $0 % 2 == 0) }
                events += weighted(nextGear, count: maxChanges, context: context, using: &rng)
            } else if gear == 3 && context.hatDensity > 0.45 {
                events.removeAll { $0 >= (pool.last ?? $0) - 4 && $0 % 2 == 1 }
            }
        }
    }

    private func weighted(_ pool: [Int], count: Int, context: TechnoContext,
                          using rng: inout TechnoRandom) -> [Int] {
        var free = pool
        var weights = free.map { s -> Double in
            var weight = role.energy(at: s) * profile.energy(at: s) * context.weight(role, step: s)
            if family == .syncopated && s % 4 == 0 { weight *= 0.25 }
            if family == .response && (role == .lead || role == .keys || role == .perc) {
                let f = context.frame(s)
                if f.has(.bass) || f.has(.lead) || f.has(.keys) || f.has(.perc) { weight *= 0.45 }
            }
            return weight
        }
        var result: [Int] = []
        for _ in 0..<min(count, free.count) {
            let i = rng.pick(weights)
            result.append(free.remove(at: i))
            weights.remove(at: i)
        }
        return result
    }

    private func density(using rng: inout TechnoRandom) -> Int {
        let values: ClosedRange<Int>
        switch role {
        case .perc: values = profile.percussionDensity
        case .keys: values = profile == .dub ? 1...3 : 2...5
        case .bass: values = profile == .dub ? 2...4 : profile == .driving ? 8...12 : 4...8
        case .arp: values = 7...13
        case .hat: values = timbre == .openHat ? 2...4 : profile.percussionDensity
        default: values = profile == .dub ? 2...4 : 4...8
        }
        return rng.integer(values.lowerBound, values.upperBound)
    }

    private func cell(every: Int, context: TechnoContext, using rng: inout TechnoRandom) -> [Bool] {
        let width = 16 / every
        var cycle = width
        var steps: [Int] = []
        switch family {
        case .legacy:
            if role == .bass || role == .keys {
                let cells = role == .bass ? MelodyRhythm.technoBassCells : MelodyRhythm.technoKeysCells
                let weights = role == .bass ? MelodyRhythm.technoBassWeights : MelodyRhythm.technoKeysWeights
                steps = cells[rng.pick(weights)]
            } else if role == .kick || role == .snare || role == .clap || role == .hat {
                let table = role == .kick ? DrumRhythm.kicks : role == .hat ? DrumRhythm.hats : DrumRhythm.snares
                let rows = table[DrumRhythm.Groove.techno.rawValue].split(separator: " ")
                if let row = rows.randomElement(using: &rng) {
                    steps = DrumRhythm.pat(String(row)).enumerated().compactMap { i, p in rng.chance(p) ? i : nil }
                }
            } else if role == .perc {
                steps = DrumRhythm.euclid(rng.integer(3, 5), cycle, rot: rng.integer(0, cycle - 1))
            } else {
                return MelodyRhythm.technoMask(perBar: width, dense: role == .arp,
                                               leaveSpace: hypnotic && role == .lead, using: &rng)
            }
        case .straight: steps = [0, 4, 8, 12]
        case .playful: steps = [0, 4, 8, 12, [3, 6, 10, 15].randomElement(using: &rng) ?? 15]
        case .double: steps = [0, 4, 8, 12, rng.chance(0.5) ? 14 : 15]
        case .dropout: steps = rng.chance(0.5) ? [0, 4, 12] : [0, 8, 12]
        case .broken:
            steps = MelodyRhythm.hexRows("06ae 038b 05ad 047c 03ac").randomElement(using: &rng) ?? [0, 6, 10, 14]
        case .syncopated:
            if !role.percussive || role == .perc {
                steps = weighted(Array(0..<16), count: density(using: &rng), context: context, using: &rng)
                break
            }
            steps = MelodyRhythm.hexRows("047c 038c 048d 048f").randomElement(using: &rng) ?? [0, 4, 7, 12]
            if role == .kick && !steps.contains(0) { steps = [0, 4, 7, 12] }
        case .backbeat: steps = [4, 12]
        case .sparseBackbeat: steps = [rng.chance(0.75) ? 12 : 4]
        case .syncopatedBackbeat: steps = rng.chance(0.5) ? [6, 12, 15] : [4, 11, 12]
        case .ghostBackbeat: steps = rng.chance(0.5) ? [3, 4, 12] : [4, 12, 15]
        case .offbeat:
            steps = [2, 6, 10, 14]
            if timbre == .openHat || role == .keys {
                steps = MelodyRhythm.hexRows("26ae 2a 6e 27e").randomElement(using: &rng) ?? steps
            }
        case .eighths: steps = Array(stride(from: 0, to: 16, by: 2))
        case .sixteenths: steps = Array(0..<16)
        case .rolling:
            if hypnotic && role == .bass {
                cycle = 8
                steps = MelodyRhythm.hexRows("123567 12367 12567 23567").randomElement(using: &rng) ?? [1, 2, 3, 5, 6, 7]
                break
            }
            steps = (0..<16).filter { i in i % 4 != 0 && (i % 4 == 2 || rng.chance(0.86)) }
        case .dotted:
            cycle = 3
            steps = [rng.integer(0, cycle - 1) * every]
        case .flappy:
            steps = (0..<16).filter { $0 % 2 == 1 && rng.chance(profile == .dub ? 0.48 : 0.82) }
        case .grouping:
            let groups = MelodyRhythm.hexRows("332 323 223 53 44 2222").randomElement(using: &rng) ?? [3, 3, 2]
            var s = role == .hat ? 0 : rng.integer(0, 2)
            for i in 0..<8 {
                steps.append(s % 16)
                s += groups[i % groups.count]
            }
        case .paradiddle:
            let hand = voice % 2
            let hands = [0, 1, 0, 0, 1, 0, 1, 1]
            let separation = profile == .driving ? 1 : 2
            steps = hands.indices.filter { !splitParadiddle || hands[$0] == hand }.map { $0 * separation }
            if separation == 1 { steps += steps.map { $0 + 8 } }
        case .response, .weighted:
            if family == .response && (role == .snare || role == .clap) { steps = [4, 12, 15] }
            else {
                steps = weighted(Array(0..<16), count: density(using: &rng), context: context, using: &rng)
            }
        case .sustained:
            steps = role == .bass ? [0, rng.chance(0.5) ? 8 : 10] : [rng.chance(0.5) ? 2 : 10]
        case .gears:
            if gear <= 1 { steps = [2, 10] }
            else if gear == 2 { steps = Array(stride(from: 0, to: 16, by: 2)) }
            else { steps = Array(0..<16) }
        case .euclidean, .polymeter:
            if family == .polymeter {
                let lengths = hypnotic && !role.percussive ? [3, 5, 6, 7, 9, 12, 15] : [3, 5, 6, 7, 8, 9, 12, 15]
                cycle = lengths.filter { $0 <= width }.randomElement(using: &rng) ?? width
            }
            let k = max(1, min(cycle, (density(using: &rng) * cycle + 8) / 16))
            return MelodyRhythm.euclidCell(k, cycle, rot: rng.integer(0, cycle - 1))
        }
        let grid = Set(steps.map { $0 / every })
        return (0..<cycle).map { grid.contains($0) }
    }
}
