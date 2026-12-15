// The song: its sidecar "<file>.analysis.json" (schema mantra-song-analysis/1, DJAY_ANALYSIS_PRIVATE docs/SCHEMA.md, read
// with readers/SongAnalysis.swift copied unchanged) plus what the app needs to draw and play it.
// v2 fields are read when present and ignored when not: "rekordbox" and "engine" (BPM, key, sections/phrases, cues) and a
// waveform in its own file ("waveform": {"file": ...} or "waveform_file", same fields as the inline waveform).
// No waveform in the sidecar: the app computes one from the audio (AVAudioFile, ~100 points a second, min/max and RMS in
// three bands 0-250 / 250-4000 / 4000+ Hz), the same shape as djayan's.
// SECTIONS ARE ONLY djay's (Marko, 13.12.2026: "You need to get the right section from djay Pro"): ours are shown only in
// the COMPARE tab, labelled as ours.
import Foundation
import AVFoundation
import CryptoKit
import SwiftUI

// ---------------------------------------------------------------- keys
let PC_NAMES = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

struct MKey: Equatable, Hashable, Codable {
    var pc: Int          // 0 = C
    var minor: Bool

    var name: String { "\(PC_NAMES[((pc % 12) + 12) % 12]) \(minor ? "minor" : "major")" }
    var short: String { "\(PC_NAMES[((pc % 12) + 12) % 12])\(minor ? "m" : "")" }
    /// Camelot: majors B, minors A; C major = 8B, A minor = 8A
    var camelotNumber: Int {
        let majorPc = minor ? (pc + 3) % 12 : pc
        return ((7 * majorPc) % 12 + 7) % 12 + 1
    }
    var camelot: String { "\(camelotNumber)\(minor ? "A" : "B")" }
    func shifted(_ n: Int) -> MKey { MKey(pc: ((pc + n) % 12 + 12) % 12, minor: minor) }
    /// relative major / minor (C major <-> A minor)
    var relative: MKey { minor ? MKey(pc: (pc + 3) % 12, minor: false) : MKey(pc: (pc + 9) % 12, minor: true) }

    static func pcOf(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let f = t.first else { return nil }
        let base: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard var v = base[Character(f.uppercased())] else { return nil }
        let rest = t.dropFirst()
        if rest.hasPrefix("#") || rest.hasPrefix("♯") { v += 1 }
        if rest.hasPrefix("b") || rest.hasPrefix("♭") { v -= 1 }
        return (v + 12) % 12
    }

    /// from a sidecar key: {tonic, mode} / {name} / {camelot} / "Ab major" / "Abm" / "4B"
    static func parse(_ v: Any?) -> MKey? {
        if let d = v as? [String: Any] {
            if let t = d["tonic"] as? String, let pc = pcOf(t) {
                let m = (d["mode"] as? String ?? "").lowercased()
                return MKey(pc: pc, minor: m.hasPrefix("min") || m == "m")
            }
            if let n = d["name"] as? String, let k = parse(n) { return k }
            if let c = d["camelot"] as? String, let k = fromCamelot(c) { return k }
            return nil
        }
        guard let s = (v as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if let k = fromCamelot(s) { return k }
        guard let pc = pcOf(s) else { return nil }
        let rest = s.lowercased().dropFirst().drop(while: { $0 == "#" || $0 == "b" || $0 == "♯" || $0 == "♭" })
        let minor = rest.contains("min") || rest.trimmingCharacters(in: .whitespaces) == "m"
        return MKey(pc: pc, minor: minor)
    }

    static func fromCamelot(_ s: String) -> MKey? {
        let u = s.uppercased().trimmingCharacters(in: .whitespaces)
        guard let l = u.last, l == "A" || l == "B", let n = Int(u.dropLast()), (1...12).contains(n) else { return nil }
        // number n major: pc with ((7*pc)%12 + 7)%12 + 1 == n
        guard let majorPc = (0..<12).first(where: { ((7 * $0) % 12 + 7) % 12 + 1 == n }) else { return nil }
        return l == "B" ? MKey(pc: majorPc, minor: false) : MKey(pc: (majorPc + 9) % 12, minor: true)
    }

    static var all: [MKey] { (0..<12).flatMap { [MKey(pc: $0, minor: false), MKey(pc: $0, minor: true)] } }
}

// ---------------------------------------------------------------- sections, cues, sources
struct Sec: Identifiable {
    let id = UUID()
    let name: String
    let label: String          // what djay prints on the chip ("" = djay prints the bar count)
    let start: Double
    let end: Double
    let colour: String?        // djay's chip colour as read from its screen (sidecar "colour")
    let source: String
}

struct Cue: Identifiable {
    let id = UUID()
    let t: Double
    let name: String
    let source: String         // djay | ours | rekordbox | engine
}

struct SourceValues: Identifiable {
    var id: String { name }
    let name: String           // djay, ours, rekordbox, engine
    var bpm: Double?
    var key: MKey?
    var sections: [Sec]
}

// ---------------------------------------------------------------- the song
final class SongData {
    let audioPath: String
    let sidecarPath: String?
    let doc: [String: Any]
    let analysis: SongAnalysis?
    var title: String
    var artist: String
    var duration: Double
    let beats: [Double]
    let downbeats: [Double]
    let sections: [Sec]                 // djay's only
    let sources: [SourceValues]         // djay, ours, rekordbox, engine (those present)
    let cues: [Cue]
    let sectionsNote: String
    let gridSource: String
    private var snapCache: [String: [Double]] = [:]
    /// the boundaries of a SNAP level (cached per level)
    func snapPoints(_ level: String) -> [Double] {
        if let c = snapCache[level] { return c }
        let p = Snap.points(level, sections: sections, downbeats: downbeats, beats: beats, duration: duration)
        snapCache[level] = p
        return p
    }
    // waveform
    var pps: Double = 100
    var count = 0
    var wmin: [UInt8] = [], wmax: [UInt8] = [], low: [UInt8] = [], mid: [UInt8] = [], high: [UInt8] = []
    var waveSource = "none"             // sidecar | file | computed | none
    let facts: String

