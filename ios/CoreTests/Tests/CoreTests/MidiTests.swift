import XCTest
@testable import Core

final class MidiTests: XCTestCase {
    func testMasterEQPadPacketKeepsLegacyFirmwareCompatible() {
        let prefix = JamboPad.header + [JamboPad.eqPads]
        let colors: [UInt8] = [2, 1, 0, 0, 1, 0, 0, 0]
        XCTAssertEqual(JamboPad.eqPadsMessage(colors, master: true, version: 0x00090E), prefix + colors)
        XCTAssertEqual(JamboPad.eqPadsMessage(colors, master: true, version: 0x00090F), prefix + colors + [0])
        XCTAssertEqual(JamboPad.eqPadsMessage(colors, master: false, version: 0x00090F), prefix + colors)
        XCTAssertEqual(JamboPad.eqPadsMessage([], master: true, version: 0x00090F), prefix + [127])
    }

    func testJamboPadBluetoothShortcutEvents() {
        let pad = JamboPad()
        let prefix = JamboPad.header + [JamboPad.bluetoothShortcutEvent]
        XCTAssertEqual(pad.event(prefix + [0]), .padBluetooth(false))
        XCTAssertEqual(pad.event(prefix + [1]), .padBluetooth(true))
        XCTAssertEqual(pad.event(prefix + [2]), .padPatterns)
        XCTAssertEqual(pad.event(prefix + [3]), .padEqualizer)
        XCTAssertEqual(pad.event(prefix + [4]), .padArp)
        for band in 0..<8 {
            XCTAssertEqual(pad.event(prefix + [UInt8(8 + band)]), .padEqBand(band))
        }
        XCTAssertNil(pad.event(prefix + [16]))
        let channel = JamboPad.header + [0x6F]
        XCTAssertEqual(pad.event(channel + [0, 0, 1, 3]), .padChannel(master: false, mode: .momentary, down: true, button: 3))
        XCTAssertEqual(pad.event(channel + [0, 0, 0, 3]), .padChannel(master: false, mode: .momentary, down: false, button: 3))
        XCTAssertEqual(pad.event(channel + [1, 1, 0, 4]), .padChannel(master: true, mode: .toggle, down: false, button: 4))
        XCTAssertEqual(pad.event(channel + [1, 2, 1, 4]), .padChannel(master: true, mode: .select, down: true, button: 4))
        XCTAssertNil(pad.event(channel + [1, 2, 0, 4]))
        XCTAssertNil(pad.event(channel + [2, 0, 1, 4]))
        XCTAssertNil(pad.event(channel + [1, 1, 1, 10]))
        XCTAssertEqual(pad.event(prefix + [61]), .padTempo(-3))
        XCTAssertEqual(pad.event(prefix + [65]), .padTempo(1))
        XCTAssertNil(pad.event(prefix + [64]))
        XCTAssertNil(pad.event(prefix + [97]))
        XCTAssertNil(pad.event(prefix + [65, 65]))
    }

    func testAbsoluteModulationPickup() {
        var pickup = MidiPickup()
        XCTAssertFalse(pickup.accept(0.9, target: 0.5, tolerance: 0.016))
        XCTAssertFalse(pickup.accept(0.7, target: 0.5, tolerance: 0.016))
        XCTAssertTrue(pickup.accept(0.49, target: 0.5, tolerance: 0.016))
        XCTAssertTrue(pickup.accept(0.3, target: 0.49, tolerance: 0.016))

        var crossing = MidiPickup()
        XCTAssertFalse(crossing.accept(0.2, target: 0.5, tolerance: 0.016))
        XCTAssertTrue(crossing.accept(0.6, target: 0.5, tolerance: 0.016))
    }

