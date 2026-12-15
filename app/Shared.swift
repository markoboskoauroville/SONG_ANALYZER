// Shared pieces copied from Plugin Cloning Desk (PLUGIN_CLONING_DESK_PRIVATE app/UI.swift and app/BenchUI.swift, 14.12.2026),
// one module everywhere: the colours C (from the SKIN, Look.swift), the fonts, BenchButton, FlowRows (bars that wrap, never
// cut off), BenchSplit + DividerHandle (our own draggable split, remembered), hosted(). Only the defaults prefix changed.
import AppKit
import SwiftUI

enum C {
    static var bg: Color { Look.bg }
    static var panel: Color { Look.panel }
    static var line: Color { Look.line }
    static var text: Color { Look.text }
    static var dim: Color { Look.muted }
    static var accent: Color { Look.accent }
    static var green: Color { Look.ok }
    static var amber: Color { Look.amber }
    static var red: Color { Look.bad }
    static var raised: Color { Look.raised }
    static var onAccent: Color { Look.onAccent }
}

func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w, design: .monospaced) }
func ui(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w) }

/// a bench button: lit when on, an orange ring for ~1 s when Fable pressed it
struct BenchButton: View {
    let label: String
    var on: Bool = false
    var color: Color = C.accent
    var flashing: Bool = false
    var big: Bool = false
    var enabled: Bool = true
    var widest: String? = nil        // the longest label this button can have: its width never changes
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack { if let w = widest { Text(w).hidden() }; Text(label) }
                .font(ui(big ? 20 : 13, .bold))
                .foregroundColor(on ? C.onAccent : (enabled ? C.text : C.dim))
                .lineLimit(1).fixedSize()                          // a label never breaks ("LISTE / N" in v17)
                .padding(.horizontal, big ? 26 : 12).padding(.vertical, big ? 12 : 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? color : C.raised))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(flashing ? Color.white : (on ? color : C.line), lineWidth: flashing ? 4 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .disabled(!enabled)
        .animation(.easeOut(duration: 0.15), value: flashing)
    }
}

// ---------------------------------------------------------------- v18: bars that wrap, never cut off
// Marko, 14.12.2026: "Please fix the narrow window of all these application tutorials." Until v17 the control bar and the
// transport scrolled sideways with no scroll bar, so LESSONS, RESET LAYOUT and ZOOM OUT were cut off in a narrow bench.
// Now each bar is a row of groups that wraps onto a second (third ...) row; the bar reports its height and the layout
// gives it that much room (BenchLayout.barHeight). Every control is visible at every width down to the minimum.

/// groups side by side, wrapping onto the next row when the width runs out; each row's items centred vertically
struct FlowRows: Layout {
    var hSpacing: CGFloat = 16
    var vSpacing: CGFloat = 8

    private func rows(_ subviews: Subviews, _ width: CGFloat) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0 && x + hSpacing + sz.width > width { out.append([]); x = 0 }
            x += (x > 0 ? hSpacing : 0) + sz.width
            out[out.count - 1].append((i, sz))
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rs = rows(subviews, width)
        let h = rs.reduce(CGFloat(0)) { $0 + ($1.map { $0.1.height }.max() ?? 0) } + vSpacing * CGFloat(max(0, rs.count - 1))
        let w = rs.map { r in r.reduce(CGFloat(0)) { $0 + $1.1.width } + hSpacing * CGFloat(max(0, r.count - 1)) }.max() ?? 0
        return CGSize(width: width.isFinite ? width : w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(subviews, bounds.width) {
            let rh = r.map { $0.1.height }.max() ?? 0
            var x = bounds.minX
            for (i, sz) in r {
                subviews[i].place(at: CGPoint(x: x, y: y + (rh - sz.height) / 2), proposal: ProposedViewSize(sz))
                x += sz.width + hSpacing
            }
            y += rh + vSpacing
        }
    }
}



/// a split of two panes with a visible, draggable divider; remembers its position (a fraction, or the second pane's size).
/// v8: our own view, not NSSplitView (whose internal divider positions drew ghost dividers where it thought they were).
final class BenchSplit: NSView {
    let key: String
    let min0: CGFloat
    let min1: CGFloat
    let fromEnd: Bool
    let def: Double
    let isVertical: Bool
    let handle = DividerHandle()
    let thickness: CGFloat = 7
    private var value: Double                 // fromEnd: the second pane's size in points; else the first pane's fraction
    var show = 3 { didSet { if show != oldValue { needsLayout = true } } }          // v11: bit 0 = pane a shown, bit 1 = pane b
    var forceB: CGFloat? { didSet { if forceB != oldValue { needsLayout = true } } } // v11: pane b gets exactly this size
    private let a: NSView
    private let b: NSView

