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
    private let appIcons: AppIconCache
    private let favorites: FavoriteAppsStore
    private let sleepTimer: SleepTimer
    private let privateListening: PrivateListening
    private let sceneStore: SceneStore
    private let quickMenu: StatusBarQuickMenu
    private let hotkey: GlobalHotkey

    init() {
        let client = WebOSClient()
        let ui = PanelState()
        let updates = UpdateModel()
        let savedTVs = SavedTVStore()
        let discovery = TVDiscovery()
        let voice = VoiceController()
        let powerSync = PowerSync()
        let appIcons = AppIconCache()
        let favorites = FavoriteAppsStore()
        let sleepTimer = SleepTimer()
        let privateListening = PrivateListening()
        let sceneStore = SceneStore()
        let quickMenu = StatusBarQuickMenu(client: client, sleepTimer: sleepTimer)
        powerSync.attach(client: client, savedTVs: savedTVs)
        discovery.attach(savedTVs: savedTVs, client: client)
        let hotkey = GlobalHotkey {
            GlobalHotkey.toggleMenuBarExtra()
        }
        ui.ipDraft = client.ip
        ui.macDraft = savedTVs.savedTV(forIP: client.ip)?.macAddress ?? ""
        self.client = client
        self.ui = ui
        self.updates = updates
        self.savedTVs = savedTVs
        self.discovery = discovery
        self.voice = voice
        self.powerSync = powerSync
        self.appIcons = appIcons
        self.favorites = favorites
        self.sleepTimer = sleepTimer
        self.privateListening = privateListening
        self.sceneStore = sceneStore
        self.quickMenu = quickMenu
        self.hotkey = hotkey
        client.connect()
        discovery.scan()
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
                powerSync: powerSync,
                appIcons: appIcons,
                favorites: favorites,
                sleepTimer: sleepTimer,
                privateListening: privateListening,
                sceneStore: sceneStore
            )
        } label: {
            Image(nsImage: MenuBarIcon.remote(connected: client.status == .connected))
        }
        .menuBarExtraStyle(.window)
    }
}
