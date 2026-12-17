import Core
import CoreMIDI
import Foundation
import Observation

/// Устройство MIDI в меню: uniqueID CoreMIDI и имя.
public struct MidiEndpoint: Identifiable, Equatable {
    public let id: Int32
    public let name: String
    /// uniqueID сущности CoreMIDI (вход и выход одного устройства — одна сущность; 0 — нет): по нему ответ пэда
    /// на входе сопоставляется с его выходом.
    public var entity: Int32 = 0

    public init(id: Int32, name: String, entity: Int32 = 0) {
        self.id = id
        self.name = name
        self.entity = entity
    }
}

/// CoreMIDI (S13a): клиент, вход со всех источников (USB, сеть, Bluetooth — всё, что видит система), список
/// устройств. Сообщения приходят в потоке CoreMIDI и уходят на главный поток (ноты, CC); клок — в S13e.
/// Обратная связь (S13d) — send с главного потока, по таймеру UI (вне колбэка).
@Observable
public final class MidiHost {
    /// Входы и выходы — для меню DEVICES (обновляются при подключении и отключении).
    public private(set) var inputs: [MidiEndpoint] = []
    public private(set) var outputs: [MidiEndpoint] = []
    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var inPort = MIDIPortRef()
    @ObservationIgnored private var outPort = MIDIPortRef()
    @ObservationIgnored private var connected: [MIDIEndpointRef] = []
    /// Выходы по uniqueID (обратная связь); растёт при каждом переподключении — значения шлются заново.
    @ObservationIgnored private var destinations: [Int32: MIDIEndpointRef] = [:]
    @ObservationIgnored public private(set) var generation: Int = 0
    /// Буфер отправки (один, на главном потоке): один пакет на 64 слова.
    @ObservationIgnored private let sendList = UnsafeMutablePointer<MIDIEventList>.allocate(capacity: 1)
    /// Ноты MIDI OUT дорожек (MidiOutPump, свой поток): свой буфер; выходы — копией под замком.
    @ObservationIgnored private let noteList = UnsafeMutablePointer<MIDIEventList>.allocate(capacity: 1)
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var shared: [Int32: MIDIEndpointRef] = [:]
    /// Разъёмы пэдов JAMboPAD (JamboPad.jack) → выходы этого пэда: ноты туда уходят командой DIN_OUT. Под замком.
    @ObservationIgnored private var jacks: [Int32: [Int32]] = [:]
    @ObservationIgnored public private(set) var started: Bool = false
    /// Сообщение, uniqueID источника и время прихода (секунды хоста, метка пакета) — на главном потоке.
    @ObservationIgnored public var onMessage: ((MidiMessage, Int32, Double) -> Void)? = nil
    /// Готовый SysEx (байты без F0 и F7) и uniqueID источника — на главном потоке.
    @ObservationIgnored public var onSysEx: (([UInt8], Int32) -> Void)? = nil
    /// Сборка SysEx по входам — только в потоке CoreMIDI.
    @ObservationIgnored private var sysexReaders: [Int32: SysExReader] = [:]

    public init() {}

    public func start() {
        if started { return }
        let made: OSStatus = MIDIClientCreateWithBlock("JAMbo" as CFString, &client) { [weak self] note in
            guard note.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { self?.reconnect() }
        }
        guard made == noErr else { return }
        let port: OSStatus = MIDIInputPortCreateWithProtocol(client, "JAMbo In" as CFString, ._1_0, &inPort) { [weak self] list, ref in
            self?.receive(list, ref)
        }
        guard port == noErr else { return }
        _ = MIDIOutputPortCreate(client, "JAMbo Out" as CFString, &outPort)
        started = true
        reconnect()
    }

