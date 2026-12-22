import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotPaint

final class BitmapCanvasTests: XCTestCase {

    // MARK: - Backgrounds & colors

    func testBackgroundsFillCanvas() {
        XCTAssertEqual(BitmapCanvas(width: 4, height: 4, background: .white).rgba(2, 2), white)
        XCTAssertEqual(BitmapCanvas(width: 4, height: 4, background: .black).rgba(2, 2), black)
        XCTAssertEqual(BitmapCanvas(width: 4, height: 4, background: .transparent).rgba(2, 2), clear)
    }

    func testPaletteColorsRoundTripExactly() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        for swatch in PaletteColor.classicRow1 + PaletteColor.classicRow2 {
            canvas.fillSolid(CGRect(x: 0, y: 0, width: 4, height: 4), swatch.nsColor)
            XCTAssertEqual(srgbBytes(canvas.colorAt(x: 1, y: 1)), srgbBytes(swatch.nsColor), swatch.name)
        }
    }

    func testEyedropperUndoesPremultipliedAlpha() {
        let canvas = BitmapCanvas(width: 4, height: 4, background: .transparent)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 4, height: 4), red.withAlphaComponent(0.5))
        XCTAssertEqual(srgbBytes(canvas.colorAt(x: 1, y: 1)), [255, 0, 0])
    }

    func testEyedropperReturnsNilOnFullyTransparentPixel() {
        XCTAssertNil(BitmapCanvas(width: 2, height: 2, background: .transparent).colorAt(x: 0, y: 0))
    }

    // MARK: - Drawing

    func testDrawDotIsCrispAtOnePixel() {
        let canvas = BitmapCanvas(width: 5, height: 5)
        canvas.paintDot(at: CGPoint(x: 2.5, y: 2.5), ink: .color(.black), size: 1)
        XCTAssertEqual(canvas.rgba(2, 2), black)
        XCTAssertEqual(canvas.rgba(1, 2), white)
        XCTAssertEqual(canvas.rgba(2, 1), white)
    }

    func testRowZeroIsTheTopOfTheImage() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 4, height: 1), .black)
        XCTAssertEqual(canvas.rgba(0, 0), black)
        XCTAssertEqual(canvas.rgba(0, 3), white)
    }

    func testEraserOnTransparentCanvasClearsPixels() {
        let canvas = BitmapCanvas(width: 8, height: 8, background: .transparent)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 8, height: 8), .black)
        canvas.paintDot(at: CGPoint(x: 4, y: 4), ink: .eraser(for: .transparent), size: 4)
        XCTAssertEqual(canvas.rgba(4, 4), clear)
        XCTAssertEqual(canvas.rgba(0, 0), black)
    }

    func testEraserOnWhiteCanvasPaintsWhite() {
        let canvas = BitmapCanvas(width: 8, height: 8)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 8, height: 8), .black)
        canvas.paintSegment(from: CGPoint(x: 0, y: 4), to: CGPoint(x: 8, y: 4), ink: .eraser(for: .white), lineWidth: 2)
        XCTAssertEqual(canvas.rgba(4, 4), white)
        XCTAssertEqual(canvas.rgba(4, 0), black)
    }

    func testShapeOutlineLeavesInteriorAndFillModesWork() {
        let canvas = BitmapCanvas(width: 12, height: 12)
        canvas.drawEllipse(in: CGRect(x: 1, y: 1, width: 10, height: 10), strokeColor: .black,
                           fillColor: red, lineWidth: 1, fillMode: .outline)
        XCTAssertEqual(canvas.rgba(6, 6), white)
        canvas.drawEllipse(in: CGRect(x: 1, y: 1, width: 10, height: 10), strokeColor: .black,
                           fillColor: red, lineWidth: 1, fillMode: .fillAndOutline)
        XCTAssertEqual(canvas.rgba(6, 6), [255, 0, 0, 255])
        canvas.drawRectangle(in: CGRect(x: 1, y: 1, width: 10, height: 10), strokeColor: .black,
                             fillColor: red, lineWidth: 1, fillMode: .invertedFillAndOutline)
        XCTAssertEqual(canvas.rgba(6, 6), black)
    }

    func testDegenerateShapeDrawsNothing() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.drawRectangle(in: CGRect(x: 2, y: 2, width: 0, height: 0), strokeColor: .black,
                             fillColor: .black, lineWidth: 1, fillMode: .solidFill)
        XCTAssertEqual(canvas.allPixels, BitmapCanvas(width: 4, height: 4).allPixels)
    }

    // MARK: - Flood fill

    func testFloodFillStaysInsideBoundary() {
        let canvas = BitmapCanvas(width: 10, height: 10)
        // Black ring around (2...7, 2...7)
        canvas.drawRectangle(in: CGRect(x: 2, y: 2, width: 6, height: 6), strokeColor: .black,
                             fillColor: .white, lineWidth: 1, fillMode: .outline)
        XCTAssertTrue(canvas.floodFill(atX: 5, y: 5, with: red))
        XCTAssertEqual(canvas.rgba(5, 5), [255, 0, 0, 255])
        XCTAssertEqual(canvas.rgba(0, 0), white, "fill leaked outside the ring")
    }

    func testFloodFillWithSameColorIsANoOp() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        XCTAssertFalse(canvas.floodFill(atX: 0, y: 0, with: .white))
        XCTAssertFalse(canvas.canUndo)
    }

    func testFloodFillOutOfBoundsIsIgnored() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        XCTAssertFalse(canvas.floodFill(atX: -1, y: 0, with: .black))
        XCTAssertFalse(canvas.floodFill(atX: 0, y: 4, with: .black))
    }

    func testFloodFillLargeCanvasDoesNotOverflowStack() {
        let canvas = BitmapCanvas(width: 2000, height: 2000)
        XCTAssertTrue(canvas.floodFill(atX: 0, y: 0, with: .black))
        XCTAssertEqual(canvas.rgba(1999, 1999), black)
    }

    // MARK: - Transforms

    func testFlipHorizontalAndVertical() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 1), .black)
        canvas.flipHorizontal()
        XCTAssertEqual(canvas.rgba(3, 0), black)
        XCTAssertEqual(canvas.rgba(0, 0), white)
        canvas.flipVertical()
        XCTAssertEqual(canvas.rgba(3, 3), black)
    }

    func testFlipInsideRectLeavesOutsideAlone() {
        let canvas = BitmapCanvas(width: 6, height: 2)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 2), .black)
        canvas.flipHorizontal(in: CGRect(x: 0, y: 0, width: 3, height: 2))
        XCTAssertEqual(canvas.rgba(2, 0), black)
        XCTAssertEqual(canvas.rgba(5, 0), white)
    }

    func testInvertColors() {
        let canvas = BitmapCanvas(width: 2, height: 2)
        canvas.invertColors()
        XCTAssertEqual(canvas.rgba(0, 0), black)
    }

    func testInvertLeavesTransparentPixelsTransparent() {
        let canvas = BitmapCanvas(width: 2, height: 2, background: .transparent)
        canvas.invertColors()
        XCTAssertEqual(canvas.rgba(0, 0), clear)
    }

    func testRegionTransformsMatchCanvasTransforms() {
        var region = BitmapCanvas.PixelRegion(width: 2, height: 2, pixels: black + white + white + white)
        BitmapCanvas.flipHorizontal(in: &region)
        XCTAssertEqual(Array(region.pixels[4..<8]), black)
        BitmapCanvas.flipVertical(in: &region)
        XCTAssertEqual(Array(region.pixels[12..<16]), black)
        BitmapCanvas.invertColors(in: &region)
        XCTAssertEqual(Array(region.pixels[12..<16]), white)
    }

    // MARK: - Crop, expand, regions

    func testCropChangesSizeAndKeepsPixels() {
        let canvas = BitmapCanvas(width: 10, height: 10)
        canvas.fillSolid(CGRect(x: 4, y: 4, width: 1, height: 1), .black)
        XCTAssertTrue(canvas.crop(to: CGRect(x: 4, y: 4, width: 3, height: 2)))
        XCTAssertEqual(canvas.width, 3)
        XCTAssertEqual(canvas.height, 2)
        XCTAssertEqual(canvas.rgba(0, 0), black)
    }

    func testCropOutsideCanvasFails() {
        XCTAssertFalse(BitmapCanvas(width: 4, height: 4).crop(to: CGRect(x: 10, y: 10, width: 2, height: 2)))
    }

    func testExpandKeepsContentAndFillsWithBackground() {
        let canvas = BitmapCanvas(width: 2, height: 2, background: .black)
        canvas.expandIfNeeded(minWidth: 4, minHeight: 3, background: .white)
        XCTAssertEqual(canvas.width, 4)
        XCTAssertEqual(canvas.height, 3)
        XCTAssertEqual(canvas.rgba(1, 1), black)
        XCTAssertEqual(canvas.rgba(3, 2), white)
    }

    func testResizeLargerKeepsTopLeftAndFillsWithBackground() {
        let canvas = BitmapCanvas(width: 2, height: 2, background: .black)
        XCTAssertTrue(canvas.resize(toWidth: 4, height: 3, background: .transparent))
        XCTAssertEqual(canvas.width, 4)
        XCTAssertEqual(canvas.height, 3)
        XCTAssertEqual(canvas.rgba(1, 1), black)
        XCTAssertEqual(canvas.rgba(3, 2), clear)
    }

    func testResizeSmallerCutsOffRightAndBottom() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 1), .black)
        canvas.fillSolid(CGRect(x: 3, y: 3, width: 1, height: 1), .black)
        XCTAssertTrue(canvas.resize(toWidth: 2, height: 3, background: .white))
        XCTAssertEqual(canvas.width, 2)
        XCTAssertEqual(canvas.height, 3)
        XCTAssertEqual(canvas.rgba(0, 0), black)
        XCTAssertEqual(canvas.rgba(1, 2), white)
    }

    func testResizeIsUndoableAndRedoable() {
        let canvas = BitmapCanvas(width: 3, height: 3)
        canvas.fillSolid(CGRect(x: 2, y: 2, width: 1, height: 1), .black)
        let before = canvas.allPixels
        canvas.resize(toWidth: 1, height: 1, background: .white)
        XCTAssertTrue(canvas.undo())
        XCTAssertEqual(canvas.width, 3)
        XCTAssertEqual(canvas.allPixels, before)
        XCTAssertTrue(canvas.redo())
        XCTAssertEqual(canvas.width, 1)
        XCTAssertEqual(canvas.height, 1)
    }

    func testResizeClampsAndSameSizeIsANoOp() {
        let canvas = BitmapCanvas(width: 3, height: 3)
        XCTAssertFalse(canvas.resize(toWidth: 3, height: 3, background: .white))
        XCTAssertFalse(canvas.canUndo)
        canvas.resize(toWidth: 0, height: -5, background: .white)
        XCTAssertEqual(canvas.width, 1)
        XCTAssertEqual(canvas.height, 1)
    }

    func testExtractRegionClipsToCanvas() {
        let region = BitmapCanvas(width: 4, height: 4).extractRegion(CGRect(x: 2, y: 2, width: 10, height: 10))
        XCTAssertEqual(region?.width, 2)
        XCTAssertEqual(region?.height, 2)
    }

    // MARK: - Stamping (paste / move)

    func testStampingTransparentPixelsKeepsWhatIsUnderneath() {
        let canvas = BitmapCanvas(width: 4, height: 4)
        canvas.stampRegion(.init(width: 2, height: 2, pixels: clear + clear + clear + clear), at: .zero)
        XCTAssertEqual(canvas.rgba(0, 0), white)
    }

    func testStampingHalfAlphaBlends() {
        let canvas = BitmapCanvas(width: 1, height: 1)
        canvas.stampRegion(.init(width: 1, height: 1, pixels: [0, 0, 0, 128]), at: .zero)
        XCTAssertEqual(Int(canvas.rgba(0, 0)[0]), 127, accuracy: 1)
        XCTAssertEqual(canvas.rgba(0, 0)[3], 255)
    }

    func testStampingOpaquePixelsReplaces() {
        let canvas = BitmapCanvas(width: 2, height: 1)
        canvas.stampRegion(.init(width: 1, height: 1, pixels: black), at: CGPoint(x: 1, y: 0))
        XCTAssertEqual(canvas.rgba(1, 0), black)
        XCTAssertEqual(canvas.rgba(0, 0), white)
    }

    func testStampingPartlyOffCanvasIsClipped() {
        let canvas = BitmapCanvas(width: 2, height: 2)
        canvas.stampRegion(.init(width: 2, height: 2, pixels: black + black + black + black), at: CGPoint(x: 1, y: 1))
        XCTAssertEqual(canvas.rgba(1, 1), black)
        XCTAssertEqual(canvas.rgba(0, 0), white)
    }

    // MARK: - PNG I/O

    func testPNGRoundTripKeepsTransparency() throws {
        let source = BitmapCanvas(width: 3, height: 2, background: .transparent)
        source.fillSolid(CGRect(x: 0, y: 0, width: 1, height: 1), red.withAlphaComponent(0.5))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(source.pngData()).write(to: url)

        let loaded = BitmapCanvas(width: 1, height: 1, background: .white)
        XCTAssertTrue(loaded.loadPNG(from: url))
        XCTAssertEqual(loaded.width, 3)
        XCTAssertEqual(loaded.height, 2)
        XCTAssertEqual(Int(loaded.rgba(0, 0)[3]), 128, accuracy: 1)
        XCTAssertEqual(loaded.rgba(2, 1), clear, "transparent pixel was flattened onto a background")
    }

    func testPNGIsTaggedSRGB() throws {
        let data = try XCTUnwrap(BitmapCanvas(width: 2, height: 2).pngData())
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testLoadingGarbageFailsAndKeepsCanvas() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a png".utf8).write(to: url)
        let canvas = BitmapCanvas(width: 5, height: 5)
        XCTAssertFalse(canvas.loadPNG(from: url))
        XCTAssertEqual(canvas.width, 5)
    }

    func testJPEGRoundTripFlattensTransparencyOntoWhite() throws {
        let source = BitmapCanvas(width: 8, height: 6, background: .transparent)
        source.fillSolid(CGRect(x: 0, y: 0, width: 4, height: 6), red)
        let data = try XCTUnwrap(source.imageData(for: .jpeg))

        let imgSource = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(imgSource) as String?, UTType.jpeg.identifier)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)

        let loaded = BitmapCanvas(width: 1, height: 1, background: .black)
        XCTAssertTrue(loaded.loadImage(from: url))
        XCTAssertEqual(loaded.width, 8)
        XCTAssertEqual(loaded.height, 6)
        // Left half should remain red; transparent right half should have flattened to white.
        XCTAssertGreaterThan(loaded.rgba(1, 3)[0], 200)
        XCTAssertLessThan(loaded.rgba(1, 3)[1], 40)
        XCTAssertGreaterThan(loaded.rgba(6, 3)[0], 230)
        XCTAssertGreaterThan(loaded.rgba(6, 3)[1], 230)
        XCTAssertGreaterThan(loaded.rgba(6, 3)[2], 230)
        XCTAssertEqual(loaded.rgba(6, 3)[3], 255)
    }

    func testEXIFOrientationIsAppliedWhenLoadingJPEG() throws {
        // 16×8 raw landscape image: solid black on the top-left 8×8 quadrant, white elsewhere.
        let raw = BitmapCanvas(width: 16, height: 8, background: .white)
        raw.fillSolid(CGRect(x: 0, y: 0, width: 8, height: 8), .black)
        let rawImage = try XCTUnwrap(raw.makeCGImage())

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-exif-\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }

        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        // Orientation 6 (.right): rotate 90° CW -> 8×16 upright image, with the black block at the top.
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            kCGImageDestinationLossyCompressionQuality: 1.0,
        ]
        CGImageDestinationAddImage(destination, rawImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let loaded = BitmapCanvas(width: 1, height: 1)
        XCTAssertTrue(loaded.loadImage(from: url))
        XCTAssertEqual(loaded.width, 8)
        XCTAssertEqual(loaded.height, 16)
        // Top half (y = 2) should be dark; bottom half (y = 13) should be white.
        XCTAssertLessThan(loaded.rgba(4, 2)[0], 30)
        XCTAssertGreaterThan(loaded.rgba(4, 13)[0], 225)
    }

    func testCanOpenFileAcceptsSupportedImagesAndRejectsNonImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-dir-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertFalse(BitmapCanvas.canOpenFile(at: dir))

        for ext in ["jpg", "jpeg", "JPG", "png", "heic", "tiff", "gif", "bmp", "webp"] {
            let fileURL = dir.appendingPathComponent("sample.\(ext)")
            try Data().write(to: fileURL)
            XCTAssertTrue(BitmapCanvas.canOpenFile(at: fileURL), "Expected .\(ext) to be accepted")
        }

        for ext in ["txt", "pdf", "svg", "json"] {
            let fileURL = dir.appendingPathComponent("sample.\(ext)")
            try Data().write(to: fileURL)
            XCTAssertFalse(BitmapCanvas.canOpenFile(at: fileURL), "Expected .\(ext) to be rejected")
        }
    }

    func testWritableTypeMatchesExtension() {
        XCTAssertEqual(BitmapCanvas.writableType(for: URL(fileURLWithPath: "/tmp/a.jpg")), .jpeg)
        XCTAssertEqual(BitmapCanvas.writableType(for: URL(fileURLWithPath: "/tmp/a.jpeg")), .jpeg)
        XCTAssertEqual(BitmapCanvas.writableType(for: URL(fileURLWithPath: "/tmp/a.png")), .png)
        XCTAssertEqual(BitmapCanvas.writableType(for: URL(fileURLWithPath: "/tmp/a.tiff")), .tiff)
        XCTAssertNil(BitmapCanvas.writableType(for: URL(fileURLWithPath: "/tmp/a.webp")))
    }

    func testTransformsWithEmptyOrOffCanvasRectDoNotMutateCanvas() {
        let canvas = BitmapCanvas(width: 6, height: 6, background: .white)
        canvas.fillSolid(CGRect(x: 0, y: 0, width: 2, height: 2), .black)
        let before = canvas.allPixels

        canvas.invertColors(in: CGRect(x: 3, y: 3, width: 0, height: 0))
        canvas.invertColors(in: CGRect(x: 20, y: 20, width: 4, height: 4))
        canvas.flipHorizontal(in: CGRect(x: 20, y: 20, width: 4, height: 4))
        canvas.flipVertical(in: CGRect(x: -10, y: -10, width: 4, height: 4))

        XCTAssertEqual(canvas.allPixels, before)
        XCTAssertFalse(canvas.canUndo)
    }

    func testInvertClampsOutOfRangePremultipliedChannelWithoutUnderflow() {
        var region = BitmapCanvas.PixelRegion(width: 1, height: 1, pixels: [200, 50, 100, 100])
        BitmapCanvas.invertColors(in: &region)
        XCTAssertEqual(region.pixels, [0, 50, 0, 100])
    }

    func testCanOpenFileResolvesSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notpaint-sym-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("real.png")
        try XCTUnwrap(BitmapCanvas(width: 2, height: 2).pngData()).write(to: target)
        let link = dir.appendingPathComponent("alias-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertTrue(BitmapCanvas.canOpenFile(at: link))
    }

    func testExpandClampsToMaxDimension() {
        XCTAssertFalse(BitmapCanvas.isValidSize(width: 0, height: 10))
        XCTAssertFalse(BitmapCanvas.isValidSize(width: BitmapCanvas.maxDimension + 1, height: 10))
        XCTAssertTrue(BitmapCanvas.isValidSize(width: BitmapCanvas.maxDimension, height: 1))
    }
}