    init(key: String, vertical: Bool, min0: CGFloat, min1: CGFloat, fromEnd: Bool = false, def: Double, _ a: NSView, _ b: NSView) {
        self.key = key; self.min0 = min0; self.min1 = min1; self.fromEnd = fromEnd; self.def = def
        self.isVertical = vertical; self.a = a; self.b = b
        self.value = UserDefaults.standard.object(forKey: "sa.split." + key) as? Double ?? def
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        addSubview(a); addSubview(b); addSubview(handle)
        handle.split = self
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    var total: CGFloat { isVertical ? bounds.width : bounds.height }
    var defaultsKey: String { "sa.split." + key }

    func clamp(_ p: CGFloat) -> CGFloat {
        let hi = total - min1 - thickness
        if hi < min0 { return max(0, (total - thickness) * (min0 / max(1, min0 + min1))) }
        return max(min0, min(hi, p))
    }

    var position: CGFloat {
        clamp(fromEnd ? total - CGFloat(value) - thickness : CGFloat(value) * total)
    }

    override func layout() {
        super.layout()
        var p = position, t = thickness
        let bd = bounds
        a.isHidden = show & 1 == 0; b.isHidden = show & 2 == 0
        handle.isHidden = show != 3 || forceB != nil
        if show == 1 { p = total; t = 0 } else if show == 2 { p = 0; t = 0 }
        else if let f = forceB { p = max(0, total - f); t = 0 }
        if isVertical {
            a.frame = NSRect(x: 0, y: 0, width: p, height: bd.height)
            handle.frame = NSRect(x: p, y: 0, width: t, height: bd.height)
            b.frame = NSRect(x: p + t, y: 0, width: max(0, bd.width - p - t), height: bd.height)
        } else {
            a.frame = NSRect(x: 0, y: 0, width: bd.width, height: p)
            handle.frame = NSRect(x: 0, y: p, width: bd.width, height: t)
            b.frame = NSRect(x: 0, y: p + t, width: bd.width, height: max(0, bd.height - p - t))
        }
        window?.invalidateCursorRects(for: handle)
    }

    /// the divider dragged to `p` (in this view's coordinates, the divider's leading edge)
    func drag(to p: CGFloat) {
        guard total > 50 else { return }
        let q = clamp(p)
        value = fromEnd ? Double(total - q - thickness) : Double(q / total)
        UserDefaults.standard.set(value, forKey: defaultsKey)
        needsLayout = true
    }

    func restore() { value = UserDefaults.standard.object(forKey: defaultsKey) as? Double ?? def; needsLayout = true }

    func reset() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        value = def
        needsLayout = true
    }
}

/// the divider itself: drawn, with the resize cursor, and dragged
final class DividerHandle: NSView {
    weak var split: BenchSplit?
    private var grab: CGFloat = 0
    override var isFlipped: Bool { true }

    override func draw(_ r: NSRect) {
        NSColor(Look.panel).setFill(); bounds.fill()
        guard let s = split else { return }
        Warm.ns(0x4a4c52).setFill()
        let g = s.isVertical ? NSRect(x: bounds.midX - 0.5, y: bounds.midY - 18, width: 1, height: 36)
                             : NSRect(x: bounds.midX - 18, y: bounds.midY - 0.5, width: 36, height: 1)
        g.fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: (split?.isVertical ?? true) ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with e: NSEvent) {
        guard let s = split else { return }
        let p = s.convert(e.locationInWindow, from: nil)
        grab = s.isVertical ? p.x - frame.minX : p.y - frame.minY
    }

    override func mouseDragged(with e: NSEvent) {
        guard let s = split else { return }
        let p = s.convert(e.locationInWindow, from: nil)
        s.drag(to: (s.isVertical ? p.x : p.y) - grab)
    }
}

/// a fixed-height head over a body that takes the rest
final class HeadBody: NSView {
    let head: NSView
    let body: NSView
    var headH: CGFloat { didSet { if headH != oldValue { head.isHidden = headH <= 0; needsLayout = true } } }   // v12: 0 = no head
    init(_ head: NSView, _ body: NSView, headH: CGFloat) {
        self.head = head; self.body = body; self.headH = headH
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        addSubview(head); addSubview(body)
        head.isHidden = headH <= 0
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        head.frame = NSRect(x: 0, y: 0, width: bounds.width, height: headH)
        body.frame = NSRect(x: 0, y: headH, width: bounds.width, height: max(0, bounds.height - headH))
    }
}

func hosted<V: View>(_ v: V) -> NSView {
    let h = NSHostingView(rootView: SkinRoot(content: v))        // sliders and progress in the accent (v22: pink-red)
    h.sizingOptions = []
    return h
}

