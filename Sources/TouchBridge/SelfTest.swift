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

    return ok
}
