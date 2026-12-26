import Core
import Foundation

/// MIDI OUT дорожек: свой поток с адаптивным таймером разбирает очередь нот колбэка (Sampler.midiOut), MidiOutPlan даёт
/// Note On и Note Off с моментами, когда слышен звук (+ MIDI OFFSET), MidiHost шлёт их с метками времени CoreMIDI.
/// Выходы дорожек, задержку выхода и MIDI OFFSET задаёт главный поток (update) — под замком.
public final class MidiOutPump: @unchecked Sendable {
    private let core: AudioCore
    private let host: MidiHost
    private let queue = DispatchQueue(label: "JAMbo.midiOut", qos: .userInteractive)
    private var timer: DispatchSourceTimer? = nil
    private let lock = NSLock()
    private var routes: [MidiOutRoute?] = []
    private var latency: Double = 0
    private var offset: Double = 0
    private var playing = false
    private var hasRoutes = false
    /// Меняется только на queue после запуска таймера.
    private var interval = 1
    /// Только в потоке queue.
    private var plan = MidiOutPlan()
    private let clock = HostClock()

    public init(core: AudioCore, host: MidiHost) {
        self.core = core
        self.host = host
    }

    public func start() {
        if timer != nil { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// Главный поток: выходы дорожек (по номеру), задержка выхода звука и MIDI OFFSET (с).
    public func update(routes r: [MidiOutRoute?], latency l: Double, offset o: Double, playing p: Bool) {
        lock.lock()
        let wake = routes != r || playing != p
        routes = r
        latency = l
        offset = o
        playing = p
        hasRoutes = r.contains { $0 != nil }
        lock.unlock()
        if wake { queue.async { [weak self] in self?.tick() } }
    }

    private func poll(every ms: Int) {
        guard ms != interval else { return }
        interval = ms
        timer?.schedule(deadline: .now() + .milliseconds(ms), repeating: .milliseconds(ms),
                        leeway: .microseconds(500))
    }

    private func tick() {
        lock.lock()
        let r: [MidiOutRoute?] = routes
        let lat: Double = latency
        let off: Double = offset
        let activeRoutes = hasRoutes
        let transportRunning = playing
        lock.unlock()
        let notes = core.sampler.midiOut
        if notes.count == 0 && !plan.hasNotes {
            poll(every: activeRoutes ? (transportRunning ? 1 : 4) : 16)
            return
        }
        let now: Double = clock.now()
        let c = core.sequencer.clock.read()
        let sr: Double = AudioCore.sampleRate
        var sends: [MidiOutPlan.Send] = []
        while let e = notes.pop() {
            // Кадр события → момент, когда он слышен (нет времени блока — сейчас).
            var t: Double = now + lat
            if c.blockHost > 0 { t = c.blockHost + (Double(e.frame) - c.blockFrame) / sr + lat }
            let ti: Int = Int(e.track)
            let route: MidiOutRoute? = ti >= 0 && ti < r.count ? r[ti] : nil
            sends += plan.add(e, time: t + off, route: route, sampleRate: sr)
        }
        sends += plan.due(now: now, ahead: 0.02)
        // Даже при снятом маршруте ждём Note Off уже отправленных нот.
        poll(every: plan.hasNotes || (activeRoutes && transportRunning) ? 1 : (activeRoutes ? 4 : 16))
        if sends.isEmpty { return }
        var byDest: [Int32: [(at: UInt64, word: UInt32)]] = [:]
        for s in sends {
            byDest[s.dest, default: []].append((at: clock.ticks(seconds: s.time), word: s.word))
        }
        host.sendNotes(byDest)
    }
}
