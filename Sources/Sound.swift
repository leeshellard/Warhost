import Foundation
import AVFoundation
import simd

enum SoundKind: Int, CaseIterable {
    case clash, thud, bite, arrow, gun, musket, laser, plasma, rocket, cannon, explosion, magic, roar
}

/// Battle audio. Every sound is synthesised at launch, so the app ships no audio files.
/// Effects are placed in stereo around the camera and fade with distance.
final class SoundEngine {
    static let shared = SoundEngine()

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var voices: [AVAudioPlayerNode] = []
    private var voiceCursor = 0
    private let musicNode = AVAudioPlayerNode()
    private let dinNode = AVAudioPlayerNode()
    private let cryNode = AVAudioPlayerNode()
    private var bank: [SoundKind: [AVAudioPCMBuffer]] = [:]
    private var cry: AVAudioPCMBuffer?
    private var ready = false
    private var started = false
    private var lastPlayed: [SoundKind: Double] = [:]
    private var din: Float = 0

    /// 0...1 volumes, saved between launches.
    var effectsVolume: Float = UserDefaults.standard.object(forKey: "sfxVolume") as? Float ?? 0.8 {
        didSet { UserDefaults.standard.set(effectsVolume, forKey: "sfxVolume") }
    }
    var musicVolume: Float = UserDefaults.standard.object(forKey: "musicVolume") as? Float ?? 0.45 {
        didSet { UserDefaults.standard.set(musicVolume, forKey: "musicVolume"); musicNode.volume = musicVolume * 0.6 }
    }
    var muted: Bool = UserDefaults.standard.bool(forKey: "soundMuted") {
        didSet { UserDefaults.standard.set(muted, forKey: "soundMuted"); engine.mainMixerNode.outputVolume = muted ? 0 : 1 }
    }

