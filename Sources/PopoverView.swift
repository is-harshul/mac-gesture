import AppKit
import SwiftUI

// MARK: - Model

/// Bridges the app's settings to the popover. Every setter saves and applies at once.
final class PopoverModel: ObservableObject {
    static let shared = PopoverModel()

    enum Section: String { case taps, edges, corners, settings }

    @Published var expanded: Section? {
        didSet {
            defaults.set(expanded?.rawValue, forKey: "popoverSection")
            for (section, reveal) in sectionReveals { reveal.set(expanded == section) }
        }
    }
    @Published var showsMore = false { didSet { moreReveal.set(showsMore) } }
    /// Each folding area unfolds frame by frame, and the popover grows with it.
    let moreReveal = RevealDriver(open: false)
    let sectionReveals: [Section: RevealDriver]
    @Published var tapFingers = 3 { didSet { stopRecording() } }
    @Published var recording = false
    @Published var brightness: Double?
    @Published var volume: Double?
    @Published var brightnessDevice = "Built-in display"
    @Published var volumeDevice = "Output"
    @Published var pausedUntil: Date?
    @Published var hasAccess = isAccessibilityGranted()
    /// The popover's content exists only while it is on screen. A closed popover
    /// keeps its window, and a live view graph there would keep doing work.
    @Published private(set) var isShown = false
    /// Cached: asking the system is an XPC round trip, too slow for a view body.
    @Published private(set) var loginItem = isLoginItemEnabled()

    /// Called on every frame of a fold or unfold, so the popover can follow on macOS 12.
    var onResize: (() -> Void)?
    /// true while something unfolds: the popover then follows each frame without its own animation.
    var onRevealing: ((Bool) -> Void)?
    private var revealing = 0
    private var recorder: Any?
    private var pauseTimer: Timer?
    private var levelTimer: Timer?
    private var adjusting = false

    private init() {
        let saved = defaults.string(forKey: "popoverSection").flatMap(Section.init(rawValue:))
        expanded = saved
        sectionReveals = Dictionary(uniqueKeysWithValues: [Section.taps, .edges, .corners, .settings].map {
            ($0, RevealDriver(open: $0 == saved))
        })
        for reveal in [moreReveal] + Array(sectionReveals.values) {
            reveal.onFrame = { [weak self] in self?.resized() }
            reveal.onRunning = { [weak self] running in
                guard let self else { return }
                self.revealing += running ? 1 : -1
                self.onRevealing?(self.revealing > 0)
            }
        }
    }

    private func resized() { DispatchQueue.main.async { self.onResize?() } }
    private func changed() { objectWillChange.send() }
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    func toggle(_ section: Section) {
        expanded = expanded == section ? nil : section
    }

    func showEdgeMap() {
        app?.popover.performClose(nil)
        EdgeMapHUD.shared.show()
    }

    var edgeDroplet: Bool {
        get { EdgeDroplet.shared.enabled }
        set { EdgeDroplet.shared.enabled = newValue; changed() }
    }

    var cornerGlow: Bool {
        get { CornerFeedback.shared.glows }
        set { CornerFeedback.shared.glows = newValue; changed() }
    }

    var cornerAnimation: Bool {
        get { CornerFeedback.shared.enabled }
        set { CornerFeedback.shared.enabled = newValue; changed() }
    }

    // MARK: Lifecycle

    func appeared() {
        hasAccess = isAccessibilityGranted()
        refreshLevels()
        levelTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refreshLevels() }
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    /// Call before showing the popover, so its size is measured with content.
    func willShow() {
        loginItem = isLoginItemEnabled()
        isShown = true
    }

    func didClose() {
        isShown = false
        disappeared()
    }

    func disappeared() {
        levelTimer?.invalidate()
        levelTimer = nil
        stopRecording()
        showsMore = false
        moreReveal.set(false, animated: false)
    }

    func refresh() {
        hasAccess = isAccessibilityGranted()
        changed()
    }

    // MARK: Header

    var enabled: Bool {
        get { isEnabled }
        set {
            pauseTimer?.invalidate()
            pausedUntil = nil
            setEnabled(newValue)
        }
    }

    private func setEnabled(_ value: Bool) {
        isEnabled = value
        pipeline.cancel()
        EdgeController.shared.settingsChanged()
        app?.updateIcon()
        savePreferences()
        changed()
    }

