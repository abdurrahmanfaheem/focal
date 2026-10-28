import AppKit
import ObjectiveC
import QuartzCore

struct OverlayStyle: Equatable {
    var blurRadius: CGFloat = 28
    var monochrome: CGFloat = 0
    var tint: NSColor = .black
    var tintOpacity: Float = 0.12
    var grain: Float = 0
    var ambient = false
    var ambientSpread: CGFloat = 0.45
}

// MARK: - Private Core Animation bridge
//
// A CABackdropLayer that is "window server aware" samples whatever is on screen
// behind our window and runs its filters on the GPU inside WindowServer — the
// same machinery NSVisualEffectView uses, but with a free blur radius.

enum PrivateCA {
    static let backdropClass: CALayer.Type? = NSClassFromString("CABackdropLayer") as? CALayer.Type

    private typealias FilterCtor = @convention(c) (AnyClass, Selector, NSString) -> Unmanaged<NSObject>?

    static func filter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") else { return nil }
        for name in ["filterWithType:", "filterWithName:"] {
            let sel = NSSelectorFromString(name)
            guard let method = class_getClassMethod(cls, sel) else { continue }
            let ctor = unsafeBitCast(method_getImplementation(method), to: FilterCtor.self)
            if let f = ctor(cls, sel, type as NSString)?.takeUnretainedValue() {
                f.setValue(type, forKey: "name")
                return f
            }
        }
        return nil
    }
}

extension NSObject {
    func setIfSupported(_ value: Any, forKey key: String) {
        let setter = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
        if responds(to: NSSelectorFromString(setter)) { setValue(value, forKey: key) }
    }
}

enum Motion {
    /// Long, soft ease-out. Feels like macOS window animations.
    static let glide = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
    static let easeIn = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.9, 0.6)
}

enum Grain {
    static let color: CGColor = {
        let size = 192
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data
        else { return NSColor.gray.cgColor }
        let px = data.bindMemory(to: UInt8.self, capacity: size * size * 4)
        var rng = SystemRandomNumberGenerator()
        for i in 0..<(size * size) {
            let v = UInt8.random(in: 0...255, using: &rng)
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255
        }
        guard let image = ctx.makeImage() else { return NSColor.gray.cgColor }
        let ns = NSImage(cgImage: image, size: NSSize(width: size / 2, height: size / 2))
        return NSColor(patternImage: ns).cgColor
    }()
}

// MARK: - Overlay view

final class OverlayView: NSView {
    private let root = CALayer()
    private let revealLayer = CALayer()   // masked by an expanding circle for the Cursor reveal
    private let ambientLayer = CALayer()  // masked by a radial gradient in Ambient mode
    private let holeLayer = CALayer()     // masked with holes where focused windows are
    private let backdrop: CALayer
    private let tintLayer = CALayer()
    private let grainLayer = CALayer()

    private let holeMask = CAShapeLayer()
    private let ambientMask = CAGradientLayer()
    private let revealMask = CAShapeLayer()

    private(set) var holes: [CGRect] = []
    /// Regions that stay clear even though their windows sit below the blur: pinned windows and
    /// (optionally) the Stage Manager strip. Already reduced to the parts actually visible.
    private var clearRegion: CGPath = CGMutablePath()
    private var style = OverlayStyle()
    private var revealToken = 0
    private let cornerRadius: CGFloat = 12

    override init(frame frameRect: NSRect) {
        if let cls = PrivateCA.backdropClass {
            let b = cls.init()
            b.setIfSupported(true, forKey: "windowServerAware")
            backdrop = b
        } else {
            let b = CALayer()
            b.backgroundColor = NSColor(white: 0, alpha: 0.5).cgColor
            backdrop = b
        }
        super.init(frame: frameRect)

        layer = root
        wantsLayer = true
        root.opacity = 0

        root.addSublayer(revealLayer)
        revealLayer.addSublayer(ambientLayer)
        ambientLayer.addSublayer(holeLayer)
        holeLayer.addSublayer(backdrop)
        holeLayer.addSublayer(tintLayer)
        holeLayer.addSublayer(grainLayer)

        holeMask.fillRule = .evenOdd
        holeMask.fillColor = NSColor.black.cgColor
        holeLayer.mask = holeMask

        revealMask.fillColor = NSColor.black.cgColor
        ambientMask.type = .radial
        grainLayer.backgroundColor = Grain.color
        grainLayer.compositingFilter = "overlayBlendMode"

        layoutLayers()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutLayers()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for l in [holeMask, revealMask, ambientMask] as [CALayer] { l.contentsScale = scale }
    }