    private init() {
        if ProcessInfo.processInfo.environment["WARHOST_BENCH"] != nil { return }   // keep benchmarks silent
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Synth.makeBank()
            let music = Synth.music()
            let dinLoop = Synth.din()
            let warCry = Synth.warCry()
            if let dir = ProcessInfo.processInfo.environment["WARHOST_SOUNDDUMP"] {
                var all: [(String, [Float])] = [("music", music), ("din", dinLoop), ("warcry", warCry)]
                for (k, list) in made { for (i, x) in list.enumerated() { all.append(("\(k)-\(i)", x)) } }
                for (name, x) in all { Synth.writeWAV(x, to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".wav")) }
                print("SOUNDDUMP \(all.count)"); fflush(stdout)
            }
            DispatchQueue.main.async { self.setUp(bank: made, music: music, din: dinLoop, cry: warCry) }
        }
    }

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in b.floatChannelData![0].assign(from: src.baseAddress!, count: samples.count) }
        return b
    }

    private func setUp(bank made: [SoundKind: [[Float]]], music: [Float], din dinLoop: [Float], cry warCry: [Float]) {
        for (k, list) in made { bank[k] = list.map { buffer($0) } }
        cry = buffer(warCry)
        for _ in 0..<28 {
            let v = AVAudioPlayerNode()
            engine.attach(v)
            engine.connect(v, to: engine.mainMixerNode, format: format)
            voices.append(v)
        }
        for n in [musicNode, dinNode, cryNode] {
            engine.attach(n)
            engine.connect(n, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
        do { try engine.start() } catch { NSLog("Warhost audio: \(error)"); return }
        musicNode.scheduleBuffer(buffer(music), at: nil, options: .loops, completionHandler: nil)
        musicNode.volume = musicVolume * 0.6
        musicNode.play()
        dinNode.scheduleBuffer(buffer(dinLoop), at: nil, options: .loops, completionHandler: nil)
        dinNode.volume = 0
        dinNode.play()
        for v in voices { v.play() }
        ready = true
    }

    /// The armies roar as the battle begins.
    func battleStarted() {
        guard ready, let c = cry else { return }
        cryNode.stop()
        cryNode.volume = effectsVolume * 0.7
        cryNode.scheduleBuffer(c, at: nil, options: [], completionHandler: nil)
        cryNode.play()
    }

    /// Play this frame's battle sounds. Only the nearest few of each kind are heard.
    func update(events: [(SoundKind, float3)], camera: OrbitCamera, running: Bool) {
        guard ready else { return }
        let now = CACurrentMediaTime()
        // background din follows how much fighting there is
        var melee = 0
        for e in events where e.0 == .clash || e.0 == .thud || e.0 == .bite { melee += 1 }
        let want: Float = running ? min(1, Float(melee) / 6) : 0
        din += (want - din) * (want > din ? 0.08 : 0.02)
        let zoom = 1 / (1 + camera.distance / 140)
        dinNode.volume = din * effectsVolume * 0.55 * (0.4 + 0.6 * zoom)
        guard running, !events.isEmpty else { return }

        let listener = camera.target
        let right = camera.groundRight
        var best: [SoundKind: (Float, float3)] = [:]
        for e in events {
            let d = simd_distance(e.1, listener)
            if let b = best[e.0], b.0 <= d { continue }
            best[e.0] = (d, e.1)
        }
        for (k, b) in best {
            let gap = minGap(k)
            if let t = lastPlayed[k], now - t < gap { continue }
            let att = 1 / (1 + powf(b.0 / 45, 2))
            var vol = att * gain(k) * effectsVolume * (0.35 + 0.65 * zoom)
            if k == .explosion || k == .cannon { vol = max(vol, 0.18 * gain(k) * effectsVolume) }   // big bangs carry
            if vol < 0.01 { continue }
            guard let list = bank[k], !list.isEmpty else { continue }
            lastPlayed[k] = now
            let off = b.1 - listener
            let pan = max(-0.9, min(0.9, (off.x * right.x + off.z * right.y) / (40 + camera.distance * 0.3)))
            let v = voices[voiceCursor]
            voiceCursor = (voiceCursor + 1) % voices.count
            v.volume = min(1, vol)
            v.pan = pan
            // The voices have been playing since start-up, so .interrupts swaps the new sound in directly.
            // (Stopping and restarting the player here used to block the game for several milliseconds per sound.)
            v.scheduleBuffer(list[Int.random(in: 0..<list.count)], at: nil, options: .interrupts, completionHandler: nil)
        }
    }

    private func gain(_ k: SoundKind) -> Float {
        switch k {
        case .clash: return 0.45
        case .thud, .bite: return 0.5
        case .arrow: return 0.35
        case .gun: return 0.4
        case .musket: return 0.6
        case .laser, .plasma: return 0.35
        case .rocket: return 0.5
        case .cannon: return 0.9
        case .explosion: return 1.0
        case .magic: return 0.4
        case .roar: return 0.8
        }
    }

    private func minGap(_ k: SoundKind) -> Double {
        switch k {
        case .clash, .thud: return 0.06
        case .gun, .laser: return 0.07
        case .roar: return 1.2
        case .explosion, .cannon: return 0.15
        default: return 0.1
        }
    }
}

// MARK: - Synthesis

private enum Synth {
    static let rate: Float = 44100
    static var seed: UInt32 = 12345
    static func noise() -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return Float(seed >> 8) / Float(1 << 24) * 2 - 1
    }
    static func n(_ seconds: Float) -> Int { Int(seconds * rate) }

    /// Test helper: 16-bit mono WAV.
    static func writeWAV(_ x: [Float], to url: URL) {
        var d = Data()
        func u32(_ v: UInt32) { var v = v.littleEndian; d.append(Data(bytes: &v, count: 4)) }
        func u16(_ v: UInt16) { var v = v.littleEndian; d.append(Data(bytes: &v, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + x.count * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(x.count * 2))
        for v in x { u16(UInt16(bitPattern: Int16(max(-1, min(1, v.isNaN ? 0 : v)) * 32767))) }
        try? d.write(to: url)
    }

    static func lowpass(_ x: inout [Float], _ cutoff: Float) {
        let a = 1 - expf(-2 * .pi * cutoff / rate)
        var y: Float = 0
        for i in 0..<x.count { y += a * (x[i] - y); x[i] = y }
    }
    static func highpass(_ x: inout [Float], _ cutoff: Float) {
        var lp = x
        lowpass(&lp, cutoff)
        for i in 0..<x.count { x[i] -= lp[i] }
    }
    static func normalize(_ x: inout [Float], _ peak: Float = 0.9) {
        let m = x.reduce(0) { max($0, abs($1)) }
        if m > 0 { for i in 0..<x.count { x[i] *= peak / m } }
    }
    /// Short room echo so things don't sound like they're in a box.
    static func echo(_ x: inout [Float], delay: Float, feedback: Float, tail: Float) {
        let d = n(delay)
        x += [Float](repeating: 0, count: n(tail))
        for i in d..<x.count { x[i] += x[i - d] * feedback }
    }

    static func makeBank() -> [SoundKind: [[Float]]] {
        var b: [SoundKind: [[Float]]] = [:]
        b[.clash] = (0..<5).map { clash(Float($0)) }
        b[.thud] = (0..<3).map { thud(Float($0)) }
        b[.bite] = (0..<3).map { bite(Float($0)) }
        b[.arrow] = (0..<3).map { arrow(Float($0)) }
        b[.gun] = (0..<3).map { gun(Float($0), heavy: false) }
        b[.musket] = (0..<3).map { gun(Float($0), heavy: true) }
        b[.laser] = (0..<3).map { laser(Float($0)) }
        b[.plasma] = (0..<2).map { plasma(Float($0)) }
        b[.rocket] = (0..<2).map { rocket(Float($0)) }
        b[.cannon] = (0..<2).map { boom(Float($0), length: 1.6, cutoff: 600) }
        b[.explosion] = (0..<3).map { boom(Float($0), length: 2.2, cutoff: 900) }
        b[.magic] = (0..<2).map { magic(Float($0)) }
        b[.roar] = (0..<3).map { roar(Float($0)) }
        return b
    }

    static func clash(_ v: Float) -> [Float] {
        let len = n(0.45)
        let base: Float = 1500 + v * 260
        let ratios: [Float] = [1, 2.76, 5.40, 8.93, 1.52]
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            var s: Float = 0
            for (k, r) in ratios.enumerated() {
                s += sinf(2 * .pi * base * r * t + Float(k)) * expf(-t * (9 + Float(k) * 7)) / Float(k + 1)
            }
            s += noise() * expf(-t * 120) * 0.8
            x[i] = s
        }
        highpass(&x, 300)
        echo(&x, delay: 0.031, feedback: 0.25, tail: 0.1)
        normalize(&x, 0.8)
        return x
    }

    static func thud(_ v: Float) -> [Float] {
        let len = n(0.25)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            x[i] = noise() * expf(-t * 35) + sinf(2 * .pi * (95 + v * 15) * t) * expf(-t * 18) * 0.8
        }
        lowpass(&x, 1400)
        normalize(&x, 0.8)
        return x
    }

    static func bite(_ v: Float) -> [Float] {
        let len = n(0.3)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            let env = t < 0.02 ? t / 0.02 : expf(-(t - 0.02) * 16)
            x[i] = (noise() * 0.7 + sinf(2 * .pi * (140 - t * 200 + v * 20) * t)) * env
        }
        lowpass(&x, 2200)
        normalize(&x, 0.75)
        return x
    }

    static func arrow(_ v: Float) -> [Float] {
        let len = n(0.35)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            // bowstring twang then a whoosh
            let twang = sinf(2 * .pi * (180 + v * 30) * t) * expf(-t * 25)
            let whoosh = noise() * sinf(.pi * t / 0.35) * 0.5
            x[i] = twang + whoosh
        }
        var w = x
        highpass(&w, 900)
        lowpass(&x, 400)
        for i in 0..<len { x[i] += w[i] * 0.8 }
        normalize(&x, 0.7)
        return x
    }

    static func gun(_ v: Float, heavy: Bool) -> [Float] {
        let len = n(heavy ? 0.7 : 0.35)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            let crack = noise() * expf(-t * (heavy ? 18 : 45))
            let thump = sinf(2 * .pi * (heavy ? 70 : 110) * t) * expf(-t * (heavy ? 9 : 22))
            x[i] = crack + thump * 0.9
        }
        lowpass(&x, heavy ? 2500 : 5000)
        echo(&x, delay: heavy ? 0.09 : 0.05, feedback: 0.3, tail: heavy ? 0.5 : 0.2)
        normalize(&x, 0.85)
        return x
    }

    static func laser(_ v: Float) -> [Float] {
        let len = n(0.22)
        var x = [Float](repeating: 0, count: len)
        var ph: Float = 0
        for i in 0..<len {
            let t = Float(i) / rate
            let f = 2400 * expf(-t * 14) + 250 + v * 80
            ph += 2 * .pi * f / rate
            x[i] = (sinf(ph) + 0.3 * sinf(ph * 2.01)) * expf(-t * 9)
        }
        normalize(&x, 0.55)
        return x
    }

    static func plasma(_ v: Float) -> [Float] {
        let len = n(0.5)
        var x = [Float](repeating: 0, count: len)
        var ph: Float = 0
        for i in 0..<len {
            let t = Float(i) / rate
            let f = 600 * expf(-t * 6) + 90 + v * 30
            ph += 2 * .pi * f / rate
            x[i] = (sinf(ph) * 0.8 + noise() * 0.35) * expf(-t * 6) * (1 + 0.5 * sinf(t * 140))
        }
        lowpass(&x, 3000)
        normalize(&x, 0.6)
        return x
    }

    static func rocket(_ v: Float) -> [Float] {
        let len = n(0.9)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            let env = min(1, t / 0.03) * expf(-t * 3)
            x[i] = noise() * env
        }
        lowpass(&x, 1800 + v * 300)
        normalize(&x, 0.7)
        return x
    }

    static func boom(_ v: Float, length: Float, cutoff: Float) -> [Float] {
        let len = n(length)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let t = Float(i) / rate
            let rumble = noise() * expf(-t * 2.6)
            let punch = sinf(2 * .pi * (48 + v * 6) * t * (1 - t * 0.3)) * expf(-t * 5)
            x[i] = rumble + punch * 1.4 + noise() * expf(-t * 40) * 0.6
        }
        lowpass(&x, cutoff)
        lowpass(&x, cutoff * 1.5)
        echo(&x, delay: 0.13, feedback: 0.25, tail: 0.4)
        normalize(&x, 0.95)
        return x
    }

    static func magic(_ v: Float) -> [Float] {
        let len = n(0.8)
        var x = [Float](repeating: 0, count: len)
        let notes: [Float] = [880, 1108.7, 1318.5, 1760].map { $0 * (1 + v * 0.06) }
        for i in 0..<len {
            let t = Float(i) / rate
            var s: Float = 0
            for (k, f) in notes.enumerated() {
                let start = Float(k) * 0.06
                if t > start { s += sinf(2 * .pi * f * (t - start)) * expf(-(t - start) * 5) }
            }
            x[i] = s
        }
        echo(&x, delay: 0.11, feedback: 0.4, tail: 0.4)
        normalize(&x, 0.5)
        return x
    }

    static func roar(_ v: Float) -> [Float] {
        let len = n(1.4)
        var x = [Float](repeating: 0, count: len)
        var ph: Float = 0
        for i in 0..<len {
            let t = Float(i) / rate
            let env = min(1, t / 0.15) * expf(-max(0, t - 0.5) * 3)
            let f = (95 + v * 18) * (1 - t * 0.25) * (1 + 0.04 * sinf(t * 37))
            ph += f / rate
            let saw = (ph - floorf(ph)) * 2 - 1
            x[i] = (saw * 0.8 + noise() * 0.5) * env
        }
        lowpass(&x, 700)
        lowpass(&x, 1200)
        normalize(&x, 0.9)
        return x
    }

    /// Hundreds of voices shouting at once.
    static func warCry() -> [Float] {
        let len = n(2.6)
        var x = [Float](repeating: 0, count: len)
        for voice in 0..<36 {
            let f0 = 120 + Float(voice % 12) * 14 + noise() * 10
            let start = abs(noise()) * 0.35
            let vib = 4 + abs(noise()) * 3
            var ph: Float = abs(noise())
            for i in 0..<len {
                let t = Float(i) / rate - start
                if t < 0 { continue }
                let env = min(1, t / 0.25) * (t > 1.4 ? expf(-(t - 1.4) * 2.5) : 1)
                let f = f0 * (1 + 0.12 * min(t, 0.4)) * (1 + 0.015 * sinf(t * vib * 2 * .pi))
                ph += f / rate
                x[i] += ((ph - floorf(ph)) * 2 - 1) * env
            }
        }
        // "aah" vowel: keep roughly the 400–1200 Hz band
        var lo = x
        lowpass(&lo, 1200)
        highpass(&lo, 300)
        x = lo
        for i in 0..<len { x[i] += noise() * 0.6 * min(1, Float(i) / Float(n(0.3))) * expf(-Float(i) / rate * 1.2) }
        echo(&x, delay: 0.17, feedback: 0.3, tail: 0.6)
        normalize(&x, 0.85)
        return x
    }

    /// Looping background din of a melee: murmur plus distant clangs.
    static func din() -> [Float] {
        let len = n(4)
        var murmur = (0..<len).map { _ in noise() }
        lowpass(&murmur, 500)
        lowpass(&murmur, 700)
        normalize(&murmur, 0.5)
        var x = murmur
        for _ in 0..<26 {
            let c = clash(abs(noise()) * 4)
            let at = Int(abs(noise()) * Float(len - 1))
            let g = 0.08 + abs(noise()) * 0.15
            for j in 0..<c.count { x[(at + j) % len] += c[j] * g }
        }
        // crossfade the ends so the loop is seamless
        let fade = n(0.05)
        for i in 0..<fade { let a = Float(i) / Float(fade); x[i] *= a; x[len - 1 - i] *= a }
        normalize(&x, 0.8)
        return x
    }

    /// A 20-second loop: war drums over a dark string pad (D minor).
    static func music() -> [Float] {
        let bpm: Float = 96
        let beat = 60 / bpm
        let beats = 32
        let len = n(beat * Float(beats))
        var pad = [Float](repeating: 0, count: len)
        let chords: [[Float]] = [[73.42, 110, 146.83, 174.61],     // Dm
                                 [58.27, 116.54, 146.83, 174.61],  // Bb
                                 [87.31, 130.81, 174.61, 220],     // F
                                 [65.41, 130.81, 164.81, 196]]     // C
        var phases = [Float](repeating: 0, count: 12)
        for i in 0..<len {
            let t = Float(i) / rate
            let bar = min(3, Int(t / (beat * 8)))
            let inBar = t - Float(bar) * beat * 8
            let env = min(1, inBar / 0.4) * min(1, (beat * 8 - inBar) / 0.3 + 0.2)
            var s: Float = 0
            for (k, f) in chords[bar].enumerated() {
                for d in 0..<3 {
                    let idx = k * 3 + d
                    if idx >= phases.count { continue }
                    phases[idx] += f * (1 + Float(d - 1) * 0.004) / rate
                    s += (phases[idx] - floorf(phases[idx])) * 2 - 1
                }
            }
            pad[i] = s * env * (0.85 + 0.15 * sinf(t * 1.3))
        }
        lowpass(&pad, 650)
        lowpass(&pad, 900)
        normalize(&pad, 0.32)

        var drums = [Float](repeating: 0, count: len)
        // taiko-like pattern per bar of 8 beats (in eighth notes)
        let pattern: [Float] = [1, 0, 0, 0.5, 1, 0, 0.6, 0, 1, 0, 0, 0.5, 1, 0.4, 0.7, 0.5]
        let eighth = beat / 2
        for step in 0..<(beats * 2) {
            let amp = pattern[step % pattern.count]
            if amp == 0 { continue }
            let start = n(Float(step) * eighth)
            let hitLen = n(0.6)
            for j in 0..<hitLen where start + j < len {
                let t = Float(j) / rate
                let f = 62 * (1 + 0.6 * expf(-t * 30))
                drums[start + j] += (sinf(2 * .pi * f * t) * expf(-t * 7) + noise() * expf(-t * 60) * 0.3) * amp
            }
        }
        lowpass(&drums, 1500)
        normalize(&drums, 0.5)
        var x = [Float](repeating: 0, count: len)
        for i in 0..<len { x[i] = pad[i] + drums[i] }
        normalize(&x, 0.7)
        return x
    }
}
