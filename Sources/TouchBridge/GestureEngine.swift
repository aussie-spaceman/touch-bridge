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
    }

    var settings = Settings()
    private let poster: EventPoster

    private enum State {
        case idle
        /// One finger down, not yet a tap, drag or hold.
        case pending(id: Int, start: CGPoint, last: CGPoint, since: Date)
        case dragging(id: Int, last: CGPoint)
        /// Long press fired; ignore until all fingers lift.
        case consumed
        case twoFinger(start: CGPoint, last: CGPoint, since: Date, scrolling: Bool)
    }

    private var state: State = .idle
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
                poster.move(to: p)
                state = .pending(id: id, start: p, last: p, since: Date())
                scheduleLongPress(at: p)
            } else if points.count >= 2 {
                let c = centroid(points)
                state = .twoFinger(start: c, last: c, since: Date(), scrolling: false)
            }

        case let .pending(id, start, _, since):
            if points.isEmpty {
                cancelLongPress()
                tap(at: start)
                state = .idle
            } else if points.count >= 2 {
                cancelLongPress()
                let c = centroid(points)
                state = .twoFinger(start: c, last: c, since: since, scrolling: false)
            } else if let p = points[id] {
                if distance(p, start) > settings.tapSlop {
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
            if points.isEmpty { state = .idle }

        case let .twoFinger(start, last, since, scrolling):
            if points.count >= 2 {
                let c = centroid(points)
                let movedEnough = scrolling || distance(c, start) > settings.tapSlop
                if movedEnough {
                    let dx = Double(c.x - last.x) * settings.scrollScale
                    let dy = Double(c.y - last.y) * settings.scrollScale
                    poster.scroll(dx: dx, dy: dy, phase: scrolling ? .changed : .began)
                    state = .twoFinger(start: start, last: c, since: since, scrolling: true)
                } else {
                    state = .twoFinger(start: start, last: last, since: since, scrolling: false)
                }
            } else {
                if scrolling {
                    poster.scroll(dx: 0, dy: 0, phase: .ended)
                } else if Date().timeIntervalSince(since) < settings.longPressDelay {
                    poster.rightClick(at: start)
                }
                // Wait for every finger to lift before starting anything new.
                state = points.isEmpty ? .idle : .consumed
            }
        }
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

    private func centroid(_ points: [Int: CGPoint]) -> CGPoint {
        let n = CGFloat(points.count)
        let sum = points.values.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / n, y: sum.y / n)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
