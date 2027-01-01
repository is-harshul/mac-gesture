import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Window

/// The settings window: a sidebar of pages, like System Settings. Built from
/// plain stacks so it works on macOS 12, which has no grouped forms or split views.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    let navigation = SettingsNavigation()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true }

    func show(page: SettingsPage? = nil) {
        if let page { navigation.page = page }
        let window = self.window ?? makeWindow()
        self.window = window
        updateDockIcon(opening: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// The Dock icon shows while the window is open, if the setting asks for it.
    func updateDockIcon(opening: Bool = false) {
        let open = opening || isVisible
        let policy: NSApplication.ActivationPolicy = open && AppSettings.shared.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    func windowWillClose(_ notification: Notification) {
        HotKeyRecorder.stopAll()
        // A closed window keeps its view graph, which would go on following every
        // setting and app switch; the next open builds a fresh one.
        DispatchQueue.main.async {
            self.window?.contentViewController = nil
            self.window = nil
            self.updateDockIcon()
        }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "MacGesture Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 520)
        window.contentViewController = NSHostingController(rootView: SettingsRoot(navigation: navigation))
        window.setContentSize(NSSize(width: 880, height: 640))
        window.center()
        window.setFrameAutosaveName("MacGestureSettings")
        window.delegate = self
        return window
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case home, edges, taps, feel, sound, apps, general
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .edges: return "Edges & corners"
        case .taps: return "Finger taps"
        case .feel: return "Feel"
        case .sound: return "Sound & display"
        case .apps: return "Apps"
        case .general: return "General"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .edges: return "hand.point.up.left.fill"
        case .taps: return "hand.tap.fill"
        case .feel: return "waveform"
        case .sound: return "speaker.wave.2.fill"
        case .apps: return "app.fill"
        case .general: return "gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .home: return .blue
        case .edges: return .purple
        case .taps: return .teal
        case .feel: return .orange
        case .sound: return .pink
        case .apps: return .cyan
        case .general: return .gray
        }
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage = .home
}

// MARK: - Root

private struct SettingsRoot: View {
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var popover = PopoverModel.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 230)
                .background(BlurBackground(material: .sidebar).ignoresSafeArea())
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(navigation.page.title)
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 10)
                ScrollView {
                    page.padding(.horizontal, 28).padding(.bottom, 28).frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 780, minHeight: 520)
        .font(.system(size: 13))
        .onAppear { popover.appeared() }
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .home: HomePage(navigation: navigation)
        case .edges: EdgesPage()
        case .taps: TapsPage()
        case .feel: FeelPage()
        case .sound: SoundPage()
        case .apps: AppsPage()
        case .general: GeneralPage()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                    .opacity(popover.enabled ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacGesture").font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                    Text(popover.enabled ? "On" : "Paused").font(.system(size: 11)).foregroundColor(.secondary)
                }
                Spacer()
                Toggle("Enabled", isOn: Binding(get: { popover.enabled }, set: { popover.enabled = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 12)
            ForEach(SettingsPage.allCases) { page in
                SidebarItem(page: page, selected: navigation.page == page) { navigation.page = page }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
    }
}

private struct SidebarItem: View {
    let page: SettingsPage
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.icon).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 22, height: 22)
                    .background(page.color.gradient(), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(page.title).foregroundColor(selected ? .white : .primary)
                Spacer()
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension Color {
    /// A flat colour on macOS 12, which has no `.gradient`.
    func gradient() -> LinearGradient {
        LinearGradient(colors: [self.opacity(0.85), self], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Building blocks

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).padding(.top, 18).padding(.bottom, 6).padding(.leading, 2)
    }
}

/// A rounded group of rows, as in System Settings.
private struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

private struct RowDivider: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1).padding(.leading, 14) }
}

private struct Row<Control: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let control: () -> Control

    init(_ title: String, subtitle: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.control = control
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 40)
    }
}

private struct ToggleRow: View {
    let title: String
    var subtitle: String?
    let isOn: Binding<Bool>
    init(_ title: String, subtitle: String? = nil, _ isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.isOn = isOn
    }
    var body: some View {
        Row(title, subtitle: subtitle) { Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
}

private struct PercentSlider: View {
    let title: String
    let value: Binding<Double>
    var range: ClosedRange<Double> = 0...1
    var body: some View {
        Row(title) {
            Slider(value: value, in: range).frame(width: 220)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundColor(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}

private struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6).padding(.leading, 2)
    }
}

private struct AdvancedButton: View {
    let action: () -> Void
    var body: some View {
        HStack { Spacer(); Button("Advanced…", action: action) }.padding(.top, 18)
    }
}

/// A sheet with a title, scrolling content and a Done button.
private struct SheetFrame<Content: View>: View {
    let title: String
    var subtitle = "Advanced"
    let done: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).foregroundColor(.secondary)
            }
            .padding(20)
            Divider()
            ScrollView { VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, 20).padding(.bottom, 16) }
            Divider()
            HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }.padding(16)
        }
        .frame(width: 560, height: 560)
        .font(.system(size: 13))
    }
}

// MARK: - Pickers

private struct KindPicker: View {
    let selection: Binding<String>
    var body: some View {
        Picker("", selection: selection) {
            ForEach(EdgeControlKind.allCases, id: \.self) { kind in
                Label(kind.title, systemImage: kind.symbolName).tag(kind.rawValue)
            }
        }
        .labelsHidden().fixedSize()
    }
}

/// Every action a gesture on an edge or corner can run. Custom shortcuts belong to finger taps.
private struct ActionPicker: View {
    let selection: Binding<String>
    var body: some View {
        Picker("", selection: selection) {
            Text("Off").tag(TapAction.none.rawValue)
            ForEach(["Window", "Media", "System", "Browser", "Edit", "Mouse"], id: \.self) { category in
                Divider()
                ForEach(selectableActions.filter { $0.category == category }, id: \.self) { action in
                    Label(action.shortName, systemImage: action.symbolName).tag(action.rawValue)
                }
            }
        }
        .labelsHidden().fixedSize()
    }
}

private func kindTitle(_ raw: String) -> String { EdgeControlKind(rawValue: raw)?.title ?? "Off" }
private func actionTitle(_ raw: String) -> String {
    guard let action = TapAction(rawValue: raw), action.isEnabled else { return "Off" }
    return action.shortName
}

