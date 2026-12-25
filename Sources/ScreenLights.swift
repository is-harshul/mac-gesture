// Portions adapted from Kinara (https://github.com/0x1p0/kinara), MIT License, Copyright (c) 2026 0x1p0.
import AppKit
import SwiftUI

/// The window behind every screen light: borderless, click-through, never key,
/// on every Space and over full-screen apps.
final class OverlayWindow: NSWindow {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private func screenUnderPointer() -> NSScreen? {
    let point = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
}

// MARK: - Edge droplet

/// While an edge slide adjusts something, a drop of light rests against the
/// matching screen edge at the finger's height. It follows the finger, draws
/// out into a teardrop in the direction of travel, and gathers back into a
/// bead when the finger pauses. Core Animation only; reshaped, never redrawn
/// by AppKit.
final class EdgeDroplet {
    static let shared = EdgeDroplet()
    static let defaultsKey = "edgeDroplet"
    /// The strip the drop lives in, measured from the screen edge.
    private static let depth: CGFloat = 44
    /// The bead's radius, and how far the tail can stretch behind it.
    private static let radius: CGFloat = 5
    private static let maximumTail: CGFloat = 150

    private var window: OverlayWindow?
    private let root = CALayer()
    private let glow = CAShapeLayer()
    private let body = CAGradientLayer()
    private let bodyMask = CAShapeLayer()
    private let core = CAGradientLayer()
    private let coreMask = CAShapeLayer()

    private var shown = false
    private var left = true
    private var area = NSRect.zero
    /// The drop's head on screen (smoothed), the finger's last target, and the tail length.
    private var head: CGFloat = 0
    private var target: CGFloat = 0
    private var tail: CGFloat = 0
    private var direction: CGFloat = 1
    private var lastUpdate = 0.0
    private var settleTimer: Timer?

    var enabled: Bool {
        get { defaults.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }

    /// Main thread, every touch frame of an accepted slide. `along` is the
    /// finger's 0…1 height on the trackpad.
    func update(left: Bool, along: Double, tint: NSColor) {
        guard enabled, along.isFinite else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !shown {
            guard let screen = screenUnderPointer() else { return }
            begin(on: screen.visibleFrame, left: left, tint: tint)
        }
        target = area.minY + CGFloat(min(1, max(0, along))) * area.height
        if !shown {
            head = target
            tail = 0
            shown = true
            show()
        }
        step(at: now)
        startSettling()
    }

    func end() {
        guard shown, let window else { return }
        shown = false
        settleTimer?.invalidate()
        settleTimer = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.4
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // A new slide may have started during the fade; then it stays.
            guard self?.shown == false else { return }
            window.orderOut(nil)
        })
    }

    // MARK: Motion

    /// The head eases toward the finger; the tail grows with speed and drains
    /// away when the finger stops, as a real drop would.
    private func step(at now: Double) {
        let dt = lastUpdate == 0 ? 1.0 / 120 : min(0.05, max(0.001, now - lastUpdate))
        lastUpdate = now
        let previous = head
        // Critically damped-ish follow: about 40 ms to close most of the gap.
        let follow = 1 - exp(-dt / 0.04)
        head += (target - head) * follow
        let moved = head - previous
        if abs(moved) > 0.05 { direction = moved > 0 ? 1 : -1 }
        let speed = abs(moved) / CGFloat(dt)           // points per second
        let wanted = min(Self.maximumTail, speed * 0.09)
        // Stretch quickly, relax slowly.
        let rate: Double = wanted > tail ? 0.03 : 0.12
        tail += (wanted - tail) * CGFloat(1 - exp(-dt / rate))
        draw()
    }

