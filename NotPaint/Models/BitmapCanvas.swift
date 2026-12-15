import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Raw RGBA8 bitmap backing store with CoreGraphics drawing, flood fill, image I/O, and undo/redo.
final class BitmapCanvas {
    static let defaultWidth = 1024
    static let defaultHeight = 768
    static let maxUndoLevels = 30

    private(set) var width: Int
    private(set) var height: Int
    private var pixels: [UInt8]
    private var cachedImage: CGImage?

    private(set) var history = PixelUndoHistory(maxLevels: BitmapCanvas.maxUndoLevels)

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    init(
        width: Int = BitmapCanvas.defaultWidth,
        height: Int = BitmapCanvas.defaultHeight,
        background: CanvasBackground = .white
    ) {
        self.width = width
        self.height = height
        self.pixels = Self.makeFilledBuffer(width: width, height: height, background: background)
    }

    private static func makeFilledBuffer(width: Int, height: Int, background: CanvasBackground) -> [UInt8] {
        let count = width * height * 4
        let (r, g, b, a) = background.rgbaBytes
        if r == 255 && g == 255 && b == 255 && a == 255 {
            return Array(repeating: 255, count: count)
        }
        if r == 0 && g == 0 && b == 0 && a == 0 {
            return Array(repeating: 0, count: count)
        }
        var buf = Array<UInt8>(repeating: 0, count: count)
        for i in stride(from: 0, to: count, by: 4) {
            buf[i] = r
            buf[i + 1] = g
            buf[i + 2] = b
            buf[i + 3] = a
        }
        return buf
    }

    // MARK: - Snapshot & Undo/Redo

    /// Records the current pixels as an undo step. Call before every user-visible change.
    func pushUndoSnapshot() {
        history.record(width: width, height: height, pixels: pixels)
    }

    @discardableResult
    func undo() -> Bool {
        guard history.undo(width: &width, height: &height, pixels: &pixels) else { return false }
        cachedImage = nil
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard history.redo(width: &width, height: &height, pixels: &pixels) else { return false }
        cachedImage = nil
        return true
    }

    func reset(
        width: Int = BitmapCanvas.defaultWidth,
        height: Int = BitmapCanvas.defaultHeight,
        background: CanvasBackground = .white
    ) {
        self.width = width
        self.height = height
        self.pixels = Self.makeFilledBuffer(width: width, height: height, background: background)
        self.cachedImage = nil
        self.history.removeAll()
    }

    func clear(to background: CanvasBackground = .white) {
        pushUndoSnapshot()
        pixels = Self.makeFilledBuffer(width: width, height: height, background: background)
        cachedImage = nil
    }

    // MARK: - Selection, Inversion & Flip Operations

    struct PixelRegion {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    func extractRegion(_ rect: CGRect) -> PixelRegion? {
        guard let clipped = clippedPixelRect(rect) else { return nil }
        let rw = Int(clipped.width)
        let rh = Int(clipped.height)
        let rx = Int(clipped.minX)
        let ry = Int(clipped.minY)
        guard rw > 0, rh > 0 else { return nil }

        var out = Array<UInt8>(repeating: 255, count: rw * rh * 4)
        let rowBytes = rw * 4
        for y in 0..<rh {
            let srcStart = ((ry + y) * width + rx) * 4
            let dstStart = y * rowBytes
            out.replaceSubrange(dstStart..<(dstStart + rowBytes), with: pixels[srcStart..<(srcStart + rowBytes)])
        }
        return PixelRegion(width: rw, height: rh, pixels: out)
    }

    func fillRect(_ rect: CGRect, with background: CanvasBackground) {
        guard let clipped = clippedPixelRect(rect) else { return }
        let (r, g, b, a) = background.rgbaBytes
        let x0 = Int(clipped.minX)
        let y0 = Int(clipped.minY)
        let x1 = Int(clipped.maxX)
        let y1 = Int(clipped.maxY)

        for y in y0..<y1 {
            for x in x0..<x1 {
                let offset = (y * width + x) * 4
                pixels[offset] = r
                pixels[offset + 1] = g
                pixels[offset + 2] = b
                pixels[offset + 3] = a
            }
        }
        cachedImage = nil
    }

