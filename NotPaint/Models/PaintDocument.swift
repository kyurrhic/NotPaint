import AppKit
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class PaintDocument {
    private enum DefaultsKey {
        static let brushSize = "NotPaint.brushSize"
        static let primaryColor = "NotPaint.primaryColor"
        static let secondaryColor = "NotPaint.secondaryColor"
        static let shapeFillMode = "NotPaint.shapeFillMode"
        static let canvasBackground = "NotPaint.canvasBackground"
        static let stabilizerLevel = "NotPaint.stabilizerLevel"
    }

    private struct FloatingSnapshot {
        let rect: CGRect
        let region: BitmapCanvas.PixelRegion
    }

    private let defaults: UserDefaults
    let canvas: BitmapCanvas

    var selectedTool: PaintTool = .pencil {
        didSet {
            if oldValue == .select && selectedTool != .select {
                commitSelectionIfNeeded()
            }
        }
    }
    var activeColorSlot: ActiveColorSlot = .primary

    // Active rectangular selection (classic MSPaint)
    var selectionRect: CGRect? = nil
    var floatingSelection: BitmapCanvas.PixelRegion? = nil {
        didSet {
            floatingSelectionImage = floatingSelection.flatMap { canvas.makeCGImage(from: $0) }
        }
    }
    /// Cached CGImage for `floatingSelection` so dragging doesn't copy the pixel buffer every frame.
    private(set) var floatingSelectionImage: CGImage? = nil

    private var floatingUndoStack: [FloatingSnapshot] = []
    private var floatingRedoStack: [FloatingSnapshot] = []
    private var floatingSelectionWasPasted = false
    private var floatingSelectionExpandedCanvas = false
    private var isPresentingModal = false

    var hasSelection: Bool { selectionRect != nil }

    var primaryColor: NSColor {
        didSet { saveColor(primaryColor, forKey: DefaultsKey.primaryColor) }
    }

    var secondaryColor: NSColor {
        didSet { saveColor(secondaryColor, forKey: DefaultsKey.secondaryColor) }
    }

    var brushSize: CGFloat {
        didSet { defaults.set(Double(brushSize), forKey: DefaultsKey.brushSize) }
    }

    /// ibisPaint-style real-time brush stabilizer strength (0 = Off / crisp MSPaint, 1–10 = smooth Bézier).
    var stabilizerLevel: Int {
        didSet {
            let clamped = min(max(stabilizerLevel, 0), 10)
            if clamped != stabilizerLevel {
                stabilizerLevel = clamped
                return
            }
            if clamped > 0 {
                lastNonZeroStabilizerLevel = clamped
            }
            defaults.set(clamped, forKey: DefaultsKey.stabilizerLevel)
        }
    }

    private var lastNonZeroStabilizerLevel: Int = 5

    func toggleStabilizer() {
        if stabilizerLevel > 0 {
            stabilizerLevel = 0
        } else {
            stabilizerLevel = max(lastNonZeroStabilizerLevel, 1)
        }
    }

    var shapeFillMode: ShapeFillMode {
        didSet { defaults.set(shapeFillMode.rawValue, forKey: DefaultsKey.shapeFillMode) }
    }

    var canvasBackground: CanvasBackground {
        didSet {
            defaults.set(canvasBackground.rawValue, forKey: DefaultsKey.canvasBackground)
            // If the canvas hasn't been drawn on yet, update the blank canvas immediately.
            if !hasUnsavedChanges && currentFileURL == nil {
                canvas.reset(width: canvas.width, height: canvas.height, background: canvasBackground)
                canvasRevision &+= 1
            }
        }
    }

    var cursorPoint: CGPoint? = nil
    var currentFileURL: URL? = nil
    var hasUnsavedChanges: Bool = false
    /// Tracked via AppKit text editing notifications so menu commands stay enabled in text fields & save panels.
    var isEditingText: Bool = false

    // View options (classic MSPaint)
    var zoomScale: CGFloat = 1.0
    var showRulers: Bool = false
    var showGridlines: Bool = false
    var showStatusBar: Bool = true
    var showToolbar: Bool = true
    var zoomToFitRequestID: Int = 0
    /// Incremented on document-level actions so active canvas drags/resizes cancel cleanly.
    var cancelInteractionID: Int = 0

    static let minZoom: CGFloat = 0.125
    static let maxZoom: CGFloat = 8.0
    static let zoomSteps: [CGFloat] = [0.125, 0.25, 0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0]

    func zoomToFit() {
        zoomToFitRequestID &+= 1
    }

    /// Incremented whenever the bitmap pixels or dimensions change so SwiftUI/NSView refreshes.
    var canvasRevision: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let savedBackground: CanvasBackground
        if let rawBg = defaults.string(forKey: DefaultsKey.canvasBackground),
           let bg = CanvasBackground(rawValue: rawBg) {
            savedBackground = bg
        } else {
            savedBackground = .white
        }
        self.canvasBackground = savedBackground
        self.canvas = BitmapCanvas(background: savedBackground)

        let savedSize = defaults.double(forKey: DefaultsKey.brushSize)
        if savedSize >= 1 && savedSize <= 200 {
            self.brushSize = CGFloat(savedSize)
        } else {
            self.brushSize = 4.0
        }

        let clampedStabilizer = min(max(defaults.integer(forKey: DefaultsKey.stabilizerLevel), 0), 10)
        self.stabilizerLevel = clampedStabilizer
        if clampedStabilizer > 0 {
            self.lastNonZeroStabilizerLevel = clampedStabilizer
        }

        self.primaryColor = Self.loadColor(forKey: DefaultsKey.primaryColor, from: defaults) ?? .black
        self.secondaryColor = Self.loadColor(forKey: DefaultsKey.secondaryColor, from: defaults) ?? .white

        if let rawMode = defaults.string(forKey: DefaultsKey.shapeFillMode),
           let mode = ShapeFillMode(rawValue: rawMode) {
            self.shapeFillMode = mode
        } else {
            self.shapeFillMode = .outline
        }
    }

    var activeColor: NSColor {
        get { activeColorSlot == .primary ? primaryColor : secondaryColor }
        set {
            if activeColorSlot == .primary {
                primaryColor = newValue
            } else {
                secondaryColor = newValue
            }
        }
    }

    var activeSwiftUIColor: Color {
        get { Color(nsColor: activeColor) }
        set { activeColor = NSColor(newValue).usingColorSpace(.sRGB) ?? .black }
    }

    func swapColors() {
        let temp = primaryColor
        primaryColor = secondaryColor
        secondaryColor = temp
    }

    private func saveColor(_ color: NSColor, forKey key: String) {
        let srgb = color.usingColorSpace(.sRGB) ?? .black
        let components: [Double] = [
            min(max(Double(srgb.redComponent), 0), 1),
            min(max(Double(srgb.greenComponent), 0), 1),
            min(max(Double(srgb.blueComponent), 0), 1),
        ]
        defaults.set(components, forKey: key)
    }

    private static func loadColor(forKey key: String, from defaults: UserDefaults) -> NSColor? {
        guard let components = defaults.array(forKey: key) as? [Double],
              components.count == 3,
              components.allSatisfy(\.isFinite) else {
            return nil
        }
        return NSColor(
            srgbRed: CGFloat(min(max(components[0], 0), 1)),
            green: CGFloat(min(max(components[1], 0), 1)),
            blue: CGFloat(min(max(components[2], 0), 1)),
            alpha: 1.0
        )
    }

    var zoomPercentageText: String {
        let pct = zoomScale * 100.0
        if pct < 20 && abs(pct - round(pct)) > 0.1 {
            return String(format: "%.1f%%", pct)
        }
        return "\(Int(round(pct)))%"
    }

    func setZoom(_ scale: CGFloat) {
        zoomScale = min(max(scale, Self.minZoom), Self.maxZoom)
    }

    func zoomIn() {
        if let next = Self.zoomSteps.first(where: { $0 > zoomScale + 0.001 }) {
            zoomScale = next
        } else {
            zoomScale = Self.maxZoom
        }
    }

    func zoomOut() {
        if let prev = Self.zoomSteps.last(where: { $0 < zoomScale - 0.001 }) {
            zoomScale = prev
        } else {
            zoomScale = Self.minZoom
        }
    }

    func resetZoom() {
        zoomScale = 1.0
    }

    var canUndo: Bool {
        _ = canvasRevision
        return canvas.canUndo || !floatingUndoStack.isEmpty
    }

    var canRedo: Bool {
        _ = canvasRevision
        return canvas.canRedo || !floatingRedoStack.isEmpty
    }

    // Reading canvasRevision makes SwiftUI views that show the size refresh after a resize,
    // crop or undo (the canvas object itself isn't observed).
    var canvasWidth: Int {
        _ = canvasRevision
        return canvas.width
    }

    var canvasHeight: Int {
        _ = canvasRevision
        return canvas.height
    }

    var displayFileName: String {
        currentFileURL?.lastPathComponent ?? "Untitled"
    }

    var windowTitle: String {
        let dirty = hasUnsavedChanges ? " — Edited" : ""
        return "\(displayFileName)\(dirty) — NotPaint"
    }

    func markCanvasDirty() {
        hasUnsavedChanges = true
        canvasRevision &+= 1
    }

    func notifyCanvasUpdated() {
        canvasRevision &+= 1
    }

    private func resetFloatingMetadata() {
        floatingUndoStack.removeAll()
        floatingRedoStack.removeAll()
        floatingSelectionWasPasted = false
        floatingSelectionExpandedCanvas = false
    }

    private func clearSelectionState() {
        floatingSelection = nil
        selectionRect = nil
        resetFloatingMetadata()
    }

    private func pushFloatingUndoSnapshot() {
        guard let rect = selectionRect, let region = floatingSelection else { return }
        floatingUndoStack.append(FloatingSnapshot(rect: rect, region: region))
        if floatingUndoStack.count > BitmapCanvas.maxUndoLevels {
            floatingUndoStack.removeFirst()
        }
        floatingRedoStack.removeAll()
    }

    // MARK: - Selection, Inversion & Edit Actions

    func commitSelectionIfNeeded() {
        if let region = floatingSelection, let rect = selectionRect {
            canvas.stampRegion(region, at: rect.origin)
            canvas.commitUndoSnapshot()
            clearSelectionState()
            markCanvasDirty()
        } else if selectionRect != nil {
            clearSelectionState()
            notifyCanvasUpdated()
        }
    }

    func liftSelectionIfNeeded() {
        guard floatingSelection == nil, let rect = selectionRect else { return }
        guard let clipped = canvas.clippedPixelRect(rect),
              let region = canvas.extractRegion(clipped) else { return }
        canvas.pushUndoSnapshot()
        canvas.fillRect(clipped, with: canvasBackground)
        selectionRect = clipped
        floatingSelection = region
        resetFloatingMetadata()
        markCanvasDirty()
    }

    /// Moves the selection by whole pixels (arrow keys), lifting it first if needed.
    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        liftSelectionIfNeeded()
        guard var rect = selectionRect else { return }
        rect.origin.x += dx
        rect.origin.y += dy
        selectionRect = rect
    }

    func selectAll() {
        commitSelectionIfNeeded()
        selectedTool = .select
        selectionRect = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        notifyCanvasUpdated()
    }

    func deleteSelection() {
        guard let rect = selectionRect else { return }
        if floatingSelection != nil {
            let wasPasted = floatingSelectionWasPasted
            let expanded = floatingSelectionExpandedCanvas
            clearSelectionState()
            if wasPasted && !expanded {
                // Pasted pixels were never stamped and the canvas didn't grow, so drop the no-op snapshot.
                canvas.discardLastUndoSnapshot()
                notifyCanvasUpdated()
            } else {
                canvas.commitUndoSnapshot()
                markCanvasDirty()
            }
        } else {
            guard let clipped = canvas.clippedPixelRect(rect) else {
                selectionRect = nil
                notifyCanvasUpdated()
                return
            }
            canvas.pushUndoSnapshot()
            canvas.fillRect(clipped, with: canvasBackground)
            canvas.commitUndoSnapshot()
            selectionRect = nil
            markCanvasDirty()
        }
    }

    /// Resizes the canvas from the bottom-right, keeping the top-left fixed (like dragging
    /// Paint's canvas handles). Any selection is committed first.
    func resizeCanvas(width: Int, height: Int) {
        let targetW = min(max(width, 1), BitmapCanvas.maxDimension)
        let targetH = min(max(height, 1), BitmapCanvas.maxDimension)
        guard targetW != canvas.width || targetH != canvas.height else { return }
        cancelInteractionID &+= 1
        commitSelectionIfNeeded()
        if canvas.resize(toWidth: targetW, height: targetH, background: canvasBackground) {
            markCanvasDirty()
        }
    }

    func cropToSelection() {
        guard let rect = selectionRect,
              canvas.clippedPixelRect(rect) != nil else { return }
        cancelInteractionID &+= 1
        if let region = floatingSelection {
            canvas.stampRegion(region, at: rect.origin)
            canvas.commitUndoSnapshot()
            floatingSelection = nil
            resetFloatingMetadata()
        }
        if canvas.crop(to: rect) {
            selectionRect = nil
            markCanvasDirty()
        }
    }

    func invertColors() {
        if var region = floatingSelection {
            pushFloatingUndoSnapshot()
            BitmapCanvas.invertColors(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            guard canvas.clippedPixelRect(rect) != nil else { return }
            canvas.invertColors(in: rect)
            markCanvasDirty()
        } else {
            canvas.invertColors()
            markCanvasDirty()
        }
    }

    func flipHorizontal() {
        if var region = floatingSelection {
            guard region.width > 1 else { return }
            pushFloatingUndoSnapshot()
            BitmapCanvas.flipHorizontal(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            guard let clipped = canvas.clippedPixelRect(rect), clipped.width > 1 else { return }
            canvas.flipHorizontal(in: clipped)
            markCanvasDirty()
        } else {
            guard canvas.width > 1 else { return }
            canvas.flipHorizontal()
            markCanvasDirty()
        }
    }

    func flipVertical() {
        if var region = floatingSelection {
            guard region.height > 1 else { return }
            pushFloatingUndoSnapshot()
            BitmapCanvas.flipVertical(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            guard let clipped = canvas.clippedPixelRect(rect), clipped.height > 1 else { return }
            canvas.flipVertical(in: clipped)
            markCanvasDirty()
        } else {
            guard canvas.height > 1 else { return }
            canvas.flipVertical()
            markCanvasDirty()
        }
    }

    func undo() {
        cancelInteractionID &+= 1
        if let previous = floatingUndoStack.popLast(),
           let currentRect = selectionRect,
           let currentRegion = floatingSelection {
            floatingRedoStack.append(FloatingSnapshot(rect: currentRect, region: currentRegion))
            selectionRect = previous.rect
            floatingSelection = previous.region
            hasUnsavedChanges = true
            canvasRevision &+= 1
            return
        }

        // Stamp any uncommitted floating selection onto the canvas before undoing so that
        // `canvas.undo()` records the moved/pasted pixels into `redoStack` instead of losing them.
        if let region = floatingSelection, let rect = selectionRect {
            canvas.stampRegion(region, at: rect.origin)
        }
        clearSelectionState()

        if canvas.undo() {
            hasUnsavedChanges = true
            canvasRevision &+= 1
        } else {
            notifyCanvasUpdated()
        }
    }

    func redo() {
        cancelInteractionID &+= 1
        if let next = floatingRedoStack.popLast(),
           let currentRect = selectionRect,
           let currentRegion = floatingSelection {
            floatingUndoStack.append(FloatingSnapshot(rect: currentRect, region: currentRegion))
            selectionRect = next.rect
            floatingSelection = next.region
            hasUnsavedChanges = true
            canvasRevision &+= 1
            return
        }

        clearSelectionState()
        if canvas.redo() {
            hasUnsavedChanges = true
            canvasRevision &+= 1
        } else {
            notifyCanvasUpdated()
        }
    }

    func clearCanvas() {
        cancelInteractionID &+= 1
        // Commit any floating selection first so Undo after Clear restores the user's visible pixels.
        if let region = floatingSelection, let rect = selectionRect {
            canvas.stampRegion(region, at: rect.origin)
            canvas.commitUndoSnapshot()
        }
        clearSelectionState()
        canvas.clear(to: canvasBackground)
        markCanvasDirty()
    }

    func cutSelectionToClipboard() {
        guard hasSelection else { return }
        copyCanvasToClipboard()
        deleteSelection()
    }

    func copyCanvasToClipboard() {
        let png: Data?
        if let region = floatingSelection {
            png = canvas.pngData(for: region)
        } else if let rect = selectionRect {
            // Do not fall back to copying the entire canvas if the selection rect is empty/off-canvas.
            guard let region = canvas.extractRegion(rect) else { return }
            png = canvas.pngData(for: region)
        } else {
            png = canvas.pngData()
        }
        guard let png else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
    }

    func pasteImageFromClipboard() {
        pasteImage(from: .general)
    }

    @discardableResult
    func pasteImage(from pasteboard: NSPasteboard) -> Bool {
        guard let cgImage = Self.readImage(from: pasteboard),
              let region = canvas.region(from: cgImage, background: .transparent) else { return false }

        cancelInteractionID &+= 1
        commitSelectionIfNeeded()
        canvas.pushUndoSnapshot()
        let expanded = canvas.expandIfNeeded(
            minWidth: region.width,
            minHeight: region.height,
            background: canvasBackground
        )

        selectedTool = .select
        selectionRect = CGRect(x: 0, y: 0, width: region.width, height: region.height)
        floatingSelection = region
        resetFloatingMetadata()
        floatingSelectionWasPasted = true
        floatingSelectionExpandedCanvas = expanded
        markCanvasDirty()
        return true
    }

    static func readImage(from pasteboard: NSPasteboard) -> CGImage? {
        // 1. Prefer image file URLs copied from Finder first; Finder also places a low-res
        //    file-icon TIFF on the pasteboard which would otherwise shadow the real image.
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            for url in urls where BitmapCanvas.canOpenFile(at: url) {
                if let cgImage = BitmapCanvas.decodeImage(from: url) {
                    return cgImage
                }
            }
            // Non-image files copied from Finder should not paste their Finder icon TIFF.
            return nil
        }

        // 2. Prefer raw PNG, TIFF, or JPEG data to preserve exact pixel dimensions (including Retina screenshots).
        let rawTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        ]
        for type in rawTypes {
            if let data = pasteboard.data(forType: type),
               let cgImage = BitmapCanvas.decodeImage(from: data) {
                return cgImage
            }
        }

        // 3. Fallback to NSImage on the pasteboard.
        if let nsImage = NSImage(pasteboard: pasteboard),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
           BitmapCanvas.isValidSize(width: cgImage.width, height: cgImage.height) {
            return cgImage
        }

        return nil
    }

    // MARK: - File Actions

    func newDocument() {
        guard confirmSaveOrDiscardIfNeeded() else { return }
        cancelInteractionID &+= 1
        clearSelectionState()
        canvas.reset(background: canvasBackground)
        currentFileURL = nil
        hasUnsavedChanges = false
        canvasRevision &+= 1
    }

    func openImage() {
        guard !isPresentingModal else { return }
        guard confirmSaveOrDiscardIfNeeded() else { return }

        isPresentingModal = true
        let panel = NSOpenPanel()
        panel.title = "Open Image"
        panel.allowedContentTypes = BitmapCanvas.supportedOpenTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let response = panel.runModal()
        isPresentingModal = false

        guard response == .OK, let url = panel.url else { return }
        loadImageFile(at: url, presentError: true)
    }

    @discardableResult
    func openImage(at url: URL, presentError: Bool = true) -> Bool {
        // Validate and decode BEFORE prompting the user to save/discard their current work.
        guard let cgImage = BitmapCanvas.decodeImage(from: url) else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open File",
                    message: "“\(url.lastPathComponent)” could not be read as a supported image (max \(BitmapCanvas.maxDimension) × \(BitmapCanvas.maxDimension) px)."
                )
            }
            return false
        }
        guard confirmSaveOrDiscardIfNeeded() else { return false }
        guard canvas.loadImage(cgImage: cgImage) else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open File",
                    message: "“\(url.lastPathComponent)” could not be loaded."
                )
            }
            return false
        }
        cancelInteractionID &+= 1
        clearSelectionState()
        currentFileURL = url
        hasUnsavedChanges = false
        canvasRevision &+= 1
        return true
    }

    @discardableResult
    func openDroppedImage(data: Data, presentError: Bool = true) -> Bool {
        guard let cgImage = BitmapCanvas.decodeImage(from: data) else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open Image",
                    message: "The dropped image could not be read (max \(BitmapCanvas.maxDimension) × \(BitmapCanvas.maxDimension) px)."
                )
            }
            return false
        }
        return openDroppedImage(cgImage: cgImage, presentError: presentError)
    }

    @discardableResult
    func openDroppedImage(cgImage: CGImage, presentError: Bool = true) -> Bool {
        guard BitmapCanvas.isValidSize(width: cgImage.width, height: cgImage.height) else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open Image",
                    message: "The dropped image exceeds the maximum supported size (\(BitmapCanvas.maxDimension) × \(BitmapCanvas.maxDimension) px)."
                )
            }
            return false
        }
        guard confirmSaveOrDiscardIfNeeded() else { return false }
        guard canvas.loadImage(cgImage: cgImage) else {
            if presentError {
                showErrorAlert(title: "Could Not Open Image", message: "The dropped image could not be read.")
            }
            return false
        }
        cancelInteractionID &+= 1
        clearSelectionState()
        currentFileURL = nil
        hasUnsavedChanges = true
        canvasRevision &+= 1
        return true
    }

    func showUnsupportedFileAlert(for url: URL) {
        showErrorAlert(
            title: "Unsupported File",
            message: "“\(url.lastPathComponent)” is not a supported image file."
        )
    }

    @discardableResult
    private func loadImageFile(at url: URL, presentError: Bool) -> Bool {
        if canvas.loadImage(from: url) {
            cancelInteractionID &+= 1
            clearSelectionState()
            currentFileURL = url
            hasUnsavedChanges = false
            canvasRevision &+= 1
            return true
        } else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open File",
                    message: "“\(url.lastPathComponent)” could not be read as a supported image (max \(BitmapCanvas.maxDimension) × \(BitmapCanvas.maxDimension) px)."
                )
            }
            return false
        }
    }

    @discardableResult
    func save() -> Bool {
        if let url = currentFileURL, BitmapCanvas.writableType(for: url) != nil {
            return writeImage(to: url)
        } else {
            return saveAs()
        }
    }

    @discardableResult
    func saveAs() -> Bool {
        guard !isPresentingModal else { return false }
        isPresentingModal = true
        defer { isPresentingModal = false }

        let panel = NSSavePanel()
        panel.title = "Save Image"
        panel.canCreateDirectories = true

        let saveTypes = BitmapCanvas.supportedSaveTypes
        let initialType: UTType
        if let current = currentFileURL, let writable = BitmapCanvas.writableType(for: current) {
            initialType = writable
            panel.nameFieldStringValue = current.lastPathComponent
        } else if let current = currentFileURL {
            initialType = .png
            let base = current.deletingPathExtension().lastPathComponent
            panel.nameFieldStringValue = "\(base).png"
        } else {
            initialType = .png
            panel.nameFieldStringValue = "Untitled.png"
        }
        panel.allowedContentTypes = [initialType]

        let formatAccessory = SaveFormatAccessoryController(
            panel: panel,
            types: saveTypes,
            initialType: initialType
        )
        panel.accessoryView = formatAccessory.view

        let response = withExtendedLifetime(formatAccessory) {
            panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return false }
        return writeImage(to: url)
    }

    /// Prompts Save / Cancel / Don't Save when there are unsaved changes.
    /// Returns `true` if the caller may proceed (saved or discarded), `false` if cancelled.
    func confirmSaveOrDiscardIfNeeded() -> Bool {
        guard hasUnsavedChanges else { return true }
        guard !isPresentingModal else { return false }

        isPresentingModal = true
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(displayFileName)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let discardButton = alert.addButton(withTitle: "Don’t Save")
        discardButton.hasDestructiveAction = true
        discardButton.keyEquivalent = "d"
        discardButton.keyEquivalentModifierMask = .command

        let response = alert.runModal()
        isPresentingModal = false

        switch response {
        case .alertFirstButtonReturn:
            return save()
        case .alertThirdButtonReturn:
            return true
        default:
            return false
        }
    }

    @discardableResult
    func writeImage(to url: URL, presentError: Bool = true) -> Bool {
        let type: UTType
        if url.pathExtension.isEmpty {
            type = .png
        } else if let writable = BitmapCanvas.writableType(for: url) {
            type = writable
        } else {
            if presentError {
                showErrorAlert(
                    title: "Unsupported Format",
                    message: "NotPaint cannot save files with the “.\(url.pathExtension)” extension. Choose PNG, JPEG, TIFF, BMP, GIF, or HEIC."
                )
            }
            return false
        }

        // Composite any floating selection into a temporary copy during encoding so a failed
        // encode or disk write does not prematurely flatten the user's floating selection.
        let overlay: (region: BitmapCanvas.PixelRegion, origin: CGPoint)?
        if let region = floatingSelection, let rect = selectionRect {
            overlay = (region, rect.origin)
        } else {
            overlay = nil
        }

        guard let data = canvas.imageData(for: type, overlay: overlay) else {
            if presentError {
                let formatName = type.preferredFilenameExtension?.uppercased() ?? "image"
                showErrorAlert(title: "Save Failed", message: "Could not encode the canvas as \(formatName) data.")
            }
            return false
        }

        do {
            try data.write(to: url, options: .atomic)
            commitSelectionIfNeeded()
            currentFileURL = url
            hasUnsavedChanges = false
            return true
        } catch {
            if presentError {
                showErrorAlert(title: "Save Failed", message: error.localizedDescription)
            }
            return false
        }
    }

    private func showErrorAlert(title: String, message: String) {
        guard !isPresentingModal else { return }
        isPresentingModal = true
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "OK")
        alert.runModal()
        isPresentingModal = false
    }
}

