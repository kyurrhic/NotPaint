import AppKit
@testable import NotPaint

extension BitmapCanvas {
    /// Raw premultiplied RGBA bytes of one pixel.
    func rgba(_ x: Int, _ y: Int) -> [UInt8] {
        extractRegion(CGRect(x: x, y: y, width: 1, height: 1))!.pixels
    }

    /// The whole bitmap as raw bytes, for comparing canvas states.
    var allPixels: [UInt8] {
        extractRegion(CGRect(x: 0, y: 0, width: width, height: height))!.pixels
    }

    func fillSolid(_ rect: CGRect, _ color: NSColor) {
        drawRectangle(in: rect, strokeColor: color, fillColor: color, lineWidth: 1, fillMode: .solidFill)
    }
}

/// sRGB 0–255 components of a color, for readable assertions.
func srgbBytes(_ color: NSColor?) -> [Int]? {
    guard let c = color?.usingColorSpace(.sRGB) else { return nil }
    return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
}

let white: [UInt8] = [255, 255, 255, 255]
let black: [UInt8] = [0, 0, 0, 255]
let clear: [UInt8] = [0, 0, 0, 0]
let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
