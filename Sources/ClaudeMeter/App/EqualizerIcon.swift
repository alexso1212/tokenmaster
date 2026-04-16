import AppKit

@MainActor
final class EqualizerIcon {
    // Bar configuration
    private static let barCount = 4
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 1.5
    private static let iconHeight: CGFloat = 16
    private static let maxBarHeight: CGFloat = 12
    private static let minBarHeight: CGFloat = 3

    // Animation state
    private var phase: Int = 0

    // Preset bar height patterns for animation (4 bars x 8 frames)
    private static let animFrames: [[CGFloat]] = [
        [0.3, 0.7, 0.5, 0.9],
        [0.5, 0.9, 0.3, 0.7],
        [0.7, 0.5, 0.9, 0.3],
        [0.9, 0.3, 0.7, 0.5],
        [0.7, 0.5, 0.3, 0.9],
        [0.5, 0.9, 0.7, 0.3],
        [0.3, 0.7, 0.9, 0.5],
        [0.9, 0.5, 0.3, 0.7],
    ]

    // Static bar heights when idle
    private static let idleBars: [CGFloat] = [0.4, 0.7, 0.5, 0.6]

    func advance() {
        phase = (phase + 1) % Self.animFrames.count
    }

    func render(cost: Double, isAnimating: Bool) -> NSImage {
        let totalWidth = CGFloat(Self.barCount) * Self.barWidth + CGFloat(Self.barCount - 1) * Self.barSpacing
        let size = NSSize(width: totalWidth, height: Self.iconHeight)

        let image = NSImage(size: size, flipped: false) { _ in
            let bars = isAnimating ? Self.animFrames[self.phase] : Self.idleBars
            let colors = Self.colorsForCost(cost)

            for i in 0..<Self.barCount {
                let fraction = bars[i]
                let barHeight = Self.minBarHeight + fraction * (Self.maxBarHeight - Self.minBarHeight)
                let x = CGFloat(i) * (Self.barWidth + Self.barSpacing)
                let y = (Self.iconHeight - barHeight) / 2

                let barRect = NSRect(x: x, y: y, width: Self.barWidth, height: barHeight)
                let path = NSBezierPath(roundedRect: barRect, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2)

                colors[i].setFill()
                path.fill()
            }
            return true
        }

        image.isTemplate = false
        return image
    }

    /// Color scheme based on cost - more spending = more colorful/vibrant
    private static func colorsForCost(_ cost: Double) -> [NSColor] {
        if cost < 1.0 {
            // Minimal spend: muted single green
            let green = NSColor(red: 0.204, green: 0.78, blue: 0.349, alpha: 1)
            return [
                green.withAlphaComponent(0.5),
                green.withAlphaComponent(0.7),
                green.withAlphaComponent(0.6),
                green.withAlphaComponent(0.8),
            ]
        } else if cost < 5.0 {
            // Low spend: green palette
            return [
                NSColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 0.7),
                NSColor(red: 0.1, green: 0.8, blue: 0.4, alpha: 0.85),
                NSColor(red: 0.2, green: 0.7, blue: 0.5, alpha: 0.75),
                NSColor(red: 0.0, green: 0.85, blue: 0.35, alpha: 0.9),
            ]
        } else if cost < 20.0 {
            // Medium: green to yellow gradient
            return [
                NSColor(red: 0.2, green: 0.8, blue: 0.3, alpha: 0.8),
                NSColor(red: 0.7, green: 0.85, blue: 0.1, alpha: 0.9),
                NSColor(red: 0.95, green: 0.8, blue: 0.0, alpha: 0.85),
                NSColor(red: 1.0, green: 0.65, blue: 0.0, alpha: 0.9),
            ]
        } else if cost < 50.0 {
            // High: yellow to orange to red
            return [
                NSColor(red: 1.0, green: 0.8, blue: 0.0, alpha: 0.85),
                NSColor(red: 1.0, green: 0.55, blue: 0.0, alpha: 0.9),
                NSColor(red: 1.0, green: 0.3, blue: 0.1, alpha: 0.9),
                NSColor(red: 0.95, green: 0.2, blue: 0.2, alpha: 0.95),
            ]
        } else if cost < 100.0 {
            // Very high: warm rainbow spectrum
            return [
                NSColor(red: 1.0, green: 0.4, blue: 0.0, alpha: 0.9),
                NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.95),
                NSColor(red: 0.9, green: 0.1, blue: 0.5, alpha: 0.9),
                NSColor(red: 0.7, green: 0.2, blue: 0.9, alpha: 0.95),
            ]
        } else {
            // $100+ insane: full rainbow, vivid
            return [
                NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0),  // red
                NSColor(red: 1.0, green: 0.6, blue: 0.0, alpha: 1.0),  // orange
                NSColor(red: 0.6, green: 0.2, blue: 1.0, alpha: 1.0),  // purple
                NSColor(red: 0.0, green: 0.8, blue: 1.0, alpha: 1.0),  // cyan
            ]
        }
    }
}
