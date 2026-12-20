import XCTest
@testable import Core

/// CUT в редакторе сэмпла: вырезание с кроссфейдом на стыке, сдвиг маркеров нарезки и меток WARP.
final class SampleCutTests: XCTestCase {
    private func ramp(_ n: Int, stereo: Bool) -> SampleData {
        let s = SampleData(frames: n, stereo: stereo)
        for i in 0..<n {
            s.left[i] = Float(i)
            if stereo { s.right[i] = -Float(i) }
        }
        return s
    }

    func testCutJoinsWithFade() {
        let s = ramp(10000, stereo: true)
        let out = SampleEdit.cut(s, 0.2, 0.5)
        XCTAssertEqual(out.frames, 7000)
        XCTAssertEqual(out.channels, 2)
        XCTAssertEqual(out.left[1999], 1999, "до стыка — как было")
        let f = SampleEdit.cutFade
        XCTAssertEqual(out.left[2000 + f], Float(5000 + f), "после кроссфейда — правая часть")
        XCTAssertEqual(out.right[2000 + f], -Float(5000 + f))
        // Кроссфейд: от левой (продолжение) к правой, монотонно.
        let mid: Float = out.left[2000 + f / 2]
        XCTAssertGreaterThan(mid, Float(2000 + f / 2))
        XCTAssertLessThan(mid, Float(5000 + f / 2))
        XCTAssertEqual(out.left[6999], 9999)
    }

    func testCutEdges() {
        let s = ramp(1000, stereo: false)
        let head = SampleEdit.cut(s, 0, 0.3)
        XCTAssertEqual(head.frames, 700)
        XCTAssertEqual(head.left[0], 300, "с начала — без кроссфейда")
        let tail = SampleEdit.cut(s, 0.6, 1)
        XCTAssertEqual(tail.frames, 600)
        XCTAssertEqual(tail.left[599], 599)
        XCTAssertNil(SampleEdit.cutRange(1000, 0, 1), "всё — нечего оставить")
        XCTAssertNil(SampleEdit.cutRange(1000, 0.5, 0.5))
    }

    func testCarrySlicesAndWarp() {
        var t = Track(index: 0)
        let frames = 96000
        t.addSlice("a", at: 0.1)
        t.addSlice("a", at: 0.3)
        t.addSlice("a", at: 0.6)
        _ = t.setSliceNote("a", 2, note: 60, notes: [48, 49, 50])
        // 120 BPM: доля — 24000; метки на 0, 1, 2, 3 доли.
        t.setWarpBpm("a", 120)
        for at in [0.0, 0.25, 0.5, 0.75] { t.addWarp("a", at: at, frames: frames, detectedBpm: 120) }
        // Вырезаем 24000..<48000 (ровно одну долю).
        let (i0, i1) = SampleEdit.cutRange(frames, 0.25, 0.5)!
        t.carryCut("a", "b", frames: frames, i0, i1, detectedBpm: 120)
        let m = t.sliceMarks("b")
        XCTAssertEqual(m.count, 2, "маркер внутри вырезанного удалён")
        XCTAssertEqual(m[0].at * 72000, 9600, accuracy: 1e-6)
        XCTAssertEqual(m[1].at * 72000, 57600 - 24000, accuracy: 1e-6)
        XCTAssertEqual(m[1].note, 60, "своя нота едет с маркером")
        let w = t.warpInfo("b")
        XCTAssertEqual(w.bpm, 120, "с метками BPM файла закрепляется")
        XCTAssertEqual(w.marks.map { $0.beat }, [0, 1, 2], "метка на стыке — одна, после — на долю раньше")
        XCTAssertEqual(w.marks[1].at * 72000, 24000, accuracy: 1e-6)
        XCTAssertEqual(w.marks[2].at * 72000, 48000, accuracy: 1e-6)
        XCTAssertEqual(t.sliceMarks("a").count, 3, "у исходного — как было (UNDO)")
    }

    func testCarryTrim() {
        var t = Track(index: 0)
        let frames = 96000
        t.addSlice("a", at: 0.1)
        t.addSlice("a", at: 0.3)
        t.addSlice("a", at: 0.6)
        _ = t.setSliceNote("a", 1, note: 60, notes: [48, 49, 50])
        // 120 BPM: доля — 24000; метки на 0, 1, 2, 3 доли.
        t.setWarpBpm("a", 120)
        for at in [0.0, 0.25, 0.5, 0.75] { t.addWarp("a", at: at, frames: frames, detectedBpm: 120) }
        // Оставляем 24000..<72000: маркер 0.1 вне — удаляется.
        let (i0, i1) = SampleEdit.trimRange(frames, 0.25, 0.75)
        t.carryTrim("a", "b", frames: frames, i0, i1, detectedBpm: 120)
        let m = t.sliceMarks("b")
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0].at * 48000, 28800 - 24000, accuracy: 1e-6)
        XCTAssertEqual(m[0].note, 60, "своя нота едет с маркером")
        XCTAssertEqual(m[1].at * 48000, 57600 - 24000, accuracy: 1e-6)
        let w = t.warpInfo("b")
        XCTAssertEqual(w.bpm, 120, "BPM файла закреплён")
        XCTAssertEqual(w.marks.map { $0.beat }, [1, 2, 3], "доли сохранены")
        XCTAssertEqual(w.marks[2].at, 1, accuracy: 1e-9)
        // NORMALIZE, MONO: всё как было.
        t.carryTrim("a", "c", frames: frames, 0, frames, detectedBpm: 120)
        XCTAssertEqual(t.sliceMarks("c"), t.sliceMarks("a"))
        XCTAssertEqual(t.warpInfo("c").marks, t.warpInfo("a").marks)
    }

    func testBoundariesPreserveWarpSlopeAndPhase() {
        var t = Track(index: 0)
        let frames = 96000
        t.putWarp("a", WarpInfo(bpm: 120, marks: [
            WarpMark(at: 0, beat: -0.25), WarpMark(at: 0.5, beat: 2), WarpMark(at: 0.9, beat: 3)
        ]))
        let original = WarpMap(t.warpInfo("a"), frames: frames, bpm: 120)
        t.carryTrim("a", "b", frames: frames, 12000, 84000, detectedBpm: 0)
        let trim = WarpMap(t.warpInfo("b"), frames: 72000, bpm: 120)
        t.carryCut("a", "c", frames: frames, 12000, 55000, detectedBpm: 0)
        let cut = WarpMap(t.warpInfo("c"), frames: 53000, bpm: 120)
        for frame in stride(from: 0.0, through: 72000, by: 4000) {
            XCTAssertEqual(trim.beat(frame), original.beat(frame + 12000), accuracy: 1e-9)
        }
        let removed = original.beat(55000) - original.beat(12000)
        for frame in stride(from: 0.0, through: 53000, by: 3000) {
            let expected = frame <= 12000 ? original.beat(frame) : original.beat(frame + 43000) - removed
            XCTAssertEqual(cut.beat(frame), expected, accuracy: 1e-9)
        }
    }

}
