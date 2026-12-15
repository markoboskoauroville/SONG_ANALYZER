// The app's one model: the song, the player, the KEY CHECK, the log, the song list, the verdicts and cues.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// the playhead, apart from the model so only the drawings redraw 30 times a second
final class Clock: ObservableObject {
    @Published var pos: Double = 0
}

struct LogLine: Identifiable {
    let id = UUID()
    let time: String
    let source: String         // APP, MARKO, DJAY, ERROR
    let text: String
}

final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let openNotification = Notification.Name("community.auroville.songanalyzer.open")
    /// commands for tests and other programs, without the mouse or keys (object = "play", "seek:30", "drone:on" ...)
    static let cmdNotification = Notification.Name("community.auroville.songanalyzer.cmd")

    weak var window: NSWindow?
    let player = Player()
    let mirror = DjayMirror()
    let clock = Clock()
    /// the History window's playhead (the row that is playing)
    let previewClock = Clock()
    /// which file is in the ONE player: the main song or a History row (Marko, 15.12.2026: only the look is many decks)
    @Published var playerPath: String?
    private var mainPausedAt: Double = 0
    let store = NoteStore()

    @Published var song: SongData?
    @Published var loading = false
    @Published var tab: String = UserDefaults.standard.string(forKey: "tab") ?? "DESK" { didSet { UserDefaults.standard.set(tab, forKey: "tab") } }
    @Published var showSongs = UserDefaults.standard.bool(forKey: "showSongs") { didSet { UserDefaults.standard.set(showSongs, forKey: "showSongs") } }
    @Published var folders: [SongFolder] = []
    @Published var filter = ""
    @Published var lines: [LogLine] = []
    @Published var playing = false
    @Published var loopOn = false
    // v6: SNAP (Ableton-like grid menu), JUMP quantise, the section selection (shift-click = a range)
    @Published var snapLevel: String = UserDefaults.standard.string(forKey: "snapLevel") ?? "Bar" {
        didSet { UserDefaults.standard.set(snapLevel, forKey: "snapLevel"); if snapLevel != "Off" { UserDefaults.standard.set(snapLevel, forKey: "snapLast") } }
    }
    @Published var jumpMode: String = UserDefaults.standard.string(forKey: "jumpMode") ?? "next beat" { didSet { UserDefaults.standard.set(jumpMode, forKey: "jumpMode") } }
    @Published var selA: Int?
    @Published var selB: Int?
    var snapTest: [[String: Any]] = []
    @Published var regionA: Double?
    @Published var regionB: Double?
    @Published var zoomSpan: Double = UserDefaults.standard.object(forKey: "zoomSpan") as? Double ?? 16 {
        didSet { UserDefaults.standard.set(zoomSpan, forKey: "zoomSpan") }
    }
    /// SECTION = djay's look (the waveform in the section's colour, three bands as three tones); 3-BAND = low/mid/high colours
    @Published var waveMode: String = UserDefaults.standard.string(forKey: "waveMode") ?? "SECTION" {
        didSet { UserDefaults.standard.set(waveMode, forKey: "waveMode") }
    }
    @Published var djayBusy = false
    @Published var hasLoad = false

    // KEY CHECK
    @Published var droneOn = false { didSet { applyDrone(); if droneOn != oldValue { log("KEY CHECK \(droneOn ? "on" : "off") · \(checkKey?.name ?? "no key")", "MARKO") } } }
    @Published var droneVol: Double = UserDefaults.standard.object(forKey: "droneVol") as? Double ?? 0.35 {
        didSet { UserDefaults.standard.set(droneVol, forKey: "droneVol"); applyDrone() }
    }
    @Published var droneStyle: String = UserDefaults.standard.string(forKey: "droneStyle") ?? "TRIAD" {
        didSet { UserDefaults.standard.set(droneStyle, forKey: "droneStyle"); applyDrone() }
    }
    @Published var keyShift = 0 { didSet { applyDrone() } }
    @Published var relative = false { didSet { applyDrone() } }
    @Published var songVol: Double = UserDefaults.standard.object(forKey: "songVol") as? Double ?? 0.8 {
        didSet { UserDefaults.standard.set(songVol, forKey: "songVol"); player.songVolume = Float(songVol) }
    }

    private var timer: Timer?

    var detectedKey: MKey? { song?.key }
    var checkKey: MKey? {
        guard var k = detectedKey else { return nil }
        k = k.shifted(keyShift)
        return relative ? k.relative : k
    }
    var duration: Double { song?.duration ?? 0 }
    var mainInPlayer: Bool { song != nil && playerPath == song?.audioPath }

    // ------------------------------------------------------------ start
    func start(initial: String?) {
        player.songVolume = Float(songVol)
        mirror.start()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
        Djayan.probe { [weak self] in self?.hasLoad = Djayan.hasLoad }
        DistributedNotificationCenter.default().addObserver(forName: AppModel.cmdNotification, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? String { self?.command(c) }
        }
        rescan()
        log("\(APP_NAME) v\(VERSION) · djay Pro on the left, ours on the right")
        let last = initial ?? UserDefaults.standard.string(forKey: "lastSong")
        if let p = last, FileManager.default.fileExists(atPath: p) { open(path: p, record: initial != nil) }   // the restored last song is not a new open
    }

    func rescan() {
        DispatchQueue.global(qos: .utility).async {
            let f = SongLibrary.scan()
            DispatchQueue.main.async { self.folders = f }
        }
    }

    func log(_ text: String, _ source: String = "APP") {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        lines.append(LogLine(time: f.string(from: Date()), source: source, text: text))
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
    }

    // ------------------------------------------------------------ open
    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio, .mpeg4Audio, .mp3, .wav, .aiff]
        p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: SongLibrary.root)
        p.message = "Open a song (its .analysis.json sidecar is read when it is there)"
        if p.runModal() == .OK, let u = p.url { open(path: u.path) }
    }

    func open(path: String, record: Bool = true, then: (() -> Void)? = nil) {
        var p = path
        if p.hasSuffix(".analysis.json") { p = String(p.dropLast(".analysis.json".count)) }
        guard FileManager.default.fileExists(atPath: p) else { log("not found: \(p)", "ERROR"); return }
        pause()
        loading = true
        loopOn = false; regionA = nil; regionB = nil; selA = nil; selB = nil; keyShift = 0; relative = false
        log("open \((p as NSString).lastPathComponent)", "MARKO")
        DispatchQueue.global(qos: .userInitiated).async {
            let s = SongData(audio: p)
            if s.count == 0 { s.computeWaveformIfMissing() }
            DispatchQueue.main.async {
                do { try self.player.load(URL(fileURLWithPath: p)); self.playerPath = p } catch { self.log("cannot play: \(error.localizedDescription)", "ERROR") }
                if s.duration <= 0 { s.duration = self.player.duration }
                self.mainPausedAt = 0
                if record { HistoryStore.shared.record(s) }
                WaveCache.shared.store(s)
                self.song = s
                self.loading = false
                self.clock.pos = 0
                UserDefaults.standard.set(p, forKey: "lastSong")
                let k = s.key.map { "\($0.camelot) \($0.name)" } ?? "no key"
                self.log("\(s.title) · \(s.bpm.map { String(format: "%.1f BPM", $0) } ?? "no BPM") · \(k) · sections \(s.sections.count) (djay) · waveform \(s.waveSource)" + (s.hasSidecar ? "" : " · NO SIDECAR: SEND TO DJAY makes one"))
                self.applyDrone()
                then?()
            }
        }
    }

    func reloadSidecar() { if let s = song { let t = clock.pos; open(path: s.audioPath, record: false); DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.seek(t) } } }

    // ------------------------------------------------------------ commands (DistributedNotification) and the state file
    // play | pause | seek:<s> | open:<path> | loop:<section index from 1> | loop:off | drone:on|off | style:ROOT+5TH|TRIAD|PAD
    // vol:<0..1> | shift:<n> | rel:on|off | tab:DESK|COMPARE|VERDICTS | wave:SECTION|3-BAND | zoom:<s> | crop:FULL|DECKS|DECK 1
    // songs:on|off | verdict:ok|wrong|unsure | cue:add | state.  Every command writes state.json next to songs.json.
    func command(_ c: String) {
        let parts = c.split(separator: ":", maxSplits: 1).map(String.init)
        let k = parts[0], v = parts.count > 1 ? parts[1] : ""
        log("command \(c)", "API")
        switch k {
        case "play": play()
        case "pause": pause()
        case "seek": seek(Double(v) ?? 0)
        case "open": open(path: (v as NSString).expandingTildeInPath)
        case "loop": if v == "off" { setLoop(false) } else if v == "on" { setLoop(true) } else if let i = Int(v), let s = song, i >= 1, i <= s.sections.count { loopSection(s.sections[i - 1]) }
        case "select": let q = v.split(separator: ","); if let i = Int(q.first ?? "") { selectSection(i - 1, shift: q.count > 1) }
        case "snap": snapLevel = v
        case "jumpmode": jumpMode = v
        case "songvol": songVol = Double(v) ?? songVol
        case "snaptest": runSnapTest()
        case "skin": if let k = SkinID(rawValue: v.uppercased()) { SkinStore.shared.id = k }
        case "preset": PaletteStore.shared.select(name: v)
        case "length": PaletteStore.shared.lengthUnit = v; PaletteStore.shared.save()
        case "colours": if v == "close" { PaletteWindow.shared.window?.close() } else { PaletteWindow.shared.show() }
        case "display":
            switch v.lowercased() {
            case "tear": BetaWindow.shared.show()
            case "dock": BetaWindow.shared.window?.close()
            default: BetaSettings.shared.mode = v.uppercased()
            }
        case "fps": if let f = Int(v), [24, 25, 30].contains(f) { BetaSettings.shared.fps = f }
        case "betascale": if let d = Double(v) { BetaSettings.shared.scale = max(0.6, min(3, d)) }
        case "drone": droneOn = v != "off"
        case "style": droneStyle = v
        case "vol": droneVol = Double(v) ?? droneVol
        case "shift": keyShift = Int(v) ?? 0
        case "rel": relative = v == "on"
        case "tab": tab = v.uppercased()
        case "wave": waveMode = v
        case "zoom": zoomSpan = max(3, min(120, Double(v) ?? zoomSpan))
        case "crop": mirror.crop = v
        case "songs": showSongs = v != "off"
        case "verdict": saveVerdict(v)
        case "cue": addCue()
        case "hover":                                   // hover:<bar|lane|overview|card>:<section from 1>[:left|right] | hover:off
            let q = v.split(separator: ":").map(String.init)
            hoverTest = q.count > 1 ? HoverTest(place: q[0], index: (Int(q[1]) ?? 1) - 1, edge: q.count > 2 ? q[2] : "") : nil
        case "size":                                    // size:<w>x<h>: the main window (not under its minimum)
            let q = v.split(separator: "x").compactMap { Double($0) }
            if q.count == 2, let w = window {
                let s = NSSize(width: max(w.minSize.width, q[0]), height: max(w.minSize.height, q[1]))
                w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - s.height, width: s.width, height: s.height), display: true)
            }
        case "history": if v == "off" { HistoryWindow.shared.window?.orderOut(nil) } else { HistoryWindow.shared.show() }
        case "preview": previewToggle((v as NSString).expandingTildeInPath)
        case "lib": if v.hasPrefix("add:") { LibraryStore.shared.add(URL(fileURLWithPath: (String(v.dropFirst(4)) as NSString).expandingTildeInPath)) }
                    else if v.hasPrefix("select:") { LibraryModel.shared.source = (String(v.dropFirst(7)) as NSString).expandingTildeInPath }
        case "view": LibraryModel.shared.view = v
        case "next": queueStep(1)
        case "prev": queueStep(-1)
        case "stopall": stopQueue()
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.writeState() }
    }

    /// 10 random clicks per level against the grid: the snapped time must be a grid point and the nearest one (brute force)
    func runSnapTest() {
        guard let s = song else { return }
        var out: [[String: Any]] = []
        let keep = snapLevel
        for lv in Snap.levels where lv != "Off" {
            snapLevel = lv
            let pts = s.snapPoints(lv)
            var worst = 0.0, samples: [[Double]] = []
            for _ in 0..<10 {
                let t = Double.random(in: 0..<max(1, s.duration))
                let got = snapped(t, bypass: false)
                let best = pts.min { abs($0 - t) < abs($1 - t) } ?? t
                let onGrid = pts.map { abs($0 - got) }.min() ?? 0
                worst = max(worst, abs(got - best) * 1000, onGrid * 1000)
                samples.append([(t * 1000).rounded() / 1000, (got * 1000).rounded() / 1000, (best * 1000).rounded() / 1000])
            }
            out.append(["level": lv, "points": pts.count, "worst_ms": worst, "clicks_t_snapped_nearest": samples])
            log(String(format: "snaptest %@: %d grid points, 10 clicks, worst %.3f ms", lv, pts.count, worst), "API")
        }
        snapLevel = keep
        snapTest = out
    }

    func loopReport() -> [String: Any] {
        guard player.looping, let b = regionB, let a = regionA else { return [:] }
        let sr = player.sampleRate
        return ["section_start_s": a, "section_end_s": b, "loop_start_frame": player.loopA, "loop_end_frame": player.loopB,
                "loop_end_error_ms": abs(Double(player.loopB) / sr - min(b, player.duration)) * 1000,
                "loop_start_error_ms": abs(Double(player.loopA) / sr - a) * 1000,
                "passes_played": player.loopPasses, "last_pass_end_frame": player.lastPassEnd,
                "last_pass_end_error_ms": player.lastPassEnd < 0 ? -1 : abs(Double(player.lastPassEnd) / sr - min(b, player.duration)) * 1000,
                "crossfade_ms": Double(player.xfadeFrames) / sr * 1000]
    }

    /// v9, tests: the hover label without moving his pointer
    struct HoverTest { var place: String; var index: Int; var edge: String }
    @Published var hoverTest: HoverTest?
    func testHoverX(_ place: String, _ tags: [TagSection], _ w: CGFloat, _ x: (Double) -> CGFloat, path: String? = nil) -> CGFloat? {
        guard let h = hoverTest, h.place == place, h.index >= 0, h.index < tags.count, path == nil || path == song?.audioPath else { return nil }
        let a = max(0, x(tags[h.index].sec.start)), b = min(w, x(tags[h.index].sec.end))
        guard b > a else { return nil }
        return h.edge == "left" ? a + 1 : (h.edge == "right" ? b - 1 : (a + b) / 2)
    }
    private func countReport(_ t: [TagSection]) -> [[String: Any]] {
        t.map { ["name": $0.name, "beats": $0.beats, "bars": $0.bars, "label": $0.spoken] }
    }

    func writeState() {
        let st: [String: Any] = [
            "counts_deck": countReport(song?.tags ?? []), "counts_card": countReport(song.flatMap { WaveCache.shared.waves[$0.audioPath]?.tags } ?? []),
            "version": VERSION, "song": song?.audioPath ?? NSNull(), "title": song?.title ?? "", "playing": player.playing,
            "position_s": player.position, "duration_s": duration, "loop": loopOn, "region": [regionA ?? -1, regionB ?? -1],
            "engine_running": player.engine.isRunning, "drone_on": droneOn, "drone_style": droneStyle, "drone_target": player.drone.target,
            "drone_level": player.drone.level, "key_detected": detectedKey?.name ?? "", "key_heard": checkKey?.name ?? "",
            "key_heard_camelot": checkKey?.camelot ?? "", "tab": tab, "wave": waveMode, "zoom_s": zoomSpan,
            "sections_djay": song?.sections.count ?? 0, "waveform": song?.waveSource ?? "", "sidecar": song?.sidecarPath ?? NSNull(),
            "mirror": mirror.status, "mirror_permitted": mirror.permitted, "has_load": hasLoad, "djay_busy": djayBusy,
            "verdict": song.flatMap { store.notes[$0.audioPath]?.verdict?.verdict } ?? NSNull(), "user_cues": userCues.count, "player_path": playerPath ?? NSNull(), "snap": snapLevel, "jump": jumpMode, "grid": song?.gridSource ?? "",
            "sel": [selA ?? -1, selB ?? -1], "skin": SkinStore.shared.id.rawValue, "palette": PaletteStore.shared.active.name,
            "palettes": PaletteStore.shared.presets.map { $0.name }, "length_unit": PaletteStore.shared.lengthUnit,
            "display": ["mode": BetaSettings.shared.mode, "fps": BetaSettings.shared.fps, "scale": BetaSettings.shared.scale, "torn": BetaSettings.shared.torn,
                        "reading": { let r = BetaReading.at(player.position, m: self, fps: BetaSettings.shared.fps, mode: BetaSettings.shared.mode); return "\(r.label) \(r.big) \(r.small)" }()], "snaptest": snapTest, "loop_test": loopReport(), "history": HistoryStore.shared.entries.count, "queue": queue.count, "queue_index": queueIndex, "lib_source": LibraryModel.shared.source, "lib_rows": LibraryModel.shared.all.count, "lib_view": LibraryModel.shared.view,
        ]
        if let d = try? JSONSerialization.data(withJSONObject: st, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: store.file.deletingLastPathComponent().appendingPathComponent("state.json"), options: .atomic)
        }
    }

    // ------------------------------------------------------------ transport
    func tick() {
        let p = player.position
        if mainInPlayer {
            if abs(p - clock.pos) > 0.0005 { clock.pos = p }
        } else if playerPath != nil {
            if abs(p - previewClock.pos) > 0.0005 { previewClock.pos = p }
        }
        if player.playing {
            if !player.looping, p >= player.duration - 0.02, player.duration > 0 {
                player.pause(); player.seek(0)
                if mainInPlayer { clock.pos = 0; mainPausedAt = 0 } else { previewClock.pos = 0 }
                if !queue.isEmpty { queueStep(1) }
            }
        }
        if playing != player.playing { playing = player.playing }
    }

    /// the main song back into the player (a History row was playing), at the main deck's place
    func ensureMain() {
        guard let s = song, !mainInPlayer else { return }
        player.stop()
        do { try player.load(URL(fileURLWithPath: s.audioPath)); playerPath = s.audioPath } catch { log("cannot play: \(error.localizedDescription)", "ERROR"); return }
        player.seek(mainPausedAt)
        if loopOn, let a = regionA, let b = regionB { player.setLoop(a, b) }
    }

    func togglePlay() { (player.playing && mainInPlayer) ? pause() : play() }
    func play() {
        guard song != nil else { return }
        ensureMain()
        player.play()
        playing = true
        applyDrone()
    }
    func pause() { player.pause(); playing = false; if mainInPlayer { mainPausedAt = player.position } }
    func seek(_ t: Double) {
        let v = max(0, min(duration, t))
        if mainInPlayer { player.seek(v); clock.pos = player.position } else { mainPausedAt = v; clock.pos = v }
    }

    // ------------------------------------------------------------ History rows: the same ONE player
    /// PLAY ALL: the list in the order of the view, one song after the other (v4)
    @Published var queue: [String] = []
    @Published var queueIndex = 0
    func playAll(_ paths: [String]) {
        let q = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !q.isEmpty else { return }
        queue = q; queueIndex = 0
        log("PLAY ALL: \(q.count) songs in the order of the view", "MARKO")
        startPreview(q[0])
    }
    func queueStep(_ d: Int) {
        guard !queue.isEmpty else { return }
        let i = queueIndex + d
        guard i >= 0, i < queue.count else { if i >= queue.count { stopQueue() }; return }
        queueIndex = i
        startPreview(queue[i])
    }
    func stopQueue() { if !queue.isEmpty { log("PLAY ALL stopped", "MARKO") }; queue = []; queueIndex = 0; if !mainInPlayer { player.pause(); playing = false } }

    /// PLAY on a History row (queue: nil = this song alone, the PLAY ALL list ends)
    func previewToggle(_ path: String, queue q: [String]? = nil) {
        if q == nil, !queue.isEmpty { if let i = queue.firstIndex(of: path) { queueIndex = i } else { queue = [] } }
        previewToggleInner(path)
    }
    private func startPreview(_ path: String) {
        if !queue.isEmpty {        // v6: PLAY ALL plays in the main deck, so LOOP and the section bar work and a loop holds the queue
            open(path: path, record: false) { [weak self] in self?.ensureMain(); self?.player.play(from: 0); self?.playing = true }
            log("playing \(queueIndex + 1) of \(queue.count): \((path as NSString).lastPathComponent)", "MARKO")
            return
        }
        if mainInPlayer { mainPausedAt = player.position }
        player.stop()
        droneOn = false
        do { try player.load(URL(fileURLWithPath: path)); playerPath = path } catch { log("cannot play: \(error.localizedDescription)", "ERROR"); queueStep(1); return }
        previewClock.pos = 0
        player.play(from: 0); playing = true
        log("playing \(queue.isEmpty ? "" : "\(queueIndex + 1) of \(queue.count): ")\((path as NSString).lastPathComponent)", "MARKO")
    }
    private func previewToggleInner(_ path: String) {
        if playerPath == path, player.playing { player.pause(); playing = false; return }
        if playerPath == path { player.play(); playing = true; return }
        if mainInPlayer { mainPausedAt = player.position }
        player.stop()
        droneOn = false
        do { try player.load(URL(fileURLWithPath: path)); playerPath = path } catch { log("cannot play: \(error.localizedDescription)", "ERROR"); return }
        previewClock.pos = 0
        player.play(from: 0); playing = true
        log("history: playing \((path as NSString).lastPathComponent)", "MARKO")
    }

    func previewSeek(_ path: String, _ t: Double) {
        if playerPath != path { previewToggle(path) }
        player.seek(t); previewClock.pos = t
    }

    // ------------------------------------------------------------ v6: snap, the section bar, the loop
    var snapOn: Bool { snapLevel != "Off" }
    /// t on the grid of the SNAP level (⌘ held = not snapped)
    func snapped(_ t: Double, bypass: Bool = Snap.bypass) -> Double {
        guard snapOn, !bypass, let s = song else { return t }
        return Snap.nearest(t, in: s.snapPoints(snapLevel))
    }
    func seekSnapped(_ t: Double) { seek(snapped(t)) }
    func toggleSnap() {
        snapLevel = snapOn ? "Off" : (UserDefaults.standard.string(forKey: "snapLast") ?? "Bar")
        log("SNAP \(snapLevel)", "MARKO")
    }

    var selRange: ClosedRange<Int>? {
        guard let a = selA else { return nil }
        let b = selB ?? a
        return min(a, b)...max(a, b)
    }

    /// a chip of the section bar clicked. LOOP on: the section (range) is armed and loops when the playhead is in it.
    /// LOOP off: jump to its start (now / next beat / next bar), play it once and go on. The selected chip again: released.
    func selectSection(_ i: Int, shift: Bool = false) {
        guard let s = song, i >= 0, i < s.sections.count else { return }
        ensureMain()
        if shift, selA != nil { selB = i }
        else if let r = selRange, r.lowerBound == i, r.upperBound == i {
            selA = nil; selB = nil; regionA = nil; regionB = nil
            if loopOn { player.releaseLoop() }
            log("section released", "MARKO"); return
        } else { selA = i; selB = i }
        guard let r = selRange else { return }
        regionA = s.sections[r.lowerBound].start; regionB = s.sections[r.upperBound].end
        let name = r.count == 1 ? s.sections[i].name : "\(s.sections[r.lowerBound].name) … \(s.sections[r.upperBound].name)"
        if loopOn {
            player.armLoop(regionA!, regionB!)
            log("loop armed: \(name) \(mmss(regionA)) – \(mmss(regionB))", "MARKO")
        } else {
            let to = regionA!
            if player.playing {
                let p = player.position
                var when: Double? = nil
                switch jumpMode {
                case "next beat": when = Snap.next(p + 0.01, in: s.snapPoints("Beat"))
                case "next bar": when = Snap.next(p + 0.01, in: s.snapPoints("Bar"))
                default: when = nil
                }
                player.jump(to: to, at: when)
                log("jump to \(name) at \(when.map { mmss($0) } ?? "once") (\(jumpMode))", "MARKO")
            } else { seek(to); log("to \(name)", "MARKO") }
        }
    }

    func setLoop(_ on: Bool) {
        loopOn = on
        if on {
            if selA == nil, let i = song?.sectionAt(clock.pos)?.0 { selA = i; selB = i }
            if let r = selRange, let s = song { regionA = s.sections[r.lowerBound].start; regionB = s.sections[r.upperBound].end }
            ensureMain()
            if let a = regionA, let b = regionB { player.armLoop(a, b); log("LOOP on \(mmss(a)) – \(mmss(b))", "MARKO") }
        } else {
            player.releaseLoop(); log("LOOP off: the song goes on", "MARKO")
        }
    }

    /// the overview's chips and djay's list: the same as the section bar
    func loopSection(_ s: Sec) {
        guard let i = song?.sections.firstIndex(where: { $0.start == s.start && $0.end == s.end }) else { return }
        selectSection(i, shift: Snap.shiftHeld)
    }

    func stepSection(_ d: Int) {
        guard let s = song, !s.sections.isEmpty else { return }
        let i = s.sectionAt(clock.pos)?.0 ?? 0
        let j = max(0, min(s.sections.count - 1, i + d))
        seek(s.sections[j].start)
    }

    // ------------------------------------------------------------ KEY CHECK
    func applyDrone() {
        player.setDrone(key: checkKey, style: droneStyle, volume: droneVol, on: droneOn)
    }

    func keyLabel(_ k: MKey?) -> String { k.map { "\($0.camelot) · \($0.name)" } ?? "no key" }

    func saveVerdict(_ v: String) {
        guard let s = song, let det = detectedKey else { return }
        let ck = checkKey
        let wrong = v == "wrong"
        let src = s.djay?.key != nil ? "djay" : "ours"
        let verdict = Verdict(verdict: v, shouldBe: wrong ? ck?.name : nil, shouldBeCamelot: wrong ? ck?.camelot : nil,
                              detected: "\(det.name) (\(det.camelot), \(src))", note: store.note(s.audioPath, title: s.title).verdict?.note ?? "",
                              date: NoteStore.now())
        store.setVerdict(s.audioPath, title: s.title, verdict)
        log(wrong ? "verdict: key WRONG, should be \(ck?.name ?? "?") (\(ck?.camelot ?? ""))" : "verdict: key \(v.uppercased())", "MARKO")
        objectWillChange.send()
    }

    // ------------------------------------------------------------ cues (Marko's own)
    var userCues: [UserCue] { song.map { store.note($0.audioPath, title: $0.title).cues } ?? [] }
    func setCues(_ c: [UserCue]) { guard let s = song else { return }; store.setCues(s.audioPath, title: s.title, c); objectWillChange.send() }
    func addCue() {
        var c = userCues
        let t = snapped(clock.pos)
        c.append(UserCue(id: UUID(), t: t, name: "Cue \(c.count + 1)"))
        setCues(c); log("cue added at \(mmss(t))", "MARKO")
    }

    // ------------------------------------------------------------ djay
    func sendToDjay() {
        guard let s = song, !djayBusy else { return }
        djayBusy = true
        log("djayan analyze --send --djay-sections: \(s.title) (djayan holds the djay lease)", "DJAY")
        Djayan.run(["analyze", s.audioPath, "--send", "--djay-sections"], onLine: { [weak self] l in self?.log(l, "DJAY") },
                   onEnd: { [weak self] code in
            self?.djayBusy = false
            self?.log("djayan finished (exit \(code))", code == 0 ? "DJAY" : "ERROR")
            if code == 0 { self?.reloadSidecar() }
        })
    }

    func loadOnDeck() {
        guard let s = song, !djayBusy, hasLoad else { return }
        djayBusy = true
        log("djayan load: \(s.title) on Deck 1", "DJAY")
        Djayan.run(["load", s.audioPath], onLine: { [weak self] l in self?.log(l, "DJAY") },
                   onEnd: { [weak self] code in self?.djayBusy = false; self?.log("djayan load finished (exit \(code))", code == 0 ? "DJAY" : "ERROR") })
    }
}

func mmss(_ t: Double?) -> String {
    guard let t, t.isFinite else { return "–" }
    let m = Int(t) / 60, s = t - Double(m * 60)
    return String(format: "%d:%05.2f", m, s)
}
