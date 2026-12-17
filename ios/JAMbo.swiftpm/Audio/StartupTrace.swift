import Foundation
#if DEBUG
import Darwin
import os
import Synchronization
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
    // Source revision of this probe, stamped separately before packaging.
    private static let revision = "ad12c46e0b2200d8a6a2a6baf551fae952c1df2d"
    private static let activities = Mutex<[String: Activity]>([:])

    private struct Activity {
        var name: String
        var state: String
        var async: Bool
    }

    public struct Operation: Sendable {
        fileprivate let id: String
        fileprivate let name: String
        fileprivate let start: TimeInterval
        fileprivate let logged: Bool

        public func phase(_ phase: String, details: String = "") {
            LifecycleTrace.activities.withLock { $0[id]?.state = phase }
            if logged { LifecycleTrace.mark("startup.\(phase) operation=\(name) op=\(id) \(details)",
                                since: start, console: false) }
        }

        public func end(_ details: String = "") {
            LifecycleTrace.activities.withLock { $0[id] = nil }
            if logged { LifecycleTrace.mark("startup.end operation=\(name) op=\(id) \(details)", since: start, console: false) }
        }
    }

    public static func operation(_ name: String, async: Bool = false, details: String = "", log: Bool = true) -> Operation {
        let operation = Operation(id: UUID().uuidString, name: name, start: uptime, logged: log)
        let state = async ? "queued" : "running"
        activities.withLock { $0[operation.id] = Activity(name: name, state: state, async: async) }
        if log { mark("startup.\(async ? "queued" : "begin") operation=\(name) op=\(operation.id) \(details)", console: false) }
        return operation
    }

    public static var unfinished: String {
        let active = activities.withLock { Array($0.values) }
        let syncCount = active.count { !$0.async }
        let summary = Dictionary(grouping: active) { "\($0.name):\($0.state)" }
            .map { "\($0.key)*\($0.value.count)" }.sorted()
        let maxEntries = 24
        let list = summary.prefix(maxEntries).joined(separator: ",")
        return "pending_sync=\(syncCount) pending_async=\(active.count - syncCount) pending=\(list.isEmpty ? "none" : list) pending_omitted_groups=\(max(0, summary.count - maxEntries))"
    }

    public static func wavetableEvent(_ event: String, since start: TimeInterval?) {
        let fields = event.split(separator: " ", maxSplits: 2)
        if fields.count >= 2, let dot = fields[0].lastIndex(of: ".") {
            let kind = fields[0][..<dot]
            let phase = fields[0][fields[0].index(after: dot)...]
            let id = "\(kind):\(fields[1])"
            activities.withLock {
                if phase == "end" {
                    $0[id] = nil
                } else {
                    $0[id] = Activity(name: id, state: String(phase), async: true)
                }
            }
        }
        mark(event, since: start, console: false)
    }

    private static let pid = ProcessInfo.processInfo.processIdentifier
    private static let launchID = UUID().uuidString
    private static let logger = Logger(subsystem: "app.jambo.groovebox", category: "Lifecycle")
    private static let journal = Result {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return DiagnosticJournal(directory: support.appendingPathComponent("JAMboLifecycle", isDirectory: true))
    }

    static func callSite(file: String = #fileID, line: UInt = #line, function: String = #function) -> String {
        "caller=\(file):\(line):\(function)"
    }

    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public static func mark(_ event: String, since start: TimeInterval? = nil,
                            critical: Bool = false, console: Bool = true) {
        let now = uptime
        let time = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        let elapsed = start.map { " elapsed_ms=" + String(format: "%.1f", (now - $0) * 1000) } ?? ""
        let line = "JAMboLifecycle utc=\(time) uptime_s=\(String(format: "%.3f", now)) pid=\(pid) launch=\(launchID) rev=\(revision) event=\(event)\(elapsed)"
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
        let available = os_proc_available_memory()
        let headroom = available > 0 ? String(available) : "unavailable_or_zero"
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return "memory_unavailable=\(status) memory_available_bytes=\(headroom)" }
        return "resident_bytes=\(info.resident_size) memory_footprint_bytes=\(info.phys_footprint) memory_available_bytes=\(headroom)"
    }

    private static let reportWriteError: @Sendable (Error) -> Void = { error in
        let failure = error as NSError
        logger.error("Diagnostic journal write failed: \(failure.domain, privacy: .public) \(failure.code)")
    }
}
#endif