    func stampRegion(_ region: PixelRegion, at origin: CGPoint) {
        let ox = Int(round(origin.x))
        let oy = Int(round(origin.y))

        for y in 0..<region.height {
            let dstY = oy + y
            guard dstY >= 0, dstY < height else { continue }
            for x in 0..<region.width {
                let dstX = ox + x
                guard dstX >= 0, dstX < width else { continue }
                let srcOffset = (y * region.width + x) * 4
                let dstOffset = (dstY * width + dstX) * 4
                let srcA = Int(region.pixels[srcOffset + 3])
                if srcA == 255 {
                    pixels[dstOffset] = region.pixels[srcOffset]
                    pixels[dstOffset + 1] = region.pixels[srcOffset + 1]
                    pixels[dstOffset + 2] = region.pixels[srcOffset + 2]
                    pixels[dstOffset + 3] = 255
                } else if srcA > 0 {
                    // Premultiplied source-over: dst = src + dst * (1 - srcA)
                    let inv = 255 - srcA
                    for c in 0..<4 {
                        let d = Int(pixels[dstOffset + c])
                        let blended = Int(region.pixels[srcOffset + c]) + (d * inv + 127) / 255
                        pixels[dstOffset + c] = UInt8(clamping: blended)
                    }
                }
            }
        }
        cachedImage = nil
    }

