import XCTest
@testable import Core

final class EngineWidthTests: XCTestCase {
    private static let table = WtTable.builtin("BASIC")
    private static let stereo = SampleData(left: (0..<48000).map { i in
        Float(0.32 * sin(Double(i) * 0.019) + 0.25 * sin(Double(i) * 0.11))
    }, right: (0..<48000).map { i in
        Float(0.26 * sin(Double(i) * 0.019) + 0.25 * cos(Double(i) * 0.109))
    })

    private func voice(_ engine: Int, width: Double?, pan: Double, unison: Double = 90,
                       setup: (inout Track) -> Void = { _ in }) -> (AudioCore, Project) {
        let core = AudioCore(master: false)
        core.installSynth()
        var p = Project()
        p.tracks[0].setSynth(engine)
        p.tracks[0].vol = 0
        p.tracks[0].params["width"] = width
        p.tracks[0].params["pan"] = pan
        if engine == Jambo.wtable {
            p.tracks[0].params["morph"] = unison
            p.tracks[0].params["p4"] = 50
            p.tracks[0].table = "test"
        }
        if engine == Jambo.granular { p.tracks[0].grain = "grain" }
        setup(&p.tracks[0])
        publish(p, to: core)
        core.events.push(.noteOn(track: 0, note: 36, id: 1, velocity: 1))
        return (core, p)
    }

    private func publish(_ p: Project, to core: AudioCore) {
        core.publish(p, samples: ["grain": Self.stereo], tables: ["test": Self.table])
    }

    private func render(_ c: AudioCore, blocks: Int = 32) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: 256), r = l
        var left: [Float] = [], right: [Float] = []
        for _ in 0..<blocks {
            c.render(frames: 256, left: &l, right: &r)
            left += l
            right += r
        }
        return (left, right)
    }

    private func rms(_ values: [Float]) -> Double {
        sqrt(values.reduce(0) { $0 + Double($1) * Double($1) } / Double(values.count))
    }

    func testWidthAndPanForEveryChangedEngine() {
        for (engine, unison) in [(Jambo.drum, 10.0), (Jambo.sub, 10), (Jambo.wtable, 10),
                                 (Jambo.wtable, 30), (Jambo.wtable, 50), (Jambo.wtable, 70), (Jambo.wtable, 90), (Jambo.texture, 10), (Jambo.granular, 10)] {
            for pan in [-64.0, -32, 0, 32, 63] {
                let base = render(voice(engine, width: nil, pan: pan, unison: unison).0)
                let zero = render(voice(engine, width: 0, pan: pan, unison: unison).0)
                XCTAssertEqual(base.l, zero.l)
                XCTAssertEqual(base.r, zero.r)
                let baseMid = zip(base.l, base.r).map(+)
                let baseSide = rms(zip(base.l, base.r).map(-))
                var halfSide = 0.0
                for width in [50.0, 100] {
                    let output = render(voice(engine, width: width, pan: pan, unison: unison).0)
                    let mid = zip(output.l, output.r).map(+)
                    let side = rms(zip(output.l, output.r).map(-))
                    let name = "engine \(engine) unison \(unison), PAN \(pan), WIDTH \(width)"
                    XCTAssertTrue(output.l.allSatisfy(\.isFinite) && output.r.allSatisfy(\.isFinite), name)
                    let midRatio = rms(mid) / rms(baseMid)
                    XCTAssertLessThan(abs(20 * log10(midRatio)), 1.25, name)
                    if !Jambo.stereo(engine) || pan == 0 || pan == -64 {
                        XCTAssertLessThan(rms(zip(mid, baseMid).map(-)), 2e-6, name)
                    }
                    let stereoPower = hypot(rms(output.l), rms(output.r))
                    let basePower = hypot(rms(base.l), rms(base.r))
                    XCTAssertLessThan(abs(20 * log10(stereoPower / basePower)), 2, name)
                    if pan == 0 {
                        XCTAssertGreaterThan(side, baseSide + 1e-5, name)
                        if width == 50 { halfSide = side }
                        else { XCTAssertGreaterThan(side, halfSide, name) }
                    }
                }
            }
        }
    }

    func testBassFundamentalsStayInTheMiddle() {
        func mag(_ x: [Float], frequency: Double) -> Double {
            var re = 0.0, im = 0.0
            for i in 4096..<x.count {
                let angle = 2 * Double.pi * frequency * Double(i) / 48000
                re += Double(x[i]) * cos(angle)
                im += Double(x[i]) * sin(angle)
            }
            return hypot(re, im)
        }
        for engine in [Jambo.drum, Jambo.sub] {
            let c = voice(engine, width: 100, pan: 0) { t in
                t.params["harm"] = 0            // KICK 30 Hz / SUB sine mains
                t.params["timbre"] = engine == Jambo.sub ? 100 : 0
                t.params["morph"] = 0
                t.params["p4"] = 0
            }.0
            let output = render(c, blocks: 128)
            let f0 = engine == Jambo.drum ? 30 : 440 * pow(2, (36.0 - 69) / 12) / 2
            let ratio = mag(zip(output.l, output.r).map(-), frequency: f0) /
                mag(zip(output.l, output.r).map(+), frequency: f0)
            let db = 20 * log10(ratio)
            print(String(format: "Engine %d side at %.1f Hz: %.1f dB relative to mid", engine, f0, db))
            XCTAssertLessThan(db, -32)
        }
    }

    func testWidthChangeStartsSmoothlyAndReturnsToZero() {
        for engine in [Jambo.drum, Jambo.sub, Jambo.wtable, Jambo.texture, Jambo.granular] {
            let (c, p) = voice(engine, width: 0, pan: 0)
            let dry = voice(engine, width: 0, pan: 0).0
            _ = render(c, blocks: 8)
            _ = render(dry, blocks: 8)
            var changed = p
            changed.tracks[0].params["width"] = 100
            publish(changed, to: c)
            let transition = render(c, blocks: 1)
            let original = render(dry, blocks: 1)
            XCTAssertLessThan(abs(transition.l[0] - original.l[0]), 3e-4, "engine \(engine)")
            publish(p, to: c)
            _ = render(c, blocks: 168)
            _ = render(dry, blocks: 168)
            let back = render(c, blocks: 2)
            let expected = render(dry, blocks: 2)
            XCTAssertLessThan(rms(zip(back.l, expected.l).map(-)), 2e-6, "engine \(engine)")
            XCTAssertLessThan(rms(zip(back.r, expected.r).map(-)), 2e-6, "engine \(engine)")
        }
    }
}
