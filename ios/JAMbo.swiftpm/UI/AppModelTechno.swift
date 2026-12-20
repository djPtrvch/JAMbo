import Core
import Foundation

extension AppModel {
    private func technoSources() -> [Int: TechnoSource] {
        let p = project
        var sources: [Int: TechnoSource] = [:]
        for (i, t) in p.tracks.enumerated() where !t.sample.isEmpty {
            if let drum = drumRoleOf(t) {
                sources[i] = TechnoSource(role: TechnoRole(drum))
            } else if t.hasCuts {
                let marks = t.sliceMarks(t.sample)
                let notes = Slices.notes(marks, map: settings.sliceMap, scale: p.scale, root: p.root, octave: octaveOf(i))
                var source = TechnoSource(role: .perc)
                let noted = marks.contains { !$0.isFree }
                for (j, mark) in marks.enumerated() where noted != mark.isFree {
                    guard let slice = SliceRhythm.role(mark.role) else { continue }
                    let role = TechnoRole(slice)
                    if mark.isFree {
                        source.cuts[Int((mark.at * 100_000).rounded())] = role
                        let start = (t.params["start"] ?? 0) / 100
                        if abs(start - mark.at) < 0.000001 { source.defaultCutRole = role }
                    } else {
                        source.sliceRoles[notes[j]] = role
                    }
                }
                if !source.cuts.isEmpty || !source.sliceRoles.isEmpty { sources[i] = source }
            } else {
                let chord = i < chordMode.count && chordMode[i]
                let auto = MelodyRhythm.role(sample: t.sample, name: p.files[t.sample] ?? "", octave: octaveOf(i),
                                              chord: chord, arp: t.arp.mode)
                let role = MelodyRhythm.role(auto, part: partTypeOf(i), chord: chord)
                sources[i] = TechnoSource(role: TechnoRole(role))
            }
        }
        return sources
    }

    func writeTechno(_ job: EnsembleJob, pages: ClosedRange<Int>) {
        let i = selectedTrack
        let sources = technoSources()
        let context = project.technoContext(target: i, pages: pages, sources: sources)
        var system = SystemRandomNumberGenerator()
        var rng = TechnoRandom(seed: system.next())
        let profile = TechnoProfile.choose(context, using: &rng)
        let generation = TechnoGeneration(profile: profile, context: context, turnaround: rng.chance(0.35),
                                           percussionVoice: i)
        let slow: Bool
        if case .part = job { slow = true } else { slow = false }
        let degrees = profile.progression(slow: slow, using: &rng)
        let kind = Int.random(in: 0..<MelodyRhythm.technoKinds.count, using: &rng)
        let swing = settings.randomSwing ? Double(Int.random(in: profile.swing, using: &rng)) : nil
        let oct = octave
        let ids = Set(project.tracks.map { $0.id })
        var results = lastTechno.filter { ids.contains($0.key) }
        edit { p in
            p.writeTechnoJob(job, track: i, pages: pages, degrees: degrees,
                                kind: kind, octave: oct, generation: generation, shared: false,
                                swing: swing, results: &results, using: &rng)
        }
        lastTechno = results
        if let degree = context.degree(at: 0, length: 16, scale: project.scale, root: project.root) {
            lastRandomProgression = [degree]
        } else {
            lastRandomProgression = degrees
        }
    }

    func writeTechnoEnsemble(_ jobs: [(Int, ClosedRange<Int>, EnsembleJob)]) {
        let sources = technoSources()
        let octaves = project.tracks.indices.map { octaveOf($0) }
        let autoSwing = settings.randomSwing
        let ids = Set(project.tracks.map { $0.id })
        var results = lastTechno.filter { ids.contains($0.key) }
        var degrees: [Int] = []
        var system = SystemRandomNumberGenerator()
        var rng = TechnoRandom(seed: system.next())
        edit { p in
            degrees = p.writeTechnoEnsemble(jobs, sources: sources, octaves: octaves, autoSwing: autoSwing,
                                           results: &results, using: &rng)
        }
        lastTechno = results
        lastRandomProgression = degrees
    }
}
