import Core
import JAMboAudio
import Foundation

/// Контроллеры со своим протоколом (Core/Midi/Controllers.swift; JamboPad): состояние — при смене и при подключении
/// выходов (по таймеру UI), события SysEx — как действия на экране, команды из меню MIDI. Только включённые в
/// MIDI → DEVICES; там же при подключении нового входа появляется его своё устройство.
extension AppModel {
    /// Состояние для контроллеров: гамма, корень, октава клавиатуры выбранной дорожки.
    var controllerState: ControllerState {
        return ControllerState(root: project.root, scale: project.scale, octave: octave)
    }

    /// Выходы контроллера (по имени устройства).
    func controllerOutputs(_ c: MidiController) -> [Int32] {
        return midi.outputs.filter { c.owns($0.name) }.map { $0.id }
    }

    var padPage: PadPage {
        PadPage(channel: channel, trackID: track.id, slot: seq.open,
                block: seq.editedBlock, page: viewPages.lowerBound)
    }

    /// Каждый кадр: состояние изменилось или выходы переподключились — слать контроллерам. После переподключения —
    /// HELLO пэдам JAMboPAD (сторона и настройка MIDI OUT каждого).
    func tickControllers() {
        if !midi.started { return }
        let st: ControllerState = controllerState

        let fresh: Bool = midi.generation != midiRun.controllerGen
        if fresh {
            releaseMidiInputs(except: Set(midi.inputs.map { $0.id }))
            addMidiPorts()
            helloPads()
        }
        let pad = JamboPad()
        let padOn = settings.midi.isOn(pad.name)
        if !padOn {
            midiRun.padBluetoothInputs.removeAll()
            releasePadChannels(except: [])
        }
        updatePadShortcuts(force: fresh)
        updatePadEqLights(enabled: padOn && eqView, force: fresh)
        if padOn {
            let page = padPage
            let pageChanged = page != midiRun.padPage
            if pageChanged {
                midiRun.padContext = (midiRun.padContext + 1) % 127
                let previous = midiRun.stepDown
                for (key, step) in previous where step.page != page {
                    midiStepRelease(key, cancelled: true)
                }
                midiRun.lengthCopies.removeAll()
                midiRun.lengthBlocked.removeAll()
                midiRun.padPage = page
            }
            let frame = JamboPad.projectMessage(tracks: project.tracks, selected: selectedTrack,
                sequence: seq, page: page.page, position: playing ? rawOpenPlayPos : -1)
            let flashes = JamboPad.trackFlashBytes(tracks: project.tracks, flashes: live.flashing)
            let projectChanged = fresh || frame != midiRun.padProject || pageChanged
            let flashChanged = flashes != midiRun.padTrackFlashes
            sendPadProject(frame, flashes: flashes, projectChanged: projectChanged, flashChanged: flashChanged)
            midiRun.padProject = frame
            midiRun.padTrackFlashes = flashes
        } else {
            midiRun.padProject = []
            midiRun.padSoloResetOutputs.removeAll()
            midiRun.padPage = nil
            midiRun.scaleSent = false
        }
        if !fresh && st == midiRun.controllerState &&
            (midiRun.scaleSent || !settings.midi.isOn(pad.name)) { return }
        midiRun.scaleSent = settings.midi.isOn(pad.name)
        midiRun.controllerState = st
        midiRun.controllerGen = midi.generation
        let all: [Int32] = midi.outputs.map { $0.id }
        let ms: MidiSettings = settings.midi
        for c in Controllers.all where ms.isOn(c.name) {
            guard let b = c.stateSysEx(st) else { continue }
            midi.sendSysEx(b, to: c.stateToAll ? all : controllerOutputs(c))
        }
    }

    private func sendPadProject(_ frame: [UInt8], flashes: [UInt8], projectChanged: Bool, flashChanged: Bool) {
        let light: JamboPad.ChannelLight
        switch channelBeforeHold?.channel ?? channel {
        case .track: light = .track
        case .mix: light = .mix
        case .master: light = .master
        }
        let channelChanged = light != midiRun.padChannelLight
        midiRun.padChannelLight = light
        for output in midi.outputs where JamboPad().owns(output.name) || midiRun.padSide[output.id] != nil {
            let version = midiRun.padSide[output.id].flatMap { midiLearn.pads[$0]?.version } ?? 0
            let supportsFlash = version >= JamboPad.trackFlashVersion
            let resetSolo = version >= JamboPad.soloVersion && !midiRun.padSoloResetOutputs.contains(output.id)
            let refreshChannel = version >= JamboPad.channelLightVersion && channelChanged
            guard projectChanged || (supportsFlash && flashChanged) || resetSolo || refreshChannel else { continue }
            let bytes = JamboPad.projectPacket(frame, version: version, context: midiRun.padContext,
                                              flashes: flashes, channel: light)
            if resetSolo {
                // Сбросить индикацию, которую могла оставить предыдущая версия JAMbo на подключённом пэде.
                let solo = JamboPad.soloMessage(tracks: [], enabled: false)
                midi.send(SysEx7.words(bytes) + SysEx7.words(solo), to: output.id)
                midiRun.padSoloResetOutputs.insert(output.id)
            } else {
                midi.sendSysEx(bytes, to: [output.id])
            }
        }
    }

