import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CanvasWorkspaceRepresentable: NSViewRepresentable {
    let document: PaintDocument
    let revision: Int
    let zoomScale: CGFloat
    let showGridlines: Bool
    let showRulers: Bool
    let zoomToFitRequestID: Int
    let cancelInteractionID: Int

    func makeNSView(context: Context) -> CanvasWorkspaceView {
        CanvasWorkspaceView(document: document)
    }

    func updateNSView(_ nsView: CanvasWorkspaceView, context: Context) {
        nsView.sync(
            document: document,
            zoomScale: zoomScale,
            showRulers: showRulers,
            zoomToFitRequestID: zoomToFitRequestID,
            cancelInteractionID: cancelInteractionID
        )
    }
}

// MARK: - Native NSScrollView Workspace with Cursor-Anchored Zoom & Sticky Rulers

final class CanvasWorkspaceView: NSView {
    private let canvasMargin: CGFloat = 20
    private let horizontalRulerHeight: CGFloat = 20
    private let verticalRulerWidth: CGFloat = 34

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
    private let dropHighlight = DropHighlightView()
    private let filePromiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private var showingRulers: Bool = false
    private var lastCanvasSize: CGSize = .zero
    private var lastZoomToFitRequestID: Int = 0
    private var lastCancelInteractionID: Int = 0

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
        canvasView.layer?.borderColor = NSColor.black.withAlphaComponent(0.28).cgColor
        canvasView.layer?.borderWidth = 1.0
        canvasView.onCursorMoved = { [weak self] point in
            guard let self, self.showingRulers else { return }
            self.horizontalRuler.cursorCoord = point?.x
            self.verticalRuler.cursorCoord = point?.y
            self.horizontalRuler.needsDisplay = true
            self.verticalRuler.needsDisplay = true
        }
        canvasView.onEscapePressed = { [weak self] in
            self?.cancelActiveResize() ?? false
        }

