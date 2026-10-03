import AppKit
import Carbon.HIToolbox

// MARK: - Shake detection

final class ShakeDetector {
    var sensitivity: Double = 0.5
    var onShake: (() -> Void)?

    private var last: CGPoint?
    private var lastTime: TimeInterval = 0
    private var direction = 0
    private var segmentStart: CGPoint = .zero
    private var segmentStartTime: TimeInterval = 0
    private var reversals: [TimeInterval] = []
    private var cooldownUntil: TimeInterval = 0

    private var minTravel: CGFloat { CGFloat(180 - 130 * sensitivity) }   // 50…180 pt per swing
    private var requiredReversals: Int { sensitivity > 0.75 ? 3 : 4 }

    func reset() {
        last = nil
        direction = 0
        reversals.removeAll()
    }

    func feed(_ p: CGPoint, at t: TimeInterval) {
        defer { last = p; lastTime = t }
        guard let last else { segmentStart = p; segmentStartTime = t; return }
        if t - lastTime > 0.25 { direction = 0; reversals.removeAll() }

        let dx = p.x - last.x
        guard abs(dx) > 0.5 else { return }
        let d = dx > 0 ? 1 : -1

        if direction == 0 {
            direction = d
            segmentStart = last
            segmentStartTime = t
            return
        }
        guard d != direction else { return }

        let travel = abs(last.x - segmentStart.x)
        let rise = abs(last.y - segmentStart.y)
        if travel >= minTravel, rise < travel * 0.9, t - segmentStartTime < 0.4 {
            reversals.append(t)
        } else {
            reversals.removeAll()
        }
        direction = d
        segmentStart = last
        segmentStartTime = t

        reversals.removeAll { t - $0 > 1.0 }
        if reversals.count >= requiredReversals, t > cooldownUntil {
            reversals.removeAll()
            cooldownUntil = t + 0.9
            onShake?()
        }
    }
}

// MARK: - Global mouse monitoring

final class InputMonitor {
    var onShake: ((NSEvent.ModifierFlags) -> Void)?
    var onMouseDown: (() -> Void)?
    var onMouseUp: (() -> Void)?
    var onFileDrag: ((Bool) -> Void)?
    var onCorner: ((Bool) -> Void)?

    let shake = ShakeDetector()
    var corner: HotCorner = .off

    private var monitors: [Any] = []
    private var dragCount = 0
    private var draggingFiles = false
    private var inCorner = false

    func start() {
        shake.onShake = { [weak self] in self?.onShake?(NSEvent.modifierFlags) }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e) }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e); return e }) {
            monitors.append(l)
        }
    }

    private func handle(_ e: NSEvent) {
        let p = NSEvent.mouseLocation
        switch e.type {
        case .mouseMoved:
            shake.feed(p, at: e.timestamp)
            checkCorner(p)
        case .leftMouseDown:
            shake.reset()
            dragCount = NSPasteboard(name: .drag).changeCount
            onMouseDown?()
        case .leftMouseDragged:
            if !draggingFiles, NSPasteboard(name: .drag).changeCount != dragCount {
                draggingFiles = true
                onFileDrag?(true)
            }
        case .leftMouseUp:
            if draggingFiles {
                draggingFiles = false
                onFileDrag?(false)
            }
            onMouseUp?()
        default:
            break
        }
    }

    private func checkCorner(_ p: CGPoint) {
        guard corner != .off else {
            if inCorner { inCorner = false; onCorner?(false) }
            return
        }
        if !inCorner, hitsCorner(p, tolerance: 3) {
            inCorner = true
            onCorner?(true)
        } else if inCorner, !hitsCorner(p, tolerance: 90) {
            inCorner = false
            onCorner?(false)
        }
    }

    private func hitsCorner(_ p: CGPoint, tolerance t: CGFloat) -> Bool {
        for s in NSScreen.screens {
            let f = s.frame
            let corners: [(HotCorner, CGPoint)] = [
                (.topLeft, CGPoint(x: f.minX, y: f.maxY)), (.topRight, CGPoint(x: f.maxX, y: f.maxY)),
                (.bottomLeft, CGPoint(x: f.minX, y: f.minY)), (.bottomRight, CGPoint(x: f.maxX, y: f.minY)),
            ]
            for (c, pt) in corners where corner == .any || corner == c {
                if abs(p.x - pt.x) <= t, abs(p.y - pt.y) <= t { return true }
            }
        }
        return false
    }
}

// MARK: - Global hotkeys (Carbon — no extra permissions needed)

final class HotKeyCenter {
    static let shared = HotKeyCenter()

    fileprivate var handlers: [UInt32: (Bool) -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var bindings: [(Shortcut, (Bool) -> Void)] = []
    private var installed = false
    private var suspended = false

    private func install() {
        guard !installed else { return }
        installed = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard status == noErr else { return status }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[hk.id]?(pressed) }
            return noErr
        }, specs.count, &specs, nil, nil)
    }

    func register(_ newBindings: [(Shortcut, (Bool) -> Void)]) {
        install()
        bindings = newBindings
        unregisterAll()
        guard !suspended else { return }
        for (i, (shortcut, handler)) in newBindings.enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x464F_434C), id: id) // 'FOCL'
            if RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                refs.append(ref)
                handlers[id] = handler
            }
        }
    }

    /// Used while recording a new shortcut so existing ones don't fire.
    func suspend() {
        suspended = true
        unregisterAll()
    }

    func resume() {
        suspended = false
        register(bindings)
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        handlers.removeAll()
    }
}
