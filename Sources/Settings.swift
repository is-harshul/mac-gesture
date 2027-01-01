import AppKit

// MARK: - Choices

enum IndicatorStyle: String, CaseIterable, Codable {
    case pill, off
    var title: String { self == .pill ? "Pill" : "Off" }
}

enum VolumeClick: String, CaseIterable, Codable {
    case likeMacOS, on, off
    var title: String {
        switch self {
        case .likeMacOS: return "Like macOS"
        case .on: return "On"
        case .off: return "Off"
        }
    }
}

enum AppTheme: String, CaseIterable, Codable {
    case system, light, dark
    var title: String { rawValue.capitalized }
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum MenuBarContent: String, CaseIterable, Codable {
    case icon, volume, brightness
    var title: String {
        switch self {
        case .icon: return "MacGesture icon"
        case .volume: return "Volume level"
        case .brightness: return "Brightness level"
        }
    }
}

/// An app named in a list: its bundle identifier and the name to show.
struct AppRef: Codable, Equatable, Identifiable, Hashable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

// MARK: - Settings

/// Every setting added with the settings window. Each change is saved at once
/// and pushed to whatever it affects. Older settings (taps, haptics, typing)
/// still live in main.swift's globals.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // Edges & corners
    @Published var layout: EdgeLayout {
        didSet { save(layout, "edgeLayout"); turnOn(.between(oldValue, layout)); edgesChanged() }
    }
    @Published var appProfiles: [AppProfile] {
        didSet {
            save(appProfiles, "appProfiles")
            for app in appProfiles {
                let before = oldValue.first { $0.bundleID == app.bundleID }?.profile ?? LayoutProfile()
                turnOn(.between(before, app.profile))
            }
            edgesChanged()
        }
    }
    @Published var dockedEnabled: Bool { didSet { save(dockedEnabled, "dockedEnabled"); edgesChanged() } }
    @Published var dockedProfile: LayoutProfile {
        didSet { save(dockedProfile, "dockedProfile"); turnOn(.between(oldValue, dockedProfile)); edgesChanged() }
    }
    @Published var pausedApps: [AppRef] { didSet { save(pausedApps, "pausedApps"); AppContext.shared.refresh() } }

    // Feel
    @Published var sensitivity: Double { didSet { save(sensitivity, "slideSensitivity") } }
    @Published var holdPointer: Bool { didSet { save(holdPointer, "holdPointer") } }
    @Published var hapticSteps: Double { didSet { save(hapticSteps, "hapticSteps") } }
    @Published var tapOnSlideStart: Bool { didSet { save(tapOnSlideStart, "tapOnSlideStart") } }
    @Published var fineControl: Bool { didSet { save(fineControl, "fineControl") } }
    @Published var speedCurve: Bool { didSet { save(speedCurve, "speedCurve") } }
    @Published var notchAtHalf: Bool { didSet { save(notchAtHalf, "notchAtHalf") } }
    @Published var reverseDirection: Bool { didSet { save(reverseDirection, "reverseDirection") } }
    @Published var indicator: IndicatorStyle { didSet { save(indicator, "indicatorStyle") } }
    @Published var indicatorWidth: Double { didSet { save(indicatorWidth, "indicatorWidth") } }
    @Published var volumeClick: VolumeClick { didSet { save(volumeClick, "volumeClick") } }

    // Sound & display
    @Published var volumeLimits: LevelLimits { didSet { save(volumeLimits, "volumeLimits") } }
    @Published var muteAtZero: Bool { didSet { save(muteAtZero, "muteAtZero") } }
    @Published var brightnessLimits: LevelLimits { didSet { save(brightnessLimits, "brightnessLimits") } }
    @Published var followPointer: Bool { didSet { save(followPointer, "brightnessFollowsPointer") } }
    @Published var extraDim: Bool { didSet { save(extraDim, "extraDim"); if !extraDim { BrightnessControl.shared.clearExtraDim() } } }
    /// Output device UID → its own limits, for outputs that have them.
    @Published var outputLimits: [String: LevelLimits] { didSet { save(outputLimits, "outputLimits") } }
    @Published var favoriteVolume: Double? { didSet { save(favoriteVolume, "favoriteVolume") } }
    @Published var favoriteBrightness: Double? { didSet { save(favoriteBrightness, "favoriteBrightness") } }

