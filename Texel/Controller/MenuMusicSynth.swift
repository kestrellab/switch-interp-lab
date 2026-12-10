import Foundation

/// The built-in menu music. Every track is made by the app itself, as the menu chord always was: nothing is recorded
/// or downloaded. Glass is the original chord, played live; the others are written out once, when chosen, as a loop
/// of whole bars whose note tails wrap around to the start, so the loop has no seam.
enum MenuTrack: String, CaseIterable, Identifiable {
    case glass, deep, warm, arcade, lofi, ambient, synthwave

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Glass"
        case .deep: "Deep"
        case .warm: "Warm"
        case .arcade: "Arcade"
        case .lofi: "Lo-fi"
        case .ambient: "Ambient"
        case .synthwave: "Synthwave"
        }
    }

    var summary: String {
        switch self {
        case .glass: "A bright open chord that slowly breathes."
        case .deep: "A low, dark drone with a slow tide underneath."
        case .warm: "Soft electric piano chords, unhurried."
        case .arcade: "Chiptune arpeggios and a square-wave tune."
        case .lofi: "Dusty piano chords, lazy drums and vinyl crackle."
        case .ambient: "Starlit bells drifting over a quiet pad."
        case .synthwave: "Neon pads, a pulsing bass and gated drums."
        }
    }

    var symbol: String {
        switch self {
        case .glass: "sparkles"
        case .deep: "water.waves"
        case .warm: "flame"
        case .arcade: "gamecontroller"
        case .lofi: "cup.and.saucer"
        case .ambient: "moon.stars"
        case .synthwave: "sun.horizon"
        }
    }
}

/// Writes the built-in loops. Mono, 44.1 kHz, at most `maxFrames` long, normalised to the same loudness.
enum MenuMusicSynth {
    static let sampleRate = 44_100.0
    /// Every loop buffer is allocated this long, so a render cycle that reads a just-replaced buffer stays in bounds.
    static let maxFrames = Int(sampleRate * 32)

    /// The loop for a track, or nil for Glass (played live). Slow: call off the main thread.
    static func render(_ track: MenuTrack) -> [Float]? {
        var loop: Loop
        switch track {
        case .glass: return nil
        case .deep: loop = deep()
        case .warm: loop = warm()
        case .arcade: loop = arcade()
        case .lofi: loop = lofi()
        case .ambient: loop = ambient()
        case .synthwave: loop = synthwave()
        }
        loop.normalise()
        return loop.samples.map { Float($0) }
    }

    // MARK: Building blocks

    /// A loop being written. Notes are added at a time and wrap past the end back to the start.
    struct Loop {
        let length: Double
        var samples: [Double]

        init(seconds: Double) {
            length = seconds
            samples = [Double](repeating: 0, count: min(Int((seconds * MenuMusicSynth.sampleRate).rounded()), MenuMusicSynth.maxFrames))
        }

        var count: Int { samples.count }

        /// Adds `duration` seconds of `voice(t)` (t from the note's start) starting at `start`, wrapping round.
        mutating func add(at start: Double, duration: Double, gain: Double = 1, _ voice: (Double) -> Double) {
            let n = count
            guard n > 0 else { return }
            let first = Int((start * MenuMusicSynth.sampleRate).rounded())
            let frames = Int(duration * MenuMusicSynth.sampleRate)
            for i in 0..<frames {
                let t = Double(i) / MenuMusicSynth.sampleRate
                let index = ((first + i) % n + n) % n
                samples[index] += voice(t) * gain
            }
        }

        /// A one-pole low-pass over the loop. It runs over the end first so the start continues from it.
        mutating func lowPass(_ cutoff: Double) {
            let k = 1 - exp(-2 * Double.pi * cutoff / MenuMusicSynth.sampleRate)
            var state = 0.0
            let n = count
            let warm = min(n, 4410)
            for i in (n - warm)..<n { state += (samples[i] - state) * k }
            for i in 0..<n {
                state += (samples[i] - state) * k
                samples[i] = state
            }
        }

        /// A feedback echo that wraps round the loop (three passes let the repeats settle).
        mutating func echo(delay: Double, feedback: Double, mix: Double) {
            let n = count
            let d = Int(delay * MenuMusicSynth.sampleRate)
            guard n > d, d > 0 else { return }
            let dry = samples
            var wet = [Double](repeating: 0, count: n)
            for _ in 0..<3 {
                for i in 0..<n {
                    let back = (i - d + n) % n
                    wet[i] = (dry[back] + wet[back]) * feedback
                }
            }
            for i in 0..<n { samples[i] = dry[i] + wet[i] * mix }
        }