    /// Подключить новые источники, отключить пропавшие и перечитать списки устройств. Подключённые не трогаются:
    /// при подключении USB система шлёт несколько уведомлений подряд, и переподключение всех входов на каждое
    /// теряло тики клока (темп по ним проседал — секвенсор тормозил).
    private func reconnect() {
        var ins: [MidiEndpoint] = []
        var now: [MIDIEndpointRef] = []
        let n: Int = MIDIGetNumberOfSources()
        var i: Int = 0
        while i < n {
            let src: MIDIEndpointRef = MIDIGetSource(i)
            let id: Int32 = MidiHost.uniqueID(src)
            if connected.contains(src) {
                now.append(src)
            } else {
                // uniqueID источника — в refCon подключения: по нему фильтр входа (MIDI → DEVICES).
                let ref: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(bitPattern: Int(id))
                if MIDIPortConnectSource(inPort, src, ref) == noErr { now.append(src) }
            }
            ins.append(MidiEndpoint(id: id, name: MidiHost.name(src), entity: MidiHost.entity(src)))
            i += 1
        }
        for src in connected where !now.contains(src) { MIDIPortDisconnectSource(inPort, src) }
        connected = now
        var outs: [MidiEndpoint] = []
        var dests: [Int32: MIDIEndpointRef] = [:]
        let m: Int = MIDIGetNumberOfDestinations()
        var j: Int = 0
        while j < m {
            let dst: MIDIEndpointRef = MIDIGetDestination(j)
            let id: Int32 = MidiHost.uniqueID(dst)
            outs.append(MidiEndpoint(id: id, name: MidiHost.name(dst), entity: MidiHost.entity(dst)))
            dests[id] = dst
            j += 1
        }
        inputs = ins
        outputs = outs
        destinations = dests
        lock.lock()
        shared = dests
        lock.unlock()
        generation += 1
    }

    /// Выход подключён (по uniqueID).
    public func hasDestination(_ id: Int32) -> Bool {
        return destinations[id] != nil
    }

    /// Сообщения UMP (по слову) на выход: по 16 слов на список — помещается в MIDIEventList, даже если каждое слово
    /// займёт свой пакет (MIDIEventListAdd без места вернул бы NULL). Только с главного потока.
    public func send(_ words: [UInt32], to id: Int32) {
        guard started, let dst = destinations[id], !words.isEmpty else { return }
        let size: Int = MemoryLayout<MIDIEventList>.size
        var packet: UnsafeMutablePointer<MIDIEventPacket> = MIDIEventListInit(sendList, ._1_0)
        var count: Int = 0
        var i: Int = 0
        while i < words.count {
            if count >= 16 {
                MIDISendEventList(outPort, dst, sendList)
                packet = MIDIEventListInit(sendList, ._1_0)
                count = 0
            }
            // Сообщение целиком (SysEx — 2 слова): по длине из его типа.
            let n: Int = min(MidiMessage.wordCount(words[i]), words.count - i)
            var msg: [UInt32] = Array(words[i..<(i + n)])
            packet = MIDIEventListAdd(sendList, size, packet, 0, n, &msg)
            count += n
            i += n
        }
        MIDISendEventList(outPort, dst, sendList)
    }

    /// SysEx (байты без F0 и F7) на выходы ids. Только с главного потока.
    public func sendSysEx(_ bytes: [UInt8], to ids: [Int32]) {
        let words: [UInt32] = SysEx7.words(bytes)
        for id in ids { send(words, to: id) }
    }

    private enum InputEvent {
        case message(MidiMessage, Double)
        case sysex([UInt8])
    }

    /// Поток CoreMIDI: CC и SysEx передаются на главный поток в порядке получения.
    private func receive(_ list: UnsafePointer<MIDIEventList>, _ ref: UnsafeMutableRawPointer?) {
        let source: Int32 = Int32(truncatingIfNeeded: Int(bitPattern: ref))
        let clock = HostClock()
        var events: [InputEvent] = []
        for packet in list.unsafeSequence() {
            let stamp: UInt64 = packet.pointee.timeStamp
            let at: Double = stamp > 0 ? clock.nanoseconds(stamp) / 1e9 : clock.now()
            let count: Int = Int(packet.pointee.wordCount)
            var words = packet.pointee.words
            withUnsafeBytes(of: &words) { raw in
                let all = raw.bindMemory(to: UInt32.self)
                let end = min(count, all.count)
                var i = 0
                while i < end {
                    let word = all[i]
                    if let message = MidiMessage.parse(word) {
                        events.append(.message(message, at))
                    } else if word >> 28 == 0x3 && i + 1 < end {
                        var reader = sysexReaders[source] ?? SysExReader()
                        if let bytes = reader.feed(word, all[i + 1]) { events.append(.sysex(bytes)) }
                        sysexReaders[source] = reader
                    }
                    i += MidiMessage.wordCount(word)
                }
            }
        }
        if events.isEmpty { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for event in events {
                switch event {
                case .message(let message, let at): self.onMessage?(message, source, at)
                case .sysex(let bytes): self.onSysEx?(bytes, source)
                }
            }
        }
    }

