// LIBRARY (v4). Marko, 15.12.2026: "I can also send our track analysis to all songs in folder, and then those songs become all
// history. And I can open one of each of them. And also this application has option, same as DJ Pro, has a plus sign to attach
// certain folders. And then when I press play in the folder, it starts to play all the songs, in order, which is in the view, and
// that means I need to have column, each detected parameter, and I can sort by BPM, by key, and also ... get additional data about
// the song [from free internet APIs], and from this data I can also sort things out, like genre, year and ... the identification
// code of the record [ISRC]. And our app can also make USB stick for Pioneer DJ players by simply selecting songs and say add to
// USB drive."
//
// The History window got a LIBRARY sidebar: HISTORY, then the folders attached with "+" (security-scoped bookmarks, remembered in
// ~/Library/Application Support/SongAnalyzer/library.json). One list, two views: CARDS (the History decks) and TABLE (a column
// for every detected value, sortable, columns shown/hidden from the header's menu). FILTER applies to both. PLAY ALL plays the
// list in the order of the view, one song after the other, in the ONE player. Analyze (djayan analyze --batch, one song at a
// time), Get song info (songmeta fetch, the other worker's tool: `meta` in the sidecar) and Add to USB drive (songusb add) work
// on a selection. The app never formats or erases a drive.
import AppKit
import SwiftUI
import Combine

// ---------------------------------------------------------------- attached folders
struct LibFolder: Codable, Identifiable, Equatable {
    var id: String { path }
    var path: String
    var bookmark: Data?
    var name: String { (path as NSString).lastPathComponent }
}

final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()
    @Published private(set) var folders: [LibFolder] = []
    let file: URL

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SongAnalyzer")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("library.json")
        if let d = try? Data(contentsOf: file), let f = try? JSONDecoder().decode([LibFolder].self, from: d) {
            folders = f.map { LibraryStore.resolve($0) }
        }
    }

    static func resolve(_ f: LibFolder) -> LibFolder {
        guard let b = f.bookmark else { return f }
        var stale = false
        if let u = try? URL(resolvingBookmarkData: b, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
            _ = u.startAccessingSecurityScopedResource()
            return LibFolder(path: u.path, bookmark: stale ? (try? u.bookmarkData(options: [.withSecurityScope])) : b)
        }
        return f
    }

    func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted]
        if let d = try? enc.encode(folders) { try? d.write(to: file, options: .atomic) }
    }

    func add(_ u: URL) {
        guard !folders.contains(where: { $0.path == u.path }) else { return }
        let b = try? u.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        folders.append(LibFolder(path: u.path, bookmark: b))
        save()
    }

    func remove(_ path: String) { folders.removeAll { $0.path == path }; save() }

    func addPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.message = "Attach folders of songs to the library"
        p.directoryURL = URL(fileURLWithPath: SongLibrary.root)
        if p.runModal() == .OK { for u in p.urls { add(u) } }
    }
}

// ---------------------------------------------------------------- one song in a list (History or a folder)
struct SongRow: Identifiable, Equatable {
    var id: String { entry.path }
    var entry: HistoryEntry
    var opened: Bool                  // it is in History
    var album = ""
    var duration: Double = 0
    var djayBpm: Double?
    var djayKey: String?              // Camelot · name
    var ourBpm: Double?
    var ourKey: String?
    var sections = 0
    var lufs: Double?
    var verdict = ""
    var genre = "", year = "", label = "", isrc = "", catalog = "", source = ""
    var added: Date = .distantPast
    var hasSidecar = false

    // non-optional sort keys (Table's KeyPathComparator)
    var sTitle: String { entry.title.lowercased() }
    var sArtist: String { entry.artist.lowercased() }
    var sAlbum: String { album.lowercased() }
    var sBpm: Double { entry.bpm ?? -1 }
    var sKey: Int { entry.camelot.flatMap { MKey.fromCamelot($0) }.map { $0.camelotNumber * 2 + ($0.minor ? 0 : 1) } ?? 999 }
    var sDjayBpm: Double { djayBpm ?? -1 }
    var sOurBpm: Double { ourBpm ?? -1 }
    var sLufs: Double { lufs ?? -99 }
    var sOpened: Date { opened ? entry.lastOpened : .distantPast }
    var sFolder: String { entry.folder.lowercased() }
}

enum RowBuilder {
    private static var cache: [String: (Date, SongRow)] = [:]
    private static let lock = NSLock()