    var statusLine: String {
        if !hasAccess { return "Needs Accessibility" }
        if let until = pausedUntil, !isEnabled {
            let minutes = max(1, Int(ceil(until.timeIntervalSinceNow / 60)))
            return "Paused · resumes in \(minutes) min"
        }
        if !isEnabled { return "Paused" }
        if registeredDevices.isEmpty { return "Looking for a trackpad…" }
        var parts: [String] = []
        let taps = [gesture3, gesture4, gesture5].filter { $0.action.isEnabled }.map { "\($0.fingerCount)F" }
        if !taps.isEmpty { parts.append(taps.joined(separator: " ")) }
        if EdgeController.shared.slidesEnabled { parts.append("edges") }
        if EdgeController.shared.cornersEnabled { parts.append("corners") }
        if AppContext.shared.isPausedHere, let app = AppContext.shared.frontmost { return "Paused in \(app.name)" }
        if let profile = AppContext.shared.activeProfileName { parts.append(profile) }
        return parts.isEmpty ? "Nothing set up yet" : "Ready · " + parts.joined(separator: " · ")
    }

    func pause(minutes: Int) {
        setEnabled(false)
        pausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        pauseTimer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
            self?.pausedUntil = nil
            self?.setEnabled(true)
        }
        RunLoop.main.add(timer, forMode: .common)
        pauseTimer = timer
        showsMore = false
    }

    func grantAccess() { requestAccessibilityFresh() }
    func restartDetection() { app?.popover.performClose(nil); restartMonitoring() }
    func quit() { NSApp.terminate(nil) }
    func openCoffee() { if let url = URL(string: kBuyMeACoffeeURL) { NSWorkspace.shared.open(url) } }

    // MARK: Levels

    func refreshLevels() {
        guard !adjusting else { return }
        brightness = BrightnessControl.shared.begin()
        brightnessDevice = BrightnessControl.shared.displayName() ?? "No adjustable display"
        volume = VolumeControl.shared.begin()
        volumeDevice = VolumeControl.shared.deviceName() ?? "No output"
    }

    func setLevel(_ value: Double, brightness isBrightness: Bool) {
        let control: LevelControl = isBrightness ? BrightnessControl.shared : VolumeControl.shared
        if isBrightness { brightness = value } else { volume = value }
        LevelWriter.shared.request(value, on: control)
    }

    func editing(_ active: Bool) {
        adjusting = active
        if !active { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refreshLevels() } }
    }

    // MARK: Taps

    func gesture(_ fingers: Int) -> TapAction { gestureConfig(for: fingers)?.action ?? .none }

    func setGesture(_ fingers: Int, _ action: TapAction) {
        switch fingers {
        case 3: gesture3.action = action
        case 4: gesture4.action = action
        default: gesture5.action = action
        }
        if action != .customShortcut { stopRecording() }
        savePreferences()
        ClipboardHistory.shared.setWatching(AppSettings.shared.usesAction(.clipboardHistory))
        app?.updateIcon()
        changed()
    }

    var tapsSummary: String {
        let active = [gesture3, gesture4, gesture5].filter { $0.action.isEnabled }
        guard !active.isEmpty else { return "Off" }
        return active.map { "\($0.fingerCount)F \(shortName($0.action, fingers: $0.fingerCount))" }.joined(separator: " · ")
    }

    func shortName(_ action: TapAction, fingers: Int) -> String {
        if action == .customShortcut { return customShortcutFor(fingerCount: fingers).displayString }
        return action.displayName.components(separatedBy: "  (").first ?? action.displayName
    }

    func shortcutTitle(_ fingers: Int) -> String {
        if recording { return "Press a key combo…" }
        let cs = customShortcutFor(fingerCount: fingers)
        return cs.isEmpty ? "Record shortcut" : cs.displayString
    }

    func startRecording() {
        guard !recording else { return }
        recording = true
        let fingers = tapFingers
        recorder = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
                self.stopRecording()   // Esc cancels
                return nil
            }
            var flags: UInt64 = 0
            if event.modifierFlags.contains(.command) { flags |= CGEventFlags.maskCommand.rawValue }
            if event.modifierFlags.contains(.shift) { flags |= CGEventFlags.maskShift.rawValue }
            if event.modifierFlags.contains(.option) { flags |= CGEventFlags.maskAlternate.rawValue }
            if event.modifierFlags.contains(.control) { flags |= CGEventFlags.maskControl.rawValue }
            let cs = CustomShortcut(keyCode: Int(event.keyCode), modifiers: flags)
            switch fingers {
            case 3: customShortcut3 = cs
            case 4: customShortcut4 = cs
            default: customShortcut5 = cs
            }
            savePreferences()
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        if recording { recording = false }
    }

    func testTap() {
        let fingers = tapFingers
        let action = gesture(fingers)
        guard action.isEnabled else { return }
        app?.popover.performClose(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { executeGestureAction(action: action, fingerCount: fingers) }
    }

    // MARK: Edges and corners

    private func edgesChanged() {
        savePreferences()
        EdgeController.shared.settingsChanged()
        app?.updateIcon()
        changed()
    }

    var slidesEnabled: Bool {
        get { EdgeController.shared.slidesEnabled }
        set { EdgeController.shared.slidesEnabled = newValue; edgesChanged() }
    }
    var cornersEnabled: Bool {
        get { EdgeController.shared.cornersEnabled }
        set { EdgeController.shared.cornersEnabled = newValue; edgesChanged() }
    }
    // The popover edits the everyday layout; profiles live in Settings.
    var leftEdge: EdgeControlKind {
        get { EdgeControlKind(rawValue: AppSettings.shared.layout.slide(.left)) ?? .off }
        set { AppSettings.shared.layout.setSlide(.left, newValue.rawValue); changed() }
    }
    var rightEdge: EdgeControlKind {
        get { EdgeControlKind(rawValue: AppSettings.shared.layout.slide(.right)) ?? .off }
        set { AppSettings.shared.layout.setSlide(.right, newValue.rawValue); changed() }
    }
    func corner(_ corner: Corner) -> TapAction {
        TapRegion(rawValue: corner.rawValue).flatMap { TapAction(rawValue: AppSettings.shared.layout.tap($0, .doubleTap)) } ?? .none
    }
    func setCorner(_ corner: Corner, _ action: TapAction) {
        guard let region = TapRegion(rawValue: corner.rawValue) else { return }
        AppSettings.shared.layout.setTap(region, .doubleTap, action.rawValue)
        changed()
    }

    func openSettings() {
        app?.popover.performClose(nil)
        SettingsWindow.shared.show()
    }

    var edgesSummary: String {
        guard slidesEnabled else { return "Off" }
        return "Left \(leftEdge.title) · Right \(rightEdge.title)"
    }

    var cornersSummary: String {
        guard cornersEnabled else { return "Off" }
        let count = Corner.allCases.filter { corner($0).isEnabled }.count
        return count == 0 ? "No corner set" : "\(count) corner\(count == 1 ? "" : "s") set"
    }

    // MARK: Settings

    var haptic: HapticStyle {
        get { hapticStyle }
        set { hapticStyle = newValue; savePreferences(); HapticOutput.play(newValue); changed() }
    }
    var tapDuration: TimeInterval {
        get { tapThreshold }
        set { tapThreshold = newValue; savePreferences(); changed() }
    }
    var movement: Float {
        get { maxMovement }
        set { maxMovement = newValue; savePreferences(); changed() }
    }
    var palmRejection: Bool {
        get { palmRejectionEnabled }
        set { palmRejectionEnabled = newValue; pipeline.palmRejection = newValue; savePreferences(); changed() }
    }
    var ignoreTyping: Bool {
        get { ignoreWhileTyping }
        set { ignoreWhileTyping = newValue; savePreferences(); changed() }
    }
    var openAtLogin: Bool {
        get { loginItem }
        set { setLoginItem(newValue); loginItem = isLoginItemEnabled() }
    }
    var debugLogging: Bool {
        get { debugMode }
        set { debugMode = newValue; if newValue { print("🔍 Debug ON") }; changed() }
    }

    var settingsSummary: String { "Haptics \(hapticStyle.label) · \(Int(tapThreshold * 1000)) ms" }
}

