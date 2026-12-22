import AppKit

/// Pencil / brush and eraser. Both draw the same kind of stroke; only the ink differs.
///
/// With the stabilizer off, strokes are crisp straight segments between mouse samples
/// (classic Paint). With it on (level 1–10) the pen trails the mouse with time-normalized
/// exponential smoothing and the path is drawn as antialiased quadratic curves through the midpoints.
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
    private var lastTimestamp: TimeInterval?
    private var pendingDirtyRect: CGRect?
    private var lastTetherRect: CGRect?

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
        lastTimestamp = event.timestamp > 0 ? event.timestamp : nil
        pendingDirtyRect = nil
        lastTetherRect = nil
        recordDirty(points: [point], brushSize: document.brushSize)
        document.markCanvasDirty()
    }

    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {
        let point = event.point
        let canvas = document.canvas
        let level = document.stabilizerLevel
        rawPoint = point

        if level > 0, let current = smoothedPoint, let prevMid = previousMidPoint {
            let dt: Double
            if event.timestamp > 0, let prevTime = lastTimestamp {
                dt = min(max(event.timestamp - prevTime, 1.0 / 1000.0), 0.1)
            } else {
                dt = 1.0 / 60.0
            }
            if event.timestamp > 0 {
                lastTimestamp = event.timestamp
            }

            // Normalize exponential smoothing against a 60 Hz baseline so high-polling mice
            // (e.g. 1000 Hz) feel identical to 60–120 Hz trackpads.
            let baseWeight60Hz = 1.0 - (Double(level) / 11.5)
            let weight = CGFloat(1.0 - pow(1.0 - baseWeight60Hz, dt * 60.0))

            let next = CGPoint(
                x: current.x + (point.x - current.x) * weight,
                y: current.y + (point.y - current.y) * weight
            )
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            canvas.paintQuadCurve(from: prevMid, control: current, to: mid, ink: ink,
                                  lineWidth: document.brushSize, antialiased: true)
            recordDirty(points: [prevMid, current, mid], brushSize: document.brushSize)
            if level >= 2 {
                updateTetherDirtyRect(from: next, to: point)
            }
            previousMidPoint = mid
            smoothedPoint = next
        } else {
            let from = lastPoint ?? point
            canvas.paintSegment(from: from, to: point, ink: ink, lineWidth: document.brushSize)
            recordDirty(points: [from, point], brushSize: document.brushSize)
            lastPoint = point
        }
    }

    func pointerUp(_ event: PointerEvent, document: PaintDocument) {
        if document.stabilizerLevel > 0, let prevMid = previousMidPoint, let end = smoothedPoint {
            // Close the gap between the last curve and where the pen came to rest.
            document.canvas.paintSegment(from: prevMid, to: end, ink: ink,
                                         lineWidth: document.brushSize, antialiased: true)
        } else if let last = lastPoint, last != event.point {
            document.canvas.paintSegment(from: last, to: event.point, ink: ink, lineWidth: document.brushSize)
        }
        resetState()
        document.canvas.commitUndoSnapshot()
        document.notifyCanvasUpdated()
    }

    func cancel(document: PaintDocument) {
        resetState()
    }

    func consumeDirtyCanvasRect() -> CGRect? {
        defer { pendingDirtyRect = nil }
        return pendingDirtyRect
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

    private func resetState() {
        lastPoint = nil
        smoothedPoint = nil
        previousMidPoint = nil
        rawPoint = nil
        lastTimestamp = nil
        pendingDirtyRect = nil
        lastTetherRect = nil
    }

    private func recordDirty(points: [CGPoint], brushSize: CGFloat) {
        guard let first = points.first else { return }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let pad = ceil(max(brushSize, 1) * 0.5) + 4
        let rect = CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
        pendingDirtyRect = pendingDirtyRect?.union(rect) ?? rect
    }

    private func updateTetherDirtyRect(from smoothed: CGPoint, to raw: CGPoint) {
        let newRect = CGRect(
            x: min(smoothed.x, raw.x) - 4,
            y: min(smoothed.y, raw.y) - 4,
            width: abs(raw.x - smoothed.x) + 8,
            height: abs(raw.y - smoothed.y) + 8
        )
        if let old = lastTetherRect {
            pendingDirtyRect = pendingDirtyRect?.union(old) ?? old
        }
        pendingDirtyRect = pendingDirtyRect?.union(newRect) ?? newRect
        lastTetherRect = newRect
    }
}