    /// HELLO всем пэдам (если JAMboPAD включён); стороны по Bluetooth — сразу по имени.
    func helloPads() {
        midiRun.padSide = [:]
        midiRun.padInputSide = [:]
        midiLearn.pads = [:]
        midiRun.padSoloResetOutputs.removeAll()
        updateJacks()
        let pad = JamboPad()
        guard settings.midi.isOn(pad.name) else { return }
        for o in midi.outputs where pad.owns(o.name) {
            if let sd = JamboPad.side(name: o.name) { midiRun.padSide[o.id] = sd }
        }
        midi.sendSysEx(JamboPad.helloSysEx, to: controllerOutputs(pad))
    }

    /// Выходы пэда стороны side (0 RIGHT, 1 LEFT).
    func padOutputs(_ side: Int) -> [Int32] {
        return controllerOutputs(JamboPad()).filter { midiRun.padSide[$0] == side }
    }

    /// Передаём правому пэду состояние Bluetooth слева. Прошивка перехватывает
    /// физические органы управления до MIDI-маппинга и не сдвигает значение обычной ручки.
    func updatePadShortcuts(force: Bool = false) {
        let pad = JamboPad()
        let mode: UInt8 = settings.midi.isOn(pad.name) ? (midiRun.padBluetoothInputs.isEmpty ? 1 : 2) : 0
        guard force || midiRun.padShortcutMode != mode else { return }
        midiRun.padShortcutMode = mode
        midi.sendSysEx(JamboPad.header + [JamboPad.bluetoothShortcut, mode], to: controllerOutputs(pad))
    }

    private func updatePadEqLights(enabled: Bool, force: Bool) {
        var lights: [UInt8] = []
        if enabled {
            let eq = eqTarget
            lights = (0..<8).map { k in
                guard let band = eq.band(k) else { return 0 }
                return k == eqBand ? 2 : (eq.on && band.on ? 1 : 0)
            }
        }
        let version = midiLearn.pads[JamboPad.sideRight]?.version ?? 0
        let message = JamboPad.eqPadsMessage(lights, master: channel == .master, version: version)
        guard force || message != midiRun.padEqLights else { return }
        midiRun.padEqLights = message
        midi.sendSysEx(message, to: padOutputs(JamboPad.sideRight))
    }

    func padInputSide(_ source: Int32) -> Int? {
        midiRun.padInputSide[source] ?? midi.inputs.first(where: { $0.id == source }).flatMap { JamboPad.side(name: $0.name) }
    }

    func selectPadEqBand(_ k: Int) {
        guard eqView, (0..<8).contains(k), eqTarget.band(k) != nil else { return }
        eqMenu = nil
        eqMsMenu = nil
        eqDynMenu = nil
        eqBand = k
        if eqListenBand >= 0 { stopEqListen() }
    }

    private func consumePadBluetooth() {
        // The left release and the right gesture may arrive in either order.
        let pad = JamboPad()
        midi.sendSysEx(JamboPad.header + [JamboPad.bluetoothShortcut, 3], to: controllerOutputs(pad))
    }

