// RIGHT: our deck, drawn to look like djay Pro's Deck 1 (copied by eye from djay's own window, 15.12.2026; no djay asset,
// file or picture is used): the zoomed waveform on black with grey beat lines, yellow bar lines and bar numbers (negative
// before the first bar), the section line and named chip at the top, the white playhead triangle in the middle; the deck
// row with title, artist · BPM, time left -mm:ss.hh and the key in its Camelot colour with ‹ KEY ›; the overview with the
// waveform rising from the bottom in each section's colour, triangles at section starts, and the row of section chips
// (djay's label, or the bar count where djay prints a number); the PHRASE box (bars to the next section, the section).
import SwiftUI
import AppKit
import AVFoundation

/// djay Pro's own colours (by eye), fixed: the deck looks like djay whatever SKIN the app's frame wears
enum DJ {
    static func hex(_ v: UInt32) -> Color { Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255) }
    static let black = Color.black
    static let deck = hex(0x161618)
    static let deck2 = hex(0x1c1c1e)
    static let line = hex(0x2c2c2e)
    static let text = Color.white
    static let grey = hex(0x8e8e93)
    static let beat = hex(0x6c6c6e)
    static let bar = hex(0xd9cb2e)
    static let blue = hex(0x2f8cff)

    static func hue(of hexStr: String) -> Double? {
        let s = hexStr.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        let ns = NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        return sat < 0.12 ? nil : Double(h)
    }

    /// a section's colour (v7): the active SECTION COLOURS preset for its kind; with "djay 6" the colour djayan read off djay's
    /// own screen (sidecar) wins
    static func base(_ s: Sec) -> Color {
        let pal = PaletteStore.shared
        // djay's chip colour is the dark one; its hue, bright, is the waveform's (as in v1-v6)
        if pal.active.useDjayColours, let c = s.colour, let h = hue(of: c) { return Color(hue: h, saturation: 0.72, brightness: 0.92) }
        return pal.colour(kind: SecKind.of(s.name))
    }
    static func sectionHue(_ s: Sec) -> (Double, Double) { let (h, sat, _) = base(s).hsb; return (h, sat) }
    static func bright(_ s: Sec) -> Color { base(s) }
    static func chipBg(_ s: Sec) -> Color {
        if PaletteStore.shared.active.useDjayColours, let c = s.colour, let v = UInt32(c.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) { return hex(v) }
        return dark(base(s))
    }
    static func chipText(_ s: Sec) -> Color { readable(light(base(s)), on: chipBg(s)) }
    /// v9: the wanted text colour, or white / black when it cannot be read on this background (contrast under 4.5)
    static func readable(_ want: Color, on bg: Color) -> Color {
        func lum(_ c: Color) -> Double {
            let n = NSColor(c).usingColorSpace(.sRGB) ?? .gray
            func f(_ v: CGFloat) -> Double { v <= 0.04 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(n.redComponent) + 0.7152 * f(n.greenComponent) + 0.0722 * f(n.blueComponent)
        }
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        let b = lum(bg)
        if ratio(lum(want), b) >= 4.5 { return want }
        return ratio(1, b) >= ratio(0, b) ? .white : .black
    }
    static func dark(_ c: Color) -> Color { let (h, sat, b) = c.hsb; return Color(hue: h, saturation: min(1, sat * 0.8), brightness: max(0.12, b * 0.24)) }
    static func light(_ c: Color) -> Color { let (h, sat, _) = c.hsb; return Color(hue: h, saturation: sat * 0.7, brightness: sat < 0.08 ? 0.82 : 1.0) }
    static func textOn(_ c: Color) -> Color { light(c) }
    /// the key in the colour of its number on the Camelot wheel, as djay prints it (Mixed In Key's wheel: 4B yellow, 8B magenta)
    static let camelotHue: [Double] = [0, 170, 125, 85, 46, 28, 10, 345, 310, 280, 250, 220, 195]
    static func keyColour(_ k: MKey?) -> Color {
        guard let k else { return grey }
        return Color(hue: camelotHue[k.camelotNumber] / 360, saturation: 0.82, brightness: 0.95)
    }
    // 3-BAND colours
    static let low = hex(0x2f6dff)
    static let mid = hex(0xf2a33a)
    static let high = hex(0xf4f4f4)
}

