import XCTest
@testable import Core

final class DiodeLevelTests: XCTestCase {
    private let sr = 48000.0

    // Real pre-filter SUB oscillator, including PolyBLEP and decimation. Each filter gets
    // an identical copy. Leave SUB, FAT and GRIT at zero to isolate the main waveform.
    private func oscillator(_ wave: Double, note: Double = 45, rate: Double = 48000) -> [Float] {
        let voice = JamboVoice(tables: JamboTables(), sampleRate: rate)
        voice.trigger(engine: Jambo.sub, note: note, wave, 0, 0, 0, decay: 1, now: 0, tau: 0)
        var audio = [Float](repeating: 0, count: Int(rate * 0.75))
        audio.withUnsafeMutableBufferPointer {
            voice.render($0.baseAddress!, $0.count, driftRatio: 1)
        }
        return audio
    }

    private func levels(_ audio: [Float]) -> (rms: Double, peak: Double) {
        let steady = audio.suffix(audio.count * 2 / 3)
        let energy = steady.reduce(0.0) { $0 + Double($1) * Double($1) }
        return (sqrt(energy / Double(steady.count)), Double(steady.map(abs).max()!))
    }

    private func outputs(_ dry: [Float], hz: Double, q: Double) -> [[Float]] {
        var coeff = Biquad()
        coeff.set(type: -1, hz: hz, qDb: q, sampleRate: sr)
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
        let lp = dry.map { x in
            let feedforward = coeff.b0 * x + coeff.b1 * x1 + coeff.b2 * x2
            let y = feedforward - coeff.a1 * y1 - coeff.a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            return y
        }
        var lad = dry, dio = dry
        lad.withUnsafeMutableBufferPointer {
            LadderFilter(slots: 1).run(0, $0.baseAddress!, $0.count, hz0: hz, hz1: hz, qDb: q,
                                       grit: 0, sr: sr, fq: 1, dfq: 0)
        }
        dio.withUnsafeMutableBufferPointer {
            DiodeLadder(slots: 1).run(0, $0.baseAddress!, $0.count, hz0: hz, hz1: hz, q0: q, q1: q,
                                      sr: sr, mix: 1, mixStep: 0)
        }
        return [lp, lad, dio]
    }

    func testLevelMatrix() {
        let report = ProcessInfo.processInfo.environment["JAMBO_DIO_LEVELS"] == "1"
        if report { print("wave,hz,reso,LP_rms,LP_peak,LAD_rms,LAD_peak,DIO_rms,DIO_peak") }
        for (name, wave) in [("saw", 2.0 / 3), ("square", 1.0)] {
            let dry = oscillator(wave)
            for hz in [120.0, 450, 1800, 8000] {
                for reso in [0, 50.0, 100] {
                    let measured = outputs(dry, hz: hz, q: 0.7 + 0.18 * reso).map(levels)
                    let (rms, peak) = measured[2]
                    XCTAssertTrue(rms.isFinite && rms > 0)
                    XCTAssertLessThan(peak, 1, "\(name), \(hz) Hz, Resonance \(reso)%")
                    if report {
                        let db = measured.flatMap { [$0.rms, $0.peak] }
                            .map { String(format: "%.3f", 20 * log10($0)) }
                        print(([name, String(Int(hz)), String(Int(reso))] + db).joined(separator: ","))
                    }
                }
            }
        }
    }

    func testWideOpenSquareKeepsLimiterHeadroom() {
        // Максимальные пики на статической сетке были у нижних нот квадрата.
        for note in [24.0, 36.0] {
            let signal = oscillator(1, note: note)
            for resonance in [0.0, 0.1] {
                let peak = levels(outputs(signal, hz: 20_000, q: 0.7 + 18 * resonance)[2]).peak
                XCTAssertLessThan(peak, 0.85)
            }
        }
    }

    func testResonanceStillReducesBassAtVoiceLevel() {
        let signal = oscillator(1)
        let quietResonance = levels(outputs(signal, hz: 8000, q: 0.7)[2]).rms
        let mediumResonance = levels(outputs(signal, hz: 8000, q: 9.7)[2]).rms
        let highResonance = levels(outputs(signal, hz: 8000, q: 18.7)[2]).rms
        XCTAssertLessThan(mediumResonance, quietResonance * 0.8)
        XCTAssertLessThan(highResonance, mediumResonance * 0.88)
    }

