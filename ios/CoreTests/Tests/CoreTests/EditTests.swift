import XCTest
@testable import Core

final class EditTests: XCTestCase {
    func testHistoryUndoRedoAndGesture() {
        var h = History<Int>()
        var v = 1
        h.record(before: v, after: 2); v = 2
        h.record(before: v, after: 2) // без изменений — нет записи
        h.beginGesture(v)
        h.record(before: v, after: 3); v = 3 // внутри жеста — не пишется
        v = 5
        h.endGesture(v) // весь жест — одна запись (2 → 5)
        XCTAssertEqual(h.undo(v), 2); v = 2
        XCTAssertEqual(h.undo(v), 1); v = 1
        XCTAssertNil(h.undo(v))
        XCTAssertEqual(h.redo(v), 2); v = 2
        h.record(before: v, after: 9); v = 9 // новое действие очищает REDO
        XCTAssertFalse(h.canRedo)
    }

    func testHistoryPlaces() {
        var h = History<Int>()
        h.record(before: 1, after: 2, place: "bass")
        h.beginGesture(2)
        h.endGesture(3, place: "hat")
        XCTAssertEqual(h.undo(3), 2)
        XCTAssertEqual(h.lastPlace as? String, "hat")
        XCTAssertEqual(h.undo(2), 1)
        XCTAssertEqual(h.lastPlace as? String, "bass")
        XCTAssertEqual(h.redo(1), 2)
        XCTAssertEqual(h.lastPlace as? String, "bass")
        XCTAssertEqual(h.redo(2), 3)
        XCTAssertEqual(h.lastPlace as? String, "hat")
        XCTAssertEqual(h.undo(3), 2)
        XCTAssertEqual(h.lastPlace as? String, "hat")
    }

    func testHistoryLimit() {
        var h = History<Int>()
        for i in 0..<300 { h.record(before: i, after: i + 1) }
        var v = 300
        var n = 0
        while let p = h.undo(v) { v = p; n += 1 }
        XCTAssertEqual(n, 200)
        XCTAssertEqual(v, 100)
    }

    private func trackWith(pages: Int) -> Track {
        var t = Track(index: 0)
        for _ in 1..<pages { t.addPage() }
        return t
    }

    func testAddPageGrowsFullLengthAndPlayRange() {
        var t = Track(index: 0)
        t.addPage()
        XCTAssertEqual(t.pages.count, 2)
        XCTAssertEqual(t.length, 32, "при полной длине длина растёт")
        XCTAssertEqual(t.playTo, 1, "играли все — играют все")
        // Короткая секвенция (20 шагов = 16 + 4): «+» — 16 шагов сразу за последним: 36 = 16 + 16 + 4.
        t.length = 20
        t.setPlayPages(0, 0)
        t.addPage()
        XCTAssertEqual(t.length, 36)
        XCTAssertEqual(t.pages.count, 3)
        XCTAssertEqual(t.playTo, 0)
        for _ in 0..<10 { t.addPage() }
        XCTAssertEqual(t.pages.count, Params.maxPages)
    }

    /// Одна сплошная секвенция (решение пользователя): 7 шагов — DUPLICATE 14 (одна страница), «+» 23 (16 + 7).
    func testShortSequenceGrowsContiguously() {
        var t = Track(index: 0)
        t.length = 7
        t.pages[0][2].on = true
        t.pages[0][10].on = true // скрытый шаг за длиной
        var d = t
        XCTAssertTrue(d.duplicatePages(0))
        XCTAssertEqual(d.pages.count, 1)
        XCTAssertEqual(d.length, 14)
        XCTAssertTrue(d.pages[0][9].on, "копия шага 3 — шаг 10")
        XCTAssertFalse(d.pages[0][10].on)
        XCTAssertEqual(d.playLen(from: 0, to: 0), 14)
        var a = t
        a.addPage()
        XCTAssertEqual(a.pages.count, 2)
        XCTAssertEqual(a.length, 23)
        XCTAssertEqual(a.pageLen(0), 16)
        XCTAssertEqual(a.pageLen(1), 7)
        XCTAssertFalse(a.pages[0][10].on, "новые шаги пустые")
        XCTAssertEqual(a.playTo, 1, "играли все — играют все")
        XCTAssertEqual(a.playLen(from: 0, to: 1), 23)
        // 12 шагов: DUPLICATE — 24 (16 + 8).
        var b = Track(index: 0)
        b.length = 12
        XCTAssertTrue(b.duplicatePages(0))
        XCTAssertEqual(b.length, 24)
        XCTAssertEqual(b.pages.count, 2)
        // Полная страница — как прежде: копия страницей.
        var f = Track(index: 0)
        XCTAssertTrue(f.duplicatePages(0))
        XCTAssertEqual(f.length, 32)
    }

