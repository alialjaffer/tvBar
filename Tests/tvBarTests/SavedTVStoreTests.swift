import Foundation
import Testing
import TVBarStorage
@testable import tvBar

@MainActor
@Suite("SavedTVStore")
struct SavedTVStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "tvBarTests.SavedTVStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test func persistenceAcrossReload() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "Living Room OLED", ip: "192.168.1.20", macAddress: "AA:BB:CC:DD:EE:FF")
        store.updateMacInput("HDMI_2", forIP: "192.168.1.20")

        let reloaded = SavedTVStore(defaults: defaults)
        #expect(reloaded.savedTVs.count == 1)
        let tv = reloaded.savedTV(forIP: "192.168.1.20")
        #expect(tv?.name == "Living Room OLED")
        #expect(tv?.macAddress == "AA:BB:CC:DD:EE:FF")
        #expect(tv?.macInputId == "HDMI_2")
    }

    @Test func legacyIPMigration() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("192.168.1.50", forKey: SavedTVStore.legacyIPKey)

        let store = SavedTVStore(defaults: defaults)
        #expect(store.savedTVs.count == 1)
        #expect(store.savedTVs.first?.ip == "192.168.1.50")
        #expect(store.savedTVs.first?.name == "LG TV (192.168.1.50)")
        #expect(defaults.data(forKey: SavedTVStore.storageKey) != nil)
    }

    @Test func sortingByLastConnectedThenName() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "Zebra TV", ip: "192.168.1.10")
        store.upsert(name: "alpha TV", ip: "192.168.1.11")
        #expect(store.savedTVs.map(\.name) == ["alpha TV", "Zebra TV"])

        store.markConnected(ip: "192.168.1.10")
        #expect(store.savedTVs.map(\.ip) == ["192.168.1.10", "192.168.1.11"])
    }

    @Test func updateMACAndRemove() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedTVStore(defaults: defaults)
        store.updateMAC("11:22:33:44:55:66", forIP: "192.168.1.30")
        #expect(store.savedTV(forIP: "192.168.1.30")?.macAddress == "11:22:33:44:55:66")

        store.remove(id: "192.168.1.30")
        #expect(store.savedTVs.isEmpty)
        #expect(SavedTVStore(defaults: defaults).savedTVs.isEmpty)
    }

    @Test func upsertPreservesExistingNameAndMACWhenBlank() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "Bedroom C3", ip: "192.168.1.40", macAddress: "AA:11:BB:22:CC:33")
        store.upsert(name: "   ", ip: "192.168.1.40", macAddress: "  ")

        let tv = store.savedTV(forIP: "192.168.1.40")
        #expect(tv?.name == "Bedroom C3")
        #expect(tv?.macAddress == "AA:11:BB:22:CC:33")
    }

    @Test func backwardCompatibleDecodingWithoutFingerprintOrID() throws {
        let json = """
        [
          {
            "name": "Legacy TV",
            "ip": "192.168.1.99",
            "macAddress": "AA:BB:CC:11:22:33"
          }
        ]
        """
        let decoded = try JSONDecoder().decode([SavedTV].self, from: Data(json.utf8))
        #expect(decoded.count == 1)
        #expect(decoded[0].id == "192.168.1.99")
        #expect(decoded[0].name == "Legacy TV")
        #expect(decoded[0].tlsCertFingerprint == nil)
    }

    @Test func renameFingerprintClearIdentityForgetAndActiveFirst() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedTVStore(defaults: defaults)
        store.upsert(name: "Alpha", ip: "192.168.1.1", macAddress: "11:11:11:11:11:11")
        store.upsert(name: "Beta", ip: "192.168.1.2", macAddress: "22:22:22:22:22:22")
        store.markConnected(ip: "192.168.1.1")

        #expect(store.sortedActiveFirst(activeIP: "192.168.1.2").map(\.ip) == ["192.168.1.2", "192.168.1.1"])

        store.rename(id: "192.168.1.2", to: "Office OLED")
        #expect(store.savedTV(forIP: "192.168.1.2")?.name == "Office OLED")

        store.updateFingerprint(forIP: "192.168.1.2", fingerprint: "AABBCC")
        #expect(store.savedTV(forIP: "192.168.1.2")?.tlsCertFingerprint == "aabbcc")

        store.clearIdentity(id: "192.168.1.2", clearMAC: false)
        #expect(store.savedTV(forIP: "192.168.1.2")?.tlsCertFingerprint == nil)
        #expect(store.savedTV(forIP: "192.168.1.2")?.macAddress == "22:22:22:22:22:22")

        store.forget(id: "192.168.1.2")
        #expect(store.savedTV(forIP: "192.168.1.2") == nil)
    }

    @Test @MainActor func followingANewIPKeepsThePairingKey() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tvBarTests.SavedTVStore.\(UUID().uuidString)", isDirectory: true)
        let suiteName = "tvBarTests.SavedTVStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let keys = ClientKeyStore(fileURL: tempDir.appendingPathComponent("client-keys.json"), defaults: defaults)
        keys.setKey("paired", forIP: "192.168.1.10")
        let store = SavedTVStore(defaults: defaults, clientKeys: keys)
        store.upsert(name: "Living Room", ip: "192.168.1.10", uuid: "ABC-123")

        let result = store.resolveOrUpdateIP(uuid: "abc-123", newIP: "192.168.1.20")
        #expect(result?.updated == true)
        #expect(store.savedTVs.first?.ip == "192.168.1.20")
        #expect(keys.key(forIP: "192.168.1.20") == "paired")
    }
}