    func testSmallSignalMatchesStinchcombeTransfer() {
        // Независимый расчёт полной H(s) из diode2, s = j·2fs·tan(πf/fs).
        // Эталон RC2 включает предел устойчивости петли и базовый выходной gain.
        // Убираем общую выходную поправку перед сравнением с моделью.
        let cases: [(cutoff: Double, resonance: Double, tone: Double, rc2DB: Double)] = [
            (20, 1, 7, -32.7785), (125, 0, 30, -16.1062), (125, 1, 30, -25.6478),
            (975.15, 0, 7, -20.7452), (975.15, 1, 7, -13.4598),
            (975.15, 0, 110, -3.5032), (975.15, 0.9, 110, -22.4441),
            (975.15, 1, 110, -24.0883), (975.15, 1, 1050, 2.2051),
            (2500, 1, 2600, 5.5043), (20000, 1, 17000, -20.0736),
            (20000, 0, 17000, -14.0535)
        ]
        let length = Int(sr)
        let amplitude = 1e-6
        for item in cases {
            let angle = 2 * Double.pi * item.tone / sr
            var signal = (0..<(3 * length)).map { Float(amplitude * sin(angle * Double($0))) }
            let filter = DiodeLadder(slots: 1)
            let q = 0.7 + 18 * item.resonance
            signal.withUnsafeMutableBufferPointer {
                filter.run(0, $0.baseAddress!, $0.count, hz0: item.cutoff, hz1: item.cutoff, q0: q, q1: q,
                           sr: sr, mix: 1, mixStep: 0)
            }
            var real = 0.0, imaginary = 0.0
            for (index, sample) in signal.suffix(length).enumerated() {
                let phase = angle * Double(index)
                real += Double(sample) * cos(phase)
                imaginary -= Double(sample) * sin(phase)
            }
            let measured = 20 * log10(2 * hypot(real, imaginary) / (sr * amplitude))
            let prewarped = sr * tan(.pi * item.cutoff / sr) / (.pi * pow(2, 0.25))
            let makeup = DiodeLadder.outputMakeup(cutoff: prewarped, resonance: item.resonance * item.resonance)
            XCTAssertEqual(measured - 20 * log10(makeup), item.rc2DB, accuracy: 0.025, "\(item)")
        }
    }

    func testOutputMakeupAtCutoffAndResonanceExtremes() {
        let closed = 17.0  // Примерно 20 Гц на шкале приложения.
        let mid = 400.0
        let open = 40_000.0
        for resonance in [0.0, 0.25, 1] {
            XCTAssertLessThanOrEqual(DiodeLadder.outputMakeup(cutoff: closed, resonance: resonance), 1)
        }
        let midGain = DiodeLadder.outputMakeup(cutoff: mid, resonance: 0)
        XCTAssertGreaterThan(midGain, 2)
        XCTAssertLessThan(DiodeLadder.outputMakeup(cutoff: open, resonance: 0), 1)
        for cutoff in [closed, mid, open] {
            let nearMax = DiodeLadder.outputMakeup(cutoff: cutoff, resonance: 0.99)
            let maxGain = DiodeLadder.outputMakeup(cutoff: cutoff, resonance: 1)
            XCTAssertGreaterThanOrEqual(maxGain, nearMax)
            XCTAssertLessThan(maxGain - nearMax, 0.001)
        }
    }

    func testCouplingBlocksDCAndClearsOnVoiceReset() {
        let filter = DiodeLadder(slots: 1)
        for right in [false, true] {
            var signal = [Float](repeating: 0.5, count: Int(3 * sr))
            signal.withUnsafeMutableBufferPointer {
                filter.run(0, $0.baseAddress!, $0.count, right: right, hz0: 975, hz1: 975, q0: 18.7, q1: 18.7,
                           sr: sr, mix: 1, mixStep: 0)
            }
            XCTAssertLessThan(signal.suffix(1024).map(abs).max()!, 1e-6)
        }
        filter.reset(0)
        for right in [false, true] {
            var silence = [Float](repeating: 0, count: 1024)
            silence.withUnsafeMutableBufferPointer {
                filter.run(0, $0.baseAddress!, $0.count, right: right, hz0: 650, hz1: 4000, q0: 18.7, q1: 18.7,
                           sr: sr, mix: 1, mixStep: 0)
            }
            XCTAssertTrue(silence.allSatisfy { $0 == 0 })
        }
    }

    func testVoiceResetClearsSmoothingOnBothChannels() {
        let reused = DiodeLadder(slots: 1)
        let fresh = DiodeLadder(slots: 1)
        let dry = Array(oscillator(1).prefix(512))
        for right in [false, true] {
            var previous = dry
            previous.withUnsafeMutableBufferPointer {
                reused.run(0, $0.baseAddress!, $0.count, right: right, hz0: 760, hz1: 760, q0: 18.7, q1: 18.7,
                           sr: sr, mix: 1, mixStep: 0)
            }
        }
        reused.reset(0)
        for right in [false, true] {
            var expected = dry
            var actual = dry
            expected.withUnsafeMutableBufferPointer {
                fresh.run(0, $0.baseAddress!, $0.count, right: right, hz0: 6000, hz1: 6000, q0: 0.7, q1: 0.7,
                          sr: sr, mix: 1, mixStep: 0)
            }
            actual.withUnsafeMutableBufferPointer {
                reused.run(0, $0.baseAddress!, $0.count, right: right, hz0: 6000, hz1: 6000, q0: 0.7, q1: 0.7,
                           sr: sr, mix: 1, mixStep: 0)
            }
            XCTAssertEqual(actual, expected)
        }
    }

