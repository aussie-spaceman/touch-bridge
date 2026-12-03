import CoreGraphics
import Foundation

/// Turns frames of touch contacts (already in global screen points) into
/// mouse and scroll actions:
///
///   1 finger tap ............ left click (double/triple tap = double/triple click)
///   1 finger drag ........... left-button drag (move windows, select text)
///   1 finger hold ........... right click (after `longPressDelay`, without moving)
///   2 finger drag ........... smooth scroll in both axes
///   2 finger tap ............ right click
///   2 finger pinch .......... zoom (trackpad-style magnify gesture)
///   2 finger twist .......... rotate (trackpad-style rotate gesture)
///   swipe in from a corner .. hot corner (moves the pointer into that corner,
///                             so macOS runs whatever the corner is set to)
///   swipe up from bottom .... reveal the auto-hidden Dock (pointer to the bottom edge)
///
/// Pinch-zoom and rotate are not posted: macOS has no public API for
/// synthesising magnify/rotate gesture events.
final class GestureEngine {
    struct Settings {
        var tapSlop: CGFloat = 12          // points a finger may wander and still tap
        var longPressDelay: TimeInterval = 0.6
        var multiTapInterval: TimeInterval = 0.35
        var multiTapRadius: CGFloat = 24
        var scrollScale: Double = 1.0
        var pinch = true
        var pinchThreshold: CGFloat = 20   // spread change (pt) that makes a 2-finger touch a pinch
        var pinchScale: Double = 1.0
        var rotate = true
        var rotateThreshold: Double = 15   // degrees of twist that make a 2-finger touch a rotate
        var cornerSwipes = true
        var dockSwipe = true
        var cornerZone: CGFloat = 200      // a swipe must start this close to both edges of a corner
        var edgeZone: CGFloat = 90         // ...or this close to the bottom edge
        var edgeSwipeDistance: CGFloat = 20 // movement before deciding swipe vs drag
        /// A swipe must reach `edgeSwipeDistance` this soon after touch-down.
        /// Slower movement from the same area stays a normal drag, so you can
        /// still drag a window by its title bar near a corner.
        var swipeMaxDuration: TimeInterval = 0.15
        /// A touch this close to the left or right edge counts as entering
        /// from the side (so a steep swipe up from a bottom corner is a hot
        /// corner, not the Dock).
        var sideEntry: CGFloat = 8
    }

    /// Injectable for tests.
    var clock: () -> Date = Date.init
    /// Runs a corner's action directly. Returns false to fall back to
    /// moving the pointer into the corner (also the behaviour when nil).
    var hotCornerHandler: ((HotCorners.Corner) -> Bool)?
    /// Receives a line for every edge-swipe decision (for tuning).
    var trace: ((String) -> Void)?

    /// The touch monitor's area in global points; set before each `update`.
    var screenBounds: CGRect = .zero

    private enum Corner { case topLeft, topRight, bottomLeft, bottomRight }
    private enum StartZone: Equatable { case none, corner(Corner), bottomEdge }

    var settings = Settings()
    private let poster: EventPoster

    private enum State {
        case idle
        /// One finger down, not yet a tap, drag or hold.
        case pending(id: Int, start: CGPoint, last: CGPoint, since: Date)
        case dragging(id: Int, last: CGPoint)
        /// Long press fired; ignore until all fingers lift.
        case consumed
        case twoFinger(TwoFinger)
    }

    private enum TwoFingerMode { case undecided, scrolling, pinching, rotating }

    private struct TwoFinger {
        var start: CGPoint
        var last: CGPoint
        var since: Date
        var mode: TwoFingerMode = .undecided
        var startSpread: CGFloat
        var lastSpread: CGFloat
        var startAngle: Double
        var lastAngle: Double
    }

    private var state: State = .idle
    /// A recognised corner swipe fires when the finger lifts: while a
    /// finger is on the glass macOS may count the touchscreen as a held
    /// button, and hot corners don't fire while a button is held.
    private var cornerOnLift: Corner?
    private var longPressWork: DispatchWorkItem?
    private var lastTapAt: Date = .distantPast
    private var lastTapPoint: CGPoint = .zero
    private var tapCount = 0

    init(poster: EventPoster) {
        self.poster = poster
    }

