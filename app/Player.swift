// The player: the song from its file (AVAudioEngine + AVAudioPlayerNode), and the KEY CHECK drone mixed over it.
// Marko, 15.12.2026: "we can also play the song in our application and hear the key is analyzed correctly."
// The drone is a soft pad (root, fifth, octave; TRIAD adds the third, which tells major from minor) made in code
// (AVAudioSourceNode), its own volume, on/off. Nothing plays at launch; the Mac's volume is never touched.
import AVFoundation

/// the drone's voices, read by the audio thread (plain stores, no locks: a value changes at most a few times a second)
final class DroneState {
    static let voices = 6
    let freq = UnsafeMutablePointer<Double>.allocate(capacity: voices)
    let gain = UnsafeMutablePointer<Double>.allocate(capacity: voices)
    let phase = UnsafeMutablePointer<Double>.allocate(capacity: voices * 2)
    var level: Double = 0          // what is heard now (follows target smoothly: no clicks)
    var target: Double = 0
    var lfo: Double = 0
    var sampleRate: Double = 48000
    init() {
        for i in 0..<DroneState.voices { freq[i] = 110; gain[i] = 0 }
        for i in 0..<(DroneState.voices * 2) { phase[i] = 0 }
    }
}

final class Player {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let drone = DroneState()
    private(set) var droneNode: AVAudioSourceNode!
    private(set) var file: AVAudioFile?
    private(set) var url: URL?
    private(set) var sampleRate: Double = 44100
    private(set) var length: AVAudioFramePosition = 0
    private var pausedAt: Double = 0
    private(set) var playing = false
    private var attached = false

    var duration: Double { sampleRate > 0 ? Double(length) / sampleRate : 0 }

    init() {
        let st = drone
        droneNode = AVAudioSourceNode { _, _, frameCount, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let n = Int(frameCount)
            let sr = st.sampleRate
            let twoPi = 2.0 * Double.pi
            for f in 0..<n {
                st.level += (st.target - st.level) * 0.00025          // ~80 ms glide
                st.lfo += 0.18 / sr
                if st.lfo > 1 { st.lfo -= 1 }
                let trem = 0.85 + 0.15 * sin(twoPi * st.lfo)
                var s = 0.0
                if st.level > 0.00001 {
                    for v in 0..<DroneState.voices {
                        let g = st.gain[v]
                        if g <= 0 { continue }
                        // two slightly detuned sines per voice (a soft chorus), plus a little second harmonic
                        let f0 = st.freq[v]
                        var p1 = st.phase[v * 2], p2 = st.phase[v * 2 + 1]
                        p1 += f0 * 1.0015 / sr; if p1 > 1 { p1 -= 1 }
                        p2 += f0 * 0.9985 / sr; if p2 > 1 { p2 -= 1 }
                        st.phase[v * 2] = p1; st.phase[v * 2 + 1] = p2
                        s += g * (sin(twoPi * p1) + sin(twoPi * p2) + 0.18 * sin(2 * twoPi * p1)) * 0.5
                    }
                }
                let out = Float(s * st.level * trem * 0.22)
                for b in bufs {
                    if let p = b.mData?.assumingMemoryBound(to: Float.self) { p[f] = out }
                }
            }
            return noErr
        }
    }

    private func attachOnce(_ fmt: AVAudioFormat) {
        if !attached {
            engine.attach(node)
            engine.attach(droneNode)
            let outFmt = engine.outputNode.inputFormat(forBus: 0)
            drone.sampleRate = outFmt.sampleRate > 0 ? outFmt.sampleRate : 48000
            let mono = AVAudioFormat(standardFormatWithSampleRate: drone.sampleRate, channels: 1)
            engine.connect(droneNode, to: engine.mainMixerNode, format: mono)
            attached = true
        }
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
    }

