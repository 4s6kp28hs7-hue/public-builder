import SwiftUI

// MARK: - The logo of the app without its icon: the ">" of two strokes, in one color
// The same measures as the icon (icon/AppIcon.icon), on a square of 100: strokes 20 wide with round ends.

struct AppLogo: View {
    var size: CGFloat                    // the height
    var color: Color
    var second: Double = 0.55            // the short stroke is lighter, like in the icon

    var body: some View {
        ZStack {
            AppLogoStroke(from: CGPoint(x: 36.7, y: 26.3), to: CGPoint(x: 65.3, y: 47.1)).fill(color)
            AppLogoStroke(from: CGPoint(x: 49.5, y: 64.5), to: CGPoint(x: 36.7, y: 73.7)).fill(color.opacity(second))
        }
        .frame(width: size * AppLogoStroke.box.width / AppLogoStroke.box.height, height: size)
        .accessibilityHidden(true)
    }
}

private struct AppLogoStroke: Shape {
    let from: CGPoint
    let to: CGPoint

    // what the two strokes take of the square of 100
    static let box = CGRect(x: 26.7, y: 16.3, width: 48.6, height: 67.4)

    func path(in rect: CGRect) -> Path {
        let s = rect.height / Self.box.height
        func at(_ p: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + (p.x - Self.box.minX) * s, y: rect.minY + (p.y - Self.box.minY) * s)
        }
        var line = Path()
        line.move(to: at(from))
        line.addLine(to: at(to))
        return line.strokedPath(StrokeStyle(lineWidth: 20 * s, lineCap: .round))
    }
}
