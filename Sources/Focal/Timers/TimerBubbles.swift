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
        // Displays plugged/unplugged, lid opened/closed, Mac woken: re-seat every bubble once the
        // screens have settled. A bubble whose display has gone moves to the main screen, and goes
        // back to its own corner when that display returns.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.settle() }
            .store(in: &bag)
        store.$hidden
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] hidden in self?.setHidden(hidden) }
            .store(in: &bag)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.settle() }
                .store(in: &bag)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.showOnAllDesktops() }
            .store(in: &bag)
    }

    private func showOnAllDesktops() {
        panels.values.forEach { $0.showOnAllDesktops() }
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
            panel.onDragMove = { [weak self] panel in self?.dragMoved(panel) }
            panels[t.id] = panel
            added.append(panel)
        }
        relayout(animated: true, skipping: Set(added.map(\.timerID)))
        applyVisibility(added: Set(added.map(\.timerID)))
        // A changed checklist changes a bubble's height; measure again once SwiftUI has caught up.
        DispatchQueue.main.async { [weak self] in self?.relayout(animated: true) }
    }

    // MARK: Hide / show

    /// "Hide all" switched on or off.
    private func setHidden(_ hidden: Bool) { applyVisibility() }

    /// Slides out every bubble that should be hidden (all of them, or just the ones hidden on their
    /// own) and glides back the rest; the stacks close up or open out to match.
    private func applyVisibility(added: Set<UUID> = []) {
        var changed = false
        for t in store.timers {
            guard let panel = panels[t.id] else { continue }
            let shown = store.isShown(t)
            if added.contains(t.id) {
                if shown { panel.appear() } else { panel.tuck(toLeft: t.corner.isLeft, animated: false) }
            } else if !shown, !panel.isTucked {
                panel.tuck(toLeft: t.corner.isLeft, animated: true)
                changed = true
            } else if shown, panel.isTucked {
                panel.untuck(fromLeft: t.corner.isLeft)
                changed = true
            }
        }
        if changed { relayout(animated: true) }
    }

    /// The timer whose bubble is under a point on screen (for "hide the timer under the pointer").
    func timer(at point: CGPoint) -> UUID? {
        panels.values.first { $0.isVisible && !$0.isTucked && $0.frame.contains(point) }?.timerID
    }

    private func corner(of panel: BubblePanel) -> ScreenCorner {
        store.timers.first { $0.id == panel.timerID }?.corner ?? .topRight
    }

    private func settle() {
        showOnAllDesktops()
        relayout(animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.showOnAllDesktops()
            self?.relayout(animated: false)
        }
    }

    /// Where a dragged bubble would land: a display, a corner, and a slot in that corner's stack.
    private struct DropTarget: Equatable {
        let displayID: UInt32
        let corner: ScreenCorner
        let index: Int
        var key: String { "\(displayID)-\(corner.rawValue)" }
    }

    /// The bubble being dragged right now and the slot it's hovering over.
    private var preview: (id: UUID, target: DropTarget)?

    private static func key(_ t: FocusTimer) -> String { "\(t.displayID ?? 0)-\(t.corner.rawValue)" }

    /// Positions every bubble: grouped by display + corner, stacked away from the screen edge.
    /// While a bubble is being dragged, its old spot closes up and a gap opens where it would land.
    func relayout(animated: Bool, skipping fresh: Set<UUID> = []) {
        // There can briefly be no screen at all (e.g. mid lid-close); just wait for the next pass.
        guard let fallback = NSScreen.main ?? NSScreen.screens.first else { return }
        let draggedID = preview?.id
        let gapHeight = draggedID.flatMap { panels[$0]?.idealSize.height } ?? 0
        let groups = Dictionary(grouping: store.timers.filter { $0.id != draggedID && store.isShown($0) }, by: Self.key)
        for (key, group) in groups {
            guard let first = group.first else { continue }
            let screen = NSScreen.screens.first { $0.timerDisplayID == first.displayID } ?? fallback
            let area = screen.visibleFrame.insetBy(dx: Self.margin, dy: Self.margin)
            var offset: CGFloat = 0
            for (i, t) in group.sorted(by: { $0.placedAt < $1.placedAt }).enumerated() {
                if let p = preview, p.target.key == key, p.target.index == i { offset += gapHeight + Self.spacing }
                guard let panel = panels[t.id] else { continue }
                let size = panel.idealSize
                let x = t.corner.isLeft ? area.minX : area.maxX - size.width
                let y = t.corner.isTop ? area.maxY - offset - size.height : area.minY + offset
                offset += size.height + Self.spacing
                panel.alignTrailing = !t.corner.isLeft
                // A drag can only be in progress while the button is actually held down.
                if panel.isDragging, NSEvent.pressedMouseButtons & 1 == 0 { panel.cancelDrag() }
                guard !panel.isDragging, !panel.isTucked else { continue }
                let frame = NSRect(x: x, y: y, width: size.width, height: size.height)
                panel.move(to: frame, animated: animated && !fresh.contains(t.id))
            }
        }
        // Hidden bubbles: park their windows in their corner so they slide back from the right place.
        for t in store.timers where !store.isShown(t) {
            guard let panel = panels[t.id], !panel.isVisible else { continue }
            let screen = NSScreen.screens.first { $0.timerDisplayID == t.displayID } ?? fallback
            let area = screen.visibleFrame.insetBy(dx: Self.margin, dy: Self.margin)
            let size = panel.idealSize
            panel.setFrame(NSRect(x: t.corner.isLeft ? area.minX : area.maxX - size.width,
                                  y: t.corner.isTop ? area.maxY - size.height : area.minY,
                                  width: size.width, height: size.height), display: false)
        }
        // A drag that lost its mouse-up (shouldn't happen, but never leave a bubble stranded).
        if let id = draggedID, let panel = panels[id], NSEvent.pressedMouseButtons & 1 == 0 {
            panel.cancelDrag()
            preview = nil
            relayout(animated: animated)
        }
    }

    /// The corner and stack slot under a dragged bubble: whichever corner of the screen it's over is
    /// nearest, and the slot whose position it has passed.
    private func target(for panel: BubblePanel) -> DropTarget? {
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.min(by: { distance(center, $0.frame) < distance(center, $1.frame) })
        else { return nil }
        let f = screen.visibleFrame
        let corner: ScreenCorner = center.y > f.midY
            ? (center.x < f.midX ? .topLeft : .topRight)
            : (center.x < f.midX ? .bottomLeft : .bottomRight)
        let displayID = screen.timerDisplayID
        let siblings = store.timers
            .filter { $0.id != panel.timerID && ($0.displayID ?? 0) == displayID && $0.corner == corner }
            .sorted { $0.placedAt < $1.placedAt }
        let area = f.insetBy(dx: Self.margin, dy: Self.margin)
        var offset: CGFloat = 0
        var index = 0
        for t in siblings {
            let h = panels[t.id]?.idealSize.height ?? 46
            let slotMid = corner.isTop ? area.maxY - offset - h / 2 : area.minY + offset + h / 2
            // Slots nearer the corner than the dragged bubble come before it.
            if corner.isTop ? slotMid > center.y : slotMid < center.y { index += 1 }
            offset += h + Self.spacing
        }
        return DropTarget(displayID: displayID, corner: corner, index: index)
    }

    /// Live preview while dragging: the bubbles in the target corner slide apart to show the slot.
    private func dragMoved(_ panel: BubblePanel) {
        guard let t = target(for: panel) else { return }
        if preview?.id == panel.timerID, preview?.target == t { return }
        preview = (panel.timerID, t)
        relayout(animated: true)
    }

    /// Drops the bubble into the slot it was hovering over.
    private func drop(_ panel: BubblePanel) {
        defer { preview = nil; relayout(animated: true) }
        guard let t = target(for: panel) else { return }
        let siblings = store.timers
            .filter { $0.id != panel.timerID && ($0.displayID ?? 0) == t.displayID && $0.corner == t.corner }
            .sorted { $0.placedAt < $1.placedAt }
        // Stack order is by `placedAt`, so give it a time that falls between its new neighbours.
        let order: Date
        if siblings.isEmpty {
            order = Date()
        } else if t.index <= 0 {
            order = siblings[0].placedAt.addingTimeInterval(-1)
        } else if t.index >= siblings.count {
            order = siblings[siblings.count - 1].placedAt.addingTimeInterval(1)
        } else {
            let a = siblings[t.index - 1].placedAt.timeIntervalSinceReferenceDate
            let b = siblings[t.index].placedAt.timeIntervalSinceReferenceDate
            order = Date(timeIntervalSinceReferenceDate: (a + b) / 2)
        }
        store.move(panel.timerID, to: t.corner, displayID: t.displayID, order: order)
    }

    private func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}

