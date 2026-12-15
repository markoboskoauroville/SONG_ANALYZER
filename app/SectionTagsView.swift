// SECTION TAGS (v9), drawn: one module for the section bar, the zoomed lane, the overview and the library cards.
import SwiftUI
import AppKit

enum TagText {
    private static var cache: [String: CGFloat] = [:]        // main thread only (drawing)
    /// the real width of a text in the system font, not an estimate
    static func width(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        let k = "\(size)|\(weight.rawValue)|\(s)"
        if let w = cache[k] { return w }
        let w = (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
        if cache.count > 4000 { cache = [:] }
        cache[k] = w
        return w
    }
}

/// a section ready for its tags: the counts are made once, by SectionCount
struct TagSection {
    let sec: Sec
    let beats: Int
    let bars: Int
    /// djay's chip label is sometimes empty or read badly off the screen; the name is always whole
    var name: String { sec.name }
    var number: String {
        switch PaletteStore.shared.lengthUnit { case "bars": return "\(bars)"; case "beats": return "\(beats)"; default: return "" }
    }
    var detail: String { SectionTag.detail(beats: beats, bars: bars, start: sec.start, end: sec.end) }
    var spoken: String { "\(name), \(detail)" }
}

struct TagStyle {
    var nameY: CGFloat
    var nameH: CGFloat
    var nameSize: CGFloat
    var numY: CGFloat
    var numH: CGFloat
    var numSize: CGFloat
    var gap: CGFloat = 3
    var pad: CGFloat = 5
    var fill = true                 // the tag covers its section (overview) or only its text (zoomed lane)
    var radius: CGFloat = 3
}

/// draws both rows; `selected` sections are lit
func drawSectionTags(_ ctx: GraphicsContext, _ secs: [TagSection], width: CGFloat, style st: TagStyle, x: (Double) -> CGFloat,
                     selected: ClosedRange<Int>? = nil, ring: Color = .white) {
    let items = secs.map { SectionTag.Item(name: $0.name, number: $0.number, x0: x($0.sec.start), x1: x($0.sec.end)) }
    // measured bold: a selected tag is bold and must not change its form
    let fits = SectionTag.fit(items, visible: width, gap: st.gap, pad: st.pad, fill: st.fill,
                              measureName: { TagText.width($0, st.nameSize, .bold) }, measureNumber: { TagText.width($0, st.numSize, .bold) })
    for (i, f) in fits.enumerated() {
        guard let f else { continue }
        let sc = secs[i].sec, on = selected?.contains(i) == true
        let bg = on ? DJ.bright(sc) : DJ.chipBg(sc)
        let fg = on ? DJ.readable(.black, on: bg) : DJ.chipText(sc)
        func tag(_ y: CGFloat, _ h: CGFloat, _ w: CGFloat, _ text: String, _ size: CGFloat, _ weight: Font.Weight) {
            let r = CGRect(x: f.x, y: y, width: w, height: h)
            let p = Path(roundedRect: r, cornerRadius: min(st.radius, w / 2))
            // an empty tag is the bright colour itself, so a narrow section stays visible
            ctx.fill(p, with: .color(text.isEmpty && !st.fill ? DJ.bright(sc) : (text.isEmpty && w < 12 ? DJ.bright(sc).opacity(0.75) : bg)))
            if on { ctx.stroke(p, with: .color(ring), lineWidth: 1.5) }
            else if !st.fill, !text.isEmpty { ctx.stroke(p, with: .color(DJ.bright(sc).opacity(0.7)), lineWidth: 1) }
            if !text.isEmpty { ctx.draw(Text(text).font(.system(size: size, weight: weight)).foregroundColor(fg), at: CGPoint(x: r.minX + st.pad, y: r.midY), anchor: .leading) }
        }
        tag(st.nameY, st.nameH, f.nameWidth, f.name, st.nameSize, on ? .bold : .medium)
        if !items[i].number.isEmpty, st.fill || !f.number.isEmpty { tag(st.numY, st.numH, f.numberWidth, f.number, st.numSize, on ? .bold : .regular) }
    }
}

// ---------------------------------------------------------------- the hover label
struct TagHoverInfo: Equatable {
    var title: String
    var detail: String
    var colour: Color
    var pointerX: CGFloat       // in the host's space
    var row: CGRect             // the drawing the pointer is in, in the host's space
}
struct TagHoverKey: PreferenceKey {
    static var defaultValue: TagHoverInfo?
    static func reduce(value: inout TagHoverInfo?, nextValue: () -> TagHoverInfo?) { value = value ?? nextValue() }
}
extension TagSection {
    func hover(at x: CGFloat, frame: CGRect) -> TagHoverInfo {
        TagHoverInfo(title: name, detail: detail, colour: DJ.bright(sec), pointerX: frame.minX + x, row: frame)
    }
}
extension View {
    /// the area whose section drawings show their hover label inside it (at once, and never in the way of the mouse)
    func sectionHoverHost() -> some View {
        coordinateSpace(name: "tagHost")
            .overlayPreferenceValue(TagHoverKey.self) { info in
                GeometryReader { g in
                    if let i = info { TagHoverLabel(info: i, bounds: CGRect(origin: .zero, size: g.size)) }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}
struct TagHoverLabel: View {
    let info: TagHoverInfo
    let bounds: CGRect
    var body: some View {
        // the size is measured with the same fonts it is drawn with, so the label is placed right in its first frame
        let w = max(TagText.width(info.title, 15, .bold), TagText.width(info.detail, 12, .medium)).rounded(.up) + 30
        let size = CGSize(width: w, height: 48)
        let p = SectionTag.place(size, pointerX: info.pointerX, row: info.row, in: bounds)
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(info.colour).frame(width: 4, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Text(info.detail).font(.system(size: 12, weight: .medium)).foregroundColor(Color(white: 0.85))
            }
            .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(width: size.width, height: size.height)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.09)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(info.colour, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
        .offset(x: p.x, y: p.y)
    }
}

/// VoiceOver: one element per section with the same words as the hover label; pressing it does what a click does
struct TagAccessibility: View {
    let secs: [TagSection]
    let duration: Double
    let press: (Int) -> Void
    var body: some View {
        GeometryReader { g in
            ForEach(Array(secs.enumerated()), id: \.offset) { i, s in
                let a = CGFloat(s.sec.start / max(0.001, duration)) * g.size.width
                let b = CGFloat(s.sec.end / max(0.001, duration)) * g.size.width
                Rectangle().frame(width: max(1, b - a), height: g.size.height).position(x: (a + b) / 2, y: g.size.height / 2)
                    .accessibilityElement().accessibilityLabel(s.spoken).accessibilityAddTraits(.isButton)
                    .accessibilityAction { press(i) }
            }
        }
    }
}
