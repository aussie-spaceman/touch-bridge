import CoreGraphics
import Foundation

/// Builds a 54-byte report in the T272HUL layout and checks the parser.
func runSelfTest() -> Bool {
    func report(_ fingers: [(tip: Bool, id: Int, x: Int, y: Int)], count: Int, slots: Int = 10) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 1 + slots * 5 + 3)
        r[0] = 1
        for (i, f) in fingers.enumerated() {
            let b = 1 + i * 5
            r[b] = UInt8((f.id << 3) | (f.tip ? 1 : 0))
            r[b + 1] = UInt8(f.x & 0xff); r[b + 2] = UInt8(f.x >> 8)
            r[b + 3] = UInt8(f.y & 0xff); r[b + 4] = UInt8(f.y >> 8)
        }
        r[1 + slots * 5 + 2] = UInt8(count)
        return r
    }
    func parse(_ p: inout TouchReportParser, _ bytes: [UInt8]) -> [Contact]? {
        bytes.withUnsafeBufferPointer { p.parse($0) }
    }
    var ok = true
    func check(_ name: String, _ cond: Bool) { print("\(cond ? "PASS" : "FAIL")  \(name)"); ok = ok && cond }

    var p = TouchReportParser()
    check("54-byte report size", report([], count: 0).count == 54)
    check("one finger", parse(&p, report([(true, 3, 16384, 100)], count: 1)) == [Contact(id: 3, x: 16384, y: 100)])
    check("two fingers", parse(&p, report([(true, 0, 1, 2), (true, 1, 32767, 32767)], count: 2))
          == [Contact(id: 0, x: 1, y: 2), Contact(id: 1, x: 32767, y: 32767)])
    check("finger lifting (tip off) drops out", parse(&p, report([(false, 0, 1, 2), (true, 1, 5, 6)], count: 2))
          == [Contact(id: 1, x: 5, y: 6)])
    check("all lifted (count 0)", parse(&p, report([], count: 0)) == [])
    check("wrong report ID ignored", parse(&p, [2] + report([], count: 0).dropFirst()) == nil)

    // Hybrid mode: 3 contacts on a 2-slot controller across two reports.
    var h = TouchReportParser()
    check("hybrid part 1 waits", parse(&h, report([(true, 0, 1, 1), (true, 1, 2, 2)], count: 3, slots: 2)) == nil)
    check("hybrid part 2 completes", parse(&h, report([(true, 2, 3, 3)], count: 0, slots: 2))?.count == 3)

    // Gesture engine on a 2560x1440 screen, recording what it would post.
    final class Recorder: EventPoster {
        var log: [String] = []
        override func move(to p: CGPoint) { log.append("move \(Int(p.x)),\(Int(p.y))") }
        override func leftDown(at p: CGPoint, clickCount: Int = 1) { log.append("down") }
        override func leftDrag(to p: CGPoint) { log.append("drag") }
        override func leftUp(at p: CGPoint, clickCount: Int = 1) { log.append("up") }
        override func click(at p: CGPoint, clickCount: Int) { log.append("click") }
        override func rightClick(at p: CGPoint) { log.append("right") }
        override func scroll(dx: Double, dy: Double, phase: ScrollPhase) { log.append("scroll") }
        var zoom = 0.0
        override func magnify(_ amount: Double, phase: ScrollPhase) { log.append("magnify \(phase)"); zoom += amount }
        var turned = 0.0
        override func rotate(_ degrees: Double, phase: ScrollPhase) { log.append("rotate \(phase)"); turned += degrees }
    }
    func gesture(_ path: [CGPoint], step: TimeInterval = 0.016) -> [String] {
        let r = Recorder()
        let e = GestureEngine(poster: r)
        e.screenBounds = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        var t = Date(timeIntervalSinceReferenceDate: 0)
        e.clock = { t }
        for p in path { e.update([0: p]); t += step }
        e.update([:])
        return r.log
    }
    let swipeUp = gesture([CGPoint(x: 1200, y: 1430), CGPoint(x: 1202, y: 1400), CGPoint(x: 1203, y: 1350)])
    check("swipe up from bottom reveals Dock, no click", swipeUp.last == "move 1200,1439" && !swipeUp.contains("down") && !swipeUp.contains("click"))
    let corner = gesture([CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 45), CGPoint(x: 80, y: 90)])
    check("swipe in from top-left fires hot corner", corner.last == "move 0,0" && !corner.contains("down"))
    let cornerBL = gesture([CGPoint(x: 8, y: 1432), CGPoint(x: 50, y: 1390)])
    check("swipe in from bottom-left fires hot corner", cornerBL.last == "move 0,1439")
    let menuTap = gesture([CGPoint(x: 20, y: 12)])
    check("tap in a corner still clicks", menuTap.contains("click"))
    let sideways = gesture([CGPoint(x: 1200, y: 1430), CGPoint(x: 1260, y: 1428)])
    check("sideways along bottom edge is a drag", sideways.contains("down") && sideways.contains("up"))
    let wide = gesture([CGPoint(x: 120, y: 100), CGPoint(x: 150, y: 108)])
    check("shallow diagonal from 120pt into top-left fires", wide.last == "move 0,0")
    let slowTitleDrag = gesture([CGPoint(x: 100, y: 15), CGPoint(x: 105, y: 20), CGPoint(x: 160, y: 60)], step: 0.4)
    check("slow drag near top-left stays a drag", slowTitleDrag.contains("down") && !slowTitleDrag.contains("move 0,0"))
    let flick = gesture([CGPoint(x: 22, y: 14), CGPoint(x: 38, y: 28)])
    check("short flick from traffic lights never clicks", !flick.contains("click") && !flick.contains("down"))
    let offScreen = gesture([CGPoint(x: 1300, y: 1360), CGPoint(x: 1301, y: 1330)])
    check("swipe up starting 80pt above bottom reveals Dock", offScreen.last == "move 1300,1439")
    let slowUp = gesture([CGPoint(x: 1300, y: 1400), CGPoint(x: 1300, y: 1395), CGPoint(x: 1300, y: 1300)], step: 0.4)
    check("slow drag up from bottom area stays a drag", slowUp.contains("down"))
    let edgeUpRight = gesture([CGPoint(x: 0, y: 128), CGPoint(x: 26, y: 106)])
    check("in from left edge heading up still fires top-left", edgeUpRight.last == "move 0,0")
    let edgeDown = gesture([CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 29)])
    check("straight down from top-left corner fires", edgeDown.last == "move 0,0")
    let cornerDown = gesture([CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 25)])
    check("touch-down at the corner pixel does not move the pointer first", cornerDown.first == "move 40,40")
    let sideBL = gesture([CGPoint(x: 0, y: 1424), CGPoint(x: 8, y: 1400)])
    check("steep up from left edge at bottom-left is the hot corner", sideBL.last == "move 0,1439")
    let dockBL = gesture([CGPoint(x: 60, y: 1435), CGPoint(x: 62, y: 1405)])
    check("steep up from bottom edge at bottom-left is the Dock", dockBL.last == "move 60,1439")
    let outward = gesture([CGPoint(x: 50, y: 50), CGPoint(x: 20, y: 20)])
    check("moving back out of the corner is not a swipe", !outward.contains("move 0,0"))
    func twoFinger(_ frames: [(CGPoint, CGPoint)]) -> Recorder {
        let r = Recorder()
        let e = GestureEngine(poster: r)
        e.screenBounds = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        var t = Date(timeIntervalSinceReferenceDate: 0)
        e.clock = { t }
        for (a, b) in frames { e.update([0: a, 1: b]); t += 0.016 }
        e.update([:])
        return r
    }
    let spreadApart = twoFinger([(CGPoint(x: 1200, y: 700), CGPoint(x: 1300, y: 700)),
                                 (CGPoint(x: 1180, y: 700), CGPoint(x: 1320, y: 700)),
                                 (CGPoint(x: 1150, y: 700), CGPoint(x: 1350, y: 700))])
    check("spreading two fingers zooms in", spreadApart.log.contains("magnify began") && spreadApart.log.last == "magnify ended"
          && abs(spreadApart.zoom - 1.0) < 0.001 && !spreadApart.log.contains("scroll"))
    let together = twoFinger([(CGPoint(x: 1100, y: 700), CGPoint(x: 1400, y: 700)),
                              (CGPoint(x: 1150, y: 700), CGPoint(x: 1350, y: 700)),
                              (CGPoint(x: 1200, y: 700), CGPoint(x: 1300, y: 700))])
    check("pinching together zooms out", together.zoom < -0.6 && !together.log.contains("scroll"))
    let scrollDown = twoFinger([(CGPoint(x: 1200, y: 700), CGPoint(x: 1300, y: 700)),
                                (CGPoint(x: 1200, y: 730), CGPoint(x: 1300, y: 731)),
                                (CGPoint(x: 1200, y: 780), CGPoint(x: 1300, y: 780))])
    check("moving two fingers together scrolls, no zoom", scrollDown.log.contains("scroll") && !scrollDown.log.contains("magnify began"))
    check("two-finger gesture moves the pointer between the fingers", scrollDown.log.first == "move 1250,700")
    func around(_ deg: Double, r: Double = 100) -> (CGPoint, CGPoint) {
        let t = deg * .pi / 180, cx = 1250.0, cy = 700.0
        return (CGPoint(x: cx - r * cos(t), y: cy - r * sin(t)), CGPoint(x: cx + r * cos(t), y: cy + r * sin(t)))
    }
    // Screen y points down, so increasing the angle turns the fingers clockwise.
    let clockwise = twoFinger([around(0), around(10), around(20), around(30)])
    check("twisting clockwise rotates clockwise (negative)", abs(clockwise.turned + 30) < 0.01
          && clockwise.log.last == "rotate ended" && !clockwise.log.contains("magnify began") && !clockwise.log.contains("scroll"))
    let anti = twoFinger([around(0), around(-12), around(-25)])
    check("twisting anticlockwise rotates anticlockwise (positive)", abs(anti.turned - 25) < 0.01)
    let zoomNoTilt = twoFinger([around(0, r: 50), around(4, r: 70), around(6, r: 110)])
    check("pinching with a slight twist zooms without rotating", zoomNoTilt.log.contains("magnify began") && !zoomNoTilt.log.contains("rotate began"))
    check("angle wraps across 180", abs(GestureEngine.angleDelta(-175, 175) - 10) < 0.001)
    let twoTap = twoFinger([(CGPoint(x: 1200, y: 700), CGPoint(x: 1300, y: 700))])
    check("two-finger tap still right-clicks", twoTap.log.contains("right"))
    let middle = gesture([CGPoint(x: 1000, y: 700), CGPoint(x: 1050, y: 700)])
    check("drag in the middle still drags", middle.contains("down") && middle.contains("drag"))

    return ok
}