    func makeCGImage(from region: PixelRegion) -> CGImage? {
        let data = Data(region.pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: region.width,
            height: region.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: region.width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    func pngData(for region: PixelRegion) -> Data? {
        guard let cgImage = makeCGImage(from: region) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    func region(from cgImage: CGImage, background: CanvasBackground = .transparent) -> PixelRegion? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var buf = Self.makeFilledBuffer(width: w, height: h, background: background)
        let drawn: Bool = buf.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                    data: baseAddress,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return PixelRegion(width: w, height: h, pixels: buf)
    }

    func expandIfNeeded(minWidth: Int, minHeight: Int, background: CanvasBackground = .white) {
        let newWidth = max(width, minWidth)
        let newHeight = max(height, minHeight)
        guard newWidth != width || newHeight != height else { return }

        var expanded = Self.makeFilledBuffer(width: newWidth, height: newHeight, background: background)

        let oldRowBytes = width * 4
        let newRowBytes = newWidth * 4
        for y in 0..<height {
            let srcStart = y * oldRowBytes
            let dstStart = y * newRowBytes
            expanded.replaceSubrange(dstStart..<(dstStart + oldRowBytes), with: pixels[srcStart..<(srcStart + oldRowBytes)])
        }

        width = newWidth
        height = newHeight
        pixels = expanded
        cachedImage = nil
    }

    func invertColors(in rect: CGRect? = nil) {
        let target = rect.flatMap { clippedPixelRect($0) } ?? CGRect(x: 0, y: 0, width: width, height: height)
        let x0 = Int(target.minX)
        let y0 = Int(target.minY)
        let x1 = Int(target.maxX)
        let y1 = Int(target.maxY)
        guard x1 > x0, y1 > y0 else { return }

        pushUndoSnapshot()
        for y in y0..<y1 {
            for x in x0..<x1 {
                let offset = (y * width + x) * 4
                let alpha = pixels[offset + 3]
                guard alpha > 0 else { continue }
                pixels[offset] = alpha &- pixels[offset]
                pixels[offset + 1] = alpha &- pixels[offset + 1]
                pixels[offset + 2] = alpha &- pixels[offset + 2]
            }
        }
        cachedImage = nil
    }

    static func invertColors(in region: inout PixelRegion) {
        for i in stride(from: 0, to: region.pixels.count, by: 4) {
            let alpha = region.pixels[i + 3]
            guard alpha > 0 else { continue }
            region.pixels[i] = alpha &- region.pixels[i]
            region.pixels[i + 1] = alpha &- region.pixels[i + 1]
            region.pixels[i + 2] = alpha &- region.pixels[i + 2]
        }
    }

    func flipHorizontal(in rect: CGRect? = nil) {
        let target = rect.flatMap { clippedPixelRect($0) } ?? CGRect(x: 0, y: 0, width: width, height: height)
        let x0 = Int(target.minX)
        let y0 = Int(target.minY)
        let x1 = Int(target.maxX)
        let y1 = Int(target.maxY)
        let rw = x1 - x0
        guard rw > 1, y1 > y0 else { return }

        pushUndoSnapshot()
        for y in y0..<y1 {
            for dx in 0..<(rw / 2) {
                let left = (y * width + (x0 + dx)) * 4
                let right = (y * width + (x1 - 1 - dx)) * 4
                for c in 0..<4 {
                    pixels.swapAt(left + c, right + c)
                }
            }
        }
        cachedImage = nil
    }

    static func flipHorizontal(in region: inout PixelRegion) {
        guard region.width > 1 else { return }
        for y in 0..<region.height {
            for x in 0..<(region.width / 2) {
                let left = (y * region.width + x) * 4
                let right = (y * region.width + (region.width - 1 - x)) * 4
                for c in 0..<4 {
                    region.pixels.swapAt(left + c, right + c)
                }
            }
        }
    }

    func flipVertical(in rect: CGRect? = nil) {
        let target = rect.flatMap { clippedPixelRect($0) } ?? CGRect(x: 0, y: 0, width: width, height: height)
        let x0 = Int(target.minX)
        let y0 = Int(target.minY)
        let x1 = Int(target.maxX)
        let y1 = Int(target.maxY)
        let rh = y1 - y0
        guard x1 > x0, rh > 1 else { return }

        pushUndoSnapshot()
        for dy in 0..<(rh / 2) {
            let topY = y0 + dy
            let botY = y1 - 1 - dy
            for x in x0..<x1 {
                let top = (topY * width + x) * 4
                let bot = (botY * width + x) * 4
                for c in 0..<4 {
                    pixels.swapAt(top + c, bot + c)
                }
            }
        }
        cachedImage = nil
    }

    static func flipVertical(in region: inout PixelRegion) {
        guard region.height > 1 else { return }
        let rowBytes = region.width * 4
        for y in 0..<(region.height / 2) {
            let topStart = y * rowBytes
            let botStart = (region.height - 1 - y) * rowBytes
            for i in 0..<rowBytes {
                region.pixels.swapAt(topStart + i, botStart + i)
            }
        }
    }

    /// Largest width or height the canvas can be resized to (16384² RGBA is 1 GB).
    static let maxDimension = 16384

    /// Changes the canvas size, keeping the pixels anchored at the top-left. New area is filled
    /// with `background`; area outside the new size is cut off. Undoable. Returns false if the
    /// size didn't change.
    @discardableResult
    func resize(toWidth newWidth: Int, height newHeight: Int, background: CanvasBackground) -> Bool {
        let w = min(max(newWidth, 1), Self.maxDimension)
        let h = min(max(newHeight, 1), Self.maxDimension)
        guard w != width || h != height else { return false }
        pushUndoSnapshot()

        var resized = Self.makeFilledBuffer(width: w, height: h, background: background)
        let rowBytes = min(width, w) * 4
        for y in 0..<min(height, h) {
            let src = y * width * 4
            let dst = y * w * 4
            resized.replaceSubrange(dst..<(dst + rowBytes), with: pixels[src..<(src + rowBytes)])
        }
        width = w
        height = h
        pixels = resized
        cachedImage = nil
        return true
    }

    func crop(to rect: CGRect) -> Bool {
        guard let region = extractRegion(rect) else { return false }
        pushUndoSnapshot()
        width = region.width
        height = region.height
        pixels = region.pixels
        cachedImage = nil
        return true
    }

    private func clippedPixelRect(_ rect: CGRect) -> CGRect? {
        let std = rect.standardized
        let x0 = max(0, Int(floor(std.minX)))
        let y0 = max(0, Int(floor(std.minY)))
        let x1 = min(width, Int(ceil(std.maxX)))
        let y1 = min(height, Int(ceil(std.maxY)))
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    // MARK: - Rendering

    func makeCGImage() -> CGImage? {
        if let cachedImage {
            return cachedImage
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let image = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
        cachedImage = image
        return image
    }

    private func withFlippedCGContext(antialiased: Bool = false, _ body: (CGContext) -> Void) {
        pixels.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            guard let ctx = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo.rawValue
            ) else { return }

            // Use top-left origin so coordinates match NSView(isFlipped: true) and row-major pixels.
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setShouldAntialias(antialiased)
            ctx.setAllowsAntialiasing(antialiased)
            body(ctx)
        }
        cachedImage = nil
    }

    // MARK: - Drawing Primitives

    /// What a freehand stroke puts down: a color, or (for the eraser on a transparent canvas)
    /// cleared pixels.
    enum Ink {
        case color(NSColor)
        case clear

        /// The eraser paints the canvas background, or clears to transparent.
        static func eraser(for background: CanvasBackground) -> Ink {
            background.nsColor.map { .color($0) } ?? .clear
        }
    }

    private func applyInk(_ ink: Ink, to ctx: CGContext) {
        switch ink {
        case .color(let color):
            let cg = srgbCGColor(from: color)
            ctx.setFillColor(cg)
            ctx.setStrokeColor(cg)
        case .clear:
            ctx.setBlendMode(.clear)
        }
    }

    func paintDot(at point: CGPoint, ink: Ink, size: CGFloat, antialiased: Bool = false) {
        let radius = max(size / 2.0, 0.5)
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: max(size, 1), height: max(size, 1))
        withFlippedCGContext(antialiased: antialiased) { ctx in
            applyInk(ink, to: ctx)
            if size <= 1.5 && !antialiased {
                // A single crisp pixel, like classic Paint's 1px pencil.
                ctx.fill(CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1))
            } else {
                ctx.fillEllipse(in: rect)
            }
        }
    }