/// Format picker accessory view for `NSSavePanel` so users can choose PNG/JPEG/TIFF/BMP/GIF/HEIC
/// directly without manually typing file extensions.
@MainActor
private final class SaveFormatAccessoryController: NSObject {
    weak var panel: NSSavePanel?
    let types: [UTType]
    let view: NSView
    private let popup: NSPopUpButton

    init(panel: NSSavePanel, types: [UTType], initialType: UTType) {
        self.panel = panel
        self.types = types
        self.popup = NSPopUpButton(frame: .zero, pullsDown: false)

        let label = NSTextField(labelWithString: "Format:")
        label.font = .systemFont(ofSize: NSFont.systemFontSize)

        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 38))
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        self.view = container

        super.init()

        for type in types {
            popup.addItem(withTitle: Self.displayName(for: type))
        }
        if let index = types.firstIndex(of: initialType) {
            popup.selectItem(at: index)
        }
        popup.target = self
        popup.action = #selector(formatChanged(_:))
    }

    @objc private func formatChanged(_ sender: NSPopUpButton) {
        guard let panel else { return }
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < types.count else { return }
        let selectedType = types[idx]
        panel.allowedContentTypes = [selectedType]
        if let ext = selectedType.preferredFilenameExtension {
            let currentName = panel.nameFieldStringValue
            let base = (currentName as NSString).deletingPathExtension
            let cleanBase = base.isEmpty ? "Untitled" : base
            panel.nameFieldStringValue = "\(cleanBase).\(ext)"
        }
    }

    private static func displayName(for type: UTType) -> String {
        switch type {
        case .png: return "PNG (Lossless, Transparency)"
        case .jpeg: return "JPEG"
        case .tiff: return "TIFF"
        case .bmp: return "BMP"
        case .gif: return "GIF"
        case .heic: return "HEIC"
        default: return type.preferredFilenameExtension?.uppercased() ?? type.identifier
        }
    }
}