// MARK: - Panel

final class BubbleUI: ObservableObject {
    @Published var expanded = false
    @Published var alignTrailing = true
    /// Horizontal slide of the bubble *inside* its window when tucking away. The window itself never
    /// moves, so the bubble is clipped at its own edge and can't spill onto a neighbouring display.
    @Published var tuckOffset: CGFloat = 0
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class BubblePanel: NSPanel {
    let timerID: UUID
    let ui = BubbleUI()
    var onLayoutChange: (() -> Void)?
    var onDrop: ((BubblePanel) -> Void)?
    var onDragMove: ((BubblePanel) -> Void)?
    /// Where the panel was last told to go, so repeated layout passes don't restart its animation.
    private var lastTarget: NSRect?

    private var host: NSView!
    private var dragStartMouse: CGPoint?
    private var dragStartOrigin: CGPoint = .zero
    private var collapseWork: DispatchWorkItem?

    var isDragging: Bool { dragStartMouse != nil }
    var idealSize: NSSize {
        host.layoutSubtreeIfNeeded()        // make sure SwiftUI has applied any pending change first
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
        showOnAllDesktops()

        let actions = BubbleActions(
            tap: { [weak self] in
                guard let self else { return }
                // Tapping a finished bubble quiets it and stops the pulse; the controls open as usual.
                TimerStore.shared.acknowledge(self.timerID)
                self.toggleExpanded()
            },
            interacted: { [weak self] in self?.scheduleCollapse() },
            addStep: { [weak self] in
                guard let self else { return }
                StepEditor.shared.show(for: self.timerID, from: self.host, edge: self.popoverEdge)
            },
            hide: { [weak self] in
                guard let self else { return }
                TimerStore.shared.setTimerHidden(self.timerID, true)
            },
            moreTime: { [weak self] in
                guard let self else { return }
                TimerStore.shared.acknowledge(self.timerID)
                MoreTimeEditor.shared.show(for: self.timerID, from: self.host, edge: self.popoverEdge)
            }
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

    /// macOS can drop a long-lived window's "all desktops" setting, leaving it stuck on one desktop.
    /// Clearing the setting before applying it again puts the window back on every desktop.
    func showOnAllDesktops() {
        collectionBehavior = []
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// Popovers open toward the middle of the screen: below a top-corner bubble, above a bottom one.
    private var popoverEdge: NSRectEdge {
        (TimerStore.shared.timers.first { $0.id == timerID }?.corner.isTop ?? true) ? .minY : .maxY
    }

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
        if animated, frame == lastTarget { return }       // already on its way there
        lastTarget = frame
        guard frame != self.frame else { return }
        if animated, isVisible {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 1.15, 0.4, 1)
                animator().setFrame(frame, display: true)
            }, completionHandler: { [weak self] in
                // If the animation was cut short, still end up exactly where (and how big) it should be.
                guard let self, self.lastTarget == frame, self.frame != frame, !self.isDragging else { return }
                self.setFrame(frame, display: true)
                self.invalidateShadow()
            })
        } else {
            setFrame(frame, display: true)
        }
        invalidateShadow()
    }

