import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class UpdateModel {
    enum Activity: Equatable {
        case idle
        case checking
        case installing
    }

    private(set) var activity: Activity = .idle
    private(set) var availableVersion: String?
    private(set) var changes: [String] = []
    private(set) var changelogURL: URL?
    private(set) var message: String?

    var isAvailable: Bool {
        availableVersion != nil || !changes.isEmpty
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    static let homebrewCommand = "brew update && brew upgrade tvbar"

    let isHomebrew: Bool

    private let repoSlug: String
    private let sourceFolder: String?
    private let builtCommit: String?
    private var autoCheckTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:], bundleURL: URL = Bundle.main.bundleURL) {
        self.isHomebrew = bundleURL.resolvingSymlinksInPath().path.contains("/Cellar/tvbar/")
        self.repoSlug = (info["TVBarRepo"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "alialjaffer/tvBar"
        let folder = info["TVBarSourceFolder"] as? String
        let commit = info["TVBarSourceCommit"] as? String
        self.sourceFolder = (folder?.isEmpty == false) ? folder : nil
        self.builtCommit = (commit?.isEmpty == false) ? commit : nil
    }

    func start() {
        autoCheckTask?.cancel()
        autoCheckTask = Task { [weak self] in
            // Quiet check on launch after a short delay, then every 24h
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled, let self {
                await self.check(quiet: true)
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func check(quiet: Bool = false) async {
        guard activity == .idle else { return }
        activity = .checking
        message = nil
        defer { activity = .idle }

        if isHomebrew {
            await checkHomebrew(quiet: quiet)
            return
        }

        // 1. Check local git source checkout (subBar pattern) if available
        if let folder = sourceFolder, let commit = builtCommit,
           FileManager.default.fileExists(atPath: folder + "/.git"),
           let result = await checkGitCheckout(folder: folder, builtCommit: commit) {
            switch result {
            case .available(let tag, let lines):
                availableVersion = tag
                changes = lines
                changelogURL = releaseURL(tag: tag)
            case .current:
                markCurrent(quiet: quiet)
            }
            return
        }

        // 2. Check GitHub Releases API
        do {
            let release = try await fetchLatestRelease()
            if Self.isNewer(release.version, than: currentVersion) {
                availableVersion = release.version
                changes = release.notes
                changelogURL = release.url
            } else {
                changelogURL = release.url
                markCurrent(quiet: quiet)
            }
        } catch {
            if !quiet {
                showTransientMessage("Could not check for updates.")
            }
        }
    }

    private func markCurrent(quiet: Bool) {
        availableVersion = nil
        changes = []
        if !quiet {
            showTransientMessage("You have the latest version (\(currentVersion)).")
        }
    }

    private func releaseURL(tag: String) -> URL? {
        URL(string: "https://github.com/\(repoSlug)/releases/tag/\(tag)")
    }

    func update() async {
        guard activity == .idle, isAvailable else { return }

        if isHomebrew {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Self.homebrewCommand, forType: .string)
            showTransientMessage("Copied. Paste it in Terminal.")
            return
        }

        // If built from a local git checkout with upstream, pull + rebuild + restart (like subBar)
        if let folder = sourceFolder,
           FileManager.default.fileExists(atPath: folder + "/.git"),
           await hasGitUpstream(folder: folder),
           let tag = await latestReleaseTag(folder: folder) {
            activity = .installing
            message = nil
            defer { activity = .idle }

            let merged = await runProcess("/usr/bin/git", ["-C", folder, "merge", "--ff-only", "--quiet", tag])
            guard merged.status == 0 else {
                showTransientMessage("Local changes in \(folder) blocked update.")
                return
            }
            let built = await runProcess("/usr/bin/make", ["-C", folder, "app"])
            guard built.status == 0 else {
                showTransientMessage("Build failed. Run make app in \(folder).")
                return
            }
            let swapped = await runProcess("/bin/bash", [folder + "/scripts/install-app.sh"])
            if swapped.status != 0 {
                showTransientMessage("Install failed. Run make install in \(folder).")
            }
            return
        }

        // Otherwise open the GitHub Release page to download
        if let url = changelogURL ?? URL(string: "https://github.com/\(repoSlug)/releases/latest") {
            NSWorkspace.shared.open(url)
        }
    }

    func openChangelog() {
        let url = changelogURL ?? URL(string: "https://github.com/\(repoSlug)/releases")!
        NSWorkspace.shared.open(url)
    }

    private func showTransientMessage(_ text: String) {
        message = text
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }

    // MARK: - Homebrew

    // The tap can be behind the latest release, so only offer what brew can install
    private func checkHomebrew(quiet: Bool) async {
        guard let version = await fetchTapVersion() else {
            if !quiet {
                showTransientMessage("Could not check for updates.")
            }
            return
        }
        guard Self.isNewer(version, than: currentVersion) else {
            markCurrent(quiet: quiet)
            return
        }
        let release = try? await fetchLatestRelease()
        availableVersion = version
        changes = release?.version == version ? release?.notes ?? [] : []
        changelogURL = releaseURL(tag: "v\(version)")
    }

    private func fetchTapVersion() async -> String? {
        let endpoint = URL(string: "https://raw.githubusercontent.com/alialjaffer/homebrew-tap/main/Formula/tvbar.rb")!
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let match = String(decoding: data, as: UTF8.self).firstMatch(of: /refs\/tags\/v([0-9.]+)\.tar\.gz/)
        else { return nil }
        return String(match.1)
    }

    // MARK: - GitHub Releases API

    private struct ReleaseInfo {
        let version: String
        let url: URL
        let notes: [String]
    }

    private func fetchLatestRelease() async throws -> ReleaseInfo {
        let endpoint = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest")!
        var req = URLRequest(url: endpoint)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("tvBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 8

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw URLError(.badServerResponse)
        }

        let cleanVersion = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://github.com/\(repoSlug)/releases/tag/\(tag)")!
        let body = (json["body"] as? String) ?? ""
        let lines = body
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line -> String in
                if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    return String(line.dropFirst(2))
                }
                return line
            }

        return ReleaseInfo(version: cleanVersion, url: htmlURL, notes: lines)
    }

    private static func isNewer(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").compactMap { Int($0) }
        let l = local.split(separator: ".").compactMap { Int($0) }
        let count = max(r.count, l.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }

    // MARK: - Git Source Checkout Helpers

    private func hasGitUpstream(folder: String) async -> Bool {
        let res = await runProcess("/usr/bin/git", ["-C", folder, "rev-parse", "--abbrev-ref", "@{upstream}"])
        return res.status == 0
    }

    private enum CheckoutStatus {
        case current
        case available(tag: String, changes: [String])
    }

    private func checkGitCheckout(folder: String, builtCommit: String) async -> CheckoutStatus? {
        guard await hasGitUpstream(folder: folder) else { return nil }
        let fetch = await runProcess("/usr/bin/git", ["-C", folder, "fetch", "--quiet", "--tags", "--force"])
        guard fetch.status == 0, let tag = await latestReleaseTag(folder: folder) else { return nil }
        let contained = await runProcess("/usr/bin/git", ["-C", folder, "merge-base", "--is-ancestor", tag, builtCommit])
        switch contained.status {
        case 0:
            return .current
        case 1:
            let log = await runProcess("/usr/bin/git", ["-C", folder, "log", "--no-merges", "--format=%s", "\(builtCommit)..\(tag)"])
            guard log.status == 0 else { return nil }
            return .available(tag: tag, changes: log.output.split(whereSeparator: \.isNewline).map(String.init))
        default:
            return nil
        }
    }

    private func latestReleaseTag(folder: String) async -> String? {
        let tag = await runProcess("/usr/bin/git", ["-C", folder, "describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "@{upstream}"])
        guard tag.status == 0 else { return nil }
        return tag.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runProcess(_ path: String, _ args: [String]) async -> (status: Int32, output: String) {
        await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["GIT_TERMINAL_PROMPT"] = "0"
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                return (proc.terminationStatus, String(decoding: data, as: UTF8.self))
            } catch {
                return (-1, error.localizedDescription)
            }
        }.value
    }
}
