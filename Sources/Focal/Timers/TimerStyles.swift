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
                    let left = demo ? 1 - (t.truncatingRemainder(dividingBy: 6) / 6) : (done ? 0 : fraction)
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
                            Glyphs.draw(style, in: &gc, left: left, t: t, moving: moving, color: color)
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
        .foregroundStyle(color)
        .padding(1.25)
    }
}

private enum Glyphs {
    static func draw(_ style: TimerStyle, in gc: inout GraphicsContext, left: Double, t: Double, moving: Bool, color: Color) {
        let left = min(1, max(0, left))
        switch style {
        case .ring: break
        case .hourglass: hourglass(&gc, left, t, moving, color)
        case .brew: brew(&gc, left, t, moving, color)
        case .runner: runner(&gc, left, t, moving, color)
        case .tree: tree(&gc, left, t, moving, color)
        }
    }

    private static func line(_ w: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
    }

    // Sand drains from the top bulb into a growing pile; a dotted stream falls while it runs.
    private static func hourglass(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var caps = Path()
        caps.move(to: CGPoint(x: 5.5, y: 2.5)); caps.addLine(to: CGPoint(x: 18.5, y: 2.5))
        caps.move(to: CGPoint(x: 5.5, y: 21.5)); caps.addLine(to: CGPoint(x: 18.5, y: 21.5))
        gc.stroke(caps, with: .color(c), style: line(2))

        var glass = Path()
        glass.move(to: CGPoint(x: 7, y: 3.5))
        glass.addQuadCurve(to: CGPoint(x: 11.2, y: 12), control: CGPoint(x: 7, y: 9))
        glass.addQuadCurve(to: CGPoint(x: 7, y: 20.5), control: CGPoint(x: 7, y: 15))
        glass.move(to: CGPoint(x: 17, y: 3.5))
        glass.addQuadCurve(to: CGPoint(x: 12.8, y: 12), control: CGPoint(x: 17, y: 9))
        glass.addQuadCurve(to: CGPoint(x: 17, y: 20.5), control: CGPoint(x: 17, y: 15))
        gc.stroke(glass, with: .color(c), style: line(1.4))

        let k = sqrt(left), m = sqrt(1 - left)
        if k > 0.03 {
            var top = Path()
            top.move(to: CGPoint(x: 12 - 3.9 * k, y: 11.3 - 6.6 * k))
            top.addLine(to: CGPoint(x: 12 + 3.9 * k, y: 11.3 - 6.6 * k))
            top.addLine(to: CGPoint(x: 12, y: 11.3))
            top.closeSubpath()
            gc.fill(top, with: .color(c))
        }
        let pileTop = 20.2 - 5 * m
        if m > 0.03 {
            var pile = Path()
            pile.move(to: CGPoint(x: 12 - 4.3 * m, y: 20.2))
            pile.addQuadCurve(to: CGPoint(x: 12 + 4.3 * m, y: 20.2), control: CGPoint(x: 12, y: 20.2 - 10 * m))
            pile.closeSubpath()
            gc.fill(pile, with: .color(c))
        }
        if moving, left > 0.01 {
            var stream = Path()
            stream.move(to: CGPoint(x: 12, y: 12.2))
            stream.addLine(to: CGPoint(x: 12, y: pileTop))
            let phase = CGFloat((t * 9).truncatingRemainder(dividingBy: 2.6))
            gc.stroke(stream, with: .color(c),
                      style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [0.9, 1.7], dashPhase: -phase))
        }
    }

    // A flask that fills as time passes, with bubbles rising through the brew.
    private static func brew(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var inside = Path()
        inside.move(to: CGPoint(x: 10.3, y: 3))
        inside.addLine(to: CGPoint(x: 10.3, y: 9))
        inside.addLine(to: CGPoint(x: 5.2, y: 19))
        inside.addQuadCurve(to: CGPoint(x: 7, y: 21), control: CGPoint(x: 4.6, y: 21))
        inside.addLine(to: CGPoint(x: 17, y: 21))
        inside.addQuadCurve(to: CGPoint(x: 18.8, y: 19), control: CGPoint(x: 19.4, y: 21))
        inside.addLine(to: CGPoint(x: 13.7, y: 9))
        inside.addLine(to: CGPoint(x: 13.7, y: 3))

        let level = 21 - (2.5 + (1 - left) * 13.5)
        gc.drawLayer { layer in
            var shape = inside
            shape.closeSubpath()
            layer.clip(to: shape)
            layer.fill(Path(CGRect(x: 0, y: level, width: 24, height: 24)), with: .color(c.opacity(0.35)))
            var surface = Path()
            surface.move(to: CGPoint(x: 0, y: level)); surface.addLine(to: CGPoint(x: 24, y: level))
            layer.stroke(surface, with: .color(c.opacity(0.8)), lineWidth: 1)
            for i in 0..<3 {
                let fi = Double(i)
                let phase = moving ? (t * (0.45 + 0.12 * fi) + fi / 3).truncatingRemainder(dividingBy: 1) : 0.25 + fi * 0.25
                let y = 20 - phase * (20 - level)
                guard y > level + 0.8 else { continue }
                let x = 12 + sin(t * 1.7 + fi * 2.1) * (moving ? 1.6 : 0) + (fi - 1) * 1.8
                let r = 0.7 + 0.45 * phase
                layer.stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(c), lineWidth: 0.9)
            }
        }

        var rim = Path()
        rim.move(to: CGPoint(x: 9.2, y: 3)); rim.addLine(to: CGPoint(x: 14.8, y: 3))
        gc.stroke(rim, with: .color(c), style: line(1.6))
        gc.stroke(inside, with: .color(c), style: line(1.5))
    }

    // A stick figure jogging above a track that fills as time passes.
    private static func runner(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        var track = Path()
        track.move(to: CGPoint(x: 3, y: 22.3)); track.addLine(to: CGPoint(x: 21, y: 22.3))
        gc.stroke(track, with: .color(c.opacity(0.3)), style: line(1.6))
        if left < 0.995 {
            var done = Path()
            done.move(to: CGPoint(x: 3, y: 22.3)); done.addLine(to: CGPoint(x: 3 + 18 * (1 - left), y: 22.3))
            gc.stroke(done, with: .color(c), style: line(1.6))
        }

        let phi = moving ? t * 9 : 0.7
        let bob = moving ? -abs(sin(phi)) * 0.6 : 0
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y + bob) }

        let head = pt(13.4, 3.9)
        gc.fill(Path(ellipseIn: CGRect(x: head.x - 1.9, y: head.y - 1.9, width: 3.8, height: 3.8)), with: .color(c))

        let neck = pt(12.8, 6.7), hip = pt(11.3, 12.4)
        var body = Path()
        body.move(to: neck); body.addLine(to: hip)

        for side in [0.0, Double.pi] {
            let a = sin(phi + side)
            // Leg: thigh swings, shin folds back on the recovery stroke.
            let thigh = a * 0.75
            let knee = CGPoint(x: hip.x + sin(thigh) * 4.1, y: hip.y + cos(thigh) * 4.1)
            let shin = thigh - 0.25 - 0.95 * max(0, -cos(phi + side))
            let foot = CGPoint(x: knee.x + sin(shin) * 4.1, y: knee.y + cos(shin) * 4.1)
            body.move(to: hip); body.addLine(to: knee); body.addLine(to: foot)
            // Arm: swings opposite its leg, elbow bent forward.
            let shoulder = pt(12.5, 8.1)
            let upper = -a * 0.9
            let elbow = CGPoint(x: shoulder.x + sin(upper) * 2.9, y: shoulder.y + cos(upper) * 2.9)
            let fore = upper + 1.5
            let hand = CGPoint(x: elbow.x + sin(fore) * 2.5, y: elbow.y + cos(fore) * 2.5)
            body.move(to: shoulder); body.addLine(to: elbow); body.addLine(to: hand)
        }
        gc.stroke(body, with: .color(c), style: line(1.6))
    }

    // A sapling that grows into a full tree over the course of the timer.
    private static func tree(_ gc: inout GraphicsContext, _ left: Double, _ t: Double, _ moving: Bool, _ c: Color) {
        let g = 0.15 + 0.85 * (1 - left)
        let ground = 21.3
        var soil = Path()
        soil.move(to: CGPoint(x: 5, y: ground)); soil.addLine(to: CGPoint(x: 19, y: ground))
        gc.stroke(soil, with: .color(c), style: line(1.6))

        let trunkHeight = 3 + 7 * g
        let top = ground - trunkHeight
        var trunk = Path()
        trunk.move(to: CGPoint(x: 12, y: ground)); trunk.addLine(to: CGPoint(x: 12, y: top))
        if g > 0.45 {
            trunk.move(to: CGPoint(x: 12, y: ground - trunkHeight * 0.5))
            trunk.addLine(to: CGPoint(x: 12 + 2.4 * g, y: ground - trunkHeight * 0.75))
        }
        gc.stroke(trunk, with: .color(c), style: line(1.7))

        let r = 1.6 + 5.4 * g
        let sway = moving ? sin(t * 1.3) * 0.35 * g : 0
        let canopy = Path(ellipseIn: CGRect(x: 12 + sway - r, y: top - r * 1.45, width: r * 2, height: r * 2))
        gc.fill(canopy, with: .color(c.opacity(0.28)))
        gc.stroke(canopy, with: .color(c), style: line(1.5))
    }
}
