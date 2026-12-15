// The window: the top bar, then DESK (djay Pro LEFT | SongAnalyzer RIGHT, a draggable divider), COMPARE or VERDICTS, and
// the log at the bottom (draggable). Simple first: the first screen is OPEN and the two halves.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine

enum RootView {
    static func make(_ m: AppModel) -> NSView {
        let left = hosted(DjayPanel(m: m, mirror: m.mirror))
        let right = hosted(OursPanel(m: m, clock: m.clock))
        let desk = BenchSplit(key: "desk", vertical: true, min0: 320, min1: 620, def: 0.40, left, right)
        let tabs = TabSwitch(m: m, desk: desk, compare: hosted(CompareView(m: m)), verdicts: hosted(VerdictsView(m: m, store: m.store)))
        let body = BenchSplit(key: "log", vertical: false, min0: 400, min1: 40, fromEnd: true, def: 110, tabs, hosted(LogView(m: m)))
        let root = HeadBody(hosted(TopBar(m: m)), body, headH: 50)
        let drop = DropView(m: m)
        drop.addSubview(root)
        root.frame = drop.bounds
        root.autoresizingMask = [.width, .height]
        return drop
    }
}

/// the window takes a song dropped anywhere on it
final class DropView: NSView {
    let m: AppModel
    init(m: AppModel) {
        self.m = m
        super.init(frame: NSRect(x: 0, y: 0, width: 1500, height: 900))
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              let u = urls.first else { return false }
        m.open(path: u.path)
        return true
    }
}