// MARK: - Home

private struct HomePage: View {
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var popover = PopoverModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !popover.hasAccess {
                Card {
                    Row("Accessibility access is off", subtitle: "Actions, edges and corners need it. If MacGesture is already listed, this resets the entry.") {
                        Button("Allow…") { popover.grantAccess() }
                    }
                }
                .padding(.bottom, 8)
            }
            Card {
                Row("Status", subtitle: popover.statusLine) {
                    Button("Edge map") { EdgeMapHUD.shared.show() }
                    if popover.enabled {
                        Button("Pause 15 min") { popover.pause(minutes: 15) }
                    } else {
                        Button("Resume") { popover.enabled = true }
                    }
                }
            }
            SectionTitle("Levels")
            Card {
                LevelLine(title: "Brightness", icon: "sun.max.fill", device: popover.brightnessDevice, value: popover.brightness,
                          set: { popover.setLevel($0, brightness: true) }, editing: popover.editing)
                RowDivider()
                LevelLine(title: "Volume", icon: "speaker.wave.2.fill", device: popover.volumeDevice, value: popover.volume,
                          set: { popover.setLevel($0, brightness: false) }, editing: popover.editing)
            }
            SectionTitle("Set up")
            Card {
                ForEach([SettingsPage.edges, .taps, .feel, .sound, .apps], id: \.self) { page in
                    if page != .edges { RowDivider() }
                    Row(page.title, subtitle: summary(page)) {
                        Button("Open") { navigation.page = page }
                    }
                }
            }
        }
    }

    private func summary(_ page: SettingsPage) -> String {
        switch page {
        case .edges: return "Edge slides \(popover.slidesEnabled ? "on" : "off") · taps \(popover.cornersEnabled ? "on" : "off")"
        case .taps: return popover.tapsSummary
        case .feel: return "Haptics \(hapticStyle.label)"
        case .sound: return "Limits, favourites and extra dim"
        case .apps:
            let count = AppSettings.shared.appProfiles.count
            return count == 0 ? "No app profiles" : "\(count) app profile\(count == 1 ? "" : "s")"
        default: return ""
        }
    }
}

