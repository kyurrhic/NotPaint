import AppKit

/// Line, rectangle and ellipse: drag to size, preview live, draw on release.
/// Hold Shift to snap lines to 45° and to make squares / circles.
final class ShapeTool: CanvasTool {
    enum Kind {
        case line
        case rectangle
        case ellipse
    }

    let kind: Kind

    private var start: CGPoint?
    private var current: CGPoint?
    private var isShiftPressed = false
    private var isSecondary = false

    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    init(kind: Kind) {
        self.kind = kind
    }

    func pointerDown(_ event: PointerEvent, document: PaintDocument) {
        start = event.point
        current = event.point
        isShiftPressed = event.isShiftPressed
        isSecondary = event.isSecondary
    }

    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {
        current = event.point
        isShiftPressed = event.isShiftPressed
    }

    func pointerUp(_ event: PointerEvent, document: PaintDocument) {
        current = event.point
        isShiftPressed = event.isShiftPressed
        if let shape = currentShape(document: document), shape.isDrawable {
            document.canvas.pushUndoSnapshot()
            document.canvas.draw(shape)
            document.canvas.commitUndoSnapshot()
            document.markCanvasDirty()
        }
        start = nil
        current = nil
    }

    func flagsChanged(isShiftPressed: Bool, document: PaintDocument) {
        self.isShiftPressed = isShiftPressed
    }

    func cancel(document: PaintDocument) {
        start = nil
        current = nil
    }

    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument) {
        guard let shape = currentShape(document: document), shape.isDrawable else { return }

        let canvasRect = CGRect(x: 0, y: 0, width: document.canvasWidth, height: document.canvasHeight)
        let bounds = shape.pixelBounds.intersection(canvasRect).integral
        guard !bounds.isNull, !bounds.isEmpty else { return }

        let bw = Int(bounds.width)
        let bh = Int(bounds.height)

        // Rasterize at 1× canvas pixel resolution using the exact same CGContext configuration as
        // BitmapCanvas so the live preview matches the committed pixels identically at any zoom.
        if bw > 0, bh > 0, bw * bh <= 4096 * 4096,
           let previewImage = Self.rasterizePreview(shape, in: bounds) {
            let dstRect = CGRect(
                x: bounds.origin.x * scale,
                y: bounds.origin.y * scale,
                width: bounds.width * scale,
                height: bounds.height * scale
            )
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: dstRect.origin.x, y: dstRect.origin.y + dstRect.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(previewImage, in: CGRect(origin: .zero, size: dstRect.size))
            ctx.restoreGState()
        } else {
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            shape.draw(in: ctx)
            ctx.restoreGState()
        }
    }

    /// The shape being dragged out, or nil when no drag is in progress.
    func currentShape(document: PaintDocument) -> ShapeSpec? {
        guard let start, let current else { return nil }
        let end = Self.constrain(kind, from: start, to: current, shift: isShiftPressed)
        let geometry: ShapeSpec.Geometry
        switch kind {
        case .line: geometry = .line(from: start, to: end)
        case .rectangle: geometry = .rectangle(Self.rect(start, end))
        case .ellipse: geometry = .ellipse(Self.rect(start, end))
        }
        return ShapeSpec(
            geometry: geometry,
            strokeColor: document.color(forSecondary: isSecondary),
            fillColor: document.color(forSecondary: !isSecondary),
            lineWidth: document.brushSize,
            fillMode: kind == .line ? .outline : document.shapeFillMode
        )
    }

    private static func rasterizePreview(_ shape: ShapeSpec, in bounds: CGRect) -> CGImage? {
        let bw = Int(bounds.width)
        let bh = Int(bounds.height)
        guard let ctx = CGContext(
            data: nil,
            width: bw,
            height: bh,
            bitsPerComponent: 8,
            bytesPerRow: bw * 4,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(bh))
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        shape.draw(in: ctx)
        return ctx.makeImage()
    }

    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// Shift: lines snap to multiples of 45°, rectangles/ellipses become squares/circles.
    static func constrain(_ kind: Kind, from start: CGPoint, to end: CGPoint, shift: Bool) -> CGPoint {
        guard shift else { return end }
        let dx = end.x - start.x
        let dy = end.y - start.y
        if kind == .line {
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: start.x + (dx >= 0 ? side : -side), y: start.y + (dy >= 0 ? side : -side))
    }
}
