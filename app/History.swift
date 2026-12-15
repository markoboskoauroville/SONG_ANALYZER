// HISTORY (v3). Marko, 15.12.2026: "the app keeps track of what was open and I can go through history and load the songs. It has
// a beautiful history window. Basically, history looks like it actually had opened many, many songs at the same time. But in
// reality, we don't do that. It's just a history window. So it has waveform, it has sections, and it has an open button. And I
// can scroll through the files, open them and play them. At the top, there is a filter button to filter songs which are in the view."
//
// Every opened song is recorded in ~/Library/Application Support/SongAnalyzer/history.json (path, title, artist, folder, first
// and last opened, how many times, BPM, key, djay sections). The window is a scrolling stack of rows that look like loaded decks;
// only the look is many decks: ONE player for the whole app (PLAY on a row stops what plays), each row's waveform comes from a
// small cached overview (RowWave: 600 columns + sections) written when the song is opened, or built from the sidecar, one file at
// a time on one queue, as the row scrolls into view (LazyVStack). Audio files are never decoded here.
import AppKit
import SwiftUI

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: String { path }
    var path: String
    var title: String
    var artist: String
    var folder: String
    var firstOpened: Date
    var lastOpened: Date
    var count: Int
    var bpm: Double?
    var key: String?             // key name, e.g. "Ab major"
    var camelot: String?
    var djaySections: Int
}

final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var entries: [String: HistoryEntry] = [:]
    let file: URL

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SongAnalyzer")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("history.json")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let d = try? Data(contentsOf: file), let list = try? dec.decode([HistoryEntry].self, from: d) {
            entries = Dictionary(list.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }

    func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        let list = entries.values.sorted { $0.lastOpened > $1.lastOpened }
        if let d = try? enc.encode(list) { try? d.write(to: file, options: .atomic) }
    }

    func record(_ s: SongData) {
        let now = Date()
        var e = entries[s.audioPath] ?? HistoryEntry(path: s.audioPath, title: s.title, artist: s.artist,
                                                      folder: ((s.audioPath as NSString).deletingLastPathComponent as NSString).lastPathComponent,
                                                      firstOpened: now, lastOpened: now, count: 0, bpm: nil, key: nil, camelot: nil, djaySections: 0)
        e.title = s.title; e.artist = s.artist; e.lastOpened = now; e.count += 1
        e.bpm = s.bpm; e.key = s.key?.name; e.camelot = s.key?.camelot; e.djaySections = s.sections.count
        entries[s.audioPath] = e
        save()
    }

    /// analysed by "Analyze" in the library: into History without counting it as opened
    func recordAnalysed(_ s: SongData) {
        if entries[s.audioPath] != nil { var e = entries[s.audioPath]!; e.bpm = s.bpm; e.key = s.key?.name; e.camelot = s.key?.camelot; e.djaySections = s.sections.count; entries[s.audioPath] = e; save(); return }
        record(s)
        entries[s.audioPath]?.count = 0
        save()
    }

    func remove(_ path: String) { entries[path] = nil; save() }
    func clear() { entries = [:]; save() }

    /// the file was moved: the entry (and its cached overview) follows it
    func relocate(_ old: String, to new: String) {
        guard var e = entries[old] else { return }
        entries[old] = nil
        e.path = new
        e.folder = ((new as NSString).deletingLastPathComponent as NSString).lastPathComponent
        entries[new] = e
        save()
    }
}

// ---------------------------------------------------------------- the row's overview: 600 columns + sections, cached on disk
struct RowWave {
    var cols: [SongData.Col]
    var duration: Double
    var sections: [Sec]
    var tags: [TagSection]        // v9: the same counts as the deck
    var downbeats: [Double] = []  // v6: for SNAP on the row
}

