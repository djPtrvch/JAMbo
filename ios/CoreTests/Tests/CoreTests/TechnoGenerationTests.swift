import Foundation
import XCTest
@testable import Core

final class TechnoGenerationTests: XCTestCase {
    private func harmony(_ scale: Int = 1, root: Int = 0, octave: Int = 3) -> TechnoHarmony {
        TechnoHarmony(scale: scale, root: root, octave: octave, degrees: [1, 7], kind: 1)
    }

    private func context(_ lens: [Int], kick: [Int]) -> TechnoContext {
        var c = TechnoContext()
        c.frames = (0..<(lens.count * 16)).map { s in
            var f = TechnoContext.Frame()
            if kick.contains(s % 16) { f.attacks = 1 << TechnoRole.kick.rawValue }
            return f
        }
        c.transport = c.frames.indices.map { $0 * 2 }
        return c
    }

    private func verify(_ p: TechnoGeneration.Pattern, lens: [Int], harmony: TechnoHarmony, role: TechnoRole,
                        single: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.count, lens.count, file: file, line: line)
        XCTAssertFalse(p.allSatisfy(\.isEmpty), file: file, line: line)
        var previousEnd = 0
        for (page, events) in p.enumerated() {
            let hits = Dictionary(grouping: events, by: \.step)
            for s in hits.keys.sorted() {
                let step = hits[s] ?? []
                let absolute = page * 16 + s
                XCTAssertTrue((0..<lens[page]).contains(s), file: file, line: line)
                XCTAssertEqual(Set(step.map(\.note)).count, step.count, file: file, line: line)
                XCTAssertLessThanOrEqual(step.count, SeqData.maxNotes, file: file, line: line)
                if role != .keys && (role != .pad || single) {
                    XCTAssertEqual(step.count, 1, file: file, line: line)
                    XCTAssertGreaterThanOrEqual(absolute, previousEnd, file: file, line: line)
                }
                for e in step {
                    XCTAssertTrue((0...127).contains(e.note) && harmony.fits(e.note), file: file, line: line)
                    XCTAssertTrue(e.vel.map { (1...127).contains($0) } ?? (role == .kick), file: file, line: line)
                    let end = absolute + e.len
                    XCTAssertGreaterThan(e.len, 0, file: file, line: line)
                    XCTAssertLessThanOrEqual(end, TechnoGeneration.contiguousEnd(lens, from: absolute), file: file, line: line)
                    if let ratchet = e.ratchet { XCTAssertTrue((1...3).contains(ratchet), file: file, line: line) }
                    if let chance = e.chance { XCTAssertTrue((0...100).contains(chance), file: file, line: line) }
                    previousEnd = max(previousEnd, end)
                }
            }
        }
    }

    func testThousandGenerationsPerRole() {
        for role in TechnoRole.allCases {
            var signatures = Set<[Int]>()
            var noteLengths = Set<Int>()
            var velocities = Set<Int>()
            var pitches = Set<Int>()
            var occupied: [Int] = []
            for seed in 0..<1000 {
                var rng = TechnoRandom(seed: UInt64(seed))
                let pages = 1 + seed % 8
                let lens = Array(repeating: 16, count: pages - 1) + [1 + (seed / 8) % 16]
                let h = harmony(seed % Scales.all.count, root: (seed / 11) % 12, octave: seed % 2 == 0 ? 0 : 7)
                let kickProfiles = [[], [0, 4, 8, 12], [0, 3, 10, 14], Array(0..<16)]
                let c = context(lens, kick: kickProfiles[(seed / 3) % kickProfiles.count])
                let profile = TechnoProfile.allCases[seed % TechnoProfile.allCases.count]
                let g = TechnoGeneration(profile: profile, context: c, turnaround: seed % 4 == 0)
                var arp = TrackArp()
                arp.dir = seed % Arp.dirs.count
                arp.rate = seed % Arp.rates.count
                arp.octaves = 1 + seed % Arp.maxOctaves
                arp.gate = seed % 3 == 0 ? 0.1 : 1
                let single = seed % 2 == 0
                let p = g.pattern(role: role, lens: lens, harmony: h, arp: arp, single: single, using: &rng)
                verify(p, lens: lens, harmony: h, role: role, single: single)
                let events = p.flatMap { $0 }
                signatures.insert(TechnoGeneration.signature(p))
                noteLengths.formUnion(events.map(\.len))
                velocities.formUnion(events.compactMap { $0.vel.map(Int.init) })
                pitches.formUnion(events.map(\.note))
                occupied.append(p.map { Set($0.map(\.step)).count }.reduce(0, +))
                if role == .arp {
                    let every = Arp.gridSteps[arp.rate]
                    let gate = max(1, Int((Double(every) * arp.gate).rounded()))
                    XCTAssertTrue(events.allSatisfy { $0.step % every == 0 && $0.len <= gate })
                }
            }
            // У прямой бочки повторяемость ожидаема. PAD держит один или два такта на триг.
            XCTAssertGreaterThan(signatures.count, role == .kick ? 650 : 800, "\(role)")
            XCTAssertGreaterThanOrEqual(Set(occupied).count, role == .pad ? 8 : 9, "\(role)")
            if !role.percussive { XCTAssertGreaterThan(noteLengths.count, 1, "\(role)") }
            if role != .kick { XCTAssertGreaterThan(velocities.count, 18, "\(role)") }
            XCTAssertGreaterThan(pitches.count, 12, "\(role)")
        }
    }

    func testHypnoticMelodicDistribution() {
        let h = TechnoHarmony(scale: 1, root: 0, octave: 3, degrees: [1], kind: 1)
        let lens = Array(repeating: 16, count: 8)
        for role in [TechnoRole.bass, .lead] {
            var lengths = [0, 0, 0, 0, 0]
            var signatures = Set<[Int]>()
            var minDensity = 16.0
            var maxDensity = 0.0
            for seed in 0..<600 {
                var rng = TechnoRandom(seed: UInt64(seed))
                let profile = TechnoProfile.allCases[seed % TechnoProfile.allCases.count]
                let g = TechnoGeneration(profile: profile, context: context(lens, kick: [0, 4, 8, 12]),
                                         turnaround: seed % 4 == 0)
                let pattern = g.pattern(role: role, lens: lens, harmony: h, using: &rng)
                let notes = pattern.flatMap { $0 }
                verify(pattern, lens: lens, harmony: h, role: role)
                XCTAssertLessThanOrEqual(Set(notes.map(\.note)).count, 3)
                if role == .bass {
                    XCTAssertGreaterThanOrEqual(notes.filter { $0.note == h.note(0) }.count * 2, notes.count)
                }
                let velocities = notes.compactMap(\.vel)
                XCTAssertLessThanOrEqual((velocities.max() ?? 0) - (velocities.min() ?? 0), 16)
                for note in notes {
                    XCTAssertTrue((1...4).contains(note.len))
                    if lengths.indices.contains(note.len) { lengths[note.len] += 1 }
                }
                let density = Double(notes.count) / Double(lens.count)
                minDensity = min(minDensity, density)
                maxDensity = max(maxDensity, density)
                signatures.insert(TechnoGeneration.signature(pattern))
            }
            let total = lengths.reduce(0, +)
            XCTAssertGreaterThan(lengths[1] * 100, total * 82)
            XCTAssertGreaterThan(lengths[2], 0)
            XCTAssertGreaterThan(lengths[3] + lengths[4], 0)
            XCTAssertLessThan((lengths[3] + lengths[4]) * 100, total * 3)
            XCTAssertGreaterThanOrEqual(minDensity, 1)
            XCTAssertLessThan(maxDensity, 14)
            XCTAssertGreaterThan(signatures.count, 340)
            print("Techno \(role): gate \(Array(lengths.dropFirst())), hits/page \(minDensity)...\(maxDensity), distinct \(signatures.count)/600")
        }
    }

    func testHypnoticPhaseAndRegisterPreserveWholeMotif() {
        let lens = [16, 16, 16, 11]
        let h = TechnoHarmony(scale: 1, root: 0, octave: 3, degrees: [1], kind: 0)
        let plain = TechnoGeneration(profile: .hypnotic)
        let c = context(lens, kick: [0, 3, 8, 12])
        var rng = TechnoRandom(seed: 28)
        let dotted = TechnoGeneration(profile: .acid, context: c)
        let bass = dotted.pattern(role: .bass, lens: lens, harmony: h, rhythm: .dotted, pitch: .moroder, using: &rng)
        let positions = bass.enumerated().flatMap { page, events in events.map { page * 16 + $0.step } }
        XCTAssertEqual(Set(positions.map { $0 % 3 }).count, 1)
        XCTAssertEqual(positions, Array(stride(from: positions[0], to: 59, by: 3)))
        XCTAssertEqual(Set(bass.flatMap { $0 }.map(\.note)), [48, 60])

        var occupied = context(lens, kick: [])
        for i in occupied.frames.indices { occupied.frames[i].registers = [48, 49, 50, 51, 52, 53, 54] }
        let neighboring = TechnoGeneration(profile: .hypnotic, context: occupied)
        var shifted = 0
        for seed in 0..<30 {
            var a = TechnoRandom(seed: UInt64(seed))
            var b = a
            let original = plain.pattern(role: .lead, lens: lens, harmony: h, rhythm: .euclidean,
                                         pitch: .dissonant, using: &a).flatMap { $0 }.map(\.note)
            let moved = neighboring.pattern(role: .lead, lens: lens, harmony: h, rhythm: .euclidean,
                                             pitch: .dissonant, using: &b).flatMap { $0 }.map(\.note)
            // Проверяем на полном такте: разная фаза не меняет цикл нот по номерам ударов.
            let shift = moved[0] - original[0]
            if shift != 0 { shifted += 1 }
            XCTAssertTrue([-12, 0, 12].contains(shift))
            XCTAssertEqual(Array(moved.prefix(12)), Array(original.prefix(12)).map { $0 + shift })
        }
        XCTAssertGreaterThan(shifted, 20)
    }

    func testEveryRhythmicFamilyIsSelectableAndReproducible() {
        var reached = Set<TechnoRhythm>()
        let lens = [16, 16, 16, 13]
        let h = harmony()
        let c = context(lens, kick: [])
        for role in TechnoRole.allCases {
            var rng = TechnoRandom(seed: 114)
            let available = Set(TechnoRhythm.families(role, timbre: .generic))
            let drawn = Set((0..<500).map { _ in
                TechnoRhythm.choose(role, profile: .broken, timbre: .generic, using: &rng)
            })
            XCTAssertEqual(drawn, available, "\(role)")
            reached.formUnion(drawn)
            for family in available {
                let g = TechnoGeneration(profile: .deep, context: c)
                var a = TechnoRandom(seed: UInt64(family.rawValue + 1))
                var b = a
                let p = g.pattern(role: role, lens: lens, harmony: h, rhythm: family, using: &a)
                XCTAssertEqual(p, g.pattern(role: role, lens: lens, harmony: h, rhythm: family, using: &b), "\(family)")
                verify(p, lens: lens, harmony: h, role: role)
            }
        }
        XCTAssertEqual(reached, Set(TechnoRhythm.allCases))
    }

    func testEveryPitchFamilyIsSelectableAndReproducible() {
        var reached = Set<TechnoPitch>()
        let lens = [16, 16, 16, 11]
        let h = harmony()
        for role in TechnoRole.allCases {
            var rng = TechnoRandom(seed: 619)
            let available = Set(TechnoPitch.families(role))
            let drawn = Set((0..<500).map { _ in TechnoPitch.choose(role, profile: .acid, using: &rng) })
            XCTAssertEqual(drawn, available, "\(role)")
            reached.formUnion(drawn)
            for family in available {
                let g = TechnoGeneration(profile: .dub)
                var a = TechnoRandom(seed: 1)
                var b = a
                let p = g.pattern(role: role, lens: lens, harmony: h, pitch: family, using: &a)
                XCTAssertEqual(p, g.pattern(role: role, lens: lens, harmony: h, pitch: family, using: &b), "\(family)")
                verify(p, lens: lens, harmony: h, role: role)
            }
        }
        XCTAssertEqual(reached, Set(TechnoPitch.allCases))
    }

    func testGrooveHasStraightBrokenAndOptionalKickOverlap() {
        let lens = [16, 16]
        let h = harmony()
        let kick = [0, 3, 7, 10]
        let g = TechnoGeneration(profile: .broken, context: context(lens, kick: kick))
        var rng = TechnoRandom(seed: 257)
        let straight = g.pattern(role: .kick, lens: [16], harmony: h, rhythm: .straight, using: &rng)
        XCTAssertEqual(straight[0].map(\.step), [0, 4, 8, 12])
        let broken = g.pattern(role: .kick, lens: [16], harmony: h, rhythm: .broken, using: &rng)
        XCTAssertEqual(broken[0].first?.step, 0)
        XCTAssertTrue(broken[0].contains { $0.step % 4 != 0 })
        let offbeat = g.pattern(role: .bass, lens: lens, harmony: h, rhythm: .offbeat, using: &rng)
        XCTAssertFalse(offbeat.flatMap { $0 }.contains { kick.contains($0.step) })
        var seen = 0
        for _ in 0..<100 {
            let p = g.pattern(role: .bass, lens: lens, harmony: h, rhythm: .sustained, using: &rng)
            if p.flatMap({ $0 }).contains(where: { kick.contains($0.step) }) { seen += 1 }
        }
        XCTAssertGreaterThan(seen, 5)
        XCTAssertLessThan(seen, 95)
    }

    func testDottedPhaseAndParallelChordIntervals() {
        var rng = TechnoRandom(seed: 239)
        let plan = TechnoRhythmPlan(family: .dotted, role: .bass, profile: .acid)
        let s = plan.positions(lens: [16, 16], every: 1, context: TechnoContext(), using: &rng)
        // Первичный рисунок не сбрасывается на границе страницы.
        XCTAssertEqual(Set(s.filter { $0 < 16 }.map { $0 % 3 }).count, 1)
        XCTAssertTrue(s.contains { $0 >= 16 && $0 % 3 == s[0] % 3 })
        let h = harmony(Scales.all.count - 1)
        let rows = TechnoPitchPlan.build(role: .keys, family: .parallelPlaning, harmony: h, pageDegrees: [0, 5],
                                         arp: TrackArp(), using: &rng).rows.compactMap(\.first)
        let chords = rows.map { row in row.map { $0 - (row.first ?? 0) } }
        XCTAssertEqual(chords[0], chords[1])
        XCTAssertTrue(TechnoVoicing.allCases.contains { $0.intervals == chords[0] })
    }

    func testMoroderDroneGhostsAndRatchets() {
        let h = harmony()
        let lens = [16, 16, 16, 16]
        let g = TechnoGeneration(profile: .driving, turnaround: true)
        var rng = TechnoRandom(seed: 39)
        let bass = g.pattern(role: .bass, lens: lens, harmony: h, rhythm: .rolling, pitch: .moroder, using: &rng)
        XCTAssertEqual(Set(bass.prefix(2).flatMap { $0 }.map(\.note)), [48, 60])
        let snare = g.pattern(role: .snare, lens: lens, harmony: h, rhythm: .ghostBackbeat, using: &rng)
        XCTAssertTrue(snare[0].contains { $0.vel ?? 0 >= 80 })
        XCTAssertTrue(snare[0].contains { $0.vel ?? 100 <= 60 })
        var rats = Set<Int>()
        var chance = false
        for _ in 0..<80 {
            let hits = g.pattern(role: .hat, lens: lens, harmony: h, rhythm: .gears, using: &rng).flatMap { $0 }
            rats.formUnion(hits.compactMap(\.ratchet))
            chance = chance || hits.contains { $0.chance == 75 }
        }
        XCTAssertEqual(rats, [1, 2, 3])
        XCTAssertTrue(chance)
        var c = context(lens, kick: [])
        c.frames[1].clone[67] = 4
        let clone = TechnoGeneration(profile: .dub, context: c).pattern(role: .pad, lens: lens, harmony: h,
                                                                       single: true, pitch: .clone, using: &rng)
        XCTAssertEqual(clone[0].first?.note, 67)
        XCTAssertEqual(clone[0].first?.len, 32)
    }

    func testSlicesPreserveMarkerNotesFreeCutsAndReproducibility() {
        let h = harmony()
        let lens = [16, 7]
        let pieces = [
            SliceRhythm.Piece(note: 61, len: 1, role: .kick),
            SliceRhythm.Piece(note: 63, len: 2, role: .hat),
            SliceRhythm.Piece(note: 67, len: 2, role: .bass),
            SliceRhythm.Piece(note: 1000, len: 6, role: .pad),
        ]
        let cuts = [1000: SliceRhythm.Cut(a: 0.25, b: 0.5)]
        let g = TechnoGeneration(profile: .driving, turnaround: true)
        var a = TechnoRandom(seed: 617)
        var b = a
        let result = g.slices(pieces, cuts: cuts, lens: lens, harmony: h, avoid: nil, using: &a)
        XCTAssertEqual(result, g.slices(pieces, cuts: cuts, lens: lens, harmony: h, avoid: nil, using: &b))
        XCTAssertTrue(result[0].contains { $0.note == 61 })
        for page in result {
            for e in page {
                XCTAssertTrue(pieces.contains { $0.note == e.note })
                if cuts[e.note] != nil { XCTAssertEqual(page.filter { $0.step == e.step }.count, 1) }
            }
        }
        let free = [SliceRhythm.Piece(note: 1000, len: 2, role: nil)]
        let brk = g.slices(free, cuts: cuts, lens: lens, harmony: h, avoid: nil, using: &a)
        var track = Track(index: 0)
        track.withOpen { $0 = clip(lens: lens) }
        track.writeSlices(brk, pages: 0...1, cuts: cuts, cutNote: 48)
        XCTAssertEqual(track.step(0)?.notes, [48])
        XCTAssertEqual(track.step(0)?.locks["start"], 25)
        XCTAssertEqual(track.step(0)?.locks["end"], 50)
    }

    func testRepeatAvoidsUnchangedMusicalSignature() {
        let h = harmony()
        let g = TechnoGeneration(profile: .hypnotic)
        var a = TechnoRandom(seed: 9)
        var b = a
        let p = g.pattern(role: .lead, lens: [16, 16], harmony: h, using: &a)
        let previous = TechnoGeneration.signature(p)
        let q = g.pattern(role: .lead, lens: [16, 16], harmony: h, avoid: previous, using: &b)
        XCTAssertFalse(TechnoGeneration.repeats(TechnoGeneration.signature(q), previous))
    }

    func testProfilesAndPercussionStatistics() {
        var rng = TechnoRandom(seed: 332)
        var profileCounts: [TechnoProfile: Int] = [:]
        for _ in 0..<20_000 {
            let p = TechnoProfile.choose(using: &rng)
            profileCounts[p, default: 0] += 1
        }
        for p in TechnoProfile.allCases {
            let ratio = Double(profileCounts[p, default: 0]) / 20_000
            XCTAssertEqual(ratio, TechnoProfile.weights[p.rawValue] / 100, accuracy: 0.012)
        }
        for profile in TechnoProfile.allCases {
            let g = TechnoGeneration(profile: profile)
            let notes = (0..<200).map { _ in
                g.pattern(role: .perc, lens: [16], harmony: harmony(), using: &rng)[0].count
            }
            let average = Double(notes.reduce(0, +)) / 200
            let target = profile.percussionDensity
            XCTAssertTrue((Double(target.lowerBound) - 0.5...Double(target.upperBound) + 1).contains(average),
                          "\(profile): \(average)")
        }
        var a = TechnoRandom(seed: 3)
        var b = a
        let pa = TechnoRhythmPlan(family: .paradiddle, role: .perc, profile: .driving, voice: 0, splitParadiddle: true)
        let pb = TechnoRhythmPlan(family: .paradiddle, role: .perc, profile: .driving, voice: 1, splitParadiddle: true)
        let right = pa.positions(lens: [16, 16], every: 1, context: TechnoContext(), using: &a)
        let left = pb.positions(lens: [16, 16], every: 1, context: TechnoContext(), using: &b)
        XCTAssertEqual(Array(right.prefix(4)), [0, 2, 3, 5])
        XCTAssertEqual(Array(left.prefix(4)), [1, 4, 6, 7])
        XCTAssertTrue(Set(right).isDisjoint(with: left))
        XCTAssertEqual(Set(right + left), Set(0..<32))
    }

    func testGeneratedNotesReachMidiOutWithGateAndRelease() {
        var p = Project()
        p.bpm = 120
        p.tracks[0].midi.outDevice = 7
        let h = harmony()
        var rng = TechnoRandom(seed: 319)
        let g = TechnoGeneration(profile: .dub)
        let events = g.pattern(role: .bass, lens: [16], harmony: h, rhythm: .sustained, pitch: .single, using: &rng)
        p.tracks[0].writeSlices(events, pages: 0...0)
        let core = AudioCore()
        core.publish(p)
        core.events.push(.play(true))
        var left = Array(repeating: Float(0), count: 256)
        var right = left
        var midi: [MidiNoteOut] = []
        for _ in 0..<375 {
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    core.render(frames: 256, left: l.baseAddress!, right: r.baseAddress!)
                }
            }
            while let e = core.sampler.midiOut.pop() {
                if e.kind == MidiNoteOut.on { midi.append(e) }
            }
        }
        let expected = events.flatMap { $0 }
        XCTAssertEqual(midi.count, expected.count)
        var plan = MidiOutPlan()
        let route = MidiOutRoute(dest: 7, channel: 0)
        for (actual, event) in zip(midi, expected) {
            XCTAssertEqual(Int(actual.note), event.note)
            XCTAssertEqual(Int(actual.velocity), Int(event.vel ?? 0))
            XCTAssertEqual(actual.frame, Int64(event.step * 6000))
            XCTAssertEqual(actual.length, Int64(event.len == 1 ? 5400 : event.len * 6000))
            let time = Double(actual.frame) / 48000
            XCTAssertEqual(plan.add(actual, time: time, route: route, sampleRate: 48000).count, 1)
            let off = plan.due(now: time + Double(actual.length) / 48000, ahead: 0.000001)
            XCTAssertEqual(off.count, 1)
            XCTAssertEqual(off.first?.word, MidiMessage.ump(status: 0x80, event.note, 0))
        }
        XCTAssertEqual(plan.pending, 0)
    }

    private func clip(lens: [Int]) -> Clip {
        Clip(pages: lens.map { _ in Track.emptyPage() }, length: (lens.count - 1) * 16 + (lens.last ?? 1),
             playFrom: 0, playTo: lens.count - 1)
    }

    func testContextProjectsSlicedKickRatesAndHarmony() {
        var p = Project()
        p.tracks = (0..<3).map(Track.init(index:))
        p.tracks[0].withOpen { $0 = clip(lens: [16, 7]) }
        p.tracks[1].withOpen {
            $0 = clip(lens: [8])
            $0.rate = 1
        }
        p.tracks[2].withOpen { $0 = clip(lens: [4]) }
        p.tracks[1].withStep(7) { $0.on = true; $0.notes = [62, 63] }
        p.tracks[2].withStep(0) { $0.on = true; $0.notes = [55]; $0.setAllLen(4) }
        let sources = [1: TechnoSource(role: .perc, sliceRoles: [62: .kick, 63: .hat]), 2: TechnoSource(role: .bass)]
        let c = p.technoContext(target: 0, pages: 0...1, sources: sources)
        XCTAssertEqual(c.frames.indices.filter { c.frames[$0].has(.kick) }, stride(from: 3, to: 23, by: 4).map { $0 })
        XCTAssertEqual(c.degree(at: 0, length: 16, scale: 1, root: 0), 5)
        XCTAssertFalse(c.frames.contains { !$0.harmony.isEmpty && $0.harmony[2] != nil })
    }

    func testEnsembleSwingExcludedTracksUndoCodingAndArrange() throws {
        var p = Project()
        p.tracks = (0..<7).map(Track.init(index:))
        for i in p.tracks.indices {
            p.tracks[i].withOpen { $0 = clip(lens: [16, 16, 16, 16]) }
            p.tracks[i].params["swing"] = 59
        }
        p.tracks[6].withStep(0) { $0.on = true; $0.notes = [48] }
        let original = p
        let sources: [Int: TechnoSource] = [
            0: .init(role: .kick), 1: .init(role: .bass), 2: .init(role: .keys),
            3: .init(role: .lead), 4: .init(role: .arp), 5: .init(role: .pad), 6: .init(role: .perc),
        ]
        let jobs: [(Int, ClosedRange<Int>, EnsembleJob)] = [
            (5, 0...3, .part(role: .pad, octave: 3, root: 0, single: true)),
            (4, 0...3, .part(role: .arp, octave: 3, root: 0, single: true)),
            (3, 0...3, .part(role: .lead, octave: 3, root: 0, single: true)),
            (2, 0...3, .part(role: .keys, octave: 3, root: 0, single: false)),
            (1, 0...3, .part(role: .bass, octave: 2, root: 0, single: true)),
            (0, 0...3, .drums(note: 48, role: .kick)),
        ]
        var rng = TechnoRandom(seed: 47)
        var previous: [Int: [Int]] = [:]
        let degrees = p.writeTechnoEnsemble(jobs, sources: sources, octaves: Array(repeating: 3, count: 7),
                                           autoSwing: true, results: &previous, using: &rng)
        XCTAssertFalse(degrees.isEmpty)
        XCTAssertEqual(p.tracks[6], original.tracks[6])
        XCTAssertEqual(Set(p.tracks.prefix(4).compactMap { $0.params["swing"] }).count, 1)
        XCTAssertEqual(p.tracks[4].params["swing"], 59)
        XCTAssertEqual(p.tracks[5].params["swing"], 59)
        XCTAssertEqual(previous.count, 6)
        for t in p.tracks.prefix(6) { XCTAssertTrue(t.pages.flatMap { $0 }.contains { $0.on }) }
        var history = History<Project>()
        history.record(before: original, after: p)
        XCTAssertEqual(history.undo(p), original)
        XCTAssertEqual(history.redo(original), p)
        let read = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(read.tracks.map(\.clips), p.tracks.map(\.clips))

        var arrange = original
        arrange.tracks[3].blocks = [ArrBlock(clip: 0, start: 16, length: 64, pattern: clip(lens: [16, 16, 16, 16]))]
        arrange.tracks[3].editBlock = 0
        arrange.tracks[0].blocks = [ArrBlock(clip: 0, start: 16, length: 64, offset: 1, pattern: clip(lens: [16]))]
        arrange.tracks[0].editBlock = 0
        arrange.tracks[0].withStep(1) { $0.on = true; $0.notes = [48] }
        let c = arrange.technoContext(target: 3, pages: 0...3, sources: sources)
        XCTAssertTrue(c.frame(0).has(.kick))
        previous.removeAll()
        arrange.writeTechnoEnsemble(jobs.filter { $0.0 == 3 }, sources: sources,
                                    octaves: Array(repeating: 3, count: 7), autoSwing: false,
                                    results: &previous, using: &rng)
        XCTAssertEqual(arrange.tracks[3].clips, original.tracks[3].clips)
        XCTAssertEqual(arrange.tracks[3].params["swing"], 59)
        XCTAssertTrue(arrange.tracks[3].blocks[0].pattern?.pages.flatMap { $0 }.contains { $0.on } ?? false)
    }
}