// MARK: - View

struct PopoverView: View {
    @ObservedObject var model = PopoverModel.shared
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    var body: some View {
        if model.isShown {
            content
        } else {
            Color.clear.frame(width: 320, height: 1)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !model.hasAccess { accessBanner }
            VStack(spacing: 12) {
                LevelRow(title: "Brightness", icon: "sun.max.fill", device: model.brightnessDevice, value: model.brightness,
                         set: { model.setLevel($0, brightness: true) }, editing: model.editing)
                LevelRow(title: "Volume", icon: "speaker.wave.2.fill", device: model.volumeDevice, value: model.volume,
                         set: { model.setLevel($0, brightness: false) }, editing: model.editing)
            }
            Hairline()
            VStack(spacing: 2) {
                Accordion(title: "Taps", icon: "hand.tap", summary: model.tapsSummary, section: .taps) { tapsContent }
                Accordion(title: "Edge Sliders", icon: "slider.vertical.3", summary: model.edgesSummary, section: .edges) { edgesContent }
                Accordion(title: "Corners", icon: "square.dashed", summary: model.cornersSummary, section: .corners) { cornersContent }
                Accordion(title: "Settings", icon: "gearshape", summary: model.settingsSummary, section: .settings) { settingsContent }
            }
            VStack(spacing: 0) {
            HStack(spacing: 8) {
                Tile(title: "Edge map", icon: "map") { model.showEdgeMap() }
                if model.enabled {
                    Tile(title: "Pause 15 min", icon: "pause.circle") { model.pause(minutes: 15) }
                } else {
                    Tile(title: "Resume", icon: "play.fill") { model.enabled = true }
                }
                Tile(title: "Settings", icon: "gearshape") { model.openSettings() }
            }
            // Always in place, folded to nothing when closed, so the popover
            // grows and shrinks with it instead of jumping.
            Reveal(driver: model.moreReveal) { moreOptions.padding(.top, 14) }
                .disabled(!model.showsMore)
                .accessibilityHidden(!model.showsMore)
            }
        }
        .padding(16)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .tint(.accentColor)
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 30, height: 30)
                .opacity(model.enabled ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 1) {
                Text("MacGesture").font(.system(size: 14, weight: .semibold))
                Text(model.statusLine).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                model.showsMore.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 30, height: 22)
                    .background(Capsule().fill(Color.primary.opacity(model.showsMore ? 0.12 : 0.06)))
            }
            .buttonStyle(.plain).foregroundColor(.secondary).help("More options")
            Toggle("Enabled", isOn: Binding(get: { model.enabled }, set: { model.enabled = $0 }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .help(model.enabled ? "Pause all gestures" : "Resume gestures")
        }
    }

    private var accessBanner: some View {
        Button { model.grantAccess() } label: {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield").foregroundColor(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow Accessibility access…").font(.system(size: 12, weight: .medium))
                    Text("Actions and edge controls need it. If it is already on, this resets it.")
                        .font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(.plain)
    }

    // MARK: Sections

    private var tapsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Fingers", selection: $model.tapFingers) {
                ForEach([3, 4, 5], id: \.self) { n in
                    Text("\(n) fingers\(model.gesture(n).isEnabled ? " •" : "")").tag(n)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
            SettingRow(label: "Action") {
                Picker("Action", selection: Binding(get: { model.gesture(model.tapFingers) },
                                                    set: { model.setGesture(model.tapFingers, $0) })) {
                    Text(TapAction.none.displayName).tag(TapAction.none)
                    ForEach(["Mouse", "Browser", "Edit", "Window", "Media", "System", "Custom"], id: \.self) { category in
                        Divider()
                        ForEach(TapAction.allCases.filter { $0.category == category }, id: \.self) { action in
                            Text(action.displayName).tag(action)
                        }
                    }
                }.labelsHidden()
            }
            if model.gesture(model.tapFingers) == .customShortcut {
                SettingRow(label: "Shortcut") {
                    Button(model.shortcutTitle(model.tapFingers)) {
                        model.recording ? model.stopRecording() : model.startRecording()
                    }
                    .font(.system(size: 11, design: .monospaced))
                }
            }
            SettingRow(label: "Try it") {
                Button("Run \(model.tapFingers)-finger action") { model.testTap() }
                    .disabled(!model.gesture(model.tapFingers).isEnabled)
            }
        }
    }

    private var edgesContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToggleRow("Edge sliders", Binding(get: { model.slidesEnabled }, set: { model.slidesEnabled = $0 }))
            Group {
                SettingRow(label: "Left edge") { kindPicker(Binding(get: { model.leftEdge }, set: { model.leftEdge = $0 })) }
                SettingRow(label: "Right edge") { kindPicker(Binding(get: { model.rightEdge }, set: { model.rightEdge = $0 })) }
            }.disabled(!model.slidesEnabled).opacity(model.slidesEnabled ? 1 : 0.45)
            ToggleRow("Edge drop", Binding(get: { model.edgeDroplet }, set: { model.edgeDroplet = $0 }))
                .disabled(!model.slidesEnabled).opacity(model.slidesEnabled ? 1 : 0.45)
            Note("Slide up or down along an edge, like a slider. Slide inward for finer control. More edges, layers and per-app setups are in Settings.")
        }
    }

    private func kindPicker(_ selection: Binding<EdgeControlKind>) -> some View {
        Picker("", selection: selection) {
            ForEach(EdgeControlKind.allCases, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden()
    }

    private var cornersContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToggleRow("Edge and corner taps", Binding(get: { model.cornersEnabled }, set: { model.cornersEnabled = $0 }))
            Group {
                ForEach(Corner.allCases, id: \.self) { corner in
                    SettingRow(label: corner.title) {
                        Picker("", selection: Binding(get: { model.corner(corner) }, set: { model.setCorner(corner, $0) })) {
                            Text(TapAction.none.displayName).tag(TapAction.none)
                            ForEach(["Window", "Media", "System", "Browser", "Edit", "Mouse"], id: \.self) { category in
                                Divider()
                                ForEach(selectableActions.filter { $0.category == category }, id: \.self) { action in
                                    Label(action.displayName, systemImage: action.symbolName).tag(action)
                                }
                            }
                        }.labelsHidden()
                    }
                }
                ToggleRow("Corner swell", Binding(get: { model.cornerGlow }, set: { model.cornerGlow = $0 }))
                ToggleRow("Show action name", Binding(get: { model.cornerAnimation }, set: { model.cornerAnimation = $0 }))
            }.disabled(!model.cornersEnabled).opacity(model.cornersEnabled ? 1 : 0.45)
            Note("With tap to click on, a single tap in a corner that has an action will not click.")
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(label: "Haptics") {
                Picker("", selection: Binding(get: { model.haptic }, set: { model.haptic = $0 })) {
                    ForEach(HapticStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden()
            }
            SettingRow(label: "Tap duration") {
                Picker("", selection: Binding(get: { model.tapDuration }, set: { model.tapDuration = $0 })) {
                    ForEach([0.08, 0.10, 0.12, 0.15, 0.20, 0.25, 0.35], id: \.self) { value in
                        Text("\(Int(value * 1000)) ms\(value == 0.12 ? " (default)" : "")").tag(value)
                    }
                }.labelsHidden()
            }
            SettingRow(label: "Movement") {
                Picker("", selection: Binding(get: { model.movement }, set: { model.movement = $0 })) {
                    Text("Strict (1.5 mm)").tag(Float(0.015))
                    Text("Default (3 mm)").tag(Float(0.03))
                    Text("Loose (5 mm)").tag(Float(0.05))
                    Text("Very loose (8 mm)").tag(Float(0.08))
                    Text("Any").tag(Float(1.0))
                }.labelsHidden()
            }
            Hairline().padding(.vertical, 2)
            ToggleRow("Palm rejection", Binding(get: { model.palmRejection }, set: { model.palmRejection = $0 }))
            ToggleRow("Ignore taps while typing", Binding(get: { model.ignoreTyping }, set: { model.ignoreTyping = $0 }))
            if #available(macOS 13.0, *) {
                ToggleRow("Open at login", Binding(get: { model.openAtLogin }, set: { model.openAtLogin = $0 }))
            }
            ToggleRow("Debug logging", Binding(get: { model.debugLogging }, set: { model.debugLogging = $0 }))
        }
    }

    private var moreOptions: some View {
        VStack(alignment: .leading, spacing: 11) {
            Hairline()
            if model.hasAccess {
                Label("Accessibility access granted", systemImage: "checkmark.shield.fill")
                    .foregroundColor(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("MacGesture can run actions and edge controls")
            } else {
                Button { model.grantAccess() } label: {
                    Label("Allow Accessibility access…", systemImage: "exclamationmark.shield.fill")
                        .foregroundColor(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .help("Opens System Settings. If MacGesture is already listed there, this resets the entry.")
            }
            Button { model.restartDetection() } label: { MenuLabel("Restart touch detection", icon: "arrow.clockwise") }
            Button { model.openCoffee() } label: { MenuLabel("Buy me a coffee…", icon: "cup.and.saucer") }
            HStack {
                Text("Pause gestures").foregroundColor(.secondary)
                Spacer()
                ForEach([5, 15, 60], id: \.self) { minutes in
                    Button(minutes == 60 ? "1 hr" : "\(minutes) min") { model.pause(minutes: minutes) }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
            Hairline()
            HStack {
                Button("Quit MacGesture") { model.quit() }.keyboardShortcut("q")
                Spacer()
                Text("v\(version)").font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.plain)
    }
}

// MARK: - Components

private struct Hairline: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5) }
}

private struct LevelRow: View {
    let title: String
    let icon: String
    let device: String
    let value: Double?
    let set: (Double) -> Void
    let editing: (Bool) -> Void

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 12.5, weight: .medium))
                    Text(device).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "Unavailable")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundColor(.secondary)
            }
            Slider(value: Binding(get: { value ?? 0 }, set: set), in: 0...1, onEditingChanged: editing)
                .controlSize(.small).disabled(value == nil)
        }
    }
}

