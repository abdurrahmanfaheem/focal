import AppKit

/// Gentle alert sounds. Most are synthesised here (soft attacks, long natural decays)
/// so they read as a calm nudge rather than an alarm; a few are the softest built-in macOS sounds.
enum TimerSound: String, CaseIterable, Codable, Identifiable {
    case glass, bamboo, harp, kalimba, windChimes, gentleRise, breath, droplets
    case purr, tink, bottle, blow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: return "Glass"
        case .bamboo: return "Bamboo"
        case .harp: return "Harp"
        case .kalimba: return "Kalimba"
        case .windChimes: return "Wind Chimes"
        case .gentleRise: return "Gentle Rise"
        case .breath: return "Breath"
        case .droplets: return "Droplets"
        case .purr: return "Purr"
        case .tink: return "Tink"
        case .bottle: return "Bottle"
        case .blow: return "Blow"
        }
    }

    private var systemName: String? {
        switch self {
        case .glass: return "Glass"
        case .purr: return "Purr"
        case .tink: return "Tink"
        case .bottle: return "Bottle"
        case .blow: return "Blow"
        default: return nil
        }
    }

    var isSystem: Bool { systemName != nil }
    static var synthesised: [TimerSound] { allCases.filter { !$0.isSystem } }
    static var system: [TimerSound] { allCases.filter { $0.isSystem } }

    /// Roughly how long one play lasts, used to space out repeats.
    var length: TimeInterval {
        switch self {
        case .breath: return 3.2
        case .windChimes, .harp: return 3.0
        case .gentleRise: return 2.4
        case .bamboo: return 1.6
        case .kalimba, .droplets: return 1.8
        default: return 1.4
        }
    }

    func makeSound() -> NSSound? {
        if let systemName { return NSSound(named: NSSound.Name(systemName))?.copy() as? NSSound }
        guard let data = Synth.data(for: self) else { return nil }
        return NSSound(data: data)
    }
}

// MARK: - Playback

enum SoundPlayer {
    private static var preview: NSSound?

    /// Plays a sound once and returns it so the caller can stop it.
    @discardableResult
    static func play(_ sound: TimerSound) -> NSSound? {
        let s = sound.makeSound()
        // The slider's middle (0.5) is the standard level. Our own sounds are rendered with 2×
        // headroom so the top half can go louder; macOS's built-in sounds already play at full
        // level in the middle, so they can only get quieter.
        let v = Float(TimerStore.shared.volume)
        s?.volume = sound.isSystem ? min(1, v * 2) : v
        s?.play()
        return s
    }

    /// Quick audition from the picker — stops any preview that's still ringing.
    static func audition(_ sound: TimerSound) {
        preview?.stop()
        preview = play(sound)
    }
}

// MARK: - Synthesis

private enum Synth {
    private static let rate = 44_100.0
    private static var cache: [TimerSound: Data] = [:]

    /// One struck or sung tone: a fundamental plus partials, each with its own envelope.
    struct Tone {
        var at: Double                      // start time (s)
        var freq: Double
        var amp: Double = 1
        var partials: [(ratio: Double, amp: Double, decay: Double)] = [(1, 1, 1)]
        var attack: Double = 0.01
        var decay: Double = 1.0             // e-folding time (s)
        var glide: Double = 0               // pitch starts this much higher and settles (droplets)
        var knock: Double = 0               // soft, muffled wooden "tock" at the start (bamboo)
    }