    /// `points` maps contact ID to its position in global display points.
    func update(_ points: [Int: CGPoint]) {
        switch state {
        case .idle:
            if points.count == 1, let (id, p) = points.first {
                // Inside a corner zone the pointer waits for the decision:
                // moving it to the corner pixel now would fire the hot corner
                // once on touch-down and again (closing it) on the swipe.
                if case .corner = startZone(p) {} else { poster.move(to: p) }
                state = .pending(id: id, start: p, last: p, since: clock())
                let b = screenBounds
                if p.y > b.maxY - b.height * 0.15 || (min(p.x - b.minX, b.maxX - p.x) < 250 && min(p.y - b.minY, b.maxY - p.y) < 250) {
                    trace?("touch down at \(fmt(p)), zone \(startZone(p))")
                }
                scheduleLongPress(at: p)
            } else if points.count >= 2 {
                state = beginTwoFinger(points, since: clock())
            }

        case let .pending(id, start, last, since):
            if points.isEmpty {
                cancelLongPress()
                let zone = startZone(start)
                if zone != .none && distance(last, start) > settings.tapSlop {
                    // A quick flick that lifted before the decision point:
                    // judge it on what we saw, and never turn it into a click
                    // (that could hit a window's close button).
                    let fired = edgeSwipe(zone: zone, from: start, to: last, since: since)
                    trace?("lifted early at \(fmt(last)) from \(fmt(start)), \(fired ? "swipe fired" : "ignored")")
                    fireCornerIfPending()
                } else {
                    tap(at: start)
                }
                state = .idle
            } else if points.count >= 2 {
                cancelLongPress()
                state = beginTwoFinger(points, since: since)
            } else if let p = points[id] {
                let zone = startZone(start)
                if zone != .none && distance(p, start) <= settings.edgeSwipeDistance {
                    // Near an edge: wait for a clearer direction before
                    // committing to a drag.
                    state = .pending(id: id, start: start, last: p, since: since)
                } else if zone != .none, edgeSwipe(zone: zone, from: start, to: p, since: since) {
                    cancelLongPress()
                    state = .consumed
                } else if distance(p, start) > settings.tapSlop {
                    cancelLongPress()
                    poster.leftDown(at: start)
                    poster.leftDrag(to: p)
                    state = .dragging(id: id, last: p)
                } else {
                    state = .pending(id: id, start: start, last: p, since: since)
                }
            } else {
                // Finger ID changed (controller re-numbered); restart.
                cancelLongPress()
                state = .idle
                update(points)
            }

        case let .dragging(id, last):
            if let p = points[id] {
                if p != last { poster.leftDrag(to: p) }
                state = .dragging(id: id, last: p)
            } else {
                poster.leftUp(at: last)
                state = points.isEmpty ? .idle : .consumed
            }

        case .consumed:
            if points.isEmpty {
                state = .idle
                fireCornerIfPending()
            }

        case var .twoFinger(g):
            if points.count >= 2 {
                let c = centroid(points)
                let sp = spread(points, around: c)
                let ang = angle(points)
                switch g.mode {
                case .undecided:
                    let moved = distance(c, g.start)
                    let stretched = abs(sp - g.startSpread)
                    let turn = Self.angleDelta(ang, g.startAngle)
                    // Distance the fingertips travelled around the centre, to
                    // compare a twist with a stretch or a slide.
                    let arc = abs(turn) * .pi / 180 * sp
                    if settings.rotate, abs(turn) > settings.rotateThreshold, arc > stretched, arc > moved {
                        poster.rotate(0, phase: .began)
                        poster.rotate(-turn, phase: .changed)
                        g.mode = .rotating
                    } else if settings.pinch, stretched > settings.pinchThreshold, stretched > moved, stretched >= arc, g.startSpread > 0 {
                        // Hand over everything since touch-down, so no zoom is lost.
                        poster.magnify(0, phase: .began)
                        poster.magnify(Double(sp / g.startSpread - 1) * settings.pinchScale, phase: .changed)
                        g.mode = .pinching
                    } else if moved > settings.tapSlop {
                        let dx = Double(c.x - g.start.x) * settings.scrollScale
                        let dy = Double(c.y - g.start.y) * settings.scrollScale
                        poster.scroll(dx: dx, dy: dy, phase: .began)
                        g.mode = .scrolling
                    }
                case .scrolling:
                    let dx = Double(c.x - g.last.x) * settings.scrollScale
                    let dy = Double(c.y - g.last.y) * settings.scrollScale
                    if dx != 0 || dy != 0 { poster.scroll(dx: dx, dy: dy, phase: .changed) }
                case .pinching:
                    if g.lastSpread > 0, sp != g.lastSpread {
                        poster.magnify(Double(sp / g.lastSpread - 1) * settings.pinchScale, phase: .changed)
                    }
                case .rotating:
                    let d = Self.angleDelta(ang, g.lastAngle)
                    if d != 0 { poster.rotate(-d, phase: .changed) }
                }
                g.last = c
                g.lastSpread = sp
                g.lastAngle = ang
                state = .twoFinger(g)
            } else {
                switch g.mode {
                case .scrolling: poster.scroll(dx: 0, dy: 0, phase: .ended)
                case .pinching: poster.magnify(0, phase: .ended)
                case .rotating: poster.rotate(0, phase: .ended)
                case .undecided:
                    if clock().timeIntervalSince(g.since) < settings.longPressDelay {
                        poster.rightClick(at: g.start)
                    }
                }
                // Wait for every finger to lift before starting anything new.
                state = points.isEmpty ? .idle : .consumed
            }
        }
    }