    private var box: CGRect { CGRect(origin: .zero, size: bounds.size) }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [revealLayer, ambientLayer, holeLayer, backdrop, tintLayer, grainLayer, holeMask, revealMask] {
            l.frame = box
        }
        holeMask.path = maskPath([], clear: clearRegion)
        CATransaction.commit()
        updateAmbient(animated: false, duration: 0)
    }

    // MARK: Style

    func apply(_ s: OverlayStyle) {
        let ambientChanged = s.ambient != style.ambient || s.ambientSpread != style.ambientSpread
        style = s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var filters: [NSObject] = []
        if s.blurRadius > 0.5, let blur = PrivateCA.filter("gaussianBlur") {
            blur.setValue(s.blurRadius, forKey: "inputRadius")
            blur.setValue(true, forKey: "inputNormalizeEdges")
            filters.append(blur)
        }
        if s.monochrome > 0.005, let sat = PrivateCA.filter("colorSaturate") {
            sat.setValue(1 - s.monochrome, forKey: "inputAmount")
            filters.append(sat)
        }
        backdrop.filters = filters
        tintLayer.backgroundColor = s.tint.cgColor
        tintLayer.opacity = s.tintOpacity
        grainLayer.opacity = s.grain * 0.35
        CATransaction.commit()
        if ambientChanged { updateAmbient(animated: false, duration: 0) }
    }

    // MARK: Holes

    /// Records where the focused windows are (view coordinates, front-to-back). No hole is cut for
    /// them: the overlay sits directly beneath them, so they already cover it. Leaving the blur
    /// solid means a window being dragged never exposes a sharp gap behind it.
    func setFocus(_ rects: [CGRect], clear: CGPath) {
        if rects == holes, clear == clearRegion { return }
        let clearChanged = clear != clearRegion
        holes = rects
        clearRegion = clear
        if clearChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            holeMask.removeAnimation(forKey: "glide")
            holeMask.path = maskPath([], clear: clear)
            CATransaction.commit()
        }
        updateAmbient(animated: false, duration: 0)
    }

    /// Optional glide between windows: a temporary clear shape travels from the old window to the
    /// new one, then disappears (the new window covers that spot anyway).
    func glide(from: [CGRect], to rects: [CGRect], clear: CGPath, duration: Double) {
        let (a, b) = Self.pair(from, rects)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let anim = CABasicAnimation(keyPath: "path")
        anim.fromValue = maskPath(a, clear: clear)
        anim.toValue = maskPath(b, clear: clear)
        anim.duration = duration
        anim.timingFunction = Motion.glide
        holeMask.path = maskPath([], clear: clear)
        holeMask.add(anim, forKey: "glide")
        CATransaction.commit()
        holes = rects
        clearRegion = clear
        updateAmbient(animated: true, duration: duration)
    }

    /// Makes two rect lists the same length so their paths can be interpolated.
    /// Missing rects grow out of / collapse into the centre of their counterpart.
    private static func pair(_ a: [CGRect], _ b: [CGRect]) -> ([CGRect], [CGRect]) {
        var a = a, b = b
        while a.count < b.count { let r = b[a.count]; a.append(CGRect(x: r.midX, y: r.midY, width: 0, height: 0)) }
        while b.count < a.count { let r = a[b.count]; b.append(CGRect(x: r.midX, y: r.midY, width: 0, height: 0)) }
        return (a, b)
    }

    /// Even-odd mask: the outer rect is blurred, every shape inside it is a clear cut-out.
    private func maskPath(_ rects: [CGRect], clear: CGPath) -> CGPath {
        let p = CGMutablePath()
        Self.addRounded(p, box.insetBy(dx: -4, dy: -4), 0)
        if !clear.isEmpty { p.addPath(clear) }
        for r in rects { Self.addRounded(p, r, cornerRadius) }
        return p
    }

    /// Rounded rect built from a fixed sequence of elements so any two paths interpolate cleanly.
    private static func addRounded(_ p: CGMutablePath, _ r: CGRect, _ radius: CGFloat) {
        let rad = max(0, min(radius, r.width / 2, r.height / 2))
        let k = rad * 0.5523
        let (x0, x1, y0, y1) = (r.minX, r.maxX, r.minY, r.maxY)
        p.move(to: CGPoint(x: x0 + rad, y: y0))
        p.addLine(to: CGPoint(x: x1 - rad, y: y0))
        p.addCurve(to: CGPoint(x: x1, y: y0 + rad), control1: CGPoint(x: x1 - rad + k, y: y0), control2: CGPoint(x: x1, y: y0 + rad - k))
        p.addLine(to: CGPoint(x: x1, y: y1 - rad))
        p.addCurve(to: CGPoint(x: x1 - rad, y: y1), control1: CGPoint(x: x1, y: y1 - rad + k), control2: CGPoint(x: x1 - rad + k, y: y1))
        p.addLine(to: CGPoint(x: x0 + rad, y: y1))
        p.addCurve(to: CGPoint(x: x0, y: y1 - rad), control1: CGPoint(x: x0 + rad - k, y: y1), control2: CGPoint(x: x0, y: y1 - rad + k))
        p.addLine(to: CGPoint(x: x0, y: y0 + rad))
        p.addCurve(to: CGPoint(x: x0 + rad, y: y0), control1: CGPoint(x: x0, y: y0 + rad - k), control2: CGPoint(x: x0 + rad - k, y: y0))
        p.closeSubpath()
    }

    // MARK: Ambient gradient

    private func updateAmbient(animated: Bool, duration: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(Motion.glide)
        }
        defer { CATransaction.commit() }

        guard style.ambient else {
            if ambientLayer.mask != nil { ambientLayer.mask = nil }
            return
        }
        if ambientLayer.mask == nil {
            CATransaction.setDisableActions(true)
            ambientLayer.mask = ambientMask
        }

        let b = box
        let solid = NSColor.black.cgColor
        let clear = NSColor.black.withAlphaComponent(0).cgColor
        let soft = NSColor.black.withAlphaComponent(0.55).cgColor

        guard let f = holes.first, f.width > 1, f.intersects(b) else {
            ambientMask.frame = b
            ambientMask.colors = [solid, solid, solid, solid]
            ambientMask.locations = [0, 0.33, 0.66, 1]
            return
        }

        let c = CGPoint(x: f.midX, y: f.midY)
        let inner = hypot(f.width, f.height) / 2
        let reach = max(160, style.ambientSpread * hypot(b.width, b.height))
        let radius = inner + reach
        let corners = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY),
                       CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)]
        let far = corners.map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? radius
        let side = 2 * max(radius, far) + 8

        ambientMask.frame = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        ambientMask.startPoint = CGPoint(x: 0.5, y: 0.5)
        ambientMask.endPoint = CGPoint(x: 0.5 + radius / side, y: 0.5 + radius / side)
        let clearStop = Double(inner * 0.6 / radius)
        ambientMask.colors = [clear, clear, soft, solid]
        ambientMask.locations = [0, NSNumber(value: clearStop), NSNumber(value: clearStop + (1 - clearStop) * 0.45), 1]
    }

    // MARK: Reveal / conceal

    private var currentOpacity: Float { root.presentation()?.opacity ?? root.opacity }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
    }

    private func farthestCorner(from p: CGPoint) -> CGFloat {
        let b = box
        return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY),
                CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)]
            .map { hypot($0.x - p.x, $0.y - p.y) }.max() ?? 0
    }

    func reveal(effect: RevealEffect, from point: CGPoint, duration: Double, completion: (() -> Void)? = nil) {
        revealToken += 1
        let token = revealToken
        let startOpacity = currentOpacity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.revealToken == token else { return }
            self.revealLayer.mask = nil
            completion?()
        }
        root.removeAllAnimations()
        root.opacity = 1

        switch effect {
        case .fade:
            revealLayer.mask = nil
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = startOpacity
            fade.toValue = 1
            fade.duration = duration
            fade.timingFunction = Motion.glide
            root.add(fade, forKey: "reveal")
            if startOpacity < 0.05, style.blurRadius > 0.5 {
                let blur = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
                blur.fromValue = 0
                blur.toValue = style.blurRadius
                blur.duration = duration * 1.1
                blur.timingFunction = Motion.glide
                backdrop.add(blur, forKey: "reveal")
            }
        case .cursor:
            revealLayer.mask = revealMask
            let far = farthestCorner(from: point) + 40
            let target = circle(point, far)
            let grow = CABasicAnimation(keyPath: "path")
            grow.fromValue = circle(point, startOpacity < 0.05 ? 0 : far * 0.2)
            grow.toValue = target
            grow.duration = duration * 1.25
            grow.timingFunction = Motion.glide
            revealMask.path = target
            revealMask.add(grow, forKey: "reveal")
        }
        CATransaction.commit()
    }

    func resetHidden() {
        revealToken += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.removeAllAnimations()
        backdrop.removeAnimation(forKey: "reveal")
        root.opacity = 0
        revealLayer.mask = nil
        CATransaction.commit()
    }

    func conceal(effect: RevealEffect, to point: CGPoint, duration: Double, completion: @escaping () -> Void) {
        revealToken += 1
        let token = revealToken
        let startOpacity = currentOpacity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.revealToken == token else { return }
            self.root.opacity = 0
            self.revealLayer.mask = nil
            completion()
        }
        root.removeAllAnimations()
        backdrop.removeAnimation(forKey: "reveal")

        switch effect {
        case .fade:
            revealLayer.mask = nil
            root.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = startOpacity
            fade.toValue = 0
            fade.duration = duration
            fade.timingFunction = Motion.glide
            root.add(fade, forKey: "conceal")
        case .cursor:
            revealLayer.mask = revealMask
            let far = farthestCorner(from: point) + 40
            let target = circle(point, 0)
            let shrink = CABasicAnimation(keyPath: "path")
            shrink.fromValue = circle(point, far)
            shrink.toValue = target
            shrink.duration = duration * 1.25
            shrink.timingFunction = Motion.glide
            revealMask.path = target
            revealMask.add(shrink, forKey: "conceal")
        }
        CATransaction.commit()
    }
}

