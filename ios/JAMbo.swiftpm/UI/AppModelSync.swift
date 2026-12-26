import Core
import JAMboAudio
import Foundation

/// MIDI-клок (S13e): SEND — по таймеру UI (drain) планировщик ClockPlan ставит тики, Start и Stop на 100 мс вперёд,
/// MidiHost шлёт их с метками времени на выбранные выходы (CLOCK OUTPUTS). Моменты — когда слышен звук (время блока +
/// задержка выхода) + MIDI OFFSET. SEND и RECEIVE вместе (8.11): принятый клок раздаётся дальше — шаги идут по нему,
/// стоя — точный темп клока; на устройство, с которого он пришёл (то же имя), клок не уходит (без петли).
/// RECEIVE — ClockFollower: темп клока (точный — в звук, округлённый — в BPM проекта, без UNDO), старт по Start на
/// первом тике, поправка фазы раз на шаг; свои шаги звучат на MIDI OFFSET позже тиков.
extension AppModel {
    func tickMidiClock() {
        let s: SyncSettings = settings.sync
        guard s.clock && s.send && midi.started else {
            if midiRun.clockPlan.last != nil { midiRun.clockPlan.reset() }
            midiRun.clockPending.removeAll()
            midiRun.clockLastTickSent = nil
            return
        }
        let clock = HostClock()
        let now: Double = clock.now()
        let offset: Double = Double(s.midiOffset) / 1000
        // Отрицательный сдвиг — планировать дальше вперёд, чтобы тики уходили заранее.
        let ahead: Double = 0.1 + max(0, -offset)
        // Принимаем и отдаём: стоя — точный темп входящего клока, а не округлённый BPM проекта.
        let bpm: Double = s.receive ? (midiRun.follower.tempo ?? project.bpm) : project.bpm
        let r = midiRun.clockPlan.update(now: now, bpm: bpm, play: clockGrid(), startStop: s.midiStartStop,
                                         lookahead: ahead)
        let dsts: [Int32] = clockDestinations(s)
        if r.flush {
            midi.flush(dsts)
            midiRun.clockPending.removeAll(keepingCapacity: true)
            midiRun.clockLastTickSent = nil
        }
        midiRun.clockPending.append(contentsOf: r.events)
        if r.events.contains(where: { $0.kind == .stop }) {
            midiRun.clockPending.sort { $0.time < $1.time }
        }
        // CoreMIDI получает только ближайшие тики. При смене OFFSET ещё не отправленная очередь
        // сразу меняет время. При сдвиге назад догоняем сетку без пачки тиков и без сброса MIDI-нот.
        let deadline = now + 0.02
        let minTickSpacing = 60 / (max(1, bpm) * 24) / 4
        var sent = 0
        var out: [(at: UInt64, word: UInt32)] = []
        for e in midiRun.clockPending {
            var time = max(now, e.time + offset)
            if e.kind == .tick, let last = midiRun.clockLastTickSent {
                time = max(time, last + minTickSpacing)
            }
            if time > deadline { break }
            let word = MidiMessage.ump(status: e.kind.status, 0, 0)
            out.append((at: clock.ticks(seconds: time), word: word))
            if e.kind == .tick { midiRun.clockLastTickSent = time }
            sent += 1
        }
        midiRun.clockPending.removeFirst(sent)
        if !out.isEmpty { midi.sendTimed(out, to: dsts) }
    }