    func paintSegment(from start: CGPoint, to end: CGPoint, ink: Ink, lineWidth: CGFloat, antialiased: Bool = false) {
        strokeFreehandPath(ink: ink, lineWidth: lineWidth, antialiased: antialiased) { ctx in
            ctx.move(to: start)
            ctx.addLine(to: end)
        }
    }

    func paintQuadCurve(
        from start: CGPoint,
        control: CGPoint,
        to end: CGPoint,
        ink: Ink,
        lineWidth: CGFloat,
        antialiased: Bool = true
    ) {
        strokeFreehandPath(ink: ink, lineWidth: lineWidth, antialiased: antialiased) { ctx in
            ctx.move(to: start)
            ctx.addQuadCurve(to: end, control: control)
        }
    }

    private func strokeFreehandPath(ink: Ink, lineWidth: CGFloat, antialiased: Bool, path: (CGContext) -> Void) {
        withFlippedCGContext(antialiased: antialiased) { ctx in
            applyInk(ink, to: ctx)
            ctx.setLineWidth(max(lineWidth, 1))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            path(ctx)
            ctx.strokePath()
        }
    }

    /// Draws a line, rectangle or ellipse (non-antialiased, classic paint style).
    func draw(_ shape: ShapeSpec) {
        withFlippedCGContext { ctx in shape.draw(in: ctx) }
    }

    func drawLine(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat) {
        draw(ShapeSpec(geometry: .line(from: start, to: end), strokeColor: color, fillColor: color,
                       lineWidth: lineWidth, fillMode: .outline))
    }

    func drawRectangle(
        in rect: CGRect,
        strokeColor: NSColor,
        fillColor: NSColor,
        lineWidth: CGFloat,
        fillMode: ShapeFillMode
    ) {
        draw(ShapeSpec(geometry: .rectangle(rect), strokeColor: strokeColor, fillColor: fillColor,
                       lineWidth: lineWidth, fillMode: fillMode))
    }

    func drawEllipse(
        in rect: CGRect,
        strokeColor: NSColor,
        fillColor: NSColor,
        lineWidth: CGFloat,
        fillMode: ShapeFillMode
    ) {
        draw(ShapeSpec(geometry: .ellipse(rect), strokeColor: strokeColor, fillColor: fillColor,
                       lineWidth: lineWidth, fillMode: fillMode))
    }

    // MARK: - Flood Fill & Color Picker