    // MARK: Interaction

    /// Dragging is tracked at the window level rather than with a SwiftUI gesture: the window keeps
    /// receiving the drag events as it crosses any number of displays (a SwiftUI gesture can be
    /// dropped mid-drag when the window moves to a screen with a different pixel density, which
    /// left bubbles stranded between displays).
    private var pressPoint: CGPoint?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pressPoint = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
        case .leftMouseDragged:
            guard let start = pressPoint else { break }
            let mouse = NSEvent.mouseLocation
            if dragStartMouse == nil, hypot(mouse.x - start.x, mouse.y - start.y) > 3 {
                dragStartMouse = start
                lastTarget = nil
            }
            if dragStartMouse != nil {
                setFrameOrigin(CGPoint(x: dragStartOrigin.x + mouse.x - start.x, y: dragStartOrigin.y + mouse.y - start.y))
                onDragMove?(self)
                return          // the drag is ours — don't let the bubble treat it as a click
            }
        case .leftMouseUp:
            pressPoint = nil
            if dragStartMouse != nil {
                dragStartMouse = nil
                onDrop?(self)
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    // MARK: Tuck away

    private(set) var isTucked = false

    /// Slides the bubble out sideways toward the screen edge it's nearest to, then hides the window.
    func tuck(toLeft: Bool, animated: Bool) {
        isTucked = true
        lastTarget = nil
        let away = (frame.width + 8) * (toLeft ? -1 : 1)
        guard animated, isVisible else {
            ui.tuckOffset = away
            orderOut(nil)
            return
        }
        withAnimation(.timingCurve(0.5, 0, 0.75, 0.4, duration: 0.3)) { ui.tuckOffset = away }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            guard let self, self.isTucked else { return }
            self.orderOut(nil)
        }
    }