    func load(_ url: URL) throws {
        stop()
        let f = try AVAudioFile(forReading: url)
        file = f
        self.url = url
        sampleRate = f.processingFormat.sampleRate
        length = f.length
        pausedAt = 0; setLoop(nil, nil)
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }
        attachOnce(f.processingFormat)
        engine.prepare()
        if wasRunning { try? engine.start() }
    }

    func ensureEngine() {
        if !engine.isRunning { try? engine.start() }
    }

    // ------------------------------------------------------------ the timeline (v6): what is scheduled, in file frames
    // Every piece handed to the node is remembered as (player sample where it starts, file frame where it starts, length), so
    // the position is exact even across loop passes. A loop is sample-accurate: the approach plays to b - X, then a short
    // equal-power crossfade (the last X frames of the section into the X frames before its start) and the loop buffer
    // [a, b - X) + crossfade again and again, queued two passes ahead; no click at the loop point.
    struct Piece { var p0: Int64; var f0: Int64; var n: Int64; var isLoop: Bool }
    private var pieces: [Piece] = []
    private var schedEnd: Int64 = 0                 // player sample where the next piece would start
    private var gen = 0                             // bumped at every stop: old completion callbacks are ignored
    private(set) var loopA: Int64 = -1, loopB: Int64 = -1
    private var loopBuf: AVAudioPCMBuffer?
    private var xfadeBuf: AVAudioPCMBuffer?
    private var loopsQueued = 0
    private(set) var loopPasses = 0                 // loop passes finished (played back)
    private(set) var lastPassEnd: Int64 = -1        // file frame where the last finished pass ended (== loopB)
    var looping: Bool { loopA >= 0 && loopB > loopA }
    var xfadeFrames: Int64 { Int64((sampleRate * 0.005).rounded()) }    // 5 ms

    private var renderSample: Int64? {
        guard let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt) else { return nil }
        return pt.sampleTime
    }

    var position: Double {
        guard playing, let s = renderSample else { return pausedAt }
        return Double(fileFrame(at: s)) / sampleRate
    }

    /// the file frame playing at player sample s
    func fileFrame(at s: Int64) -> Int64 {
        for pc in pieces.reversed() where s >= pc.p0 {
            return pc.f0 + min(pc.n, s - pc.p0)
        }
        return pieces.first?.f0 ?? Int64(pausedAt * sampleRate)
    }

    private func reset() {
        gen += 1
        node.stop()
        pieces = []; schedEnd = 0; loopsQueued = 0
    }

    private func addSegment(_ f0: Int64, _ f1: Int64) {
        guard let f = file, f1 > f0 else { return }
        node.scheduleSegment(f, startingFrame: f0, frameCount: AVAudioFrameCount(f1 - f0), at: nil, completionHandler: nil)
        pieces.append(Piece(p0: schedEnd, f0: f0, n: f1 - f0, isLoop: false)); schedEnd += f1 - f0
    }

    private func addBuffer(_ b: AVAudioPCMBuffer, f0: Int64, isLoop: Bool) {
        let g = gen
        node.scheduleBuffer(b, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.gen == g, isLoop else { return }
                self.loopsQueued -= 1; self.loopPasses += 1; self.lastPassEnd = f0 + Int64(b.frameLength)
                self.topUp()
            }
        }
        pieces.append(Piece(p0: schedEnd, f0: f0, n: Int64(b.frameLength), isLoop: isLoop)); schedEnd += Int64(b.frameLength)
        if pieces.count > 64 { pieces.removeFirst(pieces.count - 64) }
    }

    /// keep two loop passes queued
    func topUp() {
        guard looping, playing, let lb = loopBuf else { return }
        while loopsQueued < 2 { addBuffer(lb, f0: loopA, isLoop: true); loopsQueued += 1 }
    }

    /// read with its own AVAudioFile (the node reads the shared one for its segments)
    private func read(_ f0: Int64, _ n: Int64) -> AVAudioPCMBuffer? {
        guard let u = url, let f = try? AVAudioFile(forReading: u), n > 0,
              let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        f.framePosition = f0
        do { try f.read(into: b, frameCount: AVAudioFrameCount(n)) } catch { return nil }
        return b
    }

    /// the loop [a, b) in seconds; nil = no loop. The buffers are made here (main thread, once per loop).
    func setLoop(_ a: Double?, _ b: Double?) {
        guard let a, let b, b > a, file != nil else { loopA = -1; loopB = -1; loopBuf = nil; xfadeBuf = nil; return }
        let fa = Int64((a * sampleRate).rounded()), fb = min(length, Int64((b * sampleRate).rounded()))
        if fa == loopA && fb == loopB && loopBuf != nil { return }
        loopA = fa; loopB = fb; loopPasses = 0; lastPassEnd = -1
        let X = min(xfadeFrames, fa, (fb - fa) / 4)
        // the pass = [a, b - X) then the crossfade (b - X .. b fading out, a - X .. a fading in): it ends just before a
        guard let body = read(fa, fb - fa) else { loopBuf = nil; return }
        if X > 0, let pre = read(fa - X, X), let tail = read(fb - X, X), let bd = body.floatChannelData, let pd = pre.floatChannelData, let td = tail.floatChannelData {
            let n = Int(fb - fa), x = Int(X)
            for c in 0..<Int(body.format.channelCount) {
                for i in 0..<x {
                    let g = Float(Double(i) / Double(x) * Double.pi / 2)
                    bd[c][n - x + i] = td[c][i] * cos(g) + pd[c][i] * sin(g)
                }
            }
            // the crossfade alone, for the approach (it plays to b - X, then this, then the first loop buffer)
            if let xb = AVAudioPCMBuffer(pcmFormat: body.format, frameCapacity: AVAudioFrameCount(X)), let xd = xb.floatChannelData {
                xb.frameLength = AVAudioFrameCount(X)
                for c in 0..<Int(body.format.channelCount) { for i in 0..<x { xd[c][i] = bd[c][n - x + i] } }
                xfadeBuf = xb
            }
        } else { xfadeBuf = nil }
        loopBuf = body
    }

    /// play from t; with a loop armed and t before its end: approach, crossfade, loop passes. Otherwise to the song's end.
    func play(from t: Double? = nil) {
        guard file != nil else { return }
        ensureEngine()
        let at = t ?? pausedAt
        let fr = max(0, min(length - 1, Int64(at * sampleRate)))
        reset()
        playing = true
        schedule(from: fr)
        node.play()
    }

    private func schedule(from fr: Int64) {
        if looping, fr < loopB, let lb = loopBuf {
            let X = xfadeBuf.map { Int64($0.frameLength) } ?? 0
            if fr < loopB - X {
                addSegment(fr, loopB - X)
                if let xb = xfadeBuf { addBuffer(xb, f0: loopB - X, isLoop: false) }
            }
            _ = lb
            topUp()
        } else {
            addSegment(fr, length)
        }
    }

    /// LOOP released while playing: the song goes on from where it is (the current pass is not cut, the rest follows)
    func releaseLoop() {
        let wasPlaying = playing
        let p = position
        setLoop(nil, nil)
        if wasPlaying { play(from: p) } else { pausedAt = p }
    }

    /// a loop armed while playing: re-plan from the playhead (before the loop: the song plays into it; inside: loops at b)
    func armLoop(_ a: Double, _ b: Double) {
        setLoop(a, b)
        if playing { play(from: position) }
    }

    /// LOOP off, a section clicked: at `when` (s, the next beat/bar, or now) jump to `to` and play on from there
    func jump(to: Double, at when: Double?) {
        guard playing else { pausedAt = to; return }
        let p = position
        reset()
        let toF = max(0, min(length - 1, Int64(to * sampleRate)))
        if let w = when, w > p {
            addSegment(Int64(p * sampleRate), Int64(w * sampleRate))
        }
        schedule(from: toF)
        node.play()
    }

    func pause() {
        pausedAt = position
        reset()
        playing = false
    }

    func seek(_ t: Double) {
        if playing { play(from: t) } else { pausedAt = max(0, min(duration, t)) }
    }

    func stop() {
        reset()
        playing = false
        drone.target = 0
    }

    var songVolume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    /// the drone on the key: root in octave 2-3, fifth, octave; TRIAD adds the third (major or minor); PAD adds the
    /// third an octave up, softer. volume 0...1; on = false fades it out.
    func setDrone(key: MKey?, style: String, volume: Double, on: Bool) {
        guard let k = key else { drone.target = 0; return }
        let rootMidi = 36 + k.pc + (k.pc < 5 ? 12 : 0)          // between F2 and E3
        func hz(_ m: Int) -> Double { 440 * pow(2, Double(m - 69) / 12) }
        let third = k.minor ? 3 : 4
        var v: [(Int, Double)] = [(rootMidi, 1.0), (rootMidi + 7, 0.7), (rootMidi + 12, 0.55)]
        switch style {
        case "TRIAD": v.append((rootMidi + 12 + third, 0.55)); v.append((rootMidi - 12, 0.5))
        case "PAD": v.append((rootMidi + 24 + third, 0.25)); v.append((rootMidi + 19, 0.3))
        default: break                                              // ROOT+5TH
        }
        for i in 0..<DroneState.voices {
            if i < v.count { drone.freq[i] = hz(v[i].0); drone.gain[i] = v[i].1 } else { drone.gain[i] = 0 }
        }
        if on { ensureEngine() }
        drone.target = on ? max(0, min(1, volume)) : 0
    }
}
