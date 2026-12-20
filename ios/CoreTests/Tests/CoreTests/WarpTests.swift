import XCTest
@testable import Core

/// WARP: карта времени, AUTO WARP, правка меток, хранение и звук голоса в Rate Stretch.
final class WarpTests: XCTestCase {
    private let sr: Double = 48000

    func testMapBothWaysAndOutside() {
        // 120 BPM: доля — 24000 отсчётов; метки: отсчёт 26400 → доля 1, 48000 → доля 2.
        let info = WarpInfo(marks: [WarpMark(at: 26400.0 / 96000, beat: 1), WarpMark(at: 0.5, beat: 2)])
        let map = WarpMap(info, frames: 96000, bpm: 120)
        XCTAssertEqual(map.beat(26400), 1, accuracy: 1e-9)
        XCTAssertEqual(map.beat(37200), 1.5, accuracy: 1e-9)
        XCTAssertEqual(map.beat(72000), 3, accuracy: 1e-9, "после последней — по BPM файла")
        XCTAssertEqual(map.beat(2400), 0, accuracy: 1e-9, "до первой — по BPM файла")
        for b in stride(from: -0.5, through: 4, by: 0.25) {
            XCTAssertEqual(map.beat(map.position(b)), b, accuracy: 1e-9)
        }
        let none = WarpMap(WarpInfo(), frames: 96000, bpm: 120)
        XCTAssertEqual(none.beat(36000), 1.5, accuracy: 1e-9)
        XCTAssertEqual(WarpMap.bpm(nil, detected: 0), 120)
        XCTAssertEqual(WarpMap.bpm(WarpInfo(bpm: 98), detected: 125), 98)
    }

    func testAutoWarpFindsPhaseWithoutQuantizingAttacks() throws {
        let attacks: [Double] = [4800, 28800, 52800, 76800, 101200, 124800, 148800, 172800]
        let analysis = try XCTUnwrap(WarpAnalysis.detect(attacks))
        XCTAssertEqual(analysis.bpm, 120, accuracy: 0.5)
        XCTAssertEqual(analysis.firstFrame, 4800, accuracy: 150)
        XCTAssertNil(WarpAnalysis.detect([280, 19000]))
        var t = Track(index: 0)
        t.autoWarp("k", analysis: analysis)
        let w = t.warpInfo("k")
        XCTAssertTrue(w.marks.isEmpty)
        let map = WarpMap(w, frames: 192000, bpm: analysis.bpm)
        XCTAssertEqual(map.position(0), analysis.firstFrame, accuracy: 1e-9)
        XCTAssertEqual(map.position(map.beat(101200)), 101200, accuracy: 1e-9)
    }

    func testOneBarLoopFindsDownbeatAtSampleStart() throws {
        var x = [Float](repeating: 0, count: 96000)
        for beat in 0..<4 {
            for i in 0..<480 {
                x[beat * 24000 + i] = Float(0.8 * exp(-Double(i) / 60) * sin(Double(i) * 0.9))
            }
        }
        let sample = SampleData(left: x, right: nil)
        let analysis = try XCTUnwrap(sample.warpAnalysis)
        XCTAssertEqual(analysis.bpm, 120, accuracy: 0.25)
        XCTAssertEqual(analysis.firstFrame, 0)
    }

