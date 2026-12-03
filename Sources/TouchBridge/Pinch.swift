import CoreGraphics

/// Posts trackpad-style pinch (magnify) events. macOS has no public API for
/// this; these are the private CGEvent gesture fields the system's own
/// trackpad events carry.
enum Pinch {
    // Private CGEventField numbers and IOHIDEventType values.
    private static let gestureHIDType = CGEventField(rawValue: 110)!
    private static let gestureZoomValue = CGEventField(rawValue: 113)!
    private static let gesturePhase = CGEventField(rawValue: 132)!
    private static let hidTypeZoom: Int64 = 8

    /// phase: 1 began, 2 changed, 4 ended. magnification: change this event
    /// (0.02 = 2% bigger).
    /// eventType 29 is the generic gesture event that carries the zoom; a
    /// bare magnify event (30) was tested and apps did not receive it.
    static func post(phase: Int64, magnification: Double, eventType: UInt32 = 29) {
        guard let e = CGEvent(source: nil), let type = CGEventType(rawValue: eventType) else { return }
        e.type = type
        e.setIntegerValueField(gestureHIDType, value: hidTypeZoom)
        e.setIntegerValueField(gesturePhase, value: phase)
        e.setDoubleValueField(gestureZoomValue, value: magnification)
        e.post(tap: .cghidEventTap)
    }
}
