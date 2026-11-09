import SwiftUI

/// The little progress icon at the left of a timer bubble. Every style is a single-colour,
/// thin-line drawing on a 24×24 grid so they all sit together like the original ring.
struct ProgressIcon: View {
    let style: TimerStyle
    /// 1 → 0 as the timer runs down.
    var fraction: Double = 1
    let color: Color
    var paused = false
    var done = false
    var ringing = false
    /// Preview mode: progress loops on its own so the style can be seen in action.
    var demo = false
    /// When the timer is running, its end time and length — lets the icon work out progress
    /// itself on every animation frame, so slow motions (a falling petal, draining sand) glide
    /// instead of stepping twice a second.
    var ends: Date? = nil
    var total: TimeInterval = 0

    private var moving: Bool { demo || (!paused && !done) }

    var body: some View {
        Group {
            if style == .ring && !demo {
                RingGlyph(fraction: fraction, color: color, paused: paused, done: done, ringing: ringing)
            } else {
                // Redraws only while something is actually moving; a paused or finished
                // timer costs nothing.
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !(moving || ringing))) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    let left: Double = {
                        if demo { return 1 - (t.truncatingRemainder(dividingBy: 10) / 10) }
                        if done { return 0 }
                        if let ends, total > 0, !paused {
                            return min(1, max(0, ends.timeIntervalSince(ctx.date) / total))
                        }
                        return fraction
                    }()
                    if style == .ring {
                        RingGlyph(fraction: left, color: color, paused: false, done: false, ringing: false)
                    } else {
                        Canvas { gc, size in
                            let s = size.width / 24
                            gc.scaleBy(x: s, y: s)
                            if ringing {
                                // A gentle breathing pulse while the alarm sounds.
                                let k = 1 + 0.07 * sin(t * 6)
                                gc.translateBy(x: 12, y: 12)
                                gc.scaleBy(x: k, y: k)
                                gc.translateBy(x: -12, y: -12)
                            }
                            Glyphs.draw(style, in: &gc, left: left, t: t, moving: moving, color: color,
                                        seconds: demo ? 10 : max(total, 1))
                        }
                    }
                }
                .opacity(paused ? 0.55 : 1)
            }
        }
    }
}

private struct RingGlyph: View {
    let fraction: Double
    let color: Color
    let paused: Bool
    let done: Bool
    let ringing: Bool

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.28), lineWidth: 2.8)
            Circle()
                .trim(from: 0, to: done ? 1 : fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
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
        .foregroundStyle(color)
        .padding(1.6)
    }
}

private enum Glyphs {
    static func draw(_ style: TimerStyle, in gc: inout GraphicsContext, left: Double, t: Double, moving: Bool, color: Color,
                     seconds: Double = 60) {
        let left = min(1, max(0, left))
        switch style {
        case .ring: break
        case .hourglass: hourglass(&gc, left, t, moving, color)
        case .brew: brew(&gc, left, t, moving, color)
        case .runner: runner(&gc, left, t, moving, color)
        case .tree: tree(&gc, left, t, moving, color)
        case .candle: candle(&gc, left, t, moving, color)
        case .moon: moon(&gc, left, t, moving, color)
        case .sunset: sunset(&gc, left, t, moving, color)
        case .tide: tide(&gc, left, t, moving, color)
        case .bloom: bloom(&gc, left, t, moving, color)
        case .summit: summit(&gc, left, t, moving, color, seconds: seconds)
        case .coffee: coffee(&gc, left, t, moving, color)
        case .ice: ice(&gc, left, t, moving, color)
        }
    }

    private static func line(_ w: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
    }