    func testEditsAndCoding() throws {
        var t = Track(index: 0)
        let key = "k"
        // Новая метка — на своей доле (звук не меняется).
        let i = t.addWarp(key, at: 0.25, frames: 96000, detectedBpm: 120)
        XCTAssertEqual(i, 0)
        XCTAssertEqual(t.warpInfo(key).marks[0].beat, 1, accuracy: 1e-9)
        XCTAssertNil(t.addWarp(key, at: 0.25 + 10.0 / 96000, frames: 96000, detectedBpm: 120), "вплотную — нет")
        t.addWarp(key, at: 0.75, frames: 96000, detectedBpm: 120)
        // Метка начала: ставится на своей доле (0 — без меток до неё), повторно — та же.
        XCTAssertEqual(t.warpStart(key, frames: 96000, detectedBpm: 120), 0)
        XCTAssertEqual(t.warpInfo(key).marks.count, 3)
        XCTAssertEqual(t.warpInfo(key).marks[0].beat, 0, accuracy: 1e-9)
        t.warpStart(key, frames: 96000, detectedBpm: 120)
        XCTAssertEqual(t.warpInfo(key).marks.count, 3)
        t.deleteWarp(key, 0)
        // Доля — между соседями.
        t.moveWarp(key, 0, beat: 5)
        XCTAssertEqual(t.warpInfo(key).marks[0].beat, 3 - WarpMap.minBeat, accuracy: 1e-9)
        // Верхний флажок: место и доля — в пределах соседей.
        t.placeWarp(key, 1, at: 0.9, beat: 4.5, frames: 96000)
        XCTAssertEqual(t.warpInfo(key).marks[1].at, 0.9, accuracy: 1e-9)
        XCTAssertEqual(t.warpInfo(key).marks[1].beat, 4.5, accuracy: 1e-9)
        t.placeWarp(key, 1, at: 0.1, beat: -3, frames: 96000)
        XCTAssertEqual(t.warpInfo(key).marks[1].at, t.warpInfo(key).marks[0].at + 48.0 / 96000, accuracy: 1e-9)
        XCTAssertEqual(t.warpInfo(key).marks[1].beat, t.warpInfo(key).marks[0].beat + WarpMap.minBeat, accuracy: 1e-9)
        t.setWarpBpm(key, 1000)
        XCTAssertEqual(t.warpInfo(key).bpm, WarpMap.bpmMax)
        // В проекте и в звуке клипа (TrackSound).
        let data = try JSONEncoder().encode(t)
        let back = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(back.warps, t.warps)
        XCTAssertEqual(t.sound.warps, t.warps)
        var u = Track(index: 0)
        u.sound = t.sound
        XCTAssertEqual(u.warps, t.warps)
        // CLEAR WARP — метки, свой BPM остаётся; без меток и BPM — записи нет.
        t.clearWarp(key, frames: 96000, detectedBpm: 120)
        XCTAssertEqual(t.warpInfo(key).marks.count, 0)
        XCTAssertEqual(t.warpInfo(key).bpm, WarpMap.bpmMax)
        t.setWarpBpm(key, Double?.none)
        XCTAssertNotNil(t.warps[key]?.gridOrigin)
        t.deleteWarp(key, 0)
        // Прежний файл без поля warps.
        let old = try JSONDecoder().decode(TrackSound.self, from: JSONEncoder().encode(Track(index: 0).sound))
        XCTAssertNil(old.warps)
    }

    // MARK: — звук

    /// Удары 0, 0,5, 1,1, 1,5 с (третий — поздно: доля 2,2; по сетке 1/4 — на долю 2); 2 с — луп 120 BPM.
    private func hits() -> SampleData {
        let n = 96000
        var x = [Float](repeating: 0, count: n)
        for at in [0, 24000, 52800, 72000] {
            for i in 0..<480 where at + i < n { x[at + i] = Float(0.8 * exp(-Double(i) / 60) * sin(Double(i) * 0.9)) }
        }
        return SampleData(left: x, right: nil)
    }

    /// Начала ударов в выходе (громкость за 2 мс выше порога после тишины 50 мс).
    private func hitTimes(_ o: [Float]) -> [Int] {
        var out: [Int] = []
        var quiet = 0
        for i in 0..<o.count {
            if abs(o[i]) > 0.05 {
                if quiet > 2400 || out.isEmpty && quiet == i { out.append(i) }
                quiet = 0
            } else {
                quiet += 1
            }
        }
        return out
    }