    // General
    @Published var showInDock: Bool { didSet { save(showInDock, "showInDock"); SettingsWindow.shared.updateDockIcon() } }
    @Published var theme: AppTheme { didSet { save(theme, "theme"); NSApp.appearance = theme.appearance } }
    @Published var menuBar: MenuBarContent { didSet { save(menuBar, "menuBarContent"); (NSApp.delegate as? AppDelegate)?.updateIcon() } }
    @Published var scrollIcon: Bool { didSet { save(scrollIcon, "scrollIconForVolume") } }

    private init() {
        layout = Self.load("edgeLayout") ?? Self.migratedLayout()
        appProfiles = Self.load("appProfiles") ?? []
        dockedEnabled = Self.load("dockedEnabled") ?? false
        dockedProfile = Self.load("dockedProfile") ?? LayoutProfile()
        pausedApps = Self.load("pausedApps") ?? []
        sensitivity = Self.load("slideSensitivity") ?? 1.0
        holdPointer = Self.load("holdPointer") ?? true
        hapticSteps = Self.load("hapticSteps") ?? 0.05
        tapOnSlideStart = Self.load("tapOnSlideStart") ?? true
        fineControl = Self.load("fineControl") ?? true
        speedCurve = Self.load("speedCurve") ?? true
        notchAtHalf = Self.load("notchAtHalf") ?? false
        reverseDirection = Self.load("reverseDirection") ?? false
        indicator = Self.load("indicatorStyle") ?? .pill
        indicatorWidth = Self.load("indicatorWidth") ?? 220
        volumeClick = Self.load("volumeClick") ?? .likeMacOS
        volumeLimits = Self.load("volumeLimits") ?? LevelLimits()
        muteAtZero = Self.load("muteAtZero") ?? true
        brightnessLimits = Self.load("brightnessLimits") ?? LevelLimits(lowest: 0.05, highest: 1)
        followPointer = Self.load("brightnessFollowsPointer") ?? true
        extraDim = Self.load("extraDim") ?? false
        outputLimits = Self.load("outputLimits") ?? [:]
        favoriteVolume = Self.load("favoriteVolume") ?? nil
        favoriteBrightness = Self.load("favoriteBrightness") ?? nil
        showInDock = Self.load("showInDock") ?? true
        theme = Self.load("theme") ?? .system
        menuBar = Self.load("menuBarContent") ?? .icon
        scrollIcon = Self.load("scrollIconForVolume") ?? true
    }

