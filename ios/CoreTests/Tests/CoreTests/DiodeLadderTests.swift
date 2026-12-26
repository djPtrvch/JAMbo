import XCTest
@testable import Core

final class DiodeLadderTests: XCTestCase {
    private let sr = 48000.0

    private func tone(_ hz: Double, _ count: Int, amp: Double = 0.005) -> [Float] {
        (0..<count).map { Float(amp * sin(2 * .pi * hz * Double($0) / sr)) }
    }

    private func gain(_ hz: Double, q: Double, amp: Double = 0.005) -> Double {
        let filter = DiodeLadder(slots: 1)
        var signal = tone(hz, 12000, amp: amp)
        signal.withUnsafeMutableBufferPointer {
            filter.run(0, $0.baseAddress!, $0.count, hz0: 1000, hz1: 1000, q0: q, q1: q,
                       sr: sr, mix: 1, mixStep: 0)
        }
        let power = signal.suffix(6000).reduce(0.0) { $0 + Double($1) * Double($1) } / 6000
        return 10 * log10(power / (amp * amp * 0.5))
    }

    func testResponseAndNonlinearResonance() {
        XCTAssertGreaterThan(gain(110, q: 0.7), -6)
        XCTAssertLessThan(gain(8000, q: 0.7), -55)
        XCTAssertGreaterThan(gain(1050, q: 18.7), gain(1050, q: 0.7) + 20)
        XCTAssertGreaterThan(gain(1050, q: 18.7), gain(2000, q: 18.7) + 15)
        XCTAssertLessThan(gain(1050, q: 18.7, amp: 0.85), gain(1050, q: 18.7) - 6)
    }

    func testFastSweepsAndStereoIsolation() {
        let filter = DiodeLadder(slots: 1)
        let signal = tone(215, 32, amp: 1)
        for q in Array(stride(from: 0.7, through: 18.7, by: 3)) + [18.7] {
            for _ in 0..<100 {
                var left = signal
                left.withUnsafeMutableBufferPointer {
                    filter.run(0, $0.baseAddress!, $0.count, hz0: 20, hz1: 20000, q0: q, q1: q,
                               sr: sr, mix: 1, mixStep: 0)
                    filter.run(0, $0.baseAddress!, $0.count, hz0: 20000, hz1: 20, q0: q, q1: q,
                               sr: sr, mix: 1, mixStep: 0)
                }
                XCTAssertTrue(left.allSatisfy { $0.isFinite && abs($0) < 6 })
            }
        }
        var right = [Float](repeating: 0, count: 512)
        right.withUnsafeMutableBufferPointer {
            filter.run(0, $0.baseAddress!, $0.count, right: true, hz0: 300, hz1: 5000, q0: 0.7, q1: 18.7,
                       sr: sr, mix: 1, mixStep: 0)
        }
        XCTAssertTrue(right.allSatisfy { $0 == 0 })
    }

    func testProjectPresetAndEngineRouting() throws {
        for engine in Jambo.drum...Jambo.granular {
            let key = SynthKey.key(engine)
            XCTAssertEqual(FilterType.next(FilterType.bp, sound: key), engine == Jambo.sub ? FilterType.lp : FilterType.diode)
        }
        let k = Params.filterTypeId
        var p = Project()
        p.tracks[0].setSynth(Jambo.sub)
        p.tracks[0].params[k] = Double(FilterType.diode)
        let proj = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(proj.tracks[0].params[k], 4)
        let preset = try XCTUnwrap(p.tracks[0].preset(named: "DIO"))
        let decoded = try JSONDecoder().decode(SynthPreset.self, from: JSONEncoder().encode(preset))
        XCTAssertEqual(decoded.value(k), 4)
        XCTAssertEqual(Biquad.knob(100, reso: 100, type: 4, ladder: false, diode: true).type, 4)
        XCTAssertEqual(Biquad.knob(100, reso: 100, type: 4, ladder: false).type, -1)
    }

    func testFilterSwitchCrossfadesOnHeldNote() {
        let cycle = [FilterType.lp, FilterType.ladder, FilterType.diode, FilterType.bp]
        let sequence = cycle + [cycle[0]] + cycle.reversed()
        var worst: Float = 0
        for cutoff in [27.0, 54, 82] {
            for resonance in [0.0, 80, 100] {
                for blockSize in [64, 256] {
                    var project = Project()
                    project.tracks[0].setSynth(Jambo.sub)
                    project.tracks[0].params["filter"] = cutoff
                    project.tracks[0].params["reso"] = resonance
                    let core = AudioCore(master: false)
                    core.installSynth()
                    core.publish(project)
                    core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
                    var left = [Float](repeating: 0, count: blockSize), right = left
                    var previous: (Float, Float) = (0, 0)
                    var peak: Float = 0
                    for (i, type) in (sequence + sequence).enumerated() {
                        project.tracks[0].params[Params.filterTypeId] = Double(type)
                        core.publish(project)
                        let blocks = i < sequence.count ? 4096 / blockSize : 1
                        for block in 0..<blocks {
                            core.render(frames: blockSize, left: &left, right: &right)
                            if block == 0 && i > 0 {
                                let jump = max(abs(left[0] - previous.0), abs(right[0] - previous.1))
                                worst = max(worst, jump)
                                XCTAssertLessThan(jump, 0.07, "Cutoff \(cutoff), Reso \(resonance), block \(blockSize), switch \(i)")
                            }
                            XCTAssertTrue(left.allSatisfy { $0.isFinite && abs($0) < 4 })
                            XCTAssertTrue(right.allSatisfy { $0.isFinite && abs($0) < 4 })
                            peak = max(peak, left.map(abs).max() ?? 0)
                            previous = (left[blockSize - 1], right[blockSize - 1])
                        }
                    }
                    XCTAssertGreaterThan(peak, 0.0001)
                }
            }
        }
        print("SUB filter switch: maximum boundary delta \(worst) FS")
    }
}