    /// SysEx с входа: событие контроллера (ROOT — корневая нота, SCALE — гамма; в ответ уйдёт SET_SCALE).
    func controllerSysEx(_ bytes: [UInt8], source: Int32) {
        if let e = JamboPad().event(bytes), case .pad(let side, let thru, let controls, let version) = e {
            padHello(source, side: side, out: PadOut(thru: thru, controls: controls, version: version))
            return
        }
        let port = midiPortName(source, inputs: true, none: "")
        let ms: MidiSettings = settings.midi
        for c in Controllers.all where ms.isOn(c.name) {
            let fromPad = c.name == JamboPad().name && midiRun.padInputSide[source] != nil
            guard fromPad || c.owns(port) else { continue }
            guard let e = c.event(bytes) else { continue }
            switch e {
            case .root(let r): setRoot(r)
            case .scale(let k): setScale(k)
            case .octave(let o): setOctave(o)
            case .length(let n): midiPatternLength(n, source: source)
            case .pageLength(let n, let context):
                guard padPage == midiRun.padPage, context == midiRun.padContext else { return }
                midiPatternLength(n, source: source)
            case .padBluetooth(let down):
                if down { midiRun.padBluetoothInputs.insert(source) }
                else { midiRun.padBluetoothInputs.remove(source) }
                updatePadShortcuts()
            case .padPatterns:
                consumePadBluetooth()
                togglePatterns()
            case .padArp:
                guard padInputSide(source) == JamboPad.sideLeft else { return }
                consumePadBluetooth()
                togglePadArp()
            case .padEqBand(let band):
                guard padInputSide(source) == JamboPad.sideRight else { return }
                selectPadEqBand(band)
            case .padEqualizer:
                guard padInputSide(source) == JamboPad.sideRight else { return }
                consumePadBluetooth()
                toggleEqView()
            case .padChannel(let master, let mode, let down, let button):
                if down && !midiRun.padBluetoothInputs.isEmpty {
                    consumePadBluetooth()
                    return
                }
                let target: Channel = master ? .master : .mix
                switch mode {
                case .select:
                    tapChannel(target)
                case .toggle:
                    // Toggle шлёт одно событие на нажатие. Состояние страницы уже известно JAMbo.
                    if (channelBeforeHold?.channel ?? channel) == target {
                        select(track: selectedTrack)
                    } else {
                        select(channel: target)
                    }
                case .momentary:
                    channelHold(target, source: source, button: button, down: down)
                }
            case .padTempo(let steps):
                consumePadBluetooth()
                setMidiBpm(project.bpm.rounded() + Double(steps))
            case .padKey(let channel, let note):
                midiRun.padKeys[source] = MidiSource(type: .note, ch: channel, num: note)
            case .muteMode, .pad: break
            }
            return
        }
    }

    /// Ответ HELLO с входа source: выходы той же сущности CoreMIDI — пэд этой стороны.
    private func padHello(_ source: Int32, side: Int, out: PadOut) {
        midiRun.padInputSide[source] = side
        if let ent = midi.inputs.first(where: { $0.id == source })?.entity, ent != 0 {
            for o in midi.outputs where o.entity == ent { midiRun.padSide[o.id] = side }
        }
        if midiLearn.pads[side]?.version != out.version {
            midiRun.padProject = []
        }
        for (id, outputSide) in midiRun.padSide where outputSide == side { midiRun.padSoloResetOutputs.remove(id) }
        midiLearn.pads[side] = out
        updateJacks()
        updatePadEqLights(enabled: eqView && settings.midi.isOn(JamboPad().name), force: true)
    }

    /// Разъёмы пэдов с DIN_OUT → выходы пэда (MidiHost шлёт туда ноты дорожек).
    func updateJacks() {
        var j: [Int32: [Int32]] = [:]
        for (side, o) in midiLearn.pads where o.jack {
            let outs: [Int32] = padOutputs(side)
            if !outs.isEmpty { j[JamboPad.jack(side)] = outs }
        }
        midi.setJacks(j)
    }

    /// Выходы для MIDI OUT дорожки и CLOCK OUTPUTS: устройства CoreMIDI и разъёмы пэдов с DIN_OUT.
    var outputChoices: [MidiEndpoint] {
        var all: [MidiEndpoint] = midi.outputs
        for side in [JamboPad.sideLeft, JamboPad.sideRight] {
            if midiLearn.pads[side]?.jack == true && !padOutputs(side).isEmpty {
                all.append(MidiEndpoint(id: JamboPad.jack(side), name: JamboPad.jackName(side)))
            }
        }
        return all
    }

    /// JAMboPAD, разъём MIDI OUT пэда стороны side (SET_MIDI_OUT): сразу на этот пэд, он хранит у себя.
    func setPadMidiOut(_ side: Int, thru: Int? = nil, controls: Bool? = nil) {
        var o: PadOut = midiLearn.pads[side] ?? PadOut(thru: 1, controls: false)
        if let t = thru { o.thru = t }
        if let c = controls { o.controls = c }
        midiLearn.pads[side] = o
        midi.sendSysEx(JamboPad.midiOut(thru: o.thru, controls: o.controls), to: padOutputs(side))
    }
}