    private func startZone(_ p: CGPoint) -> StartZone {
        let b = screenBounds
        guard !b.isEmpty else { return .none }
        let left = p.x - b.minX, right = b.maxX - p.x, top = p.y - b.minY, bottom = b.maxY - p.y
        let c = settings.cornerZone
        if settings.cornerSwipes {
            if left <= c && top <= c { return .corner(.topLeft) }
            if right <= c && top <= c { return .corner(.topRight) }
            if left <= c && bottom <= c { return .corner(.bottomLeft) }
            if right <= c && bottom <= c { return .corner(.bottomRight) }
        }
        if settings.dockSwipe && bottom <= settings.edgeZone { return .bottomEdge }
        return .none
    }

    /// Runs the swipe if the movement from `start` to `p` matches the zone.
    /// Returns false when it doesn't, so the touch becomes a normal drag.
    private func edgeSwipe(zone: StartZone, from start: CGPoint, to p: CGPoint, since: Date) -> Bool {
        let elapsed = clock().timeIntervalSince(since)
        let fired = edgeSwipeMatch(zone: zone, from: start, to: p, elapsed: elapsed)
        trace?("\(zone) start \(fmt(start)) -> \(fmt(p)) in \(Int(elapsed * 1000)) ms: \(fired ? "swipe" : "not a swipe, normal drag"); finger down, \(Self.buttonStates())")
        return fired
    }

    private func edgeSwipeMatch(zone: StartZone, from start: CGPoint, to p: CGPoint, elapsed: TimeInterval) -> Bool {
        guard elapsed <= settings.swipeMaxDuration else { return false }
        let dx = p.x - start.x, dy = p.y - start.y
        let upward = dy < 0 && abs(dy) > 2 * abs(dx)

        if case let .corner(corner) = zone {
            let b = screenBounds
            let fromSide = start.x - b.minX <= settings.sideEntry || b.maxX - start.x <= settings.sideEntry
            // A steep swipe up from the bottom edge of a bottom corner is
            // for the Dock, unless the finger came in from the side edge.
            if settings.dockSwipe, corner == .bottomLeft || corner == .bottomRight, upward,
               !fromSide, b.maxY - start.y <= settings.edgeZone {
                revealDock(x: start.x)
                return true
            }
            // Inward direction for each corner (screen y grows downward).
            let (sx, sy): (CGFloat, CGFloat) = switch corner {
            case .topLeft: (1, 1)
            case .topRight: (-1, 1)
            case .bottomLeft: (1, -1)
            case .bottomRight: (-1, -1)
            }
            let ix = dx * sx, iy = dy * sy
            // Anything heading into the screen counts: diagonally, straight
            // in from the side, or straight down/up from the top/bottom.
            // Only movement that points back out of the corner is refused.
            let inward = max(ix, iy)
            if inward > 0, min(ix, iy) >= -inward {
                cornerOnLift = corner
                return true
            }
            return false
        }
        if zone == .bottomEdge, upward {
            revealDock(x: start.x)
            return true
        }
        return false
    }

    private func fireCornerIfPending() {
        guard let corner = cornerOnLift else { return }
        cornerOnLift = nil
        let key: HotCorners.Corner = switch corner {
        case .topLeft: .tl
        case .topRight: .tr
        case .bottomLeft: .bl
        case .bottomRight: .br
        }
        if let handler = hotCornerHandler, handler(key) { return }
        triggerHotCorner(corner)
    }

    private static func buttonStates() -> String {
        let hid = CGEventSource.buttonState(.hidSystemState, button: .left)
        let session = CGEventSource.buttonState(.combinedSessionState, button: .left)
        return "left button held: hid=\(hid) session=\(session)"
    }

