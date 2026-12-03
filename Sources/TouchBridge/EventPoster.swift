import CoreGraphics
import Foundation

/// Posts synthetic mouse and scroll events. Needs Accessibility permission.
final class EventPoster {
    private let source = CGEventSource(stateID: .hidSystemState)

    func move(to p: CGPoint) {
        post(.mouseMoved, at: p, button: .left)
    }

    func leftDown(at p: CGPoint, clickCount: Int = 1) {
        post(.leftMouseDown, at: p, button: .left, clickCount: clickCount)
    }

    func leftDrag(to p: CGPoint) {
        post(.leftMouseDragged, at: p, button: .left)
    }

    func leftUp(at p: CGPoint, clickCount: Int = 1) {
        post(.leftMouseUp, at: p, button: .left, clickCount: clickCount)
    }

    func click(at p: CGPoint, clickCount: Int) {
        leftDown(at: p, clickCount: clickCount)
        leftUp(at: p, clickCount: clickCount)
    }

    func rightClick(at p: CGPoint) {
        post(.rightMouseDown, at: p, button: .right)
        post(.rightMouseUp, at: p, button: .right)
    }

    enum ScrollPhase: Int64 {
        // kCGScrollPhase values.
        case began = 1, changed = 2, ended = 4
    }

    /// Pixel-precise scroll with trackpad-style phases, so apps show smooth
    /// scrolling and rubber-banding. dx/dy are in points; positive dy reveals
    /// content above (finger moving down), matching natural scrolling.
    func scroll(dx: Double, dy: Double, phase: ScrollPhase) {
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        e.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: dy)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: dx)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
        e.post(tap: .cghidEventTap)
    }

    private func post(_ type: CGEventType, at p: CGPoint, button: CGMouseButton, clickCount: Int = 1) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        e.post(tap: .cghidEventTap)
    }
}