    func testResonantPeaksAndSimultaneousModulationAtVoiceLevel() {
        let report = ProcessInfo.processInfo.environment["JAMBO_DIO_LEVELS"] == "1"
        let samplesPerBlock = 24
        var worstPeak: Float = 0, worstFixed: Float = 0
        for rate in [44100.0, 48000, 96000] {
            for note in [33.0, 45, 69, 81] {
                let fundamental = 440 * pow(2, (note - 69) / 12)
                for wave in [2.0 / 3, 1] {
                    let source = oscillator(wave, note: note, rate: rate)
                    for ratio in [0.5, 0.9, 1, 1.1, 2, 3, 5] {
                        var signal = source
                        let hz = fundamental * ratio
                        let filter = DiodeLadder(slots: 1)
                        signal.withUnsafeMutableBufferPointer {
                            filter.run(0, $0.baseAddress!, $0.count, hz0: hz, hz1: hz, q0: 18.7, q1: 18.7,
                                       sr: rate, mix: 1, mixStep: 0)
                        }
                        XCTAssertTrue(signal.allSatisfy(\.isFinite))
                        let peak = signal.map(abs).max()!
                        worstFixed = max(worstFixed, peak)
                    }

                    let filter = DiodeLadder(slots: 1)
                    // Include headroom for hotter voices (+1.94 dB over the SUB input).
                    var swept = source.map { $0 * 1.25 }
                    // Logarithmic sweep across the entire Cutoff range, with faster Resonance modulation.
                    swept.withUnsafeMutableBufferPointer { buffer in
                        var hz = 20.0, q = 0.7
                        for offset in stride(from: 0, to: buffer.count, by: samplesPerBlock) {
                            let count = min(samplesPerBlock, buffer.count - offset)
                            let time = Double(offset + count) / rate
                            let sweep = 0.5 - 0.5 * cos(2 * .pi * 6 * time)
                            let nextHz = Fmt.filterHz(100 * sweep)
                            let nextQ = 0.7 + 9 * (1 - cos(2 * .pi * 31 * time))
                            filter.run(0, buffer.baseAddress! + offset, count, hz0: hz, hz1: nextHz, q0: q, q1: nextQ,
                                       sr: rate, mix: 1, mixStep: 0)
                            hz = nextHz
                            q = nextQ
                        }
                    }
                    XCTAssertTrue(swept.allSatisfy(\.isFinite))
                    worstPeak = max(worstPeak, swept.map(abs).max()!)
                }
            }
        }
        if report { print("Stress peak \(worstFixed) (static), \(worstPeak) (sweep)") }
        XCTAssertLessThan(worstFixed, 1)
        XCTAssertLessThan(worstPeak, 1)
    }

    func testModulationIsContinuousAcrossRenderBlocks() {
        let size = 24
        var whole = Array(oscillator(2.0 / 3).dropFirst(2500).prefix(2 * size))
        var split = whole
        let startHz = 350.0, endHz = 3500.0
        // The filter interpolates the TPT coefficient and feedback, not raw Hz and Q.
        let meanTangent = (tan(.pi * startHz / sr) + tan(.pi * endHz / sr)) * 0.5
        let midHz = atan(meanTangent) * sr / .pi
        let midQ = 0.7 + 18 * sqrt(0.5)
        let uninterrupted = DiodeLadder(slots: 1)
        let chunked = DiodeLadder(slots: 1)
        whole.withUnsafeMutableBufferPointer {
            uninterrupted.run(0, $0.baseAddress!, $0.count, hz0: startHz, hz1: endHz, q0: 0.7, q1: 18.7,
                              sr: sr, mix: 1, mixStep: 0)
        }
        split.withUnsafeMutableBufferPointer {
            let samples = $0.baseAddress!
            chunked.run(0, samples, size, hz0: startHz, hz1: midHz, q0: 0.7, q1: midQ,
                        sr: sr, mix: 1, mixStep: 0)
            chunked.run(0, samples + size, size, hz0: midHz, hz1: endHz, q0: midQ, q1: 18.7,
                        sr: sr, mix: 1, mixStep: 0)
        }
        for (expected, actual) in zip(whole, split) {
            XCTAssertEqual(actual, expected, accuracy: 1e-6)
        }
    }
}
