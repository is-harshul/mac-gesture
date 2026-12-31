import AppKit

/// The level indicator for edge sliders. Writing volume and brightness directly
/// does not show the macOS indicator, so the app draws its own.
final class LevelHUD {
    static let shared = LevelHUD()

    /// The pill's width comes from Feel's indicator width.
    private var size: NSSize { NSSize(width: min(400, max(160, AppSettings.shared.indicatorWidth)), height: 56) }
    private var panel: NSPanel?
    private let icon = NSImageView()
    private let track = NSView()
    private let fill = NSView()
    private let percent = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private var hideTimer: Timer?
    private var visible = false

    /// Main thread. Shows or updates the indicator; it hides itself 1.0 s after the last call.
    func show(symbolName: String, title: String, value: Double, force: Bool = false) {
        guard force || AppSettings.shared.indicator != .off else { return }
        let level = value.isFinite ? min(1, max(0, value)) : 0
        prepare(symbolName: symbolName, description: title)
        layout()
        track.isHidden = false
        percent.isHidden = false
        message.isHidden = true
        percent.stringValue = "\(Int((level * 100).rounded()))%"
        var frame = track.bounds
        frame.size.width = max(0, frame.width * level)
        fill.frame = frame
        present()
    }

    /// Main thread. Shows a message with no bar, for example "Volume not available".
    func showMessage(symbolName: String, text: String) {
        prepare(symbolName: symbolName, description: text)
        layout()
        track.isHidden = true
        percent.isHidden = true
        message.isHidden = false
        message.stringValue = text
        present()
    }

    private func prepare(symbolName: String, description: String) {
        if panel == nil { build() }
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)
    }

    /// Fits the pieces to the current width.
    private func layout() {
        let size = self.size
        guard let panel, panel.frame.size != size || track.frame.width != size.width - 110 else { return }
        if visible {
            // Grow from the centre while it is on screen.
            panel.setFrame(NSRect(x: panel.frame.midX - size.width / 2, y: panel.frame.minY, width: size.width, height: size.height), display: false)
        } else {
            panel.setContentSize(size)
        }
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        track.frame = NSRect(x: 52, y: 25, width: size.width - 110, height: 6)
        percent.frame = NSRect(x: size.width - 54, y: 19, width: 44, height: 18)
        message.frame = NSRect(x: 52, y: 19, width: size.width - 64, height: 18)
    }

    private func build() {
        let size = self.size
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.alphaValue = 0

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true

        icon.frame = NSRect(x: 16, y: 16, width: 24, height: 24)
        icon.symbolConfiguration = .init(pointSize: 20, weight: .regular)
        icon.contentTintColor = .labelColor

        track.frame = NSRect(x: 52, y: 25, width: 110, height: 6)
        track.wantsLayer = true
        track.layer?.cornerRadius = 3
        track.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
        fill.wantsLayer = true
        fill.layer?.cornerRadius = 3
        fill.layer?.backgroundColor = NSColor.labelColor.cgColor
        track.addSubview(fill)

        percent.frame = NSRect(x: 166, y: 19, width: 44, height: 18)
        percent.alignment = .right
        percent.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        percent.textColor = .labelColor

        message.frame = NSRect(x: 52, y: 19, width: 156, height: 18)
        message.font = .systemFont(ofSize: 13, weight: .medium)
        message.textColor = .labelColor
        message.lineBreakMode = .byTruncatingTail

        for view in [icon, track, percent, message] { effect.addSubview(view) }
        panel.contentView = effect
        self.panel = panel
    }

    private func present() {
        guard let panel else { return }
        // Layer colors don't follow appearance changes on their own.
        panel.contentView?.effectiveAppearance.performAsCurrentDrawingAppearance {
            track.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
            fill.layer?.backgroundColor = NSColor.labelColor.cgColor
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !visible {
            visible = true
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            if let area = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 120))
            }
            panel.orderFrontRegardless()
            if reduceMotion {
                panel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
            }
        }
        hideTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: false) { [weak self] _ in self?.hide() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func hide() {
        guard let panel, visible else { return }
        visible = false
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, !self.visible else { return }
            panel.orderOut(nil)
        }
    }
}
