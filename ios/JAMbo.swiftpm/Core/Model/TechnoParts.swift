import Foundation

// Базовые ячейки, гармония Techno и совместимый вызов отдельного PAD.

extension MelodyRhythm {
    /// Рисунок дорожки стиля style (вариант — по bpm) — Techno.
    public static func isTechno(style: Int, bpm: Double) -> Bool {
        return DrumRhythm.groove(style, bpm: bpm) == .techno
    }

    /// Прогрессия Techno: 70 % — [1], 30 % — [1, 7] или [1, 6].
    public static func technoProgression(using g: inout Rng) -> [Int] {
        if Double.random(in: 0..<1, using: &g) < 0.7 { return [1] }
        let second: Int = Bool.random(using: &g) ? 7 : 6
        return [1, second]
    }

    /// Прогрессия годится для Techno: одна гармония на тонике или 1 → 7/6.
    public static func isTechnoProgression(_ d: [Int]) -> Bool {
        if d == [1] { return true }
        return d.count == 2 && d[0] == 1 && (d[1] == 6 || d[1] == 7)
    }

    /// Номер аккорда на играющей странице pi из pages: аккорды — целыми страницами (при двух — смена посередине,
    /// при нечётном числе страниц первый аккорд на странице дольше); одна страница — один аккорд.
    static func technoChord(page pi: Int, pages: Int, chords: Int) -> Int {
        if chords < 2 || pages < 2 { return 0 }
        return Swift.min(chords - 1, pi * chords / pages)
    }

    /// Шаги бочки по умолчанию: 1, 5, 9, 13.
    public static let defaultKick: Set<Int> = [0, 4, 8, 12]

    /// Таблица строкой (ради объёма сборки): ряды через пробел, в ряду — числа 0…15 шестнадцатеричными цифрами.
    static func hexRows(_ s: String) -> [[Int]] {
        return s.split(separator: " ").map { w in w.map { Int(String($0), radix: 16) ?? 0 } }
    }

    /// Офбит: шаги 3, 7, 11, 15.
    static func isOffbeat(_ s: Int) -> Bool { return s % 4 == 2 }

    // MARK: — BASS

    /// Ячейки ритма баса (шаги 0…15; A…H) и их веса; офбиты — в каждой.
    static let technoBassCells: [[Int]] = hexRows("26ae 236abe 1235679abdef 2367abef 256ade 267aef 12569ade 2356abde")
    static let technoBassWeights: [Double] = [5, 15, 20, 20, 5, 10, 10, 15]

    // MARK: — PAD

    /// Прежние ряды ступеней для PAD, KEYS и ARP. Интервалы в полутонах зависят от выбранной гаммы.
    /// Индекс ряда общий на прогрессию.
    package static let technoKinds: [[Int]] = hexRows("0246 02468 046")

    /// Прогрессии пэда Techno (ступени на страницы 1…4): своя у PAD, первая — тоника; гармония баса и лида — общая.
    static let padProgressions: [[Int]] = hexRows("1767 1671 1776 1617 1716 1667")

    /// Прогрессия пэда на pages страниц: аккорд на страницу (первые pages ступеней одной из прогрессий).
    public static func padProgression(pages: Int, using g: inout Rng) -> [Int] {
        let p: [Int] = padProgressions.randomElement(using: &g) ?? padProgressions[0]
        var out: [Int] = []
        for i in 0..<Swift.max(1, pages) { out.append(p[i % p.count]) }
        return out
    }

    /// Вызов PAD без контекста проекта использует прежние таблицы прогрессий.
    static func technoPad(lens: [Int], kind: Int, scale: Int, root: Int, octave: Int,
                          single: Bool = false, using g: inout Rng) -> [[SliceRhythm.Event]] {
        let pages = lens.filter { $0 > 0 }.count
        let span = pages >= 2 && Bool.random(using: &g) ? 2 : 1
        let progress = padProgression(pages: (pages + span - 1) / span, using: &g)
        let degrees = (0..<pages).map { progress[$0 / span] }
        let harmony = TechnoHarmony(scale: scale, root: root, octave: octave, degrees: degrees, kind: kind)
        let generation = TechnoGeneration(profile: .hypnotic)
        var rng = TechnoRandom(seed: g.next())
        return generation.pattern(role: .pad, lens: lens, harmony: harmony, single: single, pitch: .slow, using: &rng)
    }

}

extension Project {
    /// Шаги бочки страниц range (для баса и лида Techno): первая дорожка KICK (движок или сэмпл по имени) с тригами
    /// в открытом клипе; странице range соответствует её страница, играющая одновременно (по кругу длины клипа
    /// бочки). Страница бочки без тригов или бочки нет — шаги стиля партий style (MelodyRhythm.styleKick; nil —
    /// Techno: 1, 5, 9, 13).
    public func kickGrid(pages range: ClosedRange<Int>, style ps: Int? = nil) -> [Set<Int>] {
        let fallback: Set<Int> = ps.map { MelodyRhythm.styleKick($0) } ?? MelodyRhythm.defaultKick
        let fs: [String: String] = files
        let kt: Track? = tracks.first { t in
            t.drumRoleBy(name: fs[t.sample]) == .kick && t.pages.contains { pg in pg.contains { $0.on } }
        }
        let per: Int = Params.stepsPerPage
        var out: [Set<Int>] = []
        for i in 0..<range.count {
            guard let t = kt else {
                out.append(fallback)
                continue
            }
            let kp: Int = Swift.max(1, Swift.min(t.pages.count, (t.length + per - 1) / per))
            let page: Int = (range.lowerBound + i) % kp
            var steps: Set<Int> = []
            for (s, st) in t.pages[page].enumerated() where st.on && page * per + s < t.length { steps.insert(s) }
            out.append(steps.isEmpty ? fallback : steps)
        }
        return out
    }
}
