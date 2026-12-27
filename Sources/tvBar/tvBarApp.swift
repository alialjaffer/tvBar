import SwiftUI

@main
struct tvBarApp: App {
    private let client: WebOSClient
    private let ui: PanelState
    private let updates: UpdateModel
    private let savedTVs: SavedTVStore
    private let discovery: TVDiscovery
    private let voice: VoiceController
    private let powerSync: PowerSync
    private let hotkey: GlobalHotkey

    init() {
        let client = WebOSClient()
        let ui = PanelState()
        let updates = UpdateModel()
        let savedTVs = SavedTVStore()
        let discovery = TVDiscovery()
        let voice = VoiceController()
        let powerSync = PowerSync()
        powerSync.attach(client: client, savedTVs: savedTVs)
        let hotkey = GlobalHotkey {
            GlobalHotkey.toggleMenuBarExtra()
        }
        ui.ipDraft = client.ip
        self.client = client
        self.ui = ui
        self.updates = updates
        self.savedTVs = savedTVs
        self.discovery = discovery
        self.voice = voice
        self.powerSync = powerSync
        self.hotkey = hotkey
        client.connect()
        updates.start()
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(
                client: client,
                ui: ui,
                updates: updates,
                savedTVs: savedTVs,
                discovery: discovery,
                voice: voice,
                powerSync: powerSync
            )
        } label: {
            Image(nsImage: MenuBarIcon.remote(connected: client.status == .connected))
        }
        .menuBarExtraStyle(.window)
    }
}
