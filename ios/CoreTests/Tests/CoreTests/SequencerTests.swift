import XCTest
@testable import Core

final class SequencerTests: XCTestCase {
    /// Прогнать ядро на `frames` кадров блоками по block; вернуть левый канал и сообщения секвенсора.
    private func run(_ core: AudioCore, frames: Int, block: Int = 256) -> (audio: [Float], out: [SeqOut]) {
        var audio = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: block)
        var out: [SeqOut] = []
        var pos = 0
        while pos < frames {
            let n = min(block, frames - pos)
            audio.withUnsafeMutableBufferPointer { a in
                right.withUnsafeMutableBufferPointer { r in
                    core.render(frames: n, left: a.baseAddress! + pos, right: r.baseAddress!)
                }
            }
            while let e = core.sequencer.out.pop() { out.append(e) }
            pos += n
        }
        return (audio, out)
    }

    private func trigs(_ out: [SeqOut], track: Int = 0) -> [Int64] {
        return out.compactMap { if case .trig(let t, let f) = $0, t == track { return f } else { return nil } }
    }

    private func project(_ edit: (inout Project) -> Void) -> Project {
        var p = Project()
        edit(&p)
        return p
    }

    func testStepsAreSampleAccurate() {
        let core = AudioCore()
        core.publish(project { p in
            for s in stride(from: 0, to: 16, by: 4) { p.tracks[0].pages[0][s].on = true }
        })
        core.events.push(.play(true))
        let r = run(core, frames: 48000 * 2 + 100, block: 128)
        // 120 BPM: шаг 1/16 = 6000 кадров, триги на 0, 4, 8, 12, 16… → каждые 24000 кадров.
        XCTAssertEqual(trigs(r.out), [0, 24000, 48000, 72000, 96000])
    }

    /// MIDI-клок (S13e): старт в заданном кадре; фаза шагов подтягивается к тикам клока на 25 % за шаг.
    func testClockStartAndPhase() {
        let core = AudioCore()
        core.publish(project { p in
            for s in 0..<16 { p.tracks[0].pages[0][s].on = true }
        })
        core.events.push(.playAt(frame: 1000))
        // Клок на 300 кадров позже своей сетки: шаг k — в 1300 + 6000·k.
        var trigList: [Int64] = []
        var pos = 0
        var sent = -1
        var left = [Float](repeating: 0, count: 256)
        var right = [Float](repeating: 0, count: 256)
        while pos < 6000 * 40 {
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in core.render(frames: 256, left: l.baseAddress!, right: r.baseAddress!) }
            }
            while let e = core.sequencer.out.pop() { if case .trig(_, let f) = e { trigList.append(f) } }
            // Как в приложении: поправка — один раз на шаг.
            let k: Int = core.sequencer.clock.read().nextTick
            if k != sent {
                core.events.push(.clockPhase(step: k, frame: Double(1300 + 6000 * k)))
                sent = k
            }
            pos += 256
        }
        // Шаг 0 — в кадре старта (с первой поправкой — на четверть ближе к клоку).
        XCTAssertEqual(trigList.first, 1075)
        // Через 30 шагов ошибка — меньше 2 кадров.
        XCTAssertEqual(Double(trigList[30]), Double(1300 + 6000 * 30), accuracy: 2)
        XCTAssertEqual(Double(trigList[39]), Double(1300 + 6000 * 39), accuracy: 2)
        // Старт далеко в прошлом — не раньше 0,9 шага (опаздывает только шаг 0).
        let late = AudioCore()
        late.publish(project { p in p.tracks[0].pages[0][0].on = true })
        _ = run(late, frames: 48000)
        late.events.push(.playAt(frame: 0))
        let r = run(late, frames: 512)
        XCTAssertEqual(trigs(r.out).first, 48000 - 5400)
    }

    func testClockOffsetRetimesAPlayingSequence() {
        let core = AudioCore()
        core.publish(project { p in
            for s in 0..<16 { p.tracks[0].pages[0][s].on = true }
        })
        core.events.push(.play(true))
        XCTAssertEqual(trigs(run(core, frames: 2000, block: 128).out), [0])
        core.events.push(.clockOffset(seconds: 0.025))
        XCTAssertEqual(trigs(run(core, frames: 6000, block: 128).out), [7200])
        core.events.push(.clockOffset(seconds: -0.2))
        XCTAssertEqual(trigs(run(core, frames: 6010, block: 128).out), [8000, 14000])
    }

    func testMetronomeClickStartsOnBeat() {
        let core = AudioCore()
        core.publish(Project())
        core.events.push(.metronome(true))
        core.events.push(.play(true))
        let r = run(core, frames: 30000, block: 256)
        XCTAssertNotEqual(r.audio[1], 0, "первый щелчок — сразу")
        // Тишина: Delay, как в вебе, добавляет 1e-18 против денормалов (ниже −240 dB).
        XCTAssertEqual(r.audio[23999], 0, accuracy: 1e-12, "между щелчками тишина")
        XCTAssertNotEqual(r.audio[24001], 0, "вторая доля — ровно на 24000")
        // Акцент (начало такта) громче обычной доли.
        let first = r.audio[0..<200].map(abs).max()!
        let second = r.audio[24000..<24200].map(abs).max()!
        XCTAssertGreaterThan(first, second)
    }

    func testRatchetAndSwing() {
        let core = AudioCore()
        core.publish(project { p in
            p.tracks[0].pages[0][0].on = true
            p.tracks[0].pages[0][0].locks["ratchet"] = 3 // 4 удара
            p.tracks[0].pages[0][1].on = true
            p.tracks[0].params["swing"] = 75
        })
        core.events.push(.play(true))
        let r = run(core, frames: 12000)
        // Рэтчет 4 на шаге 0: через 1500; свинг 75 % — нечётный шаг позже на половину шага (3000).
        XCTAssertEqual(trigs(r.out), [0, 1500, 3000, 4500, 9000])
    }

    /// S12: Swing — значение дорожки; p-lock swing на шаге (старый проект до миграции) не действует.
    func testSwingIgnoresStepLock() {
        let core = AudioCore()
        core.publish(project { p in
            p.tracks[0].pages[0][0].on = true
            p.tracks[0].pages[0][1].on = true
            p.tracks[0].pages[0][1].locks["swing"] = 75
        })
        core.events.push(.play(true))
        let r = run(core, frames: 12000)
        XCTAssertEqual(trigs(r.out), [0, 6000])
    }

    /// Версия 3 (S12): p-lock swing и назначения LFO/ENV на swing снимаются, значение дорожки остаётся.
    func testSwingMigration() throws {
        var p = Project()
        p.version = 2
        p.tracks[0].params["swing"] = 66
        p.tracks[0].assigns["swing"] = ModAssign(lfo: 1, amount: 0.5)
        p.tracks[0].assigns["pan"] = ModAssign(lfo: 2, amount: 0.3)
        p.tracks[0].pages[0][3].locks = ["swing": 70, "level": 90]
        p.tracks[0].pages[0][3].soundLocks = ["swing", "level"]
        p.repair()
        XCTAssertEqual(p.version, 12)
        XCTAssertEqual(p.tracks[0].params["swing"], 66)
        XCTAssertNil(p.tracks[0].assigns["swing"])
        XCTAssertNotNil(p.tracks[0].assigns["pan"])
        XCTAssertEqual(p.tracks[0].pages[0][3].locks, ["level": 90], "p-lock Velocity (level) остаётся")
        XCTAssertEqual(p.tracks[0].pages[0][3].soundLocks, ["level"])
        XCTAssertEqual(Project().version, 12)
    }

    func testChanceZeroNeverPlays() {
        let core = AudioCore()
        core.publish(project { p in
            p.tracks[0].pages[0][0].on = true
            p.tracks[0].pages[0][0].locks["prob"] = 0
            p.tracks[1].pages[0][0].on = true
        })
        core.events.push(.play(true))
        let r = run(core, frames: 48000 * 4)
        XCTAssertEqual(trigs(r.out, track: 0).count, 0)
        XCTAssertEqual(trigs(r.out, track: 1).count, 2)
    }

    /// Смена темпа на ходу: новый темп — со следующего шага, доля не прыгает.
    func testTempoChangeKeepsPhase() {
        let core = AudioCore()
        core.publish(project { p in
            for s in 0..<16 { p.tracks[0].pages[0][s].on = true }
        })
        core.events.push(.play(true))
        var r = run(core, frames: 13000) // шаги 0, 1, 2 (на 0, 6000, 12000)
        XCTAssertEqual(trigs(r.out), [0, 6000, 12000])
        core.events.push(.tempo(60))
        r = run(core, frames: 24000)
        // Шаг 3 — через 6000 после шага 2 по прежнему темпу (он уже назначен), дальше — по 12000.
        XCTAssertEqual(trigs(r.out), [18000, 30000])
    }

    func testPatternLengthAndPages() {
        var t = Track(index: 0)
        t.pages = [Track.emptyPage(), Track.emptyPage(), Track.emptyPage()]
        t.playTo = 2
        t.length = 40
        XCTAssertEqual(t.playLen, 40)
        XCTAssertEqual(t.playIndex(39), 39)
        XCTAssertEqual(t.playIndex(40), 0)
        t.playTo = 1
        XCTAssertEqual(t.playLen, 32)
        t.playFrom = 2
        t.playTo = 2
        XCTAssertEqual(t.playLen, 8)
        XCTAssertEqual(t.playIndex(9), 33)
        XCTAssertTrue(t.outside(2 * 16 + 8))
        // Снимок для колбэка считает так же.
        var p = Project()
        p.tracks[0] = t
        let snap = SeqSnapshot(p)
        XCTAssertEqual(snap.data.playLen(0), 8)
        XCTAssertEqual(snap.data.playIndex(0, 9), 33)
    }

    func testStopClearsAndRestartsFromStepZero() {
        let core = AudioCore()
        core.publish(project { p in p.tracks[0].pages[0][0].on = true })
        core.events.push(.play(true))
        _ = run(core, frames: 10000)
        core.events.push(.play(false))
        let quiet = run(core, frames: 100000)
        XCTAssertEqual(trigs(quiet.out).count, 0)
        core.events.push(.play(true))
        let again = run(core, frames: 1000)
        XCTAssertEqual(trigs(again.out), [110000], "первый шаг — в первом кадре блока после PLAY")
    }

    func testSnapshotsAreReleased() {
        let before = SeqSnapshot.liveCount
        let core = AudioCore()
        for k in 0..<10 {
            var p = Project()
            p.tracks[0].pages[0][k].on = true
            core.publish(p)
            _ = run(core, frames: 256)
        }
        // Прежние снимки держатся keepAlive секунд (их сэмплы могут дочитывать гаснущие голоса).
        core.releaseRetired()
        XCTAssertGreaterThan(SeqSnapshot.liveCount - before, 1)
        core.releaseRetired(now: Date.timeIntervalSinceReferenceDate + 10)
        XCTAssertEqual(SeqSnapshot.liveCount - before, 1, "в памяти только текущий снимок")
        XCTAssertEqual(Params.noteName(48), "C3")
        XCTAssertEqual(Params.noteName(37), "C#2")
    }

    /// Последовательности MIX и MST: идут с PLAY с первого шага по своей длине; p-lock громкости на шаге MIX действует,
    /// пока шаг играет.
    func testChannelSequences() {
        let core = AudioCore()
        core.publish(project { p in
            p.chanSeqs[Project.mixSeq].length = 4
            p.chanSeqs[Project.mixSeq].setLock(1, "mix.vol2", -6)
            p.chanSeqs[Project.mstSeq].length = 3
        })
        core.events.push(.play(true))
        var mixPos: [Int] = []
        var mstPos: [Int] = []
        var masks: [UInt16] = []
        var gains: [Float] = []
        for _ in 0..<6 {
            let r = run(core, frames: 6000, block: 250)
            for e in r.out {
                guard case .step(let t, let pos) = e else { continue }
                if t == SeqData.maxTracks + Project.mixSeq { mixPos.append(pos) }
                if t == SeqData.maxTracks + Project.mstSeq { mstPos.append(pos) }
            }
            masks.append(core.sequencer.mixLockMask.pointee)
            gains.append(core.sequencer.mixLockGain[1])
        }
        XCTAssertEqual(mixPos, [0, 1, 2, 3, 0, 1])
        XCTAssertEqual(mstPos, [0, 1, 2, 0, 1, 2])
        XCTAssertEqual(masks, [0, 2, 0, 0, 0, 2])
        XCTAssertEqual(gains[1], Float(Params.volGain(-6)), accuracy: 1e-6)
        core.events.push(.play(false))
        _ = run(core, frames: 256)
        XCTAssertEqual(core.sequencer.mixLockMask.pointee, 0, "стоп — p-lock снят")
    }

    /// P-lock громкостей на шагах MIX переезжают с дорожками (удаление, перестановка).
    func testMixLocksFollowTracks() {
        var p = Project()
        for _ in 0..<2 { p.addTrack() }
        p.chanSeqs[Project.mixSeq].setLock(0, "mix.vol3", -1)
        p.chanSeqs[Project.mixSeq].setLock(0, "mix.vol5", -2)
        p.chanSeqs[Project.mixSeq].setLock(0, "mix.vol9", -3)
        p.deleteTrack(2)
        XCTAssertEqual(p.chanSeqs[Project.mixSeq].step(0)?.locks, ["mix.vol4": -2, "mix.vol8": -3])
        p.moveTrack(3, 0)
        XCTAssertEqual(p.chanSeqs[Project.mixSeq].step(0)?.locks, ["mix.vol1": -2, "mix.vol8": -3])
        p.moveTrack(0, 7)
        XCTAssertEqual(p.chanSeqs[Project.mixSeq].step(0)?.locks, ["mix.vol8": -2, "mix.vol7": -3])
    }
}
