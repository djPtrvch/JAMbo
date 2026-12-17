import Core
import JAMboAudio
import Foundation
import OSLog

private let midiTrace = Logger(subsystem: "JAMbo", category: "MIDI")

/// MIDI (S13): сообщения с входов. Маппинги (S13b) — как палец на цели; LEARN назначает источник; остальные ноты
/// играют как клавиатура (с REC — записываются, длина — по Note Off); клок — S13e.
extension AppModel {
    func startMidi() {
        midi.onMessage = { [weak self] msg, source, at in self?.midiMessage(msg, source: source, at: at) }
        midi.onSysEx = { [weak self] bytes, source in self?.controllerSysEx(bytes, source: source) }
        midi.start()
    }

    func setMidi(_ change: (inout MidiSettings) -> Void) {
        updateSettings { s in change(&s.midi) }
        midiRun.toggles.reset()
    }

    /// Бутерброд → SYNC (S13e).
    func setSync(_ change: (inout SyncSettings) -> Void) {
        updateSettings { s in change(&s.sync) }
    }

    /// Условия сейчас: открыта ли сетка паттернов, какую страницу показывает сетка ручек.
    var midiContext: MidiContext {
        let page: MidiPage
        switch channel {
        case .master: page = .master
        case .mix: page = .mix
        case .track: page = modMode ? .mod : (fxMode ? .fx : .track)
        }
        return MidiContext(clipOpen: patternView, page: page, track: selectedTrack)
    }

