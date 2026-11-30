import AppKit
import QuartzCore

/// Full-screen, click-through flash of meme text.
final class MemeOverlay {
    private var panel: NSPanel?
    private var closeWork: DispatchWorkItem?

    struct Style {
        var size: CGFloat
        var color: NSColor
        var tint: NSColor? = nil
        var shake = false
        var hold: Double = 1.1

        /// Tap levels scale with rank: 0 = lowest level, 1 = highest.
        static func rank(_ r: Double) -> Style {
            let color: NSColor = r >= 1 ? .systemRed : r >= 0.67 ? .systemOrange : r >= 0.34 ? .systemYellow : .white
            return Style(size: 90 + 90 * r, color: color,
                         tint: r >= 0.67 ? NSColor.systemRed.withAlphaComponent(0.1 + 0.18 * r) : nil,
                         shake: r >= 0.67, hold: r < 0.34 ? 0.6 : 1.1)
        }
        static let combo = Style(size: 160, color: .systemOrange, tint: NSColor.systemOrange.withAlphaComponent(0.18), shake: true)
        static let event = Style(size: 110, color: .systemGreen, hold: 1.3)
        static let notice = Style(size: 90, color: .white, hold: 0.6)
    }

    static func texts(rank r: Double, levelCount: Int) -> [String] {
        if r >= 1 && levelCount >= 4 { return ["☢️ NUCLEAR", "CRITICAL\nHIT", "🚨 911 🚨", "R.I.P. MAC"] }
        if r >= 0.67 { return ["EMOTIONAL\nDAMAGE", "😱 AAAAH", "WHY??", "💀💀💀", "CALL 911"] }
        if r >= 0.34 { return ["OUCH 😤", "RUDE", "💥 BONK", "😠 HEY!"] }
        return ["bruh", "👉😐", "hey.", "boop", "🤨"]
    }
    static let comboTexts = ["C-C-COMBO! 🔥", "COMBO x3", "🔥🔥🔥"]
    static func texts(_ e: MacEvent) -> [String] {
        switch e {
        case .pluggedIn: ["⚡️ YUMMY\nPOWER", "🔌 NOM NOM", "⚡️⚡️⚡️"]
        case .unplugged: ["🪫 HEY!\nI WAS EATING", "NOOOO 😭", "WHO TOOK\nMY CHARGER"]
        case .batteryLow: ["😵 FEED ME", "🪫 DYING…", "SOS 🆘"]
        case .fullyCharged: ["🔋 100%\nBABY", "I'M FULL 😌", "FULLY\nCHARGED ⚡️"]
        case .wake: ["☀️ GM", "I'M UP 🥱", "5 MORE\nMINUTES"]
        }
    }

    func show(texts: [String], style: Style) {
        if let text = texts.randomElement() { show(text: text, style: style) }
    }

    func show(text: String, style st: Style) {
        guard let screen = NSScreen.main else { return }
        closeWork?.cancel()
        panel?.orderOut(nil)

        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        p.contentView = view
        let root = view.layer!
        let (fontSize, color, tint) = (st.size, st.color, st.tint)

        if let tint {
            let flash = CALayer()
            flash.frame = root.bounds
            flash.backgroundColor = tint.cgColor
            root.addSublayer(flash)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.5
            fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
            flash.add(fade, forKey: nil)
        }

        let image = Self.render(text, size: fontSize, color: color)
        let label = CALayer()
        label.contents = image
        label.contentsScale = screen.backingScaleFactor
        label.bounds = CGRect(origin: .zero, size: image.size)
        label.position = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        root.addSublayer(label)

        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.2, 1.15, 0.95, 1.0]
        pop.keyTimes = [0, 0.45, 0.75, 1]
        pop.duration = 0.3
        label.add(pop, forKey: "pop")
        let tilt = CABasicAnimation(keyPath: "transform.rotation.z")
        tilt.fromValue = CGFloat.random(in: -0.25...0.25); tilt.toValue = CGFloat.random(in: -0.08...0.08)
        tilt.duration = 0.3; tilt.fillMode = .forwards; tilt.isRemovedOnCompletion = false
        label.add(tilt, forKey: "tilt")

        if st.shake {
            let shake = CAKeyframeAnimation(keyPath: "position.x")
            let x = root.bounds.midX
            shake.values = [x, x - 40, x + 35, x - 25, x + 15, x - 6, x]
            shake.duration = 0.45
            label.add(shake, forKey: "shake")
        }

        p.alphaValue = 1
        p.orderFrontRegardless()
        panel = p

        let work = DispatchWorkItem { [weak self, weak p] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                p?.animator().alphaValue = 0
            }, completionHandler: {
                p?.orderOut(nil)
                if self?.panel === p { self?.panel = nil }
            })
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + st.hold, execute: work)
    }

    private static func render(_ text: String, size: CGFloat, color: NSColor) -> NSImage {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .black),
            .foregroundColor: color,
            .strokeColor: NSColor.black,
            .strokeWidth: -3.0,
            .shadow: shadow,
            .paragraphStyle: style,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let bounds = str.boundingRect(with: NSSize(width: 2400, height: 1600), options: [.usesLineFragmentOrigin])
        let size = NSSize(width: ceil(bounds.width) + 60, height: ceil(bounds.height) + 60)
        return NSImage(size: size, flipped: false) { rect in
            str.draw(with: rect.insetBy(dx: 30, dy: 30), options: [.usesLineFragmentOrigin])
            return true
        }
    }
}