final class WaveCache: ObservableObject {
    static let shared = WaveCache()
    static let columns = 600
    @Published private(set) var waves: [String: RowWave] = [:]
    @Published private(set) var missing: Set<String> = []      // no sidecar and never opened: nothing to draw yet
    private var pending: Set<String> = []
    private let queue = DispatchQueue(label: "songanalyzer.wavecache", qos: .utility)   // one file at a time
    let dir: URL = {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/community.auroville.songanalyzer/overview")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func cacheFile(_ path: String) -> URL { dir.appendingPathComponent(String(sha256(Data(path.utf8)).prefix(24)) + ".json") }

    /// the opened song's overview, written once it is loaded (main thread: the song is not touched elsewhere then)
    func store(_ s: SongData) {
        guard s.count > 0, s.duration > 0 else { return }
        let w = RowWave(cols: s.columns(WaveCache.columns), duration: s.duration, sections: s.sections, tags: s.tags, downbeats: s.downbeats)
        waves[s.audioPath] = w
        missing.remove(s.audioPath)
        let f = cacheFile(s.audioPath)
        queue.async { WaveCache.write(w, to: f) }
    }

    /// a row came into view: read its cached overview, else build it from the sidecar (never from the audio)
    func request(_ path: String) {
        guard waves[path] == nil, !missing.contains(path), !pending.contains(path) else { return }
        pending.insert(path)
        let f = cacheFile(path)
        queue.async {
            var w = WaveCache.read(f)
            // built again when there is none, when it is from before v9 (no beat counts) or when the song was analysed since
            if w == nil || WaveCache.stale(f, path), SongData.findSidecar(path) != nil {
                let s = SongData(audio: path)
                if s.count > 0, s.duration > 0 {
                    let r = RowWave(cols: s.columns(WaveCache.columns), duration: s.duration, sections: s.sections, tags: s.tags, downbeats: s.downbeats)
                    WaveCache.write(r, to: f)
                    w = r
                } else if var old = w {           // the waveform was made from the audio when he opened it: keep it, count again
                    old.sections = s.sections; old.tags = s.tags; old.downbeats = s.downbeats
                    WaveCache.write(old, to: f)
                    w = old
                }
            }
            DispatchQueue.main.async {
                self.pending.remove(path)
                if let w { self.waves[path] = w } else { self.missing.insert(path) }
            }
        }
    }

    func forget(_ path: String) { waves[path] = nil; missing.remove(path); try? FileManager.default.removeItem(at: cacheFile(path)) }

    static func write(_ w: RowWave, to f: URL) {
        var b = [UInt8](); b.reserveCapacity(w.cols.count * 4)
        for c in w.cols { for v in [c.env, c.lo, c.mi, c.hi] { b.append(UInt8(max(0, min(255, v * 255)))) } }
        let secs: [[String: Any]] = w.tags.map { t in let s = t.sec; return
            ["name": s.name, "label": s.label, "start": s.start, "end": s.end, "colour": s.colour ?? "", "bars": t.bars, "beats": t.beats]
        }
        let j: [String: Any] = ["v": cacheVersion, "duration": w.duration, "cols": Data(b).base64EncodedString(), "sections": secs,
                                "downbeats": w.downbeats.map { ($0 * 1000).rounded() / 1000 }]
        if let d = try? JSONSerialization.data(withJSONObject: j) { try? d.write(to: f, options: .atomic) }
    }

    static let cacheVersion = 9
    static func stale(_ f: URL, _ path: String) -> Bool {
        guard let d = try? Data(contentsOf: f), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              Int(SongData.num(j["v"]) ?? 0) == cacheVersion else { return true }
        func date(_ p: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date }
        guard let c = date(f.path), let s = date(path + ".analysis.json") else { return false }
        return s > c
    }

    static func read(_ f: URL) -> RowWave? {
        guard let d = try? Data(contentsOf: f), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let s = j["cols"] as? String, let raw = Data(base64Encoded: s) else { return nil }
        let b = [UInt8](raw)
        var cols: [SongData.Col] = []
        var i = 0
        while i + 3 < b.count {
            cols.append(SongData.Col(env: Float(b[i]) / 255, lo: Float(b[i + 1]) / 255, mi: Float(b[i + 2]) / 255, hi: Float(b[i + 3]) / 255))
            i += 4
        }
        var tags: [TagSection] = []
        for x in j["sections"] as? [[String: Any]] ?? [] {
            let c = x["colour"] as? String ?? ""
            let sc = Sec(name: x["name"] as? String ?? "?", label: x["label"] as? String ?? "", start: SongData.num(x["start"]) ?? 0,
                            end: SongData.num(x["end"]) ?? 0, colour: c.isEmpty ? nil : c, source: "djay")
            let bars = Int(SongData.num(x["bars"]) ?? 0)
            tags.append(TagSection(sec: sc, beats: Int(SongData.num(x["beats"]) ?? Double(bars * 4)), bars: bars))
        }
        return RowWave(cols: cols, duration: SongData.num(j["duration"]) ?? 0, sections: tags.map { $0.sec }, tags: tags,
                       downbeats: (j["downbeats"] as? [Any] ?? []).compactMap { SongData.num($0) })
    }
}

// ---------------------------------------------------------------- the window
final class HistoryWindow: NSObject, NSWindowDelegate {
    static let shared = HistoryWindow()
    var window: NSWindow?