    /// Puts the pointer on the corner pixel. macOS fires the hot corner set
    /// in System Settings (including any modifier-key requirement) when the
    /// pointer arrives there, the same as with a mouse. A corner shared with
    /// another display may let the pointer slip across instead.
    private func triggerHotCorner(_ corner: Corner) {
        let b = screenBounds
        let x = (corner == .topLeft || corner == .bottomLeft) ? b.minX : b.maxX - 1
        let y = (corner == .topLeft || corner == .topRight) ? b.minY : b.maxY - 1
        let inX: CGFloat = x == b.minX ? 40 : -40
        let inY: CGFloat = y == b.minY ? 40 : -40
        let before = trace == nil ? 0 : Self.dockWindowCount()
        poster.move(to: CGPoint(x: x + inX, y: y + inY))
        poster.move(to: CGPoint(x: x, y: y))
        if trace != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                let after = Self.dockWindowCount()
                let at = CGEvent(source: nil)?.location ?? .zero
                self?.trace?("hot corner \(corner) (fired after lift, \(Self.buttonStates())): Dock windows \(before) -> \(after) (\(before == after ? "NO CHANGE" : "toggled")), pointer now (\(Int(at.x)),\(Int(at.y)))")
            }
        }
    }

    /// On-screen windows owned by the Dock: rises when Mission Control or
    /// App Exposé opens. Used only to log whether a hot corner took effect.
    static func dockWindowCount() -> Int {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.filter { ($0[kCGWindowOwnerName as String] as? String) == "Dock" }.count
    }

    /// Puts the pointer on the bottom edge, where an auto-hidden Dock
    /// appears. It stays there so the Dock stays open for the next tap.
    private func revealDock(x: CGFloat) {
        let b = screenBounds
        let cx = min(max(x, b.minX + 1), b.maxX - 2)
        poster.move(to: CGPoint(x: cx, y: b.maxY - 4))
        poster.move(to: CGPoint(x: cx, y: b.maxY - 1))
    }

    private func tap(at p: CGPoint) {
        let now = Date()
        if now.timeIntervalSince(lastTapAt) < settings.multiTapInterval,
           distance(p, lastTapPoint) < settings.multiTapRadius {
            tapCount = min(tapCount + 1, 3)
        } else {
            tapCount = 1
        }
        lastTapAt = now
        lastTapPoint = p
        poster.click(at: p, clickCount: tapCount)
    }

    private func scheduleLongPress(at p: CGPoint) {
        cancelLongPress()
        let work = DispatchWorkItem { [weak self] in
            guard let self, case let .pending(_, start, _, _) = self.state else { return }
            self.poster.rightClick(at: start)
            self.state = .consumed
        }
        longPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.longPressDelay, execute: work)
    }

    private func cancelLongPress() {
        longPressWork?.cancel()
        longPressWork = nil
    }

    private func fmt(_ p: CGPoint) -> String {
        "(\(Int(p.x)),\(Int(p.y)))"
    }

    /// Starts a two-finger gesture and puts the pointer between the fingers,
    /// so scrolling and zooming go to the window being touched.
    private func beginTwoFinger(_ points: [Int: CGPoint], since: Date) -> State {
        let c = centroid(points)
        poster.move(to: c)
        let sp = spread(points, around: c)
        let a = angle(points)
        return .twoFinger(TwoFinger(start: c, last: c, since: since, startSpread: sp, lastSpread: sp,
                                    startAngle: a, lastAngle: a))
    }

    /// Angle in degrees of the line between the two lowest-numbered fingers,
    /// in screen coordinates (y down, so clockwise on screen is positive).
    private func angle(_ points: [Int: CGPoint]) -> Double {
        let ids = points.keys.sorted()
        guard ids.count >= 2, let a = points[ids[0]], let b = points[ids[1]] else { return 0 }
        return atan2(Double(b.y - a.y), Double(b.x - a.x)) * 180 / .pi
    }

    /// a - b in degrees, wrapped into -180...180.
    static func angleDelta(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Average distance of the fingers from their centre.
    private func spread(_ points: [Int: CGPoint], around c: CGPoint) -> CGFloat {
        guard !points.isEmpty else { return 0 }
        return points.values.reduce(0) { $0 + distance($1, c) } / CGFloat(points.count)
    }

    private func centroid(_ points: [Int: CGPoint]) -> CGPoint {
        let n = CGFloat(points.count)
        let sum = points.values.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / n, y: sum.y / n)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
