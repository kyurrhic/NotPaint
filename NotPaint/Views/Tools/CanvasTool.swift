import AppKit

/// A mouse event translated into canvas pixel coordinates.
struct PointerEvent {
    /// Position in canvas pixels (fractional, top-left origin). May lie outside the canvas.
    let point: CGPoint
    /// Right mouse button: tools use Color 2 instead of Color 1.
    let isSecondary: Bool
    let isShiftPressed: Bool
}

/// One canvas tool's mouse behavior. `CanvasNSView` routes a whole press-drag-release
/// gesture to the tool that was selected when the button went down.
protocol CanvasTool: AnyObject {
    func pointerDown(_ event: PointerEvent, document: PaintDocument)
    func pointerDragged(_ event: PointerEvent, document: PaintDocument)
    func pointerUp(_ event: PointerEvent, document: PaintDocument)

    /// Draws transient feedback (shape preview, stabilizer tether) on top of the bitmap.
    /// The context is in view points; multiply canvas coordinates by `scale`.
    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument)
}

extension CanvasTool {
    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {}
    func pointerUp(_ event: PointerEvent, document: PaintDocument) {}
    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument) {}
}

extension PaintDocument {
    /// Color 1 for the left button, Color 2 for the right.
    func color(forSecondary isSecondary: Bool) -> NSColor {
        isSecondary ? secondaryColor : primaryColor
    }
}