        /// Scales to a steady loudness without letting peaks clip.
        mutating func normalise() {
            var peak = 0.0
            var power = 0.0
            for value in samples {
                peak = max(peak, abs(value))
                power += value * value
            }
            guard peak > 0, !samples.isEmpty else { return }
            let rms = (power / Double(samples.count)).squareRoot()
            let scale = min(0.045 / max(rms, 1e-9), 0.4 / peak)
            for i in samples.indices { samples[i] *= scale }
        }
    }

    /// A repeatable noise source.
    struct Noise {
        var state: UInt32
        mutating func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / Double(1 << 23) - 1
        }
    }

    static func hz(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }
    static func frac(_ x: Double) -> Double { x - x.rounded(.down) }
    static func sine(_ f: Double, _ t: Double) -> Double { sin(2 * Double.pi * f * t) }
    static func square(_ f: Double, _ t: Double, duty: Double = 0.5) -> Double { frac(f * t) < duty ? 1 : -1 }
    static func triangle(_ f: Double, _ t: Double) -> Double { 4 * abs(frac(f * t) - 0.5) - 1 }
    static func saw(_ f: Double, _ t: Double) -> Double { 2 * frac(f * t) - 1 }

    /// A note envelope: a short rise, an exponential fall, and a fade after `hold` seconds.
    static func envelope(_ t: Double, attack: Double = 0.005, decay: Double = 0, hold: Double, release: Double = 0.08) -> Double {
        let rise = attack > 0 ? min(1, t / attack) : 1
        let fall = decay > 0 ? exp(-t * decay) : 1
        let fade = t <= hold ? 1 : max(0, 1 - (t - hold) / release)
        return rise * fall * fade
    }

    /// Rounds a frequency to a whole number of cycles over the loop, so a held tone meets itself at the seam.
    static func looped(_ f: Double, over seconds: Double) -> Double { (f * seconds).rounded() / seconds }

    // MARK: Drums

    static func addKick(_ loop: inout Loop, at time: Double, gain: Double = 1) {
        loop.add(at: time, duration: 0.35, gain: gain) { t in
            // The pitch drops from 120 Hz to 45 Hz; the phase is its integral.
            let phase = 45 * t + (75 / 18) * (1 - exp(-18 * t))
            return sin(2 * Double.pi * phase) * exp(-t * 9)
        }
    }

    static func addSnare(_ loop: inout Loop, at time: Double, noise: inout Noise, gain: Double = 1, decay: Double = 18, tone: Double = 190) {
        var n = noise
        loop.add(at: time, duration: 0.3, gain: gain) { t in
            let hiss = n.next() * exp(-t * decay)
            return hiss * 0.8 + sine(tone, t) * exp(-t * 30) * 0.5
        }
        noise = n
    }

    static func addHat(_ loop: inout Loop, at time: Double, noise: inout Noise, gain: Double = 1, decay: Double = 60) {
        var n = noise
        var last = 0.0
        loop.add(at: time, duration: 0.08, gain: gain) { t in
            let x = n.next()
            // A difference of neighbouring noise samples: the bright part only.
            let bright = x - last
            last = x
            return bright * exp(-t * decay) * 0.5
        }
        noise = n
    }

    // MARK: Tracks

    /// Low D minor drone, held tones whose swells repeat a whole number of times per loop, and a slow tide of filtered noise.
    static func deep() -> Loop {
        let seconds = 32.0
        var loop = Loop(seconds: seconds)
        let voices: [(midi: Int, gain: Double, swells: Double)] = [
            (38, 1.0, 1), (45, 0.7, 2), (50, 0.55, 3), (53, 0.35, 4), (57, 0.25, 5), (62, 0.12, 7),
        ]
        for voice in voices {
            let f = looped(hz(voice.midi), over: seconds)
            let beat = looped(hz(voice.midi) + 0.25, over: seconds)
            loop.add(at: 0, duration: seconds, gain: voice.gain) { t in
                let swell = 0.55 - 0.45 * cos(2 * Double.pi * voice.swells * t / seconds)
                return (sine(f, t) + 0.5 * sine(beat, t)) * swell
            }
        }
        // The tide: low-passed noise that rises and falls every eight seconds, silent at the seam.
        var noise = Noise(state: 7)
        var smooth = 0.0
        loop.add(at: 0, duration: seconds, gain: 0.9) { t in
            smooth += (noise.next() - smooth) * 0.01
            let tide = 0.5 - 0.5 * cos(2 * Double.pi * t / 8)
            return smooth * tide
        }
        return loop
    }

    /// Electric piano: a sine with a bell-like second harmonic and a gentle tremolo.
    static func epiano(_ f: Double, _ t: Double, decay: Double) -> Double {
        let body = sine(f, t) * exp(-t * decay)
        let tine = 0.25 * sine(2 * f, t) * exp(-t * decay * 2.5)
        let tremolo = 1 + 0.08 * sin(2 * Double.pi * 4.5 * t)
        return (body + tine) * tremolo
    }

    /// Fmaj7, Em7, Dm7, Cmaj7 at 72 bpm, two bars each, with a soft bass.
    static func warm() -> Loop {
        let beat = 60.0 / 72
        let bar = beat * 4
        var loop = Loop(seconds: bar * 8)
        let chords: [[Int]] = [[53, 57, 60, 64], [52, 55, 59, 62], [50, 53, 57, 60], [48, 52, 55, 59]]
        for (index, chord) in chords.enumerated() {
            let start = Double(index) * bar * 2
            // On one, held; a lighter push on the "and" of three; the same in the second bar.
            let hits: [(time: Double, length: Double, gain: Double)] = [
                (0, beat * 2.5, 1), (beat * 2.5, beat * 1.5, 0.55), (bar, beat * 2.5, 0.85), (bar + beat * 2.5, beat * 1.5, 0.5),
            ]
            for hit in hits {
                for (voice, midi) in chord.enumerated() {
                    let f = hz(midi)
                    // A slight strum, low note first.
                    let at = start + hit.time + Double(voice) * 0.012
                    loop.add(at: at, duration: hit.length + 0.4, gain: hit.gain * 0.5) { t in
                        epiano(f, t, decay: 1.1) * envelope(t, attack: 0.004, hold: hit.length, release: 0.4)
                    }
                }
            }
            let bass = hz(chord[0] - 12)
            for half in 0..<2 {
                loop.add(at: start + Double(half) * bar, duration: bar, gain: 0.6) { t in
                    sine(bass, t) * envelope(t, attack: 0.01, decay: 0.7, hold: bar - 0.2, release: 0.2)
                }
            }
        }
        loop.lowPass(5000)
        return loop
    }

    /// A minor chiptune at 150 bpm: square-wave arpeggios, a square lead, a triangle bass and noise drums.
    static func arcade() -> Loop {
        let beat = 60.0 / 150
        let bar = beat * 4
        let eighth = beat / 2
        let sixteenth = beat / 4
        var loop = Loop(seconds: bar * 16)
        // Am, F, C, G, two bars each, twice.
        let chords: [[Int]] = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
        // The tune: two bars of eighths per chord (0 is a rest, -1 holds the note before).
        let tune: [[Int]] = [
            [69, -1, 72, -1, 76, -1, 74, 72, 71, -1, 69, -1, -1, -1, 64, -1],
            [65, -1, 69, -1, 72, -1, 69, 72, 74, -1, 72, -1, -1, -1, 0, 0],
            [67, -1, 72, -1, 76, -1, 79, -1, 77, 76, 74, -1, 72, -1, -1, -1],
            [71, -1, 74, -1, 79, -1, 77, 76, 74, -1, -1, -1, 71, -1, 74, -1],
            [76, -1, 74, 72, 76, -1, 81, -1, 79, -1, 76, -1, -1, -1, 72, 74],
            [77, -1, 76, 74, 72, -1, 69, -1, 72, -1, -1, -1, 0, 0, 0, 0],
            [76, -1, 79, -1, 84, -1, 83, 81, 79, -1, 76, -1, 72, -1, 76, -1],
            [74, -1, -1, -1, 71, -1, 74, -1, 79, -1, -1, -1, 0, 0, 0, 0],
        ]
        var noise = Noise(state: 99)
        for section in 0..<8 {
            let chord = chords[section % 4]
            let start = Double(section) * bar * 2
            // Arpeggio: sixteenths up and down the chord, an octave up.
            let order = [0, 1, 2, 1]
            for step in 0..<32 {
                let midi = chord[order[step % 4]] + 12 + (step % 8 >= 4 ? 12 : 0)
                let f = hz(midi)
                loop.add(at: start + Double(step) * sixteenth, duration: sixteenth, gain: 0.16) { t in
                    square(f, t, duty: 0.25) * envelope(t, attack: 0.002, decay: 9, hold: sixteenth - 0.01, release: 0.01)
                }
            }
            // Tune.
            let phrase = tune[section]
            var step = 0
            while step < phrase.count {
                let midi = phrase[step]
                var length = 1
                while step + length < phrase.count && phrase[step + length] == -1 { length += 1 }
                if midi > 0 {
                    let f = hz(midi)
                    let hold = Double(length) * eighth - 0.02
                    loop.add(at: start + Double(step) * eighth, duration: hold + 0.03, gain: 0.22) { t in
                        // A touch of vibrato once the note has sounded a while.
                        let wobble = t > 0.15 ? 1 + 0.006 * sin(2 * Double.pi * 6 * t) : 1
                        return square(f * wobble, t, duty: 0.5) * envelope(t, attack: 0.003, decay: 1.2, hold: hold, release: 0.03)
                    }
                }
                step += length
            }
            // Bass: root, octave, eighths.
            for step in 0..<16 {
                let f = hz(chord[0] - 24 + (step % 2 == 1 ? 12 : 0))
                loop.add(at: start + Double(step) * eighth, duration: eighth, gain: 0.5) { t in
                    triangle(f, t) * envelope(t, attack: 0.002, hold: eighth - 0.03, release: 0.03)
                }
            }
            // Drums.
            for beatIndex in 0..<8 {
                let time = start + Double(beatIndex) * beat
                if beatIndex % 2 == 0 { addKick(&loop, at: time, gain: 0.7) } else { addSnare(&loop, at: time, noise: &noise, gain: 0.35, decay: 25) }
                addHat(&loop, at: time + eighth, noise: &noise, gain: 0.35)
            }
        }
        return loop
    }

    /// Dm9, G13, Cmaj9, Am9 at 78 bpm: a worn piano, swung lazy drums and vinyl crackle, all darkened.
    static func lofi() -> Loop {
        let beat = 60.0 / 78
        let bar = beat * 4
        var loop = Loop(seconds: bar * 8)
        let chords: [[Int]] = [[50, 53, 57, 60, 64], [43, 53, 57, 59, 64], [48, 52, 55, 59, 62], [45, 52, 55, 60, 59]]
        var noise = Noise(state: 2024)
        let swing = beat * 0.58
        for barIndex in 0..<8 {
            let chord = chords[barIndex % 4]
            let start = Double(barIndex) * bar
            // The tape wobble: the whole chord drifts a little in pitch.
            for (voice, midi) in chord.enumerated() {
                let f = hz(midi)
                let at = start + Double(voice) * 0.018
                loop.add(at: at, duration: bar + 0.6, gain: 0.32) { t in
                    let drift = 1 + 0.004 * sin(2 * Double.pi * 0.6 * t)
                    return epiano(f * drift, t, decay: 0.55) * envelope(t, attack: 0.01, hold: bar - 0.1, release: 0.6)
                }
                // A lighter repeat on the "and" of three.
                if voice > 0 {
                    loop.add(at: at + beat * 2 + swing, duration: beat * 1.2, gain: 0.14) { t in
                        epiano(f, t, decay: 1.4) * envelope(t, hold: beat, release: 0.3)
                    }
                }
            }
            let bass = hz(chord[0] - 12)
            loop.add(at: start, duration: beat * 2.4, gain: 0.55) { t in
                sine(bass, t) * envelope(t, attack: 0.01, decay: 0.5, hold: beat * 2, release: 0.3)
            }
            loop.add(at: start + beat * 2 + swing, duration: beat * 1.3, gain: 0.45) { t in
                sine(bass, t) * envelope(t, attack: 0.01, decay: 0.8, hold: beat, release: 0.25)
            }
            // Drums: kick on one and the "and" of two, snare on two and four, swung hats.
            addKick(&loop, at: start, gain: 0.8)
            addKick(&loop, at: start + beat + swing, gain: 0.55)
            addSnare(&loop, at: start + beat, noise: &noise, gain: 0.3, decay: 14, tone: 170)
            addSnare(&loop, at: start + beat * 3, noise: &noise, gain: 0.3, decay: 14, tone: 170)
            for beatIndex in 0..<4 {
                let time = start + Double(beatIndex) * beat
                addHat(&loop, at: time, noise: &noise, gain: 0.22, decay: 70)
                addHat(&loop, at: time + swing, noise: &noise, gain: 0.14, decay: 80)
            }
        }
        // Vinyl: a quiet hiss and a few crackles.
        var crackle = Noise(state: 31337)
        loop.add(at: 0, duration: loop.length, gain: 0.02) { _ in crackle.next() }
        var pops = Noise(state: 4242)
        for _ in 0..<60 {
            let time = (pops.next() + 1) / 2 * loop.length
            let size = 0.05 + 0.1 * (pops.next() + 1) / 2
            var click = Noise(state: UInt32(truncatingIfNeeded: Int(time * 1000)))
            loop.add(at: time, duration: 0.004, gain: size) { t in click.next() * exp(-t * 900) }
        }
        loop.lowPass(2800)
        return loop
    }

    /// A Cmaj9 pad that swells and fades, with FM bells on a pentatonic scale scattered over it, and an echo.
    static func ambient() -> Loop {
        let seconds = 24.0
        var loop = Loop(seconds: seconds)
        let pad: [(midi: Int, swells: Double)] = [(48, 1), (55, 2), (62, 3), (64, 2), (71, 3), (74, 4)]
        for voice in pad {
            let f = looped(hz(voice.midi), over: seconds)
            let detuned = looped(hz(voice.midi) * 1.003, over: seconds)
            loop.add(at: 0, duration: seconds, gain: 0.35) { t in
                let swell = 0.5 - 0.5 * cos(2 * Double.pi * voice.swells * t / seconds)
                return (sine(f, t) + sine(detuned, t)) * swell
            }
        }
        // Bells: C major pentatonic, two octaves up, at fixed but irregular times.
        let scale = [72, 74, 76, 79, 81, 84, 86, 88]
        var dice = Noise(state: 555)
        var time = 0.4
        while time < seconds {
            let midi = scale[Int((dice.next() + 1) / 2 * Double(scale.count)) % scale.count]
            let f = hz(midi)
            let gain = 0.18 + 0.12 * (dice.next() + 1) / 2
            loop.add(at: time, duration: 3.5, gain: gain) { t in
                let env = exp(-t * 1.3)
                let modulator = sine(f * 3.5, t) * 2.2 * env
                return sin(2 * Double.pi * f * t + modulator) * env * min(1, t / 0.003)
            }
            time += 0.9 + 1.6 * (dice.next() + 1) / 2
        }
        loop.echo(delay: 0.48, feedback: 0.42, mix: 0.45)
        loop.lowPass(7000)
        return loop
    }

    /// Am, F, C, G at 100 bpm: detuned saw pads, a sixteenth arpeggio, a pulsing octave bass and gated drums.
    static func synthwave() -> Loop {
        let beat = 60.0 / 100
        let bar = beat * 4
        let eighth = beat / 2
        let sixteenth = beat / 4
        var loop = Loop(seconds: bar * 8)
        let chords: [[Int]] = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
        var noise = Noise(state: 1984)
        for barIndex in 0..<8 {
            let chord = chords[barIndex % 4]
            let start = Double(barIndex) * bar
            // Pad: three slightly detuned saws per note, softened.
            for midi in chord {
                let f = hz(midi)
                var smooth = 0.0
                loop.add(at: start, duration: bar + 0.5, gain: 0.16) { t in
                    let raw = saw(f * 0.997, t) + saw(f, t) + saw(f * 1.004, t)
                    smooth += (raw - smooth) * 0.06
                    return smooth * envelope(t, attack: 0.25, hold: bar, release: 0.5)
                }
            }
            // Arpeggio, an octave up, plucked.
            let order = [0, 1, 2, 1, 2, 0, 1, 2]
            for step in 0..<16 {
                let f = hz(chord[order[step % 8]] + 12)
                var smooth = 0.0
                loop.add(at: start + Double(step) * sixteenth, duration: sixteenth * 1.5, gain: 0.2) { t in
                    let raw = square(f, t, duty: 0.4)
                    smooth += (raw - smooth) * 0.25
                    return smooth * envelope(t, attack: 0.002, decay: 14, hold: sixteenth, release: 0.04)
                }
            }
            // Bass: octave eighths on the root.
            for step in 0..<8 {
                let f = hz(chord[0] - 24 + (step % 2 == 1 ? 12 : 0))
                var smooth = 0.0
                loop.add(at: start + Double(step) * eighth, duration: eighth, gain: 0.45) { t in
                    let raw = saw(f, t)
                    smooth += (raw - smooth) * 0.08
                    return smooth * envelope(t, attack: 0.003, decay: 3, hold: eighth - 0.03, release: 0.03)
                }
            }
            // Drums: kick on one and three, a long gated snare on two and four, eighth hats.
            addKick(&loop, at: start, gain: 0.9)
            addKick(&loop, at: start + beat * 2, gain: 0.9)
            addSnare(&loop, at: start + beat, noise: &noise, gain: 0.35, decay: 7, tone: 200)
            addSnare(&loop, at: start + beat * 3, noise: &noise, gain: 0.35, decay: 7, tone: 200)
            for step in 0..<8 {
                addHat(&loop, at: start + Double(step) * eighth, noise: &noise, gain: step % 2 == 1 ? 0.3 : 0.18)
            }
        }
        loop.echo(delay: beat * 0.75, feedback: 0.3, mix: 0.25)
        loop.lowPass(9000)
        return loop
    }
}