        documentContainer.addSubview(canvasView)
        for handle in resizeHandles {
            handle.onDrag = { [weak self] delta in self?.previewResize(by: delta) }
            handle.onEnd = { [weak self] delta in self?.finishResize(by: delta) }
            handle.onCancel = { [weak self] in self?.resetResizePreview() }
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillResignActive(_:)),
            name: NSApplication.willResignActiveNotification,
            object: nil
        )

        addSubview(scrollView)
        addSubview(rulerCorner)
        addSubview(horizontalRuler)
        addSubview(verticalRuler)
        dropHighlight.isHidden = true
        addSubview(dropHighlight)

        var draggedTypes: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
            NSPasteboard.PasteboardType(UTType.heic.identifier),
            NSPasteboard.PasteboardType(UTType.webP.identifier),
            NSPasteboard.PasteboardType(UTType.image.identifier),
        ]
        draggedTypes.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(draggedTypes)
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
        dropHighlight.frame = bounds
    }

    func sync(
        document: PaintDocument,
        zoomScale: CGFloat,
        showRulers: Bool,
        zoomToFitRequestID: Int,
        cancelInteractionID: Int
    ) {
        self.document = document
        canvasView.document = document

        if cancelInteractionID != lastCancelInteractionID {
            lastCancelInteractionID = cancelInteractionID
            canvasView.cancelActiveTool()
            _ = cancelActiveResize()
        }

        if showingRulers != showRulers {
            showingRulers = showRulers
            layoutSubviews()
            updateDocumentLayout()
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

        // Defer @Observable mutation so it never fires synchronously inside SwiftUI's updateNSView.
        DispatchQueue.main.async { [weak self] in
            self?.document.setZoom(fitScale)
        }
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
        // Keep the entire hit area strictly outside the canvas so handles never steal edge clicks.
        let outside = side / 2
        for handle in resizeHandles {
            let center: CGPoint
            switch handle.edge {
            case .right:
                handle.isHidden = canvas.height < side
                center = CGPoint(x: canvas.maxX + outside, y: canvas.midY)
            case .bottom:
                handle.isHidden = canvas.width < side
                center = CGPoint(x: canvas.midX, y: canvas.maxY + outside)
            case .corner:
                handle.isHidden = false
                center = CGPoint(x: canvas.maxX + outside, y: canvas.maxY + outside)
            }
            handle.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            window?.invalidateCursorRects(for: handle)
        }
        window?.invalidateCursorRects(for: canvasView)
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

    private func resetResizePreview() {
        resizePreview.preview = nil
        updateDocumentLayout()
    }

    @discardableResult
    private func cancelActiveResize() -> Bool {
        var cancelled = false
        for handle in resizeHandles {
            if handle.cancelDrag() {
                cancelled = true
            }
        }
        if !cancelled, resizePreview.preview != nil {
            resetResizePreview()
            cancelled = true
        }
        return cancelled
    }

    @objc private func appWillResignActive(_ notification: Notification) {
        canvasView.cancelActiveTool()
        _ = cancelActiveResize()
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

    // MARK: - Drag and Drop

    private static let rawImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        .tiff,
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.webP.identifier),
        NSPasteboard.PasteboardType(UTType.image.identifier),
    ]

    static func droppedFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }

    static func imageFilePromiseReceiver(from pasteboard: NSPasteboard) -> NSFilePromiseReceiver? {
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] else {
            return nil
        }
        return receivers.first { receiver in
            receiver.fileTypes.contains { rawType in
                guard let utType = UTType(rawType) else { return false }
                return BitmapCanvas.supportedOpenTypes.contains { utType.conforms(to: $0) }
            }
        }
    }

    static func canAcceptDrag(from pasteboard: NSPasteboard) -> Bool {
        let urls = droppedFileURLs(from: pasteboard)
        if !urls.isEmpty {
            return urls.contains { BitmapCanvas.canOpenFile(at: $0) }
        }
        if imageFilePromiseReceiver(from: pasteboard) != nil {
            return true
        }
        if rawImagePasteboardTypes.contains(where: { pasteboard.availableType(from: [$0]) != nil }) {
            return true
        }
        return NSImage.canInit(with: pasteboard)
    }

    private static func rawImageData(from pasteboard: NSPasteboard) -> Data? {
        for type in rawImagePasteboardTypes {
            if let data = pasteboard.data(forType: type), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = Self.canAcceptDrag(from: sender.draggingPasteboard)
        dropHighlight.isHidden = !accepted
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropHighlight.isHidden ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropHighlight.isHidden = true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropHighlight.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlight.isHidden = true
        let pasteboard = sender.draggingPasteboard

        let urls = Self.droppedFileURLs(from: pasteboard)
        if !urls.isEmpty {
            guard let url = urls.first(where: { BitmapCanvas.canOpenFile(at: $0) }) else { return false }
            // Dispatch after returning so any Save confirmation alert doesn't block the drag source.
            DispatchQueue.main.async { [weak self] in
                self?.document.openImage(at: url)
            }
            return true
        }

        if let receiver = Self.imageFilePromiseReceiver(from: pasteboard) {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("NotPaintDrop-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            } catch {
                return false
            }
            let claimLock = NSLock()
            var claimedFirst = false
            receiver.receivePromisedFiles(atDestination: tempDir, options: [:], operationQueue: filePromiseQueue) { [weak self] fileURL, error in
                defer {
                    try? FileManager.default.removeItem(at: fileURL)
                    // Remove tempDir only once empty so concurrent multi-file promises aren't broken.
                    if let remaining = try? FileManager.default.contentsOfDirectory(atPath: tempDir.path),
                       remaining.isEmpty {
                        try? FileManager.default.removeItem(at: tempDir)
                    }
                }
                claimLock.lock()
                let isFirst = !claimedFirst
                if isFirst { claimedFirst = true }
                claimLock.unlock()
                guard isFirst else { return }

                if let error {
                    DispatchQueue.main.async {
                        self?.document.openDroppedImage(data: Data(), presentError: true)
                        _ = error
                    }
                    return
                }
                let data = (try? Data(contentsOf: fileURL)) ?? Data()
                DispatchQueue.main.async {
                    self?.document.openDroppedImage(data: data)
                }
            }
            return true
        }

        if let data = Self.rawImageData(from: pasteboard) {
            DispatchQueue.main.async { [weak self] in
                self?.document.openDroppedImage(data: data)
            }
            return true
        }

        if let nsImage = NSImage(pasteboard: pasteboard),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            DispatchQueue.main.async { [weak self] in
                self?.document.openDroppedImage(cgImage: cgImage)
            }
            return true
        }

        return false
    }
}

private final class DropHighlightView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        accent.withAlphaComponent(0.08).setFill()
        bounds.fill()

        let inset = bounds.insetBy(dx: 4, dy: 4)
        let border = NSBezierPath(roundedRect: inset, xRadius: 8, yRadius: 8)
        border.lineWidth = 3
        accent.withAlphaComponent(0.85).setStroke()
        border.stroke()

        let label = "Drop image to open" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = label.size(withAttributes: attributes)
        let pillWidth = textSize.width + 28
        let pillHeight = textSize.height + 14
        let pillRect = CGRect(
            x: (bounds.width - pillWidth) / 2,
            y: (bounds.height - pillHeight) / 2,
            width: pillWidth,
            height: pillHeight
        )
        accent.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 8, yRadius: 8).fill()
        label.draw(
            at: CGPoint(x: pillRect.minX + 14, y: pillRect.minY + 7),
            withAttributes: attributes
        )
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
