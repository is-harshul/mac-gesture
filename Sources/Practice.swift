import AppKit
import SwiftUI

// MARK: - What the edges just recognized

enum GestureReport {
    case slideBegan(SlideSlot, EdgeControlKind)
    case slideEnded(SlideSlot, EdgeControlKind, travel: Double, cancelled: Bool)
    case firstTap(TapRegion)
    case tap(TapRegion, TapGesture, TapAction)
    case rejected(String)
}

/// Live fingers and recognized gestures, for the settings window. Costs nothing
/// unless a view is watching: the touch path checks `isWatching` first.
final class GestureMonitor: ObservableObject {
    static let shared = GestureMonitor()

    /// Palm-filtered fingers, trackpad coordinates (y = 0 at the bottom).
    @Published private(set) var fingers: [TouchContact] = []
    /// One line about the last thing that happened.
    @Published private(set) var activity: String?
    @Published private(set) var activityIsGood = false

    /// While practising, tap actions and tab/zoom/undo steps are recognized but not run.
    var practicing = false
    var onReport: ((GestureReport) -> Void)?

    private(set) var isWatching = false
    private var watchers = 0
    private var pending: [TouchContact] = []
    private var publishScheduled = false
    private var clearActivity: DispatchWorkItem?

    func watch() { watchers += 1; isWatching = true }
    func unwatch() {
        watchers = max(0, watchers - 1)
        isWatching = watchers > 0
        if !isWatching { fingers = []; activity = nil; practicing = false; onReport = nil }
    }

    /// Main thread, every touch frame while watching. Frames arrive in batches:
    /// keep the newest and publish once per run loop turn, so the dots follow
    /// the fingers at the trackpad's own rate without queueing stale positions.
    func feed(_ contacts: [TouchContact]?, at now: Double) {
        pending = contacts ?? []
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.publishScheduled = false
            if self.pending != self.fingers { self.fingers = self.pending }
        }
    }

    /// Main thread.
    func report(_ report: GestureReport) {
        switch report {
        case .slideBegan(_, let kind):
            say("Sliding · \(kind.title)", good: true, hold: true)
        case .slideEnded(_, let kind, let travel, let cancelled):
            if cancelled { say("\(kind.title) slide stopped", good: false) }
            else if travel >= kPracticeSlideTravel { say("\(kind.title) slide ✓", good: true) }
        case .firstTap(let region):
            say("\(region.title): one tap. Tap again, or tap again and hold.", good: true)
        case .tap(let region, let gesture, let action):
            say("\(gesture.title) · \(region.title) → \(action.shortName)\(practicing ? " (not run while practising)" : "")", good: true)
        case .rejected(let reason):
            say(reason, good: false)
        }
        onReport?(report)
    }

    private func say(_ text: String, good: Bool, hold: Bool = false) {
        activity = text
        activityIsGood = good
        clearActivity?.cancel()
        guard !hold else { return }
        let work = DispatchWorkItem { [weak self] in self?.activity = nil }
        clearActivity = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
}

// MARK: - Practice

/// The gestures the current setup has, and which of them worked this time.
final class PracticeSession: ObservableObject {
    struct Item: Identifiable {
        let goal: PracticeGoal
        var id: String { "\(goal)" }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var done: Set<String> = []
    @Published private(set) var justDone: String?

    func start() {
        reload()
        let monitor = GestureMonitor.shared
        monitor.watch()
        monitor.practicing = true
        monitor.onReport = { [weak self] report in self?.handle(report) }
    }

    func stop() {
        let monitor = GestureMonitor.shared
        monitor.practicing = false
        monitor.onReport = nil
        monitor.unwatch()
    }

    func reload() {
        // The saved setup, so gestures whose switch is off still show, with a way to turn it on.
        let layout = AppSettings.shared.layout
        let next = layout.practiceGoals().filter { goal in
            guard case .tap(let region, let gesture) = goal else { return true }
            guard let action = TapAction(rawValue: layout.tap(region, gesture)) else { return false }
            return action.isEnabled && action != .customShortcut
        }
        guard next != items.map(\.goal) else { return }
        items = next.map(Item.init)
    }

    func reset() { done = []; justDone = nil }

