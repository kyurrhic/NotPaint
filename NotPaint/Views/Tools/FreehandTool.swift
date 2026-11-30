import AppKit

/// Pencil / brush and eraser. Both draw the same kind of stroke; only the ink differs.
///
/// With the stabilizer off, strokes are crisp straight segments between mouse samples
/// (classic Paint). With it on (level 1–10) the pen trails the mouse with exponential
/// smoothing and the path is drawn as antialiased quadratic curves through the midpoints.
final class FreehandTool: CanvasTool {
    enum Mode {
        case pencil
        case eraser
    }

    let mode: Mode

    private var ink: BitmapCanvas.Ink = .clear
    private var lastPoint: CGPoint?
    /// Smoothed pen position (stabilizer on).
    private var smoothedPoint: CGPoint?
    /// End of the curve drawn so far (stabilizer on).
    private var previousMidPoint: CGPoint?
    /// Real mouse position, for drawing the tether to the smoothed pen.
    private var rawPoint: CGPoint?

    init(mode: Mode) {
        self.mode = mode
    }

    func pointerDown(_ event: PointerEvent, document: PaintDocument) {
        switch mode {
        case .pencil: ink = .color(document.color(forSecondary: event.isSecondary))
        case .eraser: ink = .eraser(for: document.canvasBackground)
        }
        let point = event.point
        document.canvas.pushUndoSnapshot()
        document.canvas.paintDot(at: point, ink: ink, size: document.brushSize,
                                 antialiased: document.stabilizerLevel > 0)
        lastPoint = point
        smoothedPoint = point
        previousMidPoint = point
        rawPoint = point
        document.markCanvasDirty()
    }

    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {
        let point = event.point
        let canvas = document.canvas
        let level = document.stabilizerLevel
        rawPoint = point

        if level > 0, let current = smoothedPoint, let prevMid = previousMidPoint {
            // Higher level = the pen moves a smaller fraction of the way toward the mouse.
            let weight = 1.0 - (CGFloat(level) / 11.5)
            let next = CGPoint(
                x: current.x + (point.x - current.x) * weight,
                y: current.y + (point.y - current.y) * weight
            )
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            canvas.paintQuadCurve(from: prevMid, control: current, to: mid, ink: ink,
                                  lineWidth: document.brushSize, antialiased: true)
            previousMidPoint = mid
            smoothedPoint = next
        } else {
            canvas.paintSegment(from: lastPoint ?? point, to: point, ink: ink, lineWidth: document.brushSize)
            lastPoint = point
        }
    }

    func pointerUp(_ event: PointerEvent, document: PaintDocument) {
        if document.stabilizerLevel > 0, let prevMid = previousMidPoint, let end = smoothedPoint {
            // Close the gap between the last curve and where the pen came to rest.
            document.canvas.paintSegment(from: prevMid, to: end, ink: ink,
                                         lineWidth: document.brushSize, antialiased: true)
        }
        lastPoint = nil
        smoothedPoint = nil
        previousMidPoint = nil
        rawPoint = nil
        document.notifyCanvasUpdated()
    }

    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument) {
        // Dashed tether from the smoothed pen to the real cursor while stabilizing.
        guard document.stabilizerLevel >= 2, let smoothed = smoothedPoint, let raw = rawPoint else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        ctx.move(to: CGPoint(x: smoothed.x * scale, y: smoothed.y * scale))
        ctx.addLine(to: CGPoint(x: raw.x * scale, y: raw.y * scale))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