    private func play(_ s: SampleData, warp: Bool, beat: Bool, pitchMode: Bool = false, preview: Bool = false,
                      off: Bool = false) -> [Int] {
        var p = Project()
        p.tracks[0].addSamples(["k"])
        p.tracks[0].vol = 0
        p.tracks[0].params["attack"] = 0
        p.tracks[0].params["decay"] = 4000
        p.tracks[0].params["rate"] = 100
        p.tracks[0].params[Params.rateModeId] = pitchMode ? 0 : 1
        p.bpm = 120
        p.tracks[0].setWarpBpm("k", 120)
        if warp {
            var info = WarpInfo(bpm: 120, marks: [
                WarpMark(at: 0, beat: 0), WarpMark(at: 0.25, beat: 1),
                WarpMark(at: 0.55, beat: 2), WarpMark(at: 0.75, beat: 3)
            ])
            info.off = off ? true : nil
            p.tracks[0].putWarp("k", info)
        }
        let core = AudioCore(master: false)
        core.publish(p, samples: ["k": s], stretchBeat: beat)
        if preview {
            core.events.push(.warpPreview(track: 0, hash: SoundKey.hash("k")))
        } else {
            core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
        }
        var o = [Float](repeating: 0, count: 90000)
        var bl = [Float](repeating: 0, count: 256), br = bl
        var pos = 0
        while pos < o.count {
            core.render(frames: 256, left: &bl, right: &br)
            for i in 0..<256 where pos + i < o.count { o[pos + i] = bl[i] }
            pos += 256
        }
        return hitTimes(o)
    }

    func testWarpPutsLateHitOnBeat() {
        let s = hits()
        for beat in [false, true] {
            let plain = play(s, warp: false, beat: beat)
            XCTAssertEqual(plain.count, 4, "\(plain)")
            if plain.count == 4 { XCTAssertEqual(Double(plain[2]), 52800, accuracy: 600, "без меток — как в файле") }
            let w = play(s, warp: true, beat: beat)
            XCTAssertEqual(w.count, 4, "\(w)")
            guard w.count == 4 else { continue }
            for (k, want) in [0, 24000, 48000, 72000].enumerated() {
                XCTAssertEqual(Double(w[k]), Double(want), accuracy: 600, "удар \(k) на доле (\(beat ? "BEAT" : "NORMAL"))")
            }
        }
    }

