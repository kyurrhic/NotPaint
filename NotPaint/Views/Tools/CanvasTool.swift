import AppKit

/// A mouse event translated into canvas pixel coordinates.
struct PointerEvent {
    /// Position in canvas pixels (fractional, top-left origin). May lie outside the canvas.
    let point: CGPoint
    /// Right mouse button: tools use Color 2 instead of Color 1.
    let isSecondary: Bool
    let isShiftPressed: Bool
    /// Event timestamp in seconds (used to normalize time-based smoothing across polling rates).
    let timestamp: TimeInterval

    init(point: CGPoint, isSecondary: Bool, isShiftPressed: Bool, timestamp: TimeInterval = 0) {
        self.point = point
        self.isSecondary = isSecondary
        self.isShiftPressed = isShiftPressed
        self.timestamp = timestamp
    }
}

/// One canvas tool's mouse behavior. `CanvasNSView` routes a whole press-drag-release
/// gesture to the tool that was selected when the button went down.
@MainActor
protocol CanvasTool: AnyObject {
    func pointerDown(_ event: PointerEvent, document: PaintDocument)
    func pointerDragged(_ event: PointerEvent, document: PaintDocument)
    func pointerUp(_ event: PointerEvent, document: PaintDocument)
    func flagsChanged(isShiftPressed: Bool, document: PaintDocument)
    func cancel(document: PaintDocument)

    /// Returns the canvas-pixel rect dirtied since the last call, or `nil` to redraw the whole view.
    func consumeDirtyCanvasRect() -> CGRect?

    /// Draws transient feedback (shape preview, stabilizer tether) on top of the bitmap.
    /// The context is in view points; multiply canvas coordinates by `scale`.
    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument)
}

extension CanvasTool {
    func pointerDragged(_ event: PointerEvent, document: PaintDocument) {}
    func pointerUp(_ event: PointerEvent, document: PaintDocument) {}
    func flagsChanged(isShiftPressed: Bool, document: PaintDocument) {}
    func cancel(document: PaintDocument) {}
    func consumeDirtyCanvasRect() -> CGRect? { nil }
    func drawOverlay(in ctx: CGContext, scale: CGFloat, document: PaintDocument) {}
}

extension PaintDocument {
    /// Color 1 for the left button, Color 2 for the right.
    func color(forSecondary isSecondary: Bool) -> NSColor {
        isSecondary ? secondaryColor : primaryColor
    }
}
