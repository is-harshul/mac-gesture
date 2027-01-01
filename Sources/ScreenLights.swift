import AppKit

/// The window behind the edge drop and the corner swell: borderless,
/// click-through, never key, on every Space and over full-screen apps.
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
        let view = NSView()
        view.wantsLayer = true
        contentView = view
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private func screenUnderPointer() -> NSScreen? {
    let point = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
}

/// A damped spring, stepped once per display frame. A little under-damped,
/// so shapes overshoot and settle the way liquid does.
struct LiquidSpring {
    var value = 0.0
    var velocity = 0.0
    var target = 0.0
    var stiffness = 340.0
    var damping = 22.0

    mutating func step(_ dt: Double) {
        // Small sub-steps keep a stiff spring stable on a slow frame.
        var remaining = dt
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            let acceleration = stiffness * (target - value) - damping * velocity
            velocity += acceleration * h
            value += velocity * h
            remaining -= h
        }
    }

    var isSettled: Bool { abs(target - value) < 0.002 && abs(velocity) < 0.02 }
}

/// Calls back once per display frame while something is moving.
private final class FrameTicker {
    private var timer: Timer?
    private var last = 0.0
    private let tick: (Double) -> Bool

    /// `tick` gets the frame's duration and returns false when nothing moves any more.
    init(_ tick: @escaping (Double) -> Bool) { self.tick = tick }

    func start() {
        guard timer == nil else { return }
        last = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.fire() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, max(0.001, now - last))
        last = now
        if !tick(dt) { timer?.invalidate(); timer = nil }
    }
}

// MARK: - Glow

/// The soft light around the edge drop and the corner swell: a colour from
/// the light palette, or none.
enum NudgeGlow {
    static let defaultsKey = "nudgeGlow"
    static let offValue = "off"

    /// nil when the glow is off.
    static var colour: LightColour? {
        get {
            let raw = defaults.string(forKey: defaultsKey) ?? LightColour.white.rawValue
            return raw == offValue ? nil : LightColour(rawValue: raw) ?? .white
        }
        set { defaults.set(newValue?.rawValue ?? offValue, forKey: defaultsKey) }
    }

    /// Softens a shape's outline into light with two shadows in the glow
    /// colour: a close rim and a wide, faint halo that blends into the screen.
    static func apply(rim: CAShapeLayer, halo: CAShapeLayer, path: CGPath?, strength: CGFloat, at fraction: Double) {
        guard let colour, let path, strength > 0.01 else {
            rim.shadowOpacity = 0
            halo.shadowOpacity = 0
            return
        }
        let tint = colour.colour(at: fraction).cgColor
        for (layer, radius, opacity) in [(rim, 9.0, 0.9), (halo, 26.0, 1.0)] {
            layer.path = path
            layer.shadowColor = tint
            layer.shadowOffset = .zero
            layer.shadowRadius = radius
            layer.shadowOpacity = Float(min(1, strength) * opacity)
            layer.shadowPath = path
        }
    }
}

// MARK: - Edge drop

enum ScreenEdge {
    case left, right, top, bottom
    var isVertical: Bool { self == .left || self == .right }

    init?(_ region: GestureRegion) {
        switch region {
        case .left: self = .left
        case .right: self = .right
        case .top, .topLeft, .topRight: self = .top
        case .bottom: self = .bottom
        case .none: return nil
        }
    }

    init?(_ region: TapRegion) {
        switch region {
        case .left: self = .left
        case .right: self = .right
        case .top: self = .top
        case .bottom: self = .bottom
        default: return nil
        }
    }
}

/// While an edge slide adjusts something, the screen's black bezel pulls in
/// from the matching edge as a drop, like a waterdrop camera notch, joined to
/// the edge by smooth fillets. It rides along with the finger, trails a longer
/// tail the faster you move, and melts back into the edge when you lift.
/// A tap on an edge answers in the same place: a small bead on the first tap,
/// a bouncing drop with the action's icon for a double-tap, and a slow, full
/// swell for tap and hold. A soft light in the glow colour surrounds it.
final class EdgeDroplet {
    static let shared = EdgeDroplet()
    static let defaultsKey = "edgeDroplet"
    /// The strip the drop and its light live in, measured from the screen edge.
    private static let strip: CGFloat = 96
    /// At rest: the drop's round end, how far it reaches in, and the fillets joining it to the edge.
    private static let radius: CGFloat = 13
    private static let reach: CGFloat = 21
    private static let fillet: CGFloat = 15

    private var window: OverlayWindow?
    private let halo = CAShapeLayer()
    private let glow = CAShapeLayer()
    private let shape = CAShapeLayer()
    private let icon = CALayer()
    private lazy var ticker = FrameTicker { [weak self] dt in self?.tick(dt) ?? false }

