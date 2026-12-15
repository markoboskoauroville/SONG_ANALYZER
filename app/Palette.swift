// SECTION COLOURS (v7). Marko, 15.12.2026: "it has presets for the colors of sections, plus user can change the colors. It's
// customizable ... and every section, in parentheses before name of the section, how many beats."
// Presets: djay 6 (default; the sidecar's own colour read off djay's screen wins there), rekordbox-like phrase colours, Ableton
// clip colours, high contrast, pastel, mono + one accent. Every preset is editable per section kind; save as new, rename,
// duplicate, delete, reset to the original, export / import JSON. Stored in Application Support/SongAnalyzer (Mantra)/
// section_colours.json. A change is seen live everywhere (deck, overview, section bar, History, table).
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SecKind {
    static let all = ["Intro", "Verse", "Pre-Chorus", "Chorus", "Post-Chorus", "Bridge", "Instrumental", "Buildup", "Drop",
                      "Groove", "Breakdown", "Outro", "Trim", "Other"]
    static func of(_ name: String) -> String {
        let n = name.lowercased()
        if n.hasPrefix("pre") { return "Pre-Chorus" }
        if n.hasPrefix("post") { return "Post-Chorus" }
        if n.contains("chorus") { return "Chorus" }
        if n.contains("verse") { return "Verse" }
        if n.hasPrefix("intro") || n == "in" { return "Intro" }
        if n.hasPrefix("outro") || n == "out" { return "Outro" }
        if n.hasPrefix("inst") { return "Instrumental" }
        if n.contains("bridge") { return "Bridge" }
        if n.contains("build") || n == "up" { return "Buildup" }
        if n.contains("drop") { return "Drop" }
        if n.contains("groove") { return "Groove" }
        if n.contains("break") || n == "down" { return "Breakdown" }
        if n.contains("trim") { return "Trim" }
        return "Other"
    }
}

struct SecPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var base: String?                 // the built-in it came from (for RESET); nil = Marko's own from scratch
    var colours: [String: String]     // kind -> #RRGGBB
    var useDjayColours: Bool = false  // djay 6: a sidecar colour (read off djay's screen) wins over the table
}

