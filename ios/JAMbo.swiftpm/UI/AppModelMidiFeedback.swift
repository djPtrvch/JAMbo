import Core
import JAMboAudio
import Foundation

/// Обратная связь MIDI (S13d): по таймеру UI (drain), каждый кадр (60 Гц: реже по
/// Bluetooth фейдер контроллера идёт ступеньками). Ручка шлёт значение,
/// которое показывает экран (p-lock зажатого или играющего шага, ручка GLOBAL — параметр своего места), в своём
/// диапазоне Range; регуляторы BPM, LEVEL, XFADER — так же; кнопка — 127, когда горит, иначе 0. Только изменения.
extension AppModel {
    func tickMidiFeedback() {
        let now: Double = Date.timeIntervalSinceReferenceDate
        let ms: MidiSettings = settings.midi
        if ms.mappings.isEmpty || !midi.started { return }
        if midiRun.feedbackGen != midi.generation {
            midiRun.feedbackGen = midi.generation
            midiRun.feedback.reset()
        }
        var out: [Int32: [UInt32]] = [:]
        var seen: Set<String> = []
        let outs: [(id: Int32, name: String)] = midi.outputs.map { ($0.id, $0.name) }
        for m in ms.feedbackMappings(midiContext) {
            let tempoEncoder = m.target == .knob(15) && m.control == .abs
            if tempoEncoder && midiTempoChord {
                let raw = midiRun.tempoRaw[m.src]
                if raw == nil || raw == 0 || raw == 127 {
                    let targets = ms.feedbackDests(m, outputs: outs).filter { midi.hasDestination($0) }
                    if !targets.isEmpty {
                        for dst in targets where seen.insert(MidiFeedback.key(dest: dst, src: m.src)).inserted {
                            _ = midiRun.feedback.change(dest: dst, src: m.src, value: 64)
                            out[dst, default: []].append(MidiFeedback.word(m.src, value: 64))
                        }
                        midiRun.tempoRestore[m.src] = MidiPickup()
                        midiRun.tempoRaw[m.src] = 64
                    }
                }
                continue
            }
            // Фейдер (ABSOLUTE), который сейчас двигают на контроллере, — без эха: старое значение, пришедшее
            // обратно с задержкой, дёргало бы его. Энкодеры (RELATIVE) — с кольцом, пока крутят.
            if m.control == .abs, let t = midiRun.feedbackHold[m.src], now - t < 0.3 {
                if case .knob(let slot) = m.target {
                    if (m.place?.matches(midiContext) == false && !morph) || midiAssignmentNorm(slot) == nil { continue }
                } else {
                    continue
                }
            }
            var v: Int? = nil
            for dst in ms.feedbackDests(m, outputs: outs) where midi.hasDestination(dst) {
                // Один источник на выходе — одно значение (маппинги с разных входов не спорят).
                if !seen.insert(MidiFeedback.key(dest: dst, src: m.src)).inserted { continue }
                if v == nil { v = midiFeedbackValue(m) }
                guard let val = v else { break }
                if !midiRun.feedback.change(dest: dst, src: m.src, value: val) { continue }
                out[dst, default: []].append(MidiFeedback.word(m.src, value: val))
                if tempoEncoder { midiRun.tempoRaw[m.src] = val }
            }
        }
        for (dst, words) in out { midi.send(words, to: dst) }
    }

    /// Значение 0–127 маппинга; nil — слать нечего (нет параметра, нет перехода MIX).
    private func midiFeedbackValue(_ m: MidiMapping) -> Int? {
        switch m.target {
        case .knob(let s):
            guard let n = midiKnobNorm(s, m) else { return nil }
            return m.feedbackValue(n)
        case .press:
            return nil
        case .button(let name):
            if name == MidiButtons.bpm {
                let lo: Double = Params.bpmMin
                return m.feedbackValue((project.bpm - lo) / (Params.bpmMax - lo))
            }
            if name == MidiButtons.level {
                let lo: Double = Params.volMin
                return m.feedbackValue((meterVol(meterChannel) - lo) / -lo)
            }
            if name == MidiButtons.xfader {
                guard let tr = mix else { return nil }
                return m.feedbackValue(tr.pos)
            }
            return midiLit(name) ? 127 : 0
        }
    }