    /// A slide is steering the drop.
    private var active = false
    private var edge = ScreenEdge.left
    private var screen = NSRect.zero
    private var grow = LiquidSpring(stiffness: 260, damping: 17)
    /// The drop's centre along the edge (smoothed) and the finger's target.
    private var position: CGFloat = 0
    private var target: CGFloat = 0
    private var direction: CGFloat = 1
    private var stretch: CGFloat = 0
    private var showsIcon = false
    private var draining: DispatchWorkItem?

    var enabled: Bool {
        get { defaults.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }

    /// Main thread, every touch frame of an accepted slide. `along` is the
    /// finger's 0…1 place along that edge of the trackpad (up, or rightward).
    func update(edge: ScreenEdge, along: Double) {
        guard enabled, along.isFinite else { return }
        let starting = !active || edge != self.edge
        if starting {
            guard let screen = screenUnderPointer() else { return }
            prepare(on: screen.frame, edge: edge)
            draining?.cancel()
            showsIcon = false
        }
        target = point(along)
        if starting {
            active = true
            position = target
            grow.target = 1
            window?.orderFrontRegardless()
            ticker.start()
        }
    }

    func end() {
        guard active else { return }
        active = false
        grow.target = 0
        ticker.start()
    }

    /// The first tap of a double-tap or of tap and hold: a small bead that
    /// drains unless the second touch follows.
    func ping(edge: ScreenEdge, along: Double) {
        guard enabled, !active, pulse(edge: edge, along: along) else { return }
        showsIcon = false
        grow.target = 0.45
        drain(after: 0.32)
    }

    /// The action ran. A double-tap lands with a bounce; tap and hold swells
    /// slowly and stays a little longer.
    func fire(edge: ScreenEdge, along: Double, gesture: TapGesture, symbolName: String) {
        guard enabled, !active, pulse(edge: edge, along: along) else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.contents = image
        icon.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        showsIcon = image != nil
        switch gesture {
        case .doubleTap:
            grow.stiffness = 320
            grow.damping = 13
            grow.target = 1.35
            grow.velocity += 6
            drain(after: 0.95)
        case .tapHold:
            grow.stiffness = 110
            grow.damping = 16
            grow.target = 1.5
            drain(after: 1.3)
        }
    }

    /// Places a tap's drop; false when there is no screen or a slide owns the drop.
    private func pulse(edge: ScreenEdge, along: Double) -> Bool {
        guard along.isFinite, let screen = screenUnderPointer() else { return false }
        let fresh = window?.isVisible != true || edge != self.edge || screen.frame != self.screen
        prepare(on: screen.frame, edge: edge)
        target = point(along)
        if fresh { position = target }
        stretch = 0
        window?.orderFrontRegardless()
        ticker.start()
        return true
    }

    private func drain(after delay: TimeInterval) {
        draining?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.active else { return }
            self.grow.stiffness = 260
            self.grow.damping = 17
            self.grow.target = 0
            self.ticker.start()
        }
        draining = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 0…1 along the edge to points along the window's long side.
    private func point(_ along: Double) -> CGFloat {
        let length = edge.isVertical ? screen.height : screen.width
        return CGFloat(min(1, max(0, along))) * length
    }

    private func prepare(on frame: NSRect, edge: ScreenEdge) {
        // Still draining from the last slide on this edge: grow back from where it is.
        let continuing = window?.isVisible == true && edge == self.edge && frame == screen
        screen = frame
        self.edge = edge
        let window = self.window ?? makeWindow()
        self.window = window
        let strip = Self.strip
        let rect: NSRect
        switch edge {
        case .left: rect = NSRect(x: frame.minX, y: frame.minY, width: strip, height: frame.height)
        case .right: rect = NSRect(x: frame.maxX - strip, y: frame.minY, width: strip, height: frame.height)
        case .bottom: rect = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: strip)
        case .top: rect = NSRect(x: frame.minX, y: frame.maxY - strip, width: frame.width, height: strip)
        }
        if window.frame != rect { window.setFrame(rect, display: false) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [halo, glow, shape] { layer.frame = CGRect(origin: .zero, size: rect.size) }
        CATransaction.commit()
        if !continuing {
            grow = LiquidSpring(stiffness: 260, damping: 17)
            stretch = 0
        }
    }

    private func tick(_ dt: Double) -> Bool {
        let previous = position
        // About 45 ms to close most of the gap: close behind the finger, never jittery.
        position += (target - position) * CGFloat(1 - exp(-dt / 0.045))
        let moved = position - previous
        if abs(moved) > 0.05 { direction = moved > 0 ? 1 : -1 }
        let speed = abs(moved) / CGFloat(dt)
        let wanted = active ? min(1.6, speed / 700) : 0
        // Draws out quickly, gathers back a little slower.
        stretch += (wanted - stretch) * CGFloat(1 - exp(-dt / (wanted > stretch ? 0.05 : 0.16)))
        grow.step(dt)
        draw()
        if !active && grow.target == 0 && grow.isSettled && grow.value < 0.01 {
            window?.orderOut(nil)
            return false
        }
        return true
    }

    /// Edge space (x = depth from the edge, y = along it) to the window's layer space.
    private var toWindow: CGAffineTransform {
        let strip = Self.strip
        switch edge {
        case .left: return .identity
        case .right: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: strip, ty: 0)
        case .bottom: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .top: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: strip)
        }
    }

    private func draw() {
        let g = CGFloat(max(0, grow.value))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard g > 0.01 else {
            shape.path = nil
            NudgeGlow.apply(rim: glow, halo: halo, path: nil, strength: 0, at: 0)
            icon.opacity = 0
            return
        }
        let local = Self.notch(center: position, radius: Self.radius * g,
                               reach: Self.reach * g * (1 - 0.2 * stretch), fillet: Self.fillet * g,
                               lead: 1 - 0.12 * stretch, trail: 1 + stretch, direction: direction)
        var place = toWindow
        let path = local.copy(using: &place)
        shape.path = path
        let length = edge.isVertical ? screen.height : screen.width
        NudgeGlow.apply(rim: glow, halo: halo, path: path, strength: min(1, g), at: length > 0 ? Double(position / length) : 0.5)

        // The icon surfaces in the drop's round end once it is nearly full, and sinks first.
        let visible = showsIcon ? min(1, max(0, (g - 0.85) / 0.35)) : 0
        let size: CGFloat = 16
        icon.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        icon.position = CGPoint(x: Self.reach * g - Self.radius * g, y: position).applying(place)
        icon.opacity = Float(visible)
        icon.transform = CATransform3DMakeScale(0.6 + 0.4 * visible, 0.6 + 0.4 * visible, 1)
    }

    /// The drop's outline, flush with the edge at x = 0 and reaching in along +x.
    /// A round end of `radius` whose outer point is `reach` from the edge, joined
    /// to the edge by concave fillets; the side toward `direction` is scaled by
    /// `lead` and the other by `trail`, so a moving drop leaves a tail behind.
    static func notch(center: CGFloat, radius r: CGFloat, reach: CGFloat, fillet f: CGFloat,
                      lead: CGFloat, trail: CGFloat, direction: CGFloat) -> CGPath {
        let c = reach - r                                                  // round end's centre, from the edge
        let span = sqrt(max(0, (r + f) * (r + f) - (c - f) * (c - f)))     // to each fillet's centre, along the edge
        let joint = span * r / (r + f)                                     // where a fillet meets the round end
        func depth(_ offset: CGFloat) -> CGFloat {
            let d = abs(offset)
            if d <= joint { return c + sqrt(max(0, r * r - d * d)) }
            let e = span - d
            return max(0, f - sqrt(max(0, f * f - e * e)))
        }
        func scale(_ offset: CGFloat) -> CGFloat { offset * direction > 0 ? lead : trail }
        let path = CGMutablePath()
        let samples = 48
        path.move(to: CGPoint(x: -2, y: center - span * scale(-span)))
        for i in 0...samples {
            let offset = -span + 2 * span * CGFloat(i) / CGFloat(samples)
            path.addLine(to: CGPoint(x: depth(offset), y: center + offset * scale(offset)))
        }
        path.addLine(to: CGPoint(x: -2, y: center + span * scale(span)))
        path.closeSubpath()
        return path
    }

    private func makeWindow() -> OverlayWindow {
        let window = OverlayWindow(contentRect: NSRect(x: 0, y: 0, width: Self.strip, height: 100))
        for layer in [halo, glow, shape] {
            layer.fillColor = NSColor.black.cgColor
            window.contentView?.layer?.addSublayer(layer)
        }
        icon.contentsGravity = .resizeAspect
        window.contentView?.layer?.addSublayer(icon)
        return window
    }
}

