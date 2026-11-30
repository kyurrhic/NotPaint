import AppKit

/// Eyedropper: sets Color 1 (left) or Color 2 (right) from the pixel under the cursor.
/// Dragging keeps sampling. Fully transparent pixels are ignored.
final class ColorPickerTool: CanvasTool {
    func pointerDown(_ event: PointerEvent, document: PaintDocument) {
        pick(event, document: document)
    }

    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {
        pick(event, document: document)
    }

    private func pick(_ event: PointerEvent, document: PaintDocument) {
        let x = Int(floor(event.point.x))
        let y = Int(floor(event.point.y))
        guard let sampled = document.canvas.colorAt(x: x, y: y) else { return }
        if event.isSecondary {
            document.secondaryColor = sampled
        } else {
            document.primaryColor = sampled
        }
    }
}
