import AppKit
import ApplicationServices

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let owner: String
    let layer: Int
    /// Global Cocoa coordinates (bottom-left origin).
    let frame: CGRect
}

enum WindowList {
    /// On-screen windows, front to back.
    static func onScreen(ignoring ignored: Set<CGWindowID>) -> [WindowInfo] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var result: [WindowInfo] = []
        result.reserveCapacity(raw.count)
        for w in raw {
            guard let id = w[kCGWindowNumber as String] as? CGWindowID, !ignored.contains(id),
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = w[kCGWindowLayer as String] as? Int,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01, b.width >= 48, b.height >= 48 else { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            let frame = CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
            result.append(WindowInfo(id: id, pid: pid, owner: owner, layer: layer, frame: frame))
        }
        return result
    }
}

/// Reads an app's real main window from Accessibility, so popovers, sheets and panels (which are
/// separate windows stacked above it) are never mistaken for the window being worked in.
enum AXWindows {
    static func mainWindowFrame(pid: pid_t) -> CGRect? {
        // Querying our own process over AX from the main thread would block on ourselves.
        guard pid != getpid(), AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID()
            else { continue }
            if let f = frame(of: value as! AXUIElement) { return f }
        }
        return nil
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue
        else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &p),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &s)
        else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: p.x, y: primaryHeight - p.y - s.height, width: s.width, height: s.height)
    }
}

extension CGRect {
    func roughlyEquals(_ o: CGRect, tolerance t: CGFloat = 3) -> Bool {
        abs(minX - o.minX) <= t && abs(minY - o.minY) <= t && abs(width - o.width) <= t && abs(height - o.height) <= t
    }
}

enum StageManager {
    private static var cached = false
    private static var checkedAt: TimeInterval = 0

    static var isEnabled: Bool {
        let now = CACurrentMediaTime()
        if now - checkedAt > 2 {
            checkedAt = now
            CFPreferencesAppSynchronize("com.apple.WindowManager" as CFString)
            cached = (CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? Bool) ?? false
        }
        return cached
    }
}

/// Listens to Accessibility notifications of the frontmost app so focus changes
/// inside an app (⌘`, clicking another window, closing one) are caught instantly.
final class AXWatcher {
    var onEvent: ((String) -> Void)?
    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var pid: pid_t = 0

    private static let notifications = [
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXWindowCreatedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
        kAXApplicationHiddenNotification,
        kAXApplicationShownNotification,
        kAXUIElementDestroyedNotification,
    ]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func watch(pid newPID: pid_t, force: Bool = false) {
        if newPID == pid, observer != nil, !force { return }
        stop()
        pid = newPID
        guard newPID > 0, newPID != getpid(), AXIsProcessTrusted() else { return }

        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, note, refcon in
            guard let refcon else { return }
            Unmanaged<AXWatcher>.fromOpaque(refcon).takeUnretainedValue().onEvent?(note as String)
        }
        guard AXObserverCreate(newPID, callback, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(newPID)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        for n in Self.notifications { AXObserverAddNotification(obs, app, n as CFString, ref) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observer = obs
        appElement = app
    }

    func stop() {
        if let obs = observer, let app = appElement {
            for n in Self.notifications { AXObserverRemoveNotification(obs, app, n as CFString) }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        }
        observer = nil
        appElement = nil
        pid = 0
    }
}
