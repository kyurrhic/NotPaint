import AppKit
import XCTest
@testable import NotPaint

final class ToolTests: XCTestCase {
    func testShiftSnapsLinesTo45Degrees() {
        let end = ShapeTool.constrain(.line, from: .zero, to: CGPoint(x: 10, y: 1), shift: true)
        XCTAssertEqual(end.y, 0, accuracy: 0.0001)
        let diagonal = ShapeTool.constrain(.line, from: .zero, to: CGPoint(x: 10, y: 9), shift: true)
        XCTAssertEqual(diagonal.x, diagonal.y, accuracy: 0.0001)
    }

    func testShiftMakesSquaresInEveryDirection() {
        let end = ShapeTool.constrain(.rectangle, from: .zero, to: CGPoint(x: -3, y: 8), shift: true)
        XCTAssertEqual(end, CGPoint(x: -8, y: 8))
    }

    func testNoShiftLeavesPointAlone() {
        let p = CGPoint(x: 3, y: 7)
        XCTAssertEqual(ShapeTool.constrain(.ellipse, from: .zero, to: p, shift: false), p)
    }

    func testRectFromAnyTwoCorners() {
        XCTAssertEqual(ShapeTool.rect(CGPoint(x: 5, y: 1), CGPoint(x: 2, y: 4)), CGRect(x: 2, y: 1, width: 3, height: 3))
    }

    func testNudgeLiftsAndMovesSelection() {
        let doc = PaintDocument()
        doc.canvas.reset(width: 10, height: 10)
        doc.canvas.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 1), .black)
        doc.selectionRect = CGRect(x: 0, y: 0, width: 2, height: 2)
        doc.nudgeSelection(dx: 3, dy: 1)
        XCTAssertNotNil(doc.floatingSelection)
        XCTAssertEqual(doc.selectionRect?.origin, CGPoint(x: 3, y: 1))
        doc.commitSelectionIfNeeded()
        XCTAssertEqual(doc.canvas.rgba(3, 1), black)
        XCTAssertEqual(doc.canvas.rgba(0, 0), white)
    }
}