func timeLeft(_ t: Double) -> (String, String) {
    let r = max(0, t)
    let m = Int(r) / 60, s = Int(r) % 60, h = Int((r - floor(r)) * 100)
    return (String(format: "-%02d:%02d", m, s), String(format: ".%02d", h))
}

// ---------------------------------------------------------------- the waveform drawn in one column
func drawColumn(_ ctx: GraphicsContext, x: CGFloat, w: CGFloat, mid: CGFloat, h: CGFloat, c: SongData.Col, colour: Color?,
                mode: String, fromBottom: Bool = false) {
    let full = CGFloat(min(1, c.env * 1.1)) * h
    let tot = max(0.001, c.lo + c.mi + c.hi)
    func rect(_ hh: CGFloat) -> CGRect {
        fromBottom ? CGRect(x: x, y: mid + h / 2 - hh, width: w, height: hh) : CGRect(x: x, y: mid - hh / 2, width: w, height: hh)
    }
    if mode == "3-BAND" {
        let hm = full * CGFloat(min(1, (c.mi + c.hi) / tot)), hh = full * CGFloat(min(1, c.hi / tot))
        ctx.fill(Path(rect(max(1, full))), with: .color(DJ.low))
        ctx.fill(Path(rect(hm)), with: .color(DJ.mid))
        ctx.fill(Path(rect(hh)), with: .color(DJ.high))
        return
    }
    // djay's look: the body in the section's colour, the transient (high-band) part pale on top of it
    let b = colour ?? Color(white: 0.85)
    let body = full * CGFloat(min(1, (c.lo + c.mi) / tot * 0.9 + 0.25))
    ctx.fill(Path(rect(max(1, full))), with: .color(b.opacity(0.55)))
    ctx.fill(Path(rect(max(1, body))), with: .color(b.opacity(0.9)))
    let pale = full * CGFloat(min(1, c.hi / tot * 1.4))
    if pale > 1.5 {
        if fromBottom {
            ctx.fill(Path(CGRect(x: x, y: mid + h / 2 - full, width: w, height: min(full, pale * 0.45))), with: .color(Color.white.opacity(0.35)))
        } else {
            ctx.fill(Path(rect(pale * 0.7)), with: .color(Color.white.opacity(0.42)))
        }
    }
}