/// DESK / COMPARE / VERDICTS: one pane shown at a time
final class TabSwitch: NSView {
    let panes: [String: NSView]
    var cancel: Any?
    init(m: AppModel, desk: NSView, compare: NSView, verdicts: NSView) {
        panes = ["DESK": desk, "COMPARE": compare, "VERDICTS": verdicts]
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        for (_, p) in panes { addSubview(p) }
        show(m.tab)
        cancel = m.$tab.sink { [weak self] t in self?.show(t) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func show(_ t: String) { for (k, p) in panes { p.isHidden = k != t }; needsLayout = true }
    override func layout() { super.layout(); for (_, p) in panes { p.frame = bounds } }
}

// ---------------------------------------------------------------- the top bar
struct TopBar: View {
    @ObservedObject var m: AppModel
    var body: some View {
        HStack(spacing: 14) {
            TopSkin { on in m.window?.level = on ? .floating : .normal }
            Text("SongAnalyzer").font(ui(17, .semibold)).foregroundColor(C.text)
            Text("v\(VERSION)").font(mono(11)).foregroundColor(C.dim)
            BenchButton(label: "OPEN", color: C.accent) { m.openPanel() }
            BenchButton(label: "SONGS", on: m.showSongs, color: C.accent) { m.showSongs.toggle() }
            BenchButton(label: "COLOURS", color: C.accent) { PaletteWindow.shared.toggle() }.help("Section colours: presets, a colour per section kind, the (beats) before the name")
            BenchButton(label: "LIBRARY", color: C.accent) { HistoryWindow.shared.toggle() }.help("Library and History ⌘Y: every song opened, the attached folders, as decks or a table")
            Spacer(minLength: 8)
            ForEach(["DESK", "COMPARE", "VERDICTS"], id: \.self) { t in
                BenchButton(label: t, on: m.tab == t, color: C.accent) { m.tab = t }
            }
            Spacer(minLength: 8)
            BenchButton(label: "LESSONS") { Lessons.open() }
        }
        .padding(.leading, 78).padding(.trailing, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkinPanelBack())
    }
}

// ---------------------------------------------------------------- LEFT: djay Pro, the source
struct DjayPanel: View {
    @ObservedObject var m: AppModel
    @ObservedObject var mirror: DjayMirror

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("djay Pro").font(ui(16, .bold)).foregroundColor(C.text)
                Text("SOURCE").font(mono(11, .bold)).foregroundColor(C.dim)
                Spacer()
                BenchButton(label: "LIVE", on: mirror.live, color: C.green) { mirror.live.toggle() }
                ForEach(["FULL", "DECKS", "DECK 1"], id: \.self) { c in
                    BenchButton(label: c, on: mirror.crop == c, color: C.accent) { mirror.crop = c }
                }
            }
            HStack(spacing: 8) {
                BenchButton(label: m.djayBusy ? "DJAY BUSY…" : "SEND TO DJAY", color: C.amber, enabled: m.song != nil && !m.djayBusy) { m.sendToDjay() }
                    .help("djayan analyze <song> --send --djay-sections: djay analyses it, its BPM, key and sections come back into the sidecar")
                if m.hasLoad {
                    BenchButton(label: "LOAD DECK 1", color: C.amber, enabled: m.song != nil && !m.djayBusy) { m.loadOnDeck() }
                }
                Text(mirror.status).font(mono(10)).foregroundColor(C.dim).lineLimit(1)
                if !mirror.permitted {
                    Button("allow direct capture") { mirror.askPermission() }.buttonStyle(.link).font(ui(10)).focusable(false)
                        .help("System Settings › Privacy › Screen Recording › SongAnalyzer (Mantra): the picture then comes straight from ScreenCaptureKit")
                }
            }
            ZStack {
                Rectangle().fill(Color.black)
                if let img = mirror.shown {
                    Image(decorative: img, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    VStack(spacing: 10) {
                        Text(mirror.status).font(ui(14)).foregroundColor(C.dim)
                        if !mirror.permitted && mirror.image == nil {
                            BenchButton(label: "ALLOW SCREEN RECORDING", color: C.amber) { mirror.askPermission() }
                            Text("System Settings › Privacy › Screen Recording › SongAnalyzer (Mantra), once").font(ui(11)).foregroundColor(C.dim)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            DjayValues(m: m)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkinPage())
    }
}

/// djay's values for this song, as text, from the sidecar
struct DjayValues: View {
    @ObservedObject var m: AppModel
    var body: some View {
        let dj = m.song?.djay
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 18) {
                kv("BPM", dj?.bpm.map { String(format: "%.1f", $0) } ?? "–")
                kv("KEY", dj?.key.map { "\($0.camelot) · \($0.name)" } ?? "–", DJ.keyColour(dj?.key))
                kv("SECTIONS", "\(m.song?.sections.count ?? 0)")
            }
            if let s = m.song {
                if s.sections.isEmpty {
                    Text(s.hasSidecar ? s.sectionsNote : "no sidecar yet: SEND TO DJAY").font(ui(12)).foregroundColor(C.amber)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(s.sections.enumerated()), id: \.offset) { i, sc in
                                HStack(spacing: 8) {
                                    Text("\(i + 1)").font(mono(11)).foregroundColor(C.dim).frame(width: 22, alignment: .trailing)
                                    RoundedRectangle(cornerRadius: 2).fill(DJ.bright(sc)).frame(width: 10, height: 10)
                                    Text(sc.name).font(ui(12, .semibold)).foregroundColor(C.text).frame(width: 110, alignment: .leading)
                                    Text("\(mmss(sc.start)) – \(mmss(sc.end))").font(mono(11)).foregroundColor(C.dim)
                                    Text("\(s.bars(sc)) bars").font(mono(11)).foregroundColor(C.dim)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { m.loopSection(sc) }
                            }
                        }
                    }
                    .frame(maxHeight: 170)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(C.panel.opacity(0.8)))
    }

    func kv(_ k: String, _ v: String, _ c: Color = C.text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(mono(10, .bold)).foregroundColor(C.dim)
            Text(v).font(ui(15, .semibold)).foregroundColor(c)
        }
    }
}

// ---------------------------------------------------------------- RIGHT: SongAnalyzer, ours
struct OursPanel: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock

