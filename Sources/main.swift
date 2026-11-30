import AppKit
import SwiftUI
import QuartzCore

// `MemeMac --meter` prints live hits in the terminal: handy for tuning thresholds.
if CommandLine.arguments.contains("--meter") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let sensor = SensorReader()
    let detector = TapDetector()
    detector.comboEnabled = false
    detector.calibrating = CommandLine.arguments.contains("--all") // show every jolt ≥ 0.04g
    if let data = UserDefaults(suiteName: "local.mememac.app")?.data(forKey: "levels"),
       let saved = try? JSONDecoder().decode([TapLevel].self, from: data), !saved.isEmpty {
        detector.levels = saved.sorted { $0.min < $1.min }
    }
    detector.onTap = { l, g in
        let bar = String(repeating: "█", count: min(60, Int(g * 40)))
        print(String(format: "%@ %@ %-8@ %.3fg %@", Date().formatted(date: .omitted, time: .standard) as NSString,
                     l.emoji as NSString, l.name as NSString, g, bar))
    }
    var wasMoving = false
    sensor.onSample = { x, y, z, t in
        detector.feed(x, y, z, at: t)
        if detector.isMoving != wasMoving {
            wasMoving = detector.isMoving
            print(wasMoving ? "🧳 moving — taps paused" : "✅ still — taps active")
        }
    }
    guard sensor.start() else { print("Accelerometer not found"); exit(1) }
    let summary = detector.levels.map { "\($0.emoji) \($0.name) \(String(format: "%.2f", $0.min))g" }.joined(separator: " · ")
    print("Listening… \(summary). Tap your Mac! (Ctrl-C to quit)")
    if let secs = CommandLine.arguments.firstIndex(of: "--seconds").flatMap({ Double(CommandLine.arguments[$0 + 1]) }) {
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { print("rate \(Int(sensor.sampleRate)) Hz, done"); exit(0) }
    }
    CFRunLoopRun()
}

// `MemeMac --snapshot out.png` renders the control panel to an image (for checking the layout).
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let state = AppState(detector: TapDetector(), sounds: SoundBoard())
    if CommandLine.arguments.contains("--demo-calibration") {
        state.calibrating = true
        [0.07, 0.15, 0.31, 0.62].forEach { state.addCalibrationHit($0) }
    }
    let demoLevels = CommandLine.arguments.contains("--demo-levels")
    if demoLevels { state.addLevel(); state.addLevel() }
    let host = NSHostingView(rootView: ControlPanel(state: state, onTest: { _ in }).frame(width: 540, height: 2300)
        .background(Color(nsColor: .windowBackgroundColor)))
    host.frame = NSRect(x: 0, y: 0, width: 540, height: 2300)
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    if demoLevels { state.levels.filter { $0.id.hasPrefix("level-") }.forEach { state.removeLevel($0.id) } }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