enum BuiltIn {
    static let djay: [String: String] = ["Intro": "#2F87EB", "Verse": "#23EBA8", "Pre-Chorus": "#EB983B", "Chorus": "#EB466D",
        "Post-Chorus": "#EB983B", "Bridge": "#BA75EB", "Instrumental": "#2FD8EB", "Buildup": "#EBD33B", "Drop": "#704BEB",
        "Groove": "#704BEB", "Breakdown": "#EBD58D", "Outro": "#2F87EB", "Trim": "#8C8C8C", "Other": "#8C8C8C"]
    static let rekordbox: [String: String] = ["Intro": "#E6475A", "Verse": "#4C7BE8", "Pre-Chorus": "#7E9CF0", "Chorus": "#3EC97A",
        "Post-Chorus": "#7FDBA4", "Bridge": "#E8C840", "Instrumental": "#5FB0E8", "Buildup": "#F08C32", "Drop": "#3EC97A",
        "Groove": "#2FA0A0", "Breakdown": "#9B5AE6", "Outro": "#3A8FE0", "Trim": "#7A7A7A", "Other": "#9A9A9A"]
    static let ableton: [String: String] = ["Intro": "#5480E4", "Verse": "#1AFF2F", "Pre-Chorus": "#FFA529", "Chorus": "#FF94A6",
        "Post-Chorus": "#F7F47C", "Bridge": "#D86CE4", "Instrumental": "#5CFFE8", "Buildup": "#BFFB00", "Drop": "#E553A0",
        "Groove": "#92A7FF", "Breakdown": "#CC9927", "Outro": "#8BC5FF", "Trim": "#AAAAAA", "Other": "#FFFFFF"]
    static let contrast: [String: String] = ["Intro": "#0080FF", "Verse": "#00FF00", "Pre-Chorus": "#FF8000", "Chorus": "#FF0000",
        "Post-Chorus": "#FFFF00", "Bridge": "#FF00FF", "Instrumental": "#00FFFF", "Buildup": "#FFFF00", "Drop": "#FF0080",
        "Groove": "#8000FF", "Breakdown": "#FFFFFF", "Outro": "#0040FF", "Trim": "#808080", "Other": "#C0C0C0"]
    static let pastel: [String: String] = ["Intro": "#A7C7E7", "Verse": "#B5EAD7", "Pre-Chorus": "#FFDAC1", "Chorus": "#FFB7B2",
        "Post-Chorus": "#FFE5B4", "Bridge": "#C7CEEA", "Instrumental": "#B9E8F0", "Buildup": "#FDFD96", "Drop": "#E2B6CF",
        "Groove": "#CBB8E8", "Breakdown": "#E8DCC4", "Outro": "#A2BFE0", "Trim": "#C8C8C8", "Other": "#DADADA"]
    static var mono: [String: String] {
        var d: [String: String] = [:]
        for (i, k) in SecKind.all.enumerated() { d[k] = ["#9A9A9A", "#7C7C7C", "#B4B4B4", "#686868"][i % 4] }
        d["Chorus"] = "#FF7A1A"; d["Drop"] = "#FF7A1A"
        return d
    }
    static var all: [SecPreset] {
        [SecPreset(name: "djay 6", base: "djay 6", colours: djay, useDjayColours: true),
         SecPreset(name: "rekordbox phrase", base: "rekordbox phrase", colours: rekordbox),
         SecPreset(name: "Ableton clips", base: "Ableton clips", colours: ableton),
         SecPreset(name: "High contrast", base: "High contrast", colours: contrast),
         SecPreset(name: "Pastel", base: "Pastel", colours: pastel),
         SecPreset(name: "Mono + accent", base: "Mono + accent", colours: mono)]
    }
    static func original(_ base: String?) -> SecPreset? { all.first { $0.name == base } }
}

final class PaletteStore: ObservableObject {
    static let shared = PaletteStore()
    @Published var presets: [SecPreset] = BuiltIn.all
    @Published var activeID: UUID?
    @Published var lengthUnit: String = "beats"    // beats | bars | off: the "(32)" before the name
    private var cache: [String: Color] = [:]
    private var url: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SongAnalyzer (Mantra)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("section_colours.json")
    }
    struct File: Codable { var active: UUID?; var presets: [SecPreset]; var lengthUnit: String? }

    init() {
        if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d), !f.presets.isEmpty {
            presets = f.presets; activeID = f.active; lengthUnit = f.lengthUnit ?? "beats"
        }
        if activeID == nil || !presets.contains(where: { $0.id == activeID }) { activeID = presets.first?.id }
    }

    var active: SecPreset { presets.first { $0.id == activeID } ?? presets.first ?? BuiltIn.all[0] }

    func save() {
        cache = [:]
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(File(active: activeID, presets: presets, lengthUnit: lengthUnit)) { try? d.write(to: url) }
        objectWillChange.send()
        AppModel.shared.objectWillChange.send()          // live: deck, overview, section bar, History rows
        HistoryStore.shared.objectWillChange.send()
    }

    func colour(kind: String) -> Color {
        if let c = cache[kind] { return c }
        let c = Color(hexString: active.colours[kind] ?? active.colours["Other"] ?? "#8C8C8C") ?? .gray
        cache[kind] = c
        return c
    }

    // ---- full editing
    func select(_ id: UUID) { activeID = id; save() }
    func select(name: String) { if let p = presets.first(where: { $0.name.lowercased() == name.lowercased() }) { select(p.id) } }
    func set(kind: String, _ c: Color) {
        guard let i = presets.firstIndex(where: { $0.id == activeID }) else { return }
        presets[i].colours[kind] = c.hexString; save()
    }
    func saveAsNew(_ name: String) {
        var p = active; p.id = UUID(); p.name = uniq(name); p.base = active.base
        presets.append(p); activeID = p.id; save()
    }
    func duplicate() { saveAsNew(active.name + " copy") }
    func rename(_ name: String) {
        guard let i = presets.firstIndex(where: { $0.id == activeID }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        presets[i].name = uniq(name, except: presets[i].id); save()
    }
    func delete() {
        guard presets.count > 1, let i = presets.firstIndex(where: { $0.id == activeID }) else { return }
        presets.remove(at: i); activeID = presets[max(0, i - 1)].id; save()
    }
    func reset() {
        guard let i = presets.firstIndex(where: { $0.id == activeID }), let o = BuiltIn.original(presets[i].base) else { return }
        presets[i].colours = o.colours; presets[i].useDjayColours = o.useDjayColours; save()
    }
    func restoreBuiltIns() {
        for b in BuiltIn.all where !presets.contains(where: { $0.name == b.name }) { presets.append(b) }
        save()
    }
    func export() {
        let p = NSSavePanel(); p.nameFieldStringValue = "\(active.name).sectioncolours.json"; p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(active).write(to: u)
    }
    func importFile() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]; p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls { importData(try? Data(contentsOf: u)) }
    }
    func importData(_ d: Data?) {
        guard let d, var pr = try? JSONDecoder().decode(SecPreset.self, from: d) else { AppModel.shared.log("import: not a section colour preset", "ERROR"); return }
        pr.id = UUID(); pr.name = uniq(pr.name); presets.append(pr); activeID = pr.id; save()
    }
    private func uniq(_ n: String, except: UUID? = nil) -> String {
        var name = n, k = 2
        while presets.contains(where: { $0.name == name && $0.id != except }) { name = "\(n) \(k)"; k += 1 }
        return name
    }
}

