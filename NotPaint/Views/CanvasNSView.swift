import AppKit

/// Renders the bitmap (with checkerboard, gridlines, tool overlays and the selection)
/// and routes mouse and keyboard input to the active `CanvasTool`.
final class CanvasNSView: NSView {
    var document: PaintDocument
    var currentScale: CGFloat = 1.0
    var onCursorMoved: ((CGPoint?) -> Void)?
    /// Optional hook so pressing Escape can also cancel an in-progress workspace resize drag.
    var onEscapePressed: (() -> Bool)?

    private let tools: [PaintTool: CanvasTool] = [
        .select: SelectionTool(),
        .pencil: FreehandTool(mode: .pencil),
        .eraser: FreehandTool(mode: .eraser),
        .line: ShapeTool(kind: .line),
        .rectangle: ShapeTool(kind: .rectangle),
        .ellipse: ShapeTool(kind: .ellipse),
        .fill: FillTool(),
        .colorPicker: ColorPickerTool(),
    ]

    /// The tool handling the current press-drag-release, fixed at mouse-down so a tool
    /// change mid-drag can't split one gesture across two tools.
    private var activeTool: CanvasTool?
    /// Tracks which mouse button initiated `activeTool` so simultaneous clicks don't clobber it.
    private var activeButtonIsSecondary: Bool?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(document: PaintDocument) {
        self.document = document
        self.currentScale = document.zoomScale
        super.init(frame: NSRect(x: 0, y: 0, width: document.canvasWidth, height: document.canvasHeight))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func cancelActiveTool() {
        guard let activeTool else { return }
        activeTool.cancel(document: document)
        self.activeTool = nil
        self.activeButtonIsSecondary = nil
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let cgContext = NSGraphicsContext.current?.cgContext else { return }

        let scale = max(currentScale, PaintDocument.minZoom)
        let displayRect = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(document.canvasWidth) * scale,
            height: CGFloat(document.canvasHeight) * scale
        )

        // Clip all rendering (floating selections, previews, gridlines) strictly to the canvas bounds
        // so anything dragged off the canvas into the void is hidden, just like classic MSPaint.
        cgContext.saveGState()
        cgContext.clip(to: displayRect)
        defer { cgContext.restoreGState() }

        // Draw transparency checkerboard behind the bitmap so transparent areas are clearly visible.
        drawCheckerboard(in: cgContext, rect: displayRect, dirtyRect: dirtyRect)

        // Draw committed bitmap (slices to dirtyRect when uncached during freehand strokes).
        document.canvas.draw(in: cgContext, displayRect: displayRect, dirtyRect: dirtyRect, scale: scale)

        if document.showGridlines {
            drawGridlines(in: cgContext, displayRect: displayRect, dirtyRect: dirtyRect, scale: scale)
        }

        // Live feedback from the tool being dragged (shape preview, stabilizer tether).
        activeTool?.drawOverlay(in: cgContext, scale: scale, document: document)

        // Draw floating selection pixels (using cached CGImage) and dashed selection border.
        if let selRect = document.selectionRect {
            let scaledSel = CGRect(
                x: selRect.origin.x * scale,
                y: selRect.origin.y * scale,
                width: selRect.width * scale,
                height: selRect.height * scale
            )

            if let floatingImage = document.floatingSelectionImage {
                cgContext.saveGState()
                cgContext.interpolationQuality = .none
                cgContext.translateBy(x: scaledSel.origin.x, y: scaledSel.origin.y + scaledSel.height)
                cgContext.scaleBy(x: 1, y: -1)
                cgContext.draw(floatingImage, in: CGRect(origin: .zero, size: scaledSel.size))
                cgContext.restoreGState()
            }

            // High-contrast double-dashed border (white under black dashes) like classic MSPaint.
            cgContext.saveGState()
            cgContext.setShouldAntialias(false)
            let outlineRect = CGRect(
                x: floor(scaledSel.origin.x) + 0.5,
                y: floor(scaledSel.origin.y) + 0.5,
                width: max(floor(scaledSel.width), 1),
                height: max(floor(scaledSel.height), 1)
            )
            cgContext.setLineWidth(1.0)
            cgContext.setStrokeColor(NSColor.white.cgColor)
            cgContext.stroke(outlineRect)
            cgContext.setStrokeColor(NSColor.black.cgColor)
            cgContext.setLineDash(phase: 0, lengths: [4, 4])
            cgContext.stroke(outlineRect)
            cgContext.restoreGState()
        }
    }

