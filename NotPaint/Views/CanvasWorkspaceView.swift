import AppKit
import SwiftUI

struct CanvasWorkspaceRepresentable: NSViewRepresentable {
    let document: PaintDocument
    let revision: Int
    let zoomScale: CGFloat
    let showGridlines: Bool
    let showRulers: Bool
    let zoomToFitRequestID: Int

    func makeNSView(context: Context) -> CanvasWorkspaceView {
        CanvasWorkspaceView(document: document)
    }

    func updateNSView(_ nsView: CanvasWorkspaceView, context: Context) {
        nsView.sync(
            document: document,
            zoomScale: zoomScale,
            showRulers: showRulers,
            zoomToFitRequestID: zoomToFitRequestID
        )
    }
}

// MARK: - Native NSScrollView Workspace with Cursor-Anchored Zoom & Sticky Rulers

final class CanvasWorkspaceView: NSView {
    private let canvasMargin: CGFloat = 20
    private let horizontalRulerHeight: CGFloat = 20
    private let verticalRulerWidth: CGFloat = 24

    private(set) var document: PaintDocument
    private(set) var currentScale: CGFloat

    private let scrollView = ZoomableScrollView()
    private let documentContainer = FlippedContainerView()
    private let canvasView: CanvasNSView
    private let resizeHandles = [
        CanvasResizeHandle(edge: .right),
        CanvasResizeHandle(edge: .bottom),
        CanvasResizeHandle(edge: .corner),
    ]
    private let resizePreview = CanvasResizePreviewView()
    /// Room past the preview outline for its size label while dragging.
    private let resizeLabelRoom: CGFloat = 140

    private let rulerCorner = RulerCornerView()
    private let horizontalRuler = RulerStripView(orientation: .horizontal)
    private let verticalRuler = RulerStripView(orientation: .vertical)

    private var showingRulers: Bool = false
    private var lastCanvasSize: CGSize = .zero
    private var lastZoomToFitRequestID: Int = 0

    override var isFlipped: Bool { true }

    init(document: PaintDocument) {
        self.document = document
        self.currentScale = document.zoomScale
        self.canvasView = CanvasNSView(document: document)
        super.init(frame: .zero)

        setupViews()
        updateDocumentLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupViews() {
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.allowsMagnification = false
        scrollView.borderType = .noBorder
        scrollView.onMagnify = { [weak self] event in
            self?.handleTrackpadMagnify(event)
        }

        documentContainer.wantsLayer = true
        documentContainer.layer?.backgroundColor = NSColor.clear.cgColor
        documentContainer.onBackgroundClick = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.canvasView)
            if self.document.hasSelection {
                self.document.commitSelectionIfNeeded()
                self.canvasView.needsDisplay = true
            }
        }