// MARK: - Overlay window (one per display)

final class OverlayWindow: NSWindow {
    let overlayView: OverlayView
    let displayID: CGDirectDisplayID
    private(set) var anchor: CGWindowID?
    private(set) var holeIDs: [CGWindowID] = []
    private(set) var isRevealed = false

    init(screen: NSScreen) {
        displayID = screen.displayID
        overlayView = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .normal
        // Belongs to a single Space (so it slides with that Space's windows when swiping between
        // desktops) and is transient (Mission Control hides it instead of leaving it on screen).
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        contentView = overlayView
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -frame.minX, dy: -frame.minY) }

    /// Slides the overlay directly underneath the anchor window so the anchor (and
    /// everything above it — menus, popovers, sheets) stays crisp.
    func place(below anchor: CGWindowID?) {
        if let anchor {
            order(.below, relativeTo: Int(anchor))
        } else {
            orderFrontRegardless()
        }
    }

    func setFocus(anchor: CGWindowID?, holeIDs: [CGWindowID]) {
        self.anchor = anchor
        self.holeIDs = holeIDs
    }

    func show(effect: RevealEffect, cursor: CGPoint, duration: Double) {
        guard !isRevealed else { return }
        isRevealed = true
        place(below: anchor)
        overlayView.reveal(effect: effect, from: local(CGRect(origin: cursor, size: .zero)).origin, duration: duration)
    }

    /// Immediately removes the overlay without animating (used for overlays on other Spaces).
    func dismiss() {
        isRevealed = false
        overlayView.resetHidden()
        orderOut(nil)
    }

    func hide(effect: RevealEffect, cursor: CGPoint, duration: Double) {
        guard isRevealed else { return }
        isRevealed = false
        overlayView.conceal(effect: effect, to: local(CGRect(origin: cursor, size: .zero)).origin, duration: duration) { [weak self] in
            guard let self, !self.isRevealed else { return }
            self.orderOut(nil)
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