// MARK: - Corner swell

/// The screen's black corner swells inward like a bead of liquid: a little on
/// the first tap of a double-tap, fully on the second, with the action's icon
/// surfacing in it, then drains back into the corner.
final class CornerSwell {
    static let shared = CornerSwell()
    private static let size: CGFloat = 180
    /// How far along the diagonal the swell's edge reaches when fully grown.
    private static let bulge: CGFloat = 46

    private var window: OverlayWindow?
    private let halo = CAShapeLayer()
    private let glow = CAShapeLayer()
    private let shape = CAShapeLayer()
    private let icon = CALayer()
    private lazy var ticker = FrameTicker { [weak self] dt in self?.tick(dt) ?? false }
    private var swell = LiquidSpring(stiffness: 300, damping: 16)
    private var corner: Corner = .topLeftCorner
    private var showsIcon = false
    private var draining: DispatchWorkItem?

    /// The first tap: a small swell that drains unless the second tap follows.
    func ping(_ corner: Corner) {
        present(corner)
        showsIcon = false
        swell.target = 0.4
        drain(after: 0.3)
    }

    /// The action ran.
    func fire(_ corner: Corner, symbolName: String) {
        present(corner)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.contents = image
        icon.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        showsIcon = image != nil
        swell.target = 1
        // A kick of extra speed, so it lands with a wobble.
        swell.velocity += 4
        drain(after: 1.0)
    }

