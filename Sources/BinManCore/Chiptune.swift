import Foundation

/// Every sound Bin Man makes, synthesized here from square, triangle and noise voices with short
/// envelopes, like an old games console. No samples, nothing downloaded. Rendered to mono floats;
/// the app plays them, `--render-sound` writes them to WAV files.
public enum SoundEffect: String, CaseIterable, Sendable {
    /// Ticking something onto the kerb.
    case snip
    /// Taking something back in: softer.
    case unsnip
    /// A bin lid lifting.
    case lid
    /// Head office answering on the radio.
    case radio
    /// The lorry: engine, reversing beeps, hydraulic hiss.
    case lorry
    /// A collection done.
    case jingle
    /// A milestone or a new trophy.
    case fanfare
    /// Nodding off. Quiet.
    case snore
    /// Poked.
    case oi
    /// A seagull (the easter egg).
    case squawk
    /// A rummage find held up.
    case find
    /// Bin Run: a hop.
    case hop
    /// Bin Run: feet back on the ground. Barely there.
    case land
    /// Bin Run: a floating bag grabbed.
    case grab
    /// Bin Run: ran into something.
    case bump
    /// Bin Run: the lorry going past at a milestone.
    case honk
    /// Bin Run: a new best.
    case best

    /// How loud it may get, before the user's volume. Nothing is ever near full scale.
    public var peak: Float {
        switch self {
        case .snip: 0.30
        case .unsnip: 0.18
        case .lid: 0.22
        case .radio: 0.24
        case .lorry: 0.26
        case .jingle: 0.30
        case .fanfare: 0.32
        case .snore: 0.10
        case .oi: 0.26
        case .squawk: 0.20
        case .find: 0.24
        case .hop: 0.16
        case .land: 0.11
        case .grab: 0.20
        case .bump: 0.26
        case .honk: 0.20
        case .best: 0.28
        }
    }
}

public enum Chiptune {
    public static let sampleRate: Double = 44_100

