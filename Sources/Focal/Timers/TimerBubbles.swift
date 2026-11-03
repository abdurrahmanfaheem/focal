import AppKit
import Combine
import SwiftUI

/// Owns one floating panel per timer and keeps them snapped and stacked in screen corners.
final class TimerBubbles {
    static let shared = TimerBubbles()

    private let store = TimerStore.shared
    private var panels: [UUID: BubblePanel] = [:]
    private var bag = Set<AnyCancellable>()
    private static let margin: CGFloat = 14
    private static let spacing: CGFloat = 10

    func start() {
        store.$timers
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.sync($0) }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.relayout(animated: false) }
            .store(in: &bag)
    }

    private func sync(_ timers: [FocusTimer]) {
        let ids = Set(timers.map(\.id))
        for (id, panel) in panels where !ids.contains(id) {
            panel.disappear()
            panels[id] = nil
        }
        var added: [BubblePanel] = []
        for t in timers where panels[t.id] == nil {
            let panel = BubblePanel(timerID: t.id)
            panel.onLayoutChange = { [weak self] in self?.relayout(animated: true) }
            panel.onDrop = { [weak self] panel in self?.drop(panel) }
            panels[t.id] = panel
            added.append(panel)
        }
        relayout(animated: true, skipping: Set(added.map(\.timerID)))
        added.forEach { $0.appear() }
    }

    /// Positions every bubble: grouped by display + corner, stacked away from the screen edge.
    func relayout(animated: Bool, skipping fresh: Set<UUID> = []) {
        let groups = Dictionary(grouping: store.timers) { "\($0.displayID ?? 0)-\($0.corner.rawValue)" }
        for (_, group) in groups {
            guard let first = group.first else { continue }
            let screen = NSScreen.screens.first { $0.timerDisplayID == first.displayID } ?? NSScreen.main ?? NSScreen.screens[0]
            let area = screen.visibleFrame.insetBy(dx: Self.margin, dy: Self.margin)
            var offset: CGFloat = 0
            for t in group.sorted(by: { $0.placedAt < $1.placedAt }) {
                guard let panel = panels[t.id] else { continue }
                let size = panel.idealSize
                let x = t.corner.isLeft ? area.minX : area.maxX - size.width
                let y = t.corner.isTop ? area.maxY - offset - size.height : area.minY + offset
                offset += size.height + Self.spacing
                panel.alignTrailing = !t.corner.isLeft
                guard !panel.isDragging else { continue }
                let frame = NSRect(x: x, y: y, width: size.width, height: size.height)
                panel.move(to: frame, animated: animated && !fresh.contains(t.id))
            }
        }
    }

    /// Snaps a dropped bubble to the nearest corner of whichever screen it was dropped on.
    private func drop(_ panel: BubblePanel) {
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.min { distance(center, $0.frame) < distance(center, $1.frame) }
            ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        let corner: ScreenCorner = center.y > f.midY
            ? (center.x < f.midX ? .topLeft : .topRight)
            : (center.x < f.midX ? .bottomLeft : .bottomRight)
        store.move(panel.timerID, to: corner, displayID: screen.timerDisplayID)
        relayout(animated: true)
    }

    private func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}

// MARK: - Panel

final class BubbleUI: ObservableObject {
    @Published var expanded = false
    @Published var alignTrailing = true
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class BubblePanel: NSPanel {
    let timerID: UUID
    let ui = BubbleUI()
    var onLayoutChange: (() -> Void)?
    var onDrop: ((BubblePanel) -> Void)?

    private var host: NSView!
    private var dragStartMouse: CGPoint?
    private var dragStartOrigin: CGPoint = .zero
    private var collapseWork: DispatchWorkItem?

    var isDragging: Bool { dragStartMouse != nil }
    var idealSize: NSSize {
        let s = host.intrinsicContentSize
        if s.width > 1, s.height > 1, s.width.isFinite, s.height.isFinite { return s }
        let f = host.fittingSize
        return f.width > 1 && f.height > 1 ? f : NSSize(width: 150, height: 48)
    }
    var alignTrailing: Bool {
        get { ui.alignTrailing }
        set { if ui.alignTrailing != newValue { ui.alignTrailing = newValue } }
    }

    init(timerID: UUID) {
        self.timerID = timerID
        super.init(contentRect: NSRect(x: 0, y: 0, width: 140, height: 46),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating           // above every normal window, so the blur never covers it
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let actions = BubbleActions(
            dragChanged: { [weak self] in self?.dragChanged() },
            dragEnded: { [weak self] in self?.dragEnded() },
            tap: { [weak self] in
                guard let self else { return }
                // First tap on a ringing bubble just quiets it; the controls open as usual.
                TimerStore.shared.silence(self.timerID)
                self.toggleExpanded()
            },
            interacted: { [weak self] in self?.scheduleCollapse() }
        )
        let view = BubbleView(id: timerID, ui: ui, actions: actions).environmentObject(TimerStore.shared)
        let hosting = FirstMouseHostingView(rootView: view)
        // Report the bubble's natural size, but don't pin the panel to it — the controller owns
        // the panel's frame so it can animate between corners.
        hosting.sizingOptions = [.intrinsicContentSize]
        host = hosting
        contentView = host
        setContentSize(idealSize)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: Appearance

    func appear() {
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            animator().alphaValue = 1
        }
    }

    func disappear() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in self?.orderOut(nil) })
    }

    func move(to frame: NSRect, animated: Bool) {
        guard frame != self.frame else { return }
        if animated, isVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 1.15, 0.4, 1)
                animator().setFrame(frame, display: true)
            }
        } else {
            setFrame(frame, display: true)
        }
        invalidateShadow()
    }

    // MARK: Interaction

    private func dragChanged() {
        let mouse = NSEvent.mouseLocation
        if dragStartMouse == nil {
            dragStartMouse = mouse
            dragStartOrigin = frame.origin
        }
        guard let start = dragStartMouse else { return }
        setFrameOrigin(CGPoint(x: dragStartOrigin.x + mouse.x - start.x, y: dragStartOrigin.y + mouse.y - start.y))
    }

    private func dragEnded() {
        dragStartMouse = nil
        onDrop?(self)
    }

    private func toggleExpanded() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { ui.expanded.toggle() }
        DispatchQueue.main.async { [weak self] in self?.onLayoutChange?() }
        scheduleCollapse()
    }

    /// The controls tuck themselves away again after a few idle seconds.
    private func scheduleCollapse() {
        collapseWork?.cancel()
        guard ui.expanded else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.ui.expanded else { return }
            self.toggleExpanded()
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
}

