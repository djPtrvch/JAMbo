import Core
import XCTest

final class KnobShiftGestureTests: XCTestCase {
    func testReleaseDistinguishesTapFromStationaryHold() {
        var press = KnobShiftGesture(beganAt: 10)
        press.moved(x: 1, y: 1, tolerance: 4)
        XCTAssertEqual(press.release(at: 10.999, canSaveDefault: true), .tap)
        XCTAssertEqual(press.release(at: 11, canSaveDefault: true), .saveDefault)
        XCTAssertEqual(press.release(at: 11, canSaveDefault: false), .tap)
    }

    func testMovementNeverReturnsToSaveOrTap() {
        for (x, y) in [(4.0, 0.0), (0, -4), (3, 3)] {
            var press = KnobShiftGesture(beganAt: 10)
            press.moved(x: x, y: y, tolerance: 4)
            press.moved(x: 0, y: 0, tolerance: 4)
            XCTAssertNil(press.release(at: 10.3, canSaveDefault: true))
            XCTAssertNil(press.release(at: 11.5, canSaveDefault: true))
        }
    }

    func testCancelledPressNeverCommits() {
        var press = KnobShiftGesture(beganAt: 10)
        press.cancel()
        XCTAssertNil(press.hold(at: 11, canSaveDefault: true))
        XCTAssertNil(press.release(at: 12, canSaveDefault: true))
    }

    func testHoldSavesOnceAndPreventsTapOnRelease() {
        var press = KnobShiftGesture(beganAt: 10)
        XCTAssertNil(press.hold(at: 10.999, canSaveDefault: true))
        XCTAssertEqual(press.hold(at: 11, canSaveDefault: true), .saveDefault)
        XCTAssertNil(press.hold(at: 11.5, canSaveDefault: true))
        press.moved(x: 10, y: 0, tolerance: 4)
        press.cancel()
        XCTAssertNil(press.release(at: 12, canSaveDefault: true))
    }

    func testMovementBeforeHoldPreventsSaveAndTap() {
        var press = KnobShiftGesture(beganAt: 10)
        press.moved(x: 4, y: 0, tolerance: 4)
        XCTAssertTrue(press.isCancelled)
        XCTAssertNil(press.hold(at: 11, canSaveDefault: true))
        XCTAssertNil(press.release(at: 11.5, canSaveDefault: true))
    }

    func testTapOnlyHoldDoesNotSaveAndStillTapsOnRelease() {
        var press = KnobShiftGesture(beganAt: 10)
        XCTAssertNil(press.hold(at: 11, canSaveDefault: false))
        XCTAssertEqual(press.release(at: 11.5, canSaveDefault: false), .tap)
    }
}