        canvasView.wantsLayer = true
        canvasView.layer?.backgroundColor = NSColor.clear.cgColor
        canvasView.layer?.borderColor = NSColor.black.withAlphaComponent(0.25).cgColor
        canvasView.layer?.borderWidth = 1.0
        canvasView.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 1, height: -2)
            return shadow
        }()
        canvasView.onCursorMoved = { [weak self] point in
            self?.horizontalRuler.cursorCoord = point?.x
            self?.verticalRuler.cursorCoord = point?.y
            self?.horizontalRuler.needsDisplay = true
            self?.verticalRuler.needsDisplay = true
        }

        documentContainer.addSubview(canvasView)
        for handle in resizeHandles {
            handle.onDrag = { [weak self] delta in self?.previewResize(by: delta) }
            handle.onEnd = { [weak self] delta in self?.finishResize(by: delta) }
            documentContainer.addSubview(handle)
        }
        documentContainer.addSubview(resizePreview)
        scrollView.documentView = documentContainer

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        addSubview(scrollView)
        addSubview(rulerCorner)
        addSubview(horizontalRuler)
        addSubview(verticalRuler)
    }

    override func layout() {
        super.layout()
        layoutSubviews()
        updateDocumentLayout()
        syncRulers()
    }

    private func layoutSubviews() {
        let w = bounds.width
        let h = bounds.height

        if showingRulers {
            rulerCorner.isHidden = false
            horizontalRuler.isHidden = false
            verticalRuler.isHidden = false

            rulerCorner.frame = CGRect(x: 0, y: 0, width: verticalRulerWidth, height: horizontalRulerHeight)
            horizontalRuler.frame = CGRect(
                x: verticalRulerWidth,
                y: 0,
                width: max(0, w - verticalRulerWidth),
                height: horizontalRulerHeight
            )
            verticalRuler.frame = CGRect(
                x: 0,
                y: horizontalRulerHeight,
                width: verticalRulerWidth,
                height: max(0, h - horizontalRulerHeight)
            )
            scrollView.frame = CGRect(
                x: verticalRulerWidth,
                y: horizontalRulerHeight,
                width: max(0, w - verticalRulerWidth),
                height: max(0, h - horizontalRulerHeight)
            )
        } else {
            rulerCorner.isHidden = true
            horizontalRuler.isHidden = true
            verticalRuler.isHidden = true
            scrollView.frame = bounds
        }
    }

    func sync(document: PaintDocument, zoomScale: CGFloat, showRulers: Bool, zoomToFitRequestID: Int) {
        self.document = document
        canvasView.document = document

        if showingRulers != showRulers {
            showingRulers = showRulers
            layoutSubviews()
        }

        let newCanvasSize = CGSize(width: document.canvasWidth, height: document.canvasHeight)
        if newCanvasSize != lastCanvasSize {
            lastCanvasSize = newCanvasSize
            updateDocumentLayout()
        }

        if zoomToFitRequestID != lastZoomToFitRequestID {
            lastZoomToFitRequestID = zoomToFitRequestID
            performZoomToFit()
        } else if abs(zoomScale - currentScale) > 0.0005 {
            // Only apply external zoom changes (slider / menu / keyboard shortcuts).
            applyZoom(to: zoomScale, anchorWindowPoint: nil, notifyDocument: false)
        }

        canvasView.needsDisplay = true
        syncRulers()
    }

    private func performZoomToFit() {
        let viewport = scrollView.contentView.bounds.size
        let availableW = max(viewport.width - canvasMargin * 2, 1)
        let availableH = max(viewport.height - canvasMargin * 2, 1)
        let canvasW = max(CGFloat(document.canvasWidth), 1)
        let canvasH = max(CGFloat(document.canvasHeight), 1)

        let fitScale = min(max(min(availableW / canvasW, availableH / canvasH), PaintDocument.minZoom), PaintDocument.maxZoom)
        currentScale = fitScale
        canvasView.currentScale = fitScale
        updateDocumentLayout()

        scrollView.contentView.setBoundsOrigin(.zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        canvasView.needsDisplay = true
        syncRulers()

        document.setZoom(fitScale)
    }

    private func handleTrackpadMagnify(_ event: NSEvent) {
        // Exponential scaling feels symmetric and smooth for pinch in & out.
        let targetScale = currentScale * exp(event.magnification)
        applyZoom(to: targetScale, anchorWindowPoint: event.locationInWindow, notifyDocument: true)
    }

    private func applyZoom(to rawScale: CGFloat, anchorWindowPoint: NSPoint?, notifyDocument: Bool) {
        let newScale = min(max(rawScale, PaintDocument.minZoom), PaintDocument.maxZoom)
        guard abs(newScale - currentScale) > 0.0001 else { return }

        let clipView = scrollView.contentView
        let oldScale = currentScale

        // Determine the point in the viewport to keep anchored.
        let docPointBefore: CGPoint
        let viewportOffset: CGPoint
        if let windowPoint = anchorWindowPoint {
            docPointBefore = documentContainer.convert(windowPoint, from: nil)
            viewportOffset = CGPoint(
                x: docPointBefore.x - clipView.bounds.origin.x,
                y: docPointBefore.y - clipView.bounds.origin.y
            )
        } else {
            viewportOffset = CGPoint(
                x: clipView.bounds.width / 2.0,
                y: clipView.bounds.height / 2.0
            )
            docPointBefore = CGPoint(
                x: clipView.bounds.origin.x + viewportOffset.x,
                y: clipView.bounds.origin.y + viewportOffset.y
            )
        }

        // Canvas pixel coordinate currently under the anchor.
        let anchorCanvasX = (docPointBefore.x - canvasMargin) / oldScale
        let anchorCanvasY = (docPointBefore.y - canvasMargin) / oldScale

        currentScale = newScale
        canvasView.currentScale = newScale
        updateDocumentLayout()

        // Reposition scroll origin so the same canvas pixel stays directly under the anchor.
        let newDocX = canvasMargin + anchorCanvasX * newScale
        let newDocY = canvasMargin + anchorCanvasY * newScale

        let maxOriginX = max(0, documentContainer.frame.width - clipView.bounds.width)
        let maxOriginY = max(0, documentContainer.frame.height - clipView.bounds.height)
        let targetOrigin = NSPoint(
            x: min(max(newDocX - viewportOffset.x, 0), maxOriginX),
            y: min(max(newDocY - viewportOffset.y, 0), maxOriginY)
        )

        clipView.setBoundsOrigin(targetOrigin)
        scrollView.reflectScrolledClipView(clipView)

        canvasView.needsDisplay = true
        syncRulers()

        if notifyDocument {
            document.setZoom(newScale)
        }
    }

    private func updateDocumentLayout() {
        let scaledW = CGFloat(document.canvasWidth) * currentScale
        let scaledH = CGFloat(document.canvasHeight) * currentScale

        let minW = scrollView.contentView.bounds.width
        let minH = scrollView.contentView.bounds.height

        let containerW = max(minW, scaledW + canvasMargin * 2)
        let containerH = max(minH, scaledH + canvasMargin * 2)

        documentContainer.frame = CGRect(x: 0, y: 0, width: containerW, height: containerH)
        canvasView.frame = CGRect(x: canvasMargin, y: canvasMargin, width: scaledW, height: scaledH)
        canvasView.currentScale = currentScale
        resizePreview.frame = documentContainer.bounds
        layoutResizeHandles()
    }

    // MARK: - Canvas Resize Handles

    private func layoutResizeHandles() {
        let canvas = canvasView.frame
        let side = CanvasResizeHandle.frameSide
        // Centre of each grip sits just outside the canvas edge so it never covers pixels.
        let outside = CanvasResizeHandle.gripSize / 2 + 2
        for handle in resizeHandles {
            let center: CGPoint
            switch handle.edge {
            case .right: center = CGPoint(x: canvas.maxX + outside, y: canvas.midY)
            case .bottom: center = CGPoint(x: canvas.midX, y: canvas.maxY + outside)
            case .corner: center = CGPoint(x: canvas.maxX + outside, y: canvas.maxY + outside)
            }
            handle.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        }
        window?.invalidateCursorRects(for: documentContainer)
    }

    /// Canvas size in pixels after dragging a handle by `delta` container points.
    private func resizedPixelSize(by delta: CGSize) -> (width: Int, height: Int) {
        let width = Int((CGFloat(document.canvasWidth) + delta.width / currentScale).rounded())
        let height = Int((CGFloat(document.canvasHeight) + delta.height / currentScale).rounded())
        return (
            min(max(width, 1), BitmapCanvas.maxDimension),
            min(max(height, 1), BitmapCanvas.maxDimension)
        )
    }

    private func previewResize(by delta: CGSize) {
        let size = resizedPixelSize(by: delta)
        let rect = CGRect(
            x: canvasMargin,
            y: canvasMargin,
            width: CGFloat(size.width) * currentScale,
            height: CGFloat(size.height) * currentScale
        )
        // Grow the scrollable area so the outline (and autoscroll) can go past the old edge.
        var container = documentContainer.frame
        container.size.width = max(container.width, rect.maxX + canvasMargin + resizeLabelRoom)
        container.size.height = max(container.height, rect.maxY + canvasMargin + resizeLabelRoom)
        if container != documentContainer.frame {
            documentContainer.frame = container
            resizePreview.frame = documentContainer.bounds
        }
        resizePreview.preview = (rect, size)
    }

    private func finishResize(by delta: CGSize) {
        let size = resizedPixelSize(by: delta)
        resizePreview.preview = nil
        document.resizeCanvas(width: size.width, height: size.height)
        lastCanvasSize = CGSize(width: document.canvasWidth, height: document.canvasHeight)
        updateDocumentLayout()
        canvasView.needsDisplay = true
        syncRulers()
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        syncRulers()
    }

    private func syncRulers() {
        guard showingRulers else { return }
        let origin = scrollView.contentView.bounds.origin

        horizontalRuler.zoomScale = currentScale
        horizontalRuler.scrollOrigin = origin.x
        horizontalRuler.canvasMargin = canvasMargin
        horizontalRuler.canvasLength = document.canvasWidth
        horizontalRuler.needsDisplay = true

        verticalRuler.zoomScale = currentScale
        verticalRuler.scrollOrigin = origin.y
        verticalRuler.canvasMargin = canvasMargin
        verticalRuler.canvasLength = document.canvasHeight
        verticalRuler.needsDisplay = true
    }
}

private final class ZoomableScrollView: NSScrollView {
    var onMagnify: ((NSEvent) -> Void)?

    override func magnify(with event: NSEvent) {
        onMagnify?(event)
    }
}

private final class FlippedContainerView: NSView {
    var onBackgroundClick: (() -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}