    var hasSidecar: Bool { sidecarPath != nil }
    var djay: SourceValues? { sources.first { $0.name == "djay" } }
    var key: MKey? { djay?.key ?? sources.first { $0.key != nil }?.key }
    var bpm: Double? { djay?.bpm ?? sources.first { $0.bpm != nil }?.bpm }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        if let d = v as? [String: Any] { return num(d["value"]) }
        return nil
    }

    /// the sidecar next to the song, or in Application Support/Mantra/analysis/<sha256 of the first MB>.json
    static func findSidecar(_ audio: String) -> String? {
        let p = audio + ".analysis.json"
        if FileManager.default.fileExists(atPath: p) { return p }
        guard let fh = FileHandle(forReadingAtPath: audio) else { return nil }
        let data = fh.readData(ofLength: 1 << 20); try? fh.close()
        let alt = NSHomeDirectory() + "/Library/Application Support/Mantra/analysis/\(sha256(data)).json"
        return FileManager.default.fileExists(atPath: alt) ? alt : nil
    }

    init(audio: String) {
        audioPath = audio
        let sc = SongData.findSidecar(audio)
        sidecarPath = sc
        var d: [String: Any] = [:]
        if let sc, let data = FileManager.default.contents(atPath: sc),
           let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { d = j }
        doc = d
        analysis = sc.flatMap { SongAnalysis(song: $0) }
        let name = (audio as NSString).lastPathComponent
        title = (d["title"] as? String) ?? (name as NSString).deletingPathExtension
        artist = (d["artist"] as? String) ?? ""
        duration = SongData.num(d["duration_s"]) ?? 0
        // djay's grid when the sidecar carries it (beatgrid.beats_djay / downbeats_djay), else ours
        let bg = d["beatgrid"] as? [String: Any] ?? [:]
        let bD = (bg["beats_djay"] as? [Any] ?? []).compactMap { SongData.num($0) }
        let dD = (bg["downbeats_djay"] as? [Any] ?? []).compactMap { SongData.num($0) }
        beats = bD.isEmpty ? (analysis?.beats ?? []) : bD
        downbeats = dD.isEmpty ? (analysis?.downbeats ?? []) : dD
        gridSource = dD.isEmpty ? "ours" : "djay"

        // djay's sections (the song's sections)
        func secs(_ arr: Any?, _ src: String) -> [Sec] {
            (arr as? [[String: Any]] ?? []).compactMap { s in
                guard let a = SongData.num(s["start"] ?? s["start_s"] ?? s["time"]) else { return nil }
                let e = SongData.num(s["end"] ?? s["end_s"]) ?? a
                let nm = (s["name"] as? String) ?? (s["kind"] as? String) ?? (s["label"] as? String) ?? "?"
                return Sec(name: nm, label: (s["label"] as? String) ?? nm, start: a, end: e, colour: s["colour"] as? String, source: src)
            }.sorted { $0.start < $1.start }
        }
        func fixEnds(_ x: [Sec], _ dur: Double) -> [Sec] {
            x.enumerated().map { i, s in
                let e = s.end > s.start ? s.end : (i + 1 < x.count ? x[i + 1].start : dur)
                return Sec(name: s.name, label: s.label, start: s.start, end: e, colour: s.colour, source: s.source)
            }
        }
        let djs = secs(d["djay_sections"], "djay")
        sections = djs
        sectionsNote = djs.isEmpty ? ((d["sections_source"] as? String) ?? "djay sections not read yet") : ""

        // sources
        var src: [SourceValues] = []
        let bp = d["bpm"] as? [String: Any]
        let dj = d["djay"] as? [String: Any] ?? [:]
        let djBpm = SongData.num(dj["bpm"]) ?? ((bp?["source"] as? String) == "djay" ? SongData.num(bp?["value"]) : nil)
        let djKey = MKey.parse(dj["key"]) ?? (((d["key"] as? [String: Any])?["source"] as? String) == "djay" ? MKey.parse(d["key"]) : nil)
        if djBpm != nil || djKey != nil || !djs.isEmpty { src.append(SourceValues(name: "djay", bpm: djBpm, key: djKey, sections: djs)) }
        let g = d["beatgrid"] as? [String: Any] ?? [:]
        let per = ((g["tempo_curve"] as? [String: Any])?["per_bar_bpm"] as? [Any] ?? []).compactMap { SongData.num($0) }.sorted()
        let ourBpm: Double? = per.isEmpty ? SongData.num(g["bpm"]) : per[per.count / 2]
        let ourKey = MKey.parse(d["key_ours"])
        let ours = secs(d["ours_sections"], "ours")
        if ourBpm != nil || ourKey != nil || !ours.isEmpty { src.append(SourceValues(name: "ours", bpm: ourBpm, key: ourKey, sections: ours)) }
        var cs: [Cue] = []
        for nm in ["rekordbox", "engine"] {
            let o = (d[nm] as? [String: Any]) ?? ((d["sources"] as? [String: Any])?[nm] as? [String: Any])
            guard let o, (o["found"] as? Bool) != false else { continue }
            let ss = secs(o["sections"] ?? o["phrases"], nm)
            src.append(SourceValues(name: nm, bpm: SongData.num(o["bpm"]), key: MKey.parse(o["key"]), sections: fixEnds(ss, duration)))
            for (i, c) in (o["cues"] as? [Any] ?? []).enumerated() {
                if let t = SongData.num(c) { cs.append(Cue(t: t, name: "\(i + 1)", source: nm)) }
                else if let c = c as? [String: Any], let t = SongData.num(c["time"] ?? c["t"] ?? c["start"]) {
                    cs.append(Cue(t: t, name: (c["name"] as? String) ?? "\(i + 1)", source: nm))
                }
            }
        }
        sources = src

        // djay's cues
        let c = d["cues"] as? [String: Any] ?? [:]
        if let m = SongData.num(c["magic_first_cue_s"]) { cs.insert(Cue(t: m, name: "MAGIC", source: "djay"), at: 0) }
        for (i, u) in (c["djay_user_cues_s"] as? [Any] ?? []).enumerated() {
            if let t = SongData.num(u) { cs.append(Cue(t: t, name: "\(i + 1)", source: "djay")) }
            else if let o = u as? [String: Any], let t = SongData.num(o["time"] ?? o["t"]) { cs.append(Cue(t: t, name: "\(i + 1)", source: "djay")) }
        }
        cues = cs

        // file facts in one line
        let f = d["file"] as? [String: Any] ?? [:]
        var fl: [String] = []
        if let sr = SongData.num(f["sample_rate"]) { fl.append(String(format: "%.1f kHz", sr / 1000)) }
        if let b = SongData.num(f["bit_depth"]) { fl.append("\(Int(b))-bit") } else if (f["lossy"] as? Bool) == true { fl.append("lossy") }
        if let c = f["codec"] as? String { fl.append(c.uppercased()) }
        if let k = SongData.num(f["bitrate_kbps"]) { fl.append(String(format: "%.0f kbps", k)) }
        if let l = SongData.num((d["loudness"] as? [String: Any])?["integrated_lufs"]) { fl.append(String(format: "%.1f LUFS", l)) }
        facts = fl.joined(separator: " · ")

        loadWaveform()
    }

