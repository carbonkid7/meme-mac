import SwiftUI
import UniformTypeIdentifiers

struct ControlPanel: View {
    @ObservedObject var state: AppState
    /// Plays a sound folder: a level id, "combo" or a MacEvent raw value.
    var onTest: (String) -> Void
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                card("Tap levels") { tapLevels }
                card("Smart guards") { guards }
                card("Reactions") { reactions }
                card("Sound effects") { soundEffects }
                card("Mac events") { macEvents }
                footer
            }
            .padding(20)
        }
        .frame(minWidth: 520, idealWidth: 540, minHeight: 600, idealHeight: 760)
    }

    // MARK: Header — the big on/off switch

    private var header: some View {
        HStack(spacing: 14) {
            Text(state.isActive ? (state.moving && state.motionGuard ? "🧳" : "👋") : "😴")
                .font(.system(size: 46))
            VStack(alignment: .leading, spacing: 3) {
                Text("Meme Mac").font(.title.bold())
                Text(state.statusText)
                    .foregroundStyle(statusColor)
                    .font(.callout.weight(.medium))
                Text("Shortcut anywhere: ⌃⌥⌘M turns it on/off")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $state.enabled)
                .toggleStyle(.switch)
                .controlSize(.large)
                .labelsHidden()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
        .background(RoundedRectangle(cornerRadius: 14).fill(statusColor.opacity(0.18)).padding(-0.5))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(statusColor.opacity(0.6), lineWidth: 1.5))
        .overlay(alignment: .bottomTrailing) {
            if state.enabled {
                Menu(state.snoozedUntil == nil ? "Snooze" : "Snoozed") {
                    if state.snoozedUntil != nil { Button("Wake up now") { state.cancelSnooze() } }
                    Button("15 minutes") { state.snooze(minutes: 15) }
                    Button("1 hour") { state.snooze(minutes: 60) }
                    Button("Until tomorrow") { state.snooze(minutes: 60 * 12) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(10)
            }
        }
    }

    private var statusColor: Color {
        if !state.enabled { return .gray }
        if state.snoozedUntil != nil { return .purple }
        if state.moving && state.motionGuard { return .orange }
        return .green
    }

    // MARK: Tap levels — exact per-level thresholds

    private var tapLevels: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add as many levels as you like (up to \(TapLevel.maxCount)) and set exactly how hard each one has to be, in g. A hit lands in the highest level it reaches; anything below the first level is ignored.")
                .font(.caption).foregroundStyle(.secondary)

            Meter(live: state.live, marks: state.levels.map { ($0.min, $0.emoji) })

            VStack(spacing: 8) {
                ForEach(state.levels) { level in levelRow(level) }
            }

            HStack {
                Button { state.addLevel() } label: { Label("Add Level", systemImage: "plus") }
                    .disabled(!state.canAddLevel)
                    .help(state.canAddLevel ? "Adds a stronger level above the top one" : "No room for another level")
                Spacer()
                Button("Reset to Light / Medium / Hard") { state.resetLevels() }.controlSize(.small)
            }

            calibration

            Group {
                if let (l, g) = state.lastHit {
                    Text("Last hit: \(l.emoji) \(l.name) · \(String(format: "%.2f", g))g")
                } else {
                    Text("Tap your Mac to see the meter jump")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rangeText(_ level: TapLevel) -> String {
        let lo = String(format: "%.2f", level.min)
        guard let i = state.levels.firstIndex(of: level), i + 1 < state.levels.count else { return "\(lo)g and up" }
        return "\(lo) – \(String(format: "%.2f", state.levels[i + 1].min))g"
    }

    private func levelRow(_ level: TapLevel) -> some View {
        let id = level.id
        let value = Binding(get: { level.min }, set: { state.setMin(id, $0) })
        let on = Binding(get: { level.on }, set: { state.setOn(id, $0) })
        let name = Binding(get: { level.name }, set: { state.rename(id, $0) })
        let latest = state.recentHits.first?.g ?? state.lastHit?.1
        return HStack(spacing: 8) {
            Toggle("", isOn: on).labelsHidden().toggleStyle(.checkbox)
                .help(level.on ? "Reacts to \(level.name) hits" : "\(level.name) hits are silent")
            Menu {
                ForEach(TapLevel.emojiChoices, id: \.self) { e in Button(e) { state.setEmoji(id, e) } }
            } label: { Text(level.emoji).font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Change emoji")
            VStack(alignment: .leading, spacing: 1) {
                TextField("Name", text: name)
                    .textFieldStyle(.plain)
                    .font(.body.weight(.semibold))
                Text(level.on ? rangeText(level) : "Muted · \(rangeText(level))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .leading)
            Spacer(minLength: 4)
            Text("min").font(.caption).foregroundStyle(.secondary)
            TextField("", value: value, format: .number.precision(.fractionLength(2)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit())
                .frame(width: 54)
            Text("g").foregroundStyle(.secondary)
            Stepper("", value: value, in: AppState.range, step: AppState.step).labelsHidden()
            Button("Use last") { if let g = latest { state.setMin(id, g) } }
                .controlSize(.small)
                .disabled(latest == nil)
                .help(latest.map { "Set to \(String(format: "%.2f", $0))g (your last hit)" } ?? "Tap your Mac first")
            Button { state.removeLevel(id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(state.levels.count <= 1)
                .help("Remove this level (its sounds go to the Trash)")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .opacity(level.on ? 1 : 0.55)
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(state.calibrating ? "Stop Calibrating" : "Calibrate…") { state.calibrating.toggle() }
                    .buttonStyle(.borderedProminent)
                    .tint(state.calibrating ? .orange : .accentColor)
                Text(state.calibrating
                     ? "Silent mode: tap your Mac and each hit is listed with its exact strength."
                     : "Measure your own taps, then set each level from a real hit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if state.calibrating {
                if state.recentHits.isEmpty {
                    Text("Waiting for taps…").font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
                }
                ForEach(state.recentHits, id: \.id) { hit in
                    HStack(spacing: 8) {
                        Text(String(format: "%.2fg", hit.g)).font(.body.monospacedDigit().weight(.semibold)).frame(width: 56, alignment: .trailing)
                        HitBar(g: hit.g).frame(width: 80, height: 8)
                        if let lvl = state.level(for: hit.g) {
                            Text("→ \(lvl.emoji) \(lvl.name)").font(.caption).lineLimit(1).frame(width: 96, alignment: .leading)
                        } else {
                            Text("→ ignored").font(.caption).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                        }
                        Spacer()
                        if state.levels.count <= 4 {
                            Text("Set as min:").font(.caption2).foregroundStyle(.secondary).fixedSize()
                            ForEach(state.levels) { level in
                                Button(level.emoji) { state.setMin(level.id, hit.g) }
                                    .controlSize(.small)
                                    .help("Set \(level.name) minimum to \(String(format: "%.2f", hit.g))g")
                            }
                        } else {
                            Menu("Set as min of…") {
                                ForEach(state.levels) { level in
                                    Button("\(level.emoji) \(level.name)") { state.setMin(level.id, hit.g) }
                                }
                            }
                            .controlSize(.small).fixedSize()
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(state.calibrating ? Color.orange.opacity(0.1) : .clear))
    }

    // MARK: Guards

    private var guards: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $state.motionGuard) {
                label("Pause while the Mac is moving", "Lifting, tilting, carrying or walking around won't trigger it.")
            }
            Toggle(isOn: $state.ignoreTyping) {
                label("Ignore typing and clicks", "Keystrokes shake the case too. Only a real slap counts while you type.")
            }
        }
    }

    // MARK: Reactions

    private var reactions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Voice lines (\"bruh\", \"emotional damage!\")", isOn: $state.voice)
            Toggle("Full-screen meme flash", isOn: $state.flash)
            Toggle("Triple-tap combo", isOn: $state.combo)
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $state.volume, in: 0.05...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Sound effects

    private var soundEffects: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add your own MP3, WAV or M4A files. One is picked at random for each hit. You can also drag files onto a section.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(state.levels) { level in
                soundTier("\(level.emoji) \(level.name)", hint: rangeText(level), folder: level.id)
            }
            soundTier("🔥 Combo", hint: "3 taps in under a second", folder: SoundBoard.combo)
        }
    }

    // MARK: Mac events

    private var macEvents: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Sounds for things your Mac does by itself. They follow the main on/off switch.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(state.powerText).font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            ForEach(MacEvent.allCases) { e in
                soundTier("\(e.emoji) \(e.label)", hint: e.hint, folder: e.rawValue,
                          isOn: Binding(get: { state.isEventOn(e) }, set: { state.setEvent(e, on: $0) }))
            }
        }
    }

    private func soundTier(_ title: String, hint: String, folder: String, isOn: Binding<Bool>? = nil) -> some View {
        SoundTier(title: title, hint: hint,
                  files: state.soundFiles[folder] ?? [],
                  isOn: isOn,
                  onAdd: { addSounds(to: folder, title: title) },
                  onDrop: { state.addSounds($0, to: folder) },
                  onPreview: { state.sounds.preview($0) },
                  onRemove: { state.remove($0) },
                  onTest: { onTest(folder) })
    }

    private func addSounds(to folder: String, title: String) {
        let panel = NSOpenPanel()
        panel.title = "Add sounds for \(title)"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { state.addSounds(panel.urls, to: folder) }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
          card("When this window closes") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $state.keepRunningInBackground) {
                    label("Keep running in the background",
                          state.keepRunningInBackground
                          ? "Closing this window keeps Meme Mac listening in the menu bar. Use Quit to stop it completely."
                          : "Closing this window quits Meme Mac completely. Taps won't do anything until you open it again.")
                }
                Toggle("Launch at login", isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
            }
          }
          HStack {
            Spacer()
            Button("Open Sounds Folder") { NSWorkspace.shared.open(SoundBoard.root) }
            Button("Reset Stats") { state.resetStats() }
            Button("Quit Meme Mac") { onQuit() }
          }
          .font(.callout)
        }
    }

    // MARK: Helpers

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct HitBar: View {
    var g: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Color.accentColor).frame(width: max(3, geo.size.width * min(1, g)))
            }
        }
    }
}

