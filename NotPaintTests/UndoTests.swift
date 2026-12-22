import AppKit
import XCTest
@testable import NotPaint

final class UndoTests: XCTestCase {

    func testUndoRedoRestoresExactPixels() {
        let canvas = BitmapCanvas(width: 20, height: 20)
        let blank = canvas.allPixels

        canvas.pushUndoSnapshot()
        canvas.fillSolid(CGRect(x: 2, y: 2, width: 3, height: 3), .black)
        let afterFirst = canvas.allPixels

        canvas.pushUndoSnapshot()
        canvas.fillSolid(CGRect(x: 10, y: 10, width: 5, height: 5), red)
        let afterSecond = canvas.allPixels

        XCTAssertTrue(canvas.undo())
        XCTAssertEqual(canvas.allPixels, afterFirst)
        XCTAssertTrue(canvas.undo())
        XCTAssertEqual(canvas.allPixels, blank)
        XCTAssertFalse(canvas.undo())

        XCTAssertTrue(canvas.redo())
        XCTAssertEqual(canvas.allPixels, afterFirst)
        XCTAssertTrue(canvas.redo())
        XCTAssertEqual(canvas.allPixels, afterSecond)
        XCTAssertFalse(canvas.redo())
    }

    func testNewActionClearsRedo() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.pushUndoSnapshot()
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 1), .black)
        canvas.undo()
        XCTAssertTrue(canvas.canRedo)
        canvas.pushUndoSnapshot()
        XCTAssertFalse(canvas.canRedo)
    }

    func testUndoAcrossSizeChanges() {
        let canvas = BitmapCanvas(width: 10, height: 10)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 2, height: 2), .black)
        let before = canvas.allPixels

        XCTAssertTrue(canvas.crop(to: CGRect(x: 0, y: 0, width: 4, height: 3)))
        canvas.pushUndoSnapshot()
        canvas.expandIfNeeded(minWidth: 30, minHeight: 30)

        canvas.undo()
        XCTAssertEqual(canvas.width, 4)
        canvas.undo()
        XCTAssertEqual(canvas.width, 10)
        XCTAssertEqual(canvas.allPixels, before)

        canvas.redo()
        canvas.redo()
        XCTAssertEqual(canvas.width, 30)
        XCTAssertEqual(canvas.rgba(1, 1), black)
    }

    func testUndoLevelsAreCapped() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        for i in 0..<(BitmapCanvas.maxUndoLevels + 10) {
            canvas.pushUndoSnapshot()
            canvas.fillSolid(CGRect(x: i % 4, y: 0, width: 1, height: 1), i.isMultiple(of: 2) ? .black : .white)
        }
        var count = 0
        while canvas.undo() { count += 1 }
        XCTAssertEqual(count, BitmapCanvas.maxUndoLevels)
    }

    /// The point of the diff-based history: a small stroke on a big canvas must not
    /// keep a full copy of the canvas per undo step.
    func testSmallEditsOnLargeCanvasStoreOnlyTheChangedArea() {
        let canvas = BitmapCanvas(width: 2000, height: 2000)  // 16 MB per full copy
        for i in 0..<20 {
            canvas.pushUndoSnapshot()
            canvas.fillSolid(CGRect(x: i * 10, y: 100, width: 5, height: 5), .black)
        }
        // 19 compacted steps of ~5×5 px plus one pending full copy.
        XCTAssertLessThan(canvas.history.byteCount, 2000 * 2000 * 4 + 64 * 1024)

        // ...and undo still restores everything.
        while canvas.undo() {}
        XCTAssertEqual(canvas.rgba(5, 100), white)
    }

    func testByteBudgetDropsOldestStepsButKeepsNewest() {
        var history = PixelUndoHistory(maxLevels: 30, byteBudget: 100)
        var width = 4, height = 4
        var pixels = [UInt8](repeating: 255, count: 64)  // 64 bytes per full copy

        for i in 0..<5 {
            history.record(width: width, height: height, pixels: pixels)
            pixels[i * 4] = 0  // change one pixel
        }
        XCTAssertLessThanOrEqual(history.byteCount, 100)
        XCTAssertTrue(history.canUndo)

        // Huge single step above budget is still kept so the latest action can be undone.
        var tiny = PixelUndoHistory(maxLevels: 30, byteBudget: 10)
        tiny.record(width: width, height: height, pixels: pixels)
        XCTAssertEqual(tiny.undoStack.count, 1)
        XCTAssertTrue(tiny.undo(width: &width, height: &height, pixels: &pixels))
    }

    func testStepWithNoChangeStillUndoes() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.pushUndoSnapshot()
        canvas.pushUndoSnapshot()
        XCTAssertTrue(canvas.undo())
        XCTAssertTrue(canvas.undo())
        XCTAssertFalse(canvas.undo())
    }

    func testDiffBounds() {
        let a = [UInt8](repeating: 0, count: 5 * 4 * 4)
        var b = a
        XCTAssertNil(PixelUndoHistory.diffBounds(a, b, width: 5, height: 4))
        b[(1 * 5 + 1) * 4] = 9  // (1,1)
        b[(2 * 5 + 3) * 4 + 3] = 9  // (3,2) alpha byte
        let r = PixelUndoHistory.diffBounds(a, b, width: 5, height: 4)
        XCTAssertEqual(r?.x, 1)
        XCTAssertEqual(r?.y, 1)
        XCTAssertEqual(r?.width, 3)
        XCTAssertEqual(r?.height, 2)
    }

    func testResetAndLoadClearHistory() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.pushUndoSnapshot()
        canvas.reset(width: 4, height: 4)
        XCTAssertFalse(canvas.canUndo)
    }

    func testOversizedPendingSnapshotDoesNotEvictOlderCompactedPatches() {
        // Canvas is 64 bytes (> budget of 40 bytes), but each edit only changes 1 pixel (4 bytes).
        var history = PixelUndoHistory(maxLevels: 30, byteBudget: 40)
        var width = 4, height = 4
        var pixels = [UInt8](repeating: 255, count: 64)

        for i in 0..<5 {
            history.record(width: width, height: height, pixels: pixels)
            pixels[i * 4] = UInt8(i)
            history.compactLatest(width: width, height: height, pixels: pixels)
        }
        // All 5 compacted 4-byte patches (20 bytes total) should survive within the 40-byte budget.
        XCTAssertEqual(history.undoStack.count, 5)
        XCTAssertEqual(history.byteCount, 20)

        var stepsUndone = 0
        while history.undo(width: &width, height: &height, pixels: &pixels) {
            stepsUndone += 1
        }
        XCTAssertEqual(stepsUndone, 5)
    }

    func testDiffBoundsHandlesZeroDimensionsSafely() {
        XCTAssertNil(PixelUndoHistory.diffBounds([], [], width: 0, height: 0))
    }
}
