// LEFT: djay Pro, the source. A live picture of djay Pro's own window (ScreenCaptureKit, that one window only, never the
// whole screen; it works when djay is covered or full screen in its own Space), and djayan to send the song to djay.
// djay is never driven by the mouse or brought to the front here: djayan does it by AX/MIDI and holds the Dispatcher
// lease "djay" itself (DJAY_ANALYSIS_PRIVATE, ~/.claude/skills/analyze-song).
import AppKit
import ScreenCaptureKit
import CoreGraphics
import ImageIO

final class DjayMirror: ObservableObject {
    @Published var image: CGImage?
    @Published var status = "starting"
    @Published var live: Bool = UserDefaults.standard.object(forKey: "mirror.live") as? Bool ?? true {
        didSet { UserDefaults.standard.set(live, forKey: "mirror.live"); if live { tick() } }
    }
    /// FULL = the whole window; DECKS = the top of the window (the two decks' waveforms, titles and overviews)
    @Published var crop: String = UserDefaults.standard.string(forKey: "mirror.crop") ?? "DECKS" {
        didSet { UserDefaults.standard.set(crop, forKey: "mirror.crop") }
    }
    @Published var permitted = CGPreflightScreenCaptureAccess()
    private var timer: Timer?
    private var busy = false
    private var cachedWindow: SCWindow?
    private var cachedAt = Date.distantPast
    let appName = "djay Pro"

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    func stop() { timer?.invalidate(); timer = nil }

    func askPermission() {
        CGRequestScreenCaptureAccess()
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
    }

    var djayRunning: Bool { NSWorkspace.shared.runningApplications.contains { $0.localizedName == appName } }

    func tick() {
        guard live, !busy else { return }
        // nothing is captured while the window is hidden, minimised or covered
        if image != nil, let w = AppModel.shared.window, !w.occlusionState.contains(.visible) { return }
        permitted = CGPreflightScreenCaptureAccess()
        guard djayRunning else { status = "djay Pro is not running"; image = nil; return }
        busy = true
        if !permitted {
            // no Screen Recording permission for this app (yet): Macro Recorder, which has it, captures djay's window for us
            // (`macro capture-window`, that one window's own pixels, also on another Space; ~0.3 s)
            viaMacro()
            return
        }
        Task { [weak self] in
            await self?.capture()
            await MainActor.run { self?.busy = false }
        }
    }

    private var lastMacro = Date.distantPast
    let macroOut = NSTemporaryDirectory() + "songanalyzer_djay.png"
    private func viaMacro() {
        guard Date().timeIntervalSince(lastMacro) > 1.4 else { busy = false; return }
        lastMacro = Date()
        let out = macroOut
        let name = appName
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "exec \"$HOME/.local/bin/macro\" capture-window \"$1\" \"$2\"", "sh", name, out]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            var img: CGImage?
            if (try? p.run()) != nil {
                p.waitUntilExit()
                if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil) {
                    img = CGImageSourceCreateImageAtIndex(src, 0, nil)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let img {
                    self.image = img
                    self.status = "live via Macro Recorder · \(img.width)×\(img.height) (this app has no Screen Recording permission)"
                } else {
                    self.status = "Screen Recording permission needed (Macro Recorder could not capture either)"
                }
            }
        }
    }

    private func findWindow() async throws -> SCWindow? {
        if let w = cachedWindow, Date().timeIntervalSince(cachedAt) < 5 { return w }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let ws = content.windows.filter {
            $0.owningApplication?.applicationName == appName && $0.windowLayer == 0 && $0.frame.width > 300 && $0.frame.height > 200
        }
        let w = ws.max { a, b in
            (a.isOnScreen ? 1 : 0, a.frame.width * a.frame.height) < (b.isOnScreen ? 1 : 0, b.frame.width * b.frame.height)
        }
        cachedWindow = w; cachedAt = Date()
        return w
    }

    private func capture() async {
        do {
            guard let w = try await findWindow() else {
                await MainActor.run { self.status = "no djay Pro window"; self.image = nil }
                return
            }
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let cfg = SCStreamConfiguration()
            let scale: CGFloat = min(2, 2200 / max(1, w.frame.width))
            cfg.width = Int(w.frame.width * scale)
            cfg.height = Int(w.frame.height * scale)
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            await MainActor.run {
                self.image = img
                self.status = "live · window \(w.windowID) · \(Int(w.frame.width))×\(Int(w.frame.height))\(w.isOnScreen ? "" : " · other Space")"
            }
        } catch {
            cachedWindow = nil
            let granted = CGPreflightScreenCaptureAccess()
            await MainActor.run {
                self.permitted = granted
                self.status = granted ? "capture failed: \(error.localizedDescription)" : "Screen Recording permission needed"
            }
        }
    }

    /// the part shown: DECKS = the top 34.5 % of djay's window (both decks' waveforms, titles, keys and overviews)
    var shown: CGImage? {
        guard let img = image else { return nil }
        if crop == "DECKS" {
            let h = Int(Double(img.height) * 0.345)
            return img.cropping(to: CGRect(x: 0, y: 0, width: img.width, height: h)) ?? img
        }
        if crop == "DECK 1" {
            let h = Int(Double(img.height) * 0.345)
            return img.cropping(to: CGRect(x: 0, y: 0, width: img.width / 2, height: h)) ?? img
        }
        return img
    }
}

/// djayan, the shared analysis module, run as a command (its own python with librosa); output goes to the log line by line
enum Djayan {
    /// djayan has a `load` command (put the song on Deck 1 and leave it there): asked once at start, in the background
    static var hasLoad = false
    static func probe(_ done: @escaping () -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let out = run(["--help"], wait: true)
            let h = out.contains(",load") || out.contains("{load") || out.contains("load,")
            DispatchQueue.main.async { hasLoad = h; done() }
        }
    }

    /// runs `djayan <args>` through a login shell (so ~/.local/bin and pyenv are found); lines -> onLine; done -> onEnd(code)
    @discardableResult
    static func run(_ args: [String], wait: Bool = false, onLine: ((String) -> Void)? = nil, onEnd: ((Int32) -> Void)? = nil) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "export PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; djayan \"$@\"", "djayan"] + args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        var all = ""
        var pending = ""
        if !wait {
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
                pending += s
                while let r = pending.firstIndex(of: "\n") {
                    let line = String(pending[..<r]); pending = String(pending[pending.index(after: r)...])
                    if !line.trimmingCharacters(in: .whitespaces).isEmpty { DispatchQueue.main.async { onLine?(line) } }
                }
            }
            p.terminationHandler = { pr in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pending
                DispatchQueue.main.async {
                    if !rest.trimmingCharacters(in: .whitespaces).isEmpty { onLine?(rest) }
                    onEnd?(pr.terminationStatus)
                }
            }
        }
        do { try p.run() } catch { onEnd?(-1); return "" }
        if wait {
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            all = String(data: d, encoding: .utf8) ?? ""
        }
        return all
    }
}