/// Live jolt meter with every level's minimum marked.
struct Meter: View {
    @ObservedObject var live: LiveData
    var marks: [(Double, String)]
    private var level: Double { live.level }
    private var maxG: Double { max(1.0, (marks.last?.0 ?? 0) * 1.15) }

    private var color: Color {
        guard let i = marks.lastIndex(where: { level >= $0.0 }) else { return .gray.opacity(0.5) }
        let r = marks.count > 1 ? Double(i) / Double(marks.count - 1) : 1
        return r >= 1 ? .red : r >= 0.6 ? .orange : r >= 0.3 ? .yellow : .green
    }

    var body: some View {
        GeometryReader { geo in
            let x = { (g: Double) -> CGFloat in CGFloat(min(g, maxG) / maxG) * geo.size.width }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07))
                RoundedRectangle(cornerRadius: 6)
                    .fill(color)
                    .frame(width: max(4, x(level)))
                    .animation(.easeOut(duration: 0.08), value: level)
                ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                    Rectangle().fill(Color.primary.opacity(0.45)).frame(width: 1.5).offset(x: x(mark.0))
                    Text(mark.1).font(.system(size: 11)).offset(x: x(mark.0) + 3, y: -1)
                }
            }
        }
        .frame(height: 22)
    }
}

struct SoundTier: View {
    let title: String
    let hint: String
    let files: [URL]
    var isOn: Binding<Bool>?
    var onAdd: () -> Void
    var onDrop: ([URL]) -> Void
    var onPreview: (URL) -> Void
    var onRemove: (URL) -> Void
    var onTest: () -> Void
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let isOn { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.checkbox) }
                Text(title).font(.subheadline.bold())
                Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Test", action: onTest).controlSize(.small)
                Button { onAdd() } label: { Label("Add Sound…", systemImage: "plus") }.controlSize(.small)
            }
            if files.isEmpty {
                Text("No sounds: only the voice line will play (if voice lines are on)").font(.caption).foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            ForEach(files, id: \.self) { url in
                HStack {
                    Button { onPreview(url) } label: { Image(systemName: "play.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Preview")
                    Text(url.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { onRemove(url) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Move to Trash")
                }
                .font(.callout)
            }
        }
        .padding(10)
        .opacity(isOn?.wrappedValue == false ? 0.55 : 1)
        .background(RoundedRectangle(cornerRadius: 8).fill(targeted ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(targeted ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [5])))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            let group = DispatchGroup()
            var urls: [URL] = []
            for p in providers {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { urls.append(url) } }
                    group.leave()
                }
            }
            group.notify(queue: .main) { onDrop(urls) }
            return true
        }
    }
}
