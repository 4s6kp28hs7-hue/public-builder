import SwiftUI
import UIKit
import SwiftMath

// MARK: - Drawing the formulas of MathText.swift (SwiftMath, MIT; font Latin Modern Math), offline and without web pages
// A formula is a picture in one color: in the text it takes the color of the words, and it is drawn once for each size.
// One that the library doesn't know stays written as it is.

enum MathDraw {
    final class Drawn {
        let image: UIImage
        let depth: CGFloat                   // from the bottom of the picture to the line of the text
        init(_ image: UIImage, _ depth: CGFloat) { self.image = image; self.depth = depth }
    }
    private final class Entry { let drawn: Drawn?; init(_ d: Drawn?) { drawn = d } }
    private static let cache: NSCache<NSString, Entry> = {
        let c = NSCache<NSString, Entry>()
        c.countLimit = 600
        return c
    }()

    static func draw(_ latex: String, size: CGFloat, display: Bool, color: UIColor = .white) -> Drawn? {
        let key = "\(display)|\(size)|\(color.hashValue)|\(latex)" as NSString
        if let e = cache.object(forKey: key) { return e.drawn }
        let d = make(MathText.tidy(latex), size, display, color)
        cache.setObject(Entry(d), forKey: key)
        return d
    }

    private static func make(_ latex: String, _ size: CGFloat, _ display: Bool, _ color: UIColor) -> Drawn? {
        guard !latex.isEmpty, latex.count < 6000 else { return nil }
        // the letters of Latin Modern are smaller than the ones of the interface
        var m = MathImage(latex: latex, fontSize: size * (display ? 1.25 : 1.13), textColor: color, labelMode: display ? .display : .text, textAlignment: .left)
        m.contentInsets = MTEdgeInsets(top: 2, left: 1, bottom: 2, right: 1)
        let r = m.asImage()
        guard r.0 == nil, let image = r.1, let l = r.2, image.size.width > 2, image.size.width < 6000, image.size.height < 4000 else { return nil }
        // the same sums of MathImage.asImage: where it puts the line of the text
        let height = max(l.ascent + l.descent, m.fontSize / 2)
        return Drawn(image, (image.size.height - 4 - height) / 2 + l.descent + 2)
    }

    // in a line of text
    static func text(_ latex: String, size: CGFloat) -> Text {
        guard let d = draw(latex, size: size, display: false) else {
            return Text(verbatim: latex).font(.system(size: size * 0.92, design: .monospaced))
        }
        return Text(Image(uiImage: d.image).renderingMode(.template)).baselineOffset(-d.depth).accessibilityLabel(Text(verbatim: latex))
    }
}

// A formula on its own line: it scrolls if it is wider than the text
struct MathBlockView: View {
    let latex: String
    var size: CGFloat = 14

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let d = MathDraw.draw(latex, size: size, display: true) {
                Image(uiImage: d.image).renderingMode(.template).foregroundStyle(VS.fg)
                    .accessibilityLabel(Text(verbatim: latex))
                    .padding(.vertical, 4).padding(.horizontal, 2)
            } else {
                Text(verbatim: latex).font(.system(size: size * 0.9, design: .monospaced)).foregroundStyle(VS.fg).padding(.vertical, 4)
            }
        }
        .copyMenu { latex }
    }
}