    func testDuplicatePasteDelete() {
        var t = trackWith(pages: 2)
        t.pages[0][3].on = true
        t.setPlayPages(0, 0)
        XCTAssertTrue(t.duplicatePages(0))
        XCTAssertEqual(t.pages.count, 3)
        XCTAssertTrue(t.pages[1][3].on, "копия сразу за страницей")
        let clip = t.copyPages(0)
        t.pastePages(2, clip)
        XCTAssertTrue(t.pages[2][3].on)
        t.setPlayPages(1, 2)
        XCTAssertTrue(t.deletePages(2), "удаляется весь играющий диапазон 1…2")
        XCTAssertEqual(t.pages.count, 1)
        XCTAssertEqual(t.playFrom, 0)
        XCTAssertFalse(t.deletePages(0), "одна страница остаётся")
    }

    /// DELETE в меню страницы — только эта страница, и в белой обводке: играющий диапазон сужается.
    func testDeleteSinglePageInsideRange() {
        var t = trackWith(pages: 4)
        for p in 0..<4 { t.pages[p][0].on = true; t.pages[p][0].notes = [60 + p] }
        t.setPlayPages(0, 3)
        XCTAssertTrue(t.deletePages(1, single: true))
        XCTAssertEqual(t.pages.count, 3)
        XCTAssertEqual(t.pages.map { $0[0].notes }, [[60], [62], [63]])
        XCTAssertEqual(t.playFrom, 0)
        XCTAssertEqual(t.playTo, 2)
        t.setPlayPages(1, 2)
        XCTAssertTrue(t.deletePages(0, single: true), "страница перед диапазоном")
        XCTAssertEqual(t.playFrom, 0)
        XCTAssertEqual(t.playTo, 1)
        XCTAssertTrue(t.deletePages(1, single: true))
        XCTAssertFalse(t.deletePages(0, single: true), "одна страница остаётся")
        XCTAssertEqual(t.pages.count, 1)
    }

    func testDeleteFromPreviewUsesTheVisibleRange() {
        var t = trackWith(pages: 5)
        for p in 0..<5 { t.pages[p][0].on = true; t.pages[p][0].notes = [60 + p] }
        t.setPlayPages(1, 3)
        t.deletePreviewPages(4)
        XCTAssertEqual(t.pages.map { $0[0].notes }, [[60], [61], [62], [63]])
        XCTAssertEqual(t.playFrom...t.playTo, 1...3)
        t.deletePreviewPages(2)
        XCTAssertEqual(t.pages.map { $0[0].notes }, [[60]])
        XCTAssertEqual(t.playFrom...t.playTo, 0...0)
        t.deletePreviewPages(0)
        XCTAssertEqual(t.pages, [Track.emptyPage()])
        XCTAssertEqual(t.length, Params.stepsPerPage)
    }