    /// The finished sound: rendered, softened, faded at both ends, and scaled to the effect's peak.
    public static func render(_ effect: SoundEffect) -> [Float] {
        var s = Synth()
        switch effect {
        case .snip:
            s.noise(at: 0, length: 0.018, gain: 0.7, decay: 90)
            s.square(at: 0, length: 0.03, from: 2100, to: 1500, gain: 0.5, duty: 0.25, decay: 60)
            s.noise(at: 0.055, length: 0.016, gain: 0.6, decay: 100)
            s.square(at: 0.055, length: 0.035, from: 2600, to: 1900, gain: 0.45, duty: 0.25, decay: 55)
        case .unsnip:
            s.square(at: 0, length: 0.05, from: 1300, to: 900, gain: 0.5, duty: 0.5, decay: 45)
            s.noise(at: 0, length: 0.012, gain: 0.3, decay: 120)
        case .lid:
            // A creak (a slow pitch rise, wobbling) and a soft thud as the lid flops back.
            s.square(at: 0, length: 0.32, from: 170, to: 300, gain: 0.35, duty: 0.18, decay: 2, wobble: (31, 0.8))
            s.triangle(at: 0.33, length: 0.09, from: 120, to: 60, gain: 0.9, decay: 30)
            s.noise(at: 0.33, length: 0.05, gain: 0.25, decay: 60, lowpass: 0.08)
        case .radio:
            // A crackle, then two notes up: "bip-bip".
            s.noise(at: 0, length: 0.06, gain: 0.25, decay: 30, lowpass: 0.3)
            s.square(at: 0.06, length: 0.07, from: 1320, to: 1320, gain: 0.5, duty: 0.5, decay: 8)
            s.square(at: 0.16, length: 0.10, from: 1760, to: 1760, gain: 0.5, duty: 0.5, decay: 8)
        case .lorry:
            // Engine rumble throughout, three reversing beeps, then the hydraulics.
            s.triangle(at: 0, length: 3.3, from: 52, to: 58, gain: 0.8, attack: 0.35, release: 0.6, wobble: (9, 0.15))
            s.noise(at: 0, length: 3.3, gain: 0.35, attack: 0.4, release: 0.6, lowpass: 0.02)
            for i in 0..<3 {
                s.square(at: 0.7 + Double(i) * 0.36, length: 0.18, from: 1040, to: 1040, gain: 0.22, duty: 0.5, attack: 0.008, release: 0.02)
            }
            s.noise(at: 2.0, length: 0.75, gain: 0.5, attack: 0.25, release: 0.35, lowpass: 0.35)
        case .jingle:
            let notes: [(Double, Double)] = [(523.25, 0.09), (659.25, 0.09), (783.99, 0.09), (1046.5, 0.28)]
            var t = 0.0
            for (f, len) in notes {
                s.square(at: t, length: len, from: f, to: f, gain: 0.32, duty: 0.25, decay: 6)
                s.triangle(at: t, length: len, from: f / 2, to: f / 2, gain: 0.6, decay: 5)
                t += len
            }
        case .fanfare:
            let notes: [(Double, Double, Double)] = [(392, 0, 0.09), (392, 0.11, 0.09), (392, 0.22, 0.09), (523.25, 0.33, 0.5)]
            for (f, at, len) in notes {
                s.square(at: at, length: len, from: f, to: f, gain: 0.3, duty: 0.25, decay: len > 0.2 ? 2.5 : 8, wobble: len > 0.2 ? (6, 0.004) : nil)
                s.triangle(at: at, length: len, from: f / 2, to: f / 2, gain: 0.55, decay: 3)
            }
            s.square(at: 0.33, length: 0.5, from: 659.25, to: 659.25, gain: 0.18, duty: 0.5, decay: 2.5)
            s.square(at: 0.33, length: 0.5, from: 783.99, to: 783.99, gain: 0.14, duty: 0.5, decay: 2.5)
        case .snore:
            // Breathe in (a soft rising whoosh), breathe out (a low, falling buzz).
            s.noise(at: 0, length: 0.8, gain: 0.6, attack: 0.5, release: 0.3, lowpass: 0.03)
            s.triangle(at: 0.85, length: 0.6, from: 90, to: 70, gain: 0.7, attack: 0.08, release: 0.4, wobble: (24, 0.06))
        case .oi:
            s.square(at: 0, length: 0.16, from: 720, to: 430, gain: 0.5, duty: 0.35, attack: 0.006, release: 0.05)
            s.triangle(at: 0, length: 0.16, from: 360, to: 215, gain: 0.5, attack: 0.006, release: 0.05)
        case .squawk:
            s.square(at: 0, length: 0.13, from: 1150, to: 820, gain: 0.45, duty: 0.3, attack: 0.01, release: 0.04, wobble: (40, 0.04))
            s.square(at: 0.17, length: 0.2, from: 1050, to: 700, gain: 0.45, duty: 0.3, attack: 0.01, release: 0.08, wobble: (40, 0.05))
        case .find:
            // "Ooh, what's this?": a little rising arpeggio with a twinkle.
            for (i, f) in [659.25, 830.61, 987.77, 1318.5].enumerated() {
                s.triangle(at: Double(i) * 0.06, length: 0.16, from: f, to: f, gain: 0.7, decay: 12)
            }
            s.square(at: 0.26, length: 0.12, from: 2637, to: 2637, gain: 0.12, duty: 0.5, decay: 25)
        case .hop:
            // A quick upward blip.
            s.square(at: 0, length: 0.07, from: 380, to: 760, gain: 0.5, duty: 0.25, attack: 0.002, release: 0.02)
        case .land:
            // A soft tick, like a claw on a paving slab.
            s.noise(at: 0, length: 0.04, gain: 0.5, decay: 90, lowpass: 0.25)
            s.triangle(at: 0, length: 0.05, from: 180, to: 120, gain: 0.5, decay: 60)
        case .grab:
            // Two bright notes: got it.
            s.square(at: 0, length: 0.05, from: 988, to: 988, gain: 0.4, duty: 0.25, decay: 20)
            s.square(at: 0.05, length: 0.09, from: 1319, to: 1319, gain: 0.4, duty: 0.25, decay: 14)
        case .bump:
            // A thud and a sad slide down.
            s.noise(at: 0, length: 0.08, gain: 0.7, decay: 35, lowpass: 0.12)
            s.triangle(at: 0, length: 0.1, from: 140, to: 70, gain: 0.8, decay: 18)
            s.square(at: 0.08, length: 0.32, from: 520, to: 180, gain: 0.3, duty: 0.5, attack: 0.01, release: 0.08)
        case .honk:
            // The lorry's two-tone horn, short and polite.
            for (at, len) in [(0.0, 0.14), (0.2, 0.22)] {
                s.square(at: at, length: len, from: 311, to: 311, gain: 0.35, duty: 0.4, attack: 0.01, release: 0.04)
                s.square(at: at, length: len, from: 392, to: 392, gain: 0.3, duty: 0.4, attack: 0.01, release: 0.04)
            }
        case .best:
            // A little climb and a held note.
            let notes: [(Double, Double, Double)] = [(523.25, 0, 0.08), (659.25, 0.09, 0.08), (783.99, 0.18, 0.08), (1046.5, 0.27, 0.36)]
            for (f, at, len) in notes {
                s.square(at: at, length: len, from: f, to: f, gain: 0.3, duty: 0.25, decay: len > 0.2 ? 3 : 9)
                s.triangle(at: at, length: len, from: f / 2, to: f / 2, gain: 0.5, decay: 4)
            }
        }
        return s.finish(peak: effect.peak)
    }

