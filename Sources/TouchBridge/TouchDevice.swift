import Foundation
import IOKit
import IOKit.hid

/// Finds the touchscreen digitizer (HID usage page 0x0D, usage 0x04) and
/// delivers parsed frames of contacts on the main run loop.
final class TouchDevice {
    struct Info {
        var product: String
        var vendorID: Int
        var productID: Int
        var maxInputReportSize: Int
    }

    var onFrame: (([Contact]) -> Void)?
    var onRawReport: ((UnsafeBufferPointer<UInt8>) -> Void)?
    /// Called with the current list as soon as it is set (the manager may
    /// already have matched devices once scheduled), and on every change.
    var onDevicesChanged: (([Info]) -> Void)? {
        didSet { onDevicesChanged?(devices) }
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var buffers: [IOHIDDevice: UnsafeMutablePointer<UInt8>] = [:]
    private var parsers: [IOHIDDevice: TouchReportParser] = [:]
    private var infos: [IOHIDDevice: Info] = [:]
    var devices: [Info] { Array(infos.values) }
    private let seize: Bool

    /// - Parameter seize: open the device exclusively so macOS itself
    ///   receives no events from it (use if macOS 27 also turns touches into
    ///   pointer movement and the two fight).
    init(seize: Bool) {
        self.seize = seize
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: 0x0D, // Digitizer
            kIOHIDDeviceUsageKey: 0x04,     // Touch Screen
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<TouchDevice>.fromOpaque(ctx!).takeUnretainedValue().attach(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<TouchDevice>.fromOpaque(ctx!).takeUnretainedValue().detach(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    /// Opens the manager. Returns the IOReturn so callers can report
    /// permission problems (kIOReturnNotPermitted means Input Monitoring).
    @discardableResult
    func start() -> IOReturn {
        let options = seize ? IOOptionBits(kIOHIDOptionsTypeSeizeDevice) : IOOptionBits(kIOHIDOptionsTypeNone)
        return IOHIDManagerOpen(manager, options)
    }

    func stop() {
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func attach(_ device: IOHIDDevice) {
        let size = max(64, intProperty(device, kIOHIDMaxInputReportSizeKey))
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        buffers[device] = buffer
        parsers[device] = TouchReportParser()
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, { ctx, result, sender, _, _, report, length in
            guard result == kIOReturnSuccess, let ctx, let sender else { return }
            let me = Unmanaged<TouchDevice>.fromOpaque(ctx).takeUnretainedValue()
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            me.handle(device: device, bytes: UnsafeBufferPointer(start: report, count: length))
        }, ctx)
        infos[device] = (Info(
            product: stringProperty(device, kIOHIDProductKey).trimmingCharacters(in: .whitespaces),
            vendorID: intProperty(device, kIOHIDVendorIDKey),
            productID: intProperty(device, kIOHIDProductIDKey),
            maxInputReportSize: size
        ))
        onDevicesChanged?(devices)
    }

    private func detach(_ device: IOHIDDevice) {
        buffers.removeValue(forKey: device)?.deallocate()
        parsers.removeValue(forKey: device)
        infos.removeValue(forKey: device)
        onDevicesChanged?(devices)
    }

    private func handle(device: IOHIDDevice, bytes: UnsafeBufferPointer<UInt8>) {
        onRawReport?(bytes)
        guard var parser = parsers[device] else { return }
        let frame = parser.parse(bytes)
        parsers[device] = parser
        if let frame { onFrame?(frame) }
    }

    private func intProperty(_ device: IOHIDDevice, _ key: String) -> Int {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
    }

    private func stringProperty(_ device: IOHIDDevice, _ key: String) -> String {
        (IOHIDDeviceGetProperty(device, key as CFString) as? String) ?? "?"
    }
}
