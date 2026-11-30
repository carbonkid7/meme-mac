import AppKit
import Combine
import QuartzCore
import ServiceManagement

final class LiveData: ObservableObject {
    @Published var level: Double = 0
}

/// Single source of truth for settings, live sensor status and stats. Shared by the menu and the control panel.
final class AppState: ObservableObject {
    let detector: TapDetector
    let sounds: SoundBoard
    private let d = UserDefaults.standard

    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "enabled"); if enabled { snoozedUntil = nil } } }
    @Published var snoozedUntil: Date?
    /// Tap levels, sorted weakest to strongest. Each has its own minimum (g) and sounds folder.
    @Published private(set) var levels: [TapLevel] = TapLevel.defaults
    /// Which Mac events (charger, battery, wake) make a sound.
    @Published private(set) var eventOn: [MacEvent: Bool] = [:]
    @Published var power: PowerMonitor.Snapshot?
    /// Calibration mode: taps are listed with their exact strength instead of making noise.
    @Published var calibrating = false { didSet { detector.calibrating = calibrating; if calibrating { recentHits.removeAll() } } }
    @Published var recentHits: [(id: UUID, g: Double, time: Date)] = []
    @Published var volume: Double { didSet { d.set(volume, forKey: "volume"); sounds.volume = Float(volume) } }
    @Published var voice: Bool { didSet { d.set(voice, forKey: "voice"); sounds.voiceEnabled = voice } }
    @Published var flash: Bool { didSet { d.set(flash, forKey: "flash") } }
    @Published var combo: Bool { didSet { d.set(combo, forKey: "combo"); detector.comboEnabled = combo } }
    @Published var ignoreTyping: Bool { didSet { d.set(ignoreTyping, forKey: "ignoreTyping"); detector.ignoreTyping = ignoreTyping } }
    @Published var motionGuard: Bool { didSet { d.set(motionGuard, forKey: "motionGuard"); detector.motionGuard = motionGuard } }
    /// true: closing the control panel leaves Meme Mac listening in the menu bar. false: closing it quits.
    @Published var keepRunningInBackground: Bool { didSet { d.set(keepRunningInBackground, forKey: "keepRunning") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    // Live
    /// Fast-changing meter value lives in its own object so only the meter redraws, not the whole panel.
    let live = LiveData()
    /// Only update the live meter while the control panel is on screen.
    var panelVisible = false
    @Published var moving = false
    var sensorRate = 0 // not shown in the UI, so it must not trigger redraws
    @Published var lastHit: (TapLevel, Double)?
    /// Sound files per folder (level id, "combo", or a MacEvent raw value).
    @Published var soundFiles: [String: [URL]] = [:]

    // Stats
    @Published var tapsToday: Int = 0
    @Published var hardestToday: Double = 0
    @Published var allTimeHardest: Double = 0

    var isActive: Bool { enabled && snoozedUntil == nil }
    var statusText: String {
        if !enabled { return "Off — taps are ignored" }
        if let until = snoozedUntil { return "Snoozed until \(until.formatted(date: .omitted, time: .shortened))" }
        if moving && motionGuard { return "Paused — Mac is moving" }
        return "On — give it a slap"
    }

    init(detector: TapDetector, sounds: SoundBoard) {
        self.detector = detector
        self.sounds = sounds
        d.register(defaults: ["enabled": true, "flash": true, "voice": true, "combo": true,
                              "volume": 1.0, "ignoreTyping": true, "motionGuard": true, "keepRunning": true])
        enabled = d.bool(forKey: "enabled")
        volume = d.double(forKey: "volume")
        voice = d.bool(forKey: "voice")
        flash = d.bool(forKey: "flash")
        combo = d.bool(forKey: "combo")
        ignoreTyping = d.bool(forKey: "ignoreTyping")
        motionGuard = d.bool(forKey: "motionGuard")
        keepRunningInBackground = d.bool(forKey: "keepRunning")
        if let until = d.object(forKey: "snoozedUntil") as? Date, until > Date() { snoozedUntil = until }
        // didSet doesn't fire during init, so push values into the engine explicitly.
        levels = Self.loadLevels(d)
        for e in MacEvent.allCases { eventOn[e] = d.object(forKey: "event.\(e.rawValue).on") as? Bool ?? e.defaultOn }
        applyLevels()
        detector.comboEnabled = combo
        detector.ignoreTyping = ignoreTyping; detector.motionGuard = motionGuard
        sounds.volume = Float(volume); sounds.voiceEnabled = voice
        loadStats()
        for l in levels { sounds.installDefaults(l.id) }
        sounds.installDefaults(SoundBoard.combo)
        for e in MacEvent.allCases { sounds.installDefaults(e.rawValue) }
        reloadSounds()
    }

    // MARK: Levels

    static let step = 0.01
    static let range = 0.04...1.5

    /// Reads saved levels; migrates the old fixed Light/Medium/Hard settings.
    private static func loadLevels(_ d: UserDefaults) -> [TapLevel] {
        if let data = d.data(forKey: "levels"), let saved = try? JSONDecoder().decode([TapLevel].self, from: data), !saved.isEmpty {
            return saved.sorted { $0.min < $1.min }
        }
        return TapLevel.defaults.map { l in
            var l = l
            if let v = d.object(forKey: "\(l.id).min") as? Double { l.min = v }
            if let on = d.object(forKey: "\(l.id).on") as? Bool { l.on = on }
            return l
        }.sorted { $0.min < $1.min }
    }

    private func saveLevels() {
        if let data = try? JSONEncoder().encode(levels) { d.set(data, forKey: "levels") }
        applyLevels()
    }

    private func applyLevels() { detector.levels = levels }

    private func index(_ id: String) -> Int? { levels.firstIndex { $0.id == id } }

    /// 0 for the weakest level, 1 for the strongest.
    func rank(of level: TapLevel) -> Double {
        guard levels.count > 1, let i = index(level.id) else { return levels.count == 1 ? 1 : 0 }
        return Double(i) / Double(levels.count - 1)
    }

    /// Sets a level's minimum, keeping levels in order with at least one step between them.
    func setMin(_ id: String, _ value: Double) {
        guard let i = index(id) else { return }
        var v = (value / Self.step).rounded() * Self.step
        let lower = i > 0 ? levels[i - 1].min + Self.step : Self.range.lowerBound
        let upper = i < levels.count - 1 ? levels[i + 1].min - Self.step : Self.range.upperBound
        v = min(max(v, lower), upper)
        levels[i].min = (v * 100).rounded() / 100
        saveLevels()
    }

    func setOn(_ id: String, _ on: Bool) { if let i = index(id) { levels[i].on = on; saveLevels() } }
    func rename(_ id: String, _ name: String) { if let i = index(id) { levels[i].name = name; saveLevels() } }
    func setEmoji(_ id: String, _ emoji: String) { if let i = index(id) { levels[i].emoji = emoji; saveLevels() } }

    var canAddLevel: Bool {
        levels.count < TapLevel.maxCount && (top < Self.range.upperBound - 0.05 || largestGap.size >= 2 * Self.step)
    }
    private var top: Double { levels.last?.min ?? 0 }
    /// Where the biggest space between two neighbouring levels is.
    private var largestGap: (after: Int, size: Double) {
        var best = (after: 0, size: 0.0)
        for i in 0..<max(0, levels.count - 1) where levels[i + 1].min - levels[i].min > best.size {
            best = (i, levels[i + 1].min - levels[i].min)
        }
        return best
    }

    /// Adds a level above the strongest one (or in the biggest gap if there's no room on top).
    func addLevel() {
        guard canAddLevel else { return }
        let value: Double
        if top < Self.range.upperBound - 0.05 {
            value = min(Self.range.upperBound, top + max(0.1, top * 0.35))
        } else {
            let g = largestGap
            value = levels[g.after].min + g.size / 2
        }
        let used = Set(levels.map(\.emoji))
        let emoji = TapLevel.emojiChoices.reversed().first { !used.contains($0) } ?? "⭐️"
        var n = levels.count + 1
        while levels.contains(where: { $0.name == "Level \(n)" }) { n += 1 }
        let level = TapLevel(id: "level-" + UUID().uuidString.prefix(8).lowercased(), name: "Level \(n)", emoji: emoji,
                             min: (value * 100).rounded() / 100)
        levels.append(level)
        levels.sort { $0.min < $1.min }
        saveLevels()
        sounds.installDefaults(level.id, rank: rank(of: level))
        reloadSounds()
    }

    /// Removes a level. Its sounds folder goes to the Trash (recoverable).
    func removeLevel(_ id: String) {
        guard levels.count > 1, let i = index(id) else { return }
        levels.remove(at: i)
        saveLevels()
        sounds.removeSound(SoundBoard.folder(id))
        reloadSounds()
    }

    /// Back to Light / Medium / Hard with default strengths. Custom levels are removed (their sounds go to the Trash).
    func resetLevels() {
        let defaultIDs = Set(TapLevel.defaults.map(\.id))
        for l in levels where !defaultIDs.contains(l.id) { sounds.removeSound(SoundBoard.folder(l.id)) }
        levels = TapLevel.defaults
        saveLevels()
        for l in levels { sounds.installDefaults(l.id) }
        reloadSounds()
    }

    /// Which level a peak would land in with the current settings (nil = below the lowest, ignored).
    func level(for g: Double) -> TapLevel? { detector.classify(g) }

    func addCalibrationHit(_ g: Double) {
        recentHits.insert((UUID(), g, Date()), at: 0)
        if recentHits.count > 12 { recentHits.removeLast() }
    }

    // MARK: Events

    func isEventOn(_ e: MacEvent) -> Bool { eventOn[e] ?? e.defaultOn }
    func setEvent(_ e: MacEvent, on: Bool) { eventOn[e] = on; d.set(on, forKey: "event.\(e.rawValue).on") }

    var powerText: String {
        guard let p = power else { return "Power status unavailable" }
        let pct = p.percent.map { "\($0)%" } ?? ""
        return p.onAC ? "🔌 On the charger · \(pct)\(p.charged ? " · full" : "")" : "🔋 On battery · \(pct)"
    }

    // MARK: Controls

    func toggle() { enabled.toggle() }

    func snooze(minutes: Double) {
        enabled = true
        snoozedUntil = Date().addingTimeInterval(minutes * 60)
        d.set(snoozedUntil, forKey: "snoozedUntil")
    }

    func cancelSnooze() { snoozedUntil = nil; d.removeObject(forKey: "snoozedUntil") }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Launch at login failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Called ~15×/s to refresh live values.
    func tick(sensorRate rate: Double) {
        if panelVisible {
            let raw = detector.livePeak
            let v = raw < 0.03 ? 0 : (raw * 100).rounded() / 100 // resting noise shows as 0, so the meter sits still
            if live.level != v { live.level = v }
        }
        if moving != detector.isMoving { moving = detector.isMoving }
        if sensorRate != Int(rate) { sensorRate = Int(rate) }
        if let until = snoozedUntil, until <= Date() { cancelSnooze() }
    }

    // MARK: Sounds

    func reloadSounds() {
        var map: [String: [URL]] = [:]
        let folders = levels.map(\.id) + [SoundBoard.combo] + MacEvent.allCases.map(\.rawValue)
        for s in folders {
            map[s] = sounds.files(for: s).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        soundFiles = map
    }

    func addSounds(_ urls: [URL], to s: String) {
        for url in urls where SoundBoard.extensions.contains(url.pathExtension.lowercased()) {
            try? sounds.addSound(from: url, to: s)
        }
        reloadSounds()
    }

    func remove(_ url: URL) { sounds.removeSound(url); reloadSounds() }

    // MARK: Stats

    private var todayKey: String { Date().formatted(.iso8601.year().month().day()) }

    private func loadStats() {
        let sameDay = d.string(forKey: "statsDay") == todayKey
        tapsToday = sameDay ? d.integer(forKey: "tapsToday") : 0
        hardestToday = sameDay ? d.double(forKey: "hardestToday") : 0
        allTimeHardest = d.double(forKey: "allTimeHardest")
    }

    /// Returns true if this hit set a new all-time record.
    func record(_ s: TapLevel, _ g: Double) -> Bool {
        if d.string(forKey: "statsDay") != todayKey { tapsToday = 0; hardestToday = 0 }
        lastHit = (s, g)
        tapsToday += 1
        hardestToday = max(hardestToday, g)
        let isRecord = allTimeHardest > 0 && g > allTimeHardest
        allTimeHardest = max(allTimeHardest, g)
        d.set(todayKey, forKey: "statsDay")
        d.set(tapsToday, forKey: "tapsToday")
        d.set(hardestToday, forKey: "hardestToday")
        d.set(allTimeHardest, forKey: "allTimeHardest")
        return isRecord
    }

    func resetStats() {
        tapsToday = 0; hardestToday = 0; allTimeHardest = 0; lastHit = nil
        ["tapsToday", "hardestToday", "allTimeHardest"].forEach { d.removeObject(forKey: $0) }
    }
}
