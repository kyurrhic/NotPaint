import AppKit

/// Rectangular selection: drag on empty canvas to select, drag inside the selection to move it.
/// Moving "lifts" the pixels into a floating selection; they are stamped back on commit.
final class SelectionTool: CanvasTool {
    private var dragStart: CGPoint?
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
            let snapped = CGPoint(x: floor(point.x), y: floor(point.y))
            dragStart = snapped
            document.selectionRect = CGRect(origin: snapped, size: .zero)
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
        } else if let start = dragStart {
            let x = min(max(floor(point.x), 0), CGFloat(document.canvasWidth))
            let y = min(max(floor(point.y), 0), CGFloat(document.canvasHeight))
            document.selectionRect = ShapeTool.rect(start, CGPoint(x: x, y: y))
        }
    }

    func pointerUp(_ event: PointerEvent, document: PaintDocument) {
        if isMoving {
            isMoving = false
        } else {
            dragStart = nil
            // A click without a drag clears the selection.
            if let rect = document.selectionRect, rect.width < 1 || rect.height < 1 {
                document.selectionRect = nil
            }
        }
    }

    func cancel() {
        dragStart = nil
        isMoving = false
    }
}
