import AppKit
import Foundation

final class DiagnosticsLogStore: @unchecked Sendable {
    let logURL: URL
    let maxBytes: Int
    let maxLines: Int

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cachedEnabled: Bool
    private let isoFormatter: ISO8601DateFormatter

    init(
        logURL: URL,
        defaults: UserDefaults = .standard,
        maxBytes: Int = DiagnosticsLog.maxBytes,
        maxLines: Int = DiagnosticsLog.maxLines
    ) {
        self.logURL = logURL
        self.defaults = defaults
        self.maxBytes = maxBytes
        self.maxLines = maxLines
        self.cachedEnabled = defaults.bool(forKey: DiagnosticsLog.enabledDefaultsKey)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFormatter = formatter
    }

    var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return cachedEnabled
        }
        set {
            lock.lock()
            cachedEnabled = newValue
            lock.unlock()
            defaults.set(newValue, forKey: DiagnosticsLog.enabledDefaultsKey)
        }
    }

    func log(_ category: String, _ message: @autoclosure () -> String) {
        lock.lock()
        guard cachedEnabled else {
            lock.unlock()
            return
        }
        let timestamp = isoFormatter.string(from: Date())
        let line = "\(timestamp) [\(category)] \(DiagnosticsLog.redactURLs(in: message()))\n"
        appendLocked(line)
        lock.unlock()
    }

    func ensureLogFileExists() -> URL {
        lock.lock()
        defer { lock.unlock() }
        let directory = logURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: Data())
        }
        return logURL
    }

    func trimIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        trimLocked()
    }

    private func appendLocked(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        let directory = logURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logURL.path) {
                FileManager.default.createFile(atPath: logURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            trimLocked()
        } catch {
            // Diagnostics must never disrupt app behavior.
        }
    }

    private func trimLocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let fileSize = attrs[.size] as? Int else {
            return
        }

        if fileSize <= maxBytes {
            guard let content = try? String(contentsOf: logURL, encoding: .utf8) else { return }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            let lineCount = content.hasSuffix("\n") ? max(0, lines.count - 1) : lines.count
            guard lineCount > maxLines else { return }
            let kept = content.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.isEmpty }
                .suffix(maxLines)
            let trimmed = kept.joined(separator: "\n") + "\n"
            try? Data(trimmed.utf8).write(to: logURL, options: .atomic)
            return
        }

        guard let data = try? Data(contentsOf: logURL),
              let content = String(data: data, encoding: .utf8) else {
            return
        }

        var lines = content.split(separator: "\n").map(String.init)
        if lines.count > maxLines {
            lines = Array(lines.suffix(maxLines))
        }

        var totalBytes = 0
        var keptReversed: [String] = []
        for line in lines.reversed() {
            let lineBytes = line.utf8.count + 1
            if totalBytes + lineBytes > maxBytes, !keptReversed.isEmpty {
                break
            }
            keptReversed.append(line)
            totalBytes += lineBytes
        }

        let trimmed = keptReversed.reversed().joined(separator: "\n") + (keptReversed.isEmpty ? "" : "\n")
        try? Data(trimmed.utf8).write(to: logURL, options: .atomic)
    }
}

enum DiagnosticsLog {
    static let enabledDefaultsKey = "tvbar.debugLoggingEnabled"
    static let maxBytes = 256 * 1024
    static let maxLines = 2_000

    static var defaultLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/tvBar", isDirectory: true)
            .appendingPathComponent("tvbar.log", isDirectory: false)
    }

    static let shared = DiagnosticsLogStore(logURL: defaultLogURL)

    static var isEnabled: Bool {
        get { shared.isEnabled }
        set { shared.isEnabled = newValue }
    }

    static func log(_ category: String, _ message: @autoclosure () -> String) {
        shared.log(category, message())
    }

    /// Strips query strings and fragments (`[?#].*`) from a URL string.
    static func redactURL(_ raw: String) -> String {
        guard let range = raw.range(of: #"[?#].*"#, options: .regularExpression) else {
            return raw
        }
        return String(raw[..<range.lowerBound])
    }

    /// Strips query strings and fragments (`[?#].*`) from a URL.
    static func redactURL(_ url: URL) -> String {
        redactURL(url.absoluteString)
    }

    /// Strips query strings and fragments from any `http://`, `https://`, `ws://`, or `wss://` URLs embedded in log text.
    static func redactURLs(in text: String) -> String {
        guard text.contains("?") || text.contains("#") else { return text }
        guard let regex = urlWithSecretRegex else { return text }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: "$1")
    }

    @MainActor
    static func openLogFile() {
        let url = shared.ensureLogFileExists()
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func revealLogFile() {
        let url = shared.ensureLogFileExists()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private static let urlWithSecretRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"((?:https?|wss?)://[^\s?#]+)[?#][^\s]*"#,
        options: [.caseInsensitive]
    )
}
