import XCTest
@testable import Core

/// Посылы дорожек, шины эффектов, Sidechain и p-lock FX играющих шагов (S4b).
final class FxRoutingTests: XCTestCase {
    private func render(_ core: AudioCore, frames: Int) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        var pos = 0
        var bl = [Float](repeating: 0, count: 256)
        var br = [Float](repeating: 0, count: 256)
        while pos < frames {
            let n = min(256, frames - pos)
            core.render(frames: n, left: &bl, right: &br)
            for i in 0..<n {
                l[pos + i] = bl[i]
                r[pos + i] = br[i]
            }
            pos += n
        }
        return (l, r)
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        let s = x.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(s / Double(max(1, x.count)))
    }

    /// Шум 0,1 с (моно).
    private func burst() -> SampleData {
        var rnd = FxRandom(5)
        return SampleData(left: (0..<4800).map { _ in Float(rnd.next() * 2 - 1) * 0.5 }, right: nil)
    }

    private func project(sends: [String: Double]) -> Project {
        var p = Project()
        p.tracks[0].addSamples(["k"])
        p.tracks[0].vol = 0
        for (id, v) in sends { p.tracks[0].params[id] = v }
        return p
    }

    /// Хвост после конца ноты есть только с посылом (Reverb, Delay, Drive — у Drive хвоста нет, зато сигнал громче).
    func testSendsReachEffects() {
        func tail(_ sends: [String: Double]) -> Double {
            let core = AudioCore(master: false)
            core.publish(project(sends: sends), samples: ["k": burst()])
            core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
            let o = render(core, frames: 30000)
            return rms(o.l[12000..<30000])
        }
        XCTAssertLessThan(tail([:]), 1e-6, "без посылов — тишина после ноты")
        XCTAssertGreaterThan(tail(["reverb": 100]), 1e-3, "хвост реверба")
        XCTAssertGreaterThan(tail(["delay": 100]), 1e-3, "повторы дилея (1/8 при 120 BPM — 0,25 с)")
    }

    func testDelayFeedsReverbWithNoDirectReverbSend() {
        func output(serial: Bool) -> [Float] {
            let core = AudioCore(master: false)
            core.publish(project(sends: ["delay": 100]), samples: ["k": burst()], delayIntoReverb: serial)
            core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
            return render(core, frames: 30000).l
        }
        let parallel = output(serial: false)
        let serial = output(serial: true)
        let wet = zip(serial, parallel).map { $0 - $1 }
        XCTAssertLessThan(rms(wet[0..<10000]), 1e-6)
        XCTAssertGreaterThan(rms(wet[16000..<30000]), 1e-4)
        var settings = AppSettings()
        XCTAssertFalse(settings.delayIntoReverb)
        settings.delayIntoReverb = true
        XCTAssertTrue(AppSettings.decode(settings.encode()).delayIntoReverb)
    }

    /// Посылы — после громкости и mute: заглушённая дорожка в эффекты не посылает.
    func testMutedTrackDoesNotSend() {
        let core = AudioCore(master: false)
        var p = project(sends: ["reverb": 100])
        p.tracks[0].mute = true
        core.publish(p, samples: ["k": burst()])
        core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
        let o = render(core, frames: 30000)
        XCTAssertLessThan(rms(o.l[0..<30000]), 1e-5)
    }

    /// Sidechain: нота источника (дорожка 1, заглушена) приглушает дорожку 2 и отпускает за RELEASE.
    func testSidechainDucksOtherTrack() {
        let core = AudioCore(master: false)
        var p = Project()
        p.tracks[0].addSamples(["k"])
        p.tracks[0].mute = true
        p.tracks[1].addSamples(["dc"])
        p.tracks[1].vol = 0
        p.tracks[1].params["sidechain"] = 100
        p.fx["sc.source"] = 0
        p.fx["sc.attack"] = 5
        p.fx["sc.release"] = 150
        core.publish(p, samples: ["k": burst(), "dc": SampleData(left: [Float](repeating: 1, count: 96000), right: nil)])
        core.events.push(.noteOn(track: 1, note: 48, id: 1, velocity: 1))
        var o = render(core, frames: 4800)
        let level = o.l[4700]
        XCTAssertGreaterThan(level, 0.5)
        core.events.push(.noteOn(track: 0, note: 48, id: 2, velocity: 1))
        o = render(core, frames: 9600 + 4800)
        // ATTACK 5 мс (240 кадров) — полное приглушение; через ATTACK + RELEASE (≈ 7440) — уровень вернулся.
        XCTAssertLessThan(o.l[400], level * 0.05, "приглушена")
        XCTAssertEqual(o.l[9000], level, accuracy: 0.01, "вернулась")
    }

    func testFastDuckOnSubAndAnalogUsesTheSameEnvelope() {
        var envelopes: [[Float]] = []
        for engine in [Jambo.sub, Jambo.analog] {
            let core = AudioCore(master: false)
            core.installSynth()
            var p = Project()
            p.tracks[0].addSamples(["k"])
            p.tracks[0].mute = true
            p.tracks[1].setSynth(engine)
            p.tracks[1].vol = 0
            p.tracks[1].params["sidechain"] = 100
            p.fx["sc.attack"] = 0.1
            p.fx["sc.release"] = 10
            p.fx["sc.curve"] = 100
            core.publish(p, samples: ["k": burst()])
            core.events.push(.noteOn(track: 1, note: 36, id: 1, velocity: 1))
            let before = render(core, frames: 4800).l
            XCTAssertGreaterThan(rms(before[4000..<4800]), 0.01)
            core.events.push(.noteOn(track: 0, note: 48, id: 2, velocity: 1))
            var envelope: [Float] = []
            for _ in 0..<4 {
                let out = render(core, frames: 256)
                for i in 0..<256 {
                    let e = core.fx.e[i]
                    if e == 1 { XCTAssertEqual(out.l[i], 0, accuracy: 0.001) }
                    envelope.append(e)
                }
            }
            XCTAssertEqual(envelope.max(), 1)
            XCTAssertEqual(envelope.last, 0)
            envelopes.append(envelope)
        }
        XCTAssertEqual(envelopes[0], envelopes[1])
    }

    /// Sidechain от паттерна (игра секвенсора): источник с тригом на шаге 1 приглушает вторую дорожку — и звучащий, и
    /// заглушённый (mute), и с MIDI OUT (его ноты уходят на устройство, свой звук молчит), и с MIDI OUT заглушённый.
    func testSidechainFromPatternMutedAndMidi() {
        for mode in ["open", "mute", "midi", "midi+mute"] {
            let core = AudioCore(master: false)
            var p = Project()
            p.tracks[0].addSamples(["k"])
            p.tracks[0].pages[0][0].on = true
            if mode.contains("mute") { p.tracks[0].mute = true }
            if mode.hasPrefix("midi") { p.tracks[0].midi.outDevice = 1 }
            p.tracks[1].addSamples(["dc"])
            p.tracks[1].vol = 0
            p.tracks[1].params["sidechain"] = 100
            p.fx["sc.source"] = 0
            p.fx["sc.attack"] = 1
            p.fx["sc.release"] = 400
            core.publish(p, samples: ["k": burst(), "dc": SampleData(left: [Float](repeating: 1, count: 480000), right: nil)])
            core.events.push(.noteOn(track: 1, note: 48, id: 1, velocity: 1))
            let before = render(core, frames: 2400).l[2300]
            XCTAssertGreaterThan(before, 0.5, mode)
            core.events.push(.play(true))
            let o = render(core, frames: 4800)
            let low = o.l[600...2400].min() ?? 1
            XCTAssertLessThan(low, before * 0.3, "\(mode): дорожка 2 приглушена тригом источника")
        }
    }

    /// P-lock FX играющего шага (любой дорожки) действует на время шага.
    func testFxLockWhileStepPlays() {
        let core = AudioCore(master: false)
        var p = Project()
        p.tracks[0].pages[0][0].locks["rev.size"] = 10
        core.publish(p)
        core.events.push(.play(true))
        _ = render(core, frames: 512)
        XCTAssertEqual(core.fx.live[FxRack.revSize], 10, accuracy: 1e-6, "шаг 1 с p-lock")
        let c: Int = Params.fxCount
        XCTAssertEqual(core.fx.tlive[FxRack.revSize], 10, accuracy: 1e-6, "p-lock — на эффект своей дорожки")
        XCTAssertEqual(core.fx.tlive[c + FxRack.revSize], 30, accuracy: 1e-6, "у другой дорожки — значение клипа")
        _ = render(core, frames: 6000)
        XCTAssertEqual(core.fx.live[FxRack.revSize], 30, accuracy: 1e-6, "шаг 2 — значение клипа (по умолчанию 30 %)")
        XCTAssertEqual(Params.fxDefaults()["rev.decay"], 1.5)
        XCTAssertEqual(core.fx.live[FxRack.revHpf], Params.revHpfNew, accuracy: 1e-6, "новый проект — LOW CUT 120 Гц")
    }

    /// Покой (S14b): без входа Reverb и Delay засыпают после хвоста (ниже −120 dB), новый посыл будит их; звук хвоста
    /// до засыпания — как обычно.
    func testReverbAndDelaySleepAndWake() {
        let core = AudioCore(master: false)
        core.publish(project(sends: ["reverb": 100, "delay": 100]), samples: ["k": burst()])
        XCTAssertTrue(core.fx.revIdle(0), "до первого посыла эффекты дорожки спят")
        core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
        var o = render(core, frames: 24000)
        XCTAssertGreaterThan(rms(o.l[4800..<24000]), 1e-3, "хвост звучит")
        XCTAssertFalse(core.fx.revIdle(0))
        core.events.push(.noteOff(track: 0, id: 1))
        // Reverb Decay 1,5 с: до −120 dB — около 3 с, затем 1 с тишины; Delay — до затухания повторов и 6,5 с.
        _ = render(core, frames: 48000 * 8)
        XCTAssertTrue(core.fx.revIdle(0), "Reverb спит")
        _ = render(core, frames: 48000 * 12)
        XCTAssertTrue(core.fx.dlyIdle(0), "Delay спит")
        o = render(core, frames: 4800)
        XCTAssertEqual(o.l.reduce(Float(0)) { max($0, abs($1)) }, 0, "тишина")
        core.events.push(.noteOn(track: 0, note: 48, id: 2, velocity: 1))
        o = render(core, frames: 24000)
        XCTAssertFalse(core.fx.revIdle(0), "посыл будит Reverb")
        XCTAssertFalse(core.fx.dlyIdle(0), "посыл будит Delay")
        XCTAssertGreaterThan(rms(o.l[4800..<24000]), 1e-3)
    }

    /// Эффекты дорожек (17.11): значения — FX клипа, который играет на дорожке; у клипа без своих — общие; Reverb одной
    /// дорожки не звучит на другой.
    func testTrackFxFromPlayingClip() {
        let core = AudioCore(master: false)
        var p = project(sends: ["reverb": 100])
        p.tracks[0].clips[0]?.fx = ["rev.size": 80, "rev.decay": 4]
        p.fx["rev.size"] = 20
        core.publish(p, samples: ["k": burst()])
        core.events.push(.play(true))
        _ = render(core, frames: 512)
        let c: Int = Params.fxCount
        XCTAssertEqual(core.fx.tlive[FxRack.revSize], 80, accuracy: 1e-6, "дорожка 1 — FX своего клипа")
        XCTAssertEqual(core.fx.tlive[FxRack.revDecay], 4, accuracy: 1e-6)
        XCTAssertEqual(core.fx.tlive[c + FxRack.revSize], 20, accuracy: 1e-6, "дорожка 2 — общие FX")
        core.events.push(.noteOn(track: 0, note: 48, id: 1, velocity: 1))
        _ = render(core, frames: 4800)
        XCTAssertFalse(core.fx.revIdle(0), "Reverb дорожки 1 звучит")
        XCTAssertTrue(core.fx.revIdle(1), "Reverb дорожки 2 спит — посыла нет")
    }
}