    /// Brings a tucked bubble back: it slides in from the same edge it left by.
    func untuck(fromLeft: Bool) {
        guard isTucked else { return }
        isTucked = false
        lastTarget = nil
        if !isVisible {
            ui.tuckOffset = (frame.width + 8) * (fromLeft ? -1 : 1)
            alphaValue = 1
            orderFrontRegardless()
        }
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { self?.ui.tuckOffset = 0 }
        }
        // The window's shadow follows its contents; refresh it once the bubble has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.invalidateShadow() }
    }

    /// Clears a drag that never received its mouse-up, and snaps the bubble back to its corner.
    func cancelDrag() {
        pressPoint = nil
        dragStartMouse = nil
        lastTarget = nil
    }

    private func toggleExpanded() {
        let expanding = !ui.expanded
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { ui.expanded.toggle() }
        // Opening: widen the window straight away (and re-check as the buttons settle) so they never
        // appear clipped. Closing: the buttons stay on screen while they animate away, so only shrink
        // the window once they've gone — shrinking early would cut them off for a moment.
        let delays = expanding ? [0.0, 0.12, 0.35] : [0.3, 0.45]
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.onLayoutChange?() }
        }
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
    let tap: () -> Void
    let interacted: () -> Void
    let addStep: () -> Void
    let hide: () -> Void
    let moreTime: () -> Void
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
        .offset(x: ui.tuckOffset)
    }

    private static let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)

    private func bubble(_ t: FocusTimer) -> some View {
        let minimal = t.theme == .grey
        let fg: Color = minimal ? .primary : .white
        let left = t.remaining(at: store.now)
        let longForm = t.duration >= 3600
        let shape = Self.shape

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ProgressIcon(style: t.style, fraction: t.fractionLeft(at: store.now), color: fg,
                             paused: t.isPaused, done: t.finished, ringing: store.ringing.contains(t.id),
                             ends: t.endDate, total: t.duration)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 0) {
                    Text(t.finished ? "Done" : TimeFormat.clock(left, longForm: longForm))
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(minWidth: longForm ? 62 : 46, alignment: .leading)
                    subtitle(t)
                }

                if ui.expanded {
                    controls(t, fg: fg, minimal: minimal)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.leading, 9)
            .padding(.trailing, ui.expanded ? 9 : 15)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            // Only the top row (icon, countdown, task) opens the controls; the checklist below
            // is just for ticking steps off.
            .contentShape(Rectangle())
            .onTapGesture { actions.tap() }
            .contextMenu {
                Button("Hide This Timer") { actions.hide() }
                Button("Hide All Timers") { store.hidden = true }
                Divider()
                Button(t.finished ? "Close Timer" : "Cancel Timer") { store.remove(id) }
            }

            if !t.checklist.isEmpty {
                Rectangle()
                    .fill(fg.opacity(0.18))
                    .frame(height: 0.5)
                    .padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(t.checklist.enumerated()), id: \.element.id) { index, item in
                        // A main task with sub-steps is its own section: a hairline (the same one as under
                        // the title) goes above it and after its sub-steps, so each group stands apart.
                        if item.indent == 0 && index > 0 && (t.checklist[index - 1].indent > 0 || hasSubsteps(t.checklist, index)) {
                            Rectangle()
                                .fill(fg.opacity(0.18))
                                .frame(height: 0.5)
                                .padding(.vertical, 2)
                        }
                        ChecklistRow(item: item, fg: fg) {
                            withAnimation(.easeOut(duration: 0.15)) { store.toggleStep(id, item.id) }
                            actions.interacted()
                        }
                        .padding(.leading, CGFloat(item.indent) * 16)
                        // Right-click a step to edit, nest, reorder or remove it.
                        .contextMenu {
                            Button("Edit Steps…") { actions.addStep() }
                            Divider()
                            Button("Make Sub-step") { store.shiftStep(id, item.id, by: 1) }
                                .disabled(!t.checklist.canIndent(item.id))
                            Button("Move Out") { store.shiftStep(id, item.id, by: -1) }
                                .disabled(!t.checklist.canOutdent(item.id))
                            Divider()
                            Button("Move Up") { store.moveStep(id, item.id, by: -1) }
                                .disabled(t.checklist.first?.id == item.id)
                            Button("Move Down") { store.moveStep(id, item.id, by: 1) }
                                .disabled(t.checklist.last?.id == item.id)
                            Divider()
                            Button("Delete Step") { store.removeStep(id, item.id) }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 11)
            }
        }
        .foregroundStyle(fg)
        .background(background(t, minimal: minimal))
        .overlay(shape.strokeBorder(Color.white.opacity(minimal ? 0.12 : 0.22), lineWidth: 0.5))
        // Pulses until the user acknowledges it (clicks it or stops the sound).
        .overlay(t.finished && !t.acknowledged ? DonePulse(color: minimal ? .primary : .white) : nil)
        .opacity(t.isPaused ? 0.8 : 1)
        .contentShape(shape)
        .fixedSize()
        .padding(1)
    }

    private func hasSubsteps(_ list: [ChecklistItem], _ index: Int) -> Bool {
        index + 1 < list.count && list[index + 1].indent > list[index].indent
    }

    /// Task name, plus "2/5" progress when there's a checklist.
    @ViewBuilder
    private func subtitle(_ t: FocusTimer) -> some View {
        let count = t.checklist.isEmpty ? nil : "\(t.stepsDone)/\(t.stepsTotal)"
        if !t.task.isEmpty || count != nil {
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                if !t.task.isEmpty {
                    WrappedText(t.task, size: 11, weight: .medium, maxWidth: 200)
                }
                if let count {
                    Text(t.task.isEmpty ? "\(count) done" : count)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .opacity(0.75)
                }
            }
            .opacity(0.82)
        }
    }

    private func controls(_ t: FocusTimer, fg: Color, minimal: Bool) -> some View {
        HStack(spacing: 6) {
            if t.finished {
                if store.ringing.contains(t.id) {
                    CircleButton(symbol: "speaker.slash.fill", help: "Stop sound", fg: fg, minimal: minimal) {
                        store.acknowledge(id); actions.interacted()
                    }
                }
                CircleButton(symbol: "plus", help: "More time…", fg: fg, minimal: minimal) {
                    actions.moreTime(); actions.interacted()
                }
            } else {
                CircleButton(symbol: t.isPaused ? "play.fill" : "pause.fill",
                             help: t.isPaused ? "Resume" : "Pause", fg: fg, minimal: minimal) {
                    store.togglePause(id); actions.interacted()
                }
            }
            CircleButton(symbol: "checklist", help: "Add a step", fg: fg, minimal: minimal) {
                actions.addStep(); actions.interacted()
            }
            CircleButton(symbol: "eye.slash", help: "Hide this timer", fg: fg, minimal: minimal) {
                actions.hide()
            }
            CircleButton(symbol: "xmark", help: t.finished ? "Close timer" : "Cancel timer", fg: fg, minimal: minimal) {
                store.remove(id)
            }
        }
    }

    @ViewBuilder
    private func background(_ t: FocusTimer, minimal: Bool) -> some View {
        if minimal {
            Self.shape.fill(.regularMaterial)
        } else {
            Self.shape.fill(LinearGradient(colors: [t.theme.highlight, t.theme.color],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

private struct ChecklistRow: View {
    let item: ChecklistItem
    let fg: Color
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.top, 0.5)
                WrappedText(item.text, size: 12, weight: .medium, maxWidth: 230, strike: item.done, strikeColor: fg.opacity(0.7))
                    .opacity(item.done ? 0.55 : 0.95)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Text that shows in full: as wide as it needs up to `maxWidth`, then wraps onto more lines.
private struct WrappedText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let maxWidth: CGFloat
    var strike = false
    var strikeColor: Color? = nil

    init(_ text: String, size: CGFloat, weight: Font.Weight, maxWidth: CGFloat, strike: Bool = false, strikeColor: Color? = nil) {
        self.text = text
        self.size = size
        self.weight = weight
        self.maxWidth = maxWidth
        self.strike = strike
        self.strikeColor = strikeColor
    }

    private var width: CGFloat {
        let nsWeight: NSFont.Weight = weight == .semibold ? .semibold : (weight == .bold ? .bold : .medium)
        let natural = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: nsWeight)]).width
        return min(maxWidth, ceil(natural) + 2)
    }

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .strikethrough(strike, color: strikeColor)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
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
        RoundedRectangle(cornerRadius: 23, style: .continuous)
            .strokeBorder(color.opacity(on ? 0.0 : 0.75), lineWidth: on ? 0.5 : 2.5)
            .onAppear {
                withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { on = true }
            }
            .allowsHitTesting(false)
    }
}
