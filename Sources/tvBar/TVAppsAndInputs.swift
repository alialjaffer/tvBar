import Foundation

struct TVApp: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let iconURL: String?

    init(id: String, title: String, iconURL: String? = nil) {
        self.id = id
        self.title = title
        self.iconURL = iconURL
    }
}

struct TVInput: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let appId: String
    let connected: Bool
}

extension WebOSClient {
    func fetchLaunchPoints() {
        request(uri: "ssap://com.webos.applicationManager/listLaunchPoints") { [weak self] msg in
            guard let self,
                  let payload = msg["payload"] as? [String: Any],
                  let rawPoints = payload["launchPoints"] as? [[String: Any]] else {
                return
            }

            var seen = Set<String>()
            var parsed: [TVApp] = []
            for item in rawPoints {
                guard let id = item["id"] as? String, !id.isEmpty else { continue }
                if let visible = item["visible"] as? Bool, !visible { continue }
                guard seen.insert(id).inserted else { continue }
                let rawTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (rawTitle?.isEmpty == false) ? rawTitle! : id
                let largeIcon = (item["largeIcon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let icon = (item["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let iconURL = (largeIcon?.isEmpty == false) ? largeIcon : ((icon?.isEmpty == false) ? icon : nil)
                parsed.append(TVApp(id: id, title: title, iconURL: iconURL))
            }

            parsed.sort { lhs, rhs in
                let lp = Self.popularAppPriority(lhs)
                let rp = Self.popularAppPriority(rhs)
                if lp != rp { return lp < rp }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }

            self.apps = parsed
        }
    }

    func fetchInputs() {
        request(uri: "ssap://tv/getExternalInputList") { [weak self] msg in
            guard let self,
                  let payload = msg["payload"] as? [String: Any],
                  let rawDevices = payload["devices"] as? [[String: Any]] else {
                return
            }

            var parsed: [TVInput] = []
            for device in rawDevices {
                guard let id = device["id"] as? String, !id.isEmpty else { continue }
                let rawLabel = (device["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (rawLabel?.isEmpty == false) ? rawLabel! : id
                let appId = device["appId"] as? String ?? ""
                let connected = device["connected"] as? Bool ?? false
                parsed.append(TVInput(id: id, label: label, appId: appId, connected: connected))
            }

            parsed.sort { lhs, rhs in
                lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
            }

            self.inputs = parsed
        }
    }

    func subscribeForegroundApp() {
        subscribe(uri: "ssap://com.webos.applicationManager/getForegroundAppInfo") { [weak self] msg in
            guard let self, let payload = msg["payload"] as? [String: Any] else { return }
            if let appId = payload["appId"] as? String {
                let normalized = appId.isEmpty ? nil : appId
                self.foregroundAppId = normalized
                if let normalized {
                    self.runningAppIDs.insert(normalized)
                }
            }
        }
    }

    func subscribeRunningApps() {
        subscribe(uri: "ssap://com.webos.applicationManager/running") { [weak self] msg in
            guard let self, let parsed = Self.parseRunningAppIDs(from: msg) else { return }
            self.runningAppIDs = parsed
        }
    }

    static func parseRunningAppIDs(from msg: [String: Any]) -> Set<String>? {
        guard let payload = msg["payload"] as? [String: Any],
              let running = payload["running"] as? [[String: Any]] else {
            return nil
        }
        var ids = Set<String>()
        for entry in running {
            if let id = (entry["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !id.isEmpty {
                ids.insert(id)
            }
        }
        return ids
    }

    func closeApp(_ appId: String) {
        let trimmed = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DiagnosticsLog.log("apps", "Closing app \(trimmed)")
        request(uri: "ssap://system.launcher/close", payload: ["id": trimmed]) { [weak self] msg in
            guard let self else { return }
            if Self.isSSAPError(msg) {
                self.request(uri: "ssap://com.webos.applicationManager/closeByAppId", payload: ["id": trimmed]) { [weak self] fallback in
                    if !Self.isSSAPError(fallback) {
                        self?.runningAppIDs.remove(trimmed)
                    }
                }
            } else {
                self.runningAppIDs.remove(trimmed)
            }
        }
    }

    func launchApp(_ appId: String) {
        guard !appId.isEmpty else { return }
        request(uri: "ssap://system.launcher/launch", payload: ["id": appId])
    }

    func switchInput(_ inputId: String) {
        guard !inputId.isEmpty else { return }
        request(uri: "ssap://tv/switchInput", payload: ["inputId": inputId])
    }

    private static func popularAppPriority(_ app: TVApp) -> Int {
        let title = app.title.lowercased()
        let id = app.id.lowercased()
        if title.contains("youtube") || id.contains("youtube") { return 0 }
        if title.contains("netflix") || id == "netflix" { return 1 }
        if title.contains("disney") || id.contains("disney") { return 2 }
        if title.contains("prime video") || id == "amazon" || id.contains("amazon.avod") { return 3 }
        if title.contains("shahid") || id.contains("shahid") { return 4 }
        if title == "tod" || title.hasPrefix("tod ") || id == "tod" || id.hasSuffix(".tod") || id.contains(".tod.") { return 5 }
        if title.contains("apple tv") || id.contains("com.apple.appletv") { return 6 }
        if title.contains("plex") || id.contains("plex") { return 7 }
        return Int.max
    }
}