// MARK: - Bubble view

struct BubbleActions {
    let dragChanged: () -> Void
    let dragEnded: () -> Void
    let tap: () -> Void
    let interacted: () -> Void
}

private struct BubbleView: View {
    let id: UUID
    @ObservedObject var ui: BubbleUI
    let actions: BubbleActions
    @EnvironmentObject var store: TimerStore

    var body: some View {
        Group {
            if let t = store.timers.first(where: { $0.id == id }) {
                bubble(t)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: ui.alignTrailing ? .trailing : .leading)
    }

    private func bubble(_ t: FocusTimer) -> some View {
        let minimal = t.theme == .grey
        let fg: Color = minimal ? .primary : .white
        let left = t.remaining(at: store.now)
        let longForm = t.duration >= 3600

        return HStack(spacing: 9) {
            ProgressRing(fraction: t.fractionLeft(at: store.now), color: fg, paused: t.isPaused, done: t.finished,
                         ringing: store.ringing.contains(t.id))
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 0) {
                Text(t.finished ? "Done" : TimeFormat.clock(left, longForm: longForm))
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .frame(minWidth: longForm ? 62 : 46, alignment: .leading)
                if !t.task.isEmpty {
                    Text(t.task)
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.82)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 160, alignment: .leading)
                }
            }

            if ui.expanded {
                HStack(spacing: 6) {
                    if t.finished {
                        CircleButton(symbol: "plus", help: "Add 5 minutes", fg: fg, minimal: minimal) {
                            store.addTime(id, 300); actions.interacted()
                        }
                        CircleButton(symbol: "checkmark", help: "Dismiss", fg: fg, minimal: minimal) { store.remove(id) }
                    } else {
                        CircleButton(symbol: t.isPaused ? "play.fill" : "pause.fill",
                                     help: t.isPaused ? "Resume" : "Pause", fg: fg, minimal: minimal) {
                            store.togglePause(id); actions.interacted()
                        }
                        CircleButton(symbol: "xmark", help: "Cancel timer", fg: fg, minimal: minimal) { store.remove(id) }
                    }
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .foregroundStyle(fg)
        .padding(.leading, 10)
        .padding(.trailing, ui.expanded ? 9 : 15)
        .frame(height: 46)
        .background(background(t, minimal: minimal))
        .overlay(Capsule().strokeBorder(Color.white.opacity(minimal ? 0.12 : 0.22), lineWidth: 0.5))
        .overlay(t.finished ? DonePulse(color: minimal ? .primary : .white) : nil)
        .opacity(t.isPaused ? 0.8 : 1)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { _ in actions.dragChanged() }
                .onEnded { _ in actions.dragEnded() }
        )
        .onTapGesture { actions.tap() }
        .fixedSize()
        .padding(1)
    }

    @ViewBuilder
    private func background(_ t: FocusTimer, minimal: Bool) -> some View {
        if minimal {
            Capsule().fill(.regularMaterial)
        } else {
            Capsule().fill(LinearGradient(colors: [t.theme.highlight, t.theme.color],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

private struct ProgressRing: View {
    let fraction: Double
    let color: Color
    let paused: Bool
    let done: Bool
    var ringing = false

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: done ? 1 : fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: fraction)
            if paused {
                Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold))
            } else if ringing {
                Image(systemName: "bell.fill").font(.system(size: 9, weight: .bold))
                    .symbolEffect(.pulse, options: .repeating)
            } else if done {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
            }
        }
    }
}

private struct CircleButton: View {
    let symbol: String
    let help: String
    let fg: Color
    let minimal: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(fg.opacity(hovering ? 0.32 : 0.2)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(fg)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct DonePulse: View {
    let color: Color
    @State private var on = false

    var body: some View {
        Capsule()
            .strokeBorder(color.opacity(on ? 0.0 : 0.75), lineWidth: on ? 0.5 : 2.5)
            .onAppear {
                withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { on = true }
            }
            .allowsHitTesting(false)
    }
}