    private func handle(_ report: GestureReport) {
        let goal: PracticeGoal
        switch report {
        case .slideEnded(let slot, _, let travel, let cancelled):
            guard !cancelled, travel >= kPracticeSlideTravel else { return }
            goal = .slide(slot)
        case .tap(let region, let gesture, _):
            goal = .tap(region, gesture)
        default:
            return
        }
        let id = Item(goal: goal).id
        guard items.contains(where: { $0.id == id }) else { return }
        done.insert(id)
        justDone = id
    }
}

// MARK: - Words

extension SlideSlot {
    var side: String {
        switch self {
        case .left, .leftOption, .leftAlternate: return "left"
        case .right, .rightOption, .rightAlternate: return "right"
        case .top: return "top"
        case .bottom: return "bottom"
        }
    }
    var isVertical: Bool { self != .top && self != .bottom }
    var region: TapRegion {
        switch side {
        case "left": return .left
        case "right": return .right
        case "top": return .top
        default: return .bottom
        }
    }
}

extension PracticeGoal {
    func title(_ layout: EdgeLayout) -> String {
        switch self {
        case .slide(let slot):
            let kind = EdgeControlKind(rawValue: layout.slide(slot)) ?? .off
            let other = layout.fingers == 1 ? "2 fingers" : "1 finger"
            let layer = slot == .leftOption || slot == .rightOption ? ", with ⌥"
                : slot == .leftAlternate || slot == .rightAlternate ? ", with \(other)" : ""
            return "\(kind.title) · \(slot.region.title.lowercased())\(layer)"
        case .tap(let region, let gesture):
            let action = TapAction(rawValue: layout.tap(region, gesture))?.shortName ?? ""
            return "\(action) · \(gesture.title.lowercased()) \(region.title.lowercased())"
        }
    }

    /// Where and how to touch, in plain words.
    func how(_ layout: EdgeLayout) -> String {
        let main = layout.fingers == 1 ? "one finger" : "two fingers"
        let other = layout.fingers == 1 ? "two fingers" : "one finger"
        switch self {
        case .slide(let slot):
            let along = slot.isVertical ? "then slide up or down along it" : "then slide left or right along it"
            let start = "Put \(slot.isLayer && (slot == .leftAlternate || slot == .rightAlternate) ? other : main) right at the \(slot.side) edge of the trackpad, \(along)."
            if slot == .leftOption || slot == .rightOption { return "Hold ⌥ Option. " + start }
            return start + " Start at the edge, not in the middle."
        case .tap(let region, let gesture):
            let fingers = region.isCorner ? "one finger" : main
            let place = region.isCorner ? "in the \(region.title.lowercased())" : "on the \(region.title.lowercased())"
            switch gesture {
            case .doubleTap: return "With \(fingers), tap twice quickly \(place), lightly, without pressing down."
            case .tapHold: return "With \(fingers), tap once \(place), then touch again and keep resting there for a moment."
            }
        }
    }
}

// MARK: - Illustration

/// A little trackpad showing where to touch and how, on a loop.
struct GestureGlyph: View {
    let goal: PracticeGoal
    let fingers: Int
    var done = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in
            Canvas { ctx, size in draw(ctx, size, t: context.date.timeIntervalSinceReferenceDate) }
        }
        .frame(width: 74, height: 50)
    }

    private var zone: (CGSize) -> CGRect {
        { size in
            let w = size.width, h = size.height
            switch goal {
            case .slide(let slot):
                switch slot.side {
                case "left": return CGRect(x: 0, y: 0, width: w * 0.22, height: h)
                case "right": return CGRect(x: w * 0.78, y: 0, width: w * 0.22, height: h)
                case "top": return CGRect(x: 0, y: 0, width: w, height: h * 0.24)
                default: return CGRect(x: 0, y: h * 0.76, width: w, height: h * 0.24)
                }
            case .tap(let region, _):
                let c = min(w, h) * 0.34
                switch region {
                case .topLeftCorner: return CGRect(x: 0, y: 0, width: c, height: c)
                case .topRightCorner: return CGRect(x: w - c, y: 0, width: c, height: c)
                case .bottomLeftCorner: return CGRect(x: 0, y: h - c, width: c, height: c)
                case .bottomRightCorner: return CGRect(x: w - c, y: h - c, width: c, height: c)
                case .left: return CGRect(x: 0, y: 0, width: w * 0.22, height: h)
                case .right: return CGRect(x: w * 0.78, y: 0, width: w * 0.22, height: h)
                case .top: return CGRect(x: 0, y: 0, width: w, height: h * 0.24)
                case .bottom: return CGRect(x: 0, y: h * 0.76, width: w, height: h * 0.24)
                }
            }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, t: Double) {
        var ctx = context
        let pad = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8)
        ctx.fill(pad, with: .color(.primary.opacity(0.07)))
        ctx.stroke(pad, with: .color(.primary.opacity(0.2)), lineWidth: 1)
        let rect = zone(size)
        let tint: Color = done ? .green : .accentColor
        ctx.clip(to: pad)
        ctx.fill(Path(rect), with: .color(tint.opacity(0.22)))

        let count: Int
        switch goal {
        case .slide(let slot):
            count = (slot == .leftAlternate || slot == .rightAlternate) ? (fingers == 1 ? 2 : 1) : fingers
            let phase = (sin(t * 2.4) + 1) / 2
            let center: CGPoint = slot.isVertical
                ? CGPoint(x: rect.midX, y: rect.minY + 10 + (rect.height - 20) * phase)
                : CGPoint(x: rect.minX + 12 + (rect.width - 24) * phase, y: rect.midY)
            dots(ctx, center, count: count, vertical: slot.isVertical, tint: tint, alpha: 1, radius: 4.5)
            if slot == .leftOption || slot == .rightOption {
                ctx.draw(Text("⌥").font(.system(size: 11, weight: .bold)), at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        case .tap(let region, let gesture):
            count = region.isCorner ? 1 : fingers
            let cycle = t.truncatingRemainder(dividingBy: 1.8)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let vertical = region == .left || region == .right
            switch gesture {
            case .doubleTap:
                // Two quick touches, then a rest.
                let on = (cycle < 0.18) || (cycle > 0.32 && cycle < 0.5)
                if on { dots(ctx, center, count: count, vertical: vertical, tint: tint, alpha: 1, radius: 4.5) }
                if cycle > 0.32 && cycle < 0.9 {
                    let grow = (cycle - 0.32) / 0.58
                    ring(ctx, center, radius: 5 + 9 * grow, alpha: 1 - grow, tint: tint)
                }
            case .tapHold:
                // A touch, a gap, then a touch that stays while a ring fills.
                if cycle < 0.18 { dots(ctx, center, count: count, vertical: vertical, tint: tint, alpha: 1, radius: 4.5) }
                if cycle > 0.34 && cycle < 1.55 {
                    dots(ctx, center, count: count, vertical: vertical, tint: tint, alpha: 1, radius: 4.5)
                    let fill = min(1, (cycle - 0.34) / 0.9)
                    var arc = Path()
                    arc.addArc(center: center, radius: 9, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fill), clockwise: false)
                    ctx.stroke(arc, with: .color(tint), lineWidth: 2)
                }
            }
        }
    }

    private func dots(_ ctx: GraphicsContext, _ center: CGPoint, count: Int, vertical: Bool, tint: Color, alpha: Double, radius: CGFloat) {
        let gap: CGFloat = count > 1 ? 5 : 0
        for i in 0..<count {
            let offset = (CGFloat(i) - CGFloat(count - 1) / 2) * gap * 2
            let p = vertical ? CGPoint(x: center.x + offset, y: center.y) : CGPoint(x: center.x, y: center.y + offset)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                     with: .color(tint.opacity(alpha)))
        }
    }

    private func ring(_ ctx: GraphicsContext, _ center: CGPoint, radius: CGFloat, alpha: Double, tint: Color) {
        ctx.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                   with: .color(tint.opacity(max(0, alpha))), lineWidth: 1.5)
    }
}