    /// a row from the song's sidecar (no waveform decoded), the History entry when there is one; cached by the sidecar's date
    static func row(_ path: String, hist: HistoryEntry?, notes: [String: SongNote]) -> SongRow {
        let sc = path + ".analysis.json"
        let mtime = (try? FileManager.default.attributesOfItem(atPath: sc)[.modificationDate] as? Date) ?? .distantPast
        lock.lock(); let c = cache[path]; lock.unlock()
        var r: SongRow
        if let c, c.0 == mtime { r = c.1 } else {
            r = build(path, sidecar: sc, exists: mtime != .distantPast)
            lock.lock(); cache[path] = (mtime, r); lock.unlock()
        }
        if let h = hist {
            r.entry.firstOpened = h.firstOpened; r.entry.lastOpened = h.lastOpened; r.entry.count = h.count; r.opened = true
            if r.entry.bpm == nil { r.entry.bpm = h.bpm }
            if r.entry.camelot == nil { r.entry.camelot = h.camelot; r.entry.key = h.key }
            if !r.hasSidecar { r.entry.title = h.title; r.entry.artist = h.artist }
        } else { r.opened = false }
        r.verdict = notes[path]?.verdict?.verdict ?? ""
        return r
    }

    static func forget(_ path: String) { lock.lock(); cache[path] = nil; lock.unlock() }

    private static func build(_ path: String, sidecar: String, exists: Bool) -> SongRow {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        var e = HistoryEntry(path: path, title: name, artist: "", folder: folder, firstOpened: .distantPast, lastOpened: .distantPast,
                             count: 0, bpm: nil, key: nil, camelot: nil, djaySections: 0)
        var r = SongRow(entry: e, opened: false)
        r.added = (try? FileManager.default.attributesOfItem(atPath: path)[.creationDate] as? Date) ?? .distantPast
        guard exists, let data = FileManager.default.contents(atPath: sidecar),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return r }
        r.hasSidecar = true
        e.title = (d["title"] as? String) ?? name
        e.artist = (d["artist"] as? String) ?? ""
        r.album = (d["album"] as? String) ?? ""
        r.duration = SongData.num(d["duration_s"]) ?? 0
        let dj = d["djay"] as? [String: Any] ?? [:]
        r.djayBpm = SongData.num(dj["bpm"])
        let djk = MKey.parse(dj["key"])
        r.djayKey = djk.map { "\($0.camelot) · \($0.name)" }
        let g = d["beatgrid"] as? [String: Any] ?? [:]
        let per = ((g["tempo_curve"] as? [String: Any])?["per_bar_bpm"] as? [Any] ?? []).compactMap { SongData.num($0) }.sorted()
        r.ourBpm = per.isEmpty ? nil : per[per.count / 2]
        let ok = MKey.parse(d["key_ours"])
        r.ourKey = ok.map { "\($0.camelot) · \($0.name)" }
        let main = djk ?? MKey.parse(d["key"]) ?? ok
        e.key = main?.name; e.camelot = main?.camelot
        e.bpm = r.djayBpm ?? SongData.num(d["bpm"]) ?? r.ourBpm
        r.sections = (d["djay_sections"] as? [Any])?.count ?? 0
        e.djaySections = r.sections
        r.lufs = SongData.num((d["loudness"] as? [String: Any])?["integrated_lufs"])
        // song info from the internet (songmeta, `meta` in the sidecar): read whatever is there
        let m = d["meta"] as? [String: Any] ?? [:]
        func str(_ ks: [String]) -> String {
            for k in ks { if let v = m[k] { if let s = v as? String { return s }; if let n = v as? NSNumber { return n.stringValue }; if let a = v as? [Any] { return a.map { "\($0)" }.joined(separator: ", ") } } }
            return ""
        }
        r.genre = str(["genre", "genres"]); r.year = str(["year", "release_year", "date"]); r.label = str(["label", "record_label"])
        r.isrc = str(["isrc", "ISRC"]); r.catalog = str(["catalog_number", "catalogue_number", "catno", "catalog"])
        r.source = str(["source", "sources"])
        if r.album.isEmpty { r.album = str(["album"]) }
        r.entry = e
        return r
    }

    static func folderSongs(_ dir: String) -> [String] {
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        for case let u as URL in en where SongLibrary.exts.contains(u.pathExtension.lowercased()) { out.append(u.path) }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

// ---------------------------------------------------------------- the list shown: History or a folder, built off the main thread
final class LibraryModel: ObservableObject {
    static let shared = LibraryModel()
    @Published var source: String = UserDefaults.standard.string(forKey: "lib.source") ?? "HISTORY" {
        didSet { UserDefaults.standard.set(source, forKey: "lib.source"); refresh() }
    }
    @Published var view: String = UserDefaults.standard.string(forKey: "lib.view") ?? "CARDS" { didSet { UserDefaults.standard.set(view, forKey: "lib.view") } }
    @Published private(set) var all: [SongRow] = []
    @Published var loading = false
    @Published var selection = Set<String>()
    @Published var sort: [KeyPathComparator<SongRow>] = [KeyPathComparator(\SongRow.sOpened, order: .reverse)]
    private var gen = 0
    private var obs: [Any] = []

    init() {
        obs.append(HistoryStore.shared.$entries.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { if self?.source == "HISTORY" { self?.refresh() } else { self?.refreshSoft() } }
        })
        obs.append(AppModel.shared.store.$notes.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.refreshSoft() } })
    }

    func refresh() {
        gen += 1
        let g = gen, src = source
        let hist = HistoryStore.shared.entries, notes = AppModel.shared.store.notes
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let paths: [String] = src == "HISTORY" ? Array(hist.keys) : RowBuilder.folderSongs(src)
            let rows = paths.map { RowBuilder.row($0, hist: hist[$0], notes: notes) }
            DispatchQueue.main.async {
                guard g == self.gen else { return }
                self.all = rows; self.loading = false
                self.selection = self.selection.intersection(Set(rows.map { $0.id }))
            }
        }
    }

    /// History or a verdict changed: the same paths, their values again (cached sidecars: cheap)
    func refreshSoft() {
        let hist = HistoryStore.shared.entries, notes = AppModel.shared.store.notes
        all = all.map { RowBuilder.row($0.id, hist: hist[$0.id], notes: notes) }
    }

    func reload(_ paths: [String]) { for p in paths { RowBuilder.forget(p) }; refresh() }
}

