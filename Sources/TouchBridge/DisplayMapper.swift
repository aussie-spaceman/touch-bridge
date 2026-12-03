import AppKit
import CoreGraphics

/// Maps digitizer coordinates (0...logicalMax on each axis) onto the touch
/// monitor's area in global display points (top-left origin, as CGEvent uses).
struct DisplayMapper {
    let displayID: CGDirectDisplayID
    let name: String
    let logicalMax: Double

    /// Picks the screen whose name contains `nameHint` (case-insensitive),
    /// falling back to the main display.
    static func find(nameHint: String, logicalMax: Int) -> DisplayMapper? {
        let screens = NSScreen.screens
        let pick = screens.first { $0.localizedName.localizedCaseInsensitiveContains(nameHint) } ?? NSScreen.main
        guard let screen = pick,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        return DisplayMapper(displayID: number.uint32Value, name: screen.localizedName, logicalMax: Double(logicalMax))
    }

    /// Re-read every time: bounds change when displays are rearranged,
    /// rotated or the resolution changes.
    var bounds: CGRect { CGDisplayBounds(displayID) }

    func point(for contact: Contact) -> CGPoint {
        let b = bounds
        let fx = min(max(Double(contact.x) / logicalMax, 0), 1)
        let fy = min(max(Double(contact.y) / logicalMax, 0), 1)
        return CGPoint(x: b.minX + fx * (b.width - 1), y: b.minY + fy * (b.height - 1))
    }
}
