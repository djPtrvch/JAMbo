import XCTest
@testable import Core

final class DuckTests: XCTestCase {
    private func render(_ duck: FxDuck, from frame: Int = 0, count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        out.withUnsafeMutableBufferPointer {
            duck.process(blockStart: Int64(frame), out: $0.baseAddress!, frames: count)
        }
        return out
    }

    func testLegacyValuesAndPreviewMatchRender() throws {
        let attack = try XCTUnwrap(Params.byId["sc.attack"])
        XCTAssertEqual(attack.format(0.1), Fmt.ms(attack.min))
        XCTAssertEqual(attack.toNorm(0.1), 0)
        let rate = 48000.0
        let a = Int(attack.min * rate / 1000)
        let r = 480
        for curve in [0.0, 25, 50, 75, 100] {
            let duck = FxDuck(sampleRate: rate)
            let preview = FxPicture.duck(attack: 0.1, release: 10, curve: curve)
            duck.trig(frame: 1, attack: 0.1, release: 10, curve: curve)
            let out = render(duck, count: 1 + a + r + 1)
            XCTAssertEqual(out[0], 0)
            XCTAssertEqual(out[a], 1)
            XCTAssertEqual(out[a + r], 0)
            for i in 0...a + r {
                let x = i <= a
                    ? preview.a0 + (preview.a1 - preview.a0) * Double(i) / Double(a)
                    : preview.a1 + (preview.r1 - preview.a1) * Double(i - a) / Double(r)
                XCTAssertEqual(Double(out[i]), 1 - FxPicture.duckVolume(preview, x), accuracy: 1e-7)
            }
        }
    }

    func testEdgesAreFlatThroughoutCurveRange() {
        let h = 1e-7
        XCTAssertLessThan(DuckShape.attack(h) / h, 1e-5)
        XCTAssertLessThan((1 - DuckShape.attack(1 - h)) / h, 1e-5)
        for curve in stride(from: 0.0, through: 100, by: 1) {
            let q = DuckShape.exponent(curve)
            XCTAssertLessThan((1 - DuckShape.release(h, q)) / h, 1e-5)
            XCTAssertLessThan(DuckShape.release(1 - h, q) / h, 0.005)
            for boundary in [DuckShape.edge, 1 - DuckShape.edge] {
                let left = (DuckShape.release(boundary, q) - DuckShape.release(boundary - h, q)) / h
                let right = (DuckShape.release(boundary + h, q) - DuckShape.release(boundary, q)) / h
                XCTAssertEqual(left, right, accuracy: 2e-5)
            }
        }
    }

    func testRetriggerPreservesSlopeAndBlockTiming() {
        let rate = 96000.0
        let a = Int(DuckShape.minAttack * rate / 1000)
        for curve in [0.0, 50, 100] {
            for retrigger in [a / 2, a + 50, a + 450] {
                func makeDuck() -> FxDuck {
                    let duck = FxDuck(sampleRate: rate)
                    duck.trig(frame: 0, attack: 0, release: 10, curve: curve)
                    duck.trig(frame: Int64(retrigger), attack: 0, release: 10, curve: 100 - curve)
                    return duck
                }
                let duck = makeDuck()
                let first = render(duck, count: retrigger)
                let expectedSlope = duck.slope()
                let second = render(duck, from: retrigger, count: a + 961)
                let step = Double(second[0] - first[retrigger - 1])
                XCTAssertEqual(step, expectedSlope, accuracy: 0.0006)
                XCTAssertEqual(second[a - 1], 1)
                XCTAssertEqual(second.last, 0)
                XCTAssertTrue(second.allSatisfy { (0...1).contains($0) })
                XCTAssertEqual(first + second, render(makeDuck(), count: first.count + second.count))
            }
        }
    }

    func testFlushCancelsFutureTriggersOnly() {
        let duck = FxDuck(sampleRate: 48000)
        duck.trig(frame: 10, attack: 5, release: 10, curve: 100)
        duck.trig(frame: 900, attack: 5, release: 10, curve: 0)
        let first = render(duck, count: 300)
        XCTAssertGreaterThan(first[299], 0)
        duck.flush()
        let tail = render(duck, from: 300, count: 1000)
        XCTAssertGreaterThan(tail[0], 0)
        XCTAssertTrue(tail[430...].allSatisfy { $0 == 0 })
    }
}
