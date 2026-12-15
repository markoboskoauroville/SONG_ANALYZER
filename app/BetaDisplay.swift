// THE PLAYBACK DISPLAY (v7), drawn after the timecode window of a Betacam SP studio VTR (the BVW-75 / BVW-65 class).
// Marko, 15.12.2026: "the display should look like a Beta player display. We are drawing from my TV experience when I was
// editing these Beta tapes, and they have a certain kind of display to show the timecode from the track."
// Orange-red 7-segment LED digits on black glass with the ghost of the unlit segments, HH:MM:SS:FF with flashing colons,
// small lamps (TC, CTL, U-BIT, REMAIN, BEAT/TC, PLAY, LOOP, SNAP), a subtle bezel. Our own drawing: no logo, no trademark.
// Modes (click the glass, or the TC / REMAIN / SECTION / BBT keys beside it): SECTION (name + beats to its end, bar.beat below),
// TC elapsed, TC REMAIN, BBT (bar.beat.sixteenth like Ableton). Frame rate 25 (PAL, default) / 30 / 24. Size − +, and TEAR
// OFF into a floating window that stays above the others.
import SwiftUI
import AppKit

final class BetaSettings: ObservableObject {
    static let shared = BetaSettings()
    static let modes = ["SECTION", "TC", "REMAIN", "BBT"]
    @Published var mode: String = UserDefaults.standard.string(forKey: "betaMode") ?? "SECTION" { didSet { UserDefaults.standard.set(mode, forKey: "betaMode") } }
    @Published var fps: Int = (UserDefaults.standard.object(forKey: "betaFps") as? Int) ?? 25 { didSet { UserDefaults.standard.set(fps, forKey: "betaFps") } }
    @Published var scale: Double = (UserDefaults.standard.object(forKey: "betaScale") as? Double) ?? 1.0 { didSet { UserDefaults.standard.set(scale, forKey: "betaScale") } }
    @Published var torn = false
    func cycle() { mode = Self.modes[((Self.modes.firstIndex(of: mode) ?? 0) + 1) % Self.modes.count] }
}

enum LED {
    static let on = Color(red: 1.0, green: 0.33, blue: 0.08)
    static let ghost = Color(red: 1.0, green: 0.33, blue: 0.08).opacity(0.075)
    static let lampOn = Color(red: 1.0, green: 0.62, blue: 0.12)
    static let glass = LinearGradient(colors: [Color(white: 0.055), Color(white: 0.015), Color(white: 0.035)], startPoint: .top, endPoint: .bottom)