// ---------------------------------------------------------------- the zoomed, scrolling waveform (djay's top lane)
struct ZoomLane: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State private var dragFrom: Double?
    @State private var hoverX: CGFloat?

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragFrom == nil { dragFrom = clock.pos }
                        if abs(v.translation.width) > 3 {
                            m.seek((dragFrom ?? 0) - Double(v.translation.width / max(1, g.size.width)) * m.zoomSpan)
                        }
                    }
                    .onEnded { v in
                        if abs(v.translation.width) <= 3 {
                            m.seekSnapped(clock.pos + (Double(v.location.x / max(1, g.size.width)) - 0.5) * m.zoomSpan)
                        } else {
                            m.seekSnapped(clock.pos)        // a scrub ends on the grid
                        }
                        dragFrom = nil
                    })
                .onContinuousHover { ph in
                    switch ph { case .active(let p): hoverX = p.x; case .ended: hoverX = nil }
                }
                .preference(key: TagHoverKey.self, value: hover(g))
                .accessibilityElement()
                .accessibilityLabel("Zoomed waveform")
                .accessibilityValue(tagAt(clock.pos)?.spoken ?? "")
        }
        .background(DJ.black)
    }

    func tagAt(_ t: Double) -> TagSection? { m.song?.tags.first { t >= $0.sec.start && t < $0.sec.end } }
    func hover(_ g: GeometryProxy) -> TagHoverInfo? {
        guard dragFrom == nil, let s = m.song else { return nil }          // no label while he scrubs
        let w = g.size.width, t0 = clock.pos - m.zoomSpan / 2
        guard let hx = hoverX ?? m.testHoverX("lane", s.tags, w, { CGFloat(($0 - t0) / m.zoomSpan) * w }) else { return nil }
        return tagAt(t0 + Double(hx / max(1, w)) * m.zoomSpan)?.hover(at: hx, frame: g.frame(in: .named("tagHost")))
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        let span = m.zoomSpan, pos = clock.pos
        let t0 = pos - span / 2
        func x(_ t: Double) -> CGFloat { CGFloat((t - t0) / span) * w }
        // v9, from the top: the section line, the NAME tags, the bar numbers, the waveform, the NUMBER tags
        let top: CGFloat = 34, waveTop: CGFloat = 42
        let tags = TagStyle(nameY: 10, nameH: 19, nameSize: 13, numY: h - 20, numH: 17, numSize: 12, gap: 4, fill: false)
        let waveEnd = tags.numY - 4
        guard let s = m.song else {
            ctx.draw(Text(m.loading ? "loading…" : "Open a song").font(.system(size: 15, weight: .medium)).foregroundColor(DJ.grey),
                     at: CGPoint(x: w / 2, y: h / 2))
            return
        }
        // beats (grey) and bars (yellow, numbered); bars before the first one are negative, as djay counts them
        for b in s.beats where b >= t0 - 1 && b <= t0 + span + 1 {
            ctx.fill(Path(CGRect(x: x(b), y: top, width: 1, height: waveEnd - top)), with: .color(DJ.beat))
        }
        var bars: [(Double, Int)] = []
        for (i, d) in s.downbeats.enumerated() where d >= t0 - 1 && d <= t0 + span + 1 { bars.append((d, i + 1)) }
        if let first = s.downbeats.first, s.downbeats.count > 1, first > t0 {
            let bl = s.downbeats[1] - first
            var k = 1
            while first - Double(k) * bl > t0 - bl {
                let t = first - Double(k) * bl
                if t <= t0 + span + 1 {
                    bars.append((t, -k))
                    // djay draws the beats of the count-in too
                    for q in 1..<4 { ctx.fill(Path(CGRect(x: x(t + Double(q) * bl / 4), y: top, width: 1, height: waveEnd - top)), with: .color(DJ.beat)) }
                }
                k += 1
                if k > 64 { break }
            }
        }
        let every = span > 40 ? 4 : (span > 20 ? 2 : 1)
        for (t, n) in bars {
            ctx.fill(Path(CGRect(x: x(t), y: top, width: 1.2, height: waveEnd - top)), with: .color(DJ.bar))
            if n % every == 0 || n == 1 || n < 0 && (-n) % every == 0 {
                ctx.draw(Text("\(n)").font(.system(size: 15, weight: .regular)).foregroundColor(Color(white: 0.86)), at: CGPoint(x: x(t) + 4, y: top + 8), anchor: .leading)
            }
        }
        // the loop region
        if m.loopOn, let a = m.regionA, let b = m.regionB {
            ctx.fill(Path(CGRect(x: x(a), y: waveTop, width: max(1, x(b) - x(a)), height: waveEnd - waveTop)), with: .color(DJ.bar.opacity(0.12)))
        }
        // the waveform, in each section's colour (djay's look) or the three band colours
        let mid = waveTop + (waveEnd - waveTop) / 2
        let wh = min(waveEnd - waveTop - 4, max(60, (waveEnd - waveTop) * 0.68))
        let step: CGFloat = 2
        var px: CGFloat = 0
        let dur = s.duration
        while px < w {
            let t = t0 + Double(px / w) * span
            if t >= 0 && t <= dur {
                let c = s.col(at: t, span: span * Double(step / w))
                let colour = s.sectionAt(t).map { DJ.bright($0.1) }
                drawColumn(ctx, x: px, w: step, mid: mid, h: wh, c: c, colour: colour, mode: m.waveMode)
            }
            px += step
        }
        ctx.fill(Path(CGRect(x: max(0, x(0)), y: mid - 0.5, width: max(0, min(w, x(dur)) - max(0, x(0))), height: 1)), with: .color(DJ.line))
        // the section line along the top and the named chip at each section start
        for (_, sc) in s.sections.enumerated() where sc.end >= t0 && sc.start <= t0 + span {
            let a = x(sc.start), b = x(sc.end)
            ctx.fill(Path(CGRect(x: a, y: 3, width: max(1, b - a), height: 2)), with: .color(DJ.bright(sc)))
            for d in s.downbeats where d >= sc.start - 0.05 && d < sc.end && d >= t0 && d <= t0 + span {
                ctx.fill(Path(CGRect(x: x(d), y: 3, width: 1.5, height: 6)), with: .color(DJ.bright(sc)))
            }
            // the section's edge, from its name down to its number
            if a >= 0 { ctx.fill(Path(CGRect(x: a, y: 3, width: 2, height: h - 6)), with: .color(DJ.bright(sc))) }
        }
        drawSectionTags(ctx, s.tags, width: w, style: tags, x: x)
        // cues: djay's (blue triangles) and Marko's own (amber)
        for c in s.cues where c.t >= t0 && c.t <= t0 + span { cueMark(ctx, x(c.t), top, DJ.blue) }
        for c in m.userCues where c.t >= t0 && c.t <= t0 + span {
            cueMark(ctx, x(c.t), top, DJ.hex(0xf5b84a))
            ctx.draw(Text(c.name).font(.system(size: 10, weight: .semibold)).foregroundColor(DJ.hex(0xf5b84a)), at: CGPoint(x: x(c.t) + 3, y: waveEnd - 7), anchor: .leading)
        }
        // SNAP: a faint marker where a click would land
        if let hx = hoverX, m.snapOn {
            let tt = m.snapped(t0 + Double(hx / w) * span, bypass: false)
            ctx.fill(Path(CGRect(x: x(tt) - 0.5, y: top, width: 1, height: waveEnd - top)), with: .color(Color.white.opacity(0.35)))
        }
        // the playhead: djay's white line with the outlined triangle on top
        let ph = w / 2
        ctx.fill(Path(CGRect(x: ph - 0.75, y: top - 4, width: 1.5, height: h - top + 2)), with: .color(.white))
        var tri = Path()
        tri.move(to: CGPoint(x: ph - 9, y: top - 6)); tri.addLine(to: CGPoint(x: ph + 9, y: top - 6)); tri.addLine(to: CGPoint(x: ph, y: top + 8)); tri.closeSubpath()
        ctx.fill(tri, with: .color(Color(white: 0.35))); ctx.stroke(tri, with: .color(.white), lineWidth: 1.8)
    }

    func cueMark(_ ctx: GraphicsContext, _ x: CGFloat, _ top: CGFloat, _ c: Color) {
        var p = Path()
        p.move(to: CGPoint(x: x - 6, y: top + 30)); p.addLine(to: CGPoint(x: x + 6, y: top + 30)); p.addLine(to: CGPoint(x: x, y: top + 40)); p.closeSubpath()
        ctx.fill(p, with: .color(c))
        ctx.fill(Path(CGRect(x: x - 0.5, y: top + 30, width: 1, height: 400)), with: .color(c.opacity(0.6)))
    }
}

