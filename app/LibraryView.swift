// The Library window (v4; the History window of v3 grown a sidebar): LIBRARY sidebar (HISTORY, the attached folders, "+"),
// FILTER on top, CARDS (the History decks) or TABLE (every detected value as a column), PLAY ALL with "now playing n of N".
import AppKit
import SwiftUI

struct LibraryView: View {
    @ObservedObject var m: AppModel
    @ObservedObject var lib: LibraryModel
    @ObservedObject var store: LibraryStore
    @ObservedObject var hist: HistoryStore
    @ObservedObject var batch: BatchRunner
    @AppStorage("hist.text") private var text = ""
    @AppStorage("hist.key") private var key = ""
    @AppStorage("hist.bpmMin") private var bpmMin = ""
    @AppStorage("hist.bpmMax") private var bpmMax = ""
    @AppStorage("hist.folder") private var folder = ""
    @AppStorage("hist.sections") private var onlySections = false
    @AppStorage("hist.verdict") private var verdict = ""
    @AppStorage("hist.filterOpen") private var filterOpen = true

    var isHistory: Bool { lib.source == "HISTORY" }

    /// the list in view: filtered, then sorted (the same for CARDS and TABLE, and for PLAY ALL)
    var rows: [SongRow] {
        let lo = Double(bpmMin), hi = Double(bpmMax)
        let r = lib.all.filter { r in
            let e = r.entry
            if !text.isEmpty {
                let hay = "\(e.title) \(e.artist) \(e.folder) \(r.album) \(r.genre) \(r.label) \(r.isrc)"
                if !hay.localizedCaseInsensitiveContains(text) { return false }
            }
            if !key.isEmpty, e.camelot != key { return false }
            if let lo, (e.bpm ?? -1) < lo { return false }
            if let hi, (e.bpm ?? 1e9) > hi { return false }
            if !folder.isEmpty, e.folder != folder { return false }
            if onlySections, e.djaySections == 0 { return false }
            switch verdict {
            case "wrong": if r.verdict != "wrong" { return false }
            case "unchecked": if !r.verdict.isEmpty { return false }
            case "ok": if r.verdict != "ok" { return false }
            default: break
            }
            return true
        }
        return r.sorted(using: lib.sort)
    }

    var body: some View {
        let list = rows
        HStack(spacing: 0) {
            Sidebar(lib: lib, store: store, hist: hist)
                .frame(width: 220)
            Rectangle().fill(C.line).frame(width: 1)
            VStack(spacing: 0) {
                header(list)
                if filterOpen { filterBar.padding(.horizontal, 14).padding(.vertical, 8).background(C.panel.opacity(0.9)) }
                if batch.running { progress }
                if !m.queue.isEmpty { nowPlaying }
                if lib.view == "TABLE" {
                    SongTable(m: m, lib: lib, rows: list)
                } else {
                    cards(list)
                }
            }
        }
        .background(SkinPage())
        .onAppear { if lib.all.isEmpty { lib.refresh() } }
    }

