import Foundation
import Testing
@testable import tvBar

@Suite("FeatureAvailability")
@MainActor
struct FeatureAvailabilityTests {
    private let missing: [String: Any] = ["type": "error", "error": "404 no such service or method"]
    private let forbidden: [String: Any] = ["type": "error", "error": "401 insufficient permissions"]
    private let serverError: [String: Any] = ["type": "error", "error": "500 Application error"]
    private let success: [String: Any] = ["type": "response", "payload": ["returnValue": true]]

    private func check(_ feature: TVFeature, replies: [[String: Any]]) -> (result: Bool?, sent: Int) {
        var result: Bool?
        var sent = 0
        feature.check(
            clientKey: "key",
            send: { _, _, completion in
                sent += 1
                if sent <= replies.count { completion(replies[sent - 1]) }
            },
            report: { result = $0 }
        )
        return (result, sent)
    }

    @Test func hidesAFeatureOnlyWhenTheTVRefusesEveryAddress() {
        #expect(check(.settings, replies: [forbidden, missing]) == (false, 2))
        #expect(check(.settings, replies: [forbidden, success]) == (true, 2))
        #expect(check(.screenOff, replies: [success]) == (true, 1))
        #expect(check(.privateListening, replies: [missing]) == (false, 1))
    }

    @Test func anErrorOrNoReplyIsNotARefusal() {
        #expect(check(.privateListening, replies: [serverError]) == (true, 1))
        #expect(check(.soundOutput, replies: []) == (nil, 1))
    }

    @Test func theSettingsCheckChangesNothing() {
        var payloads: [[String: Any]] = []
        TVFeature.settings.check(clientKey: "key", send: { _, payload, completion in
            payloads.append(payload)
            completion(["error": "401 insufficient permissions"])
        }, report: { _ in })
        #expect(payloads.count == 2)
        #expect(payloads.allSatisfy { ($0["settings"] as? [String: Any])?.isEmpty == true })
    }

    @Test func theToggleShowsHiddenFeaturesAndIsRemembered() {
        let suiteName = "tvBarTests.FeatureAvailability.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let features = FeatureAvailability(defaults: defaults)

        #expect(features.hidesUnavailable)
        #expect(features.set(.settings, isAvailable: false))
        #expect(!features.set(.settings, isAvailable: false))
        #expect(!features.shows(.settings))
        #expect(features.shows(.screenOff))

        features.hidesUnavailable = false
        #expect(features.shows(.settings))
        #expect(!FeatureAvailability(defaults: defaults).hidesUnavailable)

        features.hidesUnavailable = true
        #expect(features.set(.settings, isAvailable: true))
        #expect(features.shows(.settings))
    }
}
