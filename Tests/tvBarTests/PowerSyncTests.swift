import Foundation
import Testing
@testable import tvBar

@MainActor
@Suite("PowerSync")
struct PowerSyncTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "tvBarTests.PowerSync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test func sleepGuardRespectsMacInput() {
        let inputs = [
            TVInput(id: "HDMI_1", label: "Apple TV", appId: "com.webos.app.hdmi1", connected: true),
            TVInput(id: "HDMI_2", label: "Mac", appId: "com.webos.app.hdmi2", connected: true),
        ]

        #expect(PowerSync.shouldAllowSleepAction(
            onlySleepOnMacInput: false,
            macInputId: "HDMI_2",
            foregroundAppId: "youtube.leanback.v4",
            inputs: inputs
        ))
        #expect(PowerSync.shouldAllowSleepAction(
            onlySleepOnMacInput: true,
            macInputId: "HDMI_2",
            foregroundAppId: "com.webos.app.hdmi2",
            inputs: inputs
        ))
        #expect(!PowerSync.shouldAllowSleepAction(
            onlySleepOnMacInput: true,
            macInputId: "HDMI_2",
            foregroundAppId: "com.webos.app.hdmi1",
            inputs: inputs
        ))
        #expect(!PowerSync.shouldAllowSleepAction(
            onlySleepOnMacInput: true,
            macInputId: "HDMI_2",
            foregroundAppId: nil,
            inputs: inputs
        ))
        #expect(PowerSync.shouldAllowSleepAction(
            onlySleepOnMacInput: true,
            macInputId: nil,
            foregroundAppId: "youtube.leanback.v4",
            inputs: inputs
        ))
    }

    @Test func displaySleepOLEDPersistsInDefaults() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let sync = PowerSync(defaults: defaults)
        #expect(!sync.displaySleepOLED)

        sync.displaySleepOLED = true
        #expect(defaults.bool(forKey: PowerSync.displaySleepOLEDKey))
        #expect(PowerSync(defaults: defaults).displaySleepOLED)
    }
}
