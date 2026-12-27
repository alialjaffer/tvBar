import Foundation
import Testing
import TVBarStorage

@Suite("ClientKeyStore")
struct ClientKeyStoreTests {
    private func makeFixture() -> (tempDir: URL, fileURL: URL, defaults: UserDefaults, suiteName: String) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tvBarTests.ClientKeyStore.\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("client-keys.json")
        let suiteName = "tvBarTests.ClientKeyStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (tempDir, fileURL, defaults, suiteName)
    }

    @Test func saveLoadRemoveAndPermissions() throws {
        let (tempDir, fileURL, defaults, suiteName) = makeFixture()
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let store = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        store.setKey("secret-key-123", forIP: "192.168.1.10")
        #expect(store.key(forIP: "192.168.1.10") == "secret-key-123")

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let reloaded = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        #expect(reloaded.key(forIP: "192.168.1.10") == "secret-key-123")

        reloaded.removeKey(forIP: "192.168.1.10")
        #expect(reloaded.key(forIP: "192.168.1.10") == nil)
    }

    @Test func migratesLegacyUserDefaultsKeys() throws {
        let (tempDir, fileURL, defaults, suiteName) = makeFixture()
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        defaults.set(["192.168.1.25": "legacy-abc"], forKey: ClientKeyStore.legacyDefaultsKey)

        let store = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        #expect(store.key(forIP: "192.168.1.25") == "legacy-abc")
        #expect(defaults.object(forKey: ClientKeyStore.legacyDefaultsKey) == nil)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)
    }

    @Test func keepsKeysWrittenByAnotherProcess() throws {
        let (tempDir, fileURL, defaults, suiteName) = makeFixture()
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let app = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        app.setKey("app-key", forIP: "192.168.1.10")
        let helper = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        helper.setKey("helper-key", forIP: "192.168.1.11")
        app.setKey("app-key-2", forIP: "192.168.1.12")

        let reloaded = ClientKeyStore(fileURL: fileURL, defaults: defaults)
        #expect(reloaded.key(forIP: "192.168.1.10") == "app-key")
        #expect(reloaded.key(forIP: "192.168.1.11") == "helper-key")
        #expect(reloaded.key(forIP: "192.168.1.12") == "app-key-2")
    }
}