    var body: some View {
        HStack(spacing: 0) {
            if m.showSongs { SongList(m: m).frame(width: 290) }
            // v9: a window too low for everything scrolls; before, the section bar was cut off at the top
            GeometryReader { g in ScrollView(.vertical) { VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("SongAnalyzer").font(ui(16, .bold)).foregroundColor(C.text)
                    Text("OURS").font(mono(11, .bold)).foregroundColor(C.dim)
                    if let s = m.song { Text(s.facts).font(mono(10)).foregroundColor(C.dim).lineLimit(1) }
                    Spacer()
                    if m.song != nil && !(m.song!.hasSidecar) { Text("no sidecar").font(mono(11, .bold)).foregroundColor(C.amber) }
                    if let s = m.song { Text("waveform: \(s.waveSource)").font(mono(10)).foregroundColor(C.dim) }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                // the deck, djay's look
                VStack(spacing: 0) {
                    DeckTopRow(m: m)
                    SectionBar(m: m, clock: clock).frame(height: 40)
                    ZoomLane(m: m, clock: clock).frame(minHeight: 150, maxHeight: .infinity)
                    Rectangle().fill(DJ.line).frame(height: 1)
                    DeckInfo(m: m, clock: clock)
                    HStack(spacing: 0) {
                        Overview(m: m, clock: clock).padding(.horizontal, 12).padding(.vertical, 4)
                        Rectangle().fill(DJ.line).frame(width: 1)
                        PhraseBox(m: m, clock: clock)
                    }
                    .frame(height: 126)
                    .background(DJ.deck)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .sectionHoverHost()
                .padding(.horizontal, 10)
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    guard let p = providers.first else { return false }
                    _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { m.open(path: u.path) } } }
                    return true
                }
                TransportRow(m: m, clock: clock).padding(.horizontal, 10).padding(.top, 8)
                KeyCheckRow(m: m).padding(.horizontal, 10).padding(.top, 6)
                CuesRow(m: m, clock: clock).padding(.horizontal, 10).padding(.vertical, 6)
            }.frame(width: g.size.width).frame(minHeight: g.size.height) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkinPage())
    }
}

struct TransportRow: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @ObservedObject var beta = BetaSettings.shared
    var body: some View {
        FlowRows(hSpacing: 12, vSpacing: 6) {
            Button { m.togglePlay() } label: {
                Image(systemName: m.playing && m.mainInPlayer ? "pause.fill" : "play.fill").font(.system(size: 24)).foregroundColor(.white)
                    .frame(width: 92, height: 44)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DJ.deck2))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(m.playing ? C.green : DJ.line, lineWidth: 1.5))
            }
            .buttonStyle(.plain).focusable(false)
            HStack(spacing: 6) {
                BenchButton(label: "|◀") { m.seek(0) }
                BenchButton(label: "LOOP", on: m.loopOn, color: C.amber, enabled: m.song?.sections.isEmpty == false) {
                    m.setLoop(!m.loopOn)
                }
            }
            if beta.torn {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(mmss(clock.pos)) / \(mmss(m.duration))").font(mono(13, .semibold)).foregroundColor(C.text)
                    Text(barLine()).font(mono(11)).foregroundColor(C.dim)
                }
            } else {
                BetaDisplay(m: m, clock: clock)       // v7: the Betacam-style display (torn off: a floating window)
            }
            HStack(spacing: 4) {
                Text("ZOOM").font(mono(10, .bold)).foregroundColor(C.dim)
                BenchButton(label: "−") { m.zoomSpan = min(120, m.zoomSpan * 1.5) }
                Text("\(Int(m.zoomSpan)) s").font(mono(11)).foregroundColor(C.dim).frame(width: 40)
                BenchButton(label: "+") { m.zoomSpan = max(3, m.zoomSpan / 1.5) }
            }
            HStack(spacing: 4) {
                Text("WAVE").font(mono(10, .bold)).foregroundColor(C.dim)
                ForEach(["SECTION", "3-BAND"], id: \.self) { w in BenchButton(label: w, on: m.waveMode == w, color: C.accent) { m.waveMode = w } }
            }
            HStack(spacing: 6) {
                Text("SONG").font(mono(10, .bold)).foregroundColor(C.dim)
                Slider(value: $m.songVol, in: 0...1).frame(width: 110)
            }
        }
    }
    func barLine() -> String {
        guard let s = m.song else { return "" }
        var t = ""
        if let bb = s.barBeat(clock.pos) { t = "bar \(bb.0).\(bb.1)" }
        if let sc = s.sectionAt(clock.pos)?.1 { t += "  ·  \(sc.name)" }
        return t
    }
}

