// SongAnalyzer (Mantra): djay Pro on the left, our own analysis of the same song on the right, drawn like djay's deck,
// playable, with a KEY CHECK to hear whether the key is right. Marko, 15.12.2026: "create new app by utilizing our plugin
// desk. The app, a Swift app ... SongAnalyzer. On the left side of the desk put the source, which is the djay Pro app. On the
// right side we have SongAnalyzer, able to open the song of course ... graphically it should be identical to djay Pro: beats,
// section names, waveform, etc. And we can also play the song in our application and hear the key is analyzed correctly."
// Built ONLY by GitHub Actions (build.sh, .github/workflows/mac-swift.yml in the public repo SONG_ANALYZER).
import AppKit
import SwiftUI

let VERSION = 8
let APP_NAME = "SongAnalyzer (Mantra)"

@main
struct Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    let model = AppModel.shared
    var skinObserver: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        // one instance: a second launch brings the first forward (and hands it the song it was given) and quits
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != me }) {
            if let p = AppDelegate.songArg() {
                DistributedNotificationCenter.default().postNotificationName(AppModel.openNotification, object: p,
                                                                             userInfo: nil, deliverImmediately: true)
            }
            other.activate(options: [.activateAllWindows])
            exit(0)
        }
        Lessons.setup(appId: "song-analyzer", appName: APP_NAME, supportName: APP_NAME, theme: Look.lessonsTheme())
        installMenu()

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1500, height: 900),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = APP_NAME
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.minSize = NSSize(width: 1000, height: 680)
        w.backgroundColor = Look.nsBg
        w.delegate = self
        w.contentView = RootView.make(model)
        w.setFrameAutosaveName("SongAnalyzerMain")
        if !w.setFrameUsingName("SongAnalyzerMain") { w.center() }
        if UserDefaults.standard.bool(forKey: "onTop") { w.level = .floating }
        w.makeKeyAndOrderFront(nil)
        window = w
        model.window = w
        enforceOneTitle()
        DispatchQueue.main.async { self.enforceOneTitle() }
        NSApp.activate(ignoringOtherApps: true)

        skinObserver = NotificationCenter.default.addObserver(forName: .skinChanged, object: nil, queue: .main) { [weak self] _ in
            self?.window.backgroundColor = Look.nsBg
            Lessons.setTheme(Look.lessonsTheme())
            AppModel.shared.log("SKIN \(SkinStore.shared.id.rawValue)")
        }
        DistributedNotificationCenter.default().addObserver(forName: AppModel.openNotification, object: nil, queue: .main) { n in
            if let p = n.object as? String { AppModel.shared.open(path: p) }
        }
        model.start(initial: AppDelegate.songArg())
        Updater.checkAtStart()
    }

    /// `--song <path>` or a bare path on the command line
    static func songArg() -> String? {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--song"), i + 1 < a.count { return (a[i + 1] as NSString).expandingTildeInPath }
        return nil
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        model.open(path: filename); return true
    }

    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About \(APP_NAME) v\(VERSION)", action: nil, keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(Lessons.menuItem())
        let upd = NSMenuItem(title: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "")
        upd.target = self; appMenu.addItem(upd)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(APP_NAME)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        let open = NSMenuItem(title: "Open Song…", action: #selector(openSong), keyEquivalent: "o")
        open.target = self; fileMenu.addItem(open)
        let snap = NSMenuItem(title: "Snap to Grid on / off", action: #selector(toggleSnap), keyEquivalent: "4")
        snap.target = self; fileMenu.addItem(snap)
        let colours = NSMenuItem(title: "Section Colours…", action: #selector(showColours), keyEquivalent: "k")
        colours.target = self; fileMenu.addItem(colours)
        let disp = NSMenuItem(title: "Tear Off the Display", action: #selector(tearDisplay), keyEquivalent: "d")
        disp.target = self; fileMenu.addItem(disp)
        let hist = NSMenuItem(title: "Library and History", action: #selector(showHistory), keyEquivalent: "y")
        hist.target = self; fileMenu.addItem(hist)
        fileItem.submenu = fileMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        NSApp.mainMenu = main
    }

    @objc func openSong() { model.openPanel() }
    @objc func toggleSnap() { model.toggleSnap() }
    @objc func showColours() { PaletteWindow.shared.toggle() }
    @objc func tearDisplay() { BetaWindow.shared.toggle() }
    @objc func showHistory() { HistoryWindow.shared.toggle() }
    @objc func checkUpdates() { Updater.checkAtStart(delay: 0, manual: true) }

    /// one title only (MANTRA_MANIFEST modules/one-title-only.md): the system title is never drawn
    func enforceOneTitle() {
        guard let w = window else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        if let bar = w.standardWindowButton(.closeButton)?.superview {
            for v in bar.subviews { if let t = v as? NSTextField, t.stringValue == w.title { t.isHidden = true } }
        }
    }

    func windowDidBecomeKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResignKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResize(_ n: Notification) { enforceOneTitle() }
    func windowDidEnterFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowDidExitFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowWillClose(_ n: Notification) { guard (n.object as? NSWindow) === window else { return }; model.player.stop(); DispatchQueue.main.async { NSApp.terminate(nil) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { model.player.stop(); model.mirror.stop() }
}