    private func drawCheckerboard(in cgContext: CGContext, rect: CGRect, dirtyRect: CGRect) {
        // Only tile the part of the canvas AppKit actually asked us to redraw; at high zoom the
        // full canvas would be hundreds of thousands of tiles.
        let area = rect.intersection(dirtyRect)
        guard !area.isNull, !area.isEmpty else { return }

        let tile: CGFloat = 8
        cgContext.saveGState()
        cgContext.setFillColor(NSColor(white: 0.94, alpha: 1.0).cgColor)
        cgContext.fill(area)
        cgContext.setFillColor(NSColor(white: 0.82, alpha: 1.0).cgColor)

        let firstCol = max(0, Int(floor(area.minX / tile)))
        let lastCol = Int(ceil(area.maxX / tile))
        let firstRow = max(0, Int(floor(area.minY / tile)))
        let lastRow = Int(ceil(area.maxY / tile))
        var tiles: [CGRect] = []
        tiles.reserveCapacity(((lastCol - firstCol) / 2 + 1) * (lastRow - firstRow))
        for row in firstRow..<lastRow {
            var col = firstCol + ((firstCol + row) % 2 == 0 ? 0 : 1)
            // Keep the original pattern: dark tiles where (row + col) is even.
            while col < lastCol {
                let x = CGFloat(col) * tile
                let y = CGFloat(row) * tile
                tiles.append(CGRect(x: x, y: y, width: tile, height: tile).intersection(rect))
                col += 2
            }
        }
        cgContext.fill(tiles)
        cgContext.restoreGState()
    }

    private func drawGridlines(in cgContext: CGContext, displayRect: CGRect, dirtyRect: CGRect, scale: CGFloat) {
        let area = displayRect.intersection(dirtyRect)
        guard !area.isNull, !area.isEmpty else { return }

        let pixelStep: Int
        if scale >= 4.0 {
            pixelStep = 1
        } else if scale >= 1.0 {
            pixelStep = 10
        } else {
            pixelStep = 20
        }

        cgContext.saveGState()
        cgContext.setShouldAntialias(false)
        cgContext.setStrokeColor(NSColor.gray.withAlphaComponent(0.35).cgColor)
        cgContext.setLineWidth(1.0)

        let step = CGFloat(pixelStep) * scale
        let firstXIndex = max(1, Int(floor(area.minX / step)))
        let lastXIndex = Int(ceil(area.maxX / step))
        for idx in firstXIndex...max(firstXIndex, lastXIndex) {
            let x = CGFloat(idx) * step
            guard x < displayRect.width else { break }
            let alignedX = floor(x) + 0.5
            cgContext.move(to: CGPoint(x: alignedX, y: area.minY))
            cgContext.addLine(to: CGPoint(x: alignedX, y: area.maxY))
        }

        let firstYIndex = max(1, Int(floor(area.minY / step)))
        let lastYIndex = Int(ceil(area.maxY / step))
        for idx in firstYIndex...max(firstYIndex, lastYIndex) {
            let y = CGFloat(idx) * step
            guard y < displayRect.height else { break }
            let alignedY = floor(y) + 0.5
            cgContext.move(to: CGPoint(x: area.minX, y: alignedY))
            cgContext.addLine(to: CGPoint(x: area.maxX, y: alignedY))
        }

        cgContext.strokePath()
        cgContext.restoreGState()
    }

    // MARK: - Mouse & Keyboard (left = Color 1, right = Color 2)

    private func pointerEvent(from event: NSEvent, isSecondary: Bool) -> PointerEvent {
        let viewPoint = convert(event.locationInWindow, from: nil)
        let scale = max(currentScale, PaintDocument.minZoom)
        return PointerEvent(
            point: CGPoint(x: viewPoint.x / scale, y: viewPoint.y / scale),
            isSecondary: isSecondary,
            isShiftPressed: event.modifierFlags.contains(.shift),
            timestamp: event.timestamp
        )
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursorPosition(pointerEvent(from: event, isSecondary: false).point)
    }

    override func mouseExited(with event: NSEvent) {
        document.cursorPoint = nil
        onCursorMoved?(nil)
    }

    override func mouseDown(with event: NSEvent) { pointerDown(event, isSecondary: false) }
    override func mouseDragged(with event: NSEvent) { pointerDragged(event, isSecondary: false) }
    override func mouseUp(with event: NSEvent) { pointerUp(event, isSecondary: false) }
    override func rightMouseDown(with event: NSEvent) { pointerDown(event, isSecondary: true) }
    override func rightMouseDragged(with event: NSEvent) { pointerDragged(event, isSecondary: true) }
    override func rightMouseUp(with event: NSEvent) { pointerUp(event, isSecondary: true) }