    /// Switch the absolute encoders' feedback and pickup together when SHIFT changes the PAN slot.
    func syncWidthMidi() {
        midiRun.widthPickup = midiRun.widthPickup.mapValues { _ in MidiPickup() }
        for m in settings.midi.feedbackMappings(midiContext) where m.control == .abs {
            guard case .knob(let slot) = m.target else { continue }
            let pan: Bool
            if !morph && heldSteps.isEmpty, let place = m.place, !place.matches(midiContext) {
                pan = place.page == .track && place.track < project.tracks.count &&
                    Params.grid(sound: project.tracks[place.track].sample)[slot].id == "pan"
            } else {
                pan = param(slot, shiftAlternate: false)?.id == "pan"
            }
            guard pan else { continue }
            midiRun.widthPickup[m.src] = MidiPickup()
            midiRun.feedbackHold[m.src] = nil
        }
        tickMidiFeedback()
    }

    /// Положение ручки, как на экране; GLOBAL не на своём месте — основное значение параметра места (без p-lock).
    func midiKnobNorm(_ s: Int, _ m: MidiMapping) -> Double? {
        if let place = m.place, !place.matches(midiContext) {
            if morph, let depth = midiAssignmentNorm(s) { return depth }
            return placeNorm(s, place)
        }
        guard param(s) != nil else { return nil }
        return midiAssignmentNorm(s) ?? knobState(s).norm
    }

    /// В режиме назначения ABS получает глубину текущего источника. Ноль в биполярной шкале — середина CC.
    func midiAssignmentNorm(_ slot: Int) -> Double? {
        guard heldSteps.isEmpty, canAssign, let source = heldSource,
              let p = param(slot), p.id != TrigCondition.id else { return nil }
        let current = assign(slot)
        let amount = current?.lfo == source ? (current?.amount ?? 0) : 0
        return (amount + 1) / 2
    }

    /// Значение ручки slot на месте place — без смены выбранной дорожки и страницы (как withKnobPlace, но только чтение).
    private func placeNorm(_ s: Int, _ place: MidiPlace) -> Double? {
        let tracks: [Track] = project.tracks
        switch place.page {
        case .mix:
            guard s < tracks.count else { return nil }
            let p: ParamDef = Params.mixGrid[s]
            return p.toNorm(tracks[s].vol)
        case .master:
            let p: ParamDef = Params.masterGrid[s]
            return p.id.isEmpty ? nil : p.toNorm(masterValue(p))
        case .fx:
            let p: ParamDef = fxParam(s)
            return p.id.isEmpty ? nil : p.toNorm(fxValue(p))
        case .mod, .track:
            guard place.track < tracks.count else { return nil }
            let t: Track = tracks[place.track]
            var p: ParamDef = place.page == .mod ? Params.modGrid[s] : Params.grid(sound: t.sample)[s]
            if knobShift && p.id == "pan" { p = Params.width }
            if p.id.isEmpty { return nil }
            return p.toNorm(t.params[p.id] ?? p.def)
        }
    }

    /// Button latch (переключатель на контроллере): кнопки удержания (LFO1–3, ENV, FX, MOD, шаги, клавиши, аккорды)
    /// держатся, пока включено; кнопки с состоянием (PLAY, MUTE, ячейки…) нажимаются, только если горят не так, как
    /// переключатель; кнопки без состояния (UNDO, OCTAVE, стрелки) — нажатие при включении.
    func midiLatch(_ name: String, _ on: Bool) {
        if name == "MORPH" {
            if morph != on { toggleMorph() }
            return
        }
        if let page = MidiButtons.fxModPage(name) {
            if knobShift {
                if on { setPageToggle(page, !latched(page)) }
            } else {
                setLatchedPage(page, on)
            }
            return
        }
        let prefixes: [String] = ["STEP ", "KEY "]
        if MidiButtons.sources.contains(name) || prefixes.contains(where: { name.hasPrefix($0) }) ||
            MidiButtons.channel(name).map({ channelHoldEnabled($0) }) == true {
            midiButton(name, on)
            return
        }
        let stateless: [String] = ["UNDO", "REDO", "OCTAVE ▲", "OCTAVE ▼", "GRID ▲", "GRID ▼", "SOUND ◀", "SOUND ▶",
                                   "PAGE ◀", "PAGE ▶", "PAGE ▲", "PAGE ▼"]
        if stateless.contains(name) ? !on : midiLit(name) == on { return }
        midiButton(name, true)
        midiButton(name, false)
    }

