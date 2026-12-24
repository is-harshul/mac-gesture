import AppKit
import SwiftUI

/// Feedback in the screen corner that matches the trackpad corner. The first tap
/// sends a ripple out of the corner; the second grows a chip naming the action,
/// which then shrinks back into the corner.
final class CornerFeedback {
    static let shared = CornerFeedback()
    static let size = NSSize(width: 340, height: 120)
    static let defaultsKey = "cornerFeedback"

    let model = CornerFeedbackModel()
    private var panel: NSPanel?
    private var leaving: DispatchWorkItem?
    private var ordering: DispatchWorkItem?

    var enabled: Bool {
        get { defaults.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Main thread. The first tap of a double-tap.
    func ping(_ corner: Corner) {
        guard enabled, !(model.showsChip && model.corner == corner) else { return }
        present(corner)
        model.ripple &+= 1
        withAnimation(.easeOut(duration: 0.18)) { model.glow = true }
        scheduleLeave(after: 0.45)
    }

    /// Main thread. The action fired.
    func fire(_ corner: Corner, action: TapAction) {
        guard enabled else { return }
        present(corner)
        model.title = action.shortName
        model.icon = action.symbolName
        model.ripple &+= 1
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.68)) {
            model.showsChip = true
            model.glow = true
        }
        scheduleLeave(after: 1.3)
    }

    private func present(_ corner: Corner) {
        ordering?.cancel()
        ordering = nil
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if model.corner != corner || !panel.isVisible {
            // A different corner starts from nothing rather than flying across the screen.
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                model.showsChip = false
                model.glow = false
                model.corner = corner
            }
        }
        let area = screen.visibleFrame
        let size = Self.size
        let x = corner.isLeft ? area.minX : area.maxX - size.width
        let y = corner.isTop ? area.maxY - size.height : area.minY
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: false)
        panel.orderFrontRegardless()
    }

    private func scheduleLeave(after delay: TimeInterval) {
        leaving?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(self.reduceMotion ? .easeIn(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.9)) {
                self.model.showsChip = false
                self.model.glow = false
            }
            let order = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
            self.ordering = order
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: order)
        }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CornerFeedbackView(model: model))
        return panel
    }
}

extension Corner {
    var isLeft: Bool { self == .topLeftCorner || self == .bottomLeftCorner }
    var isTop: Bool { self == .topLeftCorner || self == .topRightCorner }

    var alignment: Alignment {
        switch self {
        case .topLeftCorner: return .topLeading
        case .topRightCorner: return .topTrailing
        case .bottomLeftCorner: return .bottomLeading
        case .bottomRightCorner: return .bottomTrailing
        }
    }

    var unitPoint: UnitPoint {
        switch self {
        case .topLeftCorner: return .topLeading
        case .topRightCorner: return .topTrailing
        case .bottomLeftCorner: return .bottomLeading
        case .bottomRightCorner: return .bottomTrailing
        }
    }
}

final class CornerFeedbackModel: ObservableObject {
    @Published var corner: Corner = .topLeftCorner
    /// Each new value draws one ripple.
    @Published var ripple = 0
    @Published var glow = false
    @Published var showsChip = false
    @Published var title = ""
    @Published var icon = "circle"
}

private struct CornerFeedbackView: View {
    @ObservedObject var model: CornerFeedbackModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let corner = model.corner
        ZStack(alignment: corner.alignment) {
            // A soft wash of light that pools in the corner.
            RadialGradient(colors: [Color.accentColor.opacity(0.32), Color.accentColor.opacity(0)],
                           center: corner.unitPoint, startRadius: 0, endRadius: 150)
                .opacity(model.glow ? 1 : 0)
            if model.ripple > 0 && !reduceMotion {
                Ripple().id(model.ripple)
                    .offset(x: corner.isLeft ? -Ripple.size / 2 : Ripple.size / 2,
                            y: corner.isTop ? -Ripple.size / 2 : Ripple.size / 2)
            }
            if model.showsChip {
                chip
                    .padding(14)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.15, anchor: corner.unitPoint).combined(with: .opacity))
            }
        }
        .frame(width: CornerFeedback.size.width, height: CornerFeedback.size.height, alignment: corner.alignment)
    }

    private var chip: some View {
        HStack(spacing: 8) {
            Image(systemName: model.icon).font(.system(size: 14, weight: .semibold))
                .foregroundColor(.accentColor)
            Text(model.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(BlurBackground().clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
    }
}

/// One ring that leaves the corner and fades.
private struct Ripple: View {
    static let size: CGFloat = 120
    @State private var spread = false

    var body: some View {
        Circle()
            .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2.5)
            .frame(width: Self.size, height: Self.size)
            .scaleEffect(spread ? 1 : 0.1)
            .opacity(spread ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.55)) { spread = true } }
    }
}

/// Window-backdrop blur for floating panels, which SwiftUI materials don't give a clear window.
struct BlurBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}
