import Core
import AVFoundation
import Foundation

/// Аудиосессия 48 кГц и один AVAudioSourceNode, в колбэке которого считается весь звук (AudioCore.render).
public final class AudioHost {
    public let core = AudioCore()
    let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var observers: [NSObjectProtocol] = []
    private var restartWork: DispatchWorkItem? = nil
    /// Счёт перезапусков движка: звук стоял — шаги секвенсора отстали от MIDI-клока (привязать заново).
    public private(set) var restarts: Int = 0
    private var latency: Double = -1
    /// Диагностика тормозов с USB-аудио (строка «Now:»): смены маршрута; прошлый замер скорости колбэка.
    private(set) var routeChanges: Int = 0
    /// Звук остановлен (stop): перезапуск по смене выхода и по концу прерывания не идёт — сессия свободна для других.
    public private(set) var suspended = false
    /// Последняя смена маршрута: причина и прежний выход (диагностика переключений динамик ↔ интерфейс).
    private(set) var lastRoute: String = ""
    private var rateHost: Double = 0
    private var rateFrames: Int = 0
    private var speed: Double = 0
    private(set) var lastError: String = ""
    /// Запись входа (tap на узле входа) — Audio/InputCapture.swift.
    public let input = InputCapture()
    /// MULTICORE (SETTINGS → AUDIO ENGINE): дорожки синта на помощниках в аудио-группе выхода.
    public var multicore: Bool = true {
        didSet { if multicore != oldValue { refreshPool() } }
    }
    /// Состояние MULTICORE для строки в настройках.
    public private(set) var poolStatus: String = "off"
    private var poolGroup: UnsafeMutableRawPointer? = nil
    private var lastProfile: String = ""
    #if DEBUG
    private let renderedFrames = AtomicCounter()
    private var lifecycleMonitor: LifecycleMonitor?
    #endif

    /// Нагрузка по разделам и доля дорожек синта на помощниках (строка под MULTICORE, раз в 0,5 с; замер включён,
    /// пока открыта вкладка AUDIO ENGINE).
    public var loadLine: String {
        let pool = core.pool
        let all: Int = pool.takeAllJobs()
        let mine: Int = pool.takeHelperJobs()
        if let s = core.profile.read() {
            var parts: [String] = []
            for k in 0..<RenderProfile.count {
                parts.append(RenderProfile.names[k] + " " + String(format: "%.0f%%", s.avg[k] * 100))
            }
            lastProfile = parts.joined(separator: " · ")
        }
        var line: String = lastProfile.isEmpty ? "Load: measuring…" : "Load: " + lastProfile
        if all > 0 { line += " · synth tracks on helpers \(Int((Double(mine) / Double(all) * 100).rounded()))%" }
        return line
    }
    /// Экспорт песни: движок стоит, AudioCore.render зовёт фоновый поток — перезапусков нет.
    private(set) var exporting: Bool = false

