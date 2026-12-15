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

    func open(path: String, record: Bool = true) {
        var p = path
        if p.hasSuffix(".analysis.json") { p = String(p.dropLast(".analysis.json".count)) }
        guard FileManager.default.fileExists(atPath: p) else { log("not found: \(p)", "ERROR"); return }
        pause()
        loading = true
        loopOn = false; regionA = nil; regionB = nil; keyShift = 0; relative = false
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
        case "loop": if v == "off" { loopOn = false } else if let i = Int(v), let s = song, i >= 1, i <= s.sections.count { loopSection(s.sections[i - 1]) }
        case "drone": droneOn = v != "off"
        case "style": droneStyle = v
        case "vol": droneVol = Double(v) ?? droneVol
        case "shift": keyShift = Int(v) ?? 0
        case "rel": relative = v == "on"
        case "tab": tab = v
        case "wave": waveMode = v
        case "zoom": zoomSpan = max(3, min(120, Double(v) ?? zoomSpan))
        case "crop": mirror.crop = v
        case "songs": showSongs = v != "off"
        case "verdict": saveVerdict(v)
        case "cue": addCue()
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

    func writeState() {
        let st: [String: Any] = [
            "version": VERSION, "song": song?.audioPath ?? NSNull(), "title": song?.title ?? "", "playing": player.playing,
            "position_s": player.position, "duration_s": duration, "loop": loopOn, "region": [regionA ?? -1, regionB ?? -1],
            "engine_running": player.engine.isRunning, "drone_on": droneOn, "drone_style": droneStyle, "drone_target": player.drone.target,
            "drone_level": player.drone.level, "key_detected": detectedKey?.name ?? "", "key_heard": checkKey?.name ?? "",
            "key_heard_camelot": checkKey?.camelot ?? "", "tab": tab, "wave": waveMode, "zoom_s": zoomSpan,
            "sections_djay": song?.sections.count ?? 0, "waveform": song?.waveSource ?? "", "sidecar": song?.sidecarPath ?? NSNull(),
            "mirror": mirror.status, "mirror_permitted": mirror.permitted, "has_load": hasLoad, "djay_busy": djayBusy,
            "verdict": song.flatMap { store.notes[$0.audioPath]?.verdict?.verdict } ?? NSNull(), "user_cues": userCues.count, "player_path": playerPath ?? NSNull(), "history": HistoryStore.shared.entries.count, "queue": queue.count, "queue_index": queueIndex, "lib_source": LibraryModel.shared.source, "lib_rows": LibraryModel.shared.all.count, "lib_view": LibraryModel.shared.view,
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
            if mainInPlayer, loopOn, let a = regionA, let b = regionB, b > a, p >= b - 0.005 { player.play(from: a) }
            else if p >= player.duration - 0.02, player.duration > 0 {
                player.pause(); player.seek(0)
                if mainInPlayer { clock.pos = 0 } else { previewClock.pos = 0; if !queue.isEmpty { queueStep(1) } }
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
    }

    func togglePlay() { (player.playing && mainInPlayer) ? pause() : play() }
    func play() {
        guard song != nil else { return }
        if !queue.isEmpty { queue = [] }
        ensureMain()
        if loopOn, let a = regionA, let b = regionB, (clock.pos < a || clock.pos >= b) { player.play(from: a) } else { player.play() }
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

    /// a click on a section: loop it (again on the same section = loop off)
    func loopSection(_ s: Sec) {
        if loopOn, regionA == s.start, regionB == s.end { loopOn = false; log("loop off", "MARKO"); return }
        regionA = s.start; regionB = s.end; loopOn = true
        log(String(format: "loop %@ %@ – %@", s.name, mmss(s.start), mmss(s.end)), "MARKO")
        ensureMain()
        player.play(from: s.start); playing = true; applyDrone()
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
        c.append(UserCue(id: UUID(), t: clock.pos, name: "Cue \(c.count + 1)"))
        setCues(c); log("cue added at \(mmss(clock.pos))", "MARKO")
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
