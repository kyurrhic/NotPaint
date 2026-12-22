import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotPaint

@MainActor
final class PaintDocumentTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var doc: PaintDocument!

    override func setUp() {
        suiteName = "NotPaintTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        doc = PaintDocument(defaults: defaults)
        doc.canvas.reset(width: 10, height: 10, background: .white)
        doc.hasUnsavedChanges = false
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        doc = nil
    }

    private func mark(_ x: Int, _ y: Int) {
        doc.canvas.fillSolid(CGRect(x: x, y: y, width: 1, height: 1), .black)
    }

    func testMovingASelectionAndCommitting() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertNotNil(doc.floatingSelectionImage)
        XCTAssertEqual(doc.canvas.rgba(1, 1), white, "lifting should clear the source area")

        doc.selectionRect!.origin = CGPoint(x: 5, y: 5)
        doc.commitSelectionIfNeeded()
        XCTAssertNil(doc.selectionRect)
        XCTAssertNil(doc.floatingSelectionImage)
        XCTAssertEqual(doc.canvas.rgba(6, 6), black)
        XCTAssertTrue(doc.hasUnsavedChanges)
    }

    func testUndoAfterMoveRestoresOriginal() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        doc.selectionRect!.origin = CGPoint(x: 5, y: 5)
        doc.commitSelectionIfNeeded()

        doc.undo()
        XCTAssertEqual(doc.canvas.rgba(1, 1), black)
        XCTAssertEqual(doc.canvas.rgba(6, 6), white)
    }

    func testUndoAndRedoBeforeCommittingMovedSelectionPreservesMovedPixels() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        doc.selectionRect!.origin = CGPoint(x: 5, y: 5)

        // Undo while still floating restores original canvas.
        doc.undo()
        XCTAssertNil(doc.floatingSelection)
        XCTAssertEqual(doc.canvas.rgba(1, 1), black)
        XCTAssertEqual(doc.canvas.rgba(6, 6), white)

        // Redo restores the moved pixels instead of an empty hole.
        doc.redo()
        XCTAssertEqual(doc.canvas.rgba(1, 1), white)
        XCTAssertEqual(doc.canvas.rgba(6, 6), black)
    }

    func testUndoAndRedoPastedSelectionPreservesPastedPixels() throws {
        let stamp = BitmapCanvas(width: 2, height: 2, background: .black)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setData(try XCTUnwrap(stamp.pngData()), forType: .png)

        XCTAssertTrue(doc.pasteImage(from: pb))
        XCTAssertNotNil(doc.floatingSelection)

        doc.undo()
        XCTAssertNil(doc.floatingSelection)
        XCTAssertEqual(doc.canvas.rgba(0, 0), white)

        doc.redo()
        XCTAssertEqual(doc.canvas.rgba(0, 0), black)
    }

    func testDeletingFreshlyPastedSelectionLeavesNoPhantomUndo() throws {
        let stamp = BitmapCanvas(width: 2, height: 2, background: .black)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setData(try XCTUnwrap(stamp.pngData()), forType: .png)

        XCTAssertTrue(doc.pasteImage(from: pb))
        doc.deleteSelection()
        XCTAssertFalse(doc.hasSelection)
        XCTAssertFalse(doc.canUndo)
    }

    func testInvertOnFloatingSelectionHasOwnUndoAndRedoStep() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()

        doc.invertColors()
        XCTAssertNotNil(doc.floatingSelection)
        // Pixel (1,1) inside the 3x3 floating region was black, now white.
        XCTAssertEqual(Array(doc.floatingSelection!.pixels[(1 * 3 + 1) * 4 ..< (1 * 3 + 1) * 4 + 4]), white)

        // First undo reverts only the invert, keeping the selection floating.
        doc.undo()
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertEqual(Array(doc.floatingSelection!.pixels[(1 * 3 + 1) * 4 ..< (1 * 3 + 1) * 4 + 4]), black)

        // Redo reapplies the invert on the floating selection.
        doc.redo()
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertEqual(Array(doc.floatingSelection!.pixels[(1 * 3 + 1) * 4 ..< (1 * 3 + 1) * 4 + 4]), white)
    }

    func testClearCanvasWithFloatingSelectionRestoresPixelsOnUndo() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        doc.selectionRect!.origin = CGPoint(x: 4, y: 4)

        doc.clearCanvas()
        XCTAssertEqual(doc.canvas.rgba(5, 5), white)

        doc.undo()
        XCTAssertEqual(doc.canvas.rgba(5, 5), black)
    }

    func testCropOffCanvasDoesNotDestroyFloatingSelection() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        doc.selectionRect!.origin = CGPoint(x: 50, y: 50)

        doc.cropToSelection()
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertEqual(doc.canvasWidth, 10)
        XCTAssertEqual(doc.canvasHeight, 10)
    }

    func testDeleteSelectionFillsWithBackgroundAndUndoes() {
        mark(2, 2)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 5, height: 5)
        doc.deleteSelection()
        XCTAssertEqual(doc.canvas.rgba(2, 2), white)
        doc.undo()
        XCTAssertEqual(doc.canvas.rgba(2, 2), black)
    }

    func testCropToSelection() {
        mark(4, 4)
        doc.selectionRect = CGRect(x: 4, y: 4, width: 2, height: 3)
        doc.cropToSelection()
        XCTAssertEqual(doc.canvasWidth, 2)
        XCTAssertEqual(doc.canvasHeight, 3)
        XCTAssertEqual(doc.canvas.rgba(0, 0), black)
    }

    func testSelectAllCoversCanvas() {
        doc.selectAll()
        XCTAssertEqual(doc.selectionRect, CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(doc.selectedTool, .select)
    }

    func testSwitchingToolCommitsFloatingSelection() {
        mark(0, 0)
        doc.selectedTool = .select
        doc.selectionRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        doc.liftSelectionIfNeeded()
        doc.selectionRect!.origin = CGPoint(x: 9, y: 9)
        doc.selectedTool = .pencil
        XCTAssertNil(doc.floatingSelection)
        XCTAssertEqual(doc.canvas.rgba(9, 9), black)
    }

    func testSameSizeResizeDoesNotCommitSelection() {
        mark(0, 0)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        doc.resizeCanvas(width: 10, height: 10)
        XCTAssertNotNil(doc.floatingSelection)
    }

    func testFlipWithoutSelectionFlipsCanvas() {
        mark(0, 0)
        doc.flipHorizontal()
        XCTAssertEqual(doc.canvas.rgba(9, 0), black)
    }

    func testZoomStepsAndClamping() {
        doc.setZoom(100)
        XCTAssertEqual(doc.zoomScale, PaintDocument.maxZoom)
        doc.setZoom(1)
        doc.zoomIn()
        XCTAssertEqual(doc.zoomScale, 2)
        doc.zoomOut()
        doc.zoomOut()
        XCTAssertEqual(doc.zoomScale, 0.5)
    }

    func testOpenJPGFileAndSavePreservesJPEGFormat() throws {
        let source = BitmapCanvas(width: 6, height: 4, background: .white)
        source.fillSolid(CGRect(x: 0, y: 0, width: 6, height: 4), .black)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-doc-\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(source.imageData(for: .jpeg)).write(to: url)

        XCTAssertTrue(doc.openImage(at: url, presentError: false))
        XCTAssertEqual(doc.currentFileURL, url)
        XCTAssertFalse(doc.hasUnsavedChanges)
        XCTAssertEqual(doc.canvasWidth, 6)
        XCTAssertEqual(doc.canvasHeight, 4)

        doc.canvas.fillSolid(CGRect(x: 0, y: 0, width: 6, height: 4), .white)
        doc.markCanvasDirty()
        XCTAssertTrue(doc.save())
        XCTAssertFalse(doc.hasUnsavedChanges)

        let savedSource = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(savedSource) as String?, UTType.jpeg.identifier)
    }

    func testWriteImageRejectsUnsupportedExtensionAndPreservesFloatingSelection() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-bad-\(UUID()).webp")
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertFalse(doc.writeImage(to: url, presentError: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(doc.floatingSelection)
    }

    func testReadImageFromPasteboardPrefersFinderFileURLOverIconTIFF() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-pb-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Real file is 12x8; simulated Finder icon TIFF is 2x2.
        let realCanvas = BitmapCanvas(width: 12, height: 8, background: .black)
        let fileURL = dir.appendingPathComponent("real.png")
        try XCTUnwrap(realCanvas.pngData()).write(to: fileURL)

        let iconCanvas = BitmapCanvas(width: 2, height: 2, background: .white)
        let iconTIFF = try XCTUnwrap(iconCanvas.imageData(for: .tiff))

        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.writeObjects([fileURL as NSURL])
        pb.setData(iconTIFF, forType: .tiff)

        let decoded = try XCTUnwrap(PaintDocument.readImage(from: pb))
        XCTAssertEqual(decoded.width, 12)
        XCTAssertEqual(decoded.height, 8)
    }

    func testOpenDroppedImageDataUpdatesCanvasAndMarksDirty() throws {
        let source = BitmapCanvas(width: 7, height: 5, background: .white)
        let jpegData = try XCTUnwrap(source.imageData(for: .jpeg))

        doc.currentFileURL = URL(fileURLWithPath: "/tmp/previous.png")
        doc.hasUnsavedChanges = false

        XCTAssertTrue(doc.openDroppedImage(data: jpegData, presentError: false))
        XCTAssertNil(doc.currentFileURL)
        XCTAssertTrue(doc.hasUnsavedChanges)
        XCTAssertEqual(doc.canvasWidth, 7)
        XCTAssertEqual(doc.canvasHeight, 5)
    }

    func testDragAcceptanceChecksImageFilesAndRawImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-drag-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let jpgURL = dir.appendingPathComponent("photo.jpg")
        let txtURL = dir.appendingPathComponent("notes.txt")
        try Data().write(to: jpgURL)
        try Data("hello".utf8).write(to: txtURL)

        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        pb.clearContents()
        pb.writeObjects([jpgURL as NSURL])
        XCTAssertTrue(CanvasWorkspaceView.canAcceptDrag(from: pb))

        pb.clearContents()
        pb.writeObjects([txtURL as NSURL])
        XCTAssertFalse(CanvasWorkspaceView.canAcceptDrag(from: pb))

        pb.clearContents()
        pb.setData(try XCTUnwrap(BitmapCanvas(width: 2, height: 2).pngData()), forType: .png)
        XCTAssertTrue(CanvasWorkspaceView.canAcceptDrag(from: pb))

        pb.clearContents()
        pb.setString("just text", forType: .string)
        XCTAssertFalse(CanvasWorkspaceView.canAcceptDrag(from: pb))
    }
}
