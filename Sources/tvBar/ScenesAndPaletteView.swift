import SwiftUI

struct ScenesStripView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    @Bindable var sceneStore: SceneStore

    private let palette = TVBarPalette.signature

    var body: some View {
        let isOffline = client.status != .connected

        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(sceneStore.scenes) { scene in
                        let isRunning = sceneStore.runningSceneId == scene.id
                        let hoverKey = "scene-\(scene.id)"
                        Button {
                            sceneStore.run(scene, client: client)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: scene.symbol)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(scene.name)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(TactileKeyButtonStyle(
                            palette: palette,
                            isHovered: ui.hoveredID == hoverKey,
                            isAccent: isRunning,
                            cornerRadius: 8
                        ))
                        .onHover { ui.setHover(hoverKey, $0) }
                        .help(scene.steps.map(\.summary).joined(separator: " · "))
                    }
                }
            }
            .opacity(isOffline ? 0.45 : 1.0)
            .disabled(isOffline)

            Button {
                ui.commandQuery = ""
                ui.showCommandPalette.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("⌘K")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
            }
            .buttonStyle(TactileKeyButtonStyle(
                palette: palette,
                isHovered: ui.hoveredID == "cmd-palette",
                isAccent: ui.showCommandPalette,
                cornerRadius: 8
            ))
            .onHover { ui.setHover("cmd-palette", $0) }
            .keyboardShortcut("k", modifiers: .command)
            .help("Open Command Palette (⌘K)")
            .accessibilityLabel("Command Palette")
        }
    }}

struct CommandPaletteView: View {
    let client: WebOSClient
    @Bindable var ui: PanelState
    @Bindable var sceneStore: SceneStore
    @Bindable var sleepTimer: SleepTimer
    @Bindable var privateListening: PrivateListening

    private let palette = TVBarPalette.signature

    private var allCommandActions: [CommandAction] {
        var items: [CommandAction] = [
            CommandAction(
                id: "act.mute",
                title: client.isMuted ? "Unmute TV" : "Mute TV",
                subtitle: "Audio",
                symbol: client.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
            ) {
                client.button("MUTE")
            },
            CommandAction(
                id: "act.screen",
                title: client.isScreenOff ? "Turn Screen On" : "Turn Screen Off",
                subtitle: "OLED Blanking",
                symbol: client.isScreenOff ? "sun.max.fill" : "moon.zzz.fill"
            ) {
                client.toggleScreen()
            },
            CommandAction(
                id: "act.private-listening",
                title: privateListening.isActive ? "Stop Private Listening" : "Start Private Listening",
                subtitle: "Stream TV audio to Mac",
                symbol: "headphones"
            ) {
                privateListening.toggle(client: client)
            },
            CommandAction(
                id: "act.sleep-30",
                title: sleepTimer.isActive ? "Cancel Sleep Timer" : "Sleep Timer 30m",
                subtitle: "Timer",
                symbol: "timer"
            ) {
                if sleepTimer.isActive {
                    sleepTimer.cancel()
                } else {
                    sleepTimer.start(minutes: 30, client: client)
                }
            },
            CommandAction(
                id: "act.reboot",
                title: "Reboot TV",
                subtitle: "System",
                symbol: "arrow.triangle.2.circlepath"
            ) {
                client.rebootTV()
            },
            CommandAction(
                id: "act.poweroff",
                title: "Power Off TV",
                subtitle: "System",
                symbol: "power"
            ) {
                client.powerOff()
            },
        ]

        for scene in sceneStore.scenes {
            items.append(
                CommandAction(
                    id: "scene.\(scene.id)",
                    title: scene.name,
                    subtitle: "Scene · \(scene.steps.map(\.summary).joined(separator: ", "))",
                    symbol: scene.symbol
                ) {
                    sceneStore.run(scene, client: client)
                }
            )
        }

        for input in client.inputs {
            items.append(
                CommandAction(
                    id: "input.\(input.id)",
                    title: input.label,
                    subtitle: "HDMI Input",
                    symbol: "cable.connector"
                ) {
                    client.switchInput(input.id)
                }
            )
        }

        for app in client.apps {
            items.append(
                CommandAction(
                    id: "app.\(app.id)",
                    title: app.title,
                    subtitle: "TV App",
                    symbol: "square.grid.2x2"
                ) {
                    client.launchApp(app.id)
                }
            )
        }

        return items
    }

    private var filteredCommandActions: [CommandAction] {
        let q = ui.commandQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allCommandActions }
        return allCommandActions.filter { action in
            action.title.lowercased().contains(q) || action.subtitle.lowercased().contains(q)
        }
    }
    var body: some View {
        let matches = filteredCommandActions

        return ZStack(alignment: .top) {
            palette.text.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    ui.showCommandPalette = false
                }

            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    TextField("Search actions, scenes, apps, inputs…", text: $ui.commandQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text)
                        .onSubmit {
                            if let first = matches.first {
                                first.run()
                                ui.showCommandPalette = false
                            }
                        }
                    Button {
                        ui.showCommandPalette = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.mutedText)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.background))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.accent.opacity(0.55), lineWidth: 1))

                if matches.isEmpty {
                    Text("No matching commands")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                        .padding(.vertical, 12)
                } else {
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(matches.prefix(12)) { action in
                                let hoverKey = "cmd-\(action.id)"
                                Button {
                                    action.run()
                                    ui.showCommandPalette = false
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: action.symbol)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(action.title)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(palette.text)
                                                .lineLimit(1)
                                            Text(action.subtitle)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(palette.mutedText)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(ui.hoveredID == hoverKey ? palette.controlHover : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .onHover { ui.setHover(hoverKey, $0) }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .padding(.top, 46)
        }
    }}