// ---------------------------------------------------------------- the deck row: artwork, title, artist · BPM, time left, KEY
struct DeckInfo: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State private var art: NSImage?
    @State private var artFor = ""

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).stroke(DJ.grey.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let a = art { Image(nsImage: a).resizable().aspectRatio(contentMode: .fill).clipShape(RoundedRectangle(cornerRadius: 4)) }
                else { Image(systemName: "music.note").font(.system(size: 26)).foregroundColor(DJ.grey) }
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(m.song?.title ?? "No song").font(.system(size: 22, weight: .regular)).foregroundColor(DJ.text).lineLimit(1)
                HStack(spacing: 12) {
                    Text(m.song?.artist ?? "").font(.system(size: 18)).foregroundColor(DJ.grey).lineLimit(1)
                    Rectangle().fill(DJ.line).frame(width: 1, height: 20)
                    Text(m.song?.bpm.map { String(format: "%.0f BPM", $0) } ?? "-- BPM").font(.system(size: 18)).foregroundColor(DJ.grey)
                }
            }
            Spacer(minLength: 8)
            let (a, b) = timeLeft(max(0, m.duration - clock.pos))
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                Text(a).font(.system(size: 26, weight: .regular).monospacedDigit()).foregroundColor(DJ.text)
                Text(b).font(.system(size: 18, weight: .regular).monospacedDigit()).foregroundColor(DJ.grey)
            }
            Rectangle().fill(DJ.line).frame(width: 1, height: 64)
            VStack(spacing: 4) {
                Text(m.checkKey?.camelot ?? "--").font(.system(size: 26, weight: .medium)).foregroundColor(DJ.keyColour(m.checkKey))
                    .help(m.keyLabel(m.checkKey))
                HStack(spacing: 6) {
                    Button { m.keyShift -= 1 } label: { Image(systemName: "chevron.left").foregroundColor(DJ.grey) }.buttonStyle(.plain).focusable(false)
                    Text(m.keyShift == 0 ? "KEY" : String(format: "%+d", m.keyShift))
                        .font(.system(size: 15, weight: .medium)).foregroundColor(m.keyShift == 0 ? DJ.grey : DJ.text)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(DJ.grey.opacity(0.6), lineWidth: 1))
                        .onTapGesture { m.keyShift = 0; m.relative = false }
                    Button { m.keyShift += 1 } label: { Image(systemName: "chevron.right").foregroundColor(DJ.grey) }.buttonStyle(.plain).focusable(false)
                }
            }
            .frame(width: 120)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(DJ.deck)
        .onAppear { loadArt() }
        .onChange(of: m.song?.audioPath ?? "") { _ in loadArt() }
    }

    func loadArt() {
        guard let p = m.song?.audioPath, p != artFor else { return }
        artFor = p; art = nil
        Task {
            let asset = AVURLAsset(url: URL(fileURLWithPath: p))
            guard let items = try? await asset.load(.commonMetadata) else { return }
            for it in items where it.commonKey == .commonKeyArtwork {
                if let d = try? await it.load(.dataValue), let img = NSImage(data: d) {
                    await MainActor.run { if artFor == p { art = img } }
                    return
                }
            }
        }
    }
}