    func testNudgeAcrossPagesAndOctave() {
        var t = trackWith(pages: 2)
        t.pages[0][15].on = true
        t.pages[0][15].notes = [60]
        t.setPlayPages(0, 1)
        t.nudgePages(0, .right)
        XCTAssertTrue(t.pages[1][0].on, "через границу страниц")
        t.nudgePages(1, .left)
        XCTAssertTrue(t.pages[0][15].on)
        XCTAssertTrue(t.nudgePages(0, .up))
        XCTAssertEqual(t.pages[0][15].notes, [72])
        t.pages[0][15].notes = [120]
        XCTAssertFalse(t.nudgePages(0, .up), "за 127 — без сдвига")
        XCTAssertEqual(t.pages[0][15].notes, [120])
    }

    /// SHIFT + ▲ ▼: ноты на одну ноту гаммы (C major: E → F, B → C; не из гаммы — к ближайшей в ту же сторону).
    func testTransposeByScaleStep() {
        var t = trackWith(pages: 1)
        t.pages[0][0].on = true
        t.pages[0][0].notes = [64, 71]
        XCTAssertTrue(t.transposePages(0, by: 1, scale: 0, root: 0))
        XCTAssertEqual(t.pages[0][0].notes, [65, 72])
        XCTAssertTrue(t.transposePages(0, by: -1, scale: 0, root: 0))
        XCTAssertEqual(t.pages[0][0].notes, [64, 71])
        t.pages[0][0].notes = [61]
        XCTAssertTrue(t.transposePages(0, by: 1, scale: 0, root: 0), "C# не из гаммы — вверх к D")
        XCTAssertEqual(t.pages[0][0].notes, [62])
        t.pages[0][0].notes = [127]
        XCTAssertFalse(t.transposePages(0, by: 1, scale: 0, root: 0), "за 127 — без сдвига")
        XCTAssertEqual(t.pages[0][0].notes, [127])
    }

    func testTransposeHeldStepsKeepsNoteDataAndScope() {
        var t = trackWith(pages: 2)
        var chord = Step()
        chord.on = true
        chord.notes = [64, 71]
        chord.len = 5
        chord.lens = [2, 5]
        chord.vels = [80, 102]
        chord.locks = ["pitch": -1, "level": 102]
        chord.sound = "chord.wav"
        chord.soundLocks = ["level"]
        t.withStep(0) { $0 = chord }
        t.withStep(16) { $0 = chord }
        t.withStep(17) { $0.notes = [111] }
        let original = t
        XCTAssertTrue(t.transposeSteps([16, 17], direction: 1, scale: nil, root: 0))
        var expected = chord
        expected.notes = [76, 83]
        XCTAssertEqual(t.step(16), expected)
        XCTAssertEqual(t.step(17), original.step(17))
        XCTAssertEqual(t.step(0), original.step(0))
        XCTAssertTrue(t.transposeSteps([16], direction: 1, scale: 0, root: 0))
        expected.notes = [77, 84]
        XCTAssertEqual(t.step(16), expected)
        XCTAssertTrue(t.transposeSteps([16], direction: -1, scale: 0, root: 0))
        XCTAssertTrue(t.transposeSteps([16], direction: -1, scale: nil, root: 0))
        XCTAssertEqual(t, original)

        t.withStep(0) { $0.notes = [60, 122] }
        let atLimit = t
        XCTAssertFalse(t.transposeSteps([0, 16], direction: 1, scale: nil, root: 0))
        XCTAssertEqual(t, atLimit)
        t.withStep(0) { $0.notes = [60, 61] }
        let conflicting = t
        XCTAssertFalse(t.transposeSteps([0], direction: 1, scale: 0, root: 0))
        XCTAssertEqual(t, conflicting)
    }

