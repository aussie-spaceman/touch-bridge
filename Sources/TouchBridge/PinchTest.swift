import AppKit
import CoreGraphics

/// `--pinch-test`: opens a window under the pointer, posts synthetic pinch
/// (magnify) gestures several ways, and logs which ways the window actually
/// received. Run via `open -n` so TouchBridge's own permissions apply.
final class PinchTestView: NSView {
    var magnifyEvents = 0
    var total: CGFloat = 0
    override func magnify(with event: NSEvent) {
        magnifyEvents += 1
        total += event.magnification
    }
    var rotateEvents = 0
    var rotation: Float = 0
    override func rotate(with event: NSEvent) {
        rotateEvents += 1
        rotation += event.rotation
    }
    override var acceptsFirstResponder: Bool { true }
}

func runPinchTest() {
    NSApp.setActivationPolicy(.regular)
    let screen = NSScreen.screens.first { $0.localizedName.contains("T272HUL") } ?? NSScreen.main!
    let f = screen.frame
    let window = NSWindow(contentRect: NSRect(x: f.midX - 300, y: f.midY - 200, width: 600, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "TouchBridge pinch test"
    let view = PinchTestView()
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view)
    NSApp.activate(ignoringOtherApps: true)

    // Pointer to the window centre (CG global coordinates are top-left based).
    let primaryHeight = NSScreen.screens[0].frame.height
    let centre = CGPoint(x: f.midX, y: primaryHeight - f.midY)
    let original = CGEvent(source: nil)?.location ?? centre
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: centre, mouseButton: .left)?.post(tap: .cghidEventTap)

    let variants: [(String, (Int64, Double) -> Void)] = [
        ("gesture type 29, zoom subtype", { phase, value in Pinch.post(phase: phase, magnification: value, eventType: 29) }),
        ("rotate (gesture type 29, rotation subtype)", { phase, value in Pinch.postRotation(phase: phase, degrees: value * 100) }),
    ]
    var index = 0
    func runNext() {
        guard index < variants.count else {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: original, mouseButton: .left)?.post(tap: .cghidEventTap)
            exit(0)
        }
        let (name, send) = variants[index]
        index += 1
        view.magnifyEvents = 0; view.total = 0; view.rotateEvents = 0; view.rotation = 0
        send(1, 0)
        for _ in 0..<10 { send(2, 0.02) }
        send(4, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            note("pinch test: \(name): window received \(view.magnifyEvents) magnify events (total \(String(format: "%.2f", view.total))), \(view.rotateEvents) rotate events (total \(String(format: "%.1f", view.rotation)) degrees)")
            runNext()
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { runNext() }
}