    /// Frames stop arriving while the finger rests; keep easing so the drop
    /// still gathers itself into a bead.
    private func startSettling() {
        guard settleTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self, self.shown else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastUpdate > 1.0 / 90 else { return }
            self.step(at: now)
            if self.tail < 0.3, abs(self.target - self.head) < 0.3 {
                self.settleTimer?.invalidate()
                self.settleTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    // MARK: Drawing

    private func begin(on frame: NSRect, left: Bool, tint: NSColor) {
        area = frame
        self.left = left
        lastUpdate = 0
        let window = self.window ?? makeWindow()
        self.window = window
        let rect = NSRect(x: left ? frame.minX : frame.maxX - Self.depth, y: frame.minY, width: Self.depth, height: frame.height)
        window.setFrame(rect, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: rect.size)
        let color = tint.usingColorSpace(.sRGB) ?? .systemBlue
        glow.fillColor = color.withAlphaComponent(0.55).cgColor
        glow.shadowColor = color.cgColor
        body.colors = [color.cgColor, color.withAlphaComponent(0.55).cgColor, color.withAlphaComponent(0).cgColor]
        core.colors = [NSColor.white.withAlphaComponent(0.95).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        CATransaction.commit()
    }

    private func show() {
        guard let window else { return }
        draw()
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 1
        }
    }

    private func draw() {
        let r = Self.radius
        // A drop resting on the glass just inside the bezel.
        let x = left ? r + 3 : Self.depth - r - 3
        let y = head - area.minY
        let length = max(0, tail)
        let bounds = root.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.path = Self.teardrop(x: x, headY: y, radius: r + 1.5, tail: length * 0.9, direction: direction)
        bodyMask.path = Self.teardrop(x: x, headY: y, radius: r, tail: length, direction: direction)
        coreMask.path = Self.teardrop(x: x, headY: y + direction * r * 0.25, radius: r * 0.42, tail: length * 0.6, direction: direction)
        // The gradients run from the head (bright) back along the tail (clear).
        for layer in [body, core] {
            layer.frame = bounds
            let headPoint = (y + direction * r) / max(1, bounds.height)
            let tailPoint = (y - direction * (length + r)) / max(1, bounds.height)
            layer.startPoint = CGPoint(x: 0.5, y: headPoint)
            layer.endPoint = CGPoint(x: 0.5, y: tailPoint == headPoint ? headPoint - 0.01 : tailPoint)
        }
        body.locations = [0, 0.35, 1]
        CATransaction.commit()
    }

    /// A round head at `headY` with a tail tapering to a point behind it
    /// (`direction` +1 = moving up, in layer coordinates where y grows upward).
    static func teardrop(x: CGFloat, headY: CGFloat, radius r: CGFloat, tail: CGFloat, direction d: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard tail > 0.5 else {
            path.addEllipse(in: CGRect(x: x - r, y: headY - r, width: r * 2, height: r * 2))
            return path
        }
        let tip = CGPoint(x: x, y: headY - d * (r + tail))
        // A short tail keeps the bead round (0.55 r is a circle's quarter);
        // a long one draws the sides out into a teardrop.
        let shoulder = min(r * 1.6, r * 0.55 + tail * 0.5)
        // From the tip, up one side, round the head, and back down the other side.
        path.move(to: tip)
        path.addCurve(to: CGPoint(x: x - r, y: headY),
                      control1: CGPoint(x: x - r * 0.15, y: headY - d * (r + tail * 0.55)),
                      control2: CGPoint(x: x - r, y: headY - d * shoulder))
        path.addArc(center: CGPoint(x: x, y: headY), radius: r, startAngle: .pi, endAngle: 0, clockwise: d > 0)
        path.addCurve(to: tip,
                      control1: CGPoint(x: x + r, y: headY - d * shoulder),
                      control2: CGPoint(x: x + r * 0.15, y: headY - d * (r + tail * 0.55)))
        path.closeSubpath()
        return path
    }

    private func makeWindow() -> OverlayWindow {
        let window = OverlayWindow(contentRect: NSRect(x: 0, y: 0, width: Self.depth, height: 100))
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
        glow.shadowOpacity = 1
        glow.shadowRadius = 9
        glow.shadowOffset = .zero
        body.mask = bodyMask
        core.mask = coreMask
        root.addSublayer(glow)
        root.addSublayer(body)
        root.addSublayer(core)
        view.layer?.addSublayer(root)
        return window
    }
}

// MARK: - Corner light

/// A line of light hugging the screen corner that matches the trackpad corner,
/// running out from the corner and fading. Faint and short for the first tap of
/// a double-tap, bright when the action fires.
final class CornerLight {
    static let shared = CornerLight()
    /// How far the light runs along each edge from the corner.
    static let reach: CGFloat = 150
    let model = CornerLightModel()
    private var window: OverlayWindow?
    private var work: [DispatchWorkItem] = []
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func flash(_ corner: Corner, strength: Double, spread: Double) {
        present(corner)
        model.spread = reduceMotion ? spread : 0
        withAnimation(.easeOut(duration: 0.1)) { model.intensity = strength }
        if !reduceMotion { withAnimation(.easeOut(duration: 0.32)) { model.spread = spread } }
        schedule(after: 0.22) { [weak self] in withAnimation(.easeIn(duration: 0.55)) { self?.model.intensity = 0 } }
        schedule(after: 0.85) { [weak self] in self?.window?.orderOut(nil) }
    }

    private func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) {
        let item = DispatchWorkItem(block: action)
        work.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func present(_ corner: Corner) {
        work.forEach { $0.cancel() }
        work.removeAll()
        guard let screen = screenUnderPointer() else { return }
        let window = self.window ?? makeWindow()
        if model.corner != corner {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) {
                model.corner = corner
                model.intensity = 0
                model.spread = 0
            }
        }
        let square = Self.reach + 12, frame = screen.frame
        let x = corner.isLeft ? frame.minX : frame.maxX - square
        let y = corner.isTop ? frame.maxY - square : frame.minY
        window.setFrame(NSRect(x: x, y: y, width: square, height: square), display: false)
        window.orderFrontRegardless()
    }

    private func makeWindow() -> OverlayWindow {
        let window = OverlayWindow(contentRect: .zero)
        window.contentView = NSHostingView(rootView: CornerLightView(model: model))
        self.window = window
        return window
    }
}

final class CornerLightModel: ObservableObject {
    @Published var corner: Corner = .topRightCorner
    @Published var intensity = 0.0
    /// How far the light has run out from the corner, 0…1.
    @Published var spread = 0.0
}

/// From one edge, around the screen's rounded corner, to the other, with the
/// corner exactly halfway: trimming outward from 0.5 runs the light out from it.
private struct CornerLightShape: Shape {
    let corner: Corner
    static let inset: CGFloat = 3.5
    static let cornerRadius: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let i = Self.inset
        // SwiftUI coordinates: y grows downward.
        let cornerX = corner.isLeft ? rect.minX + i : rect.maxX - i
        let cornerY = corner.isTop ? rect.minY + i : rect.maxY - i
        let farX = corner.isLeft ? rect.maxX : rect.minX
        let farY = corner.isTop ? rect.maxY : rect.minY
        var path = Path()
        path.move(to: CGPoint(x: farX, y: cornerY))
        path.addArc(tangent1End: CGPoint(x: cornerX, y: cornerY), tangent2End: CGPoint(x: cornerX, y: farY), radius: Self.cornerRadius)
        path.addLine(to: CGPoint(x: cornerX, y: farY))
        return path
    }
}

private struct CornerLightView: View {
    @ObservedObject var model: CornerLightModel

    var body: some View {
        let shape = CornerLightShape(corner: model.corner)
        let half = model.spread / 2
        let trimmed = shape.trim(from: 0.5 - half, to: 0.5 + half)
        let accent = Color.accentColor
        let fading = { (color: Color) in
            RadialGradient(colors: [color, color.opacity(0.75), color.opacity(0)],
                           center: model.corner.unitPoint, startRadius: 0, endRadius: CornerLight.reach)
        }
        let style = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        // A tube of light: dark rim, coloured body, white-hot core.
        ZStack {
            trimmed.stroke(fading(accent.opacity(0.6)), style: style(5))
                .shadow(color: accent.opacity(0.95), radius: 8)
                .shadow(color: accent.opacity(0.5), radius: 16)
            trimmed.stroke(fading(accent), style: style(3.2))
            trimmed.stroke(fading(.white), style: style(1.6))
        }
        .opacity(model.intensity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
