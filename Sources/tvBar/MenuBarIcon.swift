import AppKit

enum MenuBarIcon {
    /// Cursor Buddy template icon: chunky remote + playful cursor arrow beaming out.
    @MainActor static func remote(connected: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: true) { _ in
            NSColor.black.set()

            // Chunky remote body rising from bottom-left
            let body = NSBezierPath(
                roundedRect: NSRect(x: 2.2, y: 2.2, width: 9.2, height: 14.6),
                xRadius: 3.8,
                yRadius: 3.8
            )
            body.fill()

            // Punch out tactile remote details cleanly
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            // Power dot at top-left
            NSBezierPath(ovalIn: NSRect(x: 4.1, y: 4.1, width: 1.9, height: 1.9)).fill()
            // Magic wheel / D-pad ring
            let ring = NSBezierPath(ovalIn: NSRect(x: 4.4, y: 7.4, width: 4.8, height: 4.8))
            ring.lineWidth = 1.35
            ring.stroke()
            // Two tiny button dots below
            NSBezierPath(ovalIn: NSRect(x: 4.4, y: 13.7, width: 1.6, height: 1.6)).fill()
            NSBezierPath(ovalIn: NSRect(x: 7.6, y: 13.7, width: 1.6, height: 1.6)).fill()

            // Playful cursor arrow beaming off top-right
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.set()

            let cursor = NSBezierPath()
            cursor.move(to: NSPoint(x: 13.2, y: 1.8))
            cursor.line(to: NSPoint(x: 20.4, y: 6.2))
            cursor.line(to: NSPoint(x: 16.9, y: 7.4))
            cursor.line(to: NSPoint(x: 15.6, y: 11.0))
            cursor.close()
            cursor.lineJoinStyle = .round
            if connected {
                cursor.fill()
            } else {
                cursor.lineWidth = 1.35
                cursor.stroke()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "tvBar"
        return image
    }
}
