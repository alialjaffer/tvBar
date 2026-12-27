import AppKit
import SwiftUI

@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    private static let initialSize = NSSize(width: 340, height: 480)

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let makeContent: () -> AnyView
    private let makeBanner: () -> AnyView
    private let onSecondaryClick: (NSStatusBarButton) -> Void
    private var panel: KeyablePanel?
    private var topLeft = NSPoint.zero
    private var maxHeight: CGFloat = 0
    private var outsideClickMonitor: Any?
    private var lastClose = Date.distantPast

    var isOpen: Bool { panel != nil }
    var panelFrame: NSRect? { panel?.frame }

    init(
        content: @escaping () -> AnyView,
        banner: @escaping () -> AnyView,
        onSecondaryClick: @escaping (NSStatusBarButton) -> Void
    ) {
        makeContent = content
        makeBanner = banner
        self.onSecondaryClick = onSecondaryClick
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(buttonClicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    func setImage(_ image: NSImage) {
        statusItem.button?.image = image
    }

    func toggle() {
        isOpen ? close() : open()
    }

    func open() {
        guard panel == nil else { return }
        let host = NSHostingView(rootView: PanelRoot(content: makeContent(), banner: makeBanner()) { [weak self] size in
            // Resizing inside SwiftUI's own layout pass nests layouts until the stack overflows.
            DispatchQueue.main.async { self?.resize(toFit: size) }
        })
        host.sizingOptions = []

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: Self.initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = host
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.delegate = self
        self.panel = panel

        (topLeft, maxHeight) = placement(panelWidth: Self.initialSize.width)
        panel.setFrameTopLeftPoint(topLeft)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        lastClose = Date()
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
        statusItem.button?.highlight(false)
        panel.delegate = nil
        panel.close()
        panel.contentView = nil
    }

    private func resize(toFit size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let height = min(size.height.rounded(.up), maxHeight)
        panel.setFrame(
            NSRect(x: topLeft.x, y: topLeft.y - height, width: size.width.rounded(.up), height: height),
            display: true
        )
        panel.invalidateShadow()
        panel.alphaValue = 1
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    @objc private func buttonClicked() {
        guard let button = statusItem.button else { return }
        if NSApp.currentEvent?.type == .rightMouseDown {
            close()
            onSecondaryClick(button)
            return
        }
        // The click that closes the panel through loss of focus also arrives here.
        guard isOpen || Date().timeIntervalSince(lastClose) > 0.2 else { return }
        toggle()
    }

    private func placement(panelWidth: CGFloat) -> (topLeft: NSPoint, maxHeight: CGFloat) {
        let margin: CGFloat = 8
        guard let button = statusItem.button, let window = button.window,
              let screen = window.screen ?? NSScreen.main else {
            let visible = NSScreen.main?.visibleFrame ?? .zero
            return (NSPoint(x: visible.maxX - panelWidth - margin, y: visible.maxY), visible.height - margin)
        }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        // The status item reports a frame at the screen's bottom until the menu bar has placed it.
        let isPlaced = frame.minY > visible.midY
        let centerX = isPlaced ? frame.midX : visible.maxX
        let x = min(max(centerX - panelWidth / 2, visible.minX + margin), visible.maxX - panelWidth - margin)
        let top = (isPlaced ? min(frame.minY, visible.maxY) : visible.maxY) - 4
        return (NSPoint(x: x, y: top), top - visible.minY - margin)
    }
}

private struct PanelRoot: View {
    let content: AnyView
    let banner: AnyView
    let onSizeChange: (CGSize) -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { onSizeChange($0) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .bottom) { banner }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
