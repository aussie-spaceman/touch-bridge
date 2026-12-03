import CoreGraphics
import Foundation

/// `--corner-test`: repeats the gesture engine's hot-corner trigger several
/// times, the way real swipes do (pointer left in the corner between
/// tries), and logs whether Mission Control toggled each time (counted as
/// on-screen Dock windows). Run via `open -n` so TouchBridge's permissions
/// apply. Leaves Mission Control closed.
func runCornerTest() {
    let src = CGEventSource(stateID: .hidSystemState)
    func move(_ p: CGPoint) {
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    func dockWindows() -> Int {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.filter { ($0[kCGWindowOwnerName as String] as? String) == "Dock" }.count
    }
    let original = CGEvent(source: nil)?.location ?? CGPoint(x: 800, y: 600)
    let method = CommandLine.arguments.contains("--glide") ? "glide" : "jump"
    note("corner test (\(method)): start, Dock windows \(dockWindows())")
    for i in 1...6 {
        let before = dockWindows()
        if method == "jump" {
            move(CGPoint(x: 40, y: 40)); move(CGPoint(x: 0, y: 0))
        } else {
            for s in stride(from: 120.0, through: 0.0, by: -12.0) { move(CGPoint(x: s, y: s)); usleep(8_000) }
        }
        usleep(1_200_000)
        let after = dockWindows()
        note("corner test (\(method)) try \(i): Dock windows \(before) -> \(after) \(before == after ? "NO CHANGE" : "toggled")")
        if CommandLine.arguments.contains("--click-between"), after > 0 {
            // Close Mission Control the way a person does: click a window.
            let c = CGPoint(x: 1280, y: 720)
            move(c); usleep(100_000)
            CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(1_500_000)
            note("corner test: clicked a window, Dock windows now \(dockWindows())")
        }
    }
    if dockWindows() > 0 {
        for s in stride(from: 120.0, through: 0.0, by: -12.0) { move(CGPoint(x: s, y: s)); usleep(8_000) }
        usleep(1_000_000)
    }
    move(original)
}