func bpmText(_ b: Double) -> String { abs(b - b.rounded()) < 0.05 ? String(format: "%.0f", b) : String(format: "%.1f", b) }

// ---------------------------------------------------------------- the overview with the section chips (djay's band)
struct Overview: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State private var hoverX: CGFloat?
    static func style(_ h: CGFloat) -> TagStyle { TagStyle(nameY: 0, nameH: 21, nameSize: 14, numY: h - 20, numH: 18, numSize: 13) }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(ctx, size) }
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { p in
                        guard m.duration > 0 else { return }
                        let t = Double(p.x / w) * m.duration
                        let st = Overview.style(h)          // a tag, name or number, selects its section; the waveform seeks
                        if p.y >= st.numY - 2 || p.y <= st.nameH, let s = m.song, let sec = s.sectionAt(t) { m.selectSection(sec.0, shift: Snap.shiftHeld) }
                        else { m.seekSnapped(t) }
                    }
                    .onContinuousHover { ph in
                        switch ph { case .active(let p): hoverX = p.x; case .ended: hoverX = nil }
                    }
                    .preference(key: TagHoverKey.self, value: deckHover(m, "overview", hoverX, g))
                    .accessibilityChildren { TagAccessibility(secs: m.song?.tags ?? [], duration: m.duration) { m.selectSection($0) } }
            }
        }
        .background(DJ.deck)
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        guard let s = m.song, m.duration > 0 else { return }
        let dur = m.duration
        func x(_ t: Double) -> CGFloat { CGFloat(t / dur) * w }
        let st = Overview.style(h)
        let lineY = st.nameH + 3
        let waveTop = lineY + 8, waveBottom = st.numY - 3
        let wh = waveBottom - waveTop
        // the dotted line along the top in each section's colour, and the triangle at each section start
        for sc in s.sections {
            var xx = x(sc.start)
            while xx < x(sc.end) { ctx.fill(Path(CGRect(x: xx, y: lineY, width: 2, height: 2)), with: .color(DJ.bright(sc).opacity(0.8))); xx += 5 }
        }
        // the waveform rising from the bottom, each column in its section's colour
        let cols = s.columns(Int(w))
        for (i, c) in cols.enumerated() {
            let t = Double(i) / Double(max(1, cols.count)) * dur
            let colour = s.sectionAt(t).map { DJ.bright($0.1) }
            drawColumn(ctx, x: CGFloat(i), w: 1, mid: waveTop + wh / 2, h: wh, c: c, colour: colour, mode: m.waveMode, fromBottom: true)
        }
        if m.loopOn, let a = m.regionA, let b = m.regionB {
            ctx.fill(Path(CGRect(x: x(a), y: waveTop, width: max(1, x(b) - x(a)), height: wh)), with: .color(Color.white.opacity(0.12)))
        }
        for c in s.cues { ctx.fill(Path(CGRect(x: x(c.t), y: waveTop, width: 1, height: wh)), with: .color(DJ.blue)) }
        for c in m.userCues { ctx.fill(Path(CGRect(x: x(c.t), y: waveTop, width: 1.5, height: wh)), with: .color(DJ.hex(0xf5b84a))) }
        // the tags: the name above, the number below
        if s.sections.isEmpty {
            ctx.draw(Text(s.sectionsNote.isEmpty ? "djay sections not read yet" : s.sectionsNote).font(.system(size: 12)).foregroundColor(DJ.grey),
                     at: CGPoint(x: 6, y: st.numY + st.numH / 2), anchor: .leading)
        }
        drawSectionTags(ctx, s.tags, width: w, style: st, x: x, selected: m.selRange)
        if let hx = hoverX, m.snapOn {
            let tt = m.snapped(Double(hx / w) * dur, bypass: false)
            ctx.fill(Path(CGRect(x: x(tt) - 0.5, y: lineY, width: 1, height: waveBottom - lineY)), with: .color(Color.white.opacity(0.35)))
        }
        // the playhead
        let p = x(clock.pos)
        ctx.fill(Path(CGRect(x: p - 1, y: lineY, width: 2, height: waveBottom - lineY)), with: .color(.white))
        var tri = Path()
        tri.move(to: CGPoint(x: p - 7, y: lineY - 2)); tri.addLine(to: CGPoint(x: p + 7, y: lineY - 2)); tri.addLine(to: CGPoint(x: p, y: lineY + 9)); tri.closeSubpath()
        ctx.fill(tri, with: .color(.black)); ctx.stroke(tri, with: .color(.white), lineWidth: 1.5)
    }
}