    private func loadWaveform() {
        var w = doc["waveform"] as? [String: Any] ?? [:]
        var file: String? = (w["file"] as? String) ?? (doc["waveform_file"] as? String)
        if let f = file, !f.hasPrefix("/"), let sc = sidecarPath { file = ((sc as NSString).deletingLastPathComponent as NSString).appendingPathComponent(f) }
        if w["min"] == nil, let file, let data = FileManager.default.contents(atPath: file),
           let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            w = (j["waveform"] as? [String: Any]) ?? j
            waveSource = "file"
        } else if w["min"] != nil { waveSource = "sidecar" }
        func bytes(_ k: String) -> [UInt8] {
            if let s = w[k] as? String, let b = Data(base64Encoded: s) { return [UInt8](b) }
            if let a = w[k] as? [Any] { return a.compactMap { SongData.num($0) }.map { UInt8(max(0, min(255, $0))) } }
            return []
        }
        pps = SongData.num(w["points_per_second"]) ?? 100
        wmin = bytes("min"); wmax = bytes("max"); low = bytes("low"); mid = bytes("mid"); high = bytes("high")
        count = [wmin.count, wmax.count, low.count, mid.count, high.count].min() ?? 0
        if count == 0 { waveSource = "none" }
    }

    /// no waveform in the sidecar: computed from the audio (called off the main thread)
    func computeWaveformIfMissing() {
        guard count == 0, let f = try? AVAudioFile(forReading: URL(fileURLWithPath: audioPath)) else { return }
        let sr = f.processingFormat.sampleRate
        let total = f.length
        if duration <= 0 { duration = Double(total) / sr }
        let pps = 100.0
        let hop = max(1, Int(sr / pps))
        let n = Int(total) / hop + 1
        var mn = [Float](repeating: 0, count: n), mx = [Float](repeating: 0, count: n)
        var lo = [Float](repeating: 0, count: n), mi = [Float](repeating: 0, count: n), hi = [Float](repeating: 0, count: n)
        // two-pole (two one-poles in a row) low passes at 250 Hz and 4 kHz
        func coef(_ fc: Double) -> Float { Float(1 - exp(-2 * Double.pi * fc / sr)) }
        let a1 = coef(250), a2 = coef(4000)
        var l1 = Float(0), l1b = Float(0), l2 = Float(0), l2b = Float(0)
        var sLo = Float(0), sMi = Float(0), sHi = Float(0), cnt = 0, vmin = Float(0), vmax = Float(0), idx = 0
        let chunk: AVAudioFrameCount = 65536
        guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) else { return }
        let ch = Int(f.processingFormat.channelCount)
        while f.framePosition < total {
            do { try f.read(into: buf, frameCount: chunk) } catch { break }
            let fl = Int(buf.frameLength)
            if fl == 0 { break }
            guard let data = buf.floatChannelData else { break }
            for i in 0..<fl {
                var x = Float(0)
                for c in 0..<ch { x += data[c][i] }
                x /= Float(ch)
                l1 += a1 * (x - l1); l1b += a1 * (l1 - l1b)
                l2 += a2 * (x - l2); l2b += a2 * (l2 - l2b)
                let bl = l1b, bm = l2b - l1b, bh = x - l2b
                sLo += bl * bl; sMi += bm * bm; sHi += bh * bh
                vmin = min(vmin, x); vmax = max(vmax, x); cnt += 1
                if cnt >= hop {
                    if idx < n {
                        mn[idx] = vmin; mx[idx] = vmax
                        lo[idx] = (sLo / Float(cnt)).squareRoot(); mi[idx] = (sMi / Float(cnt)).squareRoot(); hi[idx] = (sHi / Float(cnt)).squareRoot()
                    }
                    idx += 1; cnt = 0; sLo = 0; sMi = 0; sHi = 0; vmin = 0; vmax = 0
                }
            }
        }
        let m = max(1, idx)
        let top = max(1e-9, max(lo.prefix(m).max() ?? 0, mi.prefix(m).max() ?? 0, hi.prefix(m).max() ?? 0))
        func q(_ v: Float) -> UInt8 { UInt8(max(0, min(255, (v + 1) * 127.5))) }
        func b(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v / top * 255))) }
        wmin = mn.prefix(m).map(q); wmax = mx.prefix(m).map(q)
        low = lo.prefix(m).map(b); self.mid = mi.prefix(m).map(b); high = hi.prefix(m).map(b)
        self.pps = sr / Double(hop)
        count = m
        waveSource = "computed"
    }

    struct Col { var env: Float; var lo: Float; var mi: Float; var hi: Float }

    /// the waveform between t and t + span, max of each band
    func col(at t: Double, span: Double) -> Col {
        let a = max(0, Int(t * pps)), e = min(count, max(a + 1, Int((t + span) * pps)))
        var c = Col(env: 0, lo: 0, mi: 0, hi: 0)
        guard a < count, a < e else { return c }
        for j in a..<e {
            c.env = max(c.env, (Float(wmax[j]) - Float(wmin[j])) / 510)
            c.lo = max(c.lo, Float(low[j]) / 255); c.mi = max(c.mi, Float(mid[j]) / 255); c.hi = max(c.hi, Float(high[j]) / 255)
        }
        return c
    }

    private var colCache: (Int, [Col]) = (0, [])
    func columns(_ n: Int) -> [Col] {
        if colCache.0 == n { return colCache.1 }
        let dur = max(0.001, duration)
        let out = (0..<max(0, n)).map { i in col(at: Double(i) / Double(n) * dur, span: dur / Double(n)) }
        colCache = (n, out)
        return out
    }

    func sectionAt(_ t: Double) -> (Int, Sec)? {
        for (i, s) in sections.enumerated() where t >= s.start && t < s.end { return (i, s) }
        return nil
    }

    /// bar number (1 = the first downbeat; before it negative like djay) and beat in the bar
    func barBeat(_ t: Double) -> (Int, Int)? {
        guard !downbeats.isEmpty else { return nil }
        var lo = 0, hi = downbeats.count - 1
        if t < downbeats[0] {
            let bl = downbeats.count > 1 ? downbeats[1] - downbeats[0] : 2
            return (-Int(((downbeats[0] - t) / bl).rounded(.up)), 1)
        }
        while lo < hi { let m = (lo + hi + 1) / 2; if downbeats[m] <= t { lo = m } else { hi = m - 1 } }
        let bi = lo
        let beatIdx = beats.lastIndex(where: { $0 <= t + 0.001 }) ?? 0
        let firstBeatOfBar = beats.firstIndex(where: { $0 >= downbeats[bi] - 0.02 }) ?? 0
        return (bi + 1, max(1, min(4, beatIdx - firstBeatOfBar + 1)))
    }

    /// how many bars a section covers (djay prints this on chips it does not name)
    func bars(_ s: Sec) -> Int {
        SectionCount.bars(start: s.start, end: s.end, downbeats: downbeats, bpm: bpm)
    }
    /// v9: the sections with their counts, made once; the deck, the overview and the library all read these
    private(set) lazy var tags: [TagSection] = sections.map { s in
        TagSection(sec: s, beats: SectionCount.beats(start: s.start, end: s.end, beats: beats, downbeats: downbeats, bpm: bpm), bars: bars(s))
    }
}

func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

// ---------------------------------------------------------------- the song list (~/Downloads/tidaldl)
struct SongItem: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let hasSidecar: Bool
}

struct SongFolder: Identifiable {
    var id: String { path }
    let path: String
    let name: String
    let songs: [SongItem]
}

enum SongLibrary {
    static let root = NSHomeDirectory() + "/Downloads/tidaldl"
    static let exts: Set<String> = ["m4a", "mp3", "wav", "aif", "aiff", "flac", "aac", "mp4", "caf"]

    static func scan() -> [SongFolder] {
        let fm = FileManager.default
        var byFolder: [String: [SongItem]] = [:]
        guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        for case let u as URL in en {
            guard exts.contains(u.pathExtension.lowercased()) else { continue }
            let p = u.path
            let dir = (p as NSString).deletingLastPathComponent
            byFolder[dir, default: []].append(SongItem(path: p, name: u.deletingPathExtension().lastPathComponent,
                                                       hasSidecar: fm.fileExists(atPath: p + ".analysis.json")))
        }
        return byFolder.map { k, v in
            let rel = k == root ? "tidaldl" : String(k.dropFirst(root.count + 1))
            return SongFolder(path: k, name: rel, songs: v.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
