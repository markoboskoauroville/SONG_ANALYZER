// What the app itself makes, kept in its own data folder (never in the sidecar, which is djayan's):
// ~/Library/Application Support/SongAnalyzer (Mantra)/songs.json, one entry per song path:
//   verdict  {verdict: ok | wrong | unsure, should_be (key name), should_be_camelot, detected, note, date}
//   cues     [{id, t, name}]  Marko's own cue points
// Full editing from the first version (MANTRA_MANIFEST modules/full-editing-first-version.md): every verdict and every cue
// can be seen, changed in every field and deleted (VERDICTS tab; cues on the deck).
import Foundation

struct Verdict: Codable, Equatable {
    var verdict: String            // ok | wrong | unsure
    var shouldBe: String?          // key name, e.g. "A minor" (when wrong)
    var shouldBeCamelot: String?
    var detected: String           // the key the analysis gave, e.g. "Ab major (4B, djay)"
    var note: String
    var date: String
}

struct UserCue: Codable, Identifiable, Equatable {
    var id: UUID
    var t: Double
    var name: String
}

struct SongNote: Codable, Equatable {
    var path: String
    var title: String
    var verdict: Verdict?
    var cues: [UserCue]
}

final class NoteStore: ObservableObject {
    @Published private(set) var notes: [String: SongNote] = [:]
    let file: URL

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(APP_NAME)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("songs.json")
        if let d = try? Data(contentsOf: file), let n = try? JSONDecoder().decode([String: SongNote].self, from: d) { notes = n }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(notes) { try? d.write(to: file, options: .atomic) }
    }

    func note(_ path: String, title: String) -> SongNote { notes[path] ?? SongNote(path: path, title: title, verdict: nil, cues: []) }

    func setVerdict(_ path: String, title: String, _ v: Verdict?) {
        var n = note(path, title: title); n.verdict = v; n.title = title
        put(n)
    }

    func setCues(_ path: String, title: String, _ c: [UserCue]) {
        var n = note(path, title: title); n.cues = c.sorted { $0.t < $1.t }; n.title = title
        put(n)
    }

    func remove(_ path: String) { notes[path] = nil; save() }

    private func put(_ n: SongNote) {
        if n.verdict == nil && n.cues.isEmpty { notes[n.path] = nil } else { notes[n.path] = n }
        save()
    }

    static func now() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: Date())
    }
}
