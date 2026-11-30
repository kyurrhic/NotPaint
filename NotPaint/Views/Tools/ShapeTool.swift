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
        if let shape = currentShape(document: document) {
            document.canvas.pushUndoSnapshot()
            document.canvas.draw(shape)
            document.markCanvasDirty()
        }
        start = nil
        current = nil
    }

    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument) {
        guard let shape = currentShape(document: document) else { return }
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        shape.draw(in: ctx)
        ctx.restoreGState()
    }

    /// The shape being dragged out, or nil when no drag is in progress.
    private func currentShape(document: PaintDocument) -> ShapeSpec? {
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