    /// Кнопка горит (как на экране; у кнопок без состояния — UNDO, OCTAVE, стрелки сетки — никогда).
    func midiLit(_ name: String) -> Bool {
        if let i = MidiButtons.sources.firstIndex(of: name) {
            switch channel {
            case .track: return heldSources.contains(i + 1)
            case .mix: return mixMode == MidiButtons.mixOrder[i]
            case .master: return !masterBypass(MidiButtons.masterOrder[i])
            }
        }
        if let i = MidiButtons.mixModes.firstIndex(of: name) {
            return channel == .mix && mixMode == MidiButtons.mixOrder[i]
        }
        if let module = MidiButtons.masterModules.firstIndex(of: name) {
            return channel == .master && !masterBypass(module)
        }
        switch name {
        case "PLAY": return playing
        case "REC": return recOn
        case "PATTERNS": return patternView
        case "ARRANGE": return arrangeView
        case "EQ": return eqView
        case "ROLL": return rollView
        case "METRONOME": return metronome
        case "CHORD": return chordButtonOn || chordMenuOpen
        case "FX": return fxHeld
        case "MOD": return modHeld
        case "MORPH": return morph
        case "MIX": return channel == .mix
        case "MST": return channel == .master
        case "ARM MST": return stemLit(StemRing.master)
        case "SHIFT": return shiftHeld
        case "ARP": return channel == .track && track.arp.mode
        default: return midiLitNumbered(name)
        }
    }

    /// Кнопки с номером: дорожки, M / S / ●, шаги, клавиши, аккорды, ячейки и строки сетки паттернов.
    private func midiLitNumbered(_ name: String) -> Bool {
        let tracks: [Track] = project.tracks
        if let (t, r) = MidiButtons.cell(name) {
            let rows: [Int?] = gridWindow.rows
            guard t >= 0 && t < tracks.count, r >= 0 && r < rows.count, let k = rows[r] else { return false }
            return tracks[t].clipFilled(k) && tracks[t].slot == k && !tracks[t].stopped
        }
        if let n = MidiButtons.number(name, prefix: "ROW ") {
            let rows: [Int?] = gridWindow.rows
            guard n >= 1 && n <= rows.count, let k = rows[n - 1] else { return false }
            return playing && live.sceneRow == k
        }
        if let n = MidiButtons.number(name, prefix: "PAGE "), n >= 1 {
            let t: Track = seq
            return n - 1 < t.pages.count && n - 1 >= t.playFrom && n - 1 <= t.playTo
        }
        if let n = MidiButtons.number(name, prefix: "T"), n >= 1 {
            return channel == .track && selectedTrack == n - 1
        }
        if let n = MidiButtons.number(name, prefix: "MUTE "), n >= 1 && n <= tracks.count { return tracks[n - 1].mute }
        if let n = MidiButtons.number(name, prefix: "SOLO "), n >= 1 && n <= tracks.count { return tracks[n - 1].solo }
        if let n = MidiButtons.number(name, prefix: "ARM "), n >= 1 && n <= tracks.count { return stemLit(n - 1) }
        if let n = MidiButtons.number(name, prefix: "STEP "), n >= 1 && n <= 16 {
            return seq.step(viewPages.lowerBound * 16 + n - 1)?.on ?? false
        }
        // Клавиши и аккорды — пока зажаты (пальцем или с MIDI).
        let pressed: Set<Int> = pressedNotes
        if let n = MidiButtons.number(name, prefix: "KEY "), let notes = keyNotes(n - 1) {
            return !notes.isEmpty && notes.allSatisfy { pressed.contains($0) }
        }
        if let n = MidiButtons.number(name, prefix: "CHORD TYPE ") {
            return chordTypeIndex == n - 1
        }
        return false
    }
}
