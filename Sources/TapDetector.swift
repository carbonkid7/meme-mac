import CoreGraphics
import Foundation
import QuartzCore

/// One user-defined tap level. A hit lands in the highest level whose `min` it reaches.
struct TapLevel: Codable, Identifiable, Hashable {
    /// Stable id; also the name of this level's sounds folder.
    var id: String
    var name: String
    var emoji: String
    /// Minimum peak in g.
    var min: Double
    var on: Bool = true

    static let defaults: [TapLevel] = [
        TapLevel(id: "light", name: "Light", emoji: "👉", min: 0.12),
        TapLevel(id: "medium", name: "Medium", emoji: "💥", min: 0.22),
        TapLevel(id: "hard", name: "Hard", emoji: "😱", min: 0.42),
    ]
    static let emojiChoices = ["🤏", "👉", "👆", "👋", "🫳", "💥", "🥊", "🔨", "😤", "😠", "😱", "🤯", "💀", "☄️", "🌋", "🚀", "🫨", "⚡️"]
    static let maxCount = 8
}

/// Turns raw acceleration into discrete taps.
/// - Gravity is removed with a low-pass filter; a tap is the peak "jolt" inside a 40 ms window.
/// - A tap must be an isolated spike on a still Mac: lifting, tilting, carrying or sustained
///   shaking puts the detector in a "moving" lockout.
/// - Keystrokes, clicks, echoes and our own speaker vibration are filtered out.
final class TapDetector {
    /// Levels sorted by `min`, lowest first. Anything below the first is ignored.
    var levels: [TapLevel] = TapLevel.defaults
    /// Calibration: report every isolated jolt ≥ 0.04g (even below the lowest level) and never react.
    var calibrating = false
    static let calibrationFloor = 0.04

    var lowest: Double { levels.first?.min ?? 0.12 }
    var top: Double { levels.last?.min ?? 0.42 }
    /// While our own sound plays the speakers shake the chassis, so require at least the second level.
    var selfNoiseMin: Double { levels.count > 1 ? levels[1].min : lowest * 1.8 }
    /// While typing, only a real slap counts.
    var typingMin: Double { Swift.min(top, Swift.max(0.4, selfNoiseMin)) }

    var onTap: ((TapLevel, Double) -> Void)?
    var onCombo: ((Int) -> Void)?
    var comboEnabled = true
    var ignoreTyping = true
    var motionGuard = true
    var selfNoiseUntil: CFTimeInterval = 0

    private(set) var livePeak = 0.0       // decaying peak, for a meter
    private(set) var movingUntil: CFTimeInterval = 0
    var isMoving: Bool { CACurrentMediaTime() < movingUntil }

    private var gravity: (Double, Double, Double)?   // ~125 ms, removes gravity for jolt
    private var postureFast: (Double, Double, Double)?   // ~300 ms
    private var postureSlow: (Double, Double, Double)?   // ~2.5 s
    private var warmup = 0
    private var activity = 0.0             // fraction of recent time with noticeable jolt

    private var capturing = false
    private var captureStart: CFTimeInterval = 0
    private var captureWasCalm = true
    private var peak = 0.0
    private var refractoryUntil: CFTimeInterval = 0
    private var pending: (level: TapLevel, peak: Double, at: CFTimeInterval)?

    private var recentTaps: [CFTimeInterval] = []
    private var lastTapPeak = 0.0
    private var lastTapTime: CFTimeInterval = -10

    /// Seconds since the last key press / click anywhere (no special permissions needed).
    static func secondsSinceInput() -> Double {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 100
    }