    @discardableResult
    func floodFill(atX startX: Int, y startY: Int, with color: NSColor) -> Bool {
        guard startX >= 0, startX < width, startY >= 0, startY < height else { return false }

        let startOffset = (startY * width + startX) * 4
        let targetR = pixels[startOffset]
        let targetG = pixels[startOffset + 1]
        let targetB = pixels[startOffset + 2]
        let targetA = pixels[startOffset + 3]

        let (fillR, fillG, fillB, fillA) = rgbaBytes(from: color)
        if targetR == fillR && targetG == fillG && targetB == fillB && targetA == fillA {
            return false
        }

        pushUndoSnapshot()

        let w = width
        let h = height

        @inline(__always)
        func matchesTarget(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return pixels[i] == targetR
                && pixels[i + 1] == targetG
                && pixels[i + 2] == targetB
                && pixels[i + 3] == targetA
        }

        // Iterative scanline flood fill (fast and stack-safe for large bitmaps)
        var stack: [(Int, Int)] = [(startX, startY)]
        stack.reserveCapacity(1024)

        while let (seedX, y) = stack.popLast() {
            if !matchesTarget(seedX, y) { continue }

            var left = seedX
            while left > 0 && matchesTarget(left - 1, y) {
                left -= 1
            }

            var right = seedX
            while right + 1 < w && matchesTarget(right + 1, y) {
                right += 1
            }

            var spanAbove = false
            var spanBelow = false

            for x in left...right {
                let offset = (y * w + x) * 4
                pixels[offset] = fillR
                pixels[offset + 1] = fillG
                pixels[offset + 2] = fillB
                pixels[offset + 3] = fillA

                if y > 0 {
                    let matchAbove = matchesTarget(x, y - 1)
                    if !spanAbove && matchAbove {
                        stack.append((x, y - 1))
                        spanAbove = true
                    } else if spanAbove && !matchAbove {
                        spanAbove = false
                    }
                }

                if y + 1 < h {
                    let matchBelow = matchesTarget(x, y + 1)
                    if !spanBelow && matchBelow {
                        stack.append((x, y + 1))
                        spanBelow = true
                    } else if spanBelow && !matchBelow {
                        spanBelow = false
                    }
                }
            }
        }

        cachedImage = nil
        return true
    }