    func midiMessage(_ msg: MidiMessage, source: Int32, at: Double = 0) {
        // Клок, Start, Continue, Stop — мимо маппингов (S13e), со своего входа CLOCK INPUT (S14d).
        if msg.isRealtime {
            if settings.sync.acceptsClock(source: source) { midiRealtime(msg.kind, at: at, source: source) }
            return
        }
        let ms: MidiSettings = settings.midi
        let isCc: Bool = msg.kind == .cc
        let on: Bool = msg.kind == .noteOn
        let src = MidiSource(type: isCc ? .cc : .note, ch: msg.channel, num: msg.data1)
        let key = MidiButtonInput(endpoint: source, message: src)
        if msg.kind == .noteOff && midiRun.noteInputs.contains(key) {
            midiNote(msg, source: source)
            return
        }
        let port = midiPortName(source, inputs: true, none: "")
        let pad = JamboPad()
        let fromPad = isJamboPadInput(source, port: port)
        let press = isCc ? msg.data2 >= 64 : on
        // У пэдов JAMboPAD в CC приходит velocity. Для FX/MOD/SHIFT любое ненулевое значение означает касание.
        func buttonPress(_ name: String) -> Bool {
            if fromPad && isCc && (MidiButtons.fxModPage(name) != nil || name == "SHIFT") { return msg.data2 != 0 }
            return press
        }
        if let target = midiRun.heldInputs[key], !buttonPress(target) {
            traceMidi(port, src, msg.data2, target)
            midiEdge(target, key: key, down: false, cancelled: fromPad && isCc && msg.data2 == 1 && target.hasPrefix("STEP "),
                     lengthGesture: fromPad && isCc && msg.data2 == 1)
            return
        }
        // LEARN и открытое окно MIDI MAP: движение контроллера назначает источник цели (Number, Channel, Event type,
        // Input port).
        if (midiLearn.on || midiLearn.mapTarget != nil) && (isCc || on) {
            midiLearn.last = src.label
            if let t = midiLearn.mapTarget ?? midiLearn.target {
                if !midiContinuous(t) {
                    if case .button(let name) = t {
                        guard buttonPress(name) else { return }
                    } else if !press { return }
                }
                // Тот же источник уже назначен — без записи настроек на каждое сообщение (поток CC при повороте).
                let current = midiMapping(t)
                if let current, current.src == src && (current.usesAllInputs || current.input == source) { return }
                let ctx: MidiContext = midiContext
                let cont: Bool = midiContinuous(t)
                let pin: String? = t == midiLearn.mapTarget ? midiLearn.pinned : nil
                if current?.usesAllInputs == true {
                    setMidi { s in
                        s.update(t, continuous: cont, ctx, pinned: pin) { $0.src = src }
                    }
                    return
                }
                // Маппинг — в устройство входа (свой профиль; нет — новый, по имени входа).
                var condition = ""
                setMidi { s in
                    if fromPad { s.setOn(pad.name, true) } else { s.addPort(port) }
                    let dev = fromPad ? pad.name : s.owners(port).first
                    s.learn(t, src: src, input: source, dev: dev, continuous: cont, ctx, pinned: pin)
                    condition = s.mapping(for: t, ctx, pinned: pin, dev: dev, input: source)?.condKey ?? ""
                }
                if t == midiLearn.mapTarget && !condition.isEmpty {
                    midiLearn.pinned = condition
                    midiLearn.mapInput = source
                }
            }
            return
        }
        let padEnabled = fromPad && ms.isOn(pad.name)
        var owners = ms.owners(port)
        if padEnabled && !owners.contains(pad.name) { owners.append(pad.name) }
        let r = ms.resolve(src, input: source, owners: owners, midiContext)
        if let m = r.active.first {
            if isCc, case .knob(15) = m.target, midiTempoKnob(m, raw: msg.data2) { return }
            midiRun.feedbackHold[src] = Date.timeIntervalSinceReferenceDate
            if case .button(let name) = m.target, !midiContinuous(m.target) {
                traceMidi(port, src, msg.data2, name)
                let down = buttonPress(name)
                if MidiButtons.fxModPage(name) != nil && m.control == .latch {
                    midiLatch(name, down)
                    return
                }
                if (fromPad && isCc && MidiSettings.isPadButton(name)) ||
                    MidiButtons.number(name, prefix: "PAGE ") != nil || m.control == .momentary ||
                    name == "OCTAVE ▲" || name == "OCTAVE ▼" || name == "CHORD" ||
                    MidiButtons.fxModPage(name) != nil ||
                    (MidiButtons.channel(name) != nil && m.control != .latch) {
                    if down { midiEdge(name, key: key, down: true) }
                    return
                }
                applyMapping(m, isCc: isCc, value: msg.data2, press: down)
                return
            }
            applyMapping(m, isCc: isCc, value: msg.data2, press: press)
            return
        }
        if r.mapped { return }
        if padEnabled, isCc, press {
            let peers = midi.inputs.filter { $0.id != source && isJamboPadInput($0.id, port: $0.name) }
            if let shared = ms.sharedPadTarget(src, peers: peers.map { ($0.id, ms.owners($0.name)) }, midiContext) {
                traceMidi(port, src, msg.data2, shared)
                midiEdge(shared, key: key, down: true)
                return
            }
        }
        if padEnabled, let name = JamboPad.defaultPadTarget(src) {
            traceMidi(port, src, msg.data2, name)
            if press { midiEdge(name, key: key, down: true) }
            return
        }
        midiNote(msg, source: source)
    }

    private func traceMidi(_ port: String, _ src: MidiSource, _ value: Int, _ target: String) {
        midiTrace.debug("\(port, privacy: .public) \(src.label, privacy: .public) = \(value) → \(target, privacy: .public)")
    }

    func isJamboPadInput(_ source: Int32, port: String) -> Bool {
        midiRun.padInputSide[source] != nil || JamboPad().owns(port)
    }

    private func midiEdge(_ name: String, key: MidiButtonInput, down: Bool,
                          cancelled: Bool = false, lengthGesture: Bool = false) {
        if MidiSettings.isPadButton(name) && !name.hasPrefix("STEP ") {
            if down {
                guard midiRun.heldInputs[key] == nil else { return }
                midiRun.heldInputs[key] = name
                midiButtonPress(name)
            } else {
                midiRun.heldInputs[key] = nil
            }
            return
        }
        if name.hasPrefix("STEP ") {
            if down {
                guard midiRun.heldInputs[key] == nil else { return }
                midiRun.heldInputs[key] = name
                ensureAudio()
                midiStepPress(name, key: .input(key))
            } else {
                midiRun.heldInputs[key] = nil
                midiStepRelease(.input(key), cancelled: cancelled, lengthGesture: lengthGesture)
            }
            return
        }
        if down {
            guard midiRun.heldInputs[key] == nil else { return }
            let first = !midiRun.heldInputs.values.contains(name)
            midiRun.heldInputs[key] = name
            if first { midiButton(name, true) }
        } else {
            midiRun.heldInputs[key] = nil
            if !midiRun.heldInputs.values.contains(name), midiRun.down.remove(name) != nil {
                midiButtonRelease(name, cancelled: cancelled)
            }
        }
    }