    func header(_ list: [SongRow]) -> some View {
        FlowRows(hSpacing: 12, vSpacing: 6) {
            HStack(spacing: 10) {
                Text(isHistory ? "HISTORY" : (lib.source as NSString).lastPathComponent).font(ui(17, .semibold)).foregroundColor(C.text).lineLimit(1)
                Text(lib.loading ? "reading…" : "\(list.count) of \(lib.all.count) songs").font(mono(11)).foregroundColor(C.dim)
            }
            HStack(spacing: 6) {
                BenchButton(label: "▶ PLAY ALL", color: C.green, enabled: !list.isEmpty) { m.playAll(list.map { $0.id }) }
                    .help("plays the songs in the order of this view, one after the other")
                BenchButton(label: "ANALYZE \(lib.selection.isEmpty ? "ALL" : "\(lib.selection.count)")", color: C.amber, enabled: !list.isEmpty && !batch.running) {
                    batch.analyze(lib.selection.isEmpty ? list.map { $0.id } : list.map { $0.id }.filter { lib.selection.contains($0) })
                }
                .help("djayan analyze --batch: djay's BPM, key and sections, one song at a time; each song then goes into History")
            }
            HStack(spacing: 4) {
                ForEach(["CARDS", "TABLE"], id: \.self) { v in BenchButton(label: v, on: lib.view == v, color: C.accent) { lib.view = v } }
            }
            HStack(spacing: 6) {
                BenchButton(label: filterOpen ? "FILTER ▴" : "FILTER ▾", on: filterOpen || isFiltered, color: C.accent) { filterOpen.toggle() }
                if isFiltered { BenchButton(label: "SHOW ALL") { resetFilter() } }
                if isHistory { BenchButton(label: "CLEAR HISTORY", color: C.red, enabled: !hist.entries.isEmpty) { confirmClear() } }
            }
        }
        .padding(.leading, 14).padding(.trailing, 14).padding(.top, 34).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SkinPanelBack())
    }

    var progress: some View {
        HStack(spacing: 10) {
            Text(batch.what.uppercased()).font(mono(11, .bold)).foregroundColor(C.amber)
            ProgressView(value: Double(batch.done), total: Double(max(1, batch.total))).frame(width: 260)
            Text("\(batch.done) of \(batch.total)  \(batch.current)").font(mono(11)).foregroundColor(C.text).lineLimit(1)
            Spacer()
            BenchButton(label: "CANCEL", color: C.red) { batch.cancel() }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).background(C.panel)
    }

    var nowPlaying: some View {
        let cur = m.queueIndex < m.queue.count ? m.queue[m.queueIndex] : ""
        return HStack(spacing: 10) {
            Text("NOW PLAYING \(m.queueIndex + 1) of \(m.queue.count)").font(mono(11, .bold)).foregroundColor(C.green)
            Text(((cur as NSString).lastPathComponent as NSString).deletingPathExtension).font(ui(13, .semibold)).foregroundColor(C.text).lineLimit(1)
            Text("shuffle off").font(mono(10)).foregroundColor(C.dim)
            Spacer()
            BenchButton(label: "◀◀ PREV", enabled: m.queueIndex > 0) { m.queueStep(-1) }
            BenchButton(label: m.playing && !m.mainInPlayer ? "❚❚" : "▶", color: C.green) { m.previewToggle(cur) }
            BenchButton(label: "NEXT ▶▶", enabled: m.queueIndex + 1 < m.queue.count) { m.queueStep(1) }
            BenchButton(label: "STOP", color: C.red) { m.stopQueue() }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).background(C.panel)
    }

    func cards(_ list: [SongRow]) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if list.isEmpty && !lib.loading {
                    Text(lib.all.isEmpty ? (isHistory ? "Nothing opened yet: every song opened in the main window comes here." : "No songs in this folder.") : "No song fits the filter.")
                        .font(ui(14)).foregroundColor(C.dim).padding(30)
                }
                ForEach(list) { r in
                    HistoryRow(m: m, clock: m.previewClock, cache: WaveCache.shared, store: m.store, e: r.entry, opened: r.opened)
                        .onAppear { WaveCache.shared.request(r.id) }
                        .contextMenu { SelectionMenu(m: m, lib: lib, paths: [r.id]) }
                }
            }
            .padding(12)
        }
    }

    var isFiltered: Bool { !text.isEmpty || !key.isEmpty || !bpmMin.isEmpty || !bpmMax.isEmpty || !folder.isEmpty || onlySections || !verdict.isEmpty }
    func resetFilter() { text = ""; key = ""; bpmMin = ""; bpmMax = ""; folder = ""; onlySections = false; verdict = "" }

    func order(_ c: String) -> Int { MKey.fromCamelot(c).map { $0.camelotNumber * 2 + ($0.minor ? 0 : 1) } ?? 999 }

    var filterBar: some View {
        let folders = Array(Set(lib.all.map { $0.entry.folder })).sorted()
        let keys = Array(Set(lib.all.compactMap { $0.entry.camelot })).sorted { order($0) < order($1) }
        return FlowRows(hSpacing: 14, vSpacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(C.dim)
                TextField("title, artist, folder, genre, ISRC", text: $text).textFieldStyle(.roundedBorder).frame(width: 230)
            }
            HStack(spacing: 6) {
                Text("KEY").font(mono(10, .bold)).foregroundColor(C.dim)
                Picker("", selection: $key) {
                    Text("any").tag("")
                    ForEach(keys, id: \.self) { c in Text("\(c) · \(MKey.fromCamelot(c)?.name ?? "")").tag(c) }
                }.frame(width: 160)
            }
            HStack(spacing: 6) {
                Text("BPM").font(mono(10, .bold)).foregroundColor(C.dim)
                TextField("from", text: $bpmMin).textFieldStyle(.roundedBorder).frame(width: 56)
                Text("–").foregroundColor(C.dim)
                TextField("to", text: $bpmMax).textFieldStyle(.roundedBorder).frame(width: 56)
            }
            HStack(spacing: 6) {
                Text("FOLDER").font(mono(10, .bold)).foregroundColor(C.dim)
                Picker("", selection: $folder) {
                    Text("any").tag("")
                    ForEach(folders, id: \.self) { f in Text(f).tag(f) }
                }.frame(width: 200)
            }
            Toggle("has djay sections", isOn: $onlySections).toggleStyle(.checkbox).foregroundColor(C.text).font(ui(12))
            HStack(spacing: 6) {
                Text("KEY VERDICT").font(mono(10, .bold)).foregroundColor(C.dim)
                Picker("", selection: $verdict) {
                    Text("any").tag(""); Text("wrong").tag("wrong"); Text("not checked").tag("unchecked"); Text("OK").tag("ok")
                }.frame(width: 130)
            }
            HStack(spacing: 4) {
                Text("SORT").font(mono(10, .bold)).foregroundColor(C.dim)
                sortButton("LAST OPENED", KeyPathComparator(\SongRow.sOpened, order: .reverse))
                sortButton("TITLE", KeyPathComparator(\SongRow.sTitle))
                sortButton("BPM", KeyPathComparator(\SongRow.sBpm))
                sortButton("KEY", KeyPathComparator(\SongRow.sKey))
            }
        }
    }

    func sortButton(_ label: String, _ c: KeyPathComparator<SongRow>) -> some View {
        BenchButton(label: label, on: lib.sort.first == c, color: C.accent) { lib.sort = [c] }
    }

    func confirmClear() {
        let a = NSAlert()
        a.messageText = "Clear the whole history?"
        a.informativeText = "\(hist.entries.count) songs leave the history. The songs, their sidecars and your key verdicts stay."
        a.addButton(withTitle: "Clear"); a.addButton(withTitle: "Cancel")
        a.alertStyle = .warning
        if a.runModal() == .alertFirstButtonReturn { hist.clear(); m.log("history cleared", "MARKO") }
    }
}

