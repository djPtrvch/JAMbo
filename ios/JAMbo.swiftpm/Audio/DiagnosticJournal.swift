#if DEBUG
import Foundation

/// Two bounded generations in the app container. Only the journal queue accesses the files.
final class DiagnosticJournal: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.jambo.diagnostic-journal", qos: .utility)
    private let limit: UInt64 = 256 * 1024
    private let directory: URL
    private let current: URL
    private let previous: URL
    private var needsTailCheck = true

    init(directory: URL) {
        self.directory = directory
        current = directory.appendingPathComponent("current.log")
        previous = directory.appendingPathComponent("previous.log")
    }

    func record(_ line: String, durable: Bool, onError: @escaping @Sendable (Error) -> Void) {
        let data = Data((line + "\n").utf8)
        let write: @Sendable () -> Void = {
            do { try self.append(data, durable: durable) } catch { onError(error) }
        }
        if durable { queue.sync(execute: write) } else { queue.async(execute: write) }
    }

    func snapshot() throws -> Data {
        try queue.sync {
            var result = Data()
            for url in [previous, current] {
                if FileManager.default.fileExists(atPath: url.path) {
                    let part = try Data(contentsOf: url)
                    result.append(part)
                    if let last = part.last, last != 10 { result.append(10) }
                }
            }
            guard !result.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            return result
        }
    }

    private func append(_ data: Data, durable: Bool) throws {
        guard UInt64(data.count) <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
        let manager = FileManager.default
        if !manager.fileExists(atPath: current.path) {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try createCurrent(using: manager)
        }

        let handle = try FileHandle(forUpdating: current)
        var target = handle
        defer { try? target.close() }
        let size = try handle.seekToEnd()
        var separator = false
        if needsTailCheck && size > 0 {
            try handle.seek(toOffset: size - 1)
            separator = try handle.read(upToCount: 1)?.first != 10
            try handle.seek(toOffset: size)
        }
        if size + UInt64(data.count) + (separator ? 1 : 0) > limit {
            try handle.close()
            if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
            try manager.moveItem(at: current, to: previous)
            try createCurrent(using: manager)
            target = try FileHandle(forWritingTo: current)
            separator = false
        }
        needsTailCheck = true
        if separator { try target.write(contentsOf: Data([10])) }
        try target.write(contentsOf: data)
        if durable { try target.synchronize() }
        needsTailCheck = false
    }

    private func createCurrent(using manager: FileManager) throws {
        #if os(iOS)
        let attributes: [FileAttributeKey: Any]? = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        let attributes: [FileAttributeKey: Any]? = nil
        #endif
        guard manager.createFile(atPath: current.path, contents: nil, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
#endif