// ---------------------------------------------------------------- the PHRASE box: bars to the next section, the section
struct PhraseBox: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    var body: some View {
        let (n, name) = phrase()
        VStack(spacing: 6) {
            Text(n).font(.system(size: 26, weight: .regular).monospacedDigit()).foregroundColor(DJ.text)
            Text(name).font(.system(size: 20)).foregroundColor(DJ.grey).lineLimit(1)
            HStack(spacing: 8) {
                Button { m.stepSection(-1) } label: { Image(systemName: "chevron.left").foregroundColor(DJ.grey) }.buttonStyle(.plain).focusable(false)
                Text("PHRASE").font(.system(size: 14, weight: .medium)).foregroundColor(DJ.grey)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(DJ.grey.opacity(0.6), lineWidth: 1))
                Button { m.stepSection(1) } label: { Image(systemName: "chevron.right").foregroundColor(DJ.grey) }.buttonStyle(.plain).focusable(false)
            }
        }
        .frame(width: 170).frame(maxHeight: .infinity)
        .background(DJ.deck)
    }

    func phrase() -> (String, String) {
        guard let s = m.song, !s.sections.isEmpty else { return ("--", "") }
        let t = clock.pos
        let cur = s.sectionAt(t)?.1
        guard let next = s.sections.first(where: { $0.start > t + 0.01 }) else { return ("--", cur?.name ?? "") }
        let bl = s.bpm.map { 240 / $0 } ?? 2
        let bars = Int(((next.start - t) / bl).rounded(.up))
        return ("-\(max(1, bars))", cur?.name ?? "")
    }
}


