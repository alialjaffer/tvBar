import Foundation
import Testing
import TVBarStorage
@testable import tvBar

@Suite("TVIdentity")
struct TVIdentityCoordinatorTests {
    private let interfaces: [String: Any] = [
        "wiredInfo": ["macAddress": "64:e4:00:00:00:01"],
        "wifiInfo": ["macAddress": "d8:e3:00:00:00:02"],
    ]

    @Test func usesTheInterfaceTheTVIsConnectedWith() {
        let wifi: [String: Any] = ["wired": ["state": "disconnected"], "wifi": ["state": "connected", "isWakeOnWifiEnabled": false]]
        #expect(TVNetworkInfo.parse(interfaces: interfaces, status: wifi)
            == TVNetworkInfo(macAddress: "D8:E3:00:00:00:02", wakeOnWiFiDisabled: true))

        let wired: [String: Any] = ["wired": ["state": "connected"], "wifi": ["state": "disconnected", "isWakeOnWifiEnabled": false]]
        #expect(TVNetworkInfo.parse(interfaces: interfaces, status: wired)
            == TVNetworkInfo(macAddress: "64:E4:00:00:00:01", wakeOnWiFiDisabled: false))

        #expect(TVNetworkInfo.parse(interfaces: [:], status: [:]).macAddress == nil)
    }

    @Test @MainActor func identityChecksWorkBeforeThePanelOpens() {
        let suiteName = "tvBarTests.TVIdentity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "TV", ip: "192.168.1.10")
        let client = WebOSClient()
        let coordinator = TVIdentityCoordinator(client: client, savedTVs: store)

        client.onFingerprintObserved?("192.168.1.10", "abc123")
        #expect(client.expectedFingerprintForIP?("192.168.1.10") == "abc123")
        client.onConnected?("192.168.1.10")
        #expect(store.savedTV(forIP: "192.168.1.10")?.lastConnected != nil)
        client.onForgetIdentity?("192.168.1.10")
        #expect(client.expectedFingerprintForIP?("192.168.1.10") == nil)
        _ = coordinator
    }

    @Test @MainActor func remembersATVThatRefusesSettings() {
        let suiteName = "tvBarTests.TVIdentity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "TV", ip: "192.168.1.10")
        let client = WebOSClient()
        let coordinator = TVIdentityCoordinator(client: client, savedTVs: store)

        client.onFeatureRefused?("192.168.1.10", .settings)
        client.onFeatureRefused?("192.168.1.10", .privateListening)
        #expect(SavedTVStore(defaults: defaults).savedTV(forIP: "192.168.1.10")?.refusedFeatures == [.settings, .privateListening])
        client.onConnected?("192.168.1.10")
        #expect(client.refusedFeatures == [.settings, .privateListening])
        client.onForgetIdentity?("192.168.1.10")
        client.onConnected?("192.168.1.10")
        #expect(client.refusedFeatures.isEmpty)
        _ = coordinator
    }

    @Test func onlyAPermissionErrorCountsAsARefusal() {
        #expect(PrivateListening.isUnsupported("404 no such service or method"))
        #expect(!PrivateListening.isUnsupported("client key is not ready from SSG."))
        #expect(!PrivateListening.isUnsupported("500 Application error"))
        #expect(!PrivateListening.isUnsupported(""))
        #expect(WebOSClient.isPermissionError(["type": "error", "error": "401 insufficient permissions"]))
        #expect(!WebOSClient.isPermissionError(["type": "error", "error": "500 Application error"]))
    }
}