// ---------------------------------------------------------------- KEY CHECK: hear whether the key fits
struct KeyCheckRow: View {
    @ObservedObject var m: AppModel
    @State private var note = ""
    var body: some View {
        let det = m.detectedKey
        let v = m.song.flatMap { m.store.note($0.audioPath, title: $0.title).verdict }
        VStack(alignment: .leading, spacing: 6) {
            FlowRows(hSpacing: 12, vSpacing: 6) {
                BenchButton(label: m.droneOn ? "KEY CHECK ON" : "KEY CHECK", on: m.droneOn, color: C.green, enabled: det != nil, widest: "KEY CHECK ON") { m.droneOn.toggle() }
                HStack(spacing: 4) {
                    ForEach(["ROOT+5TH", "TRIAD", "PAD"], id: \.self) { s in BenchButton(label: s, on: m.droneStyle == s, color: C.accent) { m.droneStyle = s } }
                }
                HStack(spacing: 6) {
                    Text("PAD").font(mono(10, .bold)).foregroundColor(C.dim)
                    Slider(value: $m.droneVol, in: 0...1).frame(width: 110)
                }
                HStack(spacing: 4) {
                    BenchButton(label: "−1") { m.keyShift -= 1 }
                    BenchButton(label: "+1") { m.keyShift += 1 }
                    BenchButton(label: m.checkKey.map { $0.minor ? "REL MAJOR" : "REL MINOR" } ?? "RELATIVE", on: m.relative, color: C.amber, widest: "REL MAJOR") { m.relative.toggle() }
                    BenchButton(label: "RESET", enabled: m.keyShift != 0 || m.relative) { m.keyShift = 0; m.relative = false }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("HEARING").font(mono(10, .bold)).foregroundColor(C.dim)
                    Text(m.keyLabel(m.checkKey)).font(ui(14, .bold)).foregroundColor(DJ.keyColour(m.checkKey))
                }
                .frame(width: 130, alignment: .leading)      // the key changes, the row does not move
                VStack(alignment: .leading, spacing: 1) {
                    Text("DETECTED").font(mono(10, .bold)).foregroundColor(C.dim)
                    Text(m.keyLabel(det)).font(ui(12)).foregroundColor(C.text)
                }
            }
            FlowRows(hSpacing: 10, vSpacing: 6) {
                BenchButton(label: "KEY OK", on: v?.verdict == "ok", color: C.green, enabled: det != nil) { m.saveVerdict("ok") }
                BenchButton(label: m.keyShift == 0 && !m.relative ? "WRONG (step to the key that fits)" : "WRONG · SHOULD BE \(m.checkKey?.camelot ?? "")",
                            on: v?.verdict == "wrong", color: C.red, enabled: det != nil && (m.keyShift != 0 || m.relative), widest: "WRONG (step to the key that fits)") { m.saveVerdict("wrong") }
                BenchButton(label: "UNSURE", on: v?.verdict == "unsure", color: C.amber, enabled: det != nil) { m.saveVerdict("unsure") }
                if let v {
                    Text(verdictText(v)).font(ui(12)).foregroundColor(v.verdict == "ok" ? C.green : (v.verdict == "wrong" ? C.red : C.amber))
                }
                if v != nil {
                    TextField("note", text: $note, onCommit: { saveNote() })
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onAppear { note = v?.note ?? "" }
                    BenchButton(label: "SAVE NOTE") { saveNote() }
                    BenchButton(label: "CLEAR VERDICT", color: C.red) {
                        if let s = m.song { m.store.setVerdict(s.audioPath, title: s.title, nil); m.log("verdict cleared", "MARKO"); m.objectWillChange.send() }
                    }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(C.panel.opacity(0.85)))
        .onChange(of: m.song?.audioPath ?? "") { _ in note = v?.note ?? "" }
    }

    func saveNote() {
        guard let s = m.song, var v = m.store.note(s.audioPath, title: s.title).verdict else { return }
        v.note = note; v.date = NoteStore.now()
        m.store.setVerdict(s.audioPath, title: s.title, v)
        m.log("verdict note: \(note)", "MARKO")
    }
}

func verdictText(_ v: Verdict) -> String {
    switch v.verdict {
    case "ok": return "saved: key OK (\(v.detected)) · \(v.date)"
    case "wrong": return "saved: WRONG, should be \(v.shouldBe ?? "?") (\(v.shouldBeCamelot ?? "")) · \(v.date)"
    default: return "saved: unsure · \(v.date)"
    }
}

// ---------------------------------------------------------------- cues: Marko's own, every field editable
struct CuesRow: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State private var editing: UUID?
    var body: some View {
        HStack(spacing: 8) {
            Text("CUES").font(mono(10, .bold)).foregroundColor(C.dim)
            BenchButton(label: "+ CUE", color: C.amber, enabled: m.song != nil) { m.addCue() }
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 6) {
                    ForEach(m.song?.cues ?? []) { c in
                        Text("\(c.name) \(mmss(c.t))").font(mono(11)).foregroundColor(DJ.blue)
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(DJ.deck2))
                            .onTapGesture { m.seek(c.t) }
                            .help("\(c.source)'s cue (read only)")
                    }
                    ForEach(m.userCues) { c in
                        Text("\(c.name) \(mmss(c.t))").font(mono(11, .semibold)).foregroundColor(DJ.hex(0xf5b84a))
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(DJ.deck2))
                            .onTapGesture { m.seek(c.t) }
                            .contextMenu { Button("Edit…") { editing = c.id } }
                            .simultaneousGesture(TapGesture(count: 2).onEnded { editing = c.id })
                            .popover(isPresented: Binding(get: { editing == c.id }, set: { if !$0 { editing = nil } })) {
                                CueEditor(m: m, clock: clock, cue: c) { editing = nil }
                            }
                    }
                }
            }
        }
    }
}