    private static func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    // Straight glass walls and a heavy frame. The sand is inset from the glass so a dark gap
    // keeps it readable; a dotted stream falls while the timer runs.
    private static func hourglass(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var caps = Path()
        caps.move(to: pt(5, 2.4)); caps.addLine(to: pt(19, 2.4))
        caps.move(to: pt(5, 21.6)); caps.addLine(to: pt(19, 21.6))
        gc.stroke(caps, with: .color(c), style: line(2.6))

        var glass = Path()
        glass.move(to: pt(6.6, 3.4)); glass.addLine(to: pt(11.2, 11.4))
        glass.addLine(to: pt(11.2, 12.6)); glass.addLine(to: pt(6.6, 20.6))
        glass.move(to: pt(17.4, 3.4)); glass.addLine(to: pt(12.8, 11.4))
        glass.addLine(to: pt(12.8, 12.6)); glass.addLine(to: pt(17.4, 20.6))
        gc.stroke(glass, with: .color(c), style: line(1.8))

        let k = sqrt(left), m = sqrt(1 - left)
        if k > 0.03 {
            var top = Path()
            top.move(to: pt(12 - 3.0 * k, 10.8 - 6.0 * k)); top.addLine(to: pt(12 + 3.0 * k, 10.8 - 6.0 * k))
            top.addLine(to: pt(12, 10.8)); top.closeSubpath()
            gc.fill(top, with: .color(c))
        }
        let pileTop = 19.9 - 5.4 * m
        if m > 0.03 {
            var pile = Path()
            pile.move(to: pt(12 - 3.6 * m, 19.9)); pile.addLine(to: pt(12, pileTop)); pile.addLine(to: pt(12 + 3.6 * m, 19.9))
            pile.closeSubpath()
            gc.fill(pile, with: .color(c))
        }
        if left > 0.02 {
            var stream = Path()
            stream.move(to: pt(12, 13.2)); stream.addLine(to: pt(12, pileTop - 0.4))
            let phase = moving ? CGFloat(-t * 6) : 0
            gc.stroke(stream, with: .color(c),
                      style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [1.6, 1.5], dashPhase: phase))
        }
    }

    // A round-bottomed flask that fills as time passes, with solid bubbles rising through it.
    private static func brew(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let center = pt(12, 15.2), r = 6.4
        var flask = Path()
        flask.move(to: pt(10.1, 3)); flask.addLine(to: pt(10.1, 9.1))
        flask.addArc(center: center, radius: r, startAngle: .radians(atan2(9.1 - 15.2, 10.1 - 12)),
                     endAngle: .radians(atan2(9.1 - 15.2, 13.9 - 12)), clockwise: true)
        flask.addLine(to: pt(13.9, 3))

        let level = 21.6 - (3 + (1 - left) * 13)
        gc.drawLayer { layer in
            var shape = flask
            shape.closeSubpath()
            layer.clip(to: shape)
            layer.fill(Path(CGRect(x: 0, y: level, width: 24, height: 24)), with: .color(c.opacity(0.5)))
            for i in 0..<2 {
                let fi = Double(i)
                let phase = moving ? (t * (0.42 + 0.13 * fi) + fi * 0.5).truncatingRemainder(dividingBy: 1) : 0.3 + fi * 0.4
                let y = 20.5 - phase * (20.5 - level)
                guard y > level + 1.2 else { continue }
                let x = 12 + (i == 0 ? -1.8 : 1.6) + (moving ? sin(t * 1.6 + fi * 2) * 0.6 : 0)
                let rr = 1.0 + 0.5 * phase
                layer.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2)), with: .color(c))
            }
        }

        var rim = Path()
        rim.move(to: pt(8.8, 3)); rim.addLine(to: pt(15.2, 3))
        gc.stroke(rim, with: .color(c), style: line(2.4))
        gc.stroke(flask, with: .color(c), style: line(2))
    }

    // A bold stick figure with speed lines, running above a chunky track that fills as time passes.
    private static func runner(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var lane = Path()
        lane.move(to: pt(2.6, 22.3)); lane.addLine(to: pt(21.4, 22.3))
        gc.stroke(lane, with: .color(c.opacity(0.3)), style: line(2.2))
        if left < 0.995 {
            var done = Path()
            done.move(to: pt(2.6, 22.3)); done.addLine(to: pt(2.6 + 18.8 * (1 - left), 22.3))
            gc.stroke(done, with: .color(c), style: line(2.2))
        }

        var speed = Path()
        speed.move(to: pt(2.8, 8.4)); speed.addLine(to: pt(6.0, 8.4))
        speed.move(to: pt(2.0, 12.0)); speed.addLine(to: pt(5.0, 12.0))
        gc.stroke(speed, with: .color(c.opacity(0.55)), style: line(1.4))

        let phi = moving ? t * 9 : 0.7
        let bob = moving ? -abs(sin(phi)) * 0.5 : 0
        let head = pt(14.6, 3.5 + bob)
        gc.fill(Path(ellipseIn: CGRect(x: head.x - 2.4, y: head.y - 2.4, width: 4.8, height: 4.8)), with: .color(c))

        let hip = pt(11.4, 12.0 + bob)
        var body = Path()
        body.move(to: pt(13.6, 6.6 + bob)); body.addLine(to: hip)
        for side in [0.0, Double.pi] {
            let a = sin(phi + side)
            // Leg: thigh swings, shin folds back on the recovery stroke.
            let thigh = a * 0.8
            let knee = pt(hip.x + sin(thigh) * 4.3, hip.y + cos(thigh) * 4.3)
            let shin = thigh - 0.25 - 1.0 * max(0, -cos(phi + side))
            let foot = pt(knee.x + sin(shin) * 4.2, knee.y + cos(shin) * 4.2)
            body.move(to: hip); body.addLine(to: knee); body.addLine(to: foot)
            // Arm: swings opposite its leg, elbow bent forward.
            let shoulder = pt(13.0, 8.0 + bob)
            let upper = -a * 0.95
            let elbow = pt(shoulder.x + sin(upper) * 3.2, shoulder.y + cos(upper) * 3.2)
            let hand = pt(elbow.x + sin(upper + 1.6) * 2.7, elbow.y + cos(upper + 1.6) * 2.7)
            body.move(to: shoulder); body.addLine(to: elbow); body.addLine(to: hand)
        }
        gc.stroke(body, with: .color(c), style: line(2.4))
    }

    // A two-leaf sprout that grows into a fluffy three-lobed tree, swaying gently while it runs.
    private static func tree(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let e = 1 - left, ground = 21.4
        var soil = Path()
        soil.move(to: pt(5.5, ground)); soil.addLine(to: pt(18.5, ground))
        gc.stroke(soil, with: .color(c), style: line(2.2))

        if e < 0.22 {
            let s = 1.0 + e
            var stem = Path()
            stem.move(to: pt(12, ground)); stem.addLine(to: pt(12, ground - 5.5 * s))
            gc.stroke(stem, with: .color(c), style: line(2))
            let sway = moving ? sin(t * 1.6) * 0.08 : 0
            for dir in [-1.0, 1.0] {
                let cx = 12 + dir * 2.4 * s, cy = ground - 5.2 * s
                let leaf = Path(ellipseIn: CGRect(x: -2.4 * s, y: -1.25 * s, width: 4.8 * s, height: 2.5 * s))
                    .applying(CGAffineTransform(rotationAngle: dir * -0.55 + sway)
                        .concatenating(CGAffineTransform(translationX: cx, y: cy)))
                gc.fill(leaf, with: .color(c))
            }
            return
        }

        let g = (e - 0.22) / 0.78
        let th = 4 + 4.5 * g, top = ground - th
        var trunk = Path()
        trunk.move(to: pt(12, ground)); trunk.addLine(to: pt(12, top))
        gc.stroke(trunk, with: .color(c), style: line(2.4))

        let r = 2.6 + 2.9 * g
        let sway = moving ? sin(t * 1.3) * 0.3 : 0
        let x = 12 + sway
        var canopy = Path(ellipseIn: CGRect(x: x - r, y: top - r * 1.75, width: r * 2, height: r * 2))
        canopy = canopy.union(Path(ellipseIn: CGRect(x: x - r * 1.75, y: top - r * 1.15, width: r * 2, height: r * 2)))
        canopy = canopy.union(Path(ellipseIn: CGRect(x: x - r * 0.25, y: top - r * 1.15, width: r * 2, height: r * 2)))
        gc.fill(canopy, with: .color(c.opacity(0.4)))
        gc.stroke(canopy, with: .color(c), style: line(1.9))
    }
}