    func feed(_ x: Double, _ y: Double, _ z: Double, at t: CFTimeInterval) {
        // Warm-up: the first readings after wake can be zeros; seed filters from ~0.3 s of sane data.
        let magnitude = (x * x + y * y + z * z).squareRoot()
        if warmup < 240 {
            if magnitude > 0.7 && magnitude < 1.3 { warmup += 1; gravity = (x, y, z); postureFast = (x, y, z); postureSlow = (x, y, z) }
            return
        }
        guard var g = gravity, var pf = postureFast, var ps = postureSlow else { return }
        func lerp(_ v: inout (Double, Double, Double), _ a: Double) {
            v.0 += (x - v.0) * a; v.1 += (y - v.1) * a; v.2 += (z - v.2) * a
        }
        lerp(&g, 0.01); lerp(&pf, 0.004); lerp(&ps, 0.0005)
        gravity = g; postureFast = pf; postureSlow = ps

        let dx = x - g.0, dy = y - g.1, dz = z - g.2
        let jolt = (dx * dx + dy * dy + dz * dz).squareRoot()
        livePeak = Swift.max(jolt, livePeak * 0.995)
        activity += ((jolt > 0.035 ? 1 : 0) - activity) * 0.002

        if motionGuard && isHandled(pf, ps) { movingUntil = t + 2.0 }

        // A tap is confirmed a moment later, so a lift that *starts* with a jolt gets cancelled.
        if let p = pending, t - p.at >= 0.12 {
            pending = nil
            if t >= movingUntil || !motionGuard { deliver(p.level, p.peak, at: p.at) }
        }

        if capturing {
            peak = Swift.max(peak, jolt)
            if t - captureStart >= 0.04 {
                capturing = false
                refractoryUntil = t + 0.15
                finish(peak: peak, at: t)
            }
            return
        }
        guard t >= refractoryUntil else { return }
        let trigger = calibrating ? Self.calibrationFloor : t < selfNoiseUntil ? selfNoiseMin : lowest
        if jolt >= trigger {
            capturing = true
            captureStart = t
            captureWasCalm = t >= movingUntil && activity < 0.2
            peak = jolt
        }
    }

    /// True when the whole Mac is being tilted or accelerated (lifted, carried, shaken).
    private func isHandled(_ fast: (Double, Double, Double), _ slow: (Double, Double, Double)) -> Bool {
        let fm = (fast.0 * fast.0 + fast.1 * fast.1 + fast.2 * fast.2).squareRoot()
        let sm = (slow.0 * slow.0 + slow.1 * slow.1 + slow.2 * slow.2).squareRoot()
        guard fm > 0.1, sm > 0.1 else { return true } // free-fall-ish: definitely moving
        let cosine = (fast.0 * slow.0 + fast.1 * slow.1 + fast.2 * slow.2) / (fm * sm)
        let tiltDegrees = acos(Swift.min(1, Swift.max(-1, cosine))) * 180 / .pi
        return tiltDegrees > 4 || abs(fm - sm) > 0.04 || activity > 0.3
    }

    private func finish(peak: Double, at t: CFTimeInterval) {
        if motionGuard && !captureWasCalm { return }
        if !calibrating && t < selfNoiseUntil && peak < selfNoiseMin { return }
        // Chassis keeps ringing after a hit: drop weaker echoes that follow soon after.
        if t - lastTapTime < 0.4 && peak < lastTapPeak * 0.6 { return }
        // Keystrokes and trackpad clicks jolt the chassis too; while typing only a real slap counts.
        if ignoreTyping && Self.secondsSinceInput() < 0.35 && peak < typingMin { return }
        lastTapPeak = peak
        lastTapTime = t
        guard let level = classify(peak) ?? (calibrating ? levels.first : nil) else { return }
        if !calibrating && !level.on { return }
        pending = (level, peak, t)
    }

    /// The level a peak lands in, or nil if it's below the lowest level.
    func classify(_ peak: Double) -> TapLevel? {
        levels.last { peak >= $0.min }
    }

    private func deliver(_ level: TapLevel, _ peak: Double, at t: CFTimeInterval) {
        onTap?(level, peak)
        guard comboEnabled, !calibrating else { return }
        recentTaps = recentTaps.filter { t - $0 < 0.9 } + [t]
        if recentTaps.count >= 3 {
            onCombo?(recentTaps.count)
            recentTaps.removeAll()
        }
    }
}
