import Foundation

public final class ClientKeyStore: @unchecked Sendable {
    public static let legacyDefaultsKey = "tvbar.clientKeys"

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/tvBar", isDirectory: true)
            .appendingPathComponent("client-keys.json", isDirectory: false)
    }

    public static var defaultLegacyFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("webos-kb/.client-keys.json", isDirectory: false)
    }

    public let fileURL: URL

    private let defaults: UserDefaults
    private let legacyFileURL: URL?
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var keys: [String: String] = [:]
    private var loaded = false

    public init(
        fileURL: URL,
        defaults: UserDefaults = .standard,
        legacyFileURL: URL? = nil,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.fileURL = fileURL
        self.defaults = defaults
        self.legacyFileURL = legacyFileURL
        self.log = log
    }

    public func key(forIP ip: String) -> String? {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return keys[trimmed]
    }

    public func setKey(_ key: String, forIP ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty, !trimmedKey.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        reloadFileLocked()
        guard keys[trimmedIP] != trimmedKey else { return }
        keys[trimmedIP] = trimmedKey
        persistLocked()
    }

    public func removeKey(forIP ip: String) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        reloadFileLocked()
        guard keys.removeValue(forKey: trimmedIP) != nil else { return }
        persistLocked()
    }

    public func migrateIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
    }

    // The app and the tvbar helper both write this file, so reload it before each change.
    private func reloadFileLocked() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            keys = decoded
        }
    }

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        reloadFileLocked()

        var migrated = false

        if let legacyDict = defaults.dictionary(forKey: Self.legacyDefaultsKey) as? [String: String],
           !legacyDict.isEmpty {
            for (ip, key) in legacyDict where !ip.isEmpty && !key.isEmpty {
                if keys[ip] == nil {
                    keys[ip] = key
                    migrated = true
                }
            }
            if persistLocked() {
                defaults.removeObject(forKey: Self.legacyDefaultsKey)
                log("Migrated \(legacyDict.count) client key(s) from UserDefaults to 0600 store")
            }
            return
        }

        if let legacyFileURL,
           let data = try? Data(contentsOf: legacyFileURL),
           let legacyDict = try? JSONDecoder().decode([String: String].self, from: data),
           !legacyDict.isEmpty {
            for (ip, key) in legacyDict where !ip.isEmpty && !key.isEmpty {
                if keys[ip] == nil {
                    keys[ip] = key
                    migrated = true
                }
            }
        }

        if migrated {
            _ = persistLocked()
        }
    }

    @discardableResult
    private func persistLocked() -> Bool {
        let fm = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(keys)

            let tempURL = directory.appendingPathComponent(".client-keys.\(UUID().uuidString).tmp")
            let created = fm.createFile(atPath: tempURL.path, contents: data, attributes: [.posixPermissions: 0o600])
            guard created else {
                try? fm.removeItem(at: tempURL)
                return false
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)

            if fm.fileExists(atPath: fileURL.path) {
                _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: fileURL)
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            log("Failed to persist client keys: \(error.localizedDescription)")
            return false
        }
    }
}
