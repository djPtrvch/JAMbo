import XCTest
@testable import Core

/// Свои значения ручек по умолчанию: области, спутники, новый проект и дорожка.
final class KnobDefaultsTests: XCTestCase {
    func testFXDefaultsFollowNewClipsAndTracksWithoutChangingExistingClips() throws {
        var d = KnobDefaults()
        d.values["fx/rev.size"] = 63
        d.values["fx/dly.time"] = 4.25
        d.values["fx/dly.sync"] = 0
        d.values["fx/od.drive"] = 72
        d.values["fx/sc.attack"] = 12
        let saved = KnobDefaults.decode(d.encode())

        var p = Project()
        p.setFx(track: 0, "rev.size", 25)
        p.fx["sc.attack"] = 7
        p.addRow(defaults: saved)
        p.tracks[0].putEmptyClip(3, scale: p.scale, root: p.root, defaults: saved)
        p.tracks[0].open = 4
        p.tracks[0].editingWithClipDefaults(saved) { $0.toggleStep(0, notes: [60]) }
        p.addTrack()
        let last = p.tracks.count - 1
        saved.apply(to: &p.tracks[last])
        XCTAssertEqual(p.tracks[0].clips[0]?.fx?["rev.size"], 25)
        for (track, slot) in [(0, 1), (0, 3), (0, 4), (last, 0), (last, 1)] {
            let f = try XCTUnwrap(p.tracks[track].clips[slot]?.fx)
            XCTAssertEqual(f["rev.size"], 63)
            XCTAssertEqual(f["dly.time"], 4.25)
            XCTAssertEqual(f["dly.sync"], 0)
            XCTAssertEqual(f["od.drive"], 72)
            XCTAssertNil(f["sc.attack"])
        }
        XCTAssertEqual(p.fx["sc.attack"], 7)
        p.tracks[0].activate(3)
        let reloaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(reloaded.fxValue(track: 0, "dly.time"), 4.25)
        XCTAssertEqual(reloaded.fxValue(track: 0, "dly.sync"), 0)
        var fresh = Project()
        saved.apply(to: &fresh)
        XCTAssertEqual(fresh.fxValue(track: 0, "rev.size"), 63)
        XCTAssertEqual(fresh.fxValue(track: 0, "sc.attack"), 12)
    }

    func testApplyToProjectAndTrack() {
        var d = KnobDefaults()
        d.values[KnobDefaults.key("sampler", "filter")] = -40
        d.values[KnobDefaults.key("fx", "dly.feedback")] = 70
        d.values[KnobDefaults.key("mst", "sat.drive")] = 3
        d.values[KnobDefaults.key("mod", "lfo1.sync")] = 1
        var p = Project()
        d.apply(to: &p)
        XCTAssertEqual(p.tracks[0].params["filter"], -40)
        XCTAssertEqual(p.tracks[0].params["lfo1.sync"], 1)
        XCTAssertEqual(p.fx["dly.feedback"], 70)
        if Params.masterGrid.contains(where: { $0.id == "sat.drive" }) { XCTAssertEqual(p.master["sat.drive"], 3) }
        // У синта свои: значение сэмплера на него не переходит.
        var t = Track(index: 1)
        let e: Int = SynthEngines.byId.firstIndex { $0 != nil }!
        t.sample = "mi:\(e)"
        t.params["filter"] = 0
        d.apply(to: &t)
        XCTAssertNotNil(SynthKey.engine(t.sample))
        XCTAssertEqual(t.params["filter"], 0)
        let back = KnobDefaults.decode(d.encode())
        XCTAssertEqual(back, d)
        XCTAssertEqual(KnobDefaults.companion("dly.time"), "dly.sync")
        XCTAssertEqual(KnobDefaults.companion("lfo2.speed"), "lfo2.sync")
        XCTAssertEqual(KnobDefaults.companion("filter"), Params.filterTypeId)
        XCTAssertNil(KnobDefaults.companion("reso"))
    }

    /// Выбор движка (SYNTH): ручки — по своим значениям этого движка, поверх начальных; тот же движок — без изменений.
    func testSetSynthUsesEngineDefaults() {
        let e: Int = SynthEngines.byId.firstIndex { $0 != nil }!
        let id: String = SynthEngines.knobIds[0]
        var d = KnobDefaults()
        d.values[KnobDefaults.key("synth\(e)", id)] = 77
        d.values[KnobDefaults.key("synth\(e)", "filter")] = -30
        var t = Track(index: 0)
        t.setSynth(e, defaults: d)
        XCTAssertEqual(t.params[id], 77)
        XCTAssertEqual(t.params["filter"], -30)
        t.params[id] = 10
        t.setSynth(e, defaults: d)
        XCTAssertEqual(t.params[id], 10, "тот же движок — ручки остаются")
        var u = Track(index: 1)
        u.setSynth(e)
        XCTAssertNotEqual(u.params[id], 77, "без своих значений — как прежде")
    }

    /// SAVE DEFAULT модуля мастера и EQ: параметры модуля вне сетки MST и полосы EQ — в NEW и ADD TRACK.
    func testModuleAndEqDefaults() throws {
        var d = KnobDefaults()
        XCTAssertTrue(d.isEmpty)
        d.values[KnobDefaults.key("mst", "cmp.knee")] = 9
        var bands = [EqBand?](repeating: nil, count: EqSpec.bands)
        bands[2] = EqBand(type: EqSpec.bell, freq: 300, gain: -3, q: 2)
        d.setEq(bands, master: true)
        d.setEq(bands, master: false)
        let back = KnobDefaults.decode(d.encode())
        XCTAssertEqual(back, d)
        XCTAssertEqual(KnobDefaults.decode(Data(#"{"values":{}}"#.utf8)).eqTrack, nil, "старый формат читается")
        var p = Project()
        back.apply(to: &p)
        XCTAssertEqual(p.master["cmp.knee"], 9)
        XCTAssertEqual(p.masterEq.bands[2]?.freq, 300)
        XCTAssertEqual(p.tracks.first?.eq.bands[2]?.gain, -3)
        var t = Track(index: 1)
        back.apply(to: &t)
        XCTAssertEqual(t.eq.bands[2]?.q, 2)
    }

    /// Октава клавиатуры дорожки хранится в проекте (15.11); старые проекты — 3.
    func testKeyOctaveCoding() throws {
        var t = Track(index: 0)
        t.keyOctave = 1
        let back: Track = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.keyOctave, 1)
        let old: Track = try JSONDecoder().decode(Track.self, from: Data("{\"id\":5,\"name\":\"x\"}".utf8))
        XCTAssertEqual(old.keyOctave, Scales.octaveDef)
    }
}