    /// 16-bit PCM mono WAV.
    public static func wav(_ samples: [Float], sampleRate: Double = Chiptune.sampleRate) -> Data {
        var data = Data()
        func u32(_ v: UInt32) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 4)) }
        func u16(_ v: UInt16) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 2)) }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * 32_767)
            u16(UInt16(bitPattern: v))
        }
        return data
    }

    public struct Stats: Sendable {
        public let duration: Double
        public let peak: Float
        public var peakDBFS: Double { peak > 0 ? 20 * log10(Double(peak)) : -.infinity }
        /// Loudest change between neighbouring samples: big jumps are clicks.
        public let maxStep: Float
        public let firstSample: Float
        public let lastSample: Float
    }

    public static func stats(_ samples: [Float], sampleRate: Double = Chiptune.sampleRate) -> Stats {
        var peak: Float = 0, step: Float = 0
        for i in samples.indices {
            peak = max(peak, abs(samples[i]))
            if i > 0 { step = max(step, abs(samples[i] - samples[i - 1])) }
        }
        return Stats(duration: Double(samples.count) / sampleRate, peak: peak, maxStep: step,
                     firstSample: samples.first ?? 0, lastSample: samples.last ?? 0)
    }
}

/// A tiny mixing desk: voices are added into one buffer.
struct Synth {
    let rate = Chiptune.sampleRate
    var buffer: [Float] = []
    /// Noise from a 15-bit linear-feedback shift register, like the old consoles.
    private var lfsr: UInt16 = 0x7FFF

    private mutating func ensure(_ count: Int) {
        if buffer.count < count { buffer += [Float](repeating: 0, count: count - buffer.count) }
    }

    /// Envelope: linear attack, then either exponential decay or a sustain with a linear release.
    private func envelope(_ t: Double, length: Double, attack: Double, release: Double, decay: Double?) -> Double {
        let a = attack > 0 ? min(1, t / attack) : 1
        let r = release > 0 ? min(1, max(0, (length - t) / release)) : 1
        let d = decay.map { exp(-$0 * t) } ?? 1
        return a * r * d
    }

    mutating func square(at start: Double, length: Double, from f0: Double, to f1: Double, gain: Double, duty: Double,
                         attack: Double = 0.003, release: Double = 0.012, decay: Double? = nil, wobble: (Double, Double)? = nil) {
        tone(at: start, length: length, from: f0, to: f1, gain: gain, attack: attack, release: release, decay: decay, wobble: wobble) { phase in
            phase < duty ? 1 : -1
        }
    }

    mutating func triangle(at start: Double, length: Double, from f0: Double, to f1: Double, gain: Double,
                           attack: Double = 0.003, release: Double = 0.012, decay: Double? = nil, wobble: (Double, Double)? = nil) {
        tone(at: start, length: length, from: f0, to: f1, gain: gain, attack: attack, release: release, decay: decay, wobble: wobble) { phase in
            phase < 0.5 ? 4 * phase - 1 : 3 - 4 * phase
        }
    }

    /// `wobble`: (rate in Hz, depth as a fraction of the pitch).
    private mutating func tone(at start: Double, length: Double, from f0: Double, to f1: Double, gain: Double,
                               attack: Double, release: Double, decay: Double?, wobble: (Double, Double)?,
                               wave: (Double) -> Double) {
        let first = Int(start * rate), count = Int(length * rate)
        ensure(first + count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / rate
            var f = f0 + (f1 - f0) * (t / length)
            if let (wr, depth) = wobble { f *= 1 + depth * sin(2 * .pi * wr * t) }
            phase = (phase + f / rate).truncatingRemainder(dividingBy: 1)
            let e = envelope(t, length: length, attack: attack, release: release, decay: decay)
            buffer[first + i] += Float(wave(phase) * gain * e)
        }
    }

    /// `lowpass`: 0…1, smaller is duller (one-pole filter coefficient).
    mutating func noise(at start: Double, length: Double, gain: Double, attack: Double = 0.002, release: Double = 0.01,
                        decay: Double? = nil, lowpass: Double = 1) {
        let first = Int(start * rate), count = Int(length * rate)
        ensure(first + count)
        var smooth = 0.0
        for i in 0..<count {
            let bit = (lfsr ^ (lfsr >> 1)) & 1
            lfsr = (lfsr >> 1) | (bit << 14)
            let raw = (lfsr & 1) == 1 ? 1.0 : -1.0
            smooth += (raw - smooth) * lowpass
            let t = Double(i) / rate
            let e = envelope(t, length: length, attack: attack, release: release, decay: decay)
            // A duller noise is quieter; make up some of it so `gain` stays meaningful.
            let makeUp = lowpass < 1 ? min(4, 1 / sqrt(lowpass)) : 1
            buffer[first + i] += Float(smooth * gain * e * makeUp)
        }
    }

    /// Softens the edges (a gentle low-pass takes the fizz off the squares), adds a few
    /// milliseconds of silence and fades at both ends so nothing clicks, and scales to `peak`.
    func finish(peak: Float) -> [Float] {
        var out = buffer
        var y: Float = 0
        for i in out.indices { y += (out[i] - y) * 0.45; out[i] = y }
        let pad = Int(0.004 * rate)
        out = [Float](repeating: 0, count: pad) + out + [Float](repeating: 0, count: pad * 3)
        let fade = Int(0.003 * rate)
        for i in 0..<min(fade, out.count) {
            let g = Float(i) / Float(fade)
            out[i] *= g
            out[out.count - 1 - i] *= g
        }
        let loudest = out.reduce(Float(0)) { max($0, abs($1)) }
        guard loudest > 0 else { return out }
        let scale = peak / loudest
        return out.map { $0 * scale }
    }
}