private struct Accordion<Content: View>: View {
    @ObservedObject var model = PopoverModel.shared
    let title: String
    let icon: String
    let summary: String
    let section: PopoverModel.Section
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    private var open: Bool { model.expanded == section }
    private var reveal: RevealDriver { model.sectionReveals[section]! }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.toggle(section) } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon).font(.system(size: 12)).frame(width: 18)
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    Spacer(minLength: 8)
                    if !open {
                        Text(summary).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                    Chevron(driver: reveal)
                }
                .padding(.horizontal, 8).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(open ? 0.06 : hovering ? 0.04 : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            Reveal(driver: reveal) {
                content()
                    .font(.system(size: 12))
                    .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 10)
            }
            .disabled(!open)
            .accessibilityHidden(!open)
        }
    }
}

private struct SettingRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: () -> Control
    var body: some View {
        HStack {
            Text(label).foregroundColor(.secondary).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            control().controlSize(.small).fixedSize()
        }
    }
}

private struct ToggleRow: View {
    let label: String
    let isOn: Binding<Bool>
    init(_ label: String, _ isOn: Binding<Bool>) { self.label = label; self.isOn = isOn }
    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Toggle(label, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct MenuLabel: View {
    let title: String
    let icon: String
    init(_ title: String, icon: String) { self.title = title; self.icon = icon }
    var body: some View {
        Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

private struct Tile: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium))
                Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(Color.primary.opacity(hovering ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Reveal

/// Folds and unfolds an area one display frame at a time. SwiftUI transitions
/// change the content at once and leave the popover to jump to its new size;
/// stepping the height instead lets the popover grow with the content.
final class RevealDriver: ObservableObject {
    @Published private(set) var progress: Double
    var onFrame: (() -> Void)?
    var onRunning: ((Bool) -> Void)?
    private var timer: Timer?
    private var from = 0.0
    private var target: Double
    private var start = 0.0
    private var duration = 0.3

    init(open: Bool) {
        progress = open ? 1 : 0
        target = open ? 1 : 0
    }

    func set(_ open: Bool, animated: Bool = true) {
        let goal = open ? 1.0 : 0.0
        guard goal != target || (timer == nil && progress != goal) else { return }
        target = goal
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stop()
            progress = goal
            onFrame?()
            return
        }
        from = progress
        start = ProcessInfo.processInfo.systemUptime
        // Opening takes a little longer than closing, and a reversal mid-way
        // only covers the distance left.
        duration = (open ? 0.34 : 0.26) * max(0.35, abs(goal - from))
        guard timer == nil else { return }
        onRunning?(true)
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
        // Ease out: quick to respond, soft to settle.
        let eased = 1 - pow(1 - t, 3)
        progress = from + (target - from) * eased
        onFrame?()
        if t >= 1 { stop() }
    }

    private func stop() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        // After this frame's layout, so the last size change is not animated either.
        DispatchQueue.main.async { self.onRunning?(false) }
    }
}

/// Content at its natural height times the driver's progress, clipped from the bottom.
private struct Reveal<Content: View>: View {
    @ObservedObject var driver: RevealDriver
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geo in
                Color.clear.preference(key: RevealHeightKey.self, value: geo.size.height)
            })
            // Whole points only, and only real changes: a height that flips by a
            // fraction between layout passes would otherwise never settle.
            .onPreferenceChange(RevealHeightKey.self) { value in
                let rounded = value.rounded(.up)
                if abs(rounded - height) >= 1 { height = rounded }
            }
            .opacity(min(1, driver.progress * 1.6))
            .frame(height: height * driver.progress, alignment: .top)
            .clipped()
    }
}

private struct RevealHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct Chevron: View {
    @ObservedObject var driver: RevealDriver
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            .foregroundColor(.secondary)
            .rotationEffect(.degrees(90 * driver.progress))
    }
}
