import AVFoundation
import Foundation

/// Plays a random sound from ~/Library/Application Support/MemeMac/Sounds/<folder>/.
/// Each tap level, the combo and each Mac event has its own folder. Default sounds are synthesized.
final class SoundBoard: NSObject, AVAudioPlayerDelegate {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MemeMac/Sounds", isDirectory: true)
    static let extensions: Set<String> = ["mp3", "wav", "m4a", "aiff", "aif", "caf", "aac"]
    static let combo = "combo"

    struct Voice {
        var lines: [String]
        var rate: Float
        var pitch: Float
        var chance = 1.0
    }

    var voiceEnabled = true
    var volume: Float = 1.0
    private var players: [AVAudioPlayer] = []
    private let speech = AVSpeechSynthesizer()

    /// Voice for a tap level by its rank (0 = lowest level, 1 = highest).
    static func voice(rank r: Double, levelCount: Int) -> Voice {
        let lines: [String]
        if r >= 1 && levelCount >= 4 { lines = ["I'm calling the police!", "critical hit!", "that's it, I'm unionizing", "my warranty!"] }
        else if r >= 0.67 { lines = ["AAAAAAH!", "emotional damage!", "why would you do that?!"] }
        else if r >= 0.34 { lines = ["ouch!", "rude!", "hey! watch it!"] }
        else { lines = ["bruh", "hey", "boop"] }
        return Voice(lines: lines, rate: Float(0.45 + r * 0.15), pitch: Float(0.8 + r * 1.0), chance: r < 0.34 ? 0.5 : 1)
    }

    static let comboVoice = Voice(lines: ["combo!", "c c c combo!"], rate: 0.5, pitch: 1.4)

    static func voice(_ e: MacEvent) -> Voice {
        switch e {
        case .pluggedIn: Voice(lines: ["yummy, electricity", "ahh, power!", "nom nom nom"], rate: 0.5, pitch: 1.3)
        case .unplugged: Voice(lines: ["hey! I was eating that", "noooo", "who took my charger?"], rate: 0.5, pitch: 1.1)
        case .batteryLow: Voice(lines: ["I'm dying here", "feed me", "tell my files I love them"], rate: 0.4, pitch: 0.7)
        case .fullyCharged: Voice(lines: ["I'm full", "one hundred percent, baby!", "fully charged and ready to slap"], rate: 0.5, pitch: 1.4)
        case .wake: Voice(lines: ["I'm awake", "good morning", "five more minutes"], rate: 0.45, pitch: 1.0)
        }
    }