    override func flagsChanged(with event: NSEvent) {
        if let activeTool {
            activeTool.flagsChanged(
                isShiftPressed: event.modifierFlags.contains(.shift),
                document: document
            )
            needsDisplay = true
        }
        super.flagsChanged(with: event)
    }

    private func pointerDown(_ event: NSEvent, isSecondary: Bool) {
        // Ignore a second simultaneous mouse button while a drag is already in progress.
        guard activeTool == nil else { return }
        window?.makeFirstResponder(self)
        let pointer = pointerEvent(from: event, isSecondary: isSecondary)
        updateCursorPosition(pointer.point)
        activeButtonIsSecondary = isSecondary
        activeTool = tools[document.selectedTool]
        activeTool?.pointerDown(pointer, document: document)
        invalidateAfterToolUpdate()
    }

    private func pointerDragged(_ event: NSEvent, isSecondary: Bool) {
        guard activeButtonIsSecondary == isSecondary else { return }
        let pointer = pointerEvent(from: event, isSecondary: isSecondary)
        updateCursorPosition(pointer.point)
        activeTool?.pointerDragged(pointer, document: document)
        invalidateAfterToolUpdate()
    }

    private func pointerUp(_ event: NSEvent, isSecondary: Bool) {
        guard activeButtonIsSecondary == isSecondary else { return }
        let pointer = pointerEvent(from: event, isSecondary: isSecondary)
        updateCursorPosition(pointer.point)
        activeTool?.pointerUp(pointer, document: document)
        activeTool = nil
        activeButtonIsSecondary = nil
        needsDisplay = true
    }

    private func invalidateAfterToolUpdate() {
        if let dirtyCanvas = activeTool?.consumeDirtyCanvasRect() {
            let scale = max(currentScale, PaintDocument.minZoom)
            let viewRect = CGRect(
                x: floor(dirtyCanvas.minX * scale) - 2,
                y: floor(dirtyCanvas.minY * scale) - 2,
                width: ceil(dirtyCanvas.width * scale) + 4,
                height: ceil(dirtyCanvas.height * scale) + 4
            )
            setNeedsDisplay(viewRect)
        } else {
            needsDisplay = true
        }
    }

    private func isPlainEscape(_ event: NSEvent) -> Bool {
        event.keyCode == 53
            && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    @discardableResult
    private func handleEscape() -> Bool {
        if onEscapePressed?() == true {
            return true
        }
        if let shapeTool = activeTool as? ShapeTool {
            shapeTool.cancel(document: document)
            activeTool = nil
            activeButtonIsSecondary = nil
            needsDisplay = true
            return true
        }
        guard document.hasSelection else { return false }
        if let selectionTool = activeTool as? SelectionTool {
            selectionTool.cancel(document: document)
            activeTool = nil
            activeButtonIsSecondary = nil
        }
        document.commitSelectionIfNeeded()
        needsDisplay = true
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isPlainEscape(event),
           window?.attachedSheet == nil,
           (NSApp.keyWindow == nil || NSApp.keyWindow === window),
           !(window?.firstResponder is NSTextView),
           handleEscape() {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        _ = handleEscape()
    }

    override func keyDown(with event: NSEvent) {
        if isPlainEscape(event), handleEscape() {
            return
        }

        guard document.hasSelection else {
            super.keyDown(with: event)
            return
        }

        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: // Delete / Forward Delete
            document.deleteSelection()
        case 123: // Left arrow
            document.nudgeSelection(dx: -step, dy: 0)
        case 124: // Right arrow
            document.nudgeSelection(dx: step, dy: 0)
        case 125: // Down arrow
            document.nudgeSelection(dx: 0, dy: step)
        case 126: // Up arrow
            document.nudgeSelection(dx: 0, dy: -step)
        default:
            super.keyDown(with: event)
            return
        }
        needsDisplay = true
    }

    private func updateCursorPosition(_ point: CGPoint) {
        let x = Int(floor(point.x))
        let y = Int(floor(point.y))
        if x >= 0, x < document.canvasWidth, y >= 0, y < document.canvasHeight {
            let pixel = CGPoint(x: x, y: y)
            document.cursorPoint = pixel
            onCursorMoved?(pixel)
        } else {
            document.cursorPoint = nil
            onCursorMoved?(nil)
        }
    }
}