// MARK: - More styles

extension Glyphs {
    static func circle(_ c: CGPoint, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// A candle that burns down under a big, flickering flame; it goes out when the timer ends.
    static func candle(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var base = Path(); base.move(to: pt(6, 21.6)); base.addLine(to: pt(18, 21.6))
        gc.stroke(base, with: .color(c), style: line(2.4))
        let top = 20.3 - (2.6 + 7.4 * left)
        let body = Path(roundedRect: CGRect(x: 8.6, y: top, width: 6.8, height: 20.3 - top), cornerRadius: 1.2)
        gc.fill(body, with: .color(c.opacity(0.4)))
        gc.stroke(body, with: .color(c), style: line(2))
        // A little wax drip down one side.
        var drip = Path(); drip.move(to: pt(9.5, top + 0.6)); drip.addLine(to: pt(9.5, top + 2.2 + 1.0 * left))
        gc.stroke(drip, with: .color(c), style: line(1.6))
        var wick = Path(); wick.move(to: pt(12, top)); wick.addLine(to: pt(12, top - 1.1))
        gc.stroke(wick, with: .color(c), style: line(1.4))
        guard left > 0.001 else { return }
        // Height and lean both flicker on a few out-of-step rhythms so it never looks mechanical.
        let flicker = 1 + 0.12 * sin(t * 9.3) + 0.07 * sin(t * 15.7) + 0.04 * sin(t * 23.1)
        let lean = 0.9 * sin(t * 4.1) + 0.4 * sin(t * 7.7)
        let fy = top - 1.0, h = 7.2 * flicker, w = 3.1 * (2 - flicker * 0.9)
        var flame = Path()
        flame.move(to: pt(12 + lean, fy - h))
        flame.addCurve(to: pt(12, fy), control1: pt(12 + w + lean * 0.4, fy - h * 0.45), control2: pt(12 + w * 0.9, fy))
        flame.addCurve(to: pt(12 + lean, fy - h), control1: pt(12 - w * 0.9, fy), control2: pt(12 - w + lean * 0.4, fy - h * 0.45))
        gc.fill(flame, with: .color(c))
        // A soft halo that breathes with the flame.
        gc.fill(circle(pt(12 + lean * 0.3, fy - h * 0.4), h * 0.62), with: .color(c.opacity(0.14 * flicker)))
    }

    /// No outline — a moon that wanes to nothing, with three big pointy stars twinkling around it.
    static func moon(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let ctr = pt(11.0, 13.4), r = 8.0
        let off = 2.2 * r * pow(left, 0.75)   // full at the start, a vanishing sliver at the end, gone when done
        let shadow = circle(pt(ctr.x + off * 0.92, ctr.y - off * 0.38), r * 1.04)
        gc.fill(circle(ctr, r).subtracting(shadow), with: .color(c))

        // Pointy four-point stars out in the corners, each twinkling on its own rhythm by growing
        // and shrinking (and brightening a touch) — they never disappear.
        let stars: [(x: Double, y: Double, a: Double, speed: Double, phase: Double)] = [
            (19.8, 4.2, 3.35, 2.3, 0), (3.4, 3.4, 2.6, 1.7, 2.1), (21.0, 20.2, 2.2, 2.9, 4.0),
        ]
        for st in stars {
            let pulse = 0.5 + 0.5 * sin(t * st.speed + st.phase)
            let tw = 0.82 + 0.18 * pulse
            let a = st.a * (0.6 + 0.4 * pulse), b = a * 0.11
            var star = Path()
            star.move(to: pt(st.x, st.y - a))
            star.addQuadCurve(to: pt(st.x + a, st.y), control: pt(st.x + b, st.y - b))
            star.addQuadCurve(to: pt(st.x, st.y + a), control: pt(st.x + b, st.y + b))
            star.addQuadCurve(to: pt(st.x - a, st.y), control: pt(st.x - b, st.y + b))
            star.addQuadCurve(to: pt(st.x, st.y - a), control: pt(st.x - b, st.y - b))
            gc.fill(star, with: .color(c.opacity(tw)))
        }
    }

    /// The sun sinks below the horizon; its rays and the reflection on the water fade.
    static func sunset(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let horizon = 16.5
        let sunY = horizon + 4.5 - 10.5 * left, r = 4.6
        gc.drawLayer { l in
            l.clip(to: Path(CGRect(x: 0, y: 0, width: 24, height: horizon - 1.2)))
            l.fill(circle(pt(12, sunY), r), with: .color(c))
            // Rays shrink as the sun goes down.
            var rays = Path()
            let len = 1.2 + 1.8 * left
            for i in 0..<7 {
                let a = Double.pi * (1 + Double(i) / 6) + sin(t * 0.8) * 0.04
                let r0 = r + 1.6
                rays.move(to: pt(12 + cos(a) * r0, sunY + sin(a) * r0))
                rays.addLine(to: pt(12 + cos(a) * (r0 + len), sunY + sin(a) * (r0 + len)))
            }
            l.stroke(rays, with: .color(c), style: line(1.6))
        }
        var ground = Path(); ground.move(to: pt(2.5, horizon)); ground.addLine(to: pt(21.5, horizon))
        gc.stroke(ground, with: .color(c), style: line(2.2))
        // Reflection on the water, fading as the light goes.
        var water = Path()
        water.move(to: pt(8, horizon + 2.8)); water.addLine(to: pt(16, horizon + 2.8))
        water.move(to: pt(9.8, horizon + 5.2)); water.addLine(to: pt(14.2, horizon + 5.2))
        gc.stroke(water, with: .color(c.opacity(0.25 + 0.6 * left)), style: line(1.6))
    }

    /// Water drains out of a circle with a gentle rolling wave.
    static func tide(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let ctr = pt(12, 12), r = 9.4
        let level = ctr.y + r - 2 * r * left
        gc.drawLayer { l in
            l.clip(to: circle(ctr, r))
            var wave = Path()
            wave.move(to: pt(0, level))
            for x in stride(from: 0.0, through: 24.0, by: 0.5) {
                wave.addLine(to: pt(x, level + 0.9 * sin(x * 0.55 + t * 3)))
            }
            wave.addLine(to: pt(24, 24)); wave.addLine(to: pt(0, 24)); wave.closeSubpath()
            l.fill(wave, with: .color(c.opacity(0.55)))
        }
        gc.stroke(circle(ctr, r), with: .color(c), style: line(2.2))
    }

    /// A full five-petal flower. Each fifth of the timer one petal lets go and drifts down to
    /// rest by the stem; the last one falls as the timer completes.
    static func bloom(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let ctr = pt(12, 8.6), ground = 21.2
        var stem = Path(); stem.move(to: pt(12, ground)); stem.addLine(to: pt(12, 11.5))
        gc.stroke(stem, with: .color(c), style: line(2))

        func petal(_ i: Int) -> Path {
            let a = Double(i) / 5 * 2 * .pi - .pi / 2
            return Path(ellipseIn: CGRect(x: 0.7, y: -2.1, width: 5.2, height: 4.2))
                .applying(CGAffineTransform(rotationAngle: a).concatenating(CGAffineTransform(translationX: ctr.x, y: ctr.y)))
        }

        let seg = left * 5, k = Int(seg.rounded(.down)), frac = seg - Double(k)
        let fallWindow = 0.22
        let falling = frac > 0 && frac < fallWindow ? k : nil
        let attached = falling != nil ? k : min(5, frac >= fallWindow ? k + 1 : k)

        // Petals already on the ground.
        let fallen = 5 - attached - (falling == nil ? 0 : 1)
        let spots: [(Double, Double)] = [(8.2, 0.35), (15.9, -0.4), (9.9, -0.2), (14.2, 0.3), (6.7, -0.1)]
        // A petal shape centred on its own middle, so falling ones can move and turn smoothly.
        func petalShape(w: Double, h: Double, angle: Double, at p: CGPoint) -> Path {
            Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                .applying(CGAffineTransform(rotationAngle: angle).concatenating(CGAffineTransform(translationX: p.x, y: p.y)))
        }
        for j in 0..<max(0, fallen) {
            let (x, rot) = spots[j]
            let p = petalShape(w: 3.8, h: 1.7, angle: rot, at: pt(x, ground - 0.4))
            gc.fill(p, with: .color(c.opacity(0.4)))
            gc.stroke(p, with: .color(c), style: line(1.1))
        }

        var head = Path()
        for i in 0..<attached { head = head.isEmpty ? petal(i) : head.union(petal(i)) }
        if !head.isEmpty {
            gc.fill(head, with: .color(c.opacity(0.4)))
            gc.stroke(head, with: .color(c), style: line(1.5))
        }

        if let i = falling {
            // p runs 0 → 1 over the fall. The petal first loosens in place, then glides down
            // in a slow, gentle side-to-side drift, shrinking to its resting size as it lands.
            let p = 1 - frac / fallWindow
            let loosen = min(1, p / 0.15)
            let glide = max(0, (p - 0.15) / 0.85)
            let ease = glide * glide * (3 - 2 * glide)
            let a = Double(i) / 5 * 2 * .pi - .pi / 2
            let start = pt(ctr.x + cos(a) * 3.3, ctr.y + sin(a) * 3.3)
            let (restX, restRot) = spots[min(4, fallen)]
            let rest = pt(restX, ground - 0.4)
            let drift = sin(glide * .pi * 2.2) * 1.4 * (1 - ease)
            let x = start.x + (rest.x - start.x) * ease + drift + cos(a) * 0.5 * loosen
            let y = start.y + (rest.y - start.y) * ease + sin(a) * 0.5 * loosen
            let angle = a + (restRot - a) * ease + sin(glide * .pi * 2.2) * 0.35 * (1 - ease)
            let shape = petalShape(w: 5.2 + (3.8 - 5.2) * ease, h: 4.2 + (1.7 - 4.2) * ease, angle: angle, at: pt(x, y))
            gc.fill(shape, with: .color(c.opacity(0.4)))
            gc.stroke(shape, with: .color(c), style: line(1.5 - 0.4 * ease))
        }
        gc.fill(circle(ctr, 1.9), with: .color(c))
    }

    /// A hiker with a backpack walks up the mountain one real step at a time, with weight and
    /// gravity: his hip is carried up over whichever leg is planted (so he vaults over each step and
    /// sinks a little when both feet are down), he dips before pushing off, absorbs each landing,
    /// leans into the uphill and back on the downhill, and his arms swing against his legs.
    /// Steps are spread across the timer, so he genuinely climbs rather than walking on the spot.
    /// At the top he cheers with both arms up.
    static func summit(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color,
                       seconds: Double) {
        var mountain = Path()
        mountain.move(to: pt(2.2, 21.4)); mountain.addLine(to: pt(8.6, 12)); mountain.addLine(to: pt(11.4, 15))
        mountain.addLine(to: pt(16.6, 7)); mountain.addLine(to: pt(21.8, 21.4)); mountain.closeSubpath()
        gc.fill(mountain, with: .color(c.opacity(0.3)))
        gc.stroke(mountain, with: .color(c), style: line(1.8))
        var flagPole = Path(); flagPole.move(to: pt(16.6, 7)); flagPole.addLine(to: pt(16.6, 1.6))
        gc.stroke(flagPole, with: .color(c), style: line(1.3))
        var cloth = Path()
        cloth.move(to: pt(16.6, 1.6)); cloth.addLine(to: pt(20.0 + 0.3 * sin(t * 5), 2.6)); cloth.addLine(to: pt(16.6, 3.8)); cloth.closeSubpath()
        gc.fill(cloth, with: .color(c))

        // ---- The trail along the ridge (it ends low enough that a big cheering hiker still fits) ----
        let route = [pt(3.8, 19.6), pt(8.6, 12), pt(11.4, 15), pt(12.9, 12.7)]
        var lens: [Double] = []
        for i in 1..<route.count { lens.append(hypot(route[i].x - route[i - 1].x, route[i].y - route[i - 1].y)) }
        let total = lens.reduce(0, +)
        func trail(_ d: Double) -> CGPoint {
            var rest = max(0, min(total, d))
            for i in 1..<route.count {
                if rest <= lens[i - 1] || i == route.count - 1 {
                    let a = route[i - 1], b = route[i], f = min(1, rest / lens[i - 1])
                    return pt(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)
                }
                rest -= lens[i - 1]
            }
            return route.last!
        }
        // Feet rest fully on top of the outline (half the ridge stroke + half the figure stroke).
        func ground(_ d: Double) -> CGPoint { let p = trail(d); return pt(p.x, p.y - 1.6) }
        func smooth(_ x: Double) -> Double { let x = max(0, min(1, x)); return x * x * (3 - 2 * x) }
        func span(_ u: Double, _ a: Double, _ b: Double) -> Double { smooth((u - a) / (b - a)) }
        func bump(_ u: Double, _ a: Double, _ b: Double) -> Double {      // 0 → 1 → 0 between a and b
            guard u > a, u < b else { return 0 }
            return sin(.pi * (u - a) / (b - a))
        }

        // ---- Which step, and how far through its motion ----
        // Footholds are fixed spots on the ridge; standing pose n has feet on footholds n and n+1.
        let moves = 7
        let gap = total / Double(moves + 1)
        let done = left <= 0.001
        let stepSeconds = 1.7
        let interval = max(0.001, seconds / Double(moves))
        let window = min(0.9, stepSeconds / interval)
        let x = (1 - left) * Double(moves)
        var n = min(moves, Int(x.rounded(.down)))
        var u = 1.0                                   // 1 = standing still between steps
        if !done, n < moves {
            let local = x - Double(n)
            if local > 1 - window { u = min(1, (local - (1 - window)) / window); n += 1 }
        }
        if n == 0 { u = 1 }
        let stepping = u < 1

        // ---- Feet ----
        // During step n the trailing foot (foothold n-1) swings past the planted one (n) to n+1.
        let prev = max(0, n - 1)
        let planted = ground(Double(n) * gap)
        let swingFrom = Double(prev) * gap, swingTo = Double(n + 1) * gap
        let footU = stepping ? span(u, 0.2, 0.68) : 1
        let swingD = swingFrom + (swingTo - swingFrom) * footU
        let fromG = ground(swingFrom), toG = ground(swingTo)
        // Lift enough to clear the highest ground between the two footholds.
        var highest = min(fromG.y, toG.y)
        for i in 0...8 { highest = min(highest, ground(swingFrom + (swingTo - swingFrom) * Double(i) / 8).y) }
        let straightY = fromG.y + (toG.y - fromG.y) * footU
        let clearance = 1.0 + max(0, straightY - highest)
        let swingFoot = pt(ground(swingD).x, straightY - (stepping ? sin(.pi * footU) * clearance : 0))
        let liftedOff = stepping && u > 0.2, landed = !stepping || u >= 0.68

        // ---- Hip: carried by whichever legs are on the ground ----
        let k = 1.67
        let thigh = 1.45 * k, shin = 1.45 * k
        // 0 standing still → 1 mid-step → 0 again: drives the bend-forward-then-straighten-up rhythm.
        let effort = stepping ? pow(bump(u, 0.0, 1.0), 0.7) : 0
        let reach = (thigh + shin) * (0.995 - 0.05 * effort)
        let bodyFrom = (Double(prev) + 0.5) * gap, bodyTo = (Double(n) + 0.5) * gap
        let bodyU = stepping ? span(u, 0.12, 0.88) : 1
        let bodyD = n == 0 ? 0.5 * gap : bodyFrom + (bodyTo - bodyFrom) * bodyU
        let hipX = ground(bodyD).x + 0.15 * k - (stepping ? 0.25 * bump(u, 0.0, 0.25) : 0)   // sways back to gather
        var support: [CGPoint] = [planted]
        if stepping && !liftedOff { support.append(fromG) }   // back foot still down, about to push off
        if landed && stepping { support.append(toG) }
        if !stepping { support.append(swingFoot) }
        // The highest the hip can be while every planted foot is still within leg's reach.
        var hipY = -Double.infinity
        for f in support {
            let dx = min(abs(hipX - f.x), reach * 0.98)
            hipY = max(hipY, f.y - sqrt(reach * reach - dx * dx))
        }
        hipY += 0.03 * k + 0.28 * k * effort                                // straight at rest, knees bend to step
        if stepping {
            hipY += 0.35 * bump(u, 0.0, 0.22)                               // sink before pushing off
            hipY += 0.4 * bump(u, 0.64, 0.9)                                // absorb the landing
        }
        if moving && !done {
            hipY += 0.06 * sin(t * 2.2) * (1 - effort)                      // breathing, fading out mid-step
        }
        let hip = pt(hipX, hipY)

        // ---- Posture: lean into the hill, a little more while pushing ----
        let ahead = trail(bodyD + 0.8), behind = trail(bodyD - 0.8)
        let grade = (behind.y - ahead.y) / max(0.001, hypot(ahead.x - behind.x, ahead.y - behind.y))   // + uphill
        // Stands tall between steps; leans into each step (more uphill, less going down), then straightens.
        let stepLean = 0.18 + 0.32 * max(0, grade) - 0.14 * max(0, -grade)
        let lean = done ? 0.0 : 0.03 + stepLean * effort
        let up = (x: sin(lean), y: -cos(lean))
        let neck = pt(hip.x + up.x * 1.95 * k, hip.y + up.y * 1.95 * k)
        let head = pt(neck.x + up.x * 1.0 * k + (stepping ? 0.1 * bump(u, 0.15, 0.75) : 0), neck.y + up.y * 1.0 * k)
        let shoulder = pt(hip.x + up.x * 1.7 * k, hip.y + up.y * 1.7 * k)

        /// Two-bone limb: the joint lands where both bones meet, bending forward (knees) or down (elbows).
        func limb(from a: CGPoint, to b: CGPoint, _ l1: Double, _ l2: Double, knee: Bool) -> (CGPoint, CGPoint) {
            let dx = b.x - a.x, dy = b.y - a.y
            let dist = max(0.01, min(hypot(dx, dy), l1 + l2 - 0.01))
            let dir = atan2(dy, dx)
            let bend = acos(max(-1, min(1, (l1 * l1 + dist * dist - l2 * l2) / (2 * l1 * dist))))
            let j1 = pt(a.x + cos(dir - bend) * l1, a.y + sin(dir - bend) * l1)
            let j2 = pt(a.x + cos(dir + bend) * l1, a.y + sin(dir + bend) * l1)
            let joint = knee ? (j1.x >= j2.x ? j1 : j2) : (j1.y >= j2.y ? j1 : j2)
            return (joint, pt(a.x + cos(dir) * dist, a.y + sin(dir) * dist))
        }

        var fig = Path()
        let feet = done ? [ground(total - gap * 0.85), ground(total - gap * 0.15)] : [planted, swingFoot]
        for f in feet {
            let (kneeJ, end) = limb(from: hip, to: f, thigh, shin, knee: true)
            fig.move(to: hip); fig.addLine(to: kneeJ); fig.addLine(to: end)
        }
        fig.move(to: hip); fig.addLine(to: neck)

        // ---- Arms: swing against the legs; up in a Y at the top ----
        if done {
            fig.move(to: shoulder); fig.addLine(to: pt(shoulder.x - 1.2 * k, shoulder.y - 2.1 * k))
            fig.move(to: shoulder); fig.addLine(to: pt(shoulder.x + 1.2 * k, shoulder.y - 2.1 * k))
        } else {
            let swing = stepping ? sin(.pi * footU) : 0
            for (rest, reachAmt) in [(0.04, 0.6), (-0.08, -0.5)] {
                let angle = rest + reachAmt * swing + lean * 0.6
                let elbow = pt(shoulder.x + sin(angle) * 1.1 * k, shoulder.y + cos(angle) * 1.1 * k)
                let fore = angle + 0.4 + 0.4 * max(0, reachAmt) * swing
                fig.move(to: shoulder); fig.addLine(to: elbow)
                fig.addLine(to: pt(elbow.x + sin(fore) * 1.0 * k, elbow.y + cos(fore) * 1.0 * k))
            }
        }

        let mid = pt((hip.x + neck.x) / 2 - cos(lean) * 0.85 * k, (hip.y + neck.y) / 2 - sin(lean) * 0.85 * k)
        let pack = Path(roundedRect: CGRect(x: -0.65 * k, y: -1.0 * k, width: 1.3 * k, height: 2.0 * k), cornerRadius: 0.35 * k)
            .applying(CGAffineTransform(rotationAngle: lean).concatenating(CGAffineTransform(translationX: mid.x, y: mid.y)))
        let skull = circle(head, 0.85 * k)

        // The mountain's top edge; nothing of the hiker may come within `margin` of it.
        let ridge = [pt(2.2, 21.4), pt(8.6, 12), pt(11.4, 15), pt(16.6, 7), pt(21.8, 21.4)]
        func ridgeY(_ x: Double) -> Double? {
            for i in 1..<ridge.count where x >= ridge[i - 1].x && x <= ridge[i].x {
                let a = ridge[i - 1], b = ridge[i]
                return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
            }
            return nil
        }
        let margin = 1.55
        var lift = 0.0
        func check(_ p: CGPoint) {
            if let h = ridgeY(p.x) { lift = max(lift, p.y - (h - margin)) }
        }
        // Sample along every limb (not just the joints) so a shin can't cut through the hump's peak.
        let segments = fig.cgPath.copy(dashingWithPhase: 0, lengths: [0.08, 0.08])
        segments.applyWithBlock { el in
            let e = el.pointee
            if e.type == .moveToPoint || e.type == .addLineToPoint { check(e.points[0]) }
        }
        pack.cgPath.applyWithBlock { el in
            let e = el.pointee
            if e.type != .closeSubpath { check(e.points[0]) }
        }
        check(pt(head.x, head.y + 0.85 * k))
        let raise = CGAffineTransform(translationX: 0, y: -lift)

        gc.stroke(fig.applying(raise), with: .color(c), style: line(1.35))
        gc.fill(skull.applying(raise), with: .color(c))
        gc.fill(pack.applying(raise), with: .color(c))
    }

    /// A cup that empties while wisps of steam rise, sway and fade.
    static func coffee(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var cup = Path()
        cup.move(to: pt(4.4, 10.5)); cup.addLine(to: pt(5.6, 19.6)); cup.addQuadCurve(to: pt(7.6, 21.6), control: pt(5.8, 21.6))
        cup.addLine(to: pt(14.4, 21.6)); cup.addQuadCurve(to: pt(16.4, 19.6), control: pt(16.2, 21.6)); cup.addLine(to: pt(17.6, 10.5))
        let level = 21.0 - 9.6 * left
        gc.drawLayer { l in
            var inside = cup; inside.closeSubpath(); l.clip(to: inside)
            l.fill(Path(CGRect(x: 0, y: level, width: 24, height: 24)), with: .color(c.opacity(0.5)))
        }
        gc.stroke(cup, with: .color(c), style: line(2))
        var rim = Path(); rim.move(to: pt(3.6, 10.5)); rim.addLine(to: pt(18.4, 10.5))
        gc.stroke(rim, with: .color(c), style: line(2.2))
        var handle = Path()
        handle.move(to: pt(17.3, 13)); handle.addQuadCurve(to: pt(17.0, 18.2), control: pt(22.2, 14.6))
        gc.stroke(handle, with: .color(c), style: line(1.9))

        // Three wisps on staggered loops: each rises from the cup, curls side to side and fades out.
        let strength = 0.35 + 0.65 * left
        for (i, x) in [7.4, 11.0, 14.6].enumerated() {
            let p = (t * 0.45 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
            let fade = sin(p * .pi) * strength
            guard fade > 0.02 else { continue }
            let rise = p * 3.2
            let sway = sin(t * 1.8 + Double(i) * 2.0) * 1.3
            var wisp = Path()
            wisp.move(to: pt(x, 8.8 - rise))
            wisp.addCurve(to: pt(x + sway * 0.4, 3.4 - rise),
                          control1: pt(x - 1.5 - sway * 0.3, 7.0 - rise),
                          control2: pt(x + 1.5 + sway * 0.6, 5.2 - rise))
            gc.stroke(wisp, with: .color(c.opacity(fade)), style: line(1.6))
        }
    }

    /// An ice cube that shrinks into a puddle that's there from the first second and keeps spreading.
    static func ice(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let e = 1 - left
        let rx = 6.6 + 3.8 * e, ry = 0.95 + 0.85 * e
        let puddle = Path(ellipseIn: CGRect(x: 12 - rx, y: 19.9 - ry, width: rx * 2, height: ry * 2))
        gc.fill(puddle, with: .color(c.opacity(0.45)))
        let side = 2.6 + 9.0 * left
        guard side > 2.65 else { return }
        let cube = Path(roundedRect: CGRect(x: 12 - side / 2, y: 19.4 - side, width: side, height: side), cornerRadius: 1.2 + 0.6 * e)
        gc.fill(cube, with: .color(c.opacity(0.35)))
        gc.stroke(cube, with: .color(c), style: line(2))
        if side > 5 {
            var shine = Path()
            shine.move(to: pt(12 - side / 2 + 1.8, 19.4 - side + 3.2)); shine.addLine(to: pt(12 - side / 2 + 1.8, 19.4 - side + 1.8))
            shine.addLine(to: pt(12 - side / 2 + 3.2, 19.4 - side + 1.8))
            gc.stroke(shine, with: .color(c), style: line(1.4))
        }
        // Drips run down the side and land in the puddle.
        for i in 0..<2 {
            let dp = (t * 0.55 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
            guard dp < 0.6 else { continue }
            let x = i == 0 ? 12 + side / 2 - 0.6 : 12 - side / 2 + 0.6
            let y = 19.4 - side * 0.35 + dp / 0.6 * side * 0.35
            gc.fill(circle(pt(x, y), 0.7), with: .color(c.opacity(1 - dp)))
        }
    }
}
