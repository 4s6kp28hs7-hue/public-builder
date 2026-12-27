import SwiftUI

// MARK: - Il marchio
// Due tracce a valle, come due giri a confronto: una fluo davanti, una grigia dietro. Nel nome fanno da "v".
// Il colore fluo resta qui: dentro l'app verde e giallo significano settori, gomme e bandiere.

struct BrandMark: View {
    var height: CGFloat = 10

    var body: some View {
        Canvas { ctx, size in
            let line: CGFloat = max(size.height * 0.17, 1.2)
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
            ctx.stroke(Self.valley(size, line, shift: size.width * 0.20, depth: 0.74), with: .color(Theme.brandBack), style: style)
            ctx.stroke(Self.valley(size, line, shift: 0, depth: 1), with: .color(Theme.brand), style: style)
        }
        .frame(width: height * 1.5, height: height)
        .accessibilityHidden(true)
    }

    /// Una curva di velocità: scende in frenata, tocca il minimo, risale.
    private static func valley(_ s: CGSize, _ line: CGFloat, shift: CGFloat, depth: CGFloat) -> Path {
        let l: CGFloat = line / 2 + shift
        let r: CGFloat = s.width * 0.80 - line / 2 + shift
        let top: CGFloat = line / 2
        let low: CGFloat = top + (s.height - line) * depth
        let mid: CGFloat = l + (r - l) * 0.48
        var p = Path()
        p.move(to: CGPoint(x: l, y: top))
        p.addCurve(to: CGPoint(x: mid, y: low), control1: CGPoint(x: l + (mid - l) * 0.55, y: top), control2: CGPoint(x: mid - (mid - l) * 0.45, y: low))
        p.addCurve(to: CGPoint(x: r, y: top), control1: CGPoint(x: mid + (r - mid) * 0.45, y: low), control2: CGPoint(x: r - (r - mid) * 0.55, y: top))
        return p
    }
}

struct BrandName: View {
    var size: CGFloat = 12

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.06) {
            Text("Flow")
            // Il minimo della curva poggia sulla linea di base, come una lettera
            BrandMark(height: size * 0.56).alignmentGuide(.firstTextBaseline) { d in d[.bottom] }
            Text("is")
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(Theme.text)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Flowvis")
        .accessibilityIdentifier("brand")
    }
}