    func releaseMidiInputs(except active: Set<Int32>) {
        for key in midiRun.noteInputs where !active.contains(key.endpoint) {
            midiNote(MidiMessage(kind: .noteOff, channel: key.message.ch, data1: key.message.num), source: key.endpoint)
        }
        for (key, name) in midiRun.heldInputs where !active.contains(key.endpoint) {
            midiEdge(name, key: key, down: false, cancelled: true)
        }
    }

    func resetMidiProject() {
        releaseMidiInputs(except: [])
        let down = midiRun.down
        midiRun.down.removeAll()
        for name in down { midiButtonRelease(name, cancelled: true) }
        midiRun.down.removeAll()
        midiRun.toggles.reset()
        midiRun.pressTap.removeAll()
        midiRun.pressShift.removeAll()
        midiRun.pagesDown.removeAll()
        midiRun.pageTap = nil
        midiPreviewRange = nil
        midiRun.gesture?.cancel()
        midiRun.gesture = nil
        midiRun.padPage = nil
        midiRun.lengthBlocked.removeAll()
        midiRun.lengthCopies.removeAll()
        midiRun.padProject = []
        midiRun.feedback.reset()
        midiRun.feedbackHold.removeAll()
        midiRun.assignmentPickup.removeAll()
        midiRun.tempoRaw.removeAll()
        midiRun.tempoRestore.removeAll()
        midiRun.widthPickup.removeAll()
    }

    /// Цель с непрерывным значением: ручка или регулятор темпа.
    func midiContinuous(_ t: MidiTarget) -> Bool {
        switch t {
        case .knob: return true
        case .press: return false
        case .button(let n): return MidiButtons.continuous.contains(n)
        }
    }

    private func applyMapping(_ m: MidiMapping, isCc: Bool, value: Int, press: Bool) {
        guard let input = midiRun.toggles.input(m, isCc: isCc, value: value, press: press) else { return }
        switch m.target {
        case .knob(let s):
            midiKnob(s, m, input)
        case .press(let s):
            for p in input.presses(press: press) { midiPress(s, m, p) }
        case .button(let n):
            if n == MidiButtons.bpm {
                midiBpm(m, input)
            } else if n == MidiButtons.level {
                midiLevel(m, input)
            } else if n == MidiButtons.xfader {
                // Кроссфейдер — только во время перехода MIX.
                guard let tr = mix else { return }
                setCrossfade(input.knobValue(m, cur: tr.pos))
            } else if m.control == .latch {
                for p in input.presses(press: press) { midiLatch(n, p) }
            } else {
                for p in input.presses(press: press) { midiButton(n, p) }
            }
        }
    }