    static func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    func files(for folder: String) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: Self.folder(folder), includingPropertiesForKeys: nil)) ?? []
        return items.filter { Self.extensions.contains($0.pathExtension.lowercased()) }
    }

    /// Plays a random file from the folder plus an optional voice line. Returns how long it plays (seconds).
    @discardableResult
    func play(_ folder: String, voice: Voice?, intensity: Double = 1) -> TimeInterval {
        var duration: TimeInterval = 0
        if let url = files(for: folder).randomElement(), let p = try? AVAudioPlayer(contentsOf: url) {
            p.delegate = self
            p.volume = volume * Float(min(1, 0.6 + intensity * 0.4))
            p.play()
            players.append(p)
            duration = p.duration
        }
        if voiceEnabled, let voice, let line = voice.lines.randomElement(), Double.random(in: 0..<1) < voice.chance {
            let u = AVSpeechUtterance(string: line)
            u.volume = volume
            u.rate = voice.rate
            u.pitchMultiplier = voice.pitch
            speech.stopSpeaking(at: .immediate)
            speech.speak(u)
            duration = max(duration, Double(line.count) * 0.08 + 0.4)
        }
        return duration
    }

    /// Copies a user's sound into a folder. Returns the new file URL.
    @discardableResult
    func addSound(from source: URL, to name: String) throws -> URL {
        let folder = Self.folder(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var dest = folder.appendingPathComponent(source.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(source.deletingPathExtension().lastPathComponent) \(n).\(source.pathExtension)")
            n += 1
        }
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    /// Moves a sound (or a whole folder) to the Trash (recoverable).
    func removeSound(_ url: URL) {
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    func preview(_ url: URL) {
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.volume = volume
        p.play()
        players.append(p)
    }

    func stopAll() {
        players.forEach { $0.stop() }
        players.removeAll()
        speech.stopSpeaking(at: .immediate)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        players.removeAll { $0 === player }
    }

    // MARK: - Default sounds (synthesized, so no copyrighted audio ships with the app)

    /// Gives a folder its built-in sounds once. A marker file means we never refill a folder
    /// the user emptied on purpose, and user files are never overwritten.
    func installDefaults(_ name: String, rank: Double? = nil) {
        let fm = FileManager.default
        let folder = Self.folder(name)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = folder.appendingPathComponent(".defaults-installed")
        guard !fm.fileExists(atPath: marker.path) else { return }
        fm.createFile(atPath: marker.path, contents: nil)
        guard files(for: name).isEmpty else { return }
        let sounds: [(String, () -> [Float])]
        switch name {
        case "light": sounds = [("bonk.wav", Synth.bonk), ("boing.wav", Synth.boing)]
        case "medium": sounds = [("boom.wav", { Synth.boom(big: false) })]
        case "hard": sounds = [("mega-boom.wav", { Synth.boom(big: true) })]
        case Self.combo: sounds = [("airhorn.wav", Synth.airhorn)]
        case MacEvent.pluggedIn.rawValue: sounds = [("power-up.wav", Synth.powerUp)]
        case MacEvent.unplugged.rawValue: sounds = [("power-down.wav", Synth.powerDown)]
        case MacEvent.batteryLow.rawValue: sounds = [("sad-trombone.wav", Synth.sadTrombone)]
        case MacEvent.fullyCharged.rawValue: sounds = [("ta-da.wav", Synth.taDa)]
        case MacEvent.wake.rawValue: sounds = [("chime.wav", Synth.chime)]
        default: // a custom tap level: pick by how strong it is
            let r = rank ?? 0.5
            sounds = r < 0.34 ? [("bonk.wav", Synth.bonk)] : [(r < 0.75 ? "boom.wav" : "mega-boom.wav", { Synth.boom(big: r >= 0.75) })]
        }
        for (file, make) in sounds { Synth.writeWAV(make(), to: folder.appendingPathComponent(file)) }
    }
}

enum Synth {
    static let rate = 44100.0

    static func render(_ seconds: Double, _ f: (Double) -> Double) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(max(-1, min(1, f(Double($0) / rate)))) }
    }

    static func bonk() -> [Float] {
        var phase = 0.0
        return render(0.22) { t in
            let freq = 300 + 700 * exp(-t * 30)
            phase += 2 * .pi * freq / rate
            let click = t < 0.004 ? Double.random(in: -1...1) * 0.6 : 0
            return (sin(phase) * 0.9 + sin(phase * 2.7) * 0.25) * exp(-t * 22) + click
        }
    }

    static func boing() -> [Float] {
        var phase = 0.0
        return render(0.6) { t in
            let freq = 180 + 220 * (1 - exp(-t * 6)) + 40 * sin(2 * .pi * 14 * t) * exp(-t * 3)
            phase += 2 * .pi * freq / rate
            return sin(phase) * exp(-t * 5) * 0.8
        }
    }

    /// Deep cinematic "boom": pitch-dropping sine, saturated, long tail.
    static func boom(big: Bool) -> [Float] {
        let len = big ? 2.4 : 1.6
        var phase = 0.0
        var dry = render(len) { t in
            let freq = (big ? 45 : 55) + 140 * exp(-t * 9)
            phase += 2 * .pi * freq / rate
            let env = min(1, t / 0.004) * exp(-t * (big ? 1.6 : 2.4))
            let body = sin(phase) + 0.35 * sin(phase * 2) + 0.15 * sin(phase * 3)
            let hit = t < 0.03 ? Double.random(in: -1...1) * exp(-t * 120) * 0.8 : 0
            return tanh((body * env + hit) * (big ? 3.5 : 2.5)) * 0.95
        }
        if big { // cheap echo for drama
            for (delay, gain) in [(0.11, 0.45), (0.23, 0.3), (0.37, 0.18)] {
                let d = Int(delay * rate)
                for i in stride(from: dry.count - 1, through: d, by: -1) { dry[i] += dry[i - d] * Float(gain) }
            }
            let peak = dry.map { abs($0) }.max() ?? 1
            dry = dry.map { $0 / peak * 0.95 }
        }
        return dry
    }

    static func airhorn() -> [Float] {
        let pattern: [(start: Double, len: Double)] = [(0, 0.16), (0.22, 0.16), (0.44, 0.75)]
        var phases = [0.0, 0.0, 0.0]
        let freqs = [466.0, 554.0, 698.0]
        return render(1.3) { t in
            guard let note = pattern.first(where: { t >= $0.start && t < $0.start + $0.len }) else { return 0 }
            let local = t - note.start
            let env = min(1, local / 0.01) * min(1, (note.len - local) / 0.03)
            var s = 0.0
            for i in 0..<3 {
                phases[i] += (freqs[i] * (1 + 0.004 * sin(2 * .pi * 6 * t))) / rate
                s += (phases[i].truncatingRemainder(dividingBy: 1) * 2 - 1) // sawtooth
            }
            return tanh(s * 0.6) * env * 0.8
        }
    }

    /// Notes: (frequency Hz, start s, length s). Soft square-ish tone with a quick attack.
    static func melody(_ notes: [(Double, Double, Double)], total: Double, bright: Double = 0.3) -> [Float] {
        var out = [Float](repeating: 0, count: Int(total * rate))
        for (f, start, len) in notes {
            let s0 = Int(start * rate), n = Int(len * rate)
            for i in 0..<n where s0 + i < out.count {
                let t = Double(i) / rate
                let env = min(1, t / 0.008) * exp(-t * 3 / len) * min(1, (len - t) / 0.02)
                let ph = 2 * .pi * f * t
                let v = sin(ph) + bright * sin(ph * 3) / 3 + bright * 0.5 * sin(ph * 5) / 5
                out[s0 + i] += Float(v * env * 0.45)
            }
        }
        return out.map { max(-1, min(1, $0)) }
    }

    static func powerUp() -> [Float] {
        melody([(523, 0, 0.12), (659, 0.09, 0.12), (784, 0.18, 0.12), (1047, 0.27, 0.4)], total: 0.75)
    }

    static func powerDown() -> [Float] {
        var phase = 0.0
        return render(0.8) { t in
            let freq = 900 * exp(-t * 3.2) + 60 + 25 * sin(2 * .pi * 18 * t) * t
            phase += 2 * .pi * freq / rate
            return (sin(phase) + 0.3 * sin(phase * 2)) * min(1, t / 0.01) * exp(-t * 2.2) * 0.7
        }
    }

    /// Generic "wah wah wah wahhh" made from a filtered sawtooth with vibrato on the last note.
    static func sadTrombone() -> [Float] {
        let notes: [(Double, Double, Double)] = [(392, 0, 0.38), (370, 0.4, 0.38), (349, 0.8, 0.38), (330, 1.2, 1.1)]
        var phase = 0.0, lp = 0.0
        return render(2.4) { t in
            guard let n = notes.first(where: { t >= $0.1 && t < $0.1 + $0.2 }) else { lp *= 0.99; return lp }
            let local = t - n.1
            let vib = n.1 > 1 ? 6 * sin(2 * .pi * 5.5 * local) * min(1, local * 2) : 0
            phase += (n.0 + vib) / rate
            let saw = phase.truncatingRemainder(dividingBy: 1) * 2 - 1
            let wah = 0.03 + 0.12 * min(1, local / 0.12)  // filter opening = "wah"
            lp += (saw - lp) * wah
            return lp * min(1, local / 0.02) * min(1, (n.2 - local) / 0.05) * 0.8
        }
    }

    static func taDa() -> [Float] {
        melody([(392, 0, 0.14), (523, 0.16, 0.9), (659, 0.16, 0.9), (784, 0.16, 0.9)], total: 1.2, bright: 0.6)
    }

    static func chime() -> [Float] {
        melody([(880, 0, 0.6), (1319, 0.14, 0.9)], total: 1.1, bright: 0.05)
    }

    static func writeWAV(_ samples: [Float], to url: URL) {
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(byteCount)
        for s in samples { u16(UInt16(bitPattern: Int16(s * 32767))) }
        try? data.write(to: url)
    }
}
