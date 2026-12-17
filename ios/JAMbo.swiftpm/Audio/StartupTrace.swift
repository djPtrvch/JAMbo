import Foundation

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

    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public static func mark(_ event: String, since start: TimeInterval? = nil) {
        let now = uptime
        let time = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        let elapsed = start.map { " elapsed_ms=" + String(format: "%.1f", (now - $0) * 1000) } ?? ""
        print("JAMboLifecycle utc=\(time) uptime_s=\(String(format: "%.3f", now)) pid=\(pid) launch=\(launchID) event=\(event)\(elapsed)")
    }
}
#endif