// ---------------------------------------------------------------- v6: the SNAP menu (upper left, like Ableton's grid menu) and JUMP
struct DeckTopRow: View {
    @ObservedObject var m: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Snap.levels, id: \.self) { l in
                    Button { m.snapLevel = l } label: { Text(l == m.snapLevel ? "✓ \(l)" : "   \(l)") }
                }
                Divider()
                Text("⌘4 snap on / off · hold ⌘ while clicking: no snap")
            } label: {
                Text("SNAP: \(m.snapLevel)").font(.system(size: 12, weight: .semibold)).foregroundColor(m.snapOn ? DJ.bar : DJ.grey)
            }
            .menuStyle(.borderlessButton).fixedSize().focusable(false)
            .help("SNAP: a click or the end of a scrub lands on the nearest section / phrase / bar / beat (⌘4 on/off, ⌘ held = free)")
            Menu {
                ForEach(["immediately", "next beat", "next bar"], id: \.self) { j in
                    Button { m.jumpMode = j } label: { Text(j == m.jumpMode ? "✓ \(j)" : "   \(j)") }
                }
            } label: {
                Text("JUMP: \(m.jumpMode)").font(.system(size: 12, weight: .semibold)).foregroundColor(DJ.grey)
            }
            .menuStyle(.borderlessButton).fixedSize().focusable(false)
            .help("LOOP off: a section clicked is played from its start at this moment, once, then the song goes on")
            Text("grid: \(m.song?.gridSource ?? "–")").font(.system(size: 11)).foregroundColor(DJ.grey)
            Spacer()
            if let r = m.selRange, let s = m.song {
                Text((m.loopOn ? "LOOP " : "SELECTED ") + (r.count == 1 ? s.sections[r.lowerBound].name : "\(r.count) sections"))
                    .font(.system(size: 12, weight: .bold)).foregroundColor(m.loopOn ? DJ.bar : DJ.text)
            }
            Text("click = select · shift-click = range").font(.system(size: 10)).foregroundColor(DJ.grey)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(DJ.deck2)
    }
}

// ---------------------------------------------------------------- v6: the SECTION BAR above the zoomed lane
// Marko: "there is a top bar with song sections, I can click on section, and it's selected, and when it comes to section, it's
// looping, if loop is enabled. If not, then you just jump to that section, play it once, and go forward."
struct SectionBar: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State private var hoverX: CGFloat?
    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { p in
                    guard let s = m.song, m.duration > 0 else { return }
                    let t = Double(p.x / max(1, g.size.width)) * m.duration
                    if let sec = s.sectionAt(t) { m.selectSection(sec.0, shift: Snap.shiftHeld) }
                }
                .onContinuousHover { ph in
                    switch ph { case .active(let p): hoverX = p.x; case .ended: hoverX = nil }
                }
                .preference(key: TagHoverKey.self, value: deckHover(m, "bar", hoverX, g))
                .accessibilityChildren { TagAccessibility(secs: m.song?.tags ?? [], duration: m.duration) { m.selectSection($0) } }
        }
        .background(DJ.deck)
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        guard let s = m.song, m.duration > 0 else { return }
        let w = size.width, h = size.height
        func x(_ t: Double) -> CGFloat { CGFloat(t / m.duration) * w }
        if s.sections.isEmpty {
            ctx.draw(Text(s.sectionsNote.isEmpty ? "djay sections not read yet" : s.sectionsNote).font(.system(size: 12)).foregroundColor(DJ.grey),
                     at: CGPoint(x: 8, y: h / 2), anchor: .leading)
            return
        }
        let st = TagStyle(nameY: 2, nameH: 20, nameSize: 13, numY: 23, numH: 15, numSize: 11)
        drawSectionTags(ctx, s.tags, width: w, style: st, x: x, selected: m.selRange, ring: m.loopOn ? DJ.bar : .white)
        let p = x(clock.pos)
        ctx.fill(Path(CGRect(x: p - 1, y: 0, width: 2, height: h)), with: .color(.white))
    }
}

/// the section under the pointer in a drawing that shows the whole song (the section bar, the overview)
func deckHover(_ m: AppModel, _ place: String, _ hoverX: CGFloat?, _ g: GeometryProxy) -> TagHoverInfo? {
    guard let s = m.song, m.duration > 0 else { return nil }
    let w = max(1, g.size.width)
    guard let hx = hoverX ?? m.testHoverX(place, s.tags, w, { CGFloat($0 / m.duration) * w }) else { return nil }
    let t = Double(hx / w) * m.duration
    return s.tags.first { t >= $0.sec.start && t < $0.sec.end }?.hover(at: hx, frame: g.frame(in: .named("tagHost")))
}