struct CueEditor: View {
    @ObservedObject var m: AppModel
    @ObservedObject var clock: Clock
    @State var cue: UserCue
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CUE").font(ui(14, .bold)).foregroundColor(C.amber)
            TextField("name", text: $cue.name).textFieldStyle(.roundedBorder).frame(width: 240)
            HStack {
                Text("time (s)").font(ui(12)).foregroundColor(C.dim)
                TextField("seconds", value: $cue.t, format: .number.precision(.fractionLength(3))).textFieldStyle(.roundedBorder).frame(width: 110)
                BenchButton(label: "SET TO PLAYHEAD") { cue.t = clock.pos }
            }
            HStack {
                BenchButton(label: "SAVE", color: C.green) {
                    var c = m.userCues
                    if let i = c.firstIndex(where: { $0.id == cue.id }) { c[i] = cue }
                    m.setCues(c); m.log("cue \(cue.name) at \(mmss(cue.t))", "MARKO"); done()
                }
                BenchButton(label: "DELETE", color: C.red) {
                    m.setCues(m.userCues.filter { $0.id != cue.id }); m.log("cue \(cue.name) deleted", "MARKO"); done()
                }
                BenchButton(label: "CANCEL") { done() }
            }
        }
        .padding(14)
        .background(C.panel)
    }
}