extension Color {
    init?(hexString: String) {
        let s = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self = Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hexString: String {
        let n = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
    }
    var hsb: (Double, Double, Double) {
        let n = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        n.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (Double(h), Double(s), Double(b))
    }
}

/// "(32) Chorus": the length in beats (or bars) BEFORE the name; only "(32)" when the chip is too narrow
enum SecLabel {
    static func count(_ s: SongData, _ sc: Sec) -> Int? {
        switch PaletteStore.shared.lengthUnit {
        case "bars": return s.bars(sc)
        case "beats":
            let n = s.beats.filter { $0 >= sc.start - 0.03 && $0 < sc.end - 0.03 }.count
            return n > 0 ? n : s.bars(sc) * 4
        default: return nil
        }
    }
    static func text(_ s: SongData, _ sc: Sec) -> String {
        let name = sc.label.isEmpty ? sc.name : sc.label
        guard let n = count(s, sc) else { return sc.label.isEmpty ? "\(s.bars(sc))" : sc.label }
        return "(\(n)) \(name)"
    }
    static func short(_ s: SongData, _ sc: Sec) -> String {
        guard let n = count(s, sc) else { return sc.label.isEmpty ? "\(s.bars(sc))" : sc.label }
        return "(\(n))"
    }
    /// a History row has no SongData: the bars it cached (beats = bars x 4)
    static func fitRow(_ sc: Sec, bars: Int, width w: CGFloat, size: CGFloat) -> String {
        let u = PaletteStore.shared.lengthUnit
        let name = sc.label.isEmpty ? sc.name : sc.label
        guard u != "off" else { return sc.label.isEmpty ? "\(bars)" : sc.label }
        let n = u == "bars" ? bars : bars * 4
        let full = "(\(n)) \(name)"
        return CGFloat(full.count) * size * 0.56 + 8 <= w ? full : "(\(n))"
    }
    /// the text that fits a chip of width w at this font size
    static func fit(_ s: SongData, _ sc: Sec, width w: CGFloat, size: CGFloat) -> String {
        let full = text(s, sc)
        let est = CGFloat(full.count) * size * 0.56 + 8
        return est <= w ? full : short(s, sc)
    }
}

// ---------------------------------------------------------------- the colour editor window
final class PaletteWindow: NSObject, NSWindowDelegate {
    static let shared = PaletteWindow()
    private var win: NSWindow?
    func toggle() { if let w = win, w.isVisible { w.close() } else { show() } }
    func show() {
        if win == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 700), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Section colours · SongAnalyzer (Mantra)"
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.contentView = hosted(PaletteEditor(store: PaletteStore.shared))
            w.setFrameAutosaveName("SongAnalyzerPalette")
            w.delegate = self
            win = w
        }
        win?.center(); win?.makeKeyAndOrderFront(nil)
    }
    var window: NSWindow? { win }
}

