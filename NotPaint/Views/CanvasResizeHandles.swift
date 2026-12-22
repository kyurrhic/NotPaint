import AppKit

/// A Paint-style grip just outside the canvas: on the right edge, the bottom edge, or the
/// bottom-right corner. Dragging it reports how far it moved (in container points, y down);
/// `CanvasWorkspaceView` turns that into a new canvas size.
final class CanvasResizeHandle: NSView {
    enum Edge {
        case right
        case bottom
        case corner
    }

    /// Side of the visible square, in points.
    static let gripSize: CGFloat = 7
    /// Extra clickable margin around the square, so it's easy to grab.
    static let hitSlop: CGFloat = 4
    static var frameSide: CGFloat { gripSize + hitSlop * 2 }

    let edge: Edge
    var onDrag: ((CGSize) -> Void)?
    var onEnd: ((CGSize) -> Void)?
    var onCancel: (() -> Void)?

    private var dragStart: CGPoint?
    private var didDrag = false

    var isDragging: Bool { dragStart != nil }

    init(edge: Edge) {
        self.edge = edge
        super.init(frame: NSRect(x: 0, y: 0, width: Self.frameSide, height: Self.frameSide))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @discardableResult
    func cancelDrag() -> Bool {
        guard dragStart != nil else { return false }
        dragStart = nil
        didDrag = false
        onCancel?()
        return true
    }

    private var cursor: NSCursor {
        switch edge {
        case .right: return .resizeLeftRight
        case .bottom: return .resizeUpDown
        case .corner:
            if #available(macOS 15.0, *) {
                return NSCursor.frameResize(position: .bottomRight, directions: .all)
            }
            return .crosshair
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    override func draw(_ dirtyRect: NSRect) {
        let grip = bounds.insetBy(dx: Self.hitSlop, dy: Self.hitSlop)
        NSColor.white.setFill()
        grip.fill()
        NSColor.black.withAlphaComponent(0.6).setStroke()
        let border = NSBezierPath(rect: grip.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = location(of: event)
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragStart != nil else { return }
        superview?.autoscroll(with: event)
        guard let delta = delta(for: event) else { return }
        didDrag = true
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        let wasDrag = didDrag
        let finalDelta = delta(for: event)
        dragStart = nil
        didDrag = false
        if wasDrag, let finalDelta {
            onEnd?(finalDelta)
        } else {
            onCancel?()
        }
    }

    /// Position in the superview (the scrolling container), so autoscroll doesn't skew the delta.
    private func location(of event: NSEvent) -> CGPoint {
        superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
    }

    private func delta(for event: NSEvent) -> CGSize? {
        guard let start = dragStart else { return nil }
        let now = location(of: event)
        let dx = now.x - start.x
        let dy = now.y - start.y
        switch edge {
        case .right: return CGSize(width: dx, height: 0)
        case .bottom: return CGSize(width: 0, height: dy)
        case .corner: return CGSize(width: dx, height: dy)
        }
    }
}

/// Dashed outline of the new canvas size and a "W × H px" label while a handle is dragged.
/// Ignores the mouse so it never blocks the canvas.
final class CanvasResizePreviewView: NSView {
    var preview: (rect: CGRect, pixelSize: (width: Int, height: Int))? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let preview, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let outline = preview.rect.integral.insetBy(dx: 0.5, dy: 0.5)

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setLineWidth(1)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.stroke(outline)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.stroke(outline)
        ctx.restoreGState()

        let text = "\(preview.pixelSize.width) × \(preview.pixelSize.height) px" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let pill = CGRect(
            x: outline.maxX + 8,
            y: outline.maxY + 8,
            width: textSize.width + 12,
            height: textSize.height + 4
        )
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        text.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 2), withAttributes: attributes)
    }
}