    static func data(for sound: TimerSound) -> Data? {
        if let d = cache[sound] { return d }
        let d: Data
        switch sound {
        case .bamboo:
            // Hollow wooden tubes knocked softly, falling down a pentatonic scale.
            let wood: [(Double, Double, Double)] = [(1, 1, 1), (2.0, 0.18, 0.45), (3.9, 0.05, 0.15)]
            let notes: [(Double, Double, Double)] = [(0, 587.3, 1), (0.15, 493.9, 0.85), (0.3, 392.0, 0.8), (0.62, 440.0, 0.45)]
            d = render(duration: 1.8, peak: 0.4, tones: notes.map { t, f, a in
                Tone(at: t, freq: f, amp: a, partials: wood, attack: 0.004, decay: 0.32, knock: 0.35)
            })
        case .harp:
            // A slow, warm rolled chord — round harmonics, nothing bright.
            let string: [(Double, Double, Double)] = [(1, 1, 1), (2, 0.45, 0.7), (3, 0.18, 0.5), (4, 0.08, 0.35)]
            let notes: [(Double, Double)] = [(261.63, 1), (392.0, 0.85), (523.25, 0.75), (587.33, 0.6), (659.25, 0.55)]
            d = render(duration: 3.2, peak: 0.38, tones: notes.enumerated().map { i, n in
                Tone(at: Double(i) * 0.12, freq: n.0, amp: n.1, partials: string, attack: 0.008, decay: 1.1)
            })
        case .kalimba:
            let tine: [(Double, Double, Double)] = [(1, 1, 1), (5.4, 0.08, 0.1), (2.0, 0.08, 0.5)]
            d = render(duration: 2.2, peak: 0.4, tones: [
                Tone(at: 0, freq: 523.25, partials: tine, attack: 0.003, decay: 0.55),
                Tone(at: 0.17, freq: 659.25, amp: 0.85, partials: tine, attack: 0.003, decay: 0.55),
                Tone(at: 0.34, freq: 783.99, amp: 0.75, partials: tine, attack: 0.003, decay: 0.7),
            ])
        case .windChimes:
            let notes: [(Double, Double, Double)] = [(0, 523.25, 0.9), (0.24, 659.25, 0.6), (0.47, 783.99, 0.75),
                                                     (0.72, 587.33, 0.5), (1.0, 880.0, 0.5), (1.3, 659.25, 0.35)]
            d = render(duration: 3.4, peak: 0.32, tones: notes.map { t, f, a in
                Tone(at: t, freq: f, amp: a, partials: [(1, 1, 1), (2.0, 0.08, 0.5)], attack: 0.006, decay: 1.1)
            })
        case .gentleRise:
            d = render(duration: 2.6, peak: 0.36, tones: [523.25, 659.25, 783.99].enumerated().map { i, f in
                Tone(at: Double(i) * 0.28, freq: f, partials: [(1, 1, 1), (2, 0.15, 0.6)], attack: 0.03, decay: 0.9)
            })
        case .breath:
            // A soft major chord that swells in and fades out, like a slow exhale.
            d = render(duration: 3.4, peak: 0.3, release: 1.4, tones: [261.63, 329.63, 392.0, 523.25].map { f in
                Tone(at: 0, freq: f, amp: f > 500 ? 0.5 : 1, partials: [(1, 1, 1), (1.003, 0.5, 1), (2, 0.1, 1)],
                     attack: 1.0, decay: 6.0)
            })
        case .droplets:
            d = render(duration: 2.0, peak: 0.36, tones: [
                Tone(at: 0, freq: 880, partials: [(1, 1, 1)], attack: 0.002, decay: 0.22, glide: 0.6),
                Tone(at: 0.24, freq: 1174.7, amp: 0.7, partials: [(1, 1, 1)], attack: 0.002, decay: 0.2, glide: 0.6),
                Tone(at: 0.62, freq: 987.8, amp: 0.5, partials: [(1, 1, 1)], attack: 0.002, decay: 0.25, glide: 0.6),
            ])
        default:
            return nil
        }
        cache[sound] = d
        return d
    }

    private static func render(duration: Double, peak: Double, release: Double = 0.25, tones: [Tone]) -> Data {
        let count = Int(duration * rate)
        var samples = [Double](repeating: 0, count: count)
        for tone in tones {
            let start = Int(tone.at * rate)
            guard start < count else { continue }
            for i in start..<count {
                let t = Double(i - start) / rate
                let attack = t < tone.attack ? sin(.pi / 2 * t / tone.attack) : 1
                // Phase with an optional downward glide that settles in ~30 ms (a water drop "plip").
                let glideTerm = tone.glide > 0 ? tone.glide * 0.03 * (1 - exp(-t / 0.03)) : 0
                var v = 0.0
                for p in tone.partials {
                    let env = exp(-t / (tone.decay * p.decay))
                    v += p.amp * env * sin(2 * .pi * tone.freq * p.ratio * (t + glideTerm))
                }
                samples[i] += tone.amp * attack * v
            }
            if tone.knock > 0 {
                // A few ms of heavily low-passed noise: the soft body thump of wood being tapped.
                var rng = SplitMix(seed: UInt64(tone.freq * 1000 + tone.at * 7919))
                var lp = 0.0
                let end = min(count, start + Int(0.04 * rate))
                for i in start..<end {
                    let t = Double(i - start) / rate
                    lp += 0.08 * (rng.nextSigned() - lp)
                    samples[i] += tone.amp * tone.knock * lp * exp(-t / 0.008)
                }
            }
        }
        // Fade the tail so nothing clicks, then normalise to a quiet peak.
        let fade = Int(min(release, duration / 2) * rate)
        for k in 0..<fade {
            let i = count - fade + k
            let x = Double(k) / Double(fade)
            samples[i] *= 0.5 * (1 + cos(.pi * x))
        }
        let maxAbs = samples.lazy.map(abs).max() ?? 1
        let gain = maxAbs > 0 ? peak / maxAbs : 0
        // Stored at twice the standard level; the volume slider scales it back down (0.5 = standard).
        return wav(samples.map { $0 * gain * 2 })
    }

    /// Small deterministic noise source so each sound renders identically every time.
    private struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
        mutating func nextSigned() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    private static func wav(_ samples: [Double]) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s)) * Double(Int16.max)).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}