    func toggle() {
        if let w = window, w.isVisible, w.isKeyWindow { w.orderOut(nil); return }
        show()
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Library · \(APP_NAME)"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 820, height: 480)
            w.backgroundColor = Look.nsBg
            w.delegate = self
            w.contentView = hosted(LibraryView(m: AppModel.shared, lib: LibraryModel.shared, store: LibraryStore.shared, hist: HistoryStore.shared, batch: BatchRunner.shared))
            w.setFrameAutosaveName("SongAnalyzerHistory")
            if !w.setFrameUsingName("SongAnalyzerHistory") { w.center() }
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        hideTitle()
    }

    /// one title only: the system title of this window is never drawn either
    func hideTitle() {
        guard let w = window else { return }
        w.titleVisibility = .hidden
        if let bar = w.standardWindowButton(.closeButton)?.superview {
            for v in bar.subviews { if let t = v as? NSTextField, t.stringValue == w.title { t.isHidden = true } }
        }
    }
    func windowDidBecomeKey(_ n: Notification) { hideTitle() }
    func windowDidResize(_ n: Notification) { hideTitle() }
}

// ---------------------------------------------------------------- one row: a deck that is not loaded
struct HistoryRow: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @ObservedObject var cache: WaveCache
    @ObservedObject var store: NoteStore
    let e: HistoryEntry
    var opened = true

    var exists: Bool { FileManager.default.fileExists(atPath: e.path) }
    var previewing: Bool { m.playerPath == e.path }

