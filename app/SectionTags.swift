// SECTION TAGS (v9): the rules, without any drawing (tests/SectionTagsTests.swift runs them on the build machine).
// Two rows: the NAME tag above the waveform, the NUMBER tag below it, both at the section's left edge, both in its colour.
// Too narrow: the name goes full -> short -> first letter -> only the coloured tag; the number is whole or absent.
// Hovering a section shows the complete name, beats, bars and time, whatever the zoom.
// One counting function for the deck, the overview and the library.
import Foundation
import CoreGraphics

enum SectionCount {
    static let slack = 0.03          // a beat this close before a boundary belongs to the section that starts there
    static let barSlack = 0.05

    static func bars(start: Double, end: Double, downbeats: [Double], bpm: Double?) -> Int {
        let n = downbeats.filter { $0 >= start - barSlack && $0 < end - barSlack }.count
        if n > 0 { return n }
        if let b = bpm, b > 0 { return max(1, Int(((end - start) / (240 / b)).rounded())) }
        return 0
    }
    /// the real beats of the grid inside the section; only a song without beats falls back to four per bar
    static func beats(start: Double, end: Double, beats: [Double], downbeats: [Double], bpm: Double?) -> Int {
        let n = beats.filter { $0 >= start - slack && $0 < end - slack }.count
        return n > 0 ? n : bars(start: start, end: end, downbeats: downbeats, bpm: bpm) * 4
    }
    /// beats still to come until the section's end, the one sounding now included: the whole count at its start, 1 on its
    /// last beat. Never more than the section has (a section may start a hair before its first beat).
    static func left(at t: Double, end: Double, beats: [Double], total: Int) -> Int {
        max(1, min(max(1, total), beats.filter { $0 > t + 0.0005 && $0 < end - slack }.count + 1))
    }
}

enum SectionTag {
    enum Form: Int { case full = 0, short, letter, bare }

    struct Item { var name: String; var number: String; var x0: CGFloat; var x1: CGFloat }
    /// one section's two tags: what each prints and how wide it is ("" = nothing printed)
    struct Fit: Equatable {
        var form: Form
        var name: String
        var x: CGFloat
        var nameWidth: CGFloat
        var number: String
        var numberWidth: CGFloat
    }

    private static let shorts: [String: String] = [
        "intro": "Int", "verse": "Vrs", "pre-chorus": "Pre", "chorus": "Cho", "post-chorus": "Post", "bridge": "Brg", "instrumental": "Inst",
        "buildup": "Bld", "build": "Bld", "drop": "Drp", "groove": "Grv", "breakdown": "Brk", "break": "Brk", "outro": "Out", "trim": "Trm"]

    /// "Chorus 2" -> ("Chorus", "2")
    private static func split(_ name: String) -> (String, String) {
        let p = name.split(separator: " ").map(String.init)
        if p.count > 1, let l = p.last, Int(l) != nil { return (p.dropLast().joined(separator: " "), l) }
        return (name, "")
    }
    static func short(_ name: String) -> String {
        let (word, n) = split(name)
        let s = shorts[word.lowercased()] ?? (word.count <= 4 ? word : String(word.prefix(3)))
        return n.isEmpty ? s : "\(s) \(n)"
    }
    static func letter(_ name: String) -> String { String(name.prefix(1)).uppercased() }

    /// the longest form of the name that fits, whole, in `room`
    static func name(_ name: String, room: CGFloat, pad: CGFloat, measure: (String) -> CGFloat) -> (Form, String, CGFloat) {
        for (form, text) in [(Form.full, name), (.short, short(name)), (.letter, letter(name))] where !text.isEmpty {
            let w = measure(text).rounded(.up) + 2 * pad
            if w <= room { return (form, text, w) }
        }
        return (.bare, "", max(0, room))
    }

    /// every section's tags. `visible` = the drawn width: a section that began left of it keeps its tag at the left edge
    /// while any of it is in view. A tag ends at least `gap` before the next section, so neighbours never touch.
    /// `fill` = the tag is as wide as its section (overview); else as wide as its text (zoomed lane).
    static func fit(_ items: [Item], visible: CGFloat, gap: CGFloat, pad: CGFloat, fill: Bool, bareWidth: CGFloat = 8,
                    measureName: (String) -> CGFloat, measureNumber: (String) -> CGFloat) -> [Fit?] {
        items.map { it in
            let a = max(0, it.x0), b = min(visible, it.x1)
            guard it.x1 > 0, it.x0 < visible, b > a else { return nil }
            let room = max(min(1, b - a), b - a - gap)        // even a hair-thin section leaves its colour
            let (form, text, w) = name(it.name, room: room, pad: pad, measure: measureName)
            let nw = it.number.isEmpty ? 0 : measureNumber(it.number).rounded(.up) + 2 * pad
            let fits = !it.number.isEmpty && nw <= room
            let bare = min(room, bareWidth)
            return Fit(form: form, name: text, x: a, nameWidth: fill ? room : (form == .bare ? bare : w),
                       number: fits ? it.number : "", numberWidth: fill ? room : (fits ? nw : bare))
        }
    }

    // ------------------------------------------------------------ the hover label
    static func time(_ t: Double) -> String {
        let c = Int((max(0, t) * 100).rounded())
        return String(format: "%d:%02d.%02d", c / 6000, (c / 100) % 60, c % 100)
    }
    static func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }
    static func detail(beats: Int, bars: Int, start: Double, end: Double) -> String {
        "\(plural(beats, "beat")) · \(plural(bars, "bar")) · \(time(start)) – \(time(end))"
    }
    /// where the label goes: centred on the pointer, above the row it describes (below when there is no room above),
    /// always whole inside `bounds`
    static func place(_ size: CGSize, pointerX: CGFloat, row: CGRect, in bounds: CGRect, margin: CGFloat = 4) -> CGPoint {
        let x = max(bounds.minX + margin, min(bounds.maxX - margin - size.width, pointerX - size.width / 2))
        var y = row.minY - margin - size.height
        if y < bounds.minY + margin { y = row.maxY + margin }
        y = max(bounds.minY + margin, min(bounds.maxY - margin - size.height, y))
        return CGPoint(x: x, y: y)
    }
}