// ---------------------------------------------------------------- the LIBRARY sidebar: HISTORY and the attached folders
struct Sidebar: View {
    @ObservedObject var lib: LibraryModel
    @ObservedObject var store: LibraryStore
    @ObservedObject var hist: HistoryStore
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("LIBRARY").font(mono(11, .bold)).foregroundColor(C.dim)
                Spacer()
                Button { store.addPanel() } label: { Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundColor(C.text) }
                    .buttonStyle(.plain).focusable(false).help("attach a folder of songs")
            }
            .padding(.top, 36).padding(.bottom, 6)
            item("HISTORY", "clock.arrow.circlepath", "History", "\(hist.entries.count)")
            Text("FOLDERS").font(mono(10, .bold)).foregroundColor(C.dim).padding(.top, 10)
            if store.folders.isEmpty {
                Text("+ attaches a folder").font(ui(11)).foregroundColor(C.dim)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.folders) { f in
                        item(f.path, "folder", f.name, nil)
                            .contextMenu {
                                Button("Analyze this folder") { BatchRunner.shared.analyze(RowBuilder.folderSongs(f.path)) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) }
                                Divider()
                                Button("Remove from the library") { if lib.source == f.path { lib.source = "HISTORY" }; store.remove(f.path) }
                            }
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(C.panel.opacity(0.92))
    }

    func item(_ id: String, _ icon: String, _ name: String, _ count: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(lib.source == id ? C.onAccent : C.dim).frame(width: 16)
            Text(name).font(ui(13)).foregroundColor(lib.source == id ? C.onAccent : C.text).lineLimit(1)
            Spacer()
            if let count { Text(count).font(mono(10)).foregroundColor(lib.source == id ? C.onAccent : C.dim) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 5).fill(lib.source == id ? C.accent : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { lib.source = id }
        .help(id == "HISTORY" ? "every song opened or analysed" : id)
    }
}

