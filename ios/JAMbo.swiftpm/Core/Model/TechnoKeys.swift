import Foundation

// KEYS и ARP в стиле Techno (docs/ai/sequencer.md, «Случайная партия Techno», «Случайное арпеджио»): ячейки стабов,
// голоса KEYS, тесное расположение, запись на дорожку; ноты строит общий генератор (TechnoRun.swift).

extension MelodyRhythm {
    /// Ячейки стабов KEYS (шаги 0…15; S1…S7) и их веса.
    static let technoKeysCells: [[Int]] = hexRows("2a 3a 26ae 25ad 36be 26b 6e")
    static let technoKeysWeights: [Double] = [20, 15, 15, 15, 15, 10, 10]

    /// Прежние ряды голосов KEYS в ступенях от корня. Каждый ряд сопоставлен с индексом technoKinds.
    static let technoKeysVoices: [[Int]] = hexRows("246 468 467")

    /// Тесное расположение голосов offs аккорда на ступени r в октаве клавиатуры (ступени от корня клавиатуры);
    /// prevTop — верхний голос прежнего аккорда: обращение и октава — так, чтобы верх сдвинулся меньше всего.
    static func closeVoicing(_ r: Int, _ offs: [Int], n: Int, prevTop: Int?) -> [Int] {
        let folded: [Int] = offs.map { Scales.wrap(r + $0, n) }.sorted()
        guard let t = prevTop else { return folded }
        var best: [Int] = folded
        var bestD: Int = Int.max
        for shift in [0, -1, 1] {
            for inv in 0..<folded.count {
                var v: [Int] = []
                for (i, x) in folded.enumerated() { v.append(x + (i < inv ? n : 0) + shift * n) }
                let d: Int = Swift.abs((v.max() ?? 0) - t)
                if d < bestD {
                    bestD = d
                    best = v.sorted()
                }
            }
        }
        return best
    }

    /// Нота ступени d от корня клавиатуры; выше 127 — на октаву ниже.
    static func technoNote(_ d: Int, scale: Int, root: Int, octave oct: Int) -> Int {
        var note: Int = Scales.note(scale: scale, root: root, octave: oct, degree: d)
        while note > 127 { note -= 12 }
        return Swift.max(0, note)
    }
}

extension Track {
    /// Случайная партия роли role на страницы range (прежние шаги этих страниц стираются). style — стиль партий
    /// nil — Techno, остальные стили используют stylePart. Настройки ARP дорожки сохраняются.
    /// single — PAD без CHORD, kicks — шаги бочки на выбранных страницах.
    public mutating func writePart(_ role: MelodyRhythm.Role, style ps: Int? = nil, pages range: ClosedRange<Int>,
                                   degrees: [Int], kind: Int, scale: Int, root: Int, octave: Int, kicks: [Set<Int>]?,
                                   single: Bool = false, using g: inout Rng) {
        let t: Track = self
        let lens: [Int] = range.map { t.pageLen($0, from: range.lowerBound) }
        if let st = ps {
            writeSlices(MelodyRhythm.stylePart(role, style: st, lens: lens, degrees: degrees, kind: kind, scale: scale,
                                               root: root, octave: octave, kicks: kicks, single: single, arp: arp,
                                               using: &g), pages: range)
            return
        }
        let context = TechnoContext(kicks: kicks)
        var rng = TechnoRandom(seed: g.next())
        let generation = TechnoGeneration(profile: TechnoProfile.choose(context, using: &rng), context: context)
        let harmony = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: kind)
        writeTechnoPart(TechnoRole(role), pages: range, harmony: harmony, single: single,
                        generation: generation, avoid: nil, using: &rng)
    }
}