    func testParseChannelMessages() {
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0x93, 60, 100)),
                       MidiMessage(kind: .noteOn, channel: 3, data1: 60, data2: 100))
        // Note On с силой 0 — Note Off.
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0x90, 60, 0))?.kind, .noteOff)
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0x8F, 61, 40)),
                       MidiMessage(kind: .noteOff, channel: 15, data1: 61, data2: 40))
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0xB1, 20, 127)),
                       MidiMessage(kind: .cc, channel: 1, data1: 20, data2: 127))
        // Pitch bend, aftertouch — не нужны.
        XCTAssertNil(MidiMessage.parse(MidiMessage.ump(status: 0xE0, 0, 64)))
        XCTAssertNil(MidiMessage.parse(MidiMessage.ump(status: 0xD0, 10, 0)))
    }

    func testParseRealtime() {
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0xF8, 0, 0))?.kind, .clock)
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0xFA, 0, 0))?.kind, .start)
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0xFB, 0, 0))?.kind, .cont)
        XCTAssertEqual(MidiMessage.parse(MidiMessage.ump(status: 0xFC, 0, 0))?.kind, .stop)
        XCTAssertTrue(MidiMessage(kind: .clock).isRealtime)
        XCTAssertFalse(MidiMessage(kind: .cc).isRealtime)
    }

    /// Пакет из нескольких сообщений: SysEx (2 слова) и MIDI 2.0 (2 слова) пропускаются целиком.
    func testParsePacketSkipsLongMessages() {
        let words: [UInt32] = [
            MidiMessage.ump(status: 0x90, 36, 90),
            0x3016_F07E, 0x0000_0000,           // SysEx7, 2 слова
            0x4090_2400, 0xFFFF_0000,           // MIDI 2.0 Note On, 2 слова
            MidiMessage.ump(status: 0xF8, 0, 0),
            MidiMessage.ump(status: 0x80, 36, 0),
        ]
        let out: [MidiMessage] = words.withUnsafeBufferPointer { MidiMessage.parse(words: $0) }
        XCTAssertEqual(out.map { $0.kind }, [.noteOn, .clock, .noteOff])
        XCTAssertEqual(out[0].data1, 36)
    }

    /// MIDI дорожки: по умолчанию вход — NONE (8.11); канал ALL — только выбранная дорожка, канал 1–16 — всегда;
    /// устройство; вход выключен.
    func testTrackNoteRouting() {
        var p = Project()
        while p.tracks.count < 4 { p.tracks.append(Track(index: p.tracks.count)) }
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 2, selected: 1), [], "по умолчанию ноты не принимаются")
        for i in p.tracks.indices { p.tracks[i].midi.inOn = true }
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 2, selected: 1), [1])
        p.tracks[3].midi.inChannel = 3
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 2, selected: 1), [1, 3])
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 0, selected: 1), [1])
        p.tracks[3].midi.inDevice = 77
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 2, selected: 1), [1])
        XCTAssertEqual(TrackMidi.tracks(p, source: 77, channel: 2, selected: 3), [3])
        p.tracks[1].midi.inOn = false
        XCTAssertEqual(TrackMidi.tracks(p, source: 9, channel: 2, selected: 1), [])
    }

    /// MIDI дорожки сохраняется в проекте; прежние проекты без него — по умолчанию; плохой канал — по умолчанию.
    func testTrackMidiCoding() throws {
        var t = Track(index: 0)
        t.midi.inDevice = -5
        t.midi.inName = "Keys"
        t.midi.inChannel = 10
        t.midi.outDevice = 42
        t.midi.outName = "Synth"
        t.midi.outChannel = 16
        let back = try JSONDecoder().decode(Track.self, from: try JSONEncoder().encode(t))
        XCTAssertEqual(back.midi, t.midi)
        XCTAssertTrue(back.midi.sends)
        let old = try JSONDecoder().decode(Track.self, from: Data("{\"name\":\"1\"}".utf8))
        XCTAssertEqual(old.midi, TrackMidi())
        XCTAssertFalse(old.midi.sends)
        let bad = try JSONDecoder().decode(TrackMidi.self, from: Data("{\"inChannel\":40,\"outChannel\":0}".utf8))
        XCTAssertEqual(bad.inChannel, 0)
        XCTAssertEqual(bad.outChannel, 1)
    }

    /// Старые проекты (до версии 8): вход, оставленный по умолчанию, — NONE; выбранные устройство или канал остаются.
    func testMigrateMidiIn() throws {
        var p = Project()
        p.version = 7
        for i in p.tracks.indices { p.tracks[i].midi.inOn = true }
        p.tracks[1].midi.inChannel = 5
        p.tracks[2].midi.inDevice = 9
        p.repair()
        XCTAssertEqual(p.version, 12)
        XCTAssertFalse(p.tracks[0].midi.inOn)
        XCTAssertTrue(p.tracks[1].midi.inOn)
        XCTAssertTrue(p.tracks[2].midi.inOn)
    }

    func testVelocity() {
        XCTAssertEqual(MidiSettings.velocity(127, sensitive: true), 1)
        XCTAssertEqual(MidiSettings.velocity(0, sensitive: true), 1.0 / 127, accuracy: 1e-9)
        XCTAssertEqual(MidiSettings.velocity(20, sensitive: false), 1)
        XCTAssertNotEqual(MidiSettings.keyId(track: 0, channel: 0, note: 60), MidiSettings.keyId(track: 0, channel: 1, note: 60))
        XCTAssertNotEqual(MidiSettings.keyId(track: 0, channel: 1, note: 60), MidiSettings.keyId(track: 1, channel: 1, note: 60))
        XCTAssertLessThan(MidiSettings.keyId(track: 15, channel: 15, note: 127), 0)
    }

    /// Настройки MIDI хранятся в AppSettings; старые настройки без них читаются со значениями по умолчанию.
    func testSettingsCoding() throws {
        var a = AppSettings()
        a.midi.pressTouch = false
        let back = AppSettings.decode(a.encode())
        XCTAssertEqual(back.midi, a.midi)
        let old = AppSettings.decode(Data("{\"velocity\":true}".utf8))
        XCTAssertEqual(old.midi, MidiSettings())
        XCTAssertTrue(old.velocity)
        // Прежние noteChannel, noteRoute и общий вход input (до 8.11) пропускаются.
        let bad = AppSettings.decode(Data("{\"midi\":{\"noteChannel\":40,\"input\":5}}".utf8))
        XCTAssertEqual(bad.midi, MidiSettings())
        // Нажатие ручки как касание: по умолчанию ON, сохраняется.
        XCTAssertTrue(old.midi.pressTouch)
        var b = AppSettings()
        b.midi.pressTouch = false
        let c = AppSettings.decode(b.encode())
        XCTAssertFalse(c.midi.pressTouch)
    }

    /// Своя запись перечислений (CaseCoding) — в прежнем формате синтезированной Codable (18.11).
    func testCaseCodingFormat() throws {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        func json<T: Encodable>(_ v: T) throws -> String { return String(data: try e.encode(v), encoding: .utf8)! }
        XCTAssertEqual(try json(MidiTarget.knob(3)), "{\"knob\":{\"_0\":3}}")
        XCTAssertEqual(try json(MidiTarget.press(5)), "{\"press\":{\"_0\":5}}")
        XCTAssertEqual(try json(MidiTarget.button("PLAY")), "{\"button\":{\"_0\":\"PLAY\"}}")
        XCTAssertEqual(try json(MidiPort.standard), "{\"standard\":{}}")
        XCTAssertEqual(try json(MidiPort.none), "{\"none\":{}}")
        XCTAssertEqual(try json(MidiPort.device(-5)), "{\"device\":{\"_0\":-5}}")
        XCTAssertEqual(try json(MidiPort.controller("JAMboPAD")), "{\"controller\":{\"_0\":\"JAMboPAD\"}}")
        XCTAssertEqual(try json(MidiPressAction.param), "{\"param\":{}}")
        XCTAssertEqual(try json(MidiPressAction.button("REC")), "{\"button\":{\"_0\":\"REC\"}}")
        let d = JSONDecoder()
        func back<T: Decodable>(_ t: T.Type, _ s: String) -> T? { return try? d.decode(t, from: Data(s.utf8)) }
        XCTAssertEqual(back(MidiTarget.self, "{\"press\":{\"_0\":7}}"), .press(7))
        XCTAssertEqual(back(MidiPort.self, "{\"device\":{\"_0\":123}}"), .device(123))
        XCTAssertEqual(back(MidiPort.self, "{\"none\":{}}"), MidiPort.none)
        XCTAssertEqual(back(MidiPressAction.self, "{\"reset\":{}}"), .reset)
        XCTAssertNil(back(MidiTarget.self, "{\"knobs\":{\"_0\":1}}"))
        XCTAssertNil(back(MidiTarget.self, "{}"))
    }
}
