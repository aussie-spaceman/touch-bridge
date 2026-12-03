import AppKit
import CoreGraphics
import Foundation

/// Runs a corner's hot corner action directly, instead of moving the
/// pointer into the corner. In testing, pointer-triggered hot corners stopped
/// responding after a couple of touch swipes, while asking the Dock directly
/// worked every time. The action is read live from System Settings > Desktop
/// & Dock > Hot Corners (`com.apple.dock` `wvous-<corner>-corner`), so
/// changing a corner there changes the swipe too. Modifier-key requirements
/// for a corner are ignored for touch.
enum HotCorners {
    enum Corner: String { case tl, tr, bl, br }

    enum Outcome {
        case done(String)
        /// No direct way to run this action; the caller should fall back to
        /// moving the pointer into the corner.
        case usePointer(String)
        case noAction
    }

    static func perform(_ corner: Corner) -> Outcome {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let code = dock?.integer(forKey: "wvous-\(corner.rawValue)-corner") ?? 0
        switch code {
        case 0, 1, 6:
            return .noAction // none, "-", or "Disable Screen Saver" (a state, not an action)
        case 2:
            return dockNotification("com.apple.expose.awake", "Mission Control")
        case 3:
            return dockNotification("com.apple.expose.front.awake", "Application Windows")
        case 4:
            return dockNotification("com.apple.showdesktop.awake", "Desktop")
        case 5:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
            return .done("Start Screen Saver")
        case 10:
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            try? p.run()
            return .done("Put Display to Sleep")
        case 11:
            let apps = URL(fileURLWithPath: "/System/Applications/Apps.app")
            if FileManager.default.fileExists(atPath: apps.path) {
                NSWorkspace.shared.open(apps)
                return .done("Apps")
            }
            return dockNotification("com.apple.launchpad.toggle", "Launchpad")
        case 13:
            // Control-Command-Q, the system Lock Screen shortcut.
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0x0C, keyDown: down)
                e?.flags = [.maskCommand, .maskControl]
                e?.post(tap: .cghidEventTap)
            }
            return .done("Lock Screen")
        default:
            return .usePointer("action \(code)") // Notification Center, Quick Note, anything newer
        }
    }

    private typealias SendFn = @convention(c) (CFString, Int32) -> Void

    /// `CoreDockSendNotification` is private but has been stable for many
    /// macOS releases; if it ever disappears, fall back to the pointer.
    private static let send: SendFn? = {
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let sym = dlsym(h, "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(sym, to: SendFn.self)
    }()

    private static func dockNotification(_ name: String, _ label: String) -> Outcome {
        guard let send else { return .usePointer("\(label): Dock call unavailable") }
        send(name as CFString, 0)
        return .done(label)
    }
}
