import XCTest
@testable import Core

final class SharedPadInputTests: XCTestCase {
    func testLearnedStepOnOnePadCanBeUsedByAnotherWithTheSameCC() {
        let pad = JamboPad().name
        let ctx = MidiContext(clipOpen: false, page: .track)
        let src = MidiSource(type: .cc, ch: 7, num: 89)
        var settings = MidiSettings()
        settings.setOn(pad, true)
        settings.learn(.button("STEP 6"), src: src, input: 101, dev: pad, continuous: false, ctx)

        XCTAssertEqual(settings.resolve(src, input: 101, owners: [pad], ctx).active.first?.target, .button("STEP 6"))
        XCTAssertFalse(settings.resolve(src, input: 202, owners: [pad], ctx).mapped)
        XCTAssertEqual(settings.sharedPadTarget(src, peers: [(101, [pad])], ctx), "STEP 6")
        XCTAssertNil(settings.sharedPadTarget(src, peers: [(999, [pad])], ctx))

        settings.learn(.button("MUTE 4"), src: src, input: 202, dev: pad, continuous: false, ctx)
        XCTAssertEqual(settings.resolve(src, input: 202, owners: [pad], ctx).active.first?.target, .button("MUTE 4"))
        XCTAssertEqual(settings.resolve(src, input: 101, owners: [pad], ctx).active.first?.target, .button("STEP 6"))
    }

    func testDefaultSequencerIsIndependentOfWhetherSideWasIdentified() {
        for channel in [10, 13] {
            for step in 1...16 {
                let cc = MidiSource(type: .cc, ch: channel, num: 35 + step)
                XCTAssertEqual(JamboPad.defaultPadTarget(cc), "STEP \(step)")
            }
        }
        XCTAssertNil(JamboPad.defaultPadTarget(MidiSource(type: .cc, ch: 9, num: 36)))
    }

    func testApplyToBothPadInputsKeepsEachTrackAndStepBinding() {
        let pad = JamboPad().name
        let ctx = MidiContext(clipOpen: false, page: .track)
        for prefix in ["STEP ", "T"] {
            let target = MidiTarget.button(prefix + "3")
            var settings = MidiSettings()
            settings.setOn(pad, true)
            let shared = MidiSource(type: .cc, ch: 7, num: 66)
            for input: Int32 in [101, 202] {
                settings.learn(target, src: shared, input: input, dev: pad, continuous: false, ctx)
                let mapping = settings.mapping(for: target, ctx, dev: pad, input: input)!
                XCTAssertTrue(settings.applyNumberedButtons(mapping, prefix: prefix, index: 3, count: 16))
                if input == 101 {
                    XCTAssertEqual(settings.sharedPadTarget(shared, peers: [(input, [pad])], ctx), prefix + "3")
                }
            }
            for input: Int32 in [101, 202] {
                for slot in 1...16 {
                    let src = MidiSource(type: .cc, ch: 7, num: 63 + slot)
                    XCTAssertEqual(settings.resolve(src, input: input, owners: [pad], ctx).active.first?.target,
                                   .button(prefix + String(slot)))
                }
            }
        }
    }

    func testBothPadsBindingRespectsAnExistingPortOverride() {
        let pad = JamboPad().name
        let ctx = MidiContext(clipOpen: false, page: .track)
        let src = MidiSource(type: .cc, ch: 7, num: 66)
        var settings = MidiSettings()
        settings.setOn(pad, true)
        settings.learn(.button("T8"), src: src, input: 101, dev: pad, continuous: false, ctx)
        settings.update(.button("T3"), continuous: false, ctx, dev: pad) { $0.src = src; $0.dev = pad }
        XCTAssertEqual(settings.resolve(src, input: 101, owners: [pad], ctx).active.first?.target, .button("T8"))
        XCTAssertEqual(settings.resolve(src, input: 202, owners: [pad], ctx).active.first?.target, .button("T3"))
        XCTAssertFalse(settings.resolve(src, input: 303, owners: [], ctx).mapped)
    }

    func testAllDevicesMatchesTheCompleteMessageAfterReload() throws {
        let ctx = MidiContext(clipOpen: false, page: .track)
        let src = MidiSource(type: .cc, ch: 7, num: 89)
        let target = MidiTarget.button("PLAY")
        var settings = MidiSettings()
        settings.addPort("First")
        settings.addPort("Second")
        settings.addPort("Third")
        settings.learn(target, src: src, input: 101, dev: "First", continuous: false, ctx)
        settings.update(target, continuous: false, ctx, input: 101) {
            $0.input = nil
            $0.allInputs = true
        }
        settings = try JSONDecoder().decode(MidiSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(settings.mapping(for: target, ctx)?.usesAllInputs == true)
        for (port, name): (Int32, String) in [(101, "First"), (202, "Second"), (303, "Third")] {
            let owners = settings.owners(name)
            XCTAssertEqual(settings.resolve(src, input: port, owners: owners, ctx).active.first?.target, target)
            for different in [MidiSource(type: .note, ch: 7, num: 89),
                              MidiSource(type: .cc, ch: 8, num: 89),
                              MidiSource(type: .cc, ch: 7, num: 90)] {
                XCTAssertFalse(settings.resolve(different, input: port, owners: owners, ctx).mapped)
            }
        }
        let override = MidiTarget.button("REC")
        settings.learn(override, src: src, input: 202, dev: "First", continuous: false, ctx)
        XCTAssertEqual(settings.resolve(src, input: 202, owners: ["Second"], ctx).active.first?.target, override)
        XCTAssertEqual(settings.resolve(src, input: 101, owners: ["First"], ctx).active.first?.target, target)
    }

    func testOctaveTapAndCaptureReleaseOrder() {
        for arrows in [[0, 1], [1, 0]] {
            let first = arrows[0], second = arrows[1]
            var gesture = OctaveChord()
            XCTAssertFalse(gesture.press(first))
            XCTAssertEqual(gesture.release(first, cancelled: false), first == 0 ? 1 : -1)
            XCTAssertFalse(gesture.press(first))
            XCTAssertTrue(gesture.press(second))
            XCTAssertNil(gesture.release(first, cancelled: false))
            XCTAssertNil(gesture.release(second, cancelled: false))
            XCTAssertFalse(gesture.press(second))
            XCTAssertNil(gesture.release(second, cancelled: true))
        }
    }
}