// MARK: - Live fingers

/// Your fingers, where they are on the trackpad, drawn over a diagram of it.
struct LiveFingers: View {
    @ObservedObject var monitor = GestureMonitor.shared

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(monitor.fingers, id: \.id) { finger in
                    Circle()
                        .fill(Color.accentColor.opacity(0.85))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 2))
                        .frame(width: 26, height: 26)
                        .position(x: finger.x * geo.size.width, y: (1 - finger.y) * geo.size.height)
                }
            }
            .transaction { $0.animation = nil }
            .drawingGroup()
        }
        .allowsHitTesting(false)
        .onAppear { monitor.watch() }
        .onDisappear { monitor.unwatch() }
    }
}

/// What the trackpad just recognized, under the diagram.
struct LiveActivityLine: View {
    @ObservedObject var monitor = GestureMonitor.shared
    var idle = "Touch the trackpad: your fingers show up here."

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: monitor.activity == nil ? "hand.point.up.left" : monitor.activityIsGood ? "checkmark.circle.fill" : "info.circle")
                .foregroundColor(monitor.activity == nil ? .secondary : monitor.activityIsGood ? .green : .orange)
            Text(monitor.activity ?? idle)
                .foregroundColor(monitor.activity == nil ? .secondary : .primary)
                .lineLimit(2)
        }
        .font(.system(size: 11.5))
        .frame(maxWidth: .infinity)
    }
}