    // segments a b c d e f g of one digit in a w x h cell (slanted a little, like the real ones)
    static func segments(_ r: CGRect) -> [Path] {
        let w = r.width, h = r.height, t = w * 0.17, sl = w * 0.08
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x + sl * (1 - y / h), y: r.minY + y) }
        func hor(_ y: CGFloat) -> Path {
            var p = Path(); let x0 = t * 0.6, x1 = w - t * 0.6
            p.move(to: P(x0, y)); p.addLine(to: P(x0 + t / 2, y - t / 2)); p.addLine(to: P(x1 - t / 2, y - t / 2))
            p.addLine(to: P(x1, y)); p.addLine(to: P(x1 - t / 2, y + t / 2)); p.addLine(to: P(x0 + t / 2, y + t / 2)); p.closeSubpath()
            return p
        }
        func ver(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> Path {
            var p = Path(); let a = y0 + t * 0.6, b = y1 - t * 0.6
            p.move(to: P(x, a)); p.addLine(to: P(x + t / 2, a + t / 2)); p.addLine(to: P(x + t / 2, b - t / 2))
            p.addLine(to: P(x, b)); p.addLine(to: P(x - t / 2, b - t / 2)); p.addLine(to: P(x - t / 2, a + t / 2)); p.closeSubpath()
            return p
        }
        let m = h / 2
        return [hor(t / 2), ver(w - t / 2, t / 2, m), ver(w - t / 2, m, h - t / 2), hor(h - t / 2), ver(t / 2, m, h - t / 2), ver(t / 2, t / 2, m), hor(m)]
    }
    static let map: [Character: [Int]] = [
        "0": [0, 1, 2, 3, 4, 5], "1": [1, 2], "2": [0, 1, 6, 4, 3], "3": [0, 1, 6, 2, 3], "4": [5, 6, 1, 2], "5": [0, 5, 6, 2, 3],
        "6": [0, 5, 6, 4, 3, 2], "7": [0, 1, 2], "8": [0, 1, 2, 3, 4, 5, 6], "9": [0, 1, 2, 3, 5, 6], "-": [6], " ": [],
        "b": [5, 6, 4, 3, 2], "E": [0, 5, 6, 4, 3], "A": [0, 1, 2, 4, 5, 6], "r": [6, 4], "n": [6, 4, 2], "d": [1, 2, 3, 4, 6]]

    /// draws text of digits, ':' and '.' (a dot sits after its digit); returns the width used
    @discardableResult
    static func draw(_ ctx: GraphicsContext, _ text: String, at origin: CGPoint, digitH h: CGFloat, colonsLit: Bool) -> CGFloat {
        let w = h * 0.56, gap = h * 0.16
        var x = origin.x
        var litP = Path(), ghostP = Path()
        for ch in text {
            if ch == ":" {
                let d = h * 0.11
                let c1 = CGRect(x: x + gap * 0.2, y: origin.y + h * 0.28, width: d, height: d)
                let c2 = CGRect(x: x + gap * 0.2, y: origin.y + h * 0.66, width: d, height: d)
                if colonsLit { litP.addEllipse(in: c1); litP.addEllipse(in: c2) } else { ghostP.addEllipse(in: c1); ghostP.addEllipse(in: c2) }
                x += d + gap * 0.6
                continue
            }
            if ch == "." {
                let d = h * 0.11
                litP.addEllipse(in: CGRect(x: x - gap * 0.75, y: origin.y + h - d, width: d, height: d))
                continue
            }
            let segs = segments(CGRect(x: x, y: origin.y, width: w, height: h))
            let onSet = Set(map[ch] ?? [])
            for (i, p) in segs.enumerated() { if onSet.contains(i) { litP.addPath(p) } else { ghostP.addPath(p) } }
            x += w + gap
        }
        ctx.fill(ghostP, with: .color(LED.ghost))
        var glow = ctx
        glow.addFilter(.blur(radius: h * 0.09))
        glow.fill(litP, with: .color(LED.on.opacity(0.75)))
        ctx.fill(litP, with: .color(LED.on))
        return x - origin.x
    }
    static func width(_ text: String, digitH h: CGFloat) -> CGFloat {
        let w = h * 0.56, gap = h * 0.16
        var x: CGFloat = 0
        for ch in text { if ch == ":" { x += h * 0.11 + gap * 0.6 } else if ch != "." { x += w + gap } }
        return x
    }
}

/// what the display shows at time t
struct BetaReading {
    var big: String
    var small: String       // the second line (SECTION: bar.beat; else the mode's name)
    var label: String       // SECTION: "CHORUS 2"
    var colons: Bool

    static func at(_ t: Double, m: AppModel, fps: Int, mode: String) -> BetaReading {
        let dur = m.duration
        func tc(_ v: Double) -> String {
            let fr = Int((max(0, v) * Double(fps)).rounded(.down))
            let f = fr % fps, s = (fr / fps) % 60, mi = (fr / fps / 60) % 60, h = fr / fps / 3600
            return String(format: "%02d:%02d:%02d:%02d", h, mi, s, f)
        }
        let colons = (t - floor(t)) < 0.5 || !m.playing
        switch mode {
        case "TC": return BetaReading(big: tc(t), small: "TC  \(fps) fps", label: "", colons: colons)
        case "REMAIN": return BetaReading(big: tc(max(0, dur - t)), small: "REMAIN  \(fps) fps", label: "", colons: colons)
        case "BBT":
            return BetaReading(big: bbt(t, m.song), small: "BAR . BEAT . 16TH", label: "", colons: true)
        default:
            guard let s = m.song, let (i, sc) = s.sectionAt(t) else { return BetaReading(big: " --", small: "", label: "NO SECTIONS", colons: true) }
            let left = SectionCount.left(at: t, end: sc.end, beats: s.beats, total: s.tags[i].beats)
            let nth = s.sections[0...i].filter { $0.name == sc.name }.count
            let same = s.sections.filter { $0.name == sc.name }.count
            let bb = s.barBeat(t).map { "BAR \($0.0) . \($0.1)" } ?? ""
            let big = String(format: "-%d", left)
            return BetaReading(big: String(repeating: " ", count: max(0, 4 - big.count)) + big, small: bb,
                               label: (same > 1 ? "\(sc.name) \(nth)" : sc.name).uppercased(), colons: true)
        }
    }

