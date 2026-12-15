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
    private(set) var sampleRate: Double = 44100
    private(set) var length: AVAudioFramePosition = 0
    private var startFrame: AVAudioFramePosition = 0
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
        sampleRate = f.processingFormat.sampleRate
        length = f.length
        startFrame = 0; pausedAt = 0
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }
        attachOnce(f.processingFormat)
        engine.prepare()
        if wasRunning { try? engine.start() }
    }

    func ensureEngine() {
        if !engine.isRunning { try? engine.start() }
    }

    var position: Double {
        guard playing, let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt) else { return pausedAt }
        let t = Double(startFrame + pt.sampleTime) / sampleRate
        return max(0, min(duration, t))
    }

    func play(from t: Double? = nil) {
        guard let f = file else { return }
        ensureEngine()
        let at = t ?? pausedAt
        let fr = AVAudioFramePosition(max(0, min(Double(length - 1), at * sampleRate)))
        node.stop()
        startFrame = fr
        let n = AVAudioFrameCount(max(0, length - fr))
        guard n > 0 else { return }
        node.scheduleSegment(f, startingFrame: fr, frameCount: n, at: nil, completionHandler: nil)
        node.play()
        playing = true
    }

    func pause() {
        pausedAt = position
        node.stop()
        playing = false
    }

    func seek(_ t: Double) {
        if playing { play(from: t) } else { pausedAt = max(0, min(duration, t)) }
    }

    func stop() {
        node.stop()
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
