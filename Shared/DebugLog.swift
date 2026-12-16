import Foundation

enum DebugLog {
    static let logURL = URL(fileURLWithPath: "/tmp/macrightclick-debug.log")

    /// The log starts over once it reaches this size.
    private static let maxBytes: UInt64 = 1_000_000

    /// On in Debug builds. Release builds log only if this marker file exists
    /// when the process starts. A file rather than a preference: the extension's
    /// own defaults live in its sandbox container, and shared defaults would mean
    /// an App Group, which macOS 15 prompts for on every access. See `SharedConfig`.
    static let enabledMarkerURL = SharedConfig.supportDirectory
        .appendingPathComponent("debug-logging-on")

    /// Read once, so a disabled log costs no disk access while Finder waits.
    static let isEnabled: Bool = {
        #if DEBUG
        return true
        #else
        return FileManager.default.fileExists(atPath: enabledMarkerURL.path)
        #endif
    }()

    private static let lock = NSLock()
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func mark(_ step: @autoclosure () -> String) {
        guard isEnabled else { return }
        let step = step()
        let time = formatter.string(from: Date())
        let thread = Thread.isMainThread ? "main" : Thread.current.name ?? "bg"
        let line = "\(time) [\(thread)] \(step)\n"
        lock.lock()
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size >= maxBytes {
                try? handle.truncate(atOffset: 0)
            }
            if let data = line.data(using: .utf8) {
                try? handle.write(contentsOf: data)
            }
        }
        lock.unlock()
        NSLog("MRC %@", step)
    }

    @discardableResult
    static func measure<T>(_ step: String, _ body: () -> T) -> T {
        guard isEnabled else { return body() }
        mark("BEGIN \(step)")
        let start = CFAbsoluteTimeGetCurrent()
        let result = body()
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        mark(String(format: "END   \(step)  %.2fms", ms))
        return result
    }
}
