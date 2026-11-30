import AppKit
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
}