// ---------------------------------------------------------------- the song list (~/Downloads/tidaldl)
struct SongList: View {
    @ObservedObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SONGS").font(mono(11, .bold)).foregroundColor(C.dim)
                Spacer()
                BenchButton(label: "↻") { m.rescan() }
            }
            TextField("search", text: $m.filter).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(m.folders) { f in
                        let songs = f.songs.filter { m.filter.isEmpty || $0.name.localizedCaseInsensitiveContains(m.filter) }
                        if !songs.isEmpty {
                            Text(f.name).font(ui(11, .bold)).foregroundColor(C.accent).padding(.top, 6).lineLimit(1)
                            ForEach(songs) { s in
                                HStack(spacing: 6) {
                                    Circle().fill(s.hasSidecar ? C.green : C.dim.opacity(0.4)).frame(width: 6, height: 6)
                                    Text(s.name).font(ui(12)).lineLimit(1)
                                        .foregroundColor(m.song?.audioPath == s.path ? C.amber : C.text)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                                .onTapGesture { m.open(path: s.path) }
                                .help(s.hasSidecar ? "has a sidecar" : "no sidecar yet")
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(C.panel.opacity(0.9))
    }
}

// ---------------------------------------------------------------- COMPARE: djay vs ours (vs rekordbox / Engine)
struct CompareView: View {
    @ObservedObject var m: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("COMPARE · \(m.song?.title ?? "no song")").font(ui(18, .bold)).foregroundColor(C.text)
                Text("djay Pro is the reference; a value that differs from djay's is red (relative key amber). Ours are our analysis, never the song's sections.")
                    .font(ui(12)).foregroundColor(C.dim)
                if let s = m.song { values(s); sectionsTable(s) }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SkinPage())
    }

    func values(_ s: SongData) -> some View {
        let ref = s.djay
        return Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 8) {
            GridRow {
                Text("").frame(width: 90)
                ForEach(s.sources) { src in Text(src.name.uppercased()).font(mono(12, .bold)).foregroundColor(C.accent) }
            }
            GridRow {
                Text("BPM").font(mono(12, .bold)).foregroundColor(C.dim)
                ForEach(s.sources) { src in
                    let bad = ref?.bpm != nil && src.bpm != nil && abs(ref!.bpm! - src.bpm!) > 0.5
                    Text(src.bpm.map { String(format: "%.2f", $0) } ?? "–").font(mono(14, .semibold)).foregroundColor(bad ? C.red : C.text)
                }
            }
            GridRow {
                Text("KEY").font(mono(12, .bold)).foregroundColor(C.dim)
                ForEach(s.sources) { src in
                    let col: Color = {
                        guard let r = ref?.key, let k = src.key else { return C.text }
                        if r == k { return C.text }
                        return r.relative == k ? C.amber : C.red
                    }()
                    Text(src.key.map { "\($0.camelot) · \($0.name)" } ?? "–").font(mono(14, .semibold)).foregroundColor(col)
                }
            }
            GridRow {
                Text("SECTIONS").font(mono(12, .bold)).foregroundColor(C.dim)
                ForEach(s.sources) { src in
                    let bad = ref != nil && !(ref!.sections.isEmpty) && src.sections.count != ref!.sections.count
                    Text("\(src.sections.count)").font(mono(14, .semibold)).foregroundColor(bad ? C.red : C.text)
                }
            }
            if let v = m.store.notes[s.audioPath]?.verdict {
                GridRow {
                    Text("MARKO").font(mono(12, .bold)).foregroundColor(C.dim)
                    Text(verdictText(v)).font(ui(12)).foregroundColor(v.verdict == "ok" ? C.green : C.red).gridCellColumns(max(1, s.sources.count))
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 8).fill(C.panel.opacity(0.9)))
    }

    /// sections side by side: for each djay boundary the nearest boundary of each other source; > one beat apart = red
    func sectionsTable(_ s: SongData) -> some View {
        let others = s.sources.filter { $0.name != "djay" && !$0.sections.isEmpty }
        let beat = s.bpm.map { 60 / $0 } ?? 0.5
        return VStack(alignment: .leading, spacing: 4) {
            Text("SECTIONS · djay's boundaries against the nearest boundary of each other source (within one beat = white)")
                .font(mono(11, .bold)).foregroundColor(C.dim)
            if s.sections.isEmpty {
                Text(s.sectionsNote.isEmpty ? "djay sections not read yet" : s.sectionsNote).font(ui(12)).foregroundColor(C.amber)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 3) {
                GridRow {
                    Text("#").font(mono(11, .bold)).foregroundColor(C.dim)
                    Text("djay").font(mono(11, .bold)).foregroundColor(C.accent)
                    ForEach(others) { o in Text(o.name).font(mono(11, .bold)).foregroundColor(C.accent) }
                }
                ForEach(Array(s.sections.enumerated()), id: \.offset) { i, sc in
                    GridRow {
                        Text("\(i + 1)").font(mono(11)).foregroundColor(C.dim)
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(DJ.bright(sc)).frame(width: 9, height: 9)
                            Text("\(sc.name)  \(mmss(sc.start))").font(mono(12)).foregroundColor(C.text)
                        }
                        ForEach(others) { o in
                            let near = o.sections.min { abs($0.start - sc.start) < abs($1.start - sc.start) }
                            let d = near.map { $0.start - sc.start } ?? .infinity
                            Text(near.map { String(format: "%@  %@  (%+.2f s)", $0.name, mmss($0.start), d) } ?? "–")
                                .font(mono(12)).foregroundColor(abs(d) <= beat ? C.text : C.red)
                        }
                    }
                }
            }
            if let p = (s.doc["sections_match"] as? [String: Any])?["percent"] {
                Text("sections_match (djayan): \(SongData.num(p).map { String(format: "%.1f %%", $0) } ?? "–")").font(mono(11)).foregroundColor(C.dim).padding(.top, 6)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 8).fill(C.panel.opacity(0.9)))
    }
}

// ---------------------------------------------------------------- VERDICTS: every verdict and cue, every field editable
struct VerdictsView: View {
    @ObservedObject var m: AppModel
    @ObservedObject var store: NoteStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("VERDICTS AND CUES").font(ui(18, .bold)).foregroundColor(C.text)
                Text(store.file.path).font(mono(10)).foregroundColor(C.dim).textSelection(.enabled)
                if store.notes.isEmpty { Text("Nothing yet: KEY CHECK a song and press KEY OK, WRONG or UNSURE.").font(ui(13)).foregroundColor(C.dim) }
                ForEach(store.notes.keys.sorted(), id: \.self) { p in
                    if let n = store.notes[p] { VerdictCard(m: m, store: store, n: n) }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SkinPage())
    }
}

