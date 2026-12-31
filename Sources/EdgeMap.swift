import AppKit
import SwiftUI

/// A floating map of the trackpad: what each edge, corner and tap does right now.
/// Hides itself after a few seconds, or at the next click or key.
final class EdgeMapHUD {
    static let shared = EdgeMapHUD()
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private var monitor: Any?
    private var hiding = false

    var isVisible: Bool { panel?.isVisible == true && !hiding }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let host = NSHostingView(rootView: EdgeMapView())
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        panel.setContentSize(size)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
        }
        let wasVisible = isVisible
        hiding = false
        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                panel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
            }
        }
        hideTimer?.invalidate()
        let timer = Timer(timeInterval: 6, repeats: false) { [weak self] _ in self?.hide() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] _ in
                self?.hide()
            }
        }
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let panel, panel.isVisible, !hiding else { return }
        hiding = true
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, self.hiding else { return }
            self.hiding = false
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}

/// One line of the map.
struct EdgeMapEntry: Identifiable {
    let id: String
    let icon: String
    let gesture: String
    let action: String
}

/// What the map shows, read from the layout in force now (profiles applied).
struct EdgeMapContent {
    var left: EdgeControlKind = .off
    var right: EdgeControlKind = .off
    var top: EdgeControlKind?
    var bottom: EdgeControlKind?
    var corners: [Corner: TapAction] = [:]
    var entries: [EdgeMapEntry] = []
    var profile: String?

    static func current() -> EdgeMapContent {
        let edges = EdgeController.shared
        let layout = AppContext.shared.layout
        var content = EdgeMapContent()
        content.profile = AppContext.shared.activeProfileName
        let kind = { (slot: SlideSlot) in EdgeControlKind(rawValue: layout.slide(slot)) ?? .off }
        let fingerWord = layout.fingers == 1 ? "1-finger" : "2-finger"
        let otherWord = layout.fingers == 1 ? "2-finger" : "1-finger"
        if edges.slidesEnabled {
            content.left = kind(.left)
            content.right = kind(.right)
            if layout.topEnabled { content.top = kind(.top) }
            if layout.bottomEnabled { content.bottom = kind(.bottom) }
            let slides: [(SlideSlot, String)] = [
                (.left, "Left edge \(fingerWord) slide"), (.right, "Right edge \(fingerWord) slide"),
                (.top, "Top edge slide"), (.bottom, "Bottom edge slide"),
                (.leftOption, "Left edge slide with ⌥"), (.rightOption, "Right edge slide with ⌥"),
                (.leftAlternate, "Left edge \(otherWord) slide"), (.rightAlternate, "Right edge \(otherWord) slide"),
            ]
            for (slot, gesture) in slides {
                let k = kind(slot)
                guard k != .off else { continue }
                if slot == .top && !layout.topEnabled { continue }
                if slot == .bottom && !layout.bottomEnabled { continue }
                content.entries.append(EdgeMapEntry(id: "slide-\(slot.rawValue)", icon: k.symbolName, gesture: gesture, action: k.title))
            }
        }
        if edges.cornersEnabled {
            for region in TapRegion.allCases {
                for gesture in TapGesture.allCases {
                    guard let action = edges.tapAction(region, gesture) else { continue }
                    if let corner = Corner(rawValue: region.rawValue), gesture == .doubleTap { content.corners[corner] = action }
                    content.entries.append(EdgeMapEntry(id: "tap-\(region.rawValue)-\(gesture.rawValue)", icon: action.symbolName,
                                                        gesture: "\(region.title) \(gesture.title.lowercased())", action: action.shortName))
                }
            }
        }
        for g in [gesture3, gesture4, gesture5] where g.action.isEnabled {
            let name = g.action == .customShortcut ? customShortcutFor(fingerCount: g.fingerCount).displayString : g.action.shortName
            content.entries.append(EdgeMapEntry(id: "tap-\(g.fingerCount)", icon: g.action.symbolName,
                                                gesture: "\(g.fingerCount)-finger tap", action: name))
        }
        return content
    }
}

extension TapRegion {
    var title: String {
        switch self {
        case .left: return "Left edge"
        case .right: return "Right edge"
        case .top: return "Top edge"
        case .bottom: return "Bottom edge"
        case .topLeftCorner: return "Top-left corner"
        case .topRightCorner: return "Top-right corner"
        case .bottomLeftCorner: return "Bottom-left corner"
        case .bottomRightCorner: return "Bottom-right corner"
        }
    }
}

extension TapGesture {
    var title: String { self == .doubleTap ? "Double-tap" : "Tap and hold" }
}

private struct EdgeMapView: View {
    let content = EdgeMapContent.current()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Trackpad map").font(.system(size: 15, weight: .semibold))
                if let profile = content.profile {
                    Text(profile).font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
                }
                Spacer(minLength: 16)
                if !isEnabled {
                    Text("Paused").font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
                }
            }
            EdgeMapDiagram(content: content).frame(width: 360, height: 210)
            if content.entries.isEmpty {
                Text("Nothing is set up yet. Open MacGesture from the menu bar to assign edges, corners and taps.")
                    .font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(content.entries) { entry in
                        HStack(spacing: 9) {
                            Image(systemName: entry.icon).frame(width: 18)
                            Text(entry.gesture).foregroundColor(.secondary)
                            Spacer(minLength: 12)
                            Text(entry.action).fontWeight(.medium)
                        }
                        .font(.system(size: 12))
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(BlurBackground(material: .hudWindow).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("MacGesture trackpad map")
    }
}

/// The trackpad drawn to scale: edge strips are a fifth of the width, corners 14%.
struct EdgeMapDiagram: View {
    let content: EdgeMapContent

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            let strip = width * 0.2
            let corner = min(width, height) * 0.22
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05))
                zone(content.left, width: strip, height: height)
                zone(content.right, width: strip, height: height).offset(x: width - strip)
                if let top = content.top { zone(top, width: width, height: height * 0.15) }
                if let bottom = content.bottom { zone(bottom, width: width, height: height * 0.15).offset(y: height * 0.85) }
                ForEach(Corner.allCases, id: \.self) { c in
                    cornerBadge(content.corners[c], size: corner)
                        .offset(x: c.isLeft ? 0 : width - corner, y: c.isTop ? 0 : height - corner)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.18)))
        }
    }

    private func zone(_ kind: EdgeControlKind, width: CGFloat, height: CGFloat) -> some View {
        let on = kind != .off
        return VStack(spacing: 5) {
            Image(systemName: on ? kind.symbolName : "slider.vertical.3").font(.system(size: 15))
            Text(on ? kind.title : "Off").font(.system(size: 10, weight: .medium)).lineLimit(1)
        }
        .foregroundColor(Color.primary.opacity(on ? 0.9 : 0.3))
        .frame(width: width, height: height)
        .background(Color.primary.opacity(on ? 0.08 : 0.015))
        .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
    }

    private func cornerBadge(_ action: TapAction?, size: CGFloat) -> some View {
        ZStack {
            if let action {
                Rectangle().fill(Color.accentColor.opacity(0.22))
                Image(systemName: action.symbolName).font(.system(size: 13, weight: .semibold)).foregroundColor(.accentColor)
            }
        }
        .frame(width: size, height: size)
        .help(action?.shortName ?? "")
    }
}
