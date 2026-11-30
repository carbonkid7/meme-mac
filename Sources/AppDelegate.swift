import AppKit
import QuartzCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let sensor = SensorReader()
    private let detector = TapDetector()
    private let sounds = SoundBoard()
    private let overlay = MemeOverlay()
    private let power = PowerMonitor()
    private lazy var state = AppState(detector: detector, sounds: sounds)
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var hotKey: HotKey?
    private var tickTimer: Timer?
    private var bag: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        detector.onTap = { [weak self] s, g in self?.handleTap(s, g) }
        detector.onCombo = { [weak self] _ in self?.playCombo() }
        sensor.onSample = { [weak self] x, y, z, t in self?.detector.feed(x, y, z, at: t) }
        if !sensor.start() {
            let alert = NSAlert()
            alert.messageText = "Couldn't find the accelerometer"
            alert.informativeText = "Meme Mac needs an Apple Silicon MacBook with the SPU motion sensor."
            alert.runModal()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.sensor.start() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.playEvent(.wake) }
        }
        power.onChange = { [weak self] snap in self?.state.power = snap }
        power.onEvent = { [weak self] e in self?.playEvent(e) }
        power.start()

        hotKey = HotKey { [weak self] in self?.toggleFromShortcut() }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.state.tick(sensorRate: self.sensor.sampleRate)
            self.refreshTitle()
        }
        RunLoop.main.add(tickTimer!, forMode: .common)

        refreshTitle()
        // Opening the app shows the panel. Starting at login stays quietly in the menu bar.
        if !launchedInBackground || CommandLine.arguments.contains("--panel") {
            openPanel()
        }
        if CommandLine.arguments.contains("--test-quit") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.quitNow() }
        }
        if CommandLine.arguments.contains("--test-close") { // self-test: open then close the panel
            openPanel()
            if CommandLine.arguments.contains("--flip-to-quit") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.state.keepRunningInBackground = false }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.window?.performClose(nil) }
        }
    }

    /// True when macOS started us as a login item (or `--background` was passed).
    private var launchedInBackground: Bool {
        if CommandLine.arguments.contains("--background") || CommandLine.arguments.contains("--test-quit") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem { return true }
        // Login items registered with SMAppService are started by launchd shortly after login.
        return state.launchAtLogin && ProcessInfo.processInfo.systemUptime < 180
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPanel() // double-clicking the app again opens the panel
        return true
    }

    private func handleTap(_ level: TapLevel, _ g: Double) {
        if state.calibrating { state.addCalibrationHit(g); return }
        guard state.isActive else { return }
        let isRecord = state.record(level, g)
        playLevel(level, intensity: min(1, g / detector.top))
        if isRecord && state.rank(of: level) >= 1 {
            recordBanner = String(format: "🏆 %.2fg!", g)
            recordBannerUntil = Date().addingTimeInterval(4)
        }
    }

    /// Plays a tap level's sound, voice line and flash.
    private func playLevel(_ level: TapLevel, intensity: Double) {
        let r = state.rank(of: level), n = state.levels.count
        play(level.id, voice: SoundBoard.voice(rank: r, levelCount: n),
             flash: MemeOverlay.texts(rank: r, levelCount: n), style: .rank(r), intensity: intensity)
    }

    private func playCombo() {
        guard state.isActive else { return }
        play(SoundBoard.combo, voice: SoundBoard.comboVoice, flash: MemeOverlay.comboTexts, style: .combo)
    }

    private func playEvent(_ e: MacEvent, force: Bool = false) {
        guard force || (state.isActive && state.isEventOn(e)) else { return }
        play(e.rawValue, voice: SoundBoard.voice(e), flash: MemeOverlay.texts(e), style: .event)
    }

    private func play(_ folder: String, voice: SoundBoard.Voice, flash: [String], style: MemeOverlay.Style, intensity: Double = 1) {
        let duration = sounds.play(folder, voice: voice, intensity: intensity)
        detector.selfNoiseUntil = CACurrentMediaTime() + duration + 0.1
        if state.flash { overlay.show(texts: flash, style: style) }
    }

    /// "Test" buttons in the panel.
    private func test(_ folder: String) {
        if let level = state.levels.first(where: { $0.id == folder }) { playLevel(level, intensity: 1) }
        else if let e = MacEvent(rawValue: folder) { playEvent(e, force: true) }
        else { play(SoundBoard.combo, voice: SoundBoard.comboVoice, flash: MemeOverlay.comboTexts, style: .combo) }
    }

    private func toggleFromShortcut() {
        state.toggle()
        if !state.enabled { sounds.stopAll() }
        overlay.show(text: state.enabled ? "MEME MAC ON 👋" : "MEME MAC OFF 😴", style: .notice)
    }

    private var recordBanner = ""
    private var recordBannerUntil = Date.distantPast
    private func refreshTitle() {
        guard let button = statusItem?.button else { return }
        let title: String
        if recordBannerUntil > Date() { title = recordBanner }
        else if !state.enabled { title = "😴" }
        else if state.snoozedUntil != nil { title = "💤" }
        else if state.moving && state.motionGuard { title = "🧳" }
        else { title = "👋 \(state.tapsToday)" }
        if button.title != title { button.title = title }
    }

    // MARK: Control panel window

    @objc func openPanel() {
        if window == nil {
            let view = ControlPanel(state: state, onTest: { [weak self] folder in self?.test(folder) },
                                    onQuit: { [weak self] in self?.quitNow() })
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Meme Mac"
            w.contentView = NSHostingView(rootView: view)
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("MemeMacPanel")
            w.delegate = self
            window = w
        }
        state.reloadSounds()
        state.panelVisible = true
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        state.calibrating = false
        state.panelVisible = false
        if isQuitting { return }
        if !state.keepRunningInBackground {
            // Let the close finish, then quit.
            DispatchQueue.main.async { [weak self] in self?.quitNow() }
            return
        }
        // Tear the SwiftUI view down so nothing keeps rendering in the background.
        DispatchQueue.main.async { [weak self] in
            closing.contentView = nil
            if self?.window === closing { self?.window = nil }
        }
    }

    private var isQuitting = false

    /// Quit for real: silence everything, ask AppKit to terminate, and exit even if AppKit defers or cancels it.
    @objc func quitNow() {
        guard !isQuitting else { return }
        isQuitting = true
        sounds.stopAll()
        sensor.stop()
        power.stop()
        tickTimer?.invalidate()
        NSApp.terminate(nil)
        exit(0) // only reached if terminate was postponed/cancelled
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !isQuitting { // quit requested from outside (Dock, Apple event, logout)
            isQuitting = true
            sounds.stopAll()
            sensor.stop()
        }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !state.keepRunningInBackground
    }

    // MARK: Menu-bar menu (quick controls)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector?, key: String = "", state on: Bool? = nil, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.tag = tag
            if let on { i.state = on ? .on : .off }
            return i
        }
        let status = NSMenuItem(title: state.statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        let toggle = item(state.enabled ? "Turn Off" : "Turn On", #selector(menuToggle))
        toggle.keyEquivalent = "m"
        toggle.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(toggle)
        if state.enabled {
            if state.snoozedUntil != nil {
                menu.addItem(item("Wake Up Now", #selector(menuWake)))
            } else {
                menu.addItem(item("Snooze 15 Minutes", #selector(menuSnooze(_:)), tag: 15))
                menu.addItem(item("Snooze 1 Hour", #selector(menuSnooze(_:)), tag: 60))
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("Control Panel…", #selector(openPanel), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Meme Mac", #selector(quit), key: "q"))
    }

    @objc private func menuToggle() { toggleFromShortcut() }
    @objc private func menuSnooze(_ sender: NSMenuItem) { state.snooze(minutes: Double(sender.tag)) }
    @objc private func menuWake() { state.cancelSnooze() }
    @objc private func quit() { quitNow() }
}