// ---------------------------------------------------------------- what a selection can do
struct SelectionMenu: View {
    let m: AppModel
    let lib: LibraryModel
    let paths: [String]
    var body: some View {
        if paths.count == 1 {
            Button("Open") { m.open(path: paths[0]); m.window?.makeKeyAndOrderFront(nil) }
            Button("Play") { m.previewToggle(paths[0]) }
            Divider()
        }
        Button("Analyze \(paths.count == 1 ? "" : "\(paths.count) songs")") { BatchRunner.shared.analyze(paths) }
        Button(Tool.find("songmeta") == nil ? "Get song info (not ready yet)" : "Get song info") { BatchRunner.shared.songInfo(paths) }
        Button(Tool.find("songusb") == nil ? "Add to USB drive… (USB writer not ready yet)" : "Add to USB drive…") { USBPicker.run(paths) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }
    }
}

// ---------------------------------------------------------------- TABLE: a column for every detected value
struct SongTable: View {
    @ObservedObject var m: AppModel
    @ObservedObject var lib: LibraryModel
    let rows: [SongRow]
    /// which columns are shown and their order and widths (the header's menu), remembered
    @State private var columns: TableColumnCustomization<SongRow> = {
        if let d = UserDefaults.standard.data(forKey: "songTableColumns"),
           let c = try? JSONDecoder().decode(TableColumnCustomization<SongRow>.self, from: d) { return c }
        return TableColumnCustomization<SongRow>()
    }()

