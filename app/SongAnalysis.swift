import Foundation

/// Read a song's sidecar (schema mantra-song-analysis/1, docs/SCHEMA.md). Foundation only.
///   if let s = SongAnalysis(song: "/path/Song.wav") { print(s.bpm, s.camelot, s.beats.count, s.sections) }
struct SongAnalysis {
    struct Section { let name: String; let start: Double; let end: Double; let source: String }
    let path: String
    let raw: [String: Any]
    var title: String { raw["title"] as? String ?? "" }
    var duration: Double { Self.num(raw["duration_s"]) ?? 0 }
    var bpm: Double { Self.num((raw["bpm"] as? [String: Any])?["value"]) ?? 0 }
    var camelot: String { (raw["key"] as? [String: Any])?["camelot"] as? String ?? "" }
    var keyName: String { (raw["key"] as? [String: Any])?["name"] as? String ?? "" }
    var beats: [Double] { ((raw["beatgrid"] as? [String: Any])?["beats"] as? [Any] ?? []).compactMap { Self.num($0) } }
    var downbeats: [Double] { ((raw["beatgrid"] as? [String: Any])?["downbeats"] as? [Any] ?? []).compactMap { Self.num($0) } }
    var sampleRate: Double { Self.num((raw["file"] as? [String: Any])?["sample_rate"]) ?? 0 }
    var lufs: Double? { Self.num((raw["loudness"] as? [String: Any])?["integrated_lufs"]) }
    /// djay's sections only (the truth); empty = not read yet. Ours ("ours_sections") are never shown as the song's sections.
    var sections: [Section] {
        (raw["djay_sections"] as? [[String: Any]] ?? []).compactMap { s in
            guard let a = Self.num(s["start"]), let e = Self.num(s["end"]) else { return nil }
            return Section(name: s["name"] as? String ?? "?", start: a, end: e, source: "djay")
        }
    }
    /// band: "min", "max", "low", "mid", "high" -> 0...255 per point (points_per_second ≈ 99.77)
    func waveform(_ band: String) -> [UInt8] {
        guard let s = (raw["waveform"] as? [String: Any])?[band] as? String, let d = Data(base64Encoded: s) else { return [] }
        return [UInt8](d)
    }

    init?(song: String) {
        let p = song.hasSuffix(".analysis.json") ? song : song + ".analysis.json"
        guard let data = FileManager.default.contents(atPath: p),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (d["schema"] as? String ?? "").hasPrefix("mantra-song-analysis/") else { return nil }
        path = p; raw = d
    }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}
