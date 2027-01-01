import SwiftUI

/// Pontil's mark, drawn live in the Space's color: molten glass on the end of its rod. The rod is called a pontil.
/// The shapes are the same as in the app's icon.
struct Mark: View {
    let tint: Color

    /// The icon is drawn on 1024 points. This is the part of it that holds the mark, with room for the glow.
    private static let area = CGRect(x: -78, y: 98, width: 1_000, height: 1_000)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / Self.area.width
            context.translateBy(x: (size.width - Self.area.width * scale) / 2, y: (size.height - Self.area.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -Self.area.minX, y: -Self.area.minY)

            // Light falls across the metal, and the end in the glass still glows.
            context.fill(Self.rod, with: .linearGradient(Self.metal, startPoint: CGPoint(x: 563.5, y: 391.5), endPoint: CGPoint(x: 628.5, y: 456.5)))
            context.fill(
                Self.rod, with: .linearGradient(Gradient(colors: [tint.opacity(0.9), tint.opacity(0)]), startPoint: CGPoint(x: 383.9, y: 636.1), endPoint: CGPoint(x: 143.5, y: 876.5)))

            var glow = context
            // Filters don't follow the scale.
            glow.addFilter(.shadow(color: tint.opacity(0.45), radius: 42 * scale, y: 30 * scale))
            glow.fill(
                Self.glass,
                with: .radialGradient(
                    Gradient(stops: [.init(color: .white.opacity(0.96), location: 0), .init(color: tint.mix(with: .white, by: 0.3), location: 0.34), .init(color: tint, location: 0.78)]),
                    center: CGPoint(x: 520, y: 320), startRadius: 0, endRadius: 440))
            context.stroke(
                Self.glass, with: .linearGradient(Gradient(colors: [.white.opacity(0.85), .white.opacity(0.08)]), startPoint: CGPoint(x: 346, y: 174), endPoint: CGPoint(x: 846, y: 674)),
                lineWidth: 8)
            context.fill(
                Self.shine, with: .linearGradient(Gradient(colors: [.white.opacity(0.9), .white.opacity(0)]), startPoint: CGPoint(x: 434, y: 214), endPoint: CGPoint(x: 590, y: 420)))
        }
        .accessibilityHidden(true)
    }

    private static let metal = Gradient(stops: [
        .init(color: shade(0x23272F), location: 0), .init(color: shade(0x59616D), location: 0.07), .init(color: shade(0xAEB7C3), location: 0.2), .init(color: shade(0xFFFFFF), location: 0.3),
        .init(color: shade(0xF2F5F9), location: 0.38), .init(color: shade(0xA2ACB9), location: 0.5), .init(color: shade(0x5D6673), location: 0.66), .init(color: shade(0x2C313A), location: 0.84),
        .init(color: shade(0x4B535F), location: 0.94), .init(color: shade(0x8B95A3), location: 1),
    ])

    private static func shade(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private static let glass = Path { path in
        path.move(to: CGPoint(x: 617.8, y: 673))
        path.addCurve(to: CGPoint(x: 318.1, y: 785.3), control1: CGPoint(x: 500.2, y: 683.3), control2: CGPoint(x: 391.6, y: 717.4))
        path.addCurve(to: CGPoint(x: 258, y: 762), control1: CGPoint(x: 304, y: 796.6), control2: CGPoint(x: 284.9, y: 788.9))
        path.addCurve(to: CGPoint(x: 234.7, y: 701.9), control1: CGPoint(x: 231.1, y: 735.1), control2: CGPoint(x: 223.4, y: 716))
        path.addCurve(to: CGPoint(x: 347, y: 402.2), control1: CGPoint(x: 302.6, y: 628.4), control2: CGPoint(x: 336.7, y: 519.8))
        path.addArc(center: CGPoint(x: 596, y: 424), radius: 250, startAngle: .degrees(-175), endAngle: .degrees(85), clockwise: false)
        path.closeSubpath()
    }

    private static let rod = Path { path in
        path.move(to: CGPoint(x: 345.7, y: 739.4))
        path.addLine(to: CGPoint(x: 77, y: 1_008.1))
        path.addQuadCurve(to: CGPoint(x: 48.7, y: 1_008.1), control: CGPoint(x: 62.8, y: 1_022.2))
        path.addLine(to: CGPoint(x: 11.9, y: 971.3))
        path.addQuadCurve(to: CGPoint(x: 11.9, y: 943), control: CGPoint(x: -2.2, y: 957.2))
        path.addLine(to: CGPoint(x: 280.6, y: 674.3))
        path.closeSubpath()
    }

    private static let shine = Path { path in
        path.move(to: CGPoint(x: 408, y: 372))
        path.addCurve(to: CGPoint(x: 604, y: 214), control1: CGPoint(x: 426, y: 276), control2: CGPoint(x: 508, y: 212))
        path.addCurve(to: CGPoint(x: 632, y: 254), control1: CGPoint(x: 662, y: 216), control2: CGPoint(x: 676, y: 244))
        path.addCurve(to: CGPoint(x: 446, y: 392), control1: CGPoint(x: 540, y: 274), control2: CGPoint(x: 478, y: 318))
        path.addCurve(to: CGPoint(x: 408, y: 372), control1: CGPoint(x: 428, y: 432), control2: CGPoint(x: 402, y: 420))
        path.closeSubpath()
    }
}
