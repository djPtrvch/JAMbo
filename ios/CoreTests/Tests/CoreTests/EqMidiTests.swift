import XCTest
@testable import Core

final class EqMidiTests: XCTestCase {
    func testAssignWithoutBandAndCopyAllEqFieldsAcrossPages() throws {
        let current = MidiContext(clipOpen: false, page: .track, eqOpen: true)
        let closed = MidiContext(clipOpen: false, page: .track)
        let freq = MidiTarget.eq(EqMidiTarget(.freq))
        let gain = MidiTarget.eq(EqMidiTarget(.gain))
        let knob = MidiTarget.knob(1)
        let cc1 = MidiSource(type: .cc, ch: 0, num: 112)
        let cc2 = MidiSource(type: .cc, ch: 0, num: 113)
        var settings = MidiSettings()
        settings.learn(freq, src: cc1, input: 1, dev: "Test", continuous: true, current)
        settings.learn(gain, src: cc2, input: 1, dev: "Test", continuous: true, current, pinned: "global")
        settings.update(freq, continuous: true, current, dev: "Test") {
            $0.control = .rel
            $0.enc = .signed
            $0.min = 0.2
        }
        settings.update(knob, continuous: true, closed, pinned: "page:track") {
            $0.src = cc1
            $0.dev = "Test"
            $0.input = 1
        }
        XCTAssertEqual(settings.resolve(cc1, input: 1, current).active.first?.target, freq)
        XCTAssertEqual(settings.resolve(cc1, input: 1, closed).active.first?.target, knob)
        XCTAssertEqual(settings.applyEqToAllPages(from: .track, device: "Test"), 2)
        for page in MidiPage.allCases {
            let view = MidiContext(clipOpen: false, page: page, eqOpen: true)
            let copy = try XCTUnwrap(settings.resolve(cc1, input: 1, view).active.first)
            XCTAssertEqual(copy.target, freq)
            XCTAssertEqual(copy.cond, .page)
            XCTAssertEqual(copy.page, page)
            XCTAssertEqual(copy.input, 1)
            XCTAssertEqual(copy.control, .rel)
            XCTAssertEqual(copy.enc, .signed)
            XCTAssertEqual(copy.min, 0.2)
            XCTAssertEqual(settings.resolve(cc2, input: 1, view).active.first?.target, gain)
            XCTAssertEqual(settings.mapping(for: gain, view)?.condKey, "page:" + page.rawValue)
            XCTAssertTrue(settings.feedbackMappings(view).contains { $0.target == freq })
            let decoded = try JSONDecoder().decode(MidiMapping.self, from: JSONEncoder().encode(copy))
            XCTAssertEqual(decoded.target, copy.target)
            XCTAssertEqual(decoded.condKey, copy.condKey)
        }
        XCTAssertEqual(settings.mappings.filter { $0.target == knob }.count, 1)
    }

    func testEqConditionsAndLegacyBandScope() throws {
        let scope = EqMidiScope(channel: 1, band: 3)
        let other = EqMidiScope(channel: EqSpec.masterChannel, band: 7)
        let current = MidiContext(clipOpen: false, page: .track, eqScope: scope)
        let master = MidiContext(clipOpen: false, page: .master, eqScope: other)
        let closed = MidiContext(clipOpen: false, page: .track)
        let target = MidiTarget.eq(EqMidiTarget(.freq, scope: scope))
        let msg = MidiSource(type: .cc, ch: 0, num: 112)
        var settings = MidiSettings()
        settings.update(target, continuous: true, current, pinned: "eq:band") { $0.src = msg }
        XCTAssertEqual(settings.resolve(msg, input: 1, current).active.first?.target, target)
        XCTAssertTrue(settings.resolve(msg, input: 1, master).active.isEmpty)
        XCTAssertTrue(settings.feedbackMappings(master).isEmpty)
        let shared = MidiTarget.eq(EqMidiTarget(.freq))
        settings.update(shared, continuous: true, master, pinned: "global") { $0.src = msg }
        XCTAssertEqual(settings.resolve(msg, input: 1, master).active.first?.target, shared)
        XCTAssertTrue(settings.resolve(msg, input: 1, closed).active.isEmpty)
        XCTAssertEqual(settings.feedbackMappings(master).first?.target, shared)
        let clip = MidiTarget.eq(EqMidiTarget(.q))
        settings.update(clip, continuous: true, master, pinned: "clip") { $0.src = msg }
        XCTAssertEqual(settings.resolve(msg, input: 1, master).active.first?.target, shared)
        let clipContext = MidiContext(clipOpen: true, page: .master)
        XCTAssertTrue(settings.resolve(msg, input: 1, clipContext).active.isEmpty)
        XCTAssertEqual(settings.mapping(for: clip, clipContext)?.cond, .clip)
    }

    func testGainAndDynamicsAreUnavailableOnCut() throws {
        var eq = Eq()
        let slot = eq.addBand(freq: 1000, gain: 0)
        eq.setType(slot, EqSpec.lowCut)
        let band = try XCTUnwrap(eq.band(slot))
        for param in [EqMidiParam.gain, .dyn, .threshold, .range] {
            XCTAssertNil(param.norm(band, tracks: 8))
        }
        XCTAssertNotNil(EqMidiParam.q.norm(band, tracks: 8))
    }

    func testEqRangesAndDiscreteEncoderSteps() throws {
        var eq = Eq()
        let slot = eq.addBand(freq: 1000, gain: 0)
        EqMidiParam.freq.set(0.5, eq: &eq, band: slot, tracks: 8)
        XCTAssertEqual(try XCTUnwrap(eq.band(slot)).freq, sqrt(EqSpec.freqMin * EqSpec.freqMax), accuracy: 1e-9)
        let src = MidiSource(type: .cc, ch: 0, num: 112)
        let mapping = MidiMapping(src: src, target: .eq(EqMidiTarget(.type)), continuous: true)
        let current = try XCTUnwrap(EqMidiParam.type.norm(try XCTUnwrap(eq.band(slot)), tracks: 8))
        let next = EqMidiParam.type.norm(.step(1.0 / 128), mapping: mapping, current: current, tracks: 8)
        EqMidiParam.type.set(next, eq: &eq, band: slot, tracks: 8)
        XCTAssertEqual(eq.band(slot)?.type, EqSpec.lowShelf)
        EqMidiParam.dyn.set(1, eq: &eq, band: slot, tracks: 8)
        XCTAssertEqual(eq.band(slot)?.dyn, 8)
    }
}