    func colorAt(x: Int, y: Int) -> NSColor? {
        guard x >= 0, x < width, y >= 0, y < height else { return nil }
        let offset = (y * width + x) * 4
        let alpha = CGFloat(pixels[offset + 3])
        guard alpha > 0 else { return nil }
        // Pixels are stored premultiplied; divide alpha back out to get the true color.
        let r = min(CGFloat(pixels[offset]) / alpha, 1.0)
        let g = min(CGFloat(pixels[offset + 1]) / alpha, 1.0)
        let b = min(CGFloat(pixels[offset + 2]) / alpha, 1.0)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    // MARK: - Image I/O

    static let supportedOpenTypes: [UTType] = [
        .png, .jpeg, .heic, .heif, .tiff, .gif, .bmp, .webP, .ico, .icns,
    ]

    static let supportedSaveTypes: [UTType] = [
        .png, .jpeg, .tiff, .bmp, .gif, .heic,
    ]

    static func canOpenFile(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if let isDir = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, isDir {
            return false
        }
        let contentType = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        guard let contentType else { return false }
        return supportedOpenTypes.contains { contentType.conforms(to: $0) }
    }

    static func writableType(for url: URL) -> UTType? {
        guard !url.pathExtension.isEmpty,
              let type = UTType(filenameExtension: url.pathExtension) else {
            return nil
        }
        if type.conforms(to: .png) { return .png }
        if type.conforms(to: .jpeg) { return .jpeg }
        if type.conforms(to: .tiff) { return .tiff }
        if type.conforms(to: .bmp) { return .bmp }
        if type.conforms(to: .gif) { return .gif }
        if type.conforms(to: .heic) || type.conforms(to: .heif) {
            let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
            if writable.contains(UTType.heic.identifier) {
                return .heic
            }
        }
        return nil
    }

    func pngData() -> Data? {
        guard let cgImage = makeCGImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    func imageData(for type: UTType, jpegQuality: CGFloat = 0.92) -> Data? {
        if type.conforms(to: .png) {
            return pngData()
        }

        let sourceImage: CGImage?
        if type.conforms(to: .jpeg) || type.conforms(to: .bmp) {
            sourceImage = makeFlattenedCGImage()
        } else {
            sourceImage = makeCGImage()
        }
        guard let cgImage = sourceImage else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            type.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var options: [CFString: Any] = [:]
        if type.conforms(to: .jpeg) || type.conforms(to: .heic) {
            options[kCGImageDestinationLossyCompressionQuality] = jpegQuality
        }
        CGImageDestinationAddImage(destination, cgImage, options.isEmpty ? nil : options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Composites the canvas onto an opaque white sRGB bitmap (for formats without alpha like JPEG).
    private func makeFlattenedCGImage() -> CGImage? {
        guard let fg = makeCGImage(),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]) ?? NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(fg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Decodes an image source into an upright `CGImage`, applying any EXIF orientation metadata.
    static func decodeOrientedCGImage(from source: CGImageSource) -> CGImage? {
        guard let rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = properties?[kCGImagePropertyOrientation] as? UInt32
        let orientation = rawOrientation.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        return orientCGImage(rawImage, orientation: orientation)
    }

    private static func orientCGImage(_ cgImage: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
        if orientation == .up {
            return cgImage
        }
        let rawW = cgImage.width
        let rawH = cgImage.height
        let swapped = orientation == .left || orientation == .right
            || orientation == .leftMirrored || orientation == .rightMirrored
        let outW = swapped ? rawH : rawW
        let outH = swapped ? rawW : rawH

        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cgImage
        }

        let w = CGFloat(rawW)
        let h = CGFloat(rawH)
        switch orientation {
        case .up:
            break
        case .upMirrored:
            ctx.translateBy(x: w, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        case .down:
            ctx.translateBy(x: w, y: h)
            ctx.rotate(by: .pi)
        case .downMirrored:
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
        case .leftMirrored:
            ctx.translateBy(x: h, y: w)
            ctx.rotate(by: .pi / 2)
            ctx.scaleBy(x: -1, y: 1)
        case .right:
            ctx.translateBy(x: 0, y: w)
            ctx.rotate(by: -.pi / 2)
        case .rightMirrored:
            ctx.rotate(by: -.pi / 2)
            ctx.scaleBy(x: -1, y: 1)
        case .left:
            ctx.translateBy(x: h, y: 0)
            ctx.rotate(by: .pi / 2)
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Loads any supported image file (PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP, etc.)
    /// with EXIF orientation applied and its alpha channel intact.
    func loadImage(from url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = Self.decodeOrientedCGImage(from: source) else {
            return false
        }
        return loadImage(cgImage: cgImage)
    }

    func loadImage(from data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = Self.decodeOrientedCGImage(from: source) else {
            return false
        }
        return loadImage(cgImage: cgImage)
    }

    func loadImage(cgImage: CGImage) -> Bool {
        let newWidth = max(cgImage.width, 1)
        let newHeight = max(cgImage.height, 1)
        var newPixels = Self.makeFilledBuffer(width: newWidth, height: newHeight, background: .transparent)

        let drawn: Bool = newPixels.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                    data: baseAddress,
                    width: newWidth,
                    height: newHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: newWidth * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }

            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
            return true
        }

        guard drawn else { return false }

        width = newWidth
        height = newHeight
        pixels = newPixels
        cachedImage = nil
        history.removeAll()
        return true
    }

    /// Loads an image file from disk (kept for source compatibility with `loadImage(from:)`).
    func loadPNG(from url: URL) -> Bool {
        loadImage(from: url)
    }

    // MARK: - Color Helpers

    private func srgbCGColor(from color: NSColor) -> CGColor {
        let converted = color.usingColorSpace(.sRGB) ?? .black
        return converted.cgColor
    }

    private func rgbaBytes(from color: NSColor) -> (UInt8, UInt8, UInt8, UInt8) {
        let converted = color.usingColorSpace(.sRGB) ?? .black
        let r = UInt8(clamping: Int(round(converted.redComponent * 255.0)))
        let g = UInt8(clamping: Int(round(converted.greenComponent * 255.0)))
        let b = UInt8(clamping: Int(round(converted.blueComponent * 255.0)))
        return (r, g, b, 255)
    }
}
