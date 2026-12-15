import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotPaint

/// Selection and edit flows on the document. These avoid setters that write to UserDefaults
/// (colors, brush size, background) so running tests never changes the user's preferences.
final class PaintDocumentTests: XCTestCase {
    private var doc: PaintDocument!

    override func setUp() {
        doc = PaintDocument()
        doc.canvas.reset(width: 10, height: 10, background: .white)
        doc.hasUnsavedChanges = false
    }

    private func mark(_ x: Int, _ y: Int) {
        doc.canvas.fillSolid(CGRect(x: x, y: y, width: 1, height: 1), .black)
    }

    func testMovingASelectionAndCommitting() {
        mark(1, 1)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 3, height: 3)
        doc.liftSelectionIfNeeded()
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertEqual(doc.canvas.rgba(1, 1), white, "lifting should clear the source area")

        doc.selectionRect!.origin = CGPoint(x: 5, y: 5)
        doc.commitSelectionIfNeeded()
        XCTAssertNil(doc.selectionRect)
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