// ---------------------------------------------------------------- tools: djayan batch, songmeta, songusb
enum Tool {
    /// the other worker's tools live in DJAY_ANALYSIS_PRIVATE/bin; also found on the PATH (~/.local/bin)
    static func find(_ name: String) -> String? {
        let h = NSHomeDirectory()
        return [h + "/Developer/DJAY_ANALYSIS_PRIVATE/bin/" + name, h + "/.local/bin/" + name, "/opt/homebrew/bin/" + name]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

final class BatchRunner: ObservableObject {
    static let shared = BatchRunner()
    @Published var running = false
    @Published var what = ""
    @Published var done = 0
    @Published var total = 0
    @Published var current = ""
    private var proc: Process?

    func cancel() { proc?.terminate(); AppModel.shared.log("\(what): cancelled after \(done) of \(total)", "MARKO") }

    /// djayan analyze --batch: one song at a time, one JSON line per song; every analysed song goes into History
    func analyze(_ paths: [String]) {
        guard !running, !paths.isEmpty else { return }
        let n = paths.count
        if n > 50 {      // nonsense detector (MANTRA_MANIFEST modules/nonsense-detector.md): ask before a big job
            let a = NSAlert()
            a.messageText = "Analyze \(n) songs?"
            a.informativeText = "djay analyses them one at a time, about 25 s each: roughly \(n * 25 / 60) minutes. djay is busy all that time."
            a.addButton(withTitle: "Analyze \(n)"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        let list = NSTemporaryDirectory() + "songanalyzer_batch_\(Int(Date().timeIntervalSince1970)).txt"
        try? paths.joined(separator: "\n").write(toFile: list, atomically: true, encoding: .utf8)
        start("Analyze", n)
        AppModel.shared.log("Analyze: \(n) songs, djayan analyze --batch --send --djay-sections (djayan holds the djay lease)", "DJAY")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "export PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; djayan analyze --batch \"$1\" --send --djay-sections", "sa", list]
        run(p) { [weak self] line in
            guard let self else { return }
            guard let d = line.data(using: .utf8), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                AppModel.shared.log(line, "DJAY"); return
            }
            self.done += 1
            let path = (j["path"] as? String) ?? (j["file"] as? String) ?? ((j["source"] as? [String: Any])?["path"] as? String) ?? ""
            let name = (path as NSString).lastPathComponent
            self.current = name
            let ok = j["error"] == nil
            AppModel.shared.log("analyzed \(self.done)/\(self.total): \(name)\(ok ? "" : " · ERROR \(j["error"] ?? "")")", ok ? "DJAY" : "ERROR")
            if ok, !path.isEmpty {
                DispatchQueue.global(qos: .utility).async {
                    let s = SongData(audio: path)
                    DispatchQueue.main.async { HistoryStore.shared.recordAnalysed(s); WaveCache.shared.store(s); RowBuilder.forget(path) }
                }
            }
        }
    }

    /// songmeta fetch <files...> --json: genre, year, label, ISRC ... into the sidecar's `meta`
    func songInfo(_ paths: [String]) {
        guard !running, !paths.isEmpty else { return }
        guard let tool = Tool.find("songmeta") else {
            AppModel.shared.log("Get song info: songmeta is not ready yet (the metadata worker is building it)", "ERROR")
            alert("Song info is not ready yet", "The tool songmeta (DJAY_ANALYSIS_PRIVATE/bin) does not exist yet. The columns stay empty until it does.")
            return
        }
        start("Song info", paths.count)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["fetch"] + paths + ["--json"]
        run(p) { [weak self] line in
            guard let self else { return }
            if line.hasPrefix("{") { self.done += 1 }
            AppModel.shared.log("songmeta: \(line.prefix(220))", "DJAY")
        } end: { LibraryModel.shared.reload(paths) }
    }

    /// songusb add --volume <path> <files...>: only after Marko confirmed the volume; never a format or an erase
    func toUSB(_ paths: [String], volume: URL) {
        guard !running, !paths.isEmpty else { return }
        guard let tool = Tool.find("songusb") else {
            alert("USB writer not ready yet", "The tool songusb (DJAY_ANALYSIS_PRIVATE/bin) does not exist yet. Nothing was written.")
            return
        }
        start("USB", paths.count)
        AppModel.shared.log("Add to USB: \(paths.count) songs -> \(volume.path)", "MARKO")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["add", "--volume", volume.path] + paths
        run(p) { [weak self] line in
            guard let self else { return }
            if line.hasPrefix("{") || line.lowercased().hasPrefix("added") { self.done += 1 }
            AppModel.shared.log("songusb: \(line.prefix(220))", "DJAY")
        }
    }

    private func start(_ w: String, _ n: Int) { what = w; total = n; done = 0; current = ""; running = true }

    private func run(_ p: Process, line: @escaping (String) -> Void, end: (() -> Void)? = nil) {
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        var pending = ""
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            pending += s
            while let r = pending.firstIndex(of: "\n") {
                let l = String(pending[..<r]); pending = String(pending[pending.index(after: r)...])
                if !l.trimmingCharacters(in: .whitespaces).isEmpty { DispatchQueue.main.async { line(l) } }
            }
        }
        p.terminationHandler = { [weak self] pr in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                AppModel.shared.log("\(self.what): finished, \(self.done) of \(self.total) (exit \(pr.terminationStatus))", pr.terminationStatus == 0 ? "DJAY" : "ERROR")
                self.running = false; self.proc = nil
                end?()
                LibraryModel.shared.refresh()
            }
        }
        do { try p.run(); proc = p } catch { running = false; AppModel.shared.log("\(what): cannot start (\(error.localizedDescription))", "ERROR") }
    }

