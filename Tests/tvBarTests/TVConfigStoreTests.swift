import Foundation
import Testing
import TVBarStorage
@testable import tvbar_cli

@Suite("TVConfigStore")
struct TVConfigStoreTests {
    @Test func helperSharesKeysWithTheApp() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tvBarTests.TVConfigStore.\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("client-keys.json")
        let suiteName = "tvBarTests.TVConfigStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        ClientKeyStore(fileURL: fileURL, defaults: defaults).setKey("app-key", forIP: "192.168.1.10")

        let config = TVConfigStore(keyStore: ClientKeyStore(fileURL: fileURL, defaults: defaults))
        #expect(config.loadClientKey(for: "192.168.1.10") == "app-key")

        config.saveClientKey("helper-key", for: "192.168.1.11")
        #expect(ClientKeyStore(fileURL: fileURL, defaults: defaults).key(forIP: "192.168.1.11") == "helper-key")
        #expect(defaults.object(forKey: ClientKeyStore.legacyDefaultsKey) == nil)
    }
}