private struct LevelLine: View {
    let title: String
    let icon: String
    let device: String
    let value: Double?
    let set: (Double) -> Void
    let editing: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 28, height: 28).background(Color.primary.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(device).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(width: 170, alignment: .leading)
            Slider(value: Binding(get: { value ?? 0 }, set: set), in: 0...1, onEditingChanged: editing).disabled(value == nil)
            Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–").monospacedDigit().foregroundColor(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

// MARK: - Edges & corners

private struct EdgesPage: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var popover = PopoverModel.shared
    @State private var selected: TapRegion = .left
    @State private var advanced = false
    @State private var practising = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Card {
                ToggleRow("Edge slides", subtitle: "Slide along an edge to change a level, switch tabs or zoom.",
                          Binding(get: { popover.slidesEnabled }, set: { popover.slidesEnabled = $0 }))
                RowDivider()
                ToggleRow("Edge and corner taps", subtitle: "Double-tap or tap and hold on an edge or a corner.",
                          Binding(get: { popover.cornersEnabled }, set: { popover.cornersEnabled = $0 }))
            }
            TrackpadDiagram(layout: settings.layout, selected: $selected,
                            slidesOn: popover.slidesEnabled, tapsOn: popover.cornersEnabled)
                .overlay(LiveFingers())
                .frame(width: 440, height: 270)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            HStack(spacing: 12) {
                LiveActivityLine().frame(maxWidth: 360)
                Button { practising = true } label: { Label("Try your gestures…", systemImage: "hand.tap") }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            HStack(spacing: 10) {
                Text("Slide with").foregroundColor(.secondary)
                Picker("", selection: $settings.layout.fingers) {
                    Text("1 finger").tag(1)
                    Text("2 fingers").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            zoneCard.padding(.top, 18)
            if selected == .left || selected == .right {
                Footnote("Second actions are Off until you pick one. Check them with Try your gestures.")
            } else if !selected.isCorner {
                Footnote("Slide left or right along this edge.")
            } else {
                Footnote("Corners always take one finger. With tap to click on, a single tap on a spot that has a tap action will not click.")
            }
            AdvancedButton { advanced = true }
        }
        .sheet(isPresented: $advanced) { EdgesAdvanced(done: { advanced = false }) }
        .sheet(isPresented: $practising) { PracticeSheet(done: { practising = false }) }
    }

    /// Off switches dim what they govern; picking something turns them back on.
    private func offNote(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "pause.circle")
            Text(text)
        }
        .font(.system(size: 11)).foregroundColor(.secondary)
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private var zoneCard: some View {
        Card {
            HStack(spacing: 12) {
                Image(systemName: selected.isCorner ? "square.dashed" : "rectangle.portrait.lefthalf.inset.filled")
                    .font(.system(size: 20)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.title).font(.system(size: 14, weight: .semibold))
                    Text(zoneHint).font(.system(size: 11.5)).foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(14)
            if let slot = slideSlot {
                RowDivider()
                if (slot == .top && !settings.layout.topEnabled) || (slot == .bottom && !settings.layout.bottomEnabled) {
                    ToggleRow("Use this edge", subtitle: "Off by default: a thumb often rests here.",
                              Binding(get: { slot == .top ? settings.layout.topEnabled : settings.layout.bottomEnabled },
                                      set: { if slot == .top { settings.layout.topEnabled = $0 } else { settings.layout.bottomEnabled = $0 } }))
                } else {
                    Group {
                        Row("Slide") { KindPicker(selection: slideBinding(slot)) }
                        if slot == .left || slot == .right {
                            let left = slot == .left
                            RowDivider()
                            Row("Slide with ⌥ held", subtitle: "Hold Option, then slide.") {
                                KindPicker(selection: slideBinding(left ? .leftOption : .rightOption))
                            }
                            RowDivider()
                            Row("Slide with \(otherFingers)", subtitle: "Slide with \(otherFingers) instead of \(mainFingers).") {
                                KindPicker(selection: slideBinding(left ? .leftAlternate : .rightAlternate))
                            }
                        }
                    }
                    .opacity(popover.slidesEnabled ? 1 : 0.45)
                    if !popover.slidesEnabled { offNote("Edge slides are off. Choosing a slide turns them on.") }
                }
            }
            RowDivider()
            Group {
                Row("Double-tap") { ActionPicker(selection: tapBinding(.doubleTap)) }
                RowDivider()
                Row("Tap and hold", subtitle: "Tap, then touch again and hold.") { ActionPicker(selection: tapBinding(.tapHold)) }
            }
            .opacity(popover.cornersEnabled ? 1 : 0.45)
            if !popover.cornersEnabled { offNote("Edge and corner taps are off. Choosing an action turns them on.") }
            if let width = widthBinding {
                RowDivider()
                Row(selected == .left || selected == .right ? "Width" : "Height") {
                    Slider(value: width, in: 0.1...0.35).frame(width: 200)
                    Text("\(Int((width.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundColor(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
        }
    }

    private var mainFingers: String { settings.layout.fingers == 1 ? "1 finger" : "2 fingers" }
    private var otherFingers: String { settings.layout.fingers == 1 ? "2 fingers" : "1 finger" }

    private var zoneHint: String {
        switch selected {
        case .left, .right: return "Slide up or down along the \(selected == .left ? "left" : "right") side."
        case .top, .bottom: return "Slide left or right along the \(selected == .top ? "top" : "bottom")."
        default: return "Tap with one finger in this corner."
        }
    }

    private var slideSlot: SlideSlot? {
        switch selected {
        case .left: return .left
        case .right: return .right
        case .top: return .top
        case .bottom: return .bottom
        default: return nil
        }
    }

    private func slideBinding(_ slot: SlideSlot) -> Binding<String> {
        Binding(get: { settings.layout.slide(slot) }, set: { settings.layout.setSlide(slot, $0) })
    }

    private func tapBinding(_ gesture: TapGesture) -> Binding<String> {
        let region = selected
        return Binding(get: { settings.layout.tap(region, gesture) }, set: { settings.layout.setTap(region, gesture, $0) })
    }

    private var widthBinding: Binding<Double>? {
        switch selected {
        case .left: return $settings.layout.leftWidth
        case .right: return $settings.layout.rightWidth
        case .top: return settings.layout.topEnabled ? $settings.layout.topHeight : nil
        case .bottom: return settings.layout.bottomEnabled ? $settings.layout.bottomHeight : nil
        default: return nil
        }
    }
}

/// The trackpad to scale. Click an edge or a corner to set it up.
private struct TrackpadDiagram: View {
    let layout: EdgeLayout
    @Binding var selected: TapRegion
    var slidesOn = true
    var tapsOn = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let corner: CGFloat = 46
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.primary.opacity(0.07))
                Text("Point & scroll").font(.system(size: 12, weight: .medium)).foregroundColor(.secondary)
                    .frame(width: w, height: h)
                strip(.left, width: w * layout.leftWidth, height: h)
                strip(.right, width: w * layout.rightWidth, height: h).offset(x: w - w * layout.rightWidth)
                if layout.topEnabled { strip(.top, width: w, height: h * layout.topHeight) }
                if layout.bottomEnabled { strip(.bottom, width: w, height: h * layout.bottomHeight).offset(y: h - h * layout.bottomHeight) }
                ForEach([TapRegion.topLeftCorner, .topRightCorner, .bottomLeftCorner, .bottomRightCorner], id: \.self) { region in
                    cornerButton(region, size: corner)
                        .offset(x: region == .topLeftCorner || region == .bottomLeftCorner ? 10 : w - corner - 10,
                                y: region == .topLeftCorner || region == .topRightCorner ? 10 : h - corner - 10)
                }
                if !layout.topEnabled { ghost(.top).frame(width: w * 0.3, height: 16).offset(x: w * 0.35, y: 6) }
                if !layout.bottomEnabled { ghost(.bottom).frame(width: w * 0.3, height: 16).offset(x: w * 0.35, y: h - 22) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        }
    }

    private func slot(_ region: TapRegion) -> SlideSlot {
        switch region {
        case .left: return .left
        case .right: return .right
        case .top: return .top
        default: return .bottom
        }
    }

    private func strip(_ region: TapRegion, width: CGFloat, height: CGFloat) -> some View {
        let kind = EdgeControlKind(rawValue: layout.slide(slot(region))) ?? .off
        let isSelected = selected == region
        return ZStack {
            Rectangle().fill(Color.accentColor.opacity(isSelected ? 0.28 : 0.1))
            HStack(spacing: 5) {
                Image(systemName: kind == .off ? "circle.slash" : kind.symbolName)
                Text(kind.title).lineLimit(1)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundColor(isSelected ? .white : .primary)
            .background(Capsule().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.1)))
            .fixedSize()
        }
        .saturation(slidesOn ? 1 : 0)
        .opacity(slidesOn ? 1 : 0.45)
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture { selected = region }
    }

    private func ghost(_ region: TapRegion) -> some View {
        RoundedRectangle(cornerRadius: 5).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .foregroundColor(Color.primary.opacity(selected == region ? 0.8 : 0.25))
            .contentShape(Rectangle())
            .onTapGesture { selected = region }
            .help("\(region.title) (off)")
    }

    private func cornerButton(_ region: TapRegion, size: CGFloat) -> some View {
        let action = TapAction(rawValue: layout.tap(region, .doubleTap)).flatMap { $0.isEnabled ? $0 : nil }
            ?? TapAction(rawValue: layout.tap(region, .tapHold)).flatMap { $0.isEnabled ? $0 : nil }
        let isSelected = selected == region
        return Image(systemName: action?.symbolName ?? "plus")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(isSelected ? .white : action == nil ? .secondary : .primary)
            .frame(width: size, height: size)
            .background(Circle().fill(isSelected ? Color.accentColor : Color.primary.opacity(action == nil ? 0.06 : 0.14)))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
            .saturation(tapsOn ? 1 : 0)
            .opacity(tapsOn ? 1 : 0.45)
            .contentShape(Circle())
            .onTapGesture { selected = region }
            .help(region.title)
    }
}

/// Each gesture the setup has, with how to do it, and a tick once it worked.
private struct PracticeSheet: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var popover = PopoverModel.shared
    @StateObject private var session = PracticeSession()
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Try your gestures").font(.system(size: 15, weight: .semibold))
                Text("Do each one on your trackpad. Actions and tab, zoom or undo steps don't run while this is open; brightness and volume do change.")
                    .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TrackpadDiagram(layout: settings.layout, selected: .constant(highlight),
                                    slidesOn: popover.slidesEnabled, tapsOn: popover.cornersEnabled)
                        .overlay(LiveFingers())
                        .allowsHitTesting(false)
                        .frame(width: 330, height: 204)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                    LiveActivityLine(idle: "Touch the trackpad: your fingers show up above.").padding(.top, 8)
                    if session.items.isEmpty {
                        Footnote("Nothing is set up yet. Give an edge a slide or a corner an action first.").padding(.top, 16)
                    } else {
                        progress.padding(.top, 16)
                        Card {
                            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { RowDivider() }
                                row(item)
                            }
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
            Divider()
            HStack {
                Button("Start over") { session.reset() }.disabled(session.done.isEmpty)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 700)
        .font(.system(size: 13))
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        // Published before the change lands: read the new setup on the next turn.
        .onReceive(settings.objectWillChange) { _ in DispatchQueue.main.async { session.reload() } }
        .onReceive(popover.objectWillChange) { _ in DispatchQueue.main.async { session.reload() } }
    }

    private var tested: Int { session.items.filter { session.done.contains($0.id) }.count }

    /// The first gesture not done yet, lit up on the diagram.
    private var highlight: TapRegion {
        guard let next = session.items.first(where: { !session.done.contains($0.id) }) else { return .left }
        switch next.goal {
        case .slide(let slot): return slot.region
        case .tap(let region, _): return region
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if tested == session.items.count {
                    Label("All tested successfully. You're ready.", systemImage: "checkmark.seal.fill")
                        .foregroundColor(.green).font(.system(size: 13, weight: .semibold))
                } else {
                    Text("\(tested) of \(session.items.count) tested").font(.system(size: 13, weight: .semibold))
                }
                Spacer()
            }
            ProgressView(value: Double(tested), total: Double(max(1, session.items.count))).tint(tested == session.items.count ? .green : .accentColor)
        }
    }

    private func isOn(_ goal: PracticeGoal) -> Bool {
        if case .slide = goal { return popover.slidesEnabled }
        return popover.cornersEnabled
    }

    private func row(_ item: PracticeSession.Item) -> some View {
        let passed = session.done.contains(item.id)
        let layout = settings.layout
        return HStack(alignment: .center, spacing: 14) {
            GestureGlyph(goal: item.goal, fingers: layout.fingers, done: passed)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.goal.title(layout)).font(.system(size: 13, weight: .semibold))
                Text(item.goal.how(layout)).font(.system(size: 11.5)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if passed {
                Label("Tested", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    .font(.system(size: 12, weight: .semibold))
                    .transition(.scale.combined(with: .opacity))
            } else if !isOn(item.goal) {
                Button("Turn on") {
                    if case .slide = item.goal { popover.slidesEnabled = true } else { popover.cornersEnabled = true }
                }
            } else {
                Text("Waiting").font(.system(size: 12)).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(session.justDone == item.id ? Color.green.opacity(0.08) : Color.clear)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: passed)
    }
}

private struct EdgesAdvanced: View {
    @ObservedObject var settings = AppSettings.shared
    let done: () -> Void

    var body: some View {
        SheetFrame(title: "Edges & corners", done: done) {
            SectionTitle("Presets")
            Card {
                Row("Start from a preset") {
                    Menu("Choose…") {
                        ForEach(EdgePreset.allCases, id: \.self) { preset in
                            Button(preset.title) { settings.layout = preset.applied(to: settings.layout) }
                        }
                    }
                    .fixedSize()
                }
            }
            SectionTitle("More edges")
            Card {
                ToggleRow("Top edge", subtitle: "Slide sideways along the top.", $settings.layout.topEnabled)
                RowDivider()
                ToggleRow("Bottom edge", subtitle: "Leave it off if your thumb rests there.", $settings.layout.bottomEnabled)
            }
            SectionTitle("Second actions")
            Card {
                Row("Left edge with ⌥") { KindPicker(selection: binding(.leftOption)) }
                RowDivider()
                Row("Right edge with ⌥") { KindPicker(selection: binding(.rightOption)) }
                RowDivider()
                Row("Left edge with \(other)") { KindPicker(selection: binding(.leftAlternate)) }
                RowDivider()
                Row("Right edge with \(other)") { KindPicker(selection: binding(.rightAlternate)) }
            }
            Footnote("Hold ⌥ while you slide, or slide with \(other). Off changes nothing.")
        }
    }

    private var other: String { settings.layout.fingers == 1 ? "2 fingers" : "1 finger" }

    private func binding(_ slot: SlideSlot) -> Binding<String> {
        Binding(get: { settings.layout.slide(slot) }, set: { settings.layout.setSlide(slot, $0) })
    }
}

// MARK: - Finger taps

private struct TapsPage: View {
    @ObservedObject var popover = PopoverModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Card {
                ForEach([3, 4, 5], id: \.self) { fingers in
                    if fingers != 3 { RowDivider() }
                    Row("\(fingers)-finger tap") {
                        if popover.gesture(fingers) == .customShortcut {
                            Button(popover.recording && popover.tapFingers == fingers ? "Press a key combo…"
                                   : customShortcutFor(fingerCount: fingers).isEmpty ? "Record shortcut"
                                   : customShortcutFor(fingerCount: fingers).displayString) {
                                if popover.recording { popover.stopRecording() } else { popover.tapFingers = fingers; popover.startRecording() }
                            }
                            .font(.system(size: 12, design: .monospaced))
                        }
                        Picker("", selection: Binding(get: { popover.gesture(fingers) }, set: { popover.setGesture(fingers, $0) })) {
                            Text("Off").tag(TapAction.none)
                            ForEach(["Mouse", "Browser", "Edit", "Window", "Media", "System", "Custom"], id: \.self) { category in
                                Divider()
                                ForEach(TapAction.allCases.filter { $0.category == category }, id: \.self) { action in
                                    Text(action.displayName).tag(action)
                                }
                            }
                        }
                        .labelsHidden().fixedSize()
                        Button("Try") { popover.tapFingers = fingers; popover.testTap() }
                            .disabled(!popover.gesture(fingers).isEnabled)
                            .help("Runs the action in 2 seconds")
                    }
                }
            }
            Footnote("A quick tap with 3, 4 or 5 fingers. Swipes, pinches and drags still go to macOS.")
            SectionTitle("Detection")
            Card {
                Row("Tap duration", subtitle: "The longest a tap may last.") {
                    Picker("", selection: Binding(get: { popover.tapDuration }, set: { popover.tapDuration = $0 })) {
                        ForEach([0.08, 0.10, 0.12, 0.15, 0.20, 0.25, 0.35], id: \.self) { value in
                            Text("\(Int(value * 1000)) ms\(value == 0.12 ? " (default)" : "")").tag(value)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                Row("Movement", subtitle: "How far fingers may drift during a tap.") {
                    Picker("", selection: Binding(get: { popover.movement }, set: { popover.movement = $0 })) {
                        Text("Strict (1.5 mm)").tag(Float(0.015))
                        Text("Default (3 mm)").tag(Float(0.03))
                        Text("Loose (5 mm)").tag(Float(0.05))
                        Text("Very loose (8 mm)").tag(Float(0.08))
                        Text("Any").tag(Float(1.0))
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                ToggleRow("Palm rejection", subtitle: "Ignore a resting palm.", Binding(get: { popover.palmRejection }, set: { popover.palmRejection = $0 }))
                RowDivider()
                ToggleRow("Ignore taps while typing", Binding(get: { popover.ignoreTyping }, set: { popover.ignoreTyping = $0 }))
            }
        }
    }
}

// MARK: - Feel

private struct FeelPage: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var popover = PopoverModel.shared
    @State private var advanced = false
    @State private var ambient = AmbientLight.shared.isRunning
    @State private var colour = LightColour.current
    @State private var glow = NudgeGlow.colour

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Card {
                Row("Strength", subtitle: "Haptics for taps and slide steps.") {
                    Picker("", selection: Binding(get: { popover.haptic }, set: { popover.haptic = $0 })) {
                        ForEach(HapticStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Button("Try") { HapticOutput.play(hapticStyle) }
                }
            }
            SectionTitle("On screen")
            Card {
                Row("Indicator", subtitle: "The level pill while you slide.") {
                    Picker("", selection: $settings.indicator) {
                        ForEach(IndicatorStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                Row("Tap results", subtitle: "Name the action a tap ran.") {
                    Picker("", selection: Binding(get: { popover.cornerAnimation }, set: { popover.cornerAnimation = $0 })) {
                        Text("In the corner").tag(true)
                        Text("Off").tag(false)
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                ToggleRow("Edge drop", subtitle: "A drop follows your finger along the screen's edge and answers edge taps: a bead, a bounce for a double-tap, a slow swell for tap and hold.",
                          Binding(get: { popover.edgeDroplet }, set: { popover.edgeDroplet = $0 }))
                RowDivider()
                ToggleRow("Corner swell", subtitle: "The screen corner swells when you tap a trackpad corner.",
                          Binding(get: { popover.cornerGlow }, set: { popover.cornerGlow = $0 }))
                RowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Glow")
                    Text("A soft light around the edge drop and the corner swell.").font(.system(size: 11)).foregroundColor(.secondary)
                    HStack(spacing: 9) {
                        Button { NudgeGlow.colour = nil; glow = nil } label: {
                            Image(systemName: "circle.slash").font(.system(size: 14))
                                .frame(width: 20, height: 20).padding(2)
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).opacity(glow == nil ? 1 : 0))
                        }
                        .buttonStyle(.plain).help("No glow")
                        ForEach(LightColour.allCases, id: \.self) { option in
                            Swatch(colour: option, selected: glow == option) {
                                NudgeGlow.colour = option
                                glow = option
                            }
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                RowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Light colour")
                    Text("For the ambient light.").font(.system(size: 11)).foregroundColor(.secondary)
                    HStack(spacing: 9) {
                        ForEach(LightColour.allCases, id: \.self) { option in
                            Swatch(colour: option, selected: colour == option) {
                                LightColour.current = option
                                colour = option
                            }
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                RowDivider()
                Row("Ambient light", subtitle: "The light laps your screen's edges until you press a key or click. Put it on a tap in Edges & corners.") {
                    Button(ambient ? "Stop" : "Start") {
                        AmbientLight.shared.toggle()
                        ambient = AmbientLight.shared.isRunning
                    }
                }
            }
            SectionTitle("Levels")
            Card {
                ToggleRow("Fine control", subtitle: "Slide inward from the edge for small steps.", $settings.fineControl)
                RowDivider()
                ToggleRow("Speed curve", subtitle: "Slow slides make small changes; a flick covers more.", $settings.speedCurve)
                RowDivider()
                ToggleRow("Notch at 50%", $settings.notchAtHalf)
                RowDivider()
                ToggleRow("Reverse direction", $settings.reverseDirection)
            }
            AdvancedButton { advanced = true }
        }
        .onAppear { ambient = AmbientLight.shared.isRunning }
        .sheet(isPresented: $advanced) { FeelAdvanced(done: { advanced = false }) }
    }
}

private struct Swatch: View {
    let colour: LightColour
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle()
                .fill(AngularGradient(colors: colour.swatch.map { Color($0) } + [Color(colour.swatch[0])], center: .center))
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2)))
                .overlay(Circle().fill(Color.white).frame(width: 7, height: 7).opacity(selected ? 1 : 0))
                .padding(2)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).opacity(selected ? 1 : 0))
        }
        .buttonStyle(.plain)
        .help(colour.title)
    }
}

private struct FeelAdvanced: View {
    @ObservedObject var settings = AppSettings.shared
    let done: () -> Void

    var body: some View {
        SheetFrame(title: "Feel", done: done) {
            SectionTitle("Slides")
            Card {
                Row("Sensitivity") {
                    Slider(value: $settings.sensitivity, in: 0.5...2.0).frame(width: 200)
                    Text(String(format: "%.1f×", settings.sensitivity)).monospacedDigit().foregroundColor(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
                RowDivider()
                ToggleRow("Hold the pointer while sliding", subtitle: "With one finger, the pointer stays where it was.", $settings.holdPointer)
            }
            SectionTitle("Haptics")
            Card {
                Row("Steps") {
                    Picker("", selection: $settings.hapticSteps) {
                        Text("1%").tag(0.01)
                        Text("5%").tag(0.05)
                        Text("10%").tag(0.1)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                }
                RowDivider()
                ToggleRow("Tap when a slide starts", $settings.tapOnSlideStart)
            }
            SectionTitle("Indicator")
            Card {
                Row("Width") {
                    Slider(value: $settings.indicatorWidth, in: 160...400, step: 10).frame(width: 200)
                    Text("\(Int(settings.indicatorWidth)) pt").monospacedDigit().foregroundColor(.secondary).frame(width: 50, alignment: .trailing)
                }
                RowDivider()
                Row("See it as it looks now") {
                    Button("Preview") {
                        LevelHUD.shared.show(symbolName: "speaker.wave.2.fill", title: "Volume", value: 0.6, force: true)
                    }
                }
                RowDivider()
                Row("Volume click", subtitle: "The click at the end of a volume slide.") {
                    Picker("", selection: $settings.volumeClick) {
                        ForEach(VolumeClick.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
            }
        }
    }
}

// MARK: - Sound & display

private struct SoundPage: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var popover = PopoverModel.shared
    @State private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Edge slides stay within these limits.").foregroundColor(.secondary)
            SectionTitle("Volume")
            Card {
                PercentSlider(title: "Lowest", value: limit(\.volumeLimits, low: true))
                RowDivider()
                PercentSlider(title: "Highest", value: limit(\.volumeLimits, low: false))
                RowDivider()
                ToggleRow("Mute at zero", $settings.muteAtZero)
            }
            SectionTitle("Brightness")
            Card {
                PercentSlider(title: "Lowest", value: limit(\.brightnessLimits, low: true))
                RowDivider()
                PercentSlider(title: "Highest", value: limit(\.brightnessLimits, low: false))
                RowDivider()
                ToggleRow("Follow the pointer", subtitle: "Changes the display the pointer is on. Now: \(popover.brightnessDevice).", $settings.followPointer)
                RowDivider()
                ToggleRow("Extra dim", subtitle: "Slide past the lowest level to dim further.", $settings.extraDim)
            }
            AdvancedButton { advanced = true }
        }
        .sheet(isPresented: $advanced) { SoundAdvanced(done: { advanced = false }) }
    }

    /// Lowest never passes highest, and the other way round.
    private func limit(_ path: ReferenceWritableKeyPath<AppSettings, LevelLimits>, low: Bool) -> Binding<Double> {
        Binding(get: { low ? settings[keyPath: path].lowest : settings[keyPath: path].highest },
                set: { value in
                    var limits = settings[keyPath: path]
                    if low { limits.lowest = min(value, limits.highest) } else { limits.highest = max(value, limits.lowest) }
                    settings[keyPath: path] = limits
                })
    }
}

private struct SoundAdvanced: View {
    @ObservedObject var settings = AppSettings.shared
    let done: () -> Void
    private let uid = VolumeControl.shared.deviceUID()
    private let device = VolumeControl.shared.deviceName() ?? "this output"

    var body: some View {
        SheetFrame(title: "Sound & display", done: done) {
            SectionTitle("This output")
            Card {
                ToggleRow("Own limits for \(device)", Binding(get: { uid.map { settings.outputLimits[$0] != nil } ?? false },
                                                               set: { on in
                    guard let uid else { return }
                    settings.outputLimits[uid] = on ? settings.volumeLimits : nil
                }))
                .disabled(uid == nil)
                if let uid, settings.outputLimits[uid] != nil {
                    RowDivider()
                    PercentSlider(title: "Lowest", value: own(uid, low: true))
                    RowDivider()
                    PercentSlider(title: "Highest", value: own(uid, low: false))
                }
            }
            Footnote("Handy for keeping headphones quieter.")
            SectionTitle("Favourite levels")
            Card {
                favourite("Favourite volume", $settings.favoriteVolume, fallback: 0.5)
                RowDivider()
                favourite("Favourite brightness", $settings.favoriteBrightness, fallback: 0.7)
            }
            Footnote("Slides pause at a favourite with a soft tap.")
        }
    }

    private func own(_ uid: String, low: Bool) -> Binding<Double> {
        Binding(get: { low ? settings.outputLimits[uid]?.lowest ?? 0 : settings.outputLimits[uid]?.highest ?? 1 },
                set: { value in
                    var limits = settings.outputLimits[uid] ?? LevelLimits()
                    if low { limits.lowest = min(value, limits.highest) } else { limits.highest = max(value, limits.lowest) }
                    settings.outputLimits[uid] = limits
                })
    }

    @ViewBuilder
    private func favourite(_ title: String, _ value: Binding<Double?>, fallback: Double) -> some View {
        Row(title) {
            if let level = value.wrappedValue {
                Slider(value: Binding(get: { level }, set: { value.wrappedValue = $0 }), in: 0...1).frame(width: 180)
                Text("\(Int((level * 100).rounded()))%").monospacedDigit().foregroundColor(.secondary).frame(width: 42, alignment: .trailing)
            }
            Toggle(title, isOn: Binding(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? fallback : nil }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

// MARK: - Apps

private enum ProfileTarget: Identifiable {
    case app(String), docked
    var id: String {
        switch self {
        case .app(let bundleID): return bundleID
        case .docked: return "docked"
        }
    }
}

private func appIcon(_ bundleID: String) -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
}

private struct AppsPage: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var editing: ProfileTarget?
    @State private var showsPaused = false

    private var front: AppRef? { AppContext.shared.frontmost }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("App profiles")
            Card {
                if settings.appProfiles.isEmpty {
                    Row("Give an app its own edges, like switching tabs in a browser.") { EmptyView() }
                } else {
                    ForEach(settings.appProfiles) { profile in
                        if profile.id != settings.appProfiles.first?.id { RowDivider() }
                        HStack(spacing: 10) {
                            Image(nsImage: appIcon(profile.bundleID)).resizable().frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.name)
                                Text(profile.profile.isEmpty ? "No changes yet" : "\(profile.profile.count) change\(profile.profile.count == 1 ? "" : "s")")
                                    .font(.system(size: 11)).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("Edit…") { editing = .app(profile.bundleID) }
                            Button { settings.appProfiles.removeAll { $0.bundleID == profile.bundleID } } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain).help("Remove \(profile.name)'s profile")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                }
                RowDivider()
                HStack(spacing: 8) {
                    Button("Add App…") { addApp() }
                    if let front, settings.profile(for: front.bundleID) == nil {
                        Button("Add \(front.name)") { add(front) }
                    }
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            Footnote("A profile changes only the slots you pick, while that app is in front.")
            SectionTitle("When docked")
            Card {
                Row("Docked profile", subtitle: "While an external display is connected\(AppContext.shared.isDocked ? " (connected now)" : "").") {
                    if settings.dockedEnabled { Button("Edit…") { editing = .docked } }
                    Toggle("Docked profile", isOn: $settings.dockedEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            Footnote("MacGesture uses the app's profile first, then the docked one, then your everyday edges.")
            SectionTitle("Paused apps")
            Card {
                Row(settings.pausedApps.isEmpty ? "MacGesture works in every app"
                    : "Paused in \(settings.pausedApps.map(\.name).joined(separator: ", "))") {
                    if !settings.pausedApps.isEmpty { Button("Manage…") { showsPaused = true } }
                }
                if let front {
                    RowDivider()
                    let paused = settings.pausedApps.contains { $0.bundleID == front.bundleID }
                    HStack(spacing: 10) {
                        Image(nsImage: appIcon(front.bundleID)).resizable().frame(width: 20, height: 20)
                        Text(front.name)
                        Spacer()
                        Button(paused ? "Resume Here" : "Pause Here") {
                            if paused { settings.pausedApps.removeAll { $0.bundleID == front.bundleID } }
                            else { settings.pausedApps.append(front) }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
            }
            Footnote("Every gesture stops while a paused app is in front, for apps with their own trackpad controls.")
        }
        .sheet(item: $editing) { target in ProfileEditor(target: target, done: { editing = nil }) }
        .sheet(isPresented: $showsPaused) { PausedAppsSheet(done: { showsPaused = false }) }
    }

    private func add(_ app: AppRef) {
        guard settings.profile(for: app.bundleID) == nil else { return }
        settings.appProfiles.append(AppProfile(bundleID: app.bundleID, name: app.name))
        editing = .app(app.bundleID)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        add(AppRef(bundleID: id, name: name))
    }
}

private struct PausedAppsSheet: View {
    @ObservedObject var settings = AppSettings.shared
    let done: () -> Void
    var body: some View {
        SheetFrame(title: "Paused apps", subtitle: "MacGesture stays out of the way in these", done: done) {
            Card {
                ForEach(settings.pausedApps) { app in
                    if app.id != settings.pausedApps.first?.id { RowDivider() }
                    HStack(spacing: 10) {
                        Image(nsImage: appIcon(app.bundleID)).resizable().frame(width: 22, height: 22)
                        Text(app.name)
                        Spacer()
                        Button("Resume") { settings.pausedApps.removeAll { $0.bundleID == app.bundleID } }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
            }
            .padding(.top, 16)
        }
    }
}

/// One profile's overrides. Every slot keeps the everyday setup until switched on here.
private struct ProfileEditor: View {
    @ObservedObject var settings = AppSettings.shared
    let target: ProfileTarget
    let done: () -> Void

    private var title: String {
        switch target {
        case .app(let id): return settings.profile(for: id)?.name ?? id
        case .docked: return "Docked"
        }
    }

    private var profile: Binding<LayoutProfile> {
        Binding(get: {
            switch target {
            case .app(let id): return settings.profile(for: id)?.profile ?? LayoutProfile()
            case .docked: return settings.dockedProfile
            }
        }, set: { new in
            switch target {
            case .app(let id):
                if let index = settings.appProfiles.firstIndex(where: { $0.bundleID == id }) { settings.appProfiles[index].profile = new }
            case .docked: settings.dockedProfile = new
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if case .app(let id) = target {
                    Image(nsImage: appIcon(id)).resizable().frame(width: 36, height: 36)
                } else {
                    Image(systemName: "display.2").font(.system(size: 24)).frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(target.id == "docked" ? "While an external display is connected" : "While \(title) is in front").foregroundColor(.secondary)
                }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Text("Turn on only the slots you want to change. Everything else keeps your everyday setup.")
                .font(.system(size: 11.5)).foregroundColor(.secondary).padding(.horizontal, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle("Slides")
                    Card { slideRows([.left, .right, .top, .bottom]) }
                    SectionTitle("Layers")
                    Card { slideRows([.leftOption, .rightOption, .leftAlternate, .rightAlternate]) }
                    SectionTitle("Taps")
                    Card { tapRows }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
        }
        .frame(width: 580, height: 600)
        .font(.system(size: 13))
    }

    private func slideTitle(_ slot: SlideSlot) -> String {
        let other = settings.layout.fingers == 1 ? "2 fingers" : "1 finger"
        switch slot {
        case .left: return "Left edge"
        case .right: return "Right edge"
        case .top: return "Top edge"
        case .bottom: return "Bottom edge"
        case .leftOption: return "Left edge + ⌥"
        case .rightOption: return "Right edge + ⌥"
        case .leftAlternate: return "Left edge, \(other)"
        case .rightAlternate: return "Right edge, \(other)"
        }
    }

    @ViewBuilder
    private func slideRows(_ slots: [SlideSlot]) -> some View {
        ForEach(slots, id: \.self) { slot in
            if slot != slots.first { RowDivider() }
            OverrideRow(title: slideTitle(slot), everyday: kindTitle(settings.layout.slide(slot)),
                        isOn: Binding(get: { profile.wrappedValue.slides[slot.rawValue] != nil },
                                      set: { profile.wrappedValue.slides[slot.rawValue] = $0 ? settings.layout.slide(slot) : nil })) {
                KindPicker(selection: Binding(get: { profile.wrappedValue.slides[slot.rawValue] ?? kSlideOff },
                                              set: { profile.wrappedValue.slides[slot.rawValue] = $0 }))
            }
        }
    }

    private var tapRows: some View {
        let slots = TapRegion.allCases.flatMap { region in TapGesture.allCases.map { (region, $0) } }
        return ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
            let key = tapSlotKey(slot.0, slot.1)
            if index > 0 { RowDivider() }
            OverrideRow(title: "\(slot.0.title) \(slot.1.title.lowercased())", everyday: actionTitle(settings.layout.tap(slot.0, slot.1)),
                        isOn: Binding(get: { profile.wrappedValue.taps[key] != nil },
                                      set: { profile.wrappedValue.taps[key] = $0 ? settings.layout.tap(slot.0, slot.1) : nil })) {
                ActionPicker(selection: Binding(get: { profile.wrappedValue.taps[key] ?? kTapNone },
                                                set: { profile.wrappedValue.taps[key] = $0 }))
            }
        }
    }
}

private struct OverrideRow<Picker: View>: View {
    let title: String
    let everyday: String
    let isOn: Binding<Bool>
    @ViewBuilder let picker: () -> Picker

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("Everyday: \(everyday)").font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            if isOn.wrappedValue { picker() }
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var popover = PopoverModel.shared
    @ObservedObject var clipboard = ClipboardHistory.shared
    @ObservedObject var updates = UpdateChecker.shared
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Card {
                if #available(macOS 13.0, *) {
                    ToggleRow("Open at login", Binding(get: { popover.openAtLogin }, set: { popover.openAtLogin = $0 }))
                    RowDivider()
                }
                ToggleRow("Show in the Dock while Settings is open", $settings.showInDock)
            }
            SectionTitle("Appearance")
            Card {
                Row("Theme") {
                    Picker("", selection: $settings.theme) {
                        ForEach(AppTheme.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
                RowDivider()
                Row("Menu bar shows") {
                    Picker("", selection: $settings.menuBar) {
                        ForEach(MenuBarContent.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                ToggleRow("Scroll the icon to change volume", subtitle: "Hold ⌥ for brightness.", $settings.scrollIcon)
            }
            SectionTitle("Clipboard history")
            Card {
                Row("Keep") {
                    Picker("", selection: Binding(get: { clipboard.limit }, set: { clipboard.limit = $0; settings.objectWillChange.send() })) {
                        ForEach(ClipboardHistory.limits, id: \.self) { Text("\($0) copies").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                ToggleRow("Include images", subtitle: "Up to 256 MB of them; the oldest go first.",
                          Binding(get: { clipboard.includeImages }, set: { clipboard.includeImages = $0; settings.objectWillChange.send() }))
                RowDivider()
                Row("Kept in memory, never on disk", subtitle: clipboard.isWatching ? "\(clipboard.items.count) kept now" : "Not keeping copies") {
                    Button("Clear History") { clipboard.clear() }.disabled(clipboard.items.isEmpty)
                }
            }
            Footnote("Put Clipboard History on a tap, and MacGesture starts keeping your copies. Passwords from password managers are skipped.")
            SectionTitle("Shortcuts")
            Card {
                ForEach(HotKeyID.allCases, id: \.self) { id in
                    if id != HotKeyID.allCases.first { RowDivider() }
                    Row(id.title, subtitle: id == .edgeMap ? "Hold it to see what every edge does." : nil) { HotKeyRecorder(id: id) }
                }
            }
            SectionTitle("Updates")
            Card {
                ToggleRow("Check automatically", subtitle: "Once a day. Nothing installs without you.",
                          Binding(get: { updates.checkAutomatically }, set: { updates.checkAutomatically = $0; settings.objectWillChange.send() }))
                RowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    if !updates.statusText.isEmpty { Text(updates.statusText) }
                    if let last = updates.lastChecked {
                        Text("Last checked: \(last.formatted(date: .abbreviated, time: .shortened))").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    HStack {
                        Button("Check now") { updates.checkNow() }.disabled(updates.status == .checking)
                        Button("GitHub Releases…") { updates.openReleases() }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            Footnote("Checking asks GitHub for the latest version number. MacGesture sends nothing else and downloads nothing.")
            SectionTitle("Help")
            Card {
                Row("Getting started") {
                    Button("Open Guide") {
                        if let url = URL(string: "https://github.com/is-harshul/mac-gesture#readme") { NSWorkspace.shared.open(url) }
                    }
                }
                RowDivider()
                ToggleRow("Debug logging", subtitle: "Prints gesture decisions when run from Terminal.",
                          Binding(get: { popover.debugLogging }, set: { popover.debugLogging = $0 }))
                RowDivider()
                Row("Version") { Text(version).monospacedDigit().foregroundColor(.secondary) }
            }
        }
    }
}

/// Records a global shortcut. Esc cancels; Delete clears it.
private struct HotKeyRecorder: View {
    let id: HotKeyID
    @State private var recording = false
    @State private var binding: HotKeyBinding?
    @State private var monitor: Any?

    private static var active: [() -> Void] = []
    static func stopAll() { active.forEach { $0() }; active.removeAll() }

    var body: some View {
        HStack(spacing: 6) {
            Button(recording ? "Press keys…" : binding?.displayString ?? "Record…") { recording ? stop() : start() }
                .font(.system(size: 12, design: binding == nil || recording ? .default : .monospaced))
            if binding != nil, !recording {
                Button { HotKeys.shared.set(nil, for: id); binding = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                }
                .buttonStyle(.plain).help("Clear shortcut")
            }
        }
        .onAppear { binding = HotKeys.shared.binding(for: id) }
        .onDisappear { stop() }
    }

    private func start() {
        HotKeyRecorder.stopAll()
        recording = true
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let bare = event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
            if event.keyCode == 53 && bare { stop(); return nil }                       // Esc
            if (event.keyCode == 51 || event.keyCode == 117) && bare {                 // Delete
                HotKeys.shared.set(nil, for: id); binding = nil; stop(); return nil
            }
            guard let new = HotKeyBinding.from(event: event) else { NSSound.beep(); return nil }
            binding = new
            stop()
            HotKeys.shared.set(new, for: id)
            return nil
        }
        HotKeyRecorder.active.append { stop() }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeys.shared.resume()
    }
}