    public init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            #if DEBUG
            if let self { LifecycleTrace.mark("audio.engine.configuration \(self.lifecycleState)") }
            #endif
            self?.scheduleRestart()
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            self?.routeChanges += 1
            self?.lastRoute = AudioHost.describe(note)
            self?.refreshLatency()
            #if DEBUG
            if let self {
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
                let outputs = previous?.outputs.map { $0.portType.rawValue }.joined(separator: ",") ?? "unavailable"
                LifecycleTrace.mark("audio.route.change reason=\(reason.map(String.init) ?? "unavailable") previous_outputs=\(outputs) \(self.lifecycleState)", critical: true)
            }
            #endif
        })
        #if DEBUG
        lifecycleMonitor = LifecycleMonitor(frames: renderedFrames, renderMeter: core.cpu) { [weak self] in
            self?.lifecycleState ?? "audio_state=unavailable"
        }
        #endif
    }

    #if DEBUG
    public var lifecycleState: String {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        return "engine_running=\(engine.isRunning) suspended=\(suspended) category=\(session.category.rawValue) mode=\(session.mode.rawValue) sample_rate=\(session.sampleRate) buffer_ms=\(session.ioBufferDuration * 1000) outputs=\(outputs) rendered_frames_total=\(renderedFrames.load())"
    }
    #endif

    /// «причина (прежний выход)» смены маршрута.
    private static func describe(_ note: Notification) -> String {
        let raw: UInt = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
        var why: String = "reason \(raw)"
        if let r = AVAudioSession.RouteChangeReason(rawValue: raw) {
            switch r {
            case .newDeviceAvailable: why = "new device"
            case .oldDeviceUnavailable: why = "device gone"
            case .categoryChange: why = "category change"
            case .override: why = "override"
            case .wakeFromSleep: why = "wake"
            case .noSuitableRouteForCategory: why = "no route"
            case .routeConfigurationChange: why = "configuration"
            default: why = "unknown"
            }
        }
        let prev = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        let was: String = prev?.outputs.map { $0.portName }.joined(separator: ", ") ?? "-"
        return why + " (was " + (was.isEmpty ? "-" : was) + ")"
    }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    /// Запуск звука (при старте приложения и возврате из фона).
    public func start() {
        if exporting { return }
        suspended = false
        #if DEBUG
        let engineStart = LifecycleTrace.operation("audio.start")
        defer { engineStart.end() }
        var sessionStart: TimeInterval?
        #endif
        do {
            trace("audio: session")
            #if DEBUG
            LifecycleTrace.mark("audio.session.begin", critical: true)
            sessionStart = LifecycleTrace.uptime
            #endif
            try configureSession()
            #if DEBUG
            LifecycleTrace.mark("audio.session.active category=\(AVAudioSession.sharedInstance().category.rawValue)", since: sessionStart)
            sessionStart = nil
            #endif
            trace("audio: node")
            if source == nil { attachSource() }
            trace("audio: engine start")
            if !engine.isRunning { try engine.start() }
            refreshLatency()
            refreshPool()
            trace("audio: running")
            #if DEBUG
            LifecycleTrace.mark("audio.engine.ready \(lifecycleState)", critical: true)
            #endif
            lastError = ""
        } catch {
            #if DEBUG
            if let sessionStart {
                LifecycleTrace.mark("audio.session.failed", since: sessionStart, critical: true)
            }
            #endif
            lastError = error.localizedDescription
            trace("audio error: \(lastError)")
        }
    }

    /// Остановка (уход в фон при выключенном BACKGROUND AUDIO).
    public func stop(reason: String, file: String = #fileID, line: UInt = #line, function: String = #function) {
        #if DEBUG
        let site = LifecycleTrace.callSite(file: file, line: line, function: function)
        LifecycleTrace.mark("audio.stop.requested reason=\(reason) \(site) \(lifecycleState)", critical: true)
        #endif
        suspended = true
        restartWork?.cancel()
        restartWork = nil
        engine.pause()
        #if DEBUG
        LifecycleTrace.mark("audio.session.deactivate.begin reason=\(reason) \(site) \(lifecycleState)", critical: true)
        #endif
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            #if DEBUG
            LifecycleTrace.mark("audio.session.deactivate.end reason=\(reason) \(site) result=success", critical: true)
            #endif
        } catch {
            #if DEBUG
            let failure = error as NSError
            LifecycleTrace.mark("audio.session.deactivate.end reason=\(reason) \(site) result=failed domain=\(failure.domain) code=\(failure.code)", critical: true)
            #endif
        }
    }

    /// Смена конфигурации (подключили или отключили USB-аудио — Digitakt и т. п., наушники): уведомления приходят
    /// пачкой, и перезапуск на каждое останавливал звук несколько раз подряд (секвенсор тормозил, экран замирал).
    /// Перезапуск — один, через 0,3 с после последнего уведомления.
    private func scheduleRestart() {
        restartWork?.cancel()
        if exporting { return }
        let work = DispatchWorkItem { [weak self] in self?.restart() }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Только движок: сессия уже настроена (категория и частота те же). Не запустился — полная настройка.
    func restart() {
        restartWork = nil
        if suspended { return }
        restarts += 1
        #if DEBUG
        LifecycleTrace.mark("audio.stop.requested reason=configuration_change \(LifecycleTrace.callSite()) \(lifecycleState)", critical: true)
        #endif
        engine.stop()
        do {
            if source == nil { attachSource() }
            try engine.start()
            refreshLatency()
            refreshPool()
            lastError = ""
        } catch {
            start()
        }
    }

    func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        if InputCapture.granted {
            // Доступ к входу дан (S11e, решение пользователя): сессия всегда в режиме записи — REC без перерыва звука,
            // внешние входы видны в меню. Выход — в динамик (или подключённое устройство).
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try session.setCategory(.playback, mode: .default, options: [])
        }
        try session.setPreferredSampleRate(AudioCore.sampleRate)
        try session.setPreferredIOBufferDuration(256.0 / AudioCore.sampleRate)
        try session.setActive(true)
    }

    private func attachSource() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: AudioCore.sampleRate, channels: 2) else { return }
        let core = self.core
        let clock = HostClock()
        #if DEBUG
        let renderedFrames = self.renderedFrames
        #endif
        let node = AVAudioSourceNode(format: format) { _, timestamp, frameCount, bufferList -> OSStatus in
            let start = mach_absolute_time()
            // Время хоста, когда блок начнёт звучать (без задержки выхода — её добавляет интерфейс).
            let valid: Bool = timestamp.pointee.mFlags.contains(.hostTimeValid)
            let hostTicks: UInt64 = valid ? timestamp.pointee.mHostTime : start
            let host: Double = clock.nanoseconds(hostTicks) / 1e9
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let frames = Int(frameCount)
            if buffers.count >= 2,
               let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
               let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
                core.render(frames: frames, left: left, right: right, host: host)
                #if DEBUG
                renderedFrames.store(renderedFrames.load() &+ frames)
                #endif
            }
            let elapsed: UInt64 = mach_absolute_time() - start
            core.cpu.measure(ns: clock.nanoseconds(elapsed), frames: frames)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        source = node
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        #if DEBUG
        let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
        let reasonText = reason.map { String($0) } ?? "missing"
        let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        LifecycleTrace.mark("audio.interruption type=\(raw) reason=\(reasonText) options=\(options) \(lifecycleState)", critical: true)
        #endif
        // Звук остановлен нами (фон без игры) — сессию не забираем у других приложений (видео и т. п.).
        if type == .ended && !exporting && !suspended { start() }
    }

    /// Экспорт песни (SongExporter): вывод на динамик — стоп; после — снова.
    public func beginExport() {
        exporting = true
        restartWork?.cancel()
        restartWork = nil
        #if DEBUG
        LifecycleTrace.mark("audio.stop.requested reason=offline_export \(LifecycleTrace.callSite()) \(lifecycleState)", critical: true)
        #endif
        engine.pause()
    }

    public func endExport() {
        exporting = false
        do { try engine.start() } catch { start() }
    }

    /// Помощники MULTICORE: столько, сколько советует аудио-группа выхода (без самого аудиопотока); группа сменилась
    /// (перезапуск движка, другой выход) — заново. Без группы — выкл. (помощники без неё запаздывают).
    func refreshPool() {
        let pool = core.pool
        if !multicore || !engine.isRunning {
            pool.stop()
            poolGroup = nil
            poolStatus = multicore ? "waiting for audio" : "off"
            return
        }
        guard let wg = AudioWorkgroup.of(engine.outputNode.audioUnit) else {
            pool.stop()
            poolGroup = nil
            poolStatus = "no audio workgroup — one core"
            return
        }
        let helpers: Int = Swift.max(0, Swift.min(RenderPool.maxHelpers, wg.maxThreads - 1))
        if poolGroup == wg.group && pool.helperCount == helpers { return }
        poolGroup = wg.group
        let sr: Double = AudioCore.sampleRate
        pool.start(helpers) { return wg.enter(sampleRate: sr) }
        poolStatus = "\(helpers + 1) cores (workgroup \(wg.maxThreads))"
    }

    /// Время хоста сейчас (с) и задержка выхода (с) — для записи нот: что слышно сейчас.
    public func hostNow() -> Double {
        return HostClock().now()
    }

    /// Задержка выхода для расчётов (клок, MIDI OUT, запись нот) — запомненная при запуске звука и смене маршрута:
    /// система с USB-аудио (Digitakt) отдаёт то 1, то 11 мс, и моменты шагов дёргались бы на каждом кадре.
    public var outputLatency: Double {
        if latency < 0 { latency = AVAudioSession.sharedInstance().outputLatency }
        return latency
    }

    /// Перечитать задержку выхода (маршрут сменился или звук перезапущен).
    private func refreshLatency() {
        latency = AVAudioSession.sharedInstance().outputLatency
    }

    /// Скорость колбэка: отсчётов за время с прошлого замера к 48 000 в секунду, % (100 — звук идёт вовремя; меньше —
    /// колбэк зовут реже, секвенсор тормозит). Замер не чаще раза в 0,4 с.
    private func renderSpeed() -> Int {
        let now: Double = HostClock().now()
        let frames: Int = core.framesRendered
        if rateHost > 0 && now - rateHost >= 0.4 {
            speed = Double(frames - rateFrames) / (now - rateHost) / AudioCore.sampleRate
        }
        if rateHost == 0 || now - rateHost >= 0.4 {
            rateHost = now
            rateFrames = frames
        }
        return Int((speed * 100).rounded())
    }

    /// Фактическое состояние звука — строка «Now:» в DIAGNOSTICS.
    public var statusLine: String {
        let s = AVAudioSession.sharedInstance()
        let rate = String(format: "%.1f kHz", s.sampleRate / 1000)
        let buffer = Int((s.ioBufferDuration * s.sampleRate).rounded())
        // Сейчас у системы и (в скобках, если другая) — по которой считаются клок и MIDI OUT.
        var lat = String(format: "%.1f ms", s.outputLatency * 1000)
        let used: Double = outputLatency
        if abs(used - s.outputLatency) > 0.0005 { lat += String(format: " (using %.1f ms)", used * 1000) }
        let state = engine.isRunning ? "running" : "stopped"
        var line = "\(rate) · buffer \(buffer) · output latency \(lat) · \(state)"
        if abs(s.sampleRate - AudioCore.sampleRate) > 1 { line += " (48 kHz requested)" }
        let out: String = s.currentRoute.outputs.map { $0.portName }.joined(separator: ", ")
        let inp: String = s.currentRoute.inputs.map { $0.portName }.joined(separator: ", ")
        line += " · out: \(out.isEmpty ? "-" : out) · in: \(inp.isEmpty ? "-" : inp)"
        line += " · restarts \(restarts) · route changes \(routeChanges)"
        if !lastRoute.isEmpty { line += " · last: " + lastRoute }
        line += " · audio speed \(renderSpeed())%"
        return line
    }
}

/// Перевод тиков mach_absolute_time в наносекунды (без выделений — годится для колбэка).
public struct HostClock {
    /// Сейчас, секунды хоста (та же шкала, что host у блока).
    public func now() -> Double {
        return nanoseconds(mach_absolute_time()) / 1e9
    }

    private let scale: Double

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        scale = Double(info.numer) / Double(info.denom)
    }

    @inline(__always)
    func nanoseconds(_ ticks: UInt64) -> Double {
        return Double(ticks) * scale
    }

    /// Секунды хоста → такты mach (метки времени CoreMIDI); прошлое — 0 (сразу).
    public func ticks(seconds: Double) -> UInt64 {
        let t: Double = seconds * 1e9 / scale
        return t > 0 ? UInt64(t) : 0
    }
}
