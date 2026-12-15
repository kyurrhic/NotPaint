import AppKit
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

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
    var floatingSelection: BitmapCanvas.PixelRegion? = nil

    var hasSelection: Bool { selectionRect != nil }

    var primaryColor: NSColor {
        didSet { Self.saveColor(primaryColor, forKey: DefaultsKey.primaryColor) }
    }

    var secondaryColor: NSColor {
        didSet { Self.saveColor(secondaryColor, forKey: DefaultsKey.secondaryColor) }
    }

    var brushSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(brushSize), forKey: DefaultsKey.brushSize) }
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
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.stabilizerLevel)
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
        didSet { UserDefaults.standard.set(shapeFillMode.rawValue, forKey: DefaultsKey.shapeFillMode) }
    }

    var canvasBackground: CanvasBackground {
        didSet {
            UserDefaults.standard.set(canvasBackground.rawValue, forKey: DefaultsKey.canvasBackground)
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

    // View options (classic MSPaint)
    var zoomScale: CGFloat = 1.0
    var showRulers: Bool = false
    var showGridlines: Bool = false
    var showStatusBar: Bool = true
    var showToolbar: Bool = true
    var zoomToFitRequestID: Int = 0

    static let minZoom: CGFloat = 0.125
    static let maxZoom: CGFloat = 8.0
    static let zoomSteps: [CGFloat] = [0.125, 0.25, 0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0]

    func zoomToFit() {
        zoomToFitRequestID &+= 1
    }

    /// Incremented whenever the bitmap pixels or dimensions change so SwiftUI/NSView refreshes.
    var canvasRevision: Int = 0

    init() {
        let defaults = UserDefaults.standard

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

        self.primaryColor = Self.loadColor(forKey: DefaultsKey.primaryColor) ?? .black
        self.secondaryColor = Self.loadColor(forKey: DefaultsKey.secondaryColor) ?? .white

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

    private static func saveColor(_ color: NSColor, forKey key: String) {
        let srgb = color.usingColorSpace(.sRGB) ?? .black
        let components: [Double] = [
            Double(srgb.redComponent),
            Double(srgb.greenComponent),
            Double(srgb.blueComponent),
        ]
        UserDefaults.standard.set(components, forKey: key)
    }

    private static func loadColor(forKey key: String) -> NSColor? {
        guard let components = UserDefaults.standard.array(forKey: key) as? [Double],
              components.count == 3 else {
            return nil
        }
        return NSColor(
            srgbRed: CGFloat(components[0]),
            green: CGFloat(components[1]),
            blue: CGFloat(components[2]),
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
        return canvas.canUndo
    }

    var canRedo: Bool {
        _ = canvasRevision
        return canvas.canRedo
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

    // MARK: - Selection, Inversion & Edit Actions

    func commitSelectionIfNeeded() {
        if let region = floatingSelection, let rect = selectionRect {
            canvas.stampRegion(region, at: rect.origin)
            floatingSelection = nil
            selectionRect = nil
            markCanvasDirty()
        } else if selectionRect != nil {
            selectionRect = nil
            notifyCanvasUpdated()
        }
    }

    func liftSelectionIfNeeded() {
        guard floatingSelection == nil, let rect = selectionRect else { return }
        guard let region = canvas.extractRegion(rect) else { return }
        canvas.pushUndoSnapshot()
        canvas.fillRect(rect, with: canvasBackground)
        floatingSelection = region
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
            // Canvas already had the area cleared when lifted.
            floatingSelection = nil
            selectionRect = nil
            markCanvasDirty()
        } else {
            canvas.pushUndoSnapshot()
            canvas.fillRect(rect, with: canvasBackground)
            selectionRect = nil
            markCanvasDirty()
        }
    }

    /// Resizes the canvas from the bottom-right, keeping the top-left fixed (like dragging
    /// Paint's canvas handles). Any selection is committed first.
    func resizeCanvas(width: Int, height: Int) {
        commitSelectionIfNeeded()
        if canvas.resize(toWidth: width, height: height, background: canvasBackground) {
            markCanvasDirty()
        }
    }

    func cropToSelection() {
        guard let rect = selectionRect else { return }
        if let region = floatingSelection {
            canvas.stampRegion(region, at: rect.origin)
            floatingSelection = nil
        }
        if canvas.crop(to: rect) {
            selectionRect = nil
            markCanvasDirty()
        }
    }

    func invertColors() {
        if var region = floatingSelection {
            BitmapCanvas.invertColors(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            canvas.invertColors(in: rect)
            markCanvasDirty()
        } else {
            canvas.invertColors()
            markCanvasDirty()
        }
    }

    func flipHorizontal() {
        if var region = floatingSelection {
            BitmapCanvas.flipHorizontal(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            canvas.flipHorizontal(in: rect)
            markCanvasDirty()
        } else {
            canvas.flipHorizontal()
            markCanvasDirty()
        }
    }

    func flipVertical() {
        if var region = floatingSelection {
            BitmapCanvas.flipVertical(in: &region)
            floatingSelection = region
            markCanvasDirty()
        } else if let rect = selectionRect {
            canvas.flipVertical(in: rect)
            markCanvasDirty()
        } else {
            canvas.flipVertical()
            markCanvasDirty()
        }
    }

    func undo() {
        if floatingSelection != nil {
            floatingSelection = nil
            selectionRect = nil
        } else {
            selectionRect = nil
        }
        if canvas.undo() {
            hasUnsavedChanges = true
            canvasRevision &+= 1
        }
    }

    func redo() {
        selectionRect = nil
        floatingSelection = nil
        if canvas.redo() {
            hasUnsavedChanges = true
            canvasRevision &+= 1
        }
    }

    func clearCanvas() {
        selectionRect = nil
        floatingSelection = nil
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
        } else if let rect = selectionRect, let region = canvas.extractRegion(rect) {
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
        guard let cgImage = readImageFromPasteboard(),
              let region = canvas.region(from: cgImage, background: .transparent) else { return }

        commitSelectionIfNeeded()
        canvas.pushUndoSnapshot()
        canvas.expandIfNeeded(minWidth: region.width, minHeight: region.height, background: canvasBackground)

        selectedTool = .select
        selectionRect = CGRect(x: 0, y: 0, width: region.width, height: region.height)
        floatingSelection = region
        markCanvasDirty()
    }

    private func readImageFromPasteboard() -> CGImage? {
        let pasteboard = NSPasteboard.general

        // 1. Prefer raw PNG, TIFF, or JPEG data to preserve exact pixel dimensions (including Retina screenshots).
        let rawTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        ]
        for type in rawTypes {
            if let data = pasteboard.data(forType: type),
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               let cgImage = BitmapCanvas.decodeOrientedCGImage(from: source) {
                return cgImage
            }
        }

        // 2. Fallback to NSImage on the pasteboard.
        if let nsImage = NSImage(pasteboard: pasteboard),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cgImage
        }

        // 3. Support image files copied from Finder.
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            for url in urls {
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let cgImage = BitmapCanvas.decodeOrientedCGImage(from: source) {
                    return cgImage
                }
            }
        }

        return nil
    }

    // MARK: - File Actions

    func newDocument() {
        guard confirmSaveOrDiscardIfNeeded() else { return }
        selectionRect = nil
        floatingSelection = nil
        canvas.reset(background: canvasBackground)
        currentFileURL = nil
        hasUnsavedChanges = false
        canvasRevision &+= 1
    }

    func openImage() {
        guard confirmSaveOrDiscardIfNeeded() else { return }

        let panel = NSOpenPanel()
        panel.title = "Open Image"
        panel.allowedContentTypes = BitmapCanvas.supportedOpenTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadImageFile(at: url, presentError: true)
    }

    @discardableResult
    func openImage(at url: URL, presentError: Bool = true) -> Bool {
        guard confirmSaveOrDiscardIfNeeded() else { return false }
        return loadImageFile(at: url, presentError: presentError)
    }

    @discardableResult
    func openDroppedImage(data: Data, presentError: Bool = true) -> Bool {
        guard confirmSaveOrDiscardIfNeeded() else { return false }
        guard canvas.loadImage(from: data) else {
            if presentError {
                showErrorAlert(title: "Could Not Open Image", message: "The dropped image could not be read.")
            }
            return false
        }
        selectionRect = nil
        floatingSelection = nil
        currentFileURL = nil
        hasUnsavedChanges = true
        canvasRevision &+= 1
        return true
    }

    @discardableResult
    func openDroppedImage(cgImage: CGImage, presentError: Bool = true) -> Bool {
        guard confirmSaveOrDiscardIfNeeded() else { return false }
        guard canvas.loadImage(cgImage: cgImage) else {
            if presentError {
                showErrorAlert(title: "Could Not Open Image", message: "The dropped image could not be read.")
            }
            return false
        }
        selectionRect = nil
        floatingSelection = nil
        currentFileURL = nil
        hasUnsavedChanges = true
        canvasRevision &+= 1
        return true
    }

    @discardableResult
    private func loadImageFile(at url: URL, presentError: Bool) -> Bool {
        if canvas.loadImage(from: url) {
            selectionRect = nil
            floatingSelection = nil
            currentFileURL = url
            hasUnsavedChanges = false
            canvasRevision &+= 1
            return true
        } else {
            if presentError {
                showErrorAlert(
                    title: "Could Not Open File",
                    message: "“\(url.lastPathComponent)” could not be read as a supported image."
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
        let panel = NSSavePanel()
        panel.title = "Save Image"
        panel.allowedContentTypes = BitmapCanvas.supportedSaveTypes
        if let current = currentFileURL {
            if BitmapCanvas.writableType(for: current) != nil {
                panel.nameFieldStringValue = current.lastPathComponent
            } else {
                let base = current.deletingPathExtension().lastPathComponent
                panel.nameFieldStringValue = "\(base).png"
            }
        } else {
            panel.nameFieldStringValue = "Untitled.png"
        }
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return writeImage(to: url)
    }

    /// Prompts Save / Cancel / Don't Save when there are unsaved changes.
    /// Returns `true` if the caller may proceed (saved or discarded), `false` if cancelled.
    func confirmSaveOrDiscardIfNeeded() -> Bool {
        guard hasUnsavedChanges else { return true }

        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(displayFileName)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save")

        switch alert.runModal() {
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
        commitSelectionIfNeeded()
        let type = BitmapCanvas.writableType(for: url) ?? .png
        guard let data = canvas.imageData(for: type) else {
            if presentError {
                let formatName = type.preferredFilenameExtension?.uppercased() ?? "image"
                showErrorAlert(title: "Save Failed", message: "Could not encode the canvas as \(formatName) data.")
            }
            return false
        }

        do {
            try data.write(to: url, options: .atomic)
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
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
