import AppKit
import CoreGraphics

/// A line, rectangle or ellipse with its colors and stroke settings.
///
/// The same `draw(in:)` is used for the live preview while dragging and for the final pixels
/// written to the bitmap, so the two can never disagree.
struct ShapeSpec {
    enum Geometry {
        case line(from: CGPoint, to: CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
    }

    var geometry: Geometry
    /// Color 1 for a left-drag (outline), Color 2 for a right-drag.
    var strokeColor: NSColor
    /// The other color (shape interior for the two-color fill modes).
    var fillColor: NSColor
    var lineWidth: CGFloat
    var fillMode: ShapeFillMode

    /// Whether `draw(in:)` will actually paint any pixels (filters out zero-size clicks on rectangles/ellipses).
    var isDrawable: Bool {
        switch geometry {
        case .line:
            return true
        case let .rectangle(rect), let .ellipse(rect):
            let r = rect.standardized
            return r.width >= 0.5 || r.height >= 0.5
        }
    }

    /// Bounding rectangle in canvas pixels covering the drawn shape (including stroke width).
    var pixelBounds: CGRect {
        let pad = ceil(max(lineWidth, 1) * 0.5) + 2
        switch geometry {
        case let .line(from, to):
            let r = CGRect(
                x: min(from.x, to.x),
                y: min(from.y, to.y),
                width: abs(to.x - from.x),
                height: abs(to.y - from.y)
            )
            return r.insetBy(dx: -pad, dy: -pad).integral
        case let .rectangle(rect), let .ellipse(rect):
            return rect.standardized.insetBy(dx: -pad, dy: -pad).integral
        }
    }

    /// Draws with antialiasing off in the context's current coordinate space
    /// (canvas pixels, top-left origin).
    func draw(in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setShouldAntialias(false)
        ctx.setAllowsAntialiasing(false)
        ctx.setLineWidth(max(lineWidth, 1))
        ctx.setLineCap(.round)

        let stroke = Self.srgb(strokeColor)
        let fill = Self.srgb(fillColor)

        switch geometry {
        case let .line(from, to):
            ctx.setStrokeColor(stroke)
            ctx.move(to: from)
            ctx.addLine(to: to)
            ctx.strokePath()

        case let .rectangle(rect):
            let r = rect.standardized
            guard r.width >= 0.5 || r.height >= 0.5 else { return }
            ctx.setLineJoin(.miter)
            paint(fillMode, stroke: stroke, fill: fill, in: ctx,
                  fillShape: { ctx.fill(r) }, strokeShape: { ctx.stroke(r) })

        case let .ellipse(rect):
            let r = rect.standardized
            guard r.width >= 0.5 || r.height >= 0.5 else { return }
            paint(fillMode, stroke: stroke, fill: fill, in: ctx,
                  fillShape: { ctx.fillEllipse(in: r) }, strokeShape: { ctx.strokeEllipse(in: r) })
        }
    }

    private func paint(
        _ mode: ShapeFillMode,
        stroke: CGColor,
        fill: CGColor,
        in ctx: CGContext,
        fillShape: () -> Void,
        strokeShape: () -> Void
    ) {
        switch mode {
        case .outline:
            ctx.setStrokeColor(stroke)
            strokeShape()
        case .fillAndOutline:
            ctx.setFillColor(fill)
            fillShape()
            ctx.setStrokeColor(stroke)
            strokeShape()
        case .invertedFillAndOutline:
            ctx.setFillColor(stroke)
            fillShape()
            ctx.setStrokeColor(fill)
            strokeShape()
        case .solidFill:
            ctx.setFillColor(stroke)
            fillShape()
        }
    }

    private static func srgb(_ color: NSColor) -> CGColor {
        (color.usingColorSpace(.sRGB) ?? .black).cgColor
    }
}