    /// Поворот энкодера — одна запись в UNDO, пока он крутится (пауза 0,3 с завершает жест); другой энкодер —
    /// новая запись (решение пользователя: UNDO по одному параметру, не все сразу).
    private func midiGesture(_ key: String) {
        if let g = midiRun.gesture {
            g.cancel()
            if midiRun.gestureKey != key {
                midiRun.gesture = nil
                endGesture()
                beginGesture()
            }
        } else {
            beginGesture()
        }
        midiRun.gestureKey = key
        let end = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.midiRun.gesture = nil
            self.endGesture()
        }
        midiRun.gesture = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: end)
    }

    /// Значение на ручку — как палец: с зажатым шагом p-lock (внутри setKnob), с зажатым LFO/ENV — степень назначения.
    func midiKnob(_ s: Int, _ m: MidiMapping, _ input: MidiInput) {
        // GLOBAL — параметр своего места, что бы ни было на экране.
        if !morph && heldSteps.isEmpty, let place = m.place, !place.matches(midiContext) {
            ensureAudio()
            midiGesture("knob \(s) \(String(describing: m.src))")
            withKnobPlace(place) {
                if param(s) != nil {
                    applyMidiKnob(s, m, input)
                    if fxMode { fxMidiPulse(s) }
                }
            }
            return
        }
        guard param(s) != nil else { return }
        ensureAudio()
        // Поворот нажатого с SHIFT энкодера — не тап и не запоминание значения по умолчанию.
        midiRun.pressShift[s] = nil
        midiRun.pressTap[s] = nil
        if heldSteps.isEmpty, canAssign, let src = heldSource, let p = param(s) {
            guard let cur = midiAssignmentNorm(s) else { return }
            let n = input.knobValue(m, cur: cur)
            if case .value = input {
                let key = MidiAssignmentInput(track: track.id, parameter: p.id, source: src, midi: m.src)
                let tolerance = abs(m.max - m.min) * 2 / 127
                if !midiRun.assignmentPickup[key, default: MidiPickup()].accept(n, target: m.clamp(cur), tolerance: tolerance) {
                    return
                }
            }
            midiGesture("assign \(s) \(src) \(m.src)")
            setAssign(s, lfo: src, amount: n * 2 - 1)
            return
        }
        midiGesture("knob \(s) \(m.src)")
        applyMidiKnob(s, m, input)
        if fxMode { fxMidiPulse(s) }
    }

    private func applyMidiKnob(_ s: Int, _ m: MidiMapping, _ input: MidiInput) {
        let cur = knobStart(s)
        let norm = input.knobValue(m, cur: cur)
        if case .value = input, let id = param(s)?.id, id == Params.width.id || id == "pan" {
            if id == Params.width.id || midiRun.widthPickup[m.src] != nil {
                let tolerance = abs(m.max - m.min) * 2 / 127
                let accepted = midiRun.widthPickup[m.src, default: MidiPickup()]
                    .accept(norm, target: m.clamp(cur), tolerance: tolerance)
                guard accepted else { return }
                if id == "pan" { midiRun.widthPickup[m.src] = nil }
            }
        }
        setKnob(s, norm: norm)
    }

    /// Нажатие ручки (PRESS): как палец на ручке (MIDI → GENERAL → KNOB PRESS: TOUCH, по умолчанию) или действие
    /// из окна MIDI MAP — сброс, параметр позиции или кнопка.
    private func midiPress(_ s: Int, _ m: MidiMapping, _ down: Bool) {
        if settings.midi.pressTouch {
            midiTouch(s, down)
            return
        }
        switch m.press {
        case .reset:
            if down { midiReset(s) }
        case .param:
            midiKnob(s, m, .button(down))
        case .button(let n):
            midiButton(n, down)
        }
    }

    /// Касание ручки с MIDI, как палец (KnobGrid): нажатие — ручка «под пальцем» (тап по LFO/ENV переносит
    /// назначение), двойное нажатие за 0,35 с — двойной тап (снять назначение, снять p-lock, меню дорожки в MIX).
    /// С SHIFT — как пальцем (18.11): отпустили без поворота — SHIFT + тап (тип фильтра, Dly Time и Speed LFO по
    /// темпу…), держат 1 с — значение ручки своё по умолчанию; двойное — сначала отменяет переключение первого.
    private func midiTouch(_ s: Int, _ down: Bool) {
        guard down else {
            if midiRun.pressShift.removeValue(forKey: s) != nil && knobShift { knobShiftTap(s) }
            knobFingers.remove(s)
            knobTouch(s, false)
            return
        }
        ensureAudio()
        let tap = KnobTap(time: ProcessInfo.processInfo.systemUptime, shifted: knobShift)
        if let previous = midiRun.pressTap[s], tap.pairs(with: previous) {
            midiRun.pressTap[s] = nil
            if knobShift { knobShiftTap(s, undo: true) }
            if heldSteps.isEmpty && canAssign, let src = heldSource {
                clearAssign(s, lfo: src)
            } else {
                knobDoubleTap(s)
            }
        } else {
            midiRun.pressTap[s] = tap
            if knobShift && channel != .mix { armPressSave(s) }
        }
        if channel != .mix {
            knobFingers.insert(s)
            knobTouch(s, true)
        }
    }

    /// SHIFT + нажатие ручки: через 1 с, если не отпустили и не повернули, — её значение по умолчанию.
    private func armPressSave(_ s: Int) {
        midiRun.pressSerial += 1
        let n: Int = midiRun.pressSerial
        midiRun.pressShift[s] = n
        Later.run(1.0) { [weak self] in
            guard let self = self, self.midiRun.pressShift[s] == n, self.knobShift else { return }
            self.midiRun.pressShift[s] = nil
            self.midiRun.pressTap[s] = nil
            self.saveKnobDefault(s)
        }
    }

    /// Сброс ручки: с зажатым LFO/ENV — снять назначение, с зажатым шагом или SHIFT — снять p-lock (как двойной тап),
    /// иначе — значение по умолчанию.
    func midiReset(_ s: Int) {
        if heldSteps.isEmpty && canAssign, let src = heldSource {
            clearAssign(s, lfo: src)
            return
        }
        if !heldSteps.isEmpty || shiftHeld {
            knobDoubleTap(s)
            return
        }
        guard let p = param(s) else { return }
        beginGesture()
        setKnob(s, norm: p.toNorm(p.def))
        endGesture()
    }

    var midiTempoChord: Bool {
        midiRun.down.contains("MIX") && midiRun.down.contains("MST")
    }

    /// Обычный выбор канала завершается на отпускании. Режим HOLD открывается после короткого окна сочетания.
    func midiChannelPress(_ target: Channel) {
        if midiTempoChord {
            midiRun.tempoChordUsed = true
            midiRun.channelPress?.cancel()
            midiRun.channelPress = nil
            let hadHold = channelHolds.contains { $0.midi }
            channelHold(.mix, midi: true, down: false)
            channelHold(.master, midi: true, down: false)
            if hadHold, channelHolds.isEmpty, let origin = midiRun.channelOrigin, channel != origin {
                select(channel: origin)
            }
            tickMidiFeedback()
            return
        }
        guard !midiRun.tempoChordUsed else { return }
        midiRun.channelOrigin = channel
        guard channelHoldEnabled(target) else { return }
        let name = target == .mix ? "MIX" : "MST"
        let pending = DispatchWorkItem { [weak self] in
            guard let self, self.midiRun.down.contains(name), !self.midiRun.tempoChordUsed else { return }
            self.channelHold(target, midi: true, down: true)
        }
        midiRun.channelPress = pending
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: pending)
    }

    func midiChannelRelease(_ target: Channel, cancelled: Bool) {
        midiRun.channelPress?.cancel()
        midiRun.channelPress = nil
        channelHold(target, midi: true, down: false)
        if midiRun.tempoChordUsed {
            for source in midiRun.tempoRestore.keys { midiRun.feedbackHold[source] = nil }
            midiRun.feedback.reset()
            tickMidiFeedback()
            if !midiRun.down.contains("MIX") && !midiRun.down.contains("MST") {
                midiRun.tempoChordUsed = false
            }
        } else if !cancelled {
            if channelHoldEnabled(target) { _ = closeWindowOnChannelDoubleTap(target) }
            else { tapChannel(target) }
        }
        if !midiRun.down.contains("MIX") && !midiRun.down.contains("MST") { midiRun.channelOrigin = nil }
    }

    private func midiTempoKnob(_ m: MidiMapping, raw: Int) -> Bool {
        if midiTempoChord {
            let previous = midiRun.tempoRaw[m.src]
            let direction = m.tempoDirection(raw, previous: previous)
            if m.control == .abs {
                midiRun.tempoRaw[m.src] = raw
                midiRun.tempoRestore[m.src] = MidiPickup()
            }
            if direction != 0 { setMidiBpm(project.bpm.rounded() + Double(direction)) }
            return true
        }
        guard m.control == .abs else { return false }
        midiRun.tempoRaw[m.src] = raw
        if let current = midiKnobNorm(15, m), var pickup = midiRun.tempoRestore[m.src] {
            let accepted = pickup.accept(Double(raw), target: Double(m.feedbackValue(current)), tolerance: 4)
            midiRun.tempoRestore[m.src] = accepted ? nil : pickup
            return !accepted
        }
        return false
    }

    /// Темп: как ручка — диапазон 40–240 BPM по Range.
    private func midiBpm(_ m: MidiMapping, _ input: MidiInput) {
        let lo: Double = Params.bpmMin
        let hi: Double = Params.bpmMax
        let cur: Double = (project.bpm - lo) / (hi - lo)
        setMidiBpm(lo + input.knobValue(m, cur: cur) * (hi - lo))
    }

    private func setMidiBpm(_ bpm: Double) {
        midiGesture("bpm")
        setBpm(bpm.rounded())
    }

    /// Регулятор громкости измерителя: как ручка — весь ход шкалы (−60…0 dB) по Range.
    private func midiLevel(_ m: MidiMapping, _ input: MidiInput) {
        let ch: Int = meterChannel
        let lo: Double = Params.volMin
        let cur: Double = (meterVol(ch) - lo) / -lo
        midiGesture("level \(ch)")
        setMeterVol(ch, lo + input.knobValue(m, cur: cur) * -lo)
    }

    /// Кнопка по имени: нажатие и отпускание (отпускание — только той, что нажата с MIDI).
    func midiButton(_ name: String, _ down: Bool) {
        if down {
            if midiRun.down.contains(name) { return }
            midiRun.down.insert(name)
            midiButtonPress(name)
        } else {
            guard midiRun.down.remove(name) != nil else { return }
            midiButtonRelease(name)
        }
    }

    // MARK: — LEARN

    /// LEARN вкл. / выкл.; DONE закрывает и окно MIDI MAP (без возврата в меню MIDI).
    func setLearn(_ on: Bool) {
        if !on {
            midiLearn.mapBack = false
            closeMap()
        }
        midiLearn.on = on
        midiLearn.target = nil
        midiLearn.last = ""
    }

    /// Тап в режиме LEARN выбирает цель (её действие не выполняется).
    func learnPick(_ t: MidiTarget) {
        midiLearn.target = t
        midiLearn.last = ""
    }

    /// Тап по цели в LEARN: двойной — окно MIDI MAP; при открытом окне — окно переходит на цель. PATTERNS ещё и
    /// переключает сетку паттернов — так можно добраться до её ячеек и строк.
    func learnTap(_ t: MidiTarget) {
        let now: Double = Date.timeIntervalSinceReferenceDate
        if let l = midiLearn.lastTap, l.target == t, now - l.at < 0.35 {
            midiLearn.lastTap = nil
            openMap(t)
            return
        }
        midiLearn.lastTap = (t, now)
        learnPick(t)
        if t == .button("PATTERNS") { togglePatterns() }
        if midiLearn.mapTarget != nil { openMap(t) }
    }

    /// Тап по ручке в LEARN: поворот или нажатие — по переключателю TURN / PRESS.
    func learnKnob(_ s: Int) {
        learnTap(midiLearn.press ? .press(s) : .knob(s))
    }

    func learnUnmap() {
        guard let t = midiLearn.target else { return }
        let ctx: MidiContext = midiContext
        let pin: String? = t == midiLearn.mapTarget ? midiLearn.pinned : nil
        setMidi { $0.unmap(t, ctx, pinned: pin) }
    }

    /// Маппинг цели сейчас (метки в LEARN; у цели окна MIDI MAP — в закреплённом условии).
    func midiMapping(_ t: MidiTarget) -> MidiMapping? {
        let pin: String? = t == midiLearn.mapTarget ? midiLearn.pinned : nil
        let input = t == midiLearn.mapTarget ? midiLearn.mapInput : nil
        return settings.midi.mapping(for: t, midiContext, pinned: pin, input: input)
    }
}
