// SNAP (v6). Marko, 15.12.2026: "Our playback engine needs to have snap feature. It means when I click anywhere in the song it
// jumps to the nearest beginning of section, beginning of beat, beginning of phrase inside the section. Depends of which level is
// the snap adjusted. And snapping is adjusted same as Ableton Live. In the upper left corner there is a drop down menu."
// Levels like Ableton's grid menu: Off · Section · Phrase · Bar · Beat · 1/2 beat · 1/4 beat. ⌘4 switches snap off and back
// (Ableton's key); holding ⌘ while clicking skips it for that click. The grid is djay's when the sidecar has
// beatgrid.downbeats_djay / beats_djay, else ours. Phrase = every 8 bars inside a section whose bar count divides by 8, else
// every 4, counted from the section's first bar.
import Foundation
import AppKit

enum Snap {
    static let levels = ["Off", "Section", "Phrase", "Bar", "Beat", "1/2 beat", "1/4 beat"]

    /// every boundary of a level, sorted
    static func points(_ level: String, sections: [Sec], downbeats: [Double], beats: [Double], duration: Double) -> [Double] {
        var b = beats
        if b.isEmpty, downbeats.count > 1 {           // no beats: four per bar between the downbeats
            for i in 0..<(downbeats.count - 1) {
                let d0 = downbeats[i], d1 = downbeats[i + 1]
                for q in 0..<4 { b.append(d0 + Double(q) * (d1 - d0) / 4) }
            }
            b.append(downbeats.last!)
        }
        var out: [Double]
        switch level {
        case "Section":
            out = sections.map { $0.start }
        case "Phrase":
            out = sections.map { $0.start }
            for s in sections {
                let inside = downbeats.filter { $0 >= s.start - 0.05 && $0 < s.end - 0.05 }
                guard !inside.isEmpty else { continue }
                let L = inside.count % 8 == 0 ? 8 : 4
                for (i, d) in inside.enumerated() where i % L == 0 { out.append(d) }
            }
            if sections.isEmpty { out = downbeats.enumerated().filter { $0.offset % 4 == 0 }.map { $0.element } }
        case "Bar":
            out = downbeats
        case "Beat":
            out = b
        case "1/2 beat", "1/4 beat":
            let k = level == "1/2 beat" ? 2 : 4
            out = []
            for i in 0..<max(0, b.count - 1) {
                for q in 0..<k { out.append(b[i] + Double(q) * (b[i + 1] - b[i]) / Double(k)) }
            }
            if let l = b.last { out.append(l) }
        default:
            return []
        }
        out.append(0)
        return Array(Set(out.filter { $0 >= 0 && $0 <= max(duration, 0.001) })).sorted()
    }

    /// the nearest boundary to t (binary search)
    static func nearest(_ t: Double, in pts: [Double]) -> Double {
        guard !pts.isEmpty else { return t }
        var lo = 0, hi = pts.count - 1
        while lo < hi { let m = (lo + hi) / 2; if pts[m] < t { lo = m + 1 } else { hi = m } }
        let c = pts[lo]
        if lo > 0, abs(pts[lo - 1] - t) <= abs(c - t) { return pts[lo - 1] }
        return c
    }

    /// the first boundary at or after t (for "jump at the next beat / bar")
    static func next(_ t: Double, in pts: [Double]) -> Double? { pts.first { $0 >= t } }

    /// ⌘ held: this click is not snapped (as in Ableton)
    static var bypass: Bool { NSEvent.modifierFlags.contains(.command) }
    static var shiftHeld: Bool { NSEvent.modifierFlags.contains(.shift) }
}
