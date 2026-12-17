import Foundation
#if DEBUG
import Darwin
import os
#endif

/// Отметки запуска в консоли Playgrounds (Show Console) — где остановился запуск; только в отладочной сборке.
public func trace(_ text: @autoclosure () -> String) {
    #if DEBUG
    print("JAMbo: \(text())")
    #endif
}

#if DEBUG
/// Временная диагностика процессов Playgrounds. Вызывается вне колбэка рендера.
public enum LifecycleTrace {
    private static let pid = ProcessInfo.processInfo.processIdentifier
    private static let launchID = UUID().uuidString
    private static let logger = Logger(subsystem: "app.jambo.groovebox", category: "Lifecycle")
    private static let journal = Result {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return DiagnosticJournal(directory: support.appendingPathComponent("JAMboLifecycle", isDirectory: true))
    }

    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public static func mark(_ event: String, since start: TimeInterval? = nil,
                            critical: Bool = false, console: Bool = true) {
        let now = uptime
        let time = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        let elapsed = start.map { " elapsed_ms=" + String(format: "%.1f", (now - $0) * 1000) } ?? ""
        let line = "JAMboLifecycle utc=\(time) uptime_s=\(String(format: "%.3f", now)) pid=\(pid) launch=\(launchID) event=\(event)\(elapsed)"
        if console {
            print(line)
            logger.notice("\(line, privacy: .public)")
        }
        do {
            try journal.get().record(line, durable: critical, onError: reportWriteError)
        } catch {
            reportWriteError(error)
        }
    }

    public static func exportJournal() throws -> Data { try journal.get().snapshot() }

    public static var memorySample: String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return "memory_unavailable=\(status)" }
        return "resident_bytes=\(info.resident_size) memory_footprint_bytes=\(info.phys_footprint)"
    }

    private static let reportWriteError: @Sendable (Error) -> Void = { error in
        let failure = error as NSError
        logger.error("Diagnostic journal write failed: \(failure.domain, privacy: .public) \(failure.code)")
    }
}
#endif
