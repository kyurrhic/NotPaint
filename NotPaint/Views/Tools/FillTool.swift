import AppKit

/// Fill bucket: floods the clicked area with Color 1 (left) or Color 2 (right).
final class FillTool: CanvasTool {
    func pointerDown(_ event: PointerEvent, document: PaintDocument) {
        let x = Int(floor(event.point.x))
        let y = Int(floor(event.point.y))
        if document.canvas.floodFill(atX: x, y: y, with: document.color(forSecondary: event.isSecondary)) {
            document.markCanvasDirty()
        }
    }
}
