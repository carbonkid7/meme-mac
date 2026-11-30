# ⊑ Meme Mac ⊒

A menu-bar app that turns your MacBook's hidden accelerometer into a meme soundboard.
Tap it and it says "bruh". Slap it and it screams. Triple-tap for an airhorn combo.

## Run
```
./build.sh --install     # builds and copies to ~/Applications
open ~/Applications/"Meme Mac.app"
```
Look for 👋 in the menu bar (the number shows today's taps).

## Turning it on and off
- **⌃⌥⌘M** (Control-Option-Command-M) toggles it from anywhere.
- Click the menu-bar icon → Turn Off / Snooze 15 min / Snooze 1 hour.
- **Control Panel…** (menu-bar icon, or open the app again) has the big on/off switch and everything else.

Menu-bar icon: 👋 on · 😴 off · 💤 snoozed · 🧳 paused because the Mac is moving.

## Control panel
- Tap levels: as many as 8 levels. Each one has its own name, emoji, exact minimum (g) with ±0.01 steppers, mute and sounds. **Add Level** adds a stronger one; ⊖ removes one. There's also calibration mode and a live meter with every level marked.
- Smart guards: pause while the Mac is moving (lifting, tilting, carrying) and ignore typing/clicks.
- Voice lines, screen flash, combo, volume.
- When this window closes: **Keep running in the background** (default; stays in the menu bar) or quit completely. Launch at login.
- Sound effects: **Add Sound…**, drag files in, ▶ preview, 🗑 remove (goes to Trash) for each level and the combo.
- Mac events: sounds when the charger is plugged in 🔌 or unplugged 🪫, when the battery drops to 20% 😵, when it's fully charged 🔋, or when the Mac wakes ☀️ (off by default). Each has its own toggle and sounds and follows the main on/off switch.
- Opening the app shows the panel. When it starts at login, it stays quietly in the menu bar.

## Tune it
```
"build/Meme Mac.app/Contents/MacOS/MemeMac" --meter
```
Prints every hit with its strength in g. Default levels: light ≥ 0.12g, medium ≥ 0.22g, hard ≥ 0.42g. Taps while you type or click are ignored unless they are hard slaps.
Set each level exactly in the control panel (Tap levels), or use Calibrate… to measure your taps and click a hit to make it a level’s minimum. `--meter --all` shows every jolt ≥ 0.04g.

## Your own meme sounds (folder)
The control panel manages these, or **Open Sounds Folder** opens `~/Library/Application Support/MemeMac/Sounds/` with one folder per tap level (`light`, `medium`, `hard`, `level-…` for ones you add), plus `combo`, `plug-in`, `unplug`, `battery-low`, `fully-charged` and `wake`.
Drop any .mp3/.wav/.m4a in a folder; one is picked at random per hit. Delete the bundled synth sounds if you want only yours.

## How it works
- `SensorReader.swift`: wakes the `AppleSPUHIDDriver` sensor hub and reads the `accel` HID device (usage page 0xFF00, usage 3) at ~800 Hz. Undocumented, so a macOS update could break it.
- `TapDetector.swift`: removes gravity with a low-pass filter, grabs the peak jolt in a 40 ms window, classifies it, detects triple-tap combos, and ignores the speakers' own vibration.
- `SoundBoard.swift`: random sound per tier, plus spoken voice lines. Default sounds are synthesized.
- `PowerMonitor.swift`: watches the power adapter and battery level through IOKit power-source notifications (no permissions needed).
- `MemeOverlay.swift`: click-through full-screen meme text flash with a shake on hard hits.
