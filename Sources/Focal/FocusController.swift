import AppKit
import Combine

/// The brain: figures out which window(s) should be in focus on every display and
/// keeps one overlay per display tucked directly underneath them.
final class FocusController {
    static let shared = FocusController()

    let prefs = Preferences.shared
    let input = InputMonitor()
    var onStateChange: (() -> Void)?

    /// Every overlay we own — one per display per Space that has been visited.
    private var pool: [OverlayWindow] = []
    /// The overlays on the currently active Space, keyed by display.
    private var overlays: [CGDirectDisplayID: OverlayWindow] = [:]
    private var overlayIDs: Set<CGWindowID> = []
    private var quickReveal = false
    private var lastTopID: CGWindowID?
    private var raisedPID: pid_t?
    private var raiseWaitStart: TimeInterval = 0

    /// Each app's main-window frame as last reported by Accessibility. Queried off the main thread
    /// so a busy app (one that's mid-activation) can never stall a focus switch.
    private var axMainCache: [pid_t: CGRect] = [:]
    private var axPending: Set<pid_t> = []
    private let axQueue = DispatchQueue(label: "focal.ax", qos: .userInteractive)
    private var raisedAt: TimeInterval = 0
    private let ax = AXWatcher()
    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    private var refreshQueued = false
    private var queuedAnimated = false
    private var remembered: [CGDirectDisplayID: [CGWindowID]] = [:]
    private var lastStyle: OverlayStyle?
    private var lastActive: Bool?

    /// Windows the user pinned into focus alongside whatever is active (this session only).
    private(set) var pinned: Set<CGWindowID> = []
    private static let windowCornerRadius: CGFloat = 14

    private(set) var peeking = false
    private var cornerPeeking = false
    private var dragHidden = false
    private var peekEndsOnClick = false
    private var modifierTimer: Timer?
    private var peekTimer: Timer?
    private var trustTimer: Timer?
    private(set) var frontExcluded = false

    private var isSuspended: Bool { !prefs.isActive || peeking || cornerPeeking || dragHidden }

    // MARK: Lifecycle

    func start() {
        lastActive = prefs.isActive
        input.shake.sensitivity = prefs.shakeSensitivity
        input.corner = prefs.cornerPeek
        rebuildOverlays()
        observeSystem()
        observePrefs()
        setupInput()
        watchFrontApp()
        if !AXWatcher.isTrusted { pollTrust() }
        NSLog("Focal: started (Accessibility trusted: \(AXWatcher.isTrusted))")
    }

    // MARK: Anchor watchdog
    //
    // If the window we're tucked under vanishes without any event (a popover or sheet finishing
    // its close animation late), re-anchor right away rather than waiting for the next click.
    // It only runs briefly after input, or while a popover/sheet/dialog is open — otherwise the
    // app is fully idle and never wakes the CPU.

    private var watchdog: Timer?
    private var watchUntil: TimeInterval = 0
    private var auxiliaryOpen = false