    private func drain(after delay: TimeInterval) {
        draining?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.swell.target = 0
            self?.ticker.start()
        }
        draining = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        ticker.start()
    }

    private func present(_ corner: Corner) {
        guard let screen = screenUnderPointer() else { return }
        let window = self.window ?? makeWindow()
        self.window = window
        if corner != self.corner || !window.isVisible {
            swell = LiquidSpring(stiffness: 300, damping: 16)
            self.corner = corner
        }
        let frame = screen.frame, size = Self.size
        let rect = NSRect(x: corner.isLeft ? frame.minX : frame.maxX - size,
                          y: corner.isTop ? frame.maxY - size : frame.minY, width: size, height: size)
        if window.frame != rect { window.setFrame(rect, display: false) }
        window.orderFrontRegardless()
    }

    private func tick(_ dt: Double) -> Bool {
        swell.step(dt)
        draw()
        if swell.target == 0 && swell.isSettled {
            window?.orderOut(nil)
            return false
        }
        return true
    }

    private func draw() {
        let s = CGFloat(max(0, swell.value))
        let m = Self.bulge * s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard m > 0.5 else {
            shape.path = nil
            NudgeGlow.apply(rim: glow, halo: halo, path: nil, strength: 0, at: 0)
            icon.opacity = 0
            return
        }
        // In corner space: the corner at the origin, both edges along the axes.
        let length = m * 2.5, handle = m * 0.6
        let tip = CGPoint(x: m, y: m)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -2, y: -2))
        path.addLine(to: CGPoint(x: length, y: -2))
        path.addLine(to: CGPoint(x: length, y: 0))
        path.addCurve(to: tip, control1: CGPoint(x: length * 0.5, y: 0), control2: CGPoint(x: m + handle, y: m - handle))
        path.addCurve(to: CGPoint(x: 0, y: length), control1: CGPoint(x: m - handle, y: m + handle), control2: CGPoint(x: 0, y: length * 0.5))
        path.addLine(to: CGPoint(x: -2, y: length))
        path.closeSubpath()
        var place = toScreen
        let placed = path.copy(using: &place)
        shape.path = placed
        NudgeGlow.apply(rim: glow, halo: halo, path: placed, strength: s, at: corner.isLeft ? 0.2 : 0.8)

        // The icon surfaces once the swell is nearly full, and sinks first.
        let iconSize: CGFloat = 16
        icon.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        icon.position = CGPoint(x: m * 0.5, y: m * 0.5).applying(place)
        let visible = showsIcon ? min(1, max(0, (s - 0.65) / 0.3)) : 0
        icon.opacity = Float(visible)
        icon.transform = CATransform3DMakeScale(0.6 + 0.4 * visible, 0.6 + 0.4 * visible, 1)
    }

    /// Corner space to the window's layer space, which has y growing upward.
    private var toScreen: CGAffineTransform {
        let size = Self.size
        var t = CGAffineTransform.identity
        if !corner.isLeft { t = t.translatedBy(x: size, y: 0).scaledBy(x: -1, y: 1) }
        if corner.isTop { t = t.translatedBy(x: 0, y: size).scaledBy(x: 1, y: -1) }
        return t
    }

    private func makeWindow() -> OverlayWindow {
        let window = OverlayWindow(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        for layer in [halo, glow, shape] {
            layer.frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
            layer.fillColor = NSColor.black.cgColor
            window.contentView?.layer?.addSublayer(layer)
        }
        icon.contentsGravity = .resizeAspect
        window.contentView?.layer?.addSublayer(icon)
        return window
    }
}