    var body: some View {
        let ok = exists
        let key = e.camelot.flatMap { MKey.fromCamelot($0) }
        let v = store.notes[e.path]?.verdict
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Button { m.previewToggle(e.path, queue: nil) } label: {
                    Image(systemName: previewing && m.playing ? "pause.fill" : "play.fill").font(.system(size: 18)).foregroundColor(.white)
                        .frame(width: 46, height: 36)
                        .background(RoundedRectangle(cornerRadius: 6).fill(DJ.deck2))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(previewing && m.playing ? C.green : DJ.line, lineWidth: 1.5))
                }
                .buttonStyle(.plain).focusable(false).disabled(!ok)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.system(size: 18)).foregroundColor(ok ? DJ.text : DJ.grey).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(e.artist).font(.system(size: 14)).foregroundColor(DJ.grey).lineLimit(1)
                        Rectangle().fill(DJ.line).frame(width: 1, height: 14)
                        Text(e.bpm.map { String(format: "%.0f BPM", $0) } ?? "-- BPM").font(.system(size: 14)).foregroundColor(DJ.grey)
                        Rectangle().fill(DJ.line).frame(width: 1, height: 14)
                        Text(e.folder).font(.system(size: 12)).foregroundColor(DJ.grey.opacity(0.8)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if previewing {
                    let (a, b) = timeLeft(max(0, m.player.duration - clock.pos))
                    HStack(alignment: .lastTextBaseline, spacing: 0) {
                        Text(a).font(.system(size: 20).monospacedDigit()).foregroundColor(DJ.text)
                        Text(b).font(.system(size: 14).monospacedDigit()).foregroundColor(DJ.grey)
                    }
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text(e.camelot ?? "--").font(.system(size: 22, weight: .medium)).foregroundColor(DJ.keyColour(key))
                    Text(key?.name ?? "").font(.system(size: 11)).foregroundColor(DJ.grey)
                }
                .frame(width: 92, alignment: .trailing)
            }
            if ok {
                RowOverview(m: m, clock: clock, w: cache.waves[e.path], noWave: cache.missing.contains(e.path), path: e.path)
                    .frame(height: 96)
            } else {
                HStack(spacing: 10) {
                    Text("file moved or missing").font(ui(13, .semibold)).foregroundColor(C.amber)
                    Text(e.path).font(mono(10)).foregroundColor(DJ.grey).lineLimit(1).truncationMode(.middle)
                    BenchButton(label: "LOCATE", color: C.amber) { locate() }
                }
                .frame(height: 78)
            }
            HStack(spacing: 10) {
                BenchButton(label: "OPEN", color: C.accent, enabled: ok) { m.open(path: e.path); AppModel.shared.window?.makeKeyAndOrderFront(nil) }
                Text(opened ? "opened \(dateText(e.lastOpened))\(e.count > 1 ? " · \(e.count) times" : "")" : "not opened yet").font(mono(11)).foregroundColor(DJ.grey)
                Text("\(e.djaySections) djay sections").font(mono(11)).foregroundColor(e.djaySections > 0 ? DJ.grey : C.amber)
                Spacer()
                Text("KEY").font(mono(10, .bold)).foregroundColor(DJ.grey)
                Picker("", selection: Binding(get: { v?.verdict ?? "" }, set: { setVerdict($0) })) {
                    Text("not checked").tag(""); Text("OK").tag("ok"); Text("WRONG").tag("wrong"); Text("unsure").tag("unsure")
                }
                .frame(width: 128)
                if v?.verdict == "wrong" {
                    Picker("", selection: Binding(get: { v?.shouldBe ?? "" }, set: { setShouldBe($0) })) {
                        Text("should be ?").tag("")
                        ForEach(MKey.all, id: \.self) { k in Text("\(k.camelot) · \(k.name)").tag(k.name) }
                    }
                    .frame(width: 170)
                }
                if opened { BenchButton(label: "REMOVE", color: C.red) {
                    if previewing { m.pause() }
                    HistoryStore.shared.remove(e.path); m.log("removed from history: \(e.title)", "MARKO")
                } }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(DJ.deck))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(previewing ? C.green.opacity(0.7) : DJ.line, lineWidth: 1))
        .opacity(ok ? 1 : 0.55)
        .sectionHoverHost()
    }

    func dateText(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "d.M.yyyy HH:mm"; return f.string(from: d) }

    func setVerdict(_ x: String) {
        if x.isEmpty { store.setVerdict(e.path, title: e.title, nil); return }
        var w = store.notes[e.path]?.verdict ?? Verdict(verdict: x, shouldBe: nil, shouldBeCamelot: nil,
                                                       detected: "\(e.key ?? "?") (\(e.camelot ?? ""))", note: "", date: NoteStore.now())
        w.verdict = x
        if x != "wrong" { w.shouldBe = nil; w.shouldBeCamelot = nil }
        w.date = NoteStore.now()
        store.setVerdict(e.path, title: e.title, w)
        m.log("verdict \(x) · \(e.title) (history)", "MARKO")
    }

    func setShouldBe(_ x: String) {
        guard var w = store.notes[e.path]?.verdict else { return }
        w.shouldBe = x.isEmpty ? nil : x; w.shouldBeCamelot = MKey.parse(x)?.camelot; w.date = NoteStore.now()
        store.setVerdict(e.path, title: e.title, w)
    }

    func locate() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.message = "Where is \"\(e.title)\" now?"
        p.directoryURL = URL(fileURLWithPath: (e.path as NSString).deletingLastPathComponent)
        if p.runModal() == .OK, let u = p.url {
            WaveCache.shared.forget(e.path)
            HistoryStore.shared.relocate(e.path, to: u.path)
            m.log("history: \(e.title) is now at \(u.path)", "MARKO")
        }
    }
}

