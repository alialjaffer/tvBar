import AppKit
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

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        self.session = URLSession(configuration: config, delegate: TrustTVIconSessionDelegate(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func image(for urlString: String?) -> NSImage? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        if let cached = images[raw] {
            return cached
        }

        guard !inFlight.contains(raw), let url = URL(string: raw) else {
            return nil
        }

        inFlight.insert(raw)
        let session = self.session

        Task { [weak self] in
            var decoded: NSImage?
            if let (data, response) = try? await session.data(from: url) {
                let statusOK: Bool
                if let http = response as? HTTPURLResponse {
                    statusOK = (200...299).contains(http.statusCode)
                } else {
                    statusOK = true
                }
                if statusOK {
                    decoded = NSImage(data: data)
                }
            }

            guard let self else { return }
            self.inFlight.remove(raw)
            if let decoded {
                self.images[raw] = decoded
            }
        }

        return nil
    }
}