    func alert(_ t: String, _ s: String) { let a = NSAlert(); a.messageText = t; a.informativeText = s; a.runModal() }
}

/// "Add to USB drive…": pick a mounted volume, see its name and free space, confirm; nothing is formatted or erased
enum USBPicker {
    static func volumes() -> [(URL, String, Int64)] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeAvailableCapacityKey, .volumeIsInternalKey, .volumeIsBrowsableKey]
        let vs = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return vs.compactMap { u in
            guard let r = try? u.resourceValues(forKeys: Set(keys)), r.volumeIsInternal != true, u.path.hasPrefix("/Volumes/") else { return nil }
            return (u, r.volumeName ?? u.lastPathComponent, Int64(r.volumeAvailableCapacity ?? 0))
        }
    }

    static func run(_ paths: [String]) {
        guard Tool.find("songusb") != nil else {
            BatchRunner.shared.alert("USB writer not ready yet", "The tool songusb (DJAY_ANALYSIS_PRIVATE/bin) does not exist yet. Nothing was written.")
            return
        }
        let vs = volumes()
        guard !vs.isEmpty else { BatchRunner.shared.alert("No USB drive", "Plug in the USB stick for the Pioneer player, then try again."); return }
        let a = NSAlert()
        a.messageText = "Add \(paths.count) songs to a USB drive"
        a.informativeText = "Choose the drive. The songs are added; nothing on the drive is formatted or erased."
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        for (u, n, free) in vs {
            pop.addItem(withTitle: "\(n)  ·  \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free  ·  \(u.path)")
        }
        a.accessoryView = pop
        a.addButton(withTitle: "Add to this drive"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let (u, n, free) = vs[max(0, pop.indexOfSelectedItem)]
        let c = NSAlert()
        c.messageText = "Write \(paths.count) songs to \"\(n)\"?"
        c.informativeText = "\(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free on \(u.path). Nothing is erased."
        c.addButton(withTitle: "Write"); c.addButton(withTitle: "Cancel")
        if c.runModal() == .alertFirstButtonReturn { BatchRunner.shared.toUSB(paths, volume: u) }
    }
}
