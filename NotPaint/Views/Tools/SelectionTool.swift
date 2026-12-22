import AppKit

/// Rectangular selection: drag on empty canvas to select, drag inside the selection to move it.
/// Moving "lifts" the pixels into a floating selection; they are stamped back on commit.
final class SelectionTool: CanvasTool {
    private var dragStartCell: (x: Int, y: Int)?
    private var dragStartRaw: CGPoint?
    private var hasDragged = false
    private var isMoving = false
    /// Where inside the selection the mouse grabbed it.
    private var grabOffset: CGPoint = .zero

    func pointerDown(_ event: PointerEvent, document: PaintDocument) {
        let point = event.point
        if let existing = document.selectionRect, existing.contains(point) {
            isMoving = true
            grabOffset = CGPoint(x: point.x - existing.origin.x, y: point.y - existing.origin.y)
        } else {
            document.commitSelectionIfNeeded()
            isMoving = false
            hasDragged = false
            dragStartRaw = point
            let startX = min(max(Int(floor(point.x)), 0), max(document.canvasWidth - 1, 0))
            let startY = min(max(Int(floor(point.y)), 0), max(document.canvasHeight - 1, 0))
            dragStartCell = (startX, startY)
            document.selectionRect = CGRect(x: startX, y: startY, width: 0, height: 0)
        }
    }

    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {
        let point = event.point
        if isMoving {
            document.liftSelectionIfNeeded()
            if var rect = document.selectionRect {
                rect.origin = CGPoint(x: round(point.x - grabOffset.x), y: round(point.y - grabOffset.y))
                document.selectionRect = rect
            }
        } else if let start = dragStartCell {
            if let raw = dragStartRaw, raw != point {
                hasDragged = true
            }
            let maxX = max(document.canvasWidth - 1, 0)
            let maxY = max(document.canvasHeight - 1, 0)
            let endX = min(max(Int(floor(point.x)), 0), maxX)
            let endY = min(max(Int(floor(point.y)), 0), maxY)
            // Inclusive pixel bounds so dragging to the rightmost column or bottommost row
            // selects through the edge pixel without having to overshoot off-canvas.
            let x0 = min(start.x, endX)
            let y0 = min(start.y, endY)
            let x1 = max(start.x, endX) + 1
            let y1 = max(start.y, endY) + 1
            document.selectionRect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    func pointerUp(_ event: PointerEvent, document: PaintDocument) {
        if isMoving {
            isMoving = false
        } else {
            dragStartCell = nil
            dragStartRaw = nil
            // A click without a drag clears the selection.
            if !hasDragged {
                document.selectionRect = nil
            } else if let rect = document.selectionRect, rect.width < 1 || rect.height < 1 {
                document.selectionRect = nil
            }
            hasDragged = false
        }
    }

    func cancel(document: PaintDocument) {
        dragStartCell = nil
        dragStartRaw = nil
        hasDragged = false
        isMoving = false
    }
}
