import XCTest
@testable import Core

/// Гипнотический LEAD (Techno): ячейка-полиметрия или евклид на 16, 1–3 высоты, короткие ноты.
final class HypnoticLeadTests: XCTestCase {
    func testEuclid() {
        XCTAssertEqual(MelodyRhythm.euclidCell(3, 8, rot: 0).map { $0 ? 1 : 0 }.reduce(0, +), 3)
        XCTAssertEqual(MelodyRhythm.euclidCell(5, 16, rot: 3).filter { $0 }.count, 5)
        XCTAssertTrue(MelodyRhythm.euclidCell(2, 5, rot: 0)[0])
    }

    func testTechnoLeadIsHypnotic() {
        var g = SystemRandomNumberGenerator()
        let scale: Int = 1, root: Int = 9, oct: Int = 3
        let steps: [Int] = Scales.all[scale].steps
        for _ in 0..<200 {
            let pat = MelodyRhythm.hypnoticLead(lens: [16, 16, 16, 16], degrees: [1, 1, 1, 1],
                                        scale: scale, root: root, octave: oct, using: &g)
            XCTAssertEqual(pat.count, 4)
            var notes = Set<Int>()
            for page in pat {
                for (i, e) in page.enumerated() {
                    XCTAssertTrue(steps.contains(((e.note - root) % 12 + 12) % 12), "нота в гамме")
                    XCTAssertTrue((1...4).contains(e.len), "короткие ноты")
                    if i + 1 < page.count {
                        XCTAssertLessThanOrEqual(e.step + e.len, page[i + 1].step, "ноты не накладываются")
                    }
                    notes.insert(e.note)
                }
            }
            // Базовая фигура из 1–3 высот, в середине фразы допускается локальная мутация.
            XCTAssertFalse(notes.isEmpty)
            XCTAssertLessThanOrEqual(Set(pat.prefix(2).flatMap { $0 }.map { $0.note }).count, 3)
            let flat: [Int] = (0..<3).flatMap { p in pat[p].map { p * 16 + $0.step } }
            XCTAssertGreaterThanOrEqual(flat.count, 6)
        }
    }

    /// Нота сэмпла (8.11): корневая со сдвигом может быть отрицательной — партии остаются в гамме от неё.
    func testShiftedRootInScale() {
        var g = SystemRandomNumberGenerator()
        let scale: Int = 1
        let steps: [Int] = Scales.all[scale].steps
        for root in [-6, -1, 3, 16] {
            for st in 0..<DrumRhythm.styles.count {
                let ps: Int = MelodyRhythm.partStyle(st, bpm: 125) ?? 0
                let lead = MelodyRhythm.stylePart(.lead, style: ps, lens: [16, 16], degrees: [1, 6], kind: 1, scale: scale,
                                                  root: root, octave: 3, kicks: nil, using: &g)
                let bass = MelodyRhythm.stylePart(.bass, style: ps, lens: [16, 16], degrees: [1, 6], kind: 1, scale: scale,
                                                  root: root, octave: 1, kicks: nil, using: &g)
                for e in (lead + bass).flatMap({ $0 }) {
                    XCTAssertTrue(steps.contains(((e.note - root) % 12 + 12) % 12), "в гамме от сдвинутой корневой")
                    XCTAssertTrue((0...127).contains(e.note))
                }
            }
        }
    }

    func testPartTypes() {
        typealias M = MelodyRhythm
        XCTAssertEqual(M.partIndex(.bass), 0)
        XCTAssertEqual(M.partIndex(.keys), 1, "клавишные — LEAD")
        XCTAssertEqual(M.partIndex(.lead), 1)
        XCTAssertEqual(M.partIndex(.pad), 2)
        XCTAssertNil(M.partIndex(.arp))
        XCTAssertEqual(M.role(.lead, part: -1, chord: false), .lead, "сам")
        XCTAssertEqual(M.role(.lead, part: 0, chord: false), .bass)
        XCTAssertEqual(M.role(.bass, part: 2, chord: false), .pad)
        XCTAssertEqual(M.role(.pad, part: 1, chord: true), .keys, "LEAD в режиме CHORD — аккорды")
        XCTAssertEqual(M.role(.arp, part: 0, chord: false), .arp)
        XCTAssertEqual(M.role(sample: "k1", name: "Dark Texture FX.wav", octave: 4, chord: false, arp: false), .pad)
        XCTAssertEqual(M.role(sample: "k2", name: "Noise Riser.wav", octave: 4, chord: false, arp: false), .pad)
        XCTAssertEqual(M.role(sample: "k3", name: "Acid Lead.wav", octave: 1, chord: false, arp: false), .lead)
    }
}
