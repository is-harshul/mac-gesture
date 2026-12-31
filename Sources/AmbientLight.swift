import AppKit

/// The colour of the app's screen lights (ambient light, and later the corner swell).
enum LightColour: String, CaseIterable {
    case accent, purple, pink, orange, green, white, multicolour

    static let defaultsKey = "lightColour"

    var title: String {
        switch self {
        case .accent: return "Accent"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .orange: return "Orange"
        case .green: return "Green"
        case .white: return "White"
        case .multicolour: return "Multicolour"
        }
    }

    /// One colour, or several for multicolour (drawn as a conic swatch in settings).
    var swatch: [NSColor] {
        switch self {
        case .accent: return [.controlAccentColor]
        case .purple: return [.systemPurple]
        case .pink: return [.systemPink]
        case .orange: return [.systemOrange]
        case .green: return [.systemGreen]
        case .white: return [.white]
        case .multicolour: return [.systemPink, .systemPurple, .systemBlue, .systemTeal, .systemGreen, .systemYellow, .systemOrange]
        }
    }

    static var current: LightColour {
        get { defaults.string(forKey: defaultsKey).flatMap(LightColour.init(rawValue:)) ?? .accent }
        set { defaults.set(newValue.rawValue, forKey: defaultsKey) }
    }

    /// The colour at `fraction` (0…1) along the swatch, blending neighbours,
    /// so multicolour shifts hue smoothly along a tail.
    func colour(at fraction: Double) -> NSColor {
        let colours = swatch.map { $0.usingColorSpace(.sRGB) ?? $0 }
        guard colours.count > 1 else { return colours.first ?? .white }
        let position = min(1, max(0, fraction)) * Double(colours.count - 1)
        let index = min(colours.count - 2, Int(position))
        let mix = CGFloat(position - Double(index))
        return colours[index].blended(withFraction: mix, of: colours[index + 1]) ?? colours[index]
    }
}

/// "The light laps your screen's edges until you press a key or click."
/// A soft light runs around every screen's border. All motion is Core
/// Animation, so once started it costs the app next to no CPU.
final class AmbientLight {
    static let shared = AmbientLight()

    private(set) var isRunning = false

    /// One lap of the border, in seconds.
    private static let lapDuration: CFTimeInterval = 4
    /// How much of the perimeter the head and its tail cover.
    private static let tailFraction: CGFloat = 0.3
    /// Slices the tail is drawn in; more is smoother.
    private static let segments = 18
    /// The display's own corner rounding, which the light follows.
    private static let cornerRadius: CGFloat = 10
    /// Keeps the click or key that started the light from stopping it.
    private static let graceAfterStart: TimeInterval = 0.3

    private var windows: [OverlayWindow] = []
    private var monitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var startedAt = 0.0

    func toggle() { isRunning ? stop() : start() }

