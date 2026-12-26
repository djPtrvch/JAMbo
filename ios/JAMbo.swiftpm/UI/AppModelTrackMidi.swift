import Core
import JAMboAudio
import Foundation

/// MIDI дорожек (меню звука → MIDI): правка с UNDO, выходы для MidiOutPump (каждый кадр UI), ноты с входов —
/// на дорожки по их входу (TrackMidi).
extension AppModel {
    /// Правка MIDI выбранной дорожки (одна запись UNDO). Держащиеся ноты отпускаются на прежний выход (MidiOutPlan).
    func editTrackMidi(_ change: (inout TrackMidi) -> Void) {
        editTrack { t in change(&t.midi) }
    }

    /// Выходы дорожек, задержка выхода и MIDI OFFSET — в MidiOutPump; поток запускается с первым выходом.
    func tickMidiOut() {
        var routes: [MidiOutRoute?] = []
        var any: Bool = false
        for tr in project.tracks {
            // Экспорт песни — ноты наружу не идут (секвенсор играет быстрее реального времени).
            if let d = tr.midi.outDevice, !songExport.running {
                routes.append(MidiOutRoute(dest: d, channel: tr.midi.outChannel - 1))
                any = true
            } else {
                routes.append(nil)
            }
        }
        if midiOutPump == nil {
            if !any { return }
            let p = MidiOutPump(core: audio.core, host: midi)
            p.start()
            midiOutPump = p
        }
        midiOutPump?.update(routes: routes, latency: audio.outputLatency,
                            offset: Double(settings.sync.midiOffset) / 1000, playing: playing)
    }

    /// Нота с входа source (не назначенная): как клавиша на каждой дорожке, вход которой её принимает.
    func midiNote(_ msg: MidiMessage, source: Int32) {
        let key = MidiButtonInput(endpoint: source, message: MidiSource(type: .note, ch: msg.channel, num: msg.data1))
        if msg.kind == .noteOff {
            midiRun.noteInputs.remove(key)
            for t in 0..<Params.maxTracks {
                let id: Int = MidiSettings.keyId(track: t, channel: msg.channel, note: msg.data1, source: source)
                if keyHolds[id] != nil { keyUp(id: id) }
            }
            return
        }
        guard msg.kind == .noteOn else { return }
        let v: Double = MidiSettings.velocity(msg.data2, sensitive: settings.velocity)
        var tracks = TrackMidi.tracks(project, source: source, channel: msg.channel, selected: selectedTrack)
        let explicit = project.tracks.contains { track in
            track.midi.inOn && (track.midi.inDevice == nil || track.midi.inDevice == source)
        }
        let pad = JamboPad()
        if tracks.isEmpty && !explicit && settings.midi.isOn(pad.name) &&
            pad.owns(midiPortName(source, inputs: true, none: "")) &&
            project.tracks.indices.contains(selectedTrack) {
            tracks = [selectedTrack]
        }
        if !tracks.isEmpty { midiRun.noteInputs.insert(key) }
        for t in tracks {
            let id: Int = MidiSettings.keyId(track: t, channel: msg.channel, note: msg.data1, source: source)
            // Повторный Note On без Note Off — прежняя нота отпускается.
            if keyHolds[id] != nil { keyUp(id: id) }
            let notes = chordEnabled(track: t)
                ? Scales.chord(scale: project.scale, root: project.root, midiNote: msg.data1, kind: chordKind[t])
                : [msg.data1]
            keyDown(id: id, notes: notes, velocity: v, track: t)
        }
    }
}
