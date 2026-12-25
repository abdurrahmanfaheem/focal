import AppKit
import SwiftUI

/// A small inline colour picker: hue around the wheel, saturation outward, a brightness slider and
/// a hex field. It lives inside the popup because the system colour panel is a separate window, and
/// clicking in that would close the popup.
struct ColourWheel: View {
    @Binding var hex: String

    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double
    @State private var text: String

    private static let size: CGFloat = 104
    private static let hues = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 1, brightness: 1)
    }

    /// The rainbow ring used for the wheel and for the "any colour" swatch.
    static let rainbow = AngularGradient(colors: hues, center: .center)

    init(hex: Binding<String>) {
        _hex = hex
        let c = NSColor(hex: hex.wrappedValue) ?? .systemTeal
        let (h, s, b) = Self.components(c)
        _hue = State(initialValue: h)
        _saturation = State(initialValue: s)
        _brightness = State(initialValue: b)
        _text = State(initialValue: hex.wrappedValue)
    }

    var body: some View {
        HStack(spacing: 16) {
            wheel
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: $brightness, in: 0...1).controlSize(.small)
                    Image(systemName: "sun.max").foregroundStyle(.secondary)
                }
                .help("Brightness")
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: NSColor(hex: hex) ?? .clear))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.15)))
                        .frame(width: 28, height: 22)
                    TextField("#RRGGBB", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                        .frame(width: 88)
                }
            }
        }
        .onChange(of: brightness) { _, _ in commit() }
        .onChange(of: text) { _, new in applyTyped(new) }
    }

    private var wheel: some View {
        let radius = Self.size / 2
        let angle = hue * 2 * .pi
        return Circle()
            .fill(Self.rainbow)
            .overlay(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center,
                                                  startRadius: 0, endRadius: radius)))
            .overlay(Circle().fill(.black.opacity(1 - brightness)))
            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
            .overlay(
                Circle()
                    .strokeBorder(.white, lineWidth: 2.5)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .frame(width: 14, height: 14)
                    .offset(x: cos(angle) * saturation * radius, y: sin(angle) * saturation * radius)
            )
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    let dx = value.location.x - radius, dy = value.location.y - radius
                    let turn = atan2(dy, dx) / (2 * .pi)
                    hue = turn < 0 ? turn + 1 : turn
                    saturation = min(1, hypot(dx, dy) / radius)
                    commit()
                }
            )
    }

    /// Wheel or slider moved: publish the colour and keep the hex field in step.
    private func commit() {
        let new = NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1).hexString
        guard new != hex else { return }
        hex = new
        text = new
    }

    /// Hex typed or pasted: follow it as soon as it's a complete colour.
    private func applyTyped(_ typed: String) {
        guard let c = NSColor(hex: typed), c.hexString != hex else { return }
        hex = c.hexString
        (hue, saturation, brightness) = Self.components(c)
    }

    private static func components(_ color: NSColor) -> (Double, Double, Double) {
        let c = color.usingColorSpace(.sRGB) ?? color
        return (c.hueComponent, c.saturationComponent, c.brightnessComponent)
    }
}