    private func armWatchdog(for seconds: TimeInterval = 1.2) {
        watchUntil = max(watchUntil, CACurrentMediaTime() + seconds)
        guard watchdog == nil else { return }
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.checkAnchors() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func checkAnchors() {
        guard !isSuspended, auxiliaryOpen || CACurrentMediaTime() < watchUntil else {
            watchdog?.invalidate()
            watchdog = nil
            return
        }
        for o in overlays.values where o.isRevealed {
            guard let anchor = o.anchor else { continue }
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, anchor) as? [[String: Any]]
            let onScreen = info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
            if !onScreen {
                scheduleRefresh(animated: false)
                return
            }
        }
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.frontAppChanged()
        })
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRefresh(animated: true)
                self?.recheck()
            })
        }
        observers.append(ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.quickReveal = true
            self?.scheduleRefresh(animated: false)
            self?.recheck()
        })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.recover() })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.recover() })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildOverlays()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.lastStyle = nil
            self.prefsChanged()
        })

        ax.onEvent = { [weak self] note in
            guard let self else { return }
            if note == kAXWindowMovedNotification || note == kAXWindowResizedNotification {
                self.scheduleRefresh(animated: false)
            } else {
                self.armWatchdog()
                self.scheduleRefresh(animated: true)
                self.recheck()
            }
        }
    }

    private func observePrefs() {
        prefs.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.prefsChanged() }
            .store(in: &bag)
    }

    private func prefsChanged() {
        let style = prefs.overlayStyle
        if style != lastStyle {
            lastStyle = style
            pool.forEach { $0.overlayView.apply(style) }
        }
        input.shake.sensitivity = prefs.shakeSensitivity
        input.corner = prefs.cornerPeek
        if prefs.isActive != lastActive {
            lastActive = prefs.isActive
            if !prefs.isActive { endPeek() }
            onStateChange?()
        }
        scheduleRefresh(animated: true)
    }

    private func setupInput() {
        input.onShake = { [weak self] flags in self?.handleShake(flags) }
        input.onMouseDown = { [weak self] in
            guard let self else { return }
            if self.peekEndsOnClick { self.endPeek() }
            self.raiseWaitStart = 0
            self.armWatchdog()
            // Catch the clicked window the moment it's raised rather than waiting for activation.
            self.scheduleRefresh(animated: true)
            for delay in [0.016, 0.04, 0.09] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.scheduleRefresh(animated: true) }
            }
        }
        input.onMouseUp = { [weak self] in
            self?.armWatchdog()
            self?.scheduleRefresh(animated: true)
            self?.recheck()
        }
        input.onFileDrag = { [weak self] dragging in
            guard let self else { return }
            let hide = dragging && self.prefs.hideWhileDragging
            guard hide != self.dragHidden else { return }
            self.dragHidden = hide
            self.refresh(animated: false)
        }
        input.onCorner = { [weak self] on in
            self?.cornerPeeking = on
            self?.refresh(animated: false)
        }
        input.start()
    }

    private func frontAppChanged() {
        raiseWaitStart = 0
        armWatchdog()
        watchFrontApp()
        scheduleRefresh(animated: true)
        recheck()
    }

    private func watchFrontApp(force: Bool = false) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        ax.watch(pid: app.processIdentifier, force: force)
    }

    private func pollTrust() {
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            guard AXWatcher.isTrusted else { return }
            t.invalidate()
            self?.watchFrontApp(force: true)
            self?.scheduleRefresh(animated: true)
        }
    }

    private func recover() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.rebuildOverlays()
            self?.watchFrontApp(force: true)
        }
    }

    func rebuildOverlays() {
        pool.forEach { $0.orderOut(nil) }
        pool.removeAll()
        overlays.removeAll()
        remembered.removeAll()
        lastStyle = prefs.overlayStyle
        refresh(animated: false)
    }

    /// Picks the overlay that lives on the active Space for each display, reusing a parked one or
    /// creating one on first visit. Overlays left on other Spaces keep their blur in place, so
    /// swiping between desktops slides a finished blur in rather than revealing a gap.
    private func bindActiveOverlays() {
        var result: [CGDirectDisplayID: OverlayWindow] = [:]
        for screen in NSScreen.screens {
            let id = screen.displayID
            let mine = pool.filter { $0.displayID == id }
            let here = mine.filter { $0.isVisible && $0.isOnActiveSpace }
            // A removed Space can merge its windows into this one; keep only one overlay.
            here.dropFirst().forEach { $0.dismiss() }
            if let o = here.first ?? mine.first(where: { !$0.isVisible }) {
                result[id] = o
            } else {
                let o = OverlayWindow(screen: screen)
                o.overlayView.apply(lastStyle ?? prefs.overlayStyle)
                pool.append(o)
                result[id] = o
            }
        }
        overlays = result
        overlayIDs = Set(pool.map { CGWindowID($0.windowNumber) })
    }

    // MARK: Actions

    func toggle() {
        endPeek()
        prefs.isActive.toggle()
    }

    func switchMode() {
        prefs.mode = prefs.mode == .deep ? .ambient : .deep
    }

    func toggleExcludeFrontApp() {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        prefs.toggleExcluded(id)
    }

    /// Pins (or unpins) the window under the pointer so it stays sharp next to the active one.
    func togglePinUnderCursor() {
        let p = NSEvent.mouseLocation
        guard let w = WindowList.onScreen(ignoring: overlayIDs).first(where: { $0.layer == 0 && $0.frame.contains(p) }) else {
            NSSound.beep()
            return
        }
        let name = NSRunningApplication(processIdentifier: w.pid)?.localizedName ?? w.owner
        if pinned.remove(w.id) == nil {
            pinned.insert(w.id)
            HUD.show(symbol: "pin.fill", text: "\(name) pinned", near: p)
        } else {
            HUD.show(symbol: "pin.slash", text: "\(name) unpinned", near: p)
        }
        onStateChange?()
        refresh(animated: false)
    }

    func clearPinned() {
        guard !pinned.isEmpty else { return }
        pinned.removeAll()
        HUD.show(symbol: "pin.slash", text: "All windows unpinned", near: NSEvent.mouseLocation)
        onStateChange?()
        refresh(animated: false)
    }

    func beginPeek(untilReleaseOf flag: NSEvent.ModifierFlags? = nil, endsOnClick: Bool = false, duration: TimeInterval? = nil) {
        guard prefs.isActive else { return }
        modifierTimer?.invalidate()
        peekTimer?.invalidate()
        peeking = true
        peekEndsOnClick = endsOnClick
        if let flag {
            modifierTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] t in
                if !NSEvent.modifierFlags.contains(flag) { t.invalidate(); self?.endPeek() }
            }
        }
        if let duration {
            peekTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in self?.endPeek() }
        }
        refresh(animated: false)
        onStateChange?()
    }

    func endPeek() {
        guard peeking else { return }
        peeking = false
        peekEndsOnClick = false
        modifierTimer?.invalidate()
        peekTimer?.invalidate()
        refresh(animated: false)
        onStateChange?()
    }

    private func handleShake(_ flags: NSEvent.ModifierFlags) {
        let shift = flags.contains(.shift)
        switch shift ? prefs.shiftShakeAction : prefs.shakeAction {
        case .off:
            break
        case .toggle:
            toggle()
        case .peek:
            if peeking { endPeek() }
            else if shift { beginPeek(untilReleaseOf: .shift) }
            else { beginPeek(endsOnClick: true) }
        }
    }

    // MARK: Refresh

    func scheduleRefresh(animated: Bool) {
        queuedAnimated = queuedAnimated || animated
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshQueued = false
            let animated = self.queuedAnimated
            self.queuedAnimated = false
            self.refresh(animated: animated)
        }
    }

    /// The window server can lag a beat behind activation events; look again shortly.
    private func recheck() {
        for delay in [0.08, 0.3, 0.65] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.scheduleRefresh(animated: true) }
        }
    }

    func refresh(animated: Bool) {
        let cursor = NSEvent.mouseLocation
        let effect = prefs.revealEffect

        bindActiveOverlays()
        defer { quickReveal = false }

        let windows = WindowList.onScreen(ignoring: overlayIDs)
        let normal = windows.filter { $0.layer == 0 }
        let front = focusApp(topmost: normal.first)
        let frontPID = front?.processIdentifier ?? 0
        var byID: [CGWindowID: WindowInfo] = [:]
        for w in normal { byID[w.id] = w }

        let excluded = front.map { prefs.isExcluded($0.bundleIdentifier) } ?? false
        if excluded != frontExcluded {
            frontExcluded = excluded
            onStateChange?()
        }

        if isSuspended {
            let quick = peeking || cornerPeeking || dragHidden
            overlays.values.forEach { $0.hide(effect: quick ? .fade : effect, cursor: cursor, duration: quick ? 0.22 : 0.42) }
            if !prefs.isActive {
                // Turned off: clear the blur parked on other Spaces too.
                let active = Set(overlays.values.map(\.windowNumber))
                pool.filter { !active.contains($0.windowNumber) }.forEach { $0.dismiss() }
            }
            return
        }

        if excluded {
            let screens = Set(normal.filter { $0.pid == frontPID }.map { displayID(for: $0.frame) })
            for (id, o) in overlays where screens.isEmpty || screens.contains(id) {
                o.hide(effect: .fade, cursor: cursor, duration: 0.3)
            }
            return
        }

        // Focus briefly landed on us without a visible window (e.g. Settings just closed) — hold still.
        if frontPID == getpid(), !normal.contains(where: { $0.pid == frontPID }) { return }

        let pids = focusPIDs(front)
        var keep: [WindowInfo]
        if prefs.appWide {
            keep = normal.filter { pids.contains($0.pid) }
            auxiliaryOpen = false
        } else {
            // Each app's main window plus anything of that app stacked above it (popovers, sheets,
            // dialogs). The blur anchors under the main window, so those come and go freely.
            var z: [CGWindowID: Int] = [:]
            for (i, w) in normal.enumerated() { z[w.id] = i }
            let groups = pids.map { focusedWindows(of: $0, in: normal) }
            keep = groups.flatMap { $0 }.sorted { (z[$0.id] ?? 0) < (z[$1.id] ?? 0) }
            // Something (popover, sheet, dialog) is stacked above a main window: watch until it closes.
            auxiliaryOpen = groups.contains { $0.count > 1 }
            if auxiliaryOpen { armWatchdog() }
        }

        let stage: [WindowInfo] = (!prefs.blurStageManager && StageManager.isEnabled)
            ? windows.filter { $0.owner == "WindowManager" } : []
        prunePinned(onScreen: normal)
        let keepIDs = Set(keep.map(\.id))

        // The app is active but macOS hasn't brought its window forward yet. Re-layering now would
        // flash it sharp behind the old window, so check again next frame (for at most ~⅓ s).
        if let first = keep.first, let index = normal.firstIndex(where: { $0.id == first.id }),
           normal[..<index].contains(where: { !keepIDs.contains($0.id) && !pinned.contains($0.id) && $0.frame.intersects(first.frame) }) {
            let now = CACurrentMediaTime()
            if raiseWaitStart == 0 { raiseWaitStart = now }
            if now - raiseWaitStart < 0.35 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in self?.scheduleRefresh(animated: animated) }
                return
            }
        } else {
            raiseWaitStart = 0
        }

        for (display, overlay) in overlays {
            var focus = keep.filter { displayID(for: $0.frame) == display }
            if prefs.screenMode == .perScreen {
                if focus.isEmpty {
                    focus = (remembered[display] ?? []).compactMap { byID[$0] }.filter { displayID(for: $0.frame) == display }
                } else {
                    remembered[display] = focus.map(\.id)
                }
            }
            // Lowest focused window on this display; everything from it upward stays sharp.
            let anchor = focus.last?.id ?? keep.first?.id
            let holes = focus.map { overlay.local($0.frame) }
            let clear = clearRegion(for: overlay, normal: normal, keepIDs: keepIDs, stage: stage)
            apply(overlay, anchor: anchor, ids: focus.map(\.id), holes: holes, clear: clear,
                  byID: byID, animated: animated, cursor: cursor, effect: effect)
        }
    }

    /// Clear cut-outs for windows that sit *below* the blur but should stay sharp: pinned windows
    /// (minus whatever unpinned windows overlap them from above) and the Stage Manager strip.
    private func clearRegion(for overlay: OverlayWindow, normal: [WindowInfo], keepIDs: Set<CGWindowID>,
                             stage: [WindowInfo]) -> CGPath {
        var region: CGPath = CGMutablePath()
        func add(_ p: CGPath) { region = region.isEmpty ? p : region.union(p) }

        for s in stage where s.frame.intersects(overlay.frame) {
            add(CGPath(rect: overlay.local(s.frame), transform: nil))
        }
        guard !pinned.isEmpty else { return region }

        for (i, w) in normal.enumerated()
        where pinned.contains(w.id) && !keepIDs.contains(w.id) && w.frame.intersects(overlay.frame) {
            let r = overlay.local(w.frame)
            let radius = min(Self.windowCornerRadius, r.width / 2, r.height / 2)
            var visible: CGPath = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            for above in normal[..<i]
            where !keepIDs.contains(above.id) && !pinned.contains(above.id) && above.frame.intersects(w.frame) {
                visible = visible.subtracting(CGPath(rect: overlay.local(above.frame), transform: nil))
            }
            add(visible)
        }
        return region
    }

    /// Forgets pinned windows that have been closed (windows on other Spaces are kept).
    private func prunePinned(onScreen normal: [WindowInfo]) {
        guard !pinned.isEmpty else { return }
        let visible = Set(normal.map(\.id))
        var changed = false
        for id in pinned.subtracting(visible) {
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
            if info?.isEmpty ?? true {
                pinned.remove(id)
                changed = true
            }
        }
        if changed { onStateChange?() }
    }

    private func apply(_ o: OverlayWindow, anchor: CGWindowID?, ids: [CGWindowID], holes: [CGRect], clear: CGPath,
                       byID: [CGWindowID: WindowInfo], animated: Bool, cursor: CGPoint, effect: RevealEffect) {
        if !o.isRevealed {
            o.overlayView.setFocus(holes, clear: clear)
            o.setFocus(anchor: anchor, holeIDs: ids)
            o.show(effect: quickReveal ? .fade : effect, cursor: cursor, duration: quickReveal ? 0.18 : 0.5)
            return
        }

        let changed = o.anchor != anchor || o.holeIDs != ids
        if changed, animated, prefs.transition == .glide {
            // Start the travelling clear shape on the previous windows (still above us, so it's
            // invisible), commit it, then slide the overlay under the new anchor.
            let from = zip(o.holeIDs, o.overlayView.holes).map { id, old in byID[id].map { o.local($0.frame) } ?? old }
            o.overlayView.glide(from: from, to: holes, clear: clear, duration: prefs.transitionDuration)
            CATransaction.flush()
            o.setFocus(anchor: anchor, holeIDs: ids)
            o.place(below: anchor)
        } else {
            // Instant: the previous window drops under the blur in the same frame. Commit the mask
            // first so a pinned window that just lost focus is already cut out when it drops below.
            o.overlayView.setFocus(holes, clear: clear)
            CATransaction.flush()
            o.setFocus(anchor: anchor, holeIDs: ids)
            o.place(below: anchor)
        }
    }

    /// A clicked window is raised a beat before its app finishes activating, so the topmost
    /// regular window is a faster signal than the frontmost-app report. Using it lets the old
    /// window drop under the blur in the same frame the new one comes forward.
    private func focusApp(topmost: WindowInfo?) -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        let now = CACurrentMediaTime()
        let justRaised = topmost?.id != lastTopID
        lastTopID = topmost?.id

        // Only trust a window that was *just* raised; otherwise (e.g. clicking the desktop, which
        // activates Finder without raising anything) the frontmost app is the truth.
        if justRaised, let top = topmost, top.pid != front?.processIdentifier,
           let app = NSRunningApplication(processIdentifier: top.pid),
           app.activationPolicy == .regular || top.pid == getpid() {
            raisedPID = top.pid
            raisedAt = now
        }
        // Hold on to the raised app until the system's frontmost report catches up with it.
        if let pid = raisedPID {
            if pid == front?.processIdentifier || now - raisedAt > 0.6 {
                raisedPID = nil
            } else if let app = NSRunningApplication(processIdentifier: pid) {
                return app
            }
        }
        return front
    }

    private func focusedWindows(of pid: pid_t, in normal: [WindowInfo]) -> [WindowInfo] {
        let mine = normal.filter { $0.pid == pid }
        guard !mine.isEmpty else { return [] }
        requestMainWindow(of: pid)
        if let main = axMainCache[pid],
           let index = mine.firstIndex(where: { $0.frame.roughlyEquals(main) }) {
            return Array(mine[...index])
        }
        // No Accessibility answer: walk down the app's run of windows at the top of the stack.
        // A smaller window overlapping a bigger one of the same app is a popover/sheet/dialog,
        // so keep going until we reach the window it belongs to.
        var run: [WindowInfo] = []
        for w in normal {
            if w.pid == pid { run.append(w) } else if !run.isEmpty { break }
        }
        if run.isEmpty { return [mine[0]] }
        var index = 0
        while index + 1 < run.count {
            let cur = run[index].frame, next = run[index + 1].frame
            guard cur.width * cur.height < next.width * next.height,
                  cur.insetBy(dx: -24, dy: -24).intersects(next) else { break }
            index += 1
        }
        return Array(run[...index])
    }

    /// Refreshes the cached main-window frame in the background; re-runs focus only if it changed.
    private func requestMainWindow(of pid: pid_t) {
        guard pid != getpid(), !axPending.contains(pid) else { return }
        axPending.insert(pid)
        axQueue.async { [weak self] in
            let frame = AXWindows.mainWindowFrame(pid: pid)
            DispatchQueue.main.async {
                guard let self else { return }
                self.axPending.remove(pid)
                if self.axMainCache[pid] != frame {
                    self.axMainCache[pid] = frame
                    self.scheduleRefresh(animated: false)
                }
            }
        }
    }

    private func focusPIDs(_ front: NSRunningApplication?) -> Set<pid_t> {
        guard let front else { return [] }
        var pids: Set<pid_t> = [front.processIdentifier]
        if let group = prefs.group(containing: front.bundleIdentifier) {
            for app in NSWorkspace.shared.runningApplications {
                if let id = app.bundleIdentifier, group.bundleIDs.contains(id) { pids.insert(app.processIdentifier) }
            }
        }
        return pids
    }

    private func displayID(for f: CGRect) -> CGDirectDisplayID {
        var best: CGDirectDisplayID = 0
        var bestArea: CGFloat = -1
        for (id, o) in overlays {
            let i = o.frame.intersection(f)
            let area = i.isNull ? 0 : i.width * i.height
            if area > bestArea { bestArea = area; best = id }
        }
        return best
    }
}