    /// Выходы клока: CLOCK OUTPUTS (пусто — все); при приёме — без устройства, с которого клок пришёл (по имени).
    func clockDestinations(_ s: SyncSettings) -> [Int32] {
        var skip: String = ""
        if s.receive && midiRun.follower.last > 0 {
            let src: Int32 = midiRun.clockSource
            skip = midi.inputs.first(where: { $0.id == src })?.name ?? ""
        }
        var ids: [Int32] = []
        for o in midi.outputs where s.sendsTo(o.id) && (skip.isEmpty || o.name != skip) { ids.append(o.id) }
        // Разъём пэда — клок на сам пэд (в разъём его пропускает режим CLOCK или ALL).
        for side in [JamboPad.sideLeft, JamboPad.sideRight] where !s.clockOuts.isEmpty && s.clockOuts.contains(JamboPad.jack(side)) {
            for id in padOutputs(side) where !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// CLOCK OUTPUTS: добавить или убрать выход; разъём пэда с MIDI OUT OFF — пэду режим CLOCK (иначе клок не дойдёт).
    func toggleClockOut(_ id: Int32) {
        setSync { $0.toggleOut(id) }
        if let side = JamboPad.jackSide(id), settings.sync.clockOuts.contains(id), midiLearn.pads[side]?.thru == 0 {
            setPadMidiOut(side, thru: 1)
        }
    }

    /// Другой вход клока (S14d): тики прежнего не смешиваются с новым — темп и привязка шагов заново.
    func setClockIn(_ id: Int32?) {
        if id == settings.sync.clockIn { return }
        setSync { $0.clockIn = id }
        if midiRun.follower.last > 0 {
            midiRun.follower.lose()
            publishTempo(project.bpm)
        }
    }

    func publishTempo(_ bpm: Double) {
        if audio.core.events.push(.tempo(bpm)) { midiRun.publishedTempo = bpm }
    }

    /// Сообщение реального времени с входа (время прихода at).
    func midiRealtime(_ kind: MidiKind, at: Double, source: Int32 = 0) {
        let s: SyncSettings = settings.sync
        guard s.clock && s.receive else { return }
        var action: ClockFollower.Action? = nil
        if kind == .clock {
            midiRun.clockSource = source
            action = midiRun.follower.tick(at: at)
            if let b = midiRun.follower.tempo {
                // Звук — по точному темпу клока, BPM проекта — округлённый.
                // Тики по-прежнему идут в ClockFollower, а субсотые колебания не грузят очередь звука.
                if midiRun.publishedTempo.map({ abs($0 - b) >= 0.01 }) ?? true {
                    publishTempo(b)
                }
                setClockBpm(b)
            }
        } else if s.midiStartStop {
            action = midiRun.follower.transport(kind, at: at, playing: playing)
        }
        guard let a = action else { return }
        switch a {
        case .start(let t):
            midiRun.follower.started(at: t)
            midiRun.clockWasPlaying = true
            midiRun.clockRefStep = -1
            midiRun.clockFollowOffset = Double(s.midiOffset) / 1000
            startPlay(atFrame: frameHeard(at: t + Double(s.midiOffset) / 1000))
        case .stop:
            if playing { togglePlay() }
        }
    }

    /// Каждый кадр при RECEIVE: клок пропал или RECEIVE выключили — свой темп; старт своей кнопкой — шаг 0 на
    /// ближайшем тике; поправка фазы следующего шага (один раз на шаг).
    func tickClockFollow() {
        let s: SyncSettings = settings.sync
        let f: ClockFollower = midiRun.follower
        guard s.clock && s.receive else {
            midiRun.clockFollowOffset = nil
            // Звук шёл по точному темпу клока — вернуть темп проекта.
            if f.last > 0 {
                midiRun.follower.lose()
                publishTempo(project.bpm)
            }
            return
        }
        let now: Double = HostClock().now()
        if f.last > 0 && now - f.last > ClockFollower.timeout {
            midiRun.follower.lose()
            midiRun.clockSource = 0
            publishTempo(project.bpm)
            return
        }
        let offset: Double = Double(s.midiOffset) / 1000
        let grid: ClockPlan.Grid? = clockGrid()
        // PLAY нажат, но колбэк ещё не начал игру (сетки нет) — прежнее состояние.
        defer { if grid != nil || !playing { midiRun.clockWasPlaying = playing } }
        guard let g = grid, f.alive(now: now) else {
            midiRun.clockRefStep = -1
            midiRun.clockFollowOffset = nil
            return
        }
        // После перезапуска звука сетка — прежняя, пока колбэк не пошёл снова: привязывать по ней нельзя.
        if midiRun.clockAudioRestarts != audio.restarts && g.time < now - 0.05 { return }
        // Своя игра началась, клок вернулся после пропажи (переподключили устройство) или звук перезапускался
        // (шаги отстали) — шаг 0 к ближайшему тику.
        if !midiRun.clockWasPlaying || !f.anchored || midiRun.clockAudioRestarts != audio.restarts {
            midiRun.clockAudioRestarts = audio.restarts
            let t0: Double = g.time - Double(g.step) * g.stepDur
            midiRun.follower.started(at: t0 - offset)
            midiRun.clockFollowOffset = offset
        }
        let previous = midiRun.clockFollowOffset
        midiRun.clockFollowOffset = offset
        if let previous, previous != offset {
            audio.core.events.push(.clockOffset(seconds: offset - previous))
            midiRun.clockRefStep = g.step
            return
        }
        if g.step == midiRun.clockRefStep { return }
        guard let t = midiRun.follower.stepTime(g.step) else { return }
        midiRun.clockRefStep = g.step
        audio.core.events.push(.clockPhase(step: g.step, frame: Double(frameHeard(at: t + offset))))
    }

    /// Кадр ядра, который будет слышен в момент хоста t.
    private func frameHeard(at t: Double) -> Int64 {
        let c = audio.core.sequencer.clock.read()
        if c.blockHost <= 0 { return Int64(audio.core.framesRendered) }
        let f: Double = c.blockFrame + (t - audio.outputLatency - c.blockHost) * AudioCore.sampleRate
        return Int64(f.rounded())
    }

    /// Сетка шагов из колбэка (PlayClock) во времени хоста, когда слышен звук; nil — не играет.
    private func clockGrid() -> ClockPlan.Grid? {
        let c = audio.core.sequencer.clock.read()
        guard c.playing && c.blockHost > 0 else { return nil }
        let sr: Double = AudioCore.sampleRate
        let t: Double = c.blockHost + (c.nextFrame - c.blockFrame) / sr + audio.outputLatency
        return ClockPlan.Grid(step: c.nextTick, time: t, stepDur: c.stepFrames / sr)
    }
}