    /// bar . beat . sixteenth (bars counted from the first downbeat, 1-based)
    static func bbt(_ t: Double, _ s: SongData?) -> String {
        guard let s, !s.downbeats.isEmpty else { return "  0.0.0" }
        let d = s.downbeats
        var bi = 0
        var lo = 0, hi = d.count - 1
        while lo <= hi { let mid = (lo + hi) / 2; if d[mid] <= t { bi = mid; lo = mid + 1 } else { hi = mid - 1 } }
        if t < d[0] {
            let len = d.count > 1 ? d[1] - d[0] : 2
            let k = Int(ceil((d[0] - t) / len))
            return String(format: "%3d.1.1", -k + 1)
        }
        let b0 = s.beats.last { $0 <= t } ?? d[bi]
        let b1 = s.beats.first { $0 > t } ?? (b0 + 0.5)
        let beatIn = max(1, s.beats.filter { $0 >= d[bi] - 0.02 && $0 <= t }.count)
        let six = min(4, Int(((t - b0) / max(0.01, b1 - b0)) * 4) + 1)
        return String(format: "%3d.%d.%d", bi + 1, min(beatIn, 9), six)
    }
}

struct BetaDisplay: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock      // v9: a click, a snap or a seek while paused redraws the display too
    @ObservedObject var st = BetaSettings.shared
    var floating = false
    var body: some View {
        let k = CGFloat(st.scale)
        HStack(spacing: 6 * k) {
            let pos = clock.pos
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !m.playing)) { tl in
                Canvas { ctx, size in draw(ctx, size, k, at: m.playing && m.mainInPlayer ? m.player.position : pos, frame: tl.date) }
            }
            .frame(width: 430 * k, height: 78 * k)
            .contentShape(Rectangle())
            .onTapGesture { st.cycle() }
            .help("click: SECTION → TC → REMAIN → BBT")
            VStack(spacing: 3) {
                HStack(spacing: 3) { key("TC"); key("REMAIN") }
                HStack(spacing: 3) { key("SECTION"); key("BBT") }
                HStack(spacing: 3) {
                    Menu {
                        ForEach([25, 30, 24], id: \.self) { f in Button(f == st.fps ? "✓ \(f) fps\(f == 25 ? " (PAL)" : "")" : "   \(f) fps\(f == 25 ? " (PAL)" : "")") { st.fps = f } }
                    } label: { Text("\(st.fps)").font(mono(10, .bold)) }.menuStyle(.borderlessButton).fixedSize().focusable(false)
                    small("−") { st.scale = max(0.6, st.scale - 0.15) }
                    small("+") { st.scale = min(3.0, st.scale + 0.15) }
                    small(floating ? "DOCK" : "⇱") { BetaWindow.shared.toggle() }
                        .help(floating ? "back into the deck" : "TEAR OFF: a floating window above the others")
                }
            }
        }
    }

    func key(_ md: String) -> some View {
        Button { st.mode = md } label: {
            Text(md).font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(st.mode == md ? .black : Color(white: 0.75))
                .frame(width: 58, height: 18)
                .background(RoundedRectangle(cornerRadius: 3).fill(st.mode == md ? LED.lampOn : Color(white: 0.17)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(white: 0.32), lineWidth: 0.8))
        }.buttonStyle(.plain).focusable(false)
    }
    func small(_ l: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(l).font(mono(10, .bold)).foregroundColor(Color(white: 0.8)).frame(minWidth: 18, minHeight: 16).padding(.horizontal, 2)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.17)))
        }.buttonStyle(.plain).focusable(false)
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize, _ k: CGFloat, at t: Double, frame: Date) {
        let W = size.width, H = size.height
        // the bezel and the glass
        let outer = CGRect(x: 0, y: 0, width: W, height: H)
        ctx.fill(Path(roundedRect: outer, cornerRadius: 7 * k), with: .linearGradient(Gradient(colors: [Color(white: 0.34), Color(white: 0.12)]),
                                                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: H)))
        let glass = outer.insetBy(dx: 4 * k, dy: 4 * k)
        ctx.fill(Path(roundedRect: glass, cornerRadius: 4 * k), with: .linearGradient(Gradient(colors: [Color(white: 0.06), Color(white: 0.01), Color(white: 0.03)]),
                                                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: H)))
        // a faint reflection on the glass
        var refl = Path(); refl.move(to: CGPoint(x: glass.minX, y: glass.minY)); refl.addLine(to: CGPoint(x: glass.maxX, y: glass.minY))
        refl.addLine(to: CGPoint(x: glass.maxX, y: glass.minY + glass.height * 0.32)); refl.addLine(to: CGPoint(x: glass.minX, y: glass.minY + glass.height * 0.46)); refl.closeSubpath()
        ctx.fill(refl, with: .color(Color.white.opacity(0.025)))

        let r = BetaReading.at(t, m: m, fps: st.fps, mode: st.mode)

        // the lamps, two columns at the left
        let lamps: [(String, Bool)] = [("TC", st.mode == "TC" || st.mode == "REMAIN"), ("CTL", false), ("U-BIT", false),
                                       ("REMAIN", st.mode == "REMAIN"), (st.mode == "SECTION" || st.mode == "BBT" ? "BEAT" : "TC", true),
                                       ("PLAY", m.playing && m.mainInPlayer), ("LOOP", m.loopOn), ("SNAP", m.snapOn)]
        let lx = glass.minX + 8 * k, ly = glass.minY + 7 * k, lh = (glass.height - 12 * k) / 4
        for (i, (name, on)) in lamps.enumerated() {
            let col = i / 4, row = i % 4
            let p = CGPoint(x: lx + CGFloat(col) * 52 * k, y: ly + CGFloat(row) * lh)
            let dot = CGRect(x: p.x, y: p.y + lh * 0.25, width: 5 * k, height: 5 * k)
            if on { var g = ctx; g.addFilter(.blur(radius: 2.5 * k)); g.fill(Path(ellipseIn: dot.insetBy(dx: -1, dy: -1)), with: .color(LED.lampOn)) }
            ctx.fill(Path(ellipseIn: dot), with: .color(on ? LED.lampOn : Color(white: 0.16)))
            ctx.draw(Text(name).font(.system(size: 7.5 * k, weight: .bold, design: .monospaced)).foregroundColor(on ? LED.lampOn : Color(white: 0.3)),
                     at: CGPoint(x: p.x + 8 * k, y: p.y + lh * 0.25 + 2.5 * k), anchor: .leading)
        }

        // the digits
        let left = glass.minX + 112 * k
        let areaW = glass.maxX - 8 * k - left
        if st.mode == "SECTION" {
            ctx.draw(Text(r.label).font(.system(size: 15 * k, weight: .heavy, design: .monospaced)).foregroundColor(LED.on),
                     at: CGPoint(x: left, y: glass.minY + 15 * k), anchor: .leading)
            ctx.draw(Text(r.small).font(.system(size: 10 * k, weight: .semibold, design: .monospaced)).foregroundColor(LED.on.opacity(0.7)),
                     at: CGPoint(x: left, y: glass.maxY - 13 * k), anchor: .leading)
            let dh = glass.height - 14 * k
            let wBig = LED.width(r.big, digitH: dh)
            LED.draw(ctx, r.big, at: CGPoint(x: glass.maxX - 10 * k - wBig, y: glass.minY + 7 * k), digitH: dh, colonsLit: true)
            ctx.draw(Text("BEATS").font(.system(size: 7.5 * k, weight: .bold, design: .monospaced)).foregroundColor(LED.on.opacity(0.55)),
                     at: CGPoint(x: glass.maxX - 12 * k - wBig, y: glass.maxY - 9 * k), anchor: .trailing)
        } else {
            let dh0 = glass.height - 22 * k
            let need = LED.width(r.big, digitH: dh0)
            let dh = need > areaW ? dh0 * areaW / need : dh0
            let wBig = LED.width(r.big, digitH: dh)
            LED.draw(ctx, r.big, at: CGPoint(x: left + (areaW - wBig) / 2, y: glass.minY + 6 * k), digitH: dh, colonsLit: r.colons)
            ctx.draw(Text(r.small).font(.system(size: 8 * k, weight: .bold, design: .monospaced)).foregroundColor(LED.on.opacity(0.55)),
                     at: CGPoint(x: left + areaW / 2, y: glass.maxY - 7 * k), anchor: .center)
        }
    }
}

/// the torn-off display: a floating window that stays above every other window
final class BetaWindow: NSObject, NSWindowDelegate {
    static let shared = BetaWindow()
    private var win: NSPanel?
    func toggle() { if let w = win, w.isVisible { w.close() } else { show() } }
    func show() {
        if win == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 110), styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.title = "Display · SongAnalyzer (Mantra)"
            p.titleVisibility = .hidden
            p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let v = NSHostingView(rootView: SkinRoot(content: BetaDisplay(m: AppModel.shared, clock: AppModel.shared.clock, floating: true).padding(10).background(Color.black)))
            v.sizingOptions = [.preferredContentSize]
            p.contentView = v
            p.setFrameAutosaveName("SongAnalyzerBeta")
            p.delegate = self
            win = p
        }
        win?.orderFrontRegardless()
        BetaSettings.shared.torn = true
    }
    func windowWillClose(_ n: Notification) { BetaSettings.shared.torn = false }
    var window: NSWindow? { win }
}