    /// The first run with the layout: carry over the left/right edges and corner actions.
    private static func migratedLayout() -> EdgeLayout {
        var layout = EdgeLayout()
        layout.slides = [:]
        layout.setSlide(.left, defaults.string(forKey: "edge_left") ?? "brightness")
        layout.setSlide(.right, defaults.string(forKey: "edge_right") ?? "volume")
        for corner in Corner.allCases {
            guard let region = TapRegion(rawValue: corner.rawValue),
                  let action = defaults.string(forKey: "corner_\(corner.rawValue)"),
                  action != kTapNone, action != TapAction.customShortcut.rawValue else { continue }
            layout.setTap(region, .doubleTap, action)
        }
        return layout
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: "settings.\(key)") else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "settings.\(key)") }
    }

    /// Assigning an edge or a corner switches its feature back on.
    private func turnOn(_ request: SwitchRequest) {
        let model = PopoverModel.shared
        if request.slides && !model.slidesEnabled { model.slidesEnabled = true }
        if request.taps && !model.cornersEnabled { model.cornersEnabled = true }
    }

    private func edgesChanged() {
        EdgeController.shared.settingsChanged()
        ClipboardHistory.shared.setWatching(usesAction(.clipboardHistory))
        (NSApp.delegate as? AppDelegate)?.updateIcon()
    }

    // MARK: Derived

    /// Whether any gesture anywhere, profiles included, runs this action.
    func usesAction(_ action: TapAction) -> Bool {
        let raw = action.rawValue
        if [gesture3, gesture4, gesture5].contains(where: { $0.action == action }) { return true }
        if layout.taps.values.contains(raw) { return true }
        if dockedEnabled, dockedProfile.taps.values.contains(raw) { return true }
        return appProfiles.contains { $0.profile.taps.values.contains(raw) }
    }

    func profile(for bundleID: String?) -> AppProfile? {
        guard let bundleID else { return nil }
        return appProfiles.first { $0.bundleID == bundleID }
    }

    /// The range a slide moves a level in. Extra dim reaches below the lowest brightness.
    func bounds(for control: LevelControl) -> ClosedRange<Double> {
        if control === BrightnessControl.shared {
            let range = brightnessLimits.range
            return extraDim ? (range.lowerBound - kExtraDimSpan)...range.upperBound : range
        }
        if control === VolumeControl.shared {
            if let uid = VolumeControl.shared.deviceUID(), let own = outputLimits[uid] { return own.range }
            return volumeLimits.range
        }
        return 0...1
    }

    /// Levels a slide rests on for a moment: the middle, and favourites.
    func notches(for control: LevelControl) -> [Double] {
        var notches: [Double] = notchAtHalf ? [0.5] : []
        if control === VolumeControl.shared, let favorite = favoriteVolume { notches.append(favorite) }
        if control === BrightnessControl.shared, let favorite = favoriteBrightness { notches.append(favorite) }
        return notches
    }

    var feel: GestureFeel { GestureFeel(precision: fineControl, acceleration: speedCurve) }

    /// Whether a volume slide ends with the macOS volume click.
    var playsVolumeClick: Bool {
        switch volumeClick {
        case .on: return true
        case .off: return false
        // The "Play feedback when volume is changed" switch in Sound settings.
        case .likeMacOS: return (defaults.object(forKey: "com.apple.sound.beep.feedback") as? Int ?? 0) == 1
        }
    }
}

// MARK: - App context

/// Which app is in front and whether a display is connected, and so which
/// edges apply right now.
final class AppContext {
    static let shared = AppContext()

    /// The frontmost app other than MacGesture itself.
    private(set) var frontmost: AppRef?
    private(set) var isDocked = false
    private(set) var isPausedHere = false
    private(set) var activeProfileName: String?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.activated(app)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        activated(NSWorkspace.shared.frontmostApplication)
    }

    private func activated(_ app: NSRunningApplication?) {
        if let app, app.bundleIdentifier != Bundle.main.bundleIdentifier, let id = app.bundleIdentifier {
            frontmost = AppRef(bundleID: id, name: app.localizedName ?? id)
        }
        refresh()
    }

    func refresh() {
        isDocked = NSScreen.screens.contains { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return false }
            return CGDisplayIsBuiltin(id) == 0
        }
        let settings = AppSettings.shared
        let paused = frontmost.map { app in settings.pausedApps.contains { $0.bundleID == app.bundleID } } ?? false
        if paused != isPausedHere {
            isPausedHere = paused
            if paused { pipeline.cancel(); EdgeController.shared.reset() }
        }
        EdgeController.shared.settingsChanged()
    }

    /// The edges in force now: the front app's profile, then docked, then everyday.
    var layout: EdgeLayout {
        let settings = AppSettings.shared
        let app = settings.profile(for: frontmost?.bundleID)
        activeProfileName = app?.name ?? (settings.dockedEnabled && isDocked ? "Docked" : nil)
        return effectiveLayout(base: settings.layout,
                               docked: settings.dockedEnabled && isDocked ? settings.dockedProfile : nil,
                               app: app?.profile)
    }
}
