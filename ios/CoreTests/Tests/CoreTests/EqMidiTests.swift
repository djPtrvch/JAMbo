import XCTest
@testable import Core

final class EqMidiTests: XCTestCase {
    func testScopedMappingAndApplyToAllEq() throws {
        let scope = EqMidiScope(channel: 1, band: 3)
        let other = EqMidiScope(channel: EqSpec.masterChannel, band: 7)
        let current = MidiContext(clipOpen: false, page: .track, eqScope: scope)
        let master = MidiContext(clipOpen: false, page: .master, eqScope: other)
        let closed = MidiContext(clipOpen: false, page: .track)
        let target = MidiTarget.eq(EqMidiTarget(.freq, scope: scope))
        let msg = MidiSource(type: .cc, ch: 0, num: 112)
        var settings = MidiSettings()
        settings.update(target, continuous: true, current) { $0.src = msg }
        let local = try XCTUnwrap(settings.mapping(for: target, current))
        XCTAssertEqual(settings.resolve(msg, input: 1, current).active.first?.target, target)
        XCTAssertTrue(settings.resolve(msg, input: 1, master).active.isEmpty)
        XCTAssertTrue(settings.feedbackMappings(master).isEmpty)
        let shared = try XCTUnwrap(settings.applyToAllEq(local))
        XCTAssertEqual(shared, .eq(EqMidiTarget(.freq)))
        XCTAssertNil(settings.mapping(for: target, current))
        XCTAssertEqual(settings.resolve(msg, input: 1, master).active.first?.target, shared)
        XCTAssertTrue(settings.resolve(msg, input: 1, closed).active.isEmpty)
        XCTAssertEqual(settings.feedbackMappings(master).first?.target, shared)
        let all = try XCTUnwrap(settings.mapping(for: shared, master))
        XCTAssertEqual(try JSONDecoder().decode(MidiMapping.self, from: JSONEncoder().encode(all)).target, shared)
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