    var body: some View {
        Table(rows, selection: $lib.selection, sortOrder: $lib.sort, columnCustomization: $columns) {
            colsA
            colsB
            colsC
        }
        .contextMenu(forSelectionType: String.self) { ids in
            SelectionMenu(m: m, lib: lib, paths: rows.map { $0.id }.filter { ids.contains($0) })
        } primaryAction: { ids in
            if let p = ids.first { m.previewToggle(p) }
        }
        .onChange(of: columns) { c in if let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: "songTableColumns") } }
    }


    typealias Cmp = KeyPathComparator<SongRow>

    func txt(_ s: String, _ c: Color = C.text, mono m: Bool = false) -> Text { Text(s).font(m ? mono(11) : ui(12)).foregroundColor(c) }
    func num(_ v: Double?, _ f: String = "%.1f") -> String { v.map { String(format: f, $0) } ?? "" }
    func stateIcon(_ r: SongRow) -> some View {
        let now = m.playerPath == r.id
        return Image(systemName: now && m.playing ? "speaker.wave.2.fill" : (r.opened ? "clock" : "circle.dotted"))
            .foregroundColor(now ? C.green : C.dim)
    }
    func keyCell(_ r: SongRow) -> Text {
        let k: MKey? = r.entry.camelot.flatMap { MKey.fromCamelot($0) }
        return Text(r.entry.camelot ?? "").font(mono(12, .bold)).foregroundColor(DJ.keyColour(k))
    }
    func ourBpmCell(_ r: SongRow) -> Text {
        var bad = false
        if let a = r.djayBpm, let b = r.ourBpm { bad = abs(a - b) > 0.5 }
        return txt(num(r.ourBpm), bad ? C.red : C.text, mono: true)
    }
    func ourKeyCell(_ r: SongRow) -> Text {
        let bad = r.ourKey != nil && r.djayKey != nil && r.ourKey != r.djayKey
        return txt(r.ourKey ?? "", bad ? C.red : C.text)
    }
    func verdictCell(_ r: SongRow) -> Text {
        let c: Color = r.verdict == "ok" ? C.green : (r.verdict == "wrong" ? C.red : C.amber)
        return Text(r.verdict == "ok" ? "OK" : r.verdict.uppercased()).font(mono(11, .bold)).foregroundColor(c)
    }
    func dateCell(_ d: Date, _ show: Bool) -> Text { txt(show && d != .distantPast ? shortDate(d) : "", C.text, mono: true) }

    @TableColumnBuilder<SongRow, Cmp>
    var colsA: some TableColumnContent<SongRow, Cmp> {
        TableColumn("", value: \SongRow.sOpened) { (r: SongRow) in stateIcon(r) }.width(22).customizationID("state")
        TableColumn("Title", value: \SongRow.sTitle) { (r: SongRow) in txt(r.entry.title) }.width(min: 120, ideal: 220).customizationID("title")
        TableColumn("Artist", value: \SongRow.sArtist) { (r: SongRow) in txt(r.entry.artist) }.width(min: 80, ideal: 150).customizationID("artist")
        TableColumn("Album", value: \SongRow.sAlbum) { (r: SongRow) in txt(r.album) }.width(min: 60, ideal: 140).customizationID("album")
        TableColumn("Time", value: \SongRow.duration) { (r: SongRow) in txt(r.duration > 0 ? clockText(r.duration) : "", C.text, mono: true) }.width(52).customizationID("time")
        TableColumn("BPM", value: \SongRow.sBpm) { (r: SongRow) in txt(num(r.entry.bpm), C.text, mono: true) }.width(52).customizationID("bpm")
        TableColumn("Key", value: \SongRow.sKey) { (r: SongRow) in keyCell(r) }.width(44).customizationID("camelot")
        TableColumn("Key name", value: \SongRow.sKey) { (r: SongRow) in txt(r.entry.key ?? "") }.width(min: 60, ideal: 90).customizationID("keyname")
    }

    @TableColumnBuilder<SongRow, Cmp>
    var colsB: some TableColumnContent<SongRow, Cmp> {
        TableColumn("djay BPM", value: \SongRow.sDjayBpm) { (r: SongRow) in txt(num(r.djayBpm), C.text, mono: true) }.width(62).customizationID("djaybpm")
        TableColumn("djay key", value: \SongRow.sKey) { (r: SongRow) in txt(r.djayKey ?? "") }.width(min: 60, ideal: 110).customizationID("djaykey")
        TableColumn("our BPM", value: \SongRow.sOurBpm) { (r: SongRow) in ourBpmCell(r) }.width(62).customizationID("ourbpm")
        TableColumn("our key", value: \SongRow.sKey) { (r: SongRow) in ourKeyCell(r) }.width(min: 60, ideal: 110).customizationID("ourkey")
        TableColumn("Sections", value: \SongRow.sections) { (r: SongRow) in txt(r.sections > 0 ? "\(r.sections)" : "", C.text, mono: true) }.width(58).customizationID("sections")
        TableColumn("LUFS", value: \SongRow.sLufs) { (r: SongRow) in txt(num(r.lufs), C.text, mono: true) }.width(48).customizationID("lufs")
        TableColumn("Verdict", value: \SongRow.verdict) { (r: SongRow) in verdictCell(r) }.width(62).customizationID("verdict")
        TableColumn("Folder", value: \SongRow.sFolder) { (r: SongRow) in txt(r.entry.folder) }.width(min: 60, ideal: 140).customizationID("folder")
    }

    @TableColumnBuilder<SongRow, Cmp>
    var colsC: some TableColumnContent<SongRow, Cmp> {
        TableColumn("Genre", value: \SongRow.genre) { (r: SongRow) in txt(r.genre) }.width(min: 50, ideal: 100).customizationID("genre")
        TableColumn("Year", value: \SongRow.year) { (r: SongRow) in txt(r.year, C.text, mono: true) }.width(48).customizationID("year")
        TableColumn("Label", value: \SongRow.label) { (r: SongRow) in txt(r.label) }.width(min: 50, ideal: 110).customizationID("label")
        TableColumn("ISRC", value: \SongRow.isrc) { (r: SongRow) in txt(r.isrc, C.text, mono: true) }.width(min: 60, ideal: 110).customizationID("isrc")
        TableColumn("Cat. no.", value: \SongRow.catalog) { (r: SongRow) in txt(r.catalog, C.text, mono: true) }.width(min: 50, ideal: 90).customizationID("catalog")
        TableColumn("Source", value: \SongRow.source) { (r: SongRow) in txt(r.source) }.width(min: 50, ideal: 90).customizationID("source")
        TableColumn("Added", value: \SongRow.added) { (r: SongRow) in dateCell(r.added, true) }.width(84).customizationID("added")
        TableColumn("Last opened", value: \SongRow.sOpened) { (r: SongRow) in dateCell(r.entry.lastOpened, r.opened) }.width(84).customizationID("opened")
    }

    func exists(_ r: SongRow) -> Bool { FileManager.default.fileExists(atPath: r.id) }
}

func clockText(_ s: Double) -> String { let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60) }
func shortDate(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "d.M.yy"; return f.string(from: d) }
