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
        XCTAssertEqual(settings.sharedPadStepTarget(src, peers: [(101, [pad])], ctx), "STEP 6")
        XCTAssertNil(settings.sharedPadStepTarget(src, peers: [(999, [pad])], ctx))

        settings.learn(.button("MUTE 4"), src: src, input: 202, dev: pad, continuous: false, ctx)
        XCTAssertEqual(settings.resolve(src, input: 202, owners: [pad], ctx).active.first?.target, .button("MUTE 4"))
        XCTAssertEqual(settings.resolve(src, input: 101, owners: [pad], ctx).active.first?.target, .button("STEP 6"))
    }

    func testDefaultSequencerIsIndependentOfWhetherSideWasIdentified() {
        for channel in [10, 13] {
            for step in 1...16 {
                let cc = MidiSource(type: .cc, ch: channel, num: 35 + step)
                XCTAssertEqual(JamboPad.defaultPadTarget(cc, side: nil), "STEP \\(step)")
            }
        }
        XCTAssertNil(JamboPad.defaultPadTarget(MidiSource(type: .cc, ch: 11, num: 36), side: nil))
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