    /// Shows the light on every screen. Main thread.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        startedAt = ProcessInfo.processInfo.systemUptime
        tearDownWindows()
        buildWindows()
        installMonitors()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isRunning else { return }
            self.tearDownWindows()
            self.buildWindows()
        }
    }

    /// Fades the light out and drops the event monitors. Main thread.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        removeMonitors()
        if let observer = screenObserver { NotificationCenter.default.removeObserver(observer) }
        screenObserver = nil

        // The fading windows are handed off, so a quick restart builds fresh ones beside them.
        let fading = windows
        windows = []
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            fading.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            fading.forEach { $0.orderOut(nil) }
        })
    }

    // MARK: Events

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.userActed()
        }) { monitors.append(global) }
        // The global monitor misses events aimed at our own windows.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.userActed()
            return event
        }) { monitors.append(local) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func userActed() {
        let run = { [weak self] in
            guard let self = self, self.isRunning else { return }
            guard ProcessInfo.processInfo.systemUptime - self.startedAt >= Self.graceAfterStart else { return }
            self.stop()
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
    }

    // MARK: Windows

    private func tearDownWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    private func buildWindows() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let colour = LightColour.current
        for screen in NSScreen.screens {
            let window = OverlayWindow(contentRect: screen.frame)
            window.setFrame(screen.frame, display: false)
            // Ignored by Mission Control and window cycling.
            window.collectionBehavior.insert(.stationary)
            guard let root = window.contentView?.layer else { continue }
            let scale = screen.backingScaleFactor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            let bounds = CGRect(origin: .zero, size: screen.frame.size)
            let light = reduceMotion
                ? Self.breathingBorder(in: bounds, colour: colour, scale: scale)
                : Self.travellingLight(in: bounds, colour: colour, scale: scale)
            root.addSublayer(light)
            CATransaction.commit()

            window.alphaValue = 0
            window.orderFrontRegardless()
            windows.append(window)
        }
        let showing = windows
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            showing.forEach { $0.animator().alphaValue = 1 }
        }
    }

    // MARK: Drawing

    /// The border loop, inset so the bright core sits on the glass edge and
    /// its halo spills inward.
    private static func borderPath(in bounds: CGRect, laps: Int) -> CGPath {
        let inset: CGFloat = 2
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let radius = max(0, cornerRadius - inset)
        let loop = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let path = CGMutablePath()
        for _ in 0..<max(1, laps) { path.addPath(loop) }
        return path
    }

    /// A bright head with a fading tail running round the border. The path
    /// goes round twice and the head runs along the second lap, so the tail
    /// never has to wrap past the path's end and the loop repeats seamlessly.
    private static func travellingLight(in bounds: CGRect, colour: LightColour, scale: CGFloat) -> CALayer {
        let container = CALayer()
        container.frame = bounds
        container.contentsScale = scale
        let path = borderPath(in: bounds, laps: 2)
        // In units of the doubled path: a lap is 0.5.
        let tail = tailFraction / 2
        let slice = tail / CGFloat(segments)
        let begin = CACurrentMediaTime()

        container.shadowColor = colour.colour(at: 0).cgColor
        container.shadowOpacity = 0.9
        container.shadowRadius = 9
        container.shadowOffset = .zero

        for i in 0..<segments {
            // 0 at the head, 1 at the end of the tail.
            let along = Double(i) / Double(segments - 1)
            let fade = Float(pow(1 - along, 1.6))
            let tint = colour.colour(at: along).cgColor
            let endOffset = CGFloat(i) * slice
            let startOffset = CGFloat(i + 1) * slice

            for (width, alpha) in [(CGFloat(16), Float(0.3)), (CGFloat(4), Float(1))] {
                let layer = CAShapeLayer()
                layer.frame = bounds
                layer.contentsScale = scale
                layer.path = path
                layer.fillColor = nil
                layer.strokeColor = tint
                layer.lineWidth = width
                layer.lineCap = .butt
                layer.opacity = fade * alpha

                let start = CABasicAnimation(keyPath: "strokeStart")
                start.fromValue = 0.5 - startOffset
                start.toValue = 1 - startOffset
                let end = CABasicAnimation(keyPath: "strokeEnd")
                end.fromValue = 0.5 - endOffset
                end.toValue = 1 - endOffset
                let lap = CAAnimationGroup()
                lap.animations = [start, end]
                lap.duration = lapDuration
                lap.repeatCount = .infinity
                lap.timingFunction = CAMediaTimingFunction(name: .linear)
                lap.beginTime = begin
                lap.isRemovedOnCompletion = false
                // Resting values match the first frame, in case the animation is dropped.
                layer.strokeStart = 0.5 - startOffset
                layer.strokeEnd = 0.5 - endOffset
                layer.add(lap, forKey: "lap")
                container.addSublayer(layer)
            }
        }
        return container
    }

    /// Reduce Motion: a still glow round the whole border that slowly breathes.
    private static func breathingBorder(in bounds: CGRect, colour: LightColour, scale: CGFloat) -> CALayer {
        let path = borderPath(in: bounds, laps: 1)
        let container = CALayer()
        container.frame = bounds
        container.contentsScale = scale

        // The stroke masks a fill: a plain colour, or a conic sweep for multicolour.
        let fill: CALayer
        if colour.swatch.count > 1 {
            let gradient = CAGradientLayer()
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            let colours = colour.swatch + [colour.swatch[0]]
            gradient.colors = colours.map { ($0.usingColorSpace(.sRGB) ?? $0).cgColor }
            fill = gradient
        } else {
            fill = CALayer()
            fill.backgroundColor = colour.colour(at: 0).cgColor
        }
        fill.frame = bounds
        fill.contentsScale = scale

        let mask = CALayer()
        mask.frame = bounds
        for (width, alpha) in [(CGFloat(18), Float(0.3)), (CGFloat(8), Float(0.5)), (CGFloat(3), Float(1))] {
            let stroke = CAShapeLayer()
            stroke.frame = bounds
            stroke.contentsScale = scale
            stroke.path = path
            stroke.fillColor = nil
            stroke.strokeColor = NSColor.white.cgColor
            stroke.lineWidth = width
            stroke.opacity = alpha
            mask.addSublayer(stroke)
        }
        fill.mask = mask
        container.addSublayer(fill)

        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.35
        breathe.toValue = 0.9
        breathe.duration = 2.5
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.isRemovedOnCompletion = false
        container.opacity = 0.35
        container.add(breathe, forKey: "breathe")
        return container
    }
}