struct PaletteEditor: View {
    @ObservedObject var store: PaletteStore
    @State private var newName = ""
    @State private var renaming = ""
    @State private var confirmDelete = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("PRESET").font(mono(11, .bold)).foregroundColor(C.dim)
                Picker("", selection: Binding(get: { store.activeID ?? UUID() }, set: { store.select($0) })) {
                    ForEach(store.presets) { p in Text(p.name).tag(p.id) }
                }.labelsHidden().frame(width: 220)
                Spacer()
                Text("LENGTH").font(mono(11, .bold)).foregroundColor(C.dim)
                Picker("", selection: Binding(get: { store.lengthUnit }, set: { store.lengthUnit = $0; store.save() })) {
                    Text("beats").tag("beats"); Text("bars").tag("bars"); Text("off").tag("off")
                }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
            }
            // the preview strip: how the chips look with this preset
            HStack(spacing: 3) {
                ForEach(["Intro", "Verse", "Pre-Chorus", "Chorus", "Bridge", "Drop", "Outro"], id: \.self) { k in
                    let c = store.colour(kind: k)
                    Text(k).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        .foregroundColor(DJ.textOn(c)).padding(.vertical, 5).frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 4).fill(DJ.dark(c)))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(c, lineWidth: 1.5))
                }
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(SecKind.all, id: \.self) { k in
                        HStack {
                            Text(k).font(ui(13)).foregroundColor(C.text).frame(width: 140, alignment: .leading)
                            ColorPicker("", selection: Binding(get: { store.colour(kind: k) }, set: { store.set(kind: k, $0) }), supportsOpacity: false)
                                .labelsHidden()
                            Text(store.active.colours[k] ?? "").font(mono(11)).foregroundColor(C.dim)
                            Spacer()
                            RoundedRectangle(cornerRadius: 3).fill(store.colour(kind: k)).frame(width: 120, height: 16)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(C.panel.opacity(0.5)))
                    }
                }
            }
            if store.active.useDjayColours {
                Text("djay 6: a section colour read off djay's own screen (in the sidecar) wins over this table.")
                    .font(ui(11)).foregroundColor(C.dim)
            }
            FlowRows(hSpacing: 6, vSpacing: 6) {
                TextField("new preset name", text: $newName).textFieldStyle(.roundedBorder).frame(width: 170)
                BenchButton(label: "SAVE AS NEW", color: C.accent, enabled: !newName.isEmpty) { store.saveAsNew(newName); newName = "" }
                BenchButton(label: "DUPLICATE") { store.duplicate() }
                TextField("rename to", text: $renaming).textFieldStyle(.roundedBorder).frame(width: 140)
                BenchButton(label: "RENAME", enabled: !renaming.isEmpty) { store.rename(renaming); renaming = "" }
                BenchButton(label: "RESET", enabled: BuiltIn.original(store.active.base) != nil) { store.reset() }
                    .help("back to the original colours of \(store.active.base ?? "–")")
                BenchButton(label: "DELETE", color: C.red, enabled: store.presets.count > 1) { confirmDelete = true }
                BenchButton(label: "EXPORT") { store.export() }
                BenchButton(label: "IMPORT") { store.importFile() }
                BenchButton(label: "RESTORE BUILT-INS") { store.restoreBuiltIns() }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 560)
        .background(SkinPage())
        .alert("Delete the preset \"\(store.active.name)\"?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.delete() }
            Button("Cancel", role: .cancel) {}
        }
    }
}