/// the row's overview: djay's look (waveform rising in each section's colour, section chips with their names over it)
struct RowOverview: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    let w: RowWave?
    let noWave: Bool
    let path: String
    @State private var hoverX: CGFloat?
    static let style = TagStyle(nameY: 0, nameH: 18, nameSize: 12, numY: 80, numH: 16, numSize: 11)

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in draw(ctx, size) }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { p in
                    guard let w, w.duration > 0 else { return }
                    let t = Double(p.x / max(1, g.size.width)) * w.duration
                    let pts = Snap.points(m.snapLevel, sections: w.sections, downbeats: w.downbeats, beats: [], duration: w.duration)
                    m.previewSeek(path, (m.snapLevel == "Off" || Snap.bypass) ? t : Snap.nearest(t, in: pts))
                }
                .onContinuousHover { ph in
                    switch ph { case .active(let p): hoverX = p.x; case .ended: hoverX = nil }
                }
                .preference(key: TagHoverKey.self, value: hover(g))
                .accessibilityChildren {
                    TagAccessibility(secs: w?.tags ?? [], duration: w?.duration ?? 1) { i in if let w { m.previewSeek(path, w.tags[i].sec.start) } }
                }
        }
        .background(DJ.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    func hover(_ g: GeometryProxy) -> TagHoverInfo? {
        guard let w, w.duration > 0 else { return nil }
        guard let hx = hoverX ?? m.testHoverX("card", w.tags, g.size.width, { CGFloat($0 / w.duration) * g.size.width }, path: path) else { return nil }
        let t = Double(hx / max(1, g.size.width)) * w.duration
        return w.tags.first { t >= $0.sec.start && t < $0.sec.end }?.hover(at: hx, frame: g.frame(in: .named("tagHost")))
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let W = size.width, h = size.height
        guard let w, w.duration > 0, !w.cols.isEmpty else {
            ctx.draw(Text(noWave ? "no waveform yet: OPEN it once (or SEND TO DJAY) and it is drawn here" : "…")
                .font(.system(size: 12)).foregroundColor(DJ.grey), at: CGPoint(x: 10, y: h / 2), anchor: .leading)
            return
        }
        let dur = w.duration
        func x(_ t: Double) -> CGFloat { CGFloat(t / dur) * W }
        func sec(_ t: Double) -> Sec? { w.sections.first { t >= $0.start && t < $0.end } }
        let st = RowOverview.style
        let waveTop = st.nameH + 3, waveBottom = st.numY - 3
        let wh = waveBottom - waveTop
        let n = w.cols.count
        let cw = W / CGFloat(n)
        for (i, c) in w.cols.enumerated() {
            let t = Double(i) / Double(n) * dur
            drawColumn(ctx, x: CGFloat(i) * cw, w: max(1, cw), mid: waveTop + wh / 2, h: wh, c: c, colour: sec(t).map { DJ.bright($0) },
                       mode: m.waveMode, fromBottom: true)
        }
        drawSectionTags(ctx, w.tags, width: W, style: st, x: x)
        if w.sections.isEmpty {
            ctx.draw(Text("djay sections not read yet").font(.system(size: 11)).foregroundColor(DJ.grey), at: CGPoint(x: 6, y: h - st.numH / 2), anchor: .leading)
        }
        if m.playerPath == path {
            let p = x(clock.pos)
            ctx.fill(Path(CGRect(x: p - 1, y: waveTop - 2, width: 2, height: waveBottom - waveTop + 2)), with: .color(.white))
        }
    }
}