    func testLocksAndToggle() {
        var t = Track(index: 0)
        t.toggleStep(2, notes: [36])
        XCTAssertEqual(t.pages[0][2].notes, [36])
        t.setLock(2, "filter", 40)
        t.setLock(5, "pan", 10) // p-lock на пустом шаге
        XCTAssertTrue(Track.hasManualLocks(t.pages[0][5]))
        XCTAssertEqual(t.value("filter", step: t.pages[0][2]), 40)
        t.clearLock(2, "filter")
        XCTAssertEqual(t.value("filter", step: t.pages[0][2]), 100, "LP открыт — по умолчанию")
        t.setLock(2, "pan", 5)
        t.clearAllLocks()
        XCTAssertTrue(t.pages[0][2].locks.isEmpty && t.pages[0][5].locks.isEmpty)
        t.setLock(2, "pan", 5)
        t.toggleStep(2, notes: [36])
        XCTAssertEqual(t.pages[0][2], Step(), "снятый триг забывает p-lock")
    }

    func testTailAndParamScales() {
        var t = trackWith(pages: 2)
        t.pages[0][14].on = true
        t.pages[0][14].len = 4
        XCTAssertTrue(t.isTail(16), "хвост через границу страниц")
        XCTAssertFalse(t.isTail(18))
        let decay = Params.byId["decay"]!
        XCTAssertEqual(decay.fromNorm(decay.toNorm(500)), 500, accuracy: 1e-9)
        XCTAssertEqual(decay.fromNorm(0.5), 500, accuracy: 1e-9, "кубическая шкала: середина — 500 ms")
        let ratchet = Params.byId["ratchet"]!
        XCTAssertEqual(ratchet.fromNorm(0.4), 1)
        XCTAssertEqual(ratchet.format(3), "4")
        XCTAssertEqual(Params.byId["filter"]!.format(100), "LP OFF")
        XCTAssertEqual(Params.byId["filter"]!.format(0), "LP 20.0")
        XCTAssertEqual(Params.filterDef(FilterType.hp).format(0), "HP OFF")
        XCTAssertEqual(Params.filterDef(FilterType.bp).format(50), "BP 632")
        XCTAssertEqual(Params.filterDef(FilterType.ladder).format(100), "LAD 20.0k")
        XCTAssertEqual(Params.byId["pan"]!.format(-10), "L10")
        XCTAssertEqual(Params.trackGrid[0].id, "pitch")
        XCTAssertEqual(Params.trackGrid[4].id, "attack", "сетка — ряд за рядом")
        // S12: Velocity (прежний level) — 4.2, Chance — 4.4 (8.11), Swing не на сетке; 1.4 у сэмпла — RATE.
        XCTAssertEqual(Params.trackGrid[3].id, "rate", "1.4 у сэмпла — RATE")
        XCTAssertEqual(Params.trackGrid[13].id, "level")
        XCTAssertEqual(Params.trackGrid[13].label, "Velocity")
        XCTAssertEqual(Params.trackGrid[13].format(127), "100%")
        XCTAssertFalse(Params.trackGrid.contains { $0.id == "swing" })
        XCTAssertNil(Params.byId[""])
        XCTAssertEqual(Params.defaults()["swing"], 50)
        XCTAssertNil(Params.defaults()[""])
        XCTAssertFalse(ModTarget.ids.contains("swing"))
    }
}

/// MORPH: изменения ручек и назначений запоминаются при первом изменении и возвращаются целиком.
final class MorphTests: XCTestCase {
    func testMorphRestoresParamsAndAssigns() {
        var t = Track(index: 0)
        t.assigns["pan"] = ModAssign(lfo: 1, amount: 0.5)
        t.morphParam("filter")
        t.params["filter"] = 40
        t.morphParam("filter")
        t.params["filter"] = 20
        t.morphAssign("pan")
        t.assigns["pan"] = ModAssign(lfo: 2, amount: -1)
        t.morphAssign("level")
        t.assigns["level"] = ModAssign(lfo: 4, amount: 0.3)
        XCTAssertTrue(t.morphEdited)
        t.undoMorph()
        XCTAssertEqual(t.params["filter"], 100)
        XCTAssertEqual(t.assigns["pan"], ModAssign(lfo: 1, amount: 0.5))
        XCTAssertNil(t.assigns["level"])
        XCTAssertFalse(t.morphEdited)
        XCTAssertTrue(t.morphOrig.isEmpty)
    }
}
