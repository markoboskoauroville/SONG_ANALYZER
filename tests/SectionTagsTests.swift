// Run by build.sh on the build machine, before the app is compiled: swiftc app/SectionTags.swift tests/SectionTagsTests.swift
import Foundation
import AppKit

@main struct SectionTagsTests {
    static var failed = 0, passed = 0
    static func check(_ ok: Bool, _ what: @autoclosure () -> String) { if ok { passed += 1 } else { failed += 1; print("FAIL \(what())") } }
    static func w(_ s: String, _ size: CGFloat) -> CGFloat { (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold)]).width }

    static func main() {
        names(); steps(); sweep(); counts(); label()
        print("section tags: \(passed) checks passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    static func names() {
        check(SectionTag.short("Break") == "Brk", "short Break")
        check(SectionTag.short("Chorus 2") == "Cho 2", "short Chorus 2")
        check(SectionTag.short("Pre-Chorus") == "Pre", "short Pre-Chorus")
        check(SectionTag.short("Solo") == "Solo", "a four-letter name stays whole")
        check(SectionTag.short("Interlude") == "Int", "an unknown name takes three letters")
        check(SectionTag.letter("Outro") == "O" && SectionTag.letter("") == "", "first letter")
    }

    /// growing room: only tag -> letter -> short -> full, never back, every step reached
    static func steps() {
        for n in ["Intro", "Verse", "Pre-Chorus", "Chorus", "Instrumental", "Buildup", "Drop", "Break", "Outro"] {
            var last = SectionTag.Form.bare.rawValue, seen = Set<Int>()
            for r in 0...200 {
                let (f, t, width) = SectionTag.name(n, room: CGFloat(r), pad: 5) { w($0, 13) }
                check(f.rawValue <= last, "\(n) at \(r) went back to a shorter form")
                check(width <= CGFloat(r), "\(n) at \(r): \(t) is wider than its room")
                check([n, SectionTag.short(n), SectionTag.letter(n), ""].contains(t), "\(n) at \(r): cut in the middle (\(t))")
                last = f.rawValue; seen.insert(last)
            }
            check(seen == [0, 1, 2, 3], "\(n): steps seen \(seen.sorted())")
        }
    }

    /// songs of every shape at every zoom: no overlap, nothing outside, nothing lost, numbers whole
    static func sweep() {
        var g = SystemRandomNumberGenerator()
        let kinds = ["Intro", "Verse", "Pre-Chorus", "Chorus", "Break", "Buildup", "Drop", "Outro", "Trim"]
        for round in 0..<300 {
            var t = 0.0, secs: [(String, Double, Double)] = []
            for _ in 0..<Int.random(in: 1...38, using: &g) { let d = Double.random(in: 0.05...40, using: &g); secs.append((kinds.randomElement(using: &g)!, t, t + d)); t += d }
            let W = CGFloat.random(in: 300...2400, using: &g)
            let fill = round % 2 == 0
            let span = fill ? t : Double.random(in: 3...120, using: &g), t0 = fill ? 0 : Double.random(in: -span / 2...max(1, t - span / 2), using: &g)
            func x(_ v: Double) -> CGFloat { CGFloat((v - t0) / span) * W }
            let items = secs.map { SectionTag.Item(name: $0.0, number: "\(Int(($0.2 - $0.1) * 2))", x0: x($0.1), x1: x($0.2)) }
            let out = SectionTag.fit(items, visible: W, gap: 3, pad: 5, fill: fill, measureName: { w($0, 13) }, measureNumber: { w($0, 12) })
            var end: CGFloat = -1
            for (i, f) in out.enumerated() {
                let inView = items[i].x1 > 0 && items[i].x0 < W
                check((f != nil) == inView, "a section in view has no tag, or one out of view has (\(i))")
                guard let f else { continue }
                check(f.nameWidth > 0 && f.numberWidth > 0, "a tag vanished")
                check(f.x == max(0, items[i].x0), "not at the section's left edge")
                check(f.x >= end - 0.001, "overlaps its neighbour")
                end = f.x + max(f.nameWidth, f.numberWidth)
                check(end <= min(W, items[i].x1) + 0.001, "leaves its section")
                check(f.number.isEmpty || f.number == items[i].number, "a cut number")
                if !f.name.isEmpty { check(w(f.name, 13) + 10 <= f.nameWidth + 1, "name wider than its tag") }
                if !f.number.isEmpty { check(w(f.number, 12) + 10 <= f.numberWidth + 1, "number wider than its tag") }
            }
        }
        // a long number beside a name: the name does not know about it (what v8 got wrong)
        let one = SectionTag.fit([.init(name: "Break", number: "1000000", x0: 0, x1: 60)], visible: 60, gap: 3, pad: 5, fill: true,
                                 measureName: { w($0, 13) }, measureNumber: { w($0, 12) })[0]
        check(one?.name == "Break" && one?.number == "", "the number pushed the name away")
    }

    static func counts() {
        let beats = (0..<64).map { 0.5 + Double($0) * 0.5 }, downs = stride(from: 0, to: 64, by: 4).map { beats[$0] }
        func c(_ a: Double, _ b: Double) -> Int { SectionCount.beats(start: a, end: b, beats: beats, downbeats: downs, bpm: 120) }
        check(c(0.5, 16.5) == 32, "32 beats")
        check(c(0.51, 16.49) == 32, "a boundary a little off the beat")
        check(c(2.5, 8.0) == 11, "a section off the bar line has its real 11 beats, not 12")
        check(SectionCount.bars(start: 2.5, end: 8.0, downbeats: downs, bpm: 120) == 3, "3 bars begun")
        // neighbours share no beat and lose none
        for _ in 0..<500 {
            let a = Double.random(in: 0...10), b = Double.random(in: 11...20), d = Double.random(in: 21...32)
            check(c(a, b) + c(b, d) == c(a, d), "beats lost or counted twice at a boundary")
        }
        for start in [2.48, 2.5, 2.51] {
            let l = { (t: Double) in SectionCount.left(at: t, end: 8, beats: beats, total: c(start, 8)) }
            check(l(start) == 11, "the display begins a section with its whole count (\(l(start)))")
            check(l(3.2) == 10 && l(7.5) == 1 && l(7.99) == 1, "and ends on 1")
        }
        check(SectionCount.beats(start: 0, end: 8, beats: [], downbeats: [], bpm: 120) == 16, "no beats: four per bar")
    }

    static func label() {
        check(SectionTag.detail(beats: 11, bars: 3, start: 155.641, end: 161.25) == "11 beats · 3 bars · 2:35.64 – 2:41.25", SectionTag.detail(beats: 11, bars: 3, start: 155.641, end: 161.25))
        check(SectionTag.detail(beats: 1, bars: 1, start: 59.999, end: 60) == "1 beat · 1 bar · 1:00.00 – 1:00.00", "rounding and one beat")
        let box = CGRect(x: 0, y: 0, width: 700, height: 400), size = CGSize(width: 260, height: 48)
        for (row, below) in [(CGRect(x: 0, y: 26, width: 700, height: 40), true), (CGRect(x: 12, y: 280, width: 500, height: 118), false)] {
            for px in stride(from: CGFloat(0), through: 700, by: 5) {
                let p = SectionTag.place(size, pointerX: px, row: row, in: box)
                check(box.contains(CGRect(origin: p, size: size)), "the label leaves the window at \(px)")
                check(below ? p.y >= row.maxY : p.y + size.height <= row.minY, "the label covers what it describes")
            }
        }
    }
}