struct VerdictCard: View {
    @ObservedObject var m: AppModel
    @ObservedObject var store: NoteStore
    let n: SongNote
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(n.title).font(ui(14, .bold)).foregroundColor(C.text)
                Spacer()
                BenchButton(label: "OPEN") { m.open(path: n.path); m.tab = "DESK" }
                BenchButton(label: "DELETE ALL", color: C.red) { store.remove(n.path); m.log("deleted verdict and cues of \(n.title)", "MARKO") }
            }
            Text(n.path).font(mono(10)).foregroundColor(C.dim).lineLimit(1)
            if let v = n.verdict {
                HStack(spacing: 10) {
                    Text("detected \(v.detected)").font(ui(12)).foregroundColor(C.dim)
                    Picker("", selection: Binding(get: { v.verdict }, set: { x in var w = v; w.verdict = x; if x != "wrong" { w.shouldBe = nil; w.shouldBeCamelot = nil }; w.date = NoteStore.now(); store.setVerdict(n.path, title: n.title, w) })) {
                        Text("key OK").tag("ok"); Text("WRONG").tag("wrong"); Text("unsure").tag("unsure")
                    }.frame(width: 120)
                    if v.verdict == "wrong" {
                        Text("should be").font(ui(12)).foregroundColor(C.dim)
                        Picker("", selection: Binding(get: { v.shouldBe ?? "" }, set: { x in
                            var w = v; w.shouldBe = x; w.shouldBeCamelot = MKey.parse(x)?.camelot; w.date = NoteStore.now(); store.setVerdict(n.path, title: n.title, w)
                        })) {
                            Text("?").tag("")
                            ForEach(MKey.all, id: \.self) { k in Text("\(k.camelot) · \(k.name)").tag(k.name) }
                        }.frame(width: 190)
                    }
                    TextField("note", text: $note, onCommit: { var w = v; w.note = note; w.date = NoteStore.now(); store.setVerdict(n.path, title: n.title, w) })
                        .textFieldStyle(.roundedBorder).frame(width: 240)
                    Text(v.date).font(mono(10)).foregroundColor(C.dim)
                    BenchButton(label: "CLEAR", color: C.red) { store.setVerdict(n.path, title: n.title, nil) }
                }
            }
            if !n.cues.isEmpty {
                ForEach(n.cues) { c in CueLine(store: store, n: n, cue: c) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(C.panel.opacity(0.9)))
        .onAppear { note = n.verdict?.note ?? "" }
    }
}

struct CueLine: View {
    @ObservedObject var store: NoteStore
    let n: SongNote
    @State var cue: UserCue
    var body: some View {
        HStack(spacing: 8) {
            Text("cue").font(mono(10, .bold)).foregroundColor(C.amber)
            TextField("name", text: $cue.name).textFieldStyle(.roundedBorder).frame(width: 160)
            TextField("s", value: $cue.t, format: .number.precision(.fractionLength(3))).textFieldStyle(.roundedBorder).frame(width: 90)
            BenchButton(label: "SAVE", color: C.green) {
                var c = n.cues; if let i = c.firstIndex(where: { $0.id == cue.id }) { c[i] = cue }
                store.setCues(n.path, title: n.title, c)
            }
            BenchButton(label: "DELETE", color: C.red) { store.setCues(n.path, title: n.title, n.cues.filter { $0.id != cue.id }) }
        }
    }
}

// ---------------------------------------------------------------- the log
struct LogView: View {
    @ObservedObject var m: AppModel
    var body: some View {
        ScrollViewReader { r in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(m.lines) { l in
                        HStack(alignment: .top, spacing: 8) {
                            Text(l.time).font(mono(10)).foregroundColor(C.dim)
                            Text(l.source).font(mono(10, .bold)).foregroundColor(colour(l.source)).frame(width: 46, alignment: .leading)
                            Text(l.text).font(mono(11)).foregroundColor(C.text).textSelection(.enabled)
                        }
                        .id(l.id)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .onChange(of: m.lines.count) { _ in if let l = m.lines.last { r.scrollTo(l.id, anchor: .bottom) } }
        }
        .background(C.panel)
    }
    func colour(_ s: String) -> Color {
        switch s { case "ERROR": return C.red; case "DJAY": return C.amber; case "MARKO": return C.green; case "API": return Look.second; default: return C.accent }
    }
}
