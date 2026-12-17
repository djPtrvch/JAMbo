#if DEBUG
import Core
import Darwin
import Foundation
import Synchronization

/// One non-real-time sampler. A single main-queue probe can be outstanding, even if the UI stalls.
final class LifecycleMonitor: @unchecked Sendable {
    private struct Probe {
        var sentAt: TimeInterval?
        var delay: TimeInterval?
        var stallReported = false
        var audioState = "audio_state=awaiting_main"
    }

    private let probe = Mutex(Probe())
    private let queue = DispatchQueue(label: "app.jambo.lifecycle-monitor", qos: .utility)
    private let timer: DispatchSourceTimer
    private let mainThread: thread_t?
    private let frames: AtomicCounter
    private let renderMeter: CPUMeter
    private let readAudioState: @Sendable () -> String
    // Accessed only by the sampler queue.
    private var previous: (time: TimeInterval, process: Double?, main: Double?)?
    private var previousFrames = 0

    init(frames: AtomicCounter, renderMeter: CPUMeter, readAudioState: @escaping @Sendable () -> String) {
        self.frames = frames
        self.renderMeter = renderMeter
        self.readAudioState = readAudioState
        mainThread = Thread.isMainThread ? mach_thread_self() : nil
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }

    deinit {
        timer.cancel()
        if let mainThread { mach_port_deallocate(mach_task_self_, mainThread) }
    }

    private func sample() {
        let now = LifecycleTrace.uptime
        let observation = probe.withLock { state in
            let pending = state.sentAt.map { now - $0 }
            let stalled = (pending ?? 0) >= 2 && !state.stallReported
            if stalled { state.stallReported = true }
            let submit = state.sentAt == nil
            let result = (pending, state.delay, stalled, submit, state.audioState)
            state.delay = nil
            if submit { state.sentAt = now }
            return result
        }
        let (pending, delay, stalled, submit, audioState) = observation
        if submit {
            DispatchQueue.main.async { [weak self] in self?.completeProbe(sentAt: now) }
        }

        let process = Self.processCPU()
        let main = mainThread.flatMap(Self.threadCPU)
        let cpu: String
        if let previous, now > previous.time {
            let interval = now - previous.time
            let total = Self.cpuPercent(process, previous.process, interval)
            let ui = Self.cpuPercent(main, previous.main, interval)
            let other = total.flatMap { all in ui.map { max(0, all - $0) } }
            cpu = "interval_ms=\(Self.ms(interval)) process_cpu_pct=\(Self.number(total)) main_cpu_pct=\(Self.number(ui)) non_main_cpu_pct=\(Self.number(other))"
        } else {
            cpu = "interval_ms=unavailable process_cpu_pct=unavailable main_cpu_pct=unavailable non_main_cpu_pct=unavailable"
        }
        previous = (now, process, main)

        let totalFrames = frames.load()
        let delta = totalFrames &- previousFrames
        previousFrames = totalFrames
        let render = delta > 0 ? Self.number(Double(renderMeter.load) * 100) : "unavailable"
        let mainProbe = "main_pending_ms=\(Self.ms(pending)) main_ack_ms=\(Self.ms(delay))"
        LifecycleTrace.mark("audio.sample rendered_frames_total=\(totalFrames) rendered_frames_delta=\(delta) render_wall_pct=\(render) audio_thread_cpu_pct=unavailable worker_cpu_pct=unavailable \(cpu) \(mainProbe) \(audioState) \(LifecycleTrace.memorySample) \(LifecycleTrace.unfinished)", console: false)
        if stalled {
            LifecycleTrace.mark("main.probe.stall \(mainProbe) \(LifecycleTrace.unfinished)", critical: true)
        }
    }

    private func completeProbe(sentAt: TimeInterval) {
        let delay = LifecycleTrace.uptime - sentAt
        let audioState = readAudioState()
        let wasStalled = probe.withLock { state in
            let wasStalled = state.stallReported
            state.sentAt = nil
            state.delay = delay
            state.stallReported = false
            state.audioState = audioState
            return wasStalled
        }
        if wasStalled || delay >= 0.25 {
            LifecycleTrace.mark("main.probe.ack main_ack_ms=\(Self.ms(delay)) was_stalled=\(wasStalled)", console: false)
        }
    }

    private static func processCPU() -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    }

    private static func threadCPU(_ thread: thread_t) -> Double? {
        var info = thread_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1e6
            + Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1e6
    }

    private static func cpuPercent(_ new: Double?, _ old: Double?, _ interval: TimeInterval) -> Double? {
        guard let new, let old, new >= old else { return nil }
        return (new - old) * 100 / interval
    }

    private static func ms(_ seconds: TimeInterval?) -> String { number(seconds.map { $0 * 1000 }) }
    private static func number(_ number: Double?) -> String {
        number.map { String(format: "%.1f", $0) } ?? "unavailable"
    }
}
#endif
