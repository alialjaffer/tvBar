import AppKit
import CoreGraphics
import SwiftUI

struct CaptureTrackpadView: NSViewRepresentable {
    let client: WebOSClient
    @Binding var isCaptured: Bool
    var sensitivity: Double
    var forceTyping: Bool

    func makeNSView(context: Context) -> CaptureNSView {
        let view = CaptureNSView()
        view.client = client
        view.sensitivity = sensitivity
        view.forceTyping = forceTyping
        view.capturesWhenShown = isCaptured
        view.onCaptureChanged = { captured in
            DispatchQueue.main.async {
                if isCaptured != captured {
                    isCaptured = captured
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: CaptureNSView, context: Context) {
        nsView.client = client
        nsView.sensitivity = sensitivity
        nsView.forceTyping = forceTyping
        if !isCaptured && nsView.isCapturing {
            nsView.releaseCapture()
        }
    }
}

final class CaptureNSView: NSView {
    var client: WebOSClient?
    var sensitivity: Double = 1.6
    var forceTyping: Bool = false
    var onCaptureChanged: ((Bool) -> Void)?
    var capturesWhenShown = false

    private(set) var isCapturing = false
    private var isMouseDown = false
    private var accumX: Double = 0
    private var accumY: Double = 0
    private var accumScrollX: Double = 0
    private var accumScrollY: Double = 0

    private nonisolated(unsafe) var eventMonitor: Any?
    private nonisolated(unsafe) var flushTimer: Timer?
    private var resignObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()
        guard let window else {
            releaseCapture()
            return
        }
        window.acceptsMouseMovedEvents = true
        if capturesWhenShown {
            capturesWhenShown = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.startCapture()
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.releaseCapture()
            }
        }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.releaseCapture()
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            releaseCapture()
            removeWindowObservers()
        }
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        flushTimer?.invalidate()
        if isCapturing {
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
            NSCursor.unhide()
        }
    }

    private func removeWindowObservers() {
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
        if let o = closeObserver { NotificationCenter.default.removeObserver(o); closeObserver = nil }
    }

    override func mouseDown(with event: NSEvent) {
        if !isCapturing {
            startCapture()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !isCapturing {
            startCapture()
        }
    }

    func startCapture() {
        guard !isCapturing else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.acceptsMouseMovedEvents = true
        window?.makeKey()
        window?.makeFirstResponder(self)

        isCapturing = true
        isMouseDown = false
        accumX = 0
        accumY = 0
        accumScrollX = 0
        accumScrollY = 0

        CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
        NSCursor.hide()

        // 60Hz coalesced flush prevents flooding the TV pointer socket
        flushTimer?.invalidate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushAccumulatedMove()
            }
        }

        // Local event monitor guarantees 100% reliable deltaX/deltaY & keys inside the menu bar panel
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown,
            .scrollWheel, .keyDown,
        ]
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.isCapturing else { return event }
            return self.handleCapturedEvent(event)
        }

        onCaptureChanged?(true)
    }

    func releaseCapture() {
        guard isCapturing else { return }
        isCapturing = false
        isMouseDown = false
        accumX = 0
        accumY = 0
        accumScrollX = 0
        accumScrollY = 0

        flushTimer?.invalidate()
        flushTimer = nil
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }

        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        NSCursor.unhide()
        onCaptureChanged?(false)
    }

    override func resignFirstResponder() -> Bool {
        releaseCapture()
        return super.resignFirstResponder()
    }

    private func flushAccumulatedMove() {
        guard isCapturing else { return }
        let ix = Int(accumX.rounded(.towardZero))
        let iy = Int(accumY.rounded(.towardZero))
        guard ix != 0 || iy != 0 else { return }
        accumX -= Double(ix)
        accumY -= Double(iy)
        client?.move(dx: ix, dy: iy, down: isMouseDown)
    }

    private func handleCapturedEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            accumX += Double(event.deltaX) * sensitivity
            accumY += Double(event.deltaY) * sensitivity
            return nil

        case .leftMouseDown:
            isMouseDown = true
            flushAccumulatedMove()
            client?.click()
            return nil

        case .leftMouseUp:
            isMouseDown = false
            return nil

        case .rightMouseDown:
            client?.button("BACK")
            return nil

        case .scrollWheel:
            accumScrollX += Double(event.scrollingDeltaX)
            accumScrollY += Double(event.scrollingDeltaY)
            let threshold = 18.0
            var dx = 0
            var dy = 0
            if abs(accumScrollX) >= threshold {
                dx = accumScrollX > 0 ? 10 : -10
                accumScrollX = 0
            }
            if abs(accumScrollY) >= threshold {
                dy = accumScrollY > 0 ? 10 : -10
                accumScrollY = 0
            }
            if dx != 0 || dy != 0 {
                client?.scroll(dx: dx, dy: dy)
            }
            return nil

        case .keyDown:
            handleKeyDown(event)
            return nil

        default:
            return event
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        if event.keyCode == 53 { // Esc
            releaseCapture()
            return
        }

        // Cmd+V pastes clipboard directly to TV
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "v" {
            if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
                client?.insertText(str)
            }
            return
        }

        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
            return
        }

        let typing = (client?.keyboardFocused ?? false) || forceTyping

        switch event.keyCode {
        case 126: client?.button("UP"); return
        case 125: client?.button("DOWN"); return
        case 123: client?.button("LEFT"); return
        case 124: client?.button("RIGHT"); return
        case 51: // Backspace
            if typing { client?.deleteCharacters(1) }
            else { client?.button("BACK") }
            return
        case 36, 76: // Return / Enter
            if typing { client?.sendEnterKey() }
            else { client?.button("ENTER") }
            return
        default:
            break
        }

        if let chars = event.characters, !chars.isEmpty {
            let scalar = chars.unicodeScalars.first!
            if !CharacterSet.controlCharacters.contains(scalar) {
                if typing {
                    client?.insertText(chars)
                } else if chars == " " {
                    client?.button("PLAY")
                }
            }
        }
    }
}
