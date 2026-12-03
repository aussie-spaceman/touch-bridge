import AppKit
import ApplicationServices
import IOKit.hid
import ServiceManagement

// TouchBridge: turns an external Windows-style USB touchscreen into mouse and
// trackpad-style input on macOS.
//
// Flags:
//   --selftest        check the report parser against sample reports, then exit
//   --diagnose        print the touch device, target display and permissions, then exit
//   --log             print every touch frame to stdout
//   --dry-run         parse and log touches but post no events (implies --log)
//   --seize           open the touchscreen exclusively (if macOS also reacts to touches)
//   --display NAME    target the screen whose name contains NAME (default "T272HUL")
//   --login on|off    turn Launch at Login on or off for this app bundle, then exit

let args = CommandLine.arguments
func flag(_ name: String) -> Bool { args.contains(name) }
func value(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let diagnose = flag("--diagnose")
let dryRun = flag("--dry-run")
let logFrames = flag("--log") || dryRun
let displayHint = value("--display") ?? "T272HUL"

setvbuf(stdout, nil, _IOLBF, 0)

if flag("--selftest") { exit(runSelfTest() ? 0 : 1) }

/// Launch at Login, via the system's login items (System Settings >
/// General > Login Items lists it as TouchBridge).
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return true
        } catch {
            print("Launch at Login \(on ? "on" : "off") failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Turns it on the first time the app runs; after that the menu toggle decides.
    static func enableOnFirstRun() {
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if set(true) { UserDefaults.standard.set(true, forKey: key) }
    }
}

if let mode = value("--login") {
    let ok = LoginItem.set(mode == "on")
    if ok { UserDefaults.standard.set(true, forKey: "loginItemConfigured") }
    print("Launch at Login: \(LoginItem.isOn ? "on" : LoginItem.needsApproval ? "needs approval in System Settings > General > Login Items" : "off")")
    exit(ok ? 0 : 1)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let device = TouchDevice(seize: flag("--seize"))
    private let poster = EventPoster()
    private lazy var engine = GestureEngine(poster: poster)
    private var mapper: DisplayMapper?
    private var enabled = true
    private var statusItem: NSStatusItem?
    private let statusLine = NSMenuItem(title: "Looking for touchscreen…", action: nil, keyEquivalent: "")
    private let displayLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Enabled", action: #selector(toggle), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        mapper = DisplayMapper.find(nameHint: displayHint, logicalMax: TouchReportParser.logicalMax)

        if diagnose {
            runDiagnostics()
            return
        }

        if !dryRun && !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) {
            print("Accessibility permission is needed to post clicks. Allow TouchBridge in System Settings > Privacy & Security > Accessibility, then relaunch.")
        }

        if !dryRun && !logFrames { LoginItem.enableOnFirstRun() }
        setUpMenu()
        device.onDevicesChanged = { [weak self] infos in self?.updateStatus(infos) }
        device.onFrame = { [weak self] contacts in self?.handle(contacts) }
        let result = device.start()
        if result != kIOReturnSuccess {
            print(String(format: "Could not open the touchscreen (IOReturn 0x%08x). If this is 0xe00002e2, allow TouchBridge under Privacy & Security > Input Monitoring.", result))
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.mapper = DisplayMapper.find(nameHint: displayHint, logicalMax: TouchReportParser.logicalMax)
            self?.updateStatus(self?.device.devices ?? [])
        }
        print("TouchBridge running. Target display: \(mapper?.name ?? "none") \(mapper.map { "\($0.bounds)" } ?? "")")
    }

    private func handle(_ contacts: [Contact]) {
        guard let mapper else { return }
        var points: [Int: CGPoint] = [:]
        for c in contacts { points[c.id] = mapper.point(for: c) }
        if logFrames {
            let desc = contacts.map { c in
                let p = points[c.id]!
                return "#\(c.id) raw(\(c.x),\(c.y)) -> (\(Int(p.x)),\(Int(p.y)))"
            }
            print(contacts.isEmpty ? "lift" : desc.joined(separator: "  "))
        }
        guard enabled, !dryRun else { return }
        engine.update(points)
    }

    private func setUpMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "hand.point.up.left", accessibilityDescription: "TouchBridge")
        let menu = NSMenu()
        menu.addItem(statusLine)
        menu.addItem(displayLine)
        menu.addItem(.separator())
        toggleItem.target = self
        toggleItem.state = .on
        menu.addItem(toggleItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit TouchBridge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
        updateStatus([])
    }

    private func updateStatus(_ infos: [TouchDevice.Info]) {
        statusLine.title = infos.first.map { "Touchscreen: \($0.product)" } ?? "No touchscreen found"
        displayLine.title = "Display: \(mapper?.name ?? "none")"
        loginItem.state = LoginItem.isOn ? .on : .off
    }

    @objc private func toggleLogin() {
        LoginItem.set(!LoginItem.isOn)
        UserDefaults.standard.set(true, forKey: "loginItemConfigured")
        loginItem.state = LoginItem.isOn ? .on : .off
        if LoginItem.needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func toggle() {
        enabled.toggle()
        toggleItem.state = enabled ? .on : .off
        statusItem?.button?.appearsDisabled = !enabled
    }

    private func runDiagnostics() {
        print("Displays:")
        for s in NSScreen.screens {
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            print("  \(s.localizedName)  id=\(id)  bounds=\(CGDisplayBounds(id))")
        }
        print("Target display: \(mapper?.name ?? "none")")
        let listen = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        print("Input Monitoring access: \(listen == kIOHIDAccessTypeGranted ? "granted" : listen == kIOHIDAccessTypeDenied ? "denied" : "not decided")")
        print("Accessibility access: \(AXIsProcessTrusted() ? "granted" : "not granted")")
        device.onDevicesChanged = { infos in
            for i in infos {
                print("Touchscreen: \(i.product)  vendor=0x\(String(i.vendorID, radix: 16)) product=0x\(String(i.productID, radix: 16))  report=\(i.maxInputReportSize) bytes")
            }
        }
        let r = device.start()
        print(String(format: "Open touchscreen: 0x%08x%@", r, r == kIOReturnSuccess ? " (ok)" : ""))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if self.device.devices.isEmpty {
                print("Touchscreen: none found" + (listen == kIOHIDAccessTypeGranted ? "" : " (macOS hides HID devices until Input Monitoring is allowed)"))
            }
            exit(0)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
