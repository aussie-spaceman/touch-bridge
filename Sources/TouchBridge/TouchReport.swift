import Foundation

/// One finger in a touch report, in the digitizer's logical units.
struct Contact: Equatable {
    var id: Int
    var x: Int
    var y: Int
}

/// Parses input reports from a Windows-style multi-touch digitizer whose
/// report repeats a fixed "finger" block, followed by scan time and contact
/// count. Layout read from the Acer T272HUL's Weida "CoolTouchR" controller
/// (USB 0x2575:0x0109) report descriptor, report ID 1, 54 bytes:
///
///   byte 0           report ID (1)
///   10 x 5 bytes     finger: bit0 tip switch, bits 3-7 contact ID,
///                    X (u16 LE, 0...32767), Y (u16 LE, 0...32767)
///   2 bytes          scan time (u16 LE)
///   1 byte           contact count (0...10)
///
/// The finger count is derived from the report length, so a controller with
/// the same block layout but a different slot count also parses.
struct TouchReportParser {
    static let reportID: UInt8 = 1
    static let fingerBlockSize = 5
    static let trailerSize = 3 // scan time + contact count
    static let logicalMax = 32767

    /// Contacts carried across "hybrid mode" reports: when a frame has more
    /// contacts than slots, the first report states the total and later
    /// reports carry 0 in the count field.
    private var pending: [Contact] = []
    private var remaining = 0

    /// Returns the complete set of touching contacts when a frame is done,
    /// or nil while a hybrid-mode frame is still arriving.
    mutating func parse(_ bytes: UnsafeBufferPointer<UInt8>) -> [Contact]? {
        guard bytes.count > 1 + Self.trailerSize, bytes[0] == Self.reportID else { return nil }
        let slots = (bytes.count - 1 - Self.trailerSize) / Self.fingerBlockSize
        guard slots > 0 else { return nil }
        let countIndex = 1 + slots * Self.fingerBlockSize + 2
        let reportedCount = Int(bytes[countIndex])

        if reportedCount > 0 {
            // First (or only) report of a frame.
            pending = []
            remaining = reportedCount
        } else if remaining == 0 {
            // Count 0 with nothing outstanding: every finger has lifted.
            pending = []
            return []
        }
        let inThisReport = min(slots, remaining)
        for slot in 0..<inThisReport {
            let base = 1 + slot * Self.fingerBlockSize
            let flags = bytes[base]
            let tip = flags & 0x01 != 0
            guard tip else { continue }
            let id = Int(flags >> 3)
            let x = Int(bytes[base + 1]) | Int(bytes[base + 2]) << 8
            let y = Int(bytes[base + 3]) | Int(bytes[base + 4]) << 8
            pending.append(Contact(id: id, x: x, y: y))
        }
        // Slots with the tip switch off (a finger lifting this frame) still
        // count toward the frame total.
        remaining -= inThisReport
        guard remaining <= 0 else { return nil }
        let frame = pending
        pending = []
        remaining = 0
        return frame
    }
}
