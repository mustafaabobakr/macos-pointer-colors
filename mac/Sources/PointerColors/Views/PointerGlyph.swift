import AppKit
import SwiftUI

/// The classic arrow pointer, in a 24×30 design space (same path as the website).
struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [CGPoint] = [
            .init(x: 3, y: 2), .init(x: 3, y: 24), .init(x: 8.6, y: 18.8), .init(x: 12.2, y: 27.2),
            .init(x: 16, y: 25.6), .init(x: 12.4, y: 17.4), .init(x: 19.8, y: 17.4),
        ]
        let scale = min(rect.width / 24, rect.height / 30)
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale) })
        path.closeSubpath()
        return path
    }
}

/// A pointer drawn in a pair's colors.
struct PointerGlyph: View {
    let pair: PointerPair
    var lineWidth: CGFloat = 1.6

    var body: some View {
        PointerShape()
            .fill(pair.fill.color)
            .overlay(PointerShape().stroke(pair.outline.color, style: .init(lineWidth: lineWidth, lineJoin: .round)))
            .aspectRatio(24.0 / 30.0, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

enum MenuBarIcon {
    private struct CacheKey: Hashable {
        let outline: RGBA
        let fill: RGBA
        let colored: Bool
        let scale: CGFloat
    }

    @MainActor private static var cache: [CacheKey: NSImage] = [:]

    /// A small pointer for the menu bar: in the pair's colors, or a template image that follows the menu bar.
    @MainActor
    static func image(for pair: PointerPair, colored: Bool) -> NSImage {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = CacheKey(outline: pair.outline, fill: pair.fill, colored: colored, scale: scale)
        if let cached = cache[key] { return cached }
        let renderer = ImageRenderer(content: iconView(for: pair, colored: colored).frame(width: 13, height: 16).padding(1))
        renderer.scale = scale
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)!
        image.isTemplate = !colored
        image.accessibilityDescription = "Pointer Colors"
        if cache.count >= 32 { cache.removeAll() }
        cache[key] = image
        return image
    }

    @ViewBuilder
    private static func iconView(for pair: PointerPair, colored: Bool) -> some View {
        if colored {
            PointerGlyph(pair: pair, lineWidth: 1.4)
        } else {
            PointerShape().fill(Color.black)
        }
    }
}
