import AppKit

/// The level indicator for edge sliders. Writing volume and brightness directly
/// does not show the macOS indicator, so the app draws its own.
final class LevelHUD {
    static let shared = LevelHUD()

    private static let size = NSSize(width: 220, height: 56)
    private var panel: NSPanel?
    private let icon = NSImageView()
    private let track = NSView()
    private let fill = NSView()
    private let percent = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private var hideTimer: Timer?
    private var visible = false

    /// Main thread. Shows or updates the indicator; it hides itself 1.0 s after the last call.
    func show(symbolName: String, title: String, value: Double) {
        let level = value.isFinite ? min(1, max(0, value)) : 0
        prepare(symbolName: symbolName, description: title)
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

    private func build() {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.alphaValue = 0

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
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
                panel.setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.minY + 120))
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