    /// Удержание WARP: варпинг выключен — звук как без меток, метки остаются; включили — снова по карте.
    func testWarpOffKeepsMarks() throws {
        let s = hits()
        let off = play(s, warp: true, beat: false, off: true)
        XCTAssertEqual(off.count, 4, "\(off)")
        if off.count == 4 { XCTAssertEqual(Double(off[2]), 52800, accuracy: 600, "выключен — как в файле") }
        let back = try JSONDecoder().decode(WarpInfo.self, from: Data(#"{"marks":[{"at":0,"beat":0}],"off":true}"#.utf8))
        XCTAssertTrue(back.isOff)
        XCTAssertEqual(back.marks.count, 1)
        let old = try JSONDecoder().decode(WarpInfo.self, from: Data(#"{"marks":[]}"#.utf8))
        XCTAssertFalse(old.isOff)
    }

    /// ▶ WARP: дорожка в Rate Pitch — по карте (удар на доле); обычная нота той же дорожки — как в файле.
    func testWarpPreviewOnPitchTrack() {
        let s = hits()
        let note = play(s, warp: true, beat: false, pitchMode: true)
        XCTAssertEqual(note.count, 4, "\(note)")
        if note.count == 4 { XCTAssertEqual(Double(note[2]), 52800, accuracy: 600, "Rate Pitch — без варпинга") }
        let pv = play(s, warp: true, beat: false, pitchMode: true, preview: true)
        XCTAssertEqual(pv.count, 4, "\(pv)")
        if pv.count == 4 { XCTAssertEqual(Double(pv[2]), 48000, accuracy: 600, "▶ WARP — по карте") }
    }

    /// Начало сэмпла сдвинуто: тишина 0,1 с перед первым ударом; метка начала на доле 0 и удар на доле 1 — удар через
    /// долю после начала ноты (без метки начала — через свои 0,1 с: до первой метки — по BPM файла).
    func testStartMarkAlignsToNoteStart() {
        let n = 96000
        var x = [Float](repeating: 0, count: n)
        for at in [4800, 28800] {
            for i in 0..<480 { x[at + i] = Float(0.8 * exp(-Double(i) / 60) * sin(Double(i) * 0.9)) }
        }
        let s = SampleData(left: x, right: nil)
        func run(start: Bool) -> [Int] {
            var p = Project()
            p.tracks[0].addSamples(["k"])
            p.tracks[0].vol = 0
            p.tracks[0].params["attack"] = 0
            p.tracks[0].params["decay"] = 4000
            p.tracks[0].params[Params.rateModeId] = 1
            p.bpm = 120
            p.tracks[0].setWarpBpm("k", 120)
            p.tracks[0].addWarp("k", at: 4800.0 / Double(n), frames: n, detectedBpm: 120)
            p.tracks[0].moveWarp("k", 0, beat: 1)
            if start {
                p.tracks[0].warpStart("k", frames: n, detectedBpm: 120)
                p.tracks[0].moveWarp("k", 0, beat: 0)
            }
            let core = AudioCore(master: false)
            core.publish(p, samples: ["k": s])
            core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
            var o = [Float](repeating: 0, count: 60000)
            var bl = [Float](repeating: 0, count: 256), br = bl
            var pos = 0
            while pos < o.count {
                core.render(frames: 256, left: &bl, right: &br)
                for i in 0..<256 where pos + i < o.count { o[pos + i] = bl[i] }
                pos += 256
            }
            return hitTimes(o)
        }
        let with = run(start: true)
        XCTAssertGreaterThanOrEqual(with.count, 1)
        if let h = with.first { XCTAssertEqual(Double(h), 24000, accuracy: 600, "удар — через долю после начала ноты") }
        let without = run(start: false)
        if let h = without.first { XCTAssertEqual(Double(h), 4800, accuracy: 600, "без метки начала — как в файле") }
    }

    func testSnapshotKeepsSourceTempoAndMapWhenProjectTempoChanges() {
        let s = hits()
        var p = Project()
        p.tracks[0].addSamples(["k"])
        p.tracks[0].params[Params.rateModeId] = 1
        p.tracks[0].setWarpBpm("k", 120)
        p.tracks[0].addWarp("k", at: 0.55, frames: s.frames, detectedBpm: 0)
        p.tracks[0].moveWarp("k", 0, beat: 2)
        for bpm in [60.0, 120, 133] {
            p.bpm = bpm
            p.tracks[0].params["start"] = bpm - 60
            let snap = SoundSnapshot(p, samples: ["k": s], map: .chromatic)
            let e = Int(snap.data.entryStart[0])
            XCTAssertEqual(snap.data.eBpm[e], 120)
            let index = Int(snap.data.eWarpStart![e])
            XCTAssertEqual(snap.data.warpU![index], 48000, accuracy: 1e-9)
            XCTAssertEqual(snap.data.warpP![index], 52800, accuracy: 1e-9)
        }
    }

    func testDownbeatAndLibraryRoundTripKeepProjectOverride() throws {
        var track = Track(index: 0)
        track.setWarpBpm("k", 120)
        track.addWarp("k", at: 0.55, frames: 96000, detectedBpm: 0)
        track.moveWarp("k", 0, beat: 2)
        let before = WarpMap(track.warpInfo("k"), frames: 96000, bpm: 120)
        track.setWarpDownbeat("k", at: 0.55, frames: 96000, detectedBpm: 0)
        let after = WarpMap(track.warpInfo("k"), frames: 96000, bpm: 120)
        XCTAssertEqual(after.position(0), 52800, accuracy: 1e-9)
        XCTAssertEqual(after.beat(72000) - after.beat(20000), before.beat(72000) - before.beat(20000),
                       accuracy: 1e-9)
        var library = Library()
        library.rememberLocalMarks("k", track.sampleMarks("k"))
        track.setWarpBpm("k", 110)
        library.rememberLocalMarks("k", track.sampleMarks("k"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(LibraryStore(url: url).save(library))
        let restored = LibraryStore(url: url).load()
        var other = Track(index: 0)
        other.addSlice("k", at: 0.5)
        other.applyMarks("k", restored.marks["k"])
        XCTAssertEqual(other.warpInfo("k").bpm, 120)
        XCTAssertEqual(other.sliceMarks("k").count, 1)
        track.applyMarks("k", restored.marks["k"])
        XCTAssertEqual(track.warpInfo("k").bpm, 110)
    }
}
