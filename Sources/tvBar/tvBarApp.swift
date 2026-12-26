import SwiftUI

@main
struct tvBarApp: App {
    private let client: WebOSClient
    private let ui: PanelState
    private let updates: UpdateModel

    init() {
        let client = WebOSClient()
        let ui = PanelState()
        let updates = UpdateModel()
        ui.ipDraft = client.ip
        self.client = client
        self.ui = ui
        self.updates = updates
        client.connect()
        updates.start()
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(client: client, ui: ui, updates: updates)
        } label: {
            Image(nsImage: MenuBarIcon.remote(connected: client.status == .connected))
        }
        .menuBarExtraStyle(.window)
    }
}
