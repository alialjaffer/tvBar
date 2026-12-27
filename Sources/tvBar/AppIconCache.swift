import AppKit
import CryptoKit
import Foundation
import Observation

private final class TrustTVIconSessionDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

@MainActor
@Observable
final class AppIconCache {
    private(set) var images: [String: NSImage] = [:]

    @ObservationIgnored
    private var inFlight: Set<String> = []

    @ObservationIgnored
    private let session: URLSession

    @ObservationIgnored
    private let diskCacheURL: URL

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        self.session = URLSession(configuration: config, delegate: TrustTVIconSessionDelegate(), delegateQueue: nil)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        let dir = caches.appendingPathComponent("tvBar/icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.diskCacheURL = dir
    }

    deinit {
        session.invalidateAndCancel()
    }

    private func cacheFileURL(for raw: String) -> URL {
        let digest = SHA256.hash(data: Data(raw.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskCacheURL.appendingPathComponent("\(name).img", isDirectory: false)
    }

    func image(for urlString: String?) -> NSImage? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        if let cached = images[raw] {
            return cached
        }

        let fileURL = cacheFileURL(for: raw)
        if let diskData = try? Data(contentsOf: fileURL),
           let diskImage = NSImage(data: diskData) {
            images[raw] = diskImage
            return diskImage
        }

        guard !inFlight.contains(raw), let url = URL(string: raw) else {
            return nil
        }

        inFlight.insert(raw)
        let session = self.session

        Task { [weak self] in
            var decoded: NSImage?
            var fetchedData: Data?
            if let (data, response) = try? await session.data(from: url) {
                let statusOK: Bool
                if let http = response as? HTTPURLResponse {
                    statusOK = (200...299).contains(http.statusCode)
                } else {
                    statusOK = true
                }
                if statusOK, let img = NSImage(data: data) {
                    decoded = img
                    fetchedData = data
                }
            }

            guard let self else { return }
            self.inFlight.remove(raw)
            if let decoded, let fetchedData {
                self.images[raw] = decoded
                let dest = self.cacheFileURL(for: raw)
                try? fetchedData.write(to: dest, options: .atomic)
            }
        }

        return nil
    }
}