    /// Сообщения с метками времени (такты mach) на выходы ids (клок — на несколько устройств): по 16 на список.
    public func sendTimed(_ events: [(at: UInt64, word: UInt32)], to ids: [Int32]) {
        guard started, !events.isEmpty else { return }
        var dsts: [MIDIEndpointRef] = []
        for i in ids {
            if let d = destinations[i] { dsts.append(d) }
        }
        let size: Int = MemoryLayout<MIDIEventList>.size
        for dst in dsts {
            var packet: UnsafeMutablePointer<MIDIEventPacket> = MIDIEventListInit(sendList, ._1_0)
            var count: Int = 0
            for e in events {
                if count == 16 {
                    MIDISendEventList(outPort, dst, sendList)
                    packet = MIDIEventListInit(sendList, ._1_0)
                    count = 0
                }
                var word: UInt32 = e.word
                packet = MIDIEventListAdd(sendList, size, packet, e.at, 1, &word)
                count += 1
            }
            MIDISendEventList(outPort, dst, sendList)
        }
    }

    /// Разъёмы пэдов и их выходы (главный поток, при ответе пэда на HELLO).
    public func setJacks(_ j: [Int32: [Int32]]) {
        lock.lock()
        jacks = j
        lock.unlock()
    }

    /// Ноты MIDI OUT дорожек с метками времени (такты mach) по выходам — только из потока MidiOutPump. На разъём пэда —
    /// каждое сообщение своим SysEx DIN_OUT на выходы пэда.
    func sendNotes(_ byDest: [Int32: [(at: UInt64, word: UInt32)]]) {
        guard started, !byDest.isEmpty else { return }
        lock.lock()
        let dests: [Int32: MIDIEndpointRef] = shared
        let pads: [Int32: [Int32]] = jacks
        lock.unlock()
        for (id, events) in byDest where !events.isEmpty {
            if let outs = pads[id] {
                var packed: [(at: UInt64, words: [UInt32])] = []
                for e in events {
                    let b: [UInt8] = [UInt8((e.word >> 16) & 0xFF), UInt8((e.word >> 8) & 0x7F), UInt8(e.word & 0x7F)]
                    packed.append((at: e.at, words: SysEx7.words(JamboPad.dinOutSysEx(b))))
                }
                for o in outs {
                    if let dst = dests[o] { sendList(packed, dst) }
                }
            } else if let dst = dests[id] {
                sendList(events.map { (at: $0.at, words: [$0.word]) }, dst)
            }
        }
    }

    /// Сообщения (слова одного сообщения — вместе) с метками времени на выход: по 16 слов на список.
    private func sendList(_ msgs: [(at: UInt64, words: [UInt32])], _ dst: MIDIEndpointRef) {
        let size: Int = MemoryLayout<MIDIEventList>.size
        var packet: UnsafeMutablePointer<MIDIEventPacket> = MIDIEventListInit(noteList, ._1_0)
        var count: Int = 0
        for m in msgs {
            var i: Int = 0
            while i < m.words.count {
                let n: Int = min(MidiMessage.wordCount(m.words[i]), m.words.count - i)
                if count + n > 16 {
                    MIDISendEventList(outPort, dst, noteList)
                    packet = MIDIEventListInit(noteList, ._1_0)
                    count = 0
                }
                var w: [UInt32] = Array(m.words[i..<(i + n)])
                packet = MIDIEventListAdd(noteList, size, packet, m.at, n, &w)
                count += n
                i += n
            }
        }
        MIDISendEventList(outPort, dst, noteList)
    }

    /// Отменить отправленные, но ещё не ушедшие по времени сообщения на выходах ids.
    public func flush(_ ids: [Int32]) {
        guard started else { return }
        for i in ids {
            if let dst = destinations[i] { MIDIFlushOutput(dst) }
        }
    }

    private static func uniqueID(_ obj: MIDIObjectRef) -> Int32 {
        var v: Int32 = 0
        MIDIObjectGetIntegerProperty(obj, kMIDIPropertyUniqueID, &v)
        return v
    }

    private static func entity(_ ep: MIDIEndpointRef) -> Int32 {
        var e: MIDIEntityRef = 0
        if MIDIEndpointGetEntity(ep, &e) != noErr || e == 0 { return 0 }
        return uniqueID(e)
    }

    private static func name(_ obj: MIDIObjectRef) -> String {
        var s: Unmanaged<CFString>? = nil
        MIDIObjectGetStringProperty(obj, kMIDIPropertyDisplayName, &s)
        guard let cf = s?.takeRetainedValue() else { return "MIDI" }
        return cf as String
    }
}
