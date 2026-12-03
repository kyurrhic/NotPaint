// Builds the Icon Composer artwork layer from Design/icon.png:
// white line art on a transparent 1024x1024 canvas, centered with margin.
// Usage: swift Design/scripts/make_icon_layer.swift Design/icon.png out.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil)!
let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let w = image.width, h = image.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedLast.rawValue
let inCtx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: space, bitmapInfo: info)!
inCtx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
let p = inCtx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)

// Brightness becomes alpha; find the bounding box of the lines.
var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h {
    for x in 0..<w {
        let i = (y * w + x) * 4
        let lum = max(p[i], p[i + 1], p[i + 2])
        p[i] = lum; p[i + 1] = lum; p[i + 2] = lum; p[i + 3] = lum  // premultiplied white
        if lum > 40 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
    }
}
let lines = inCtx.makeImage()!.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))!

let size = 1024.0
let target = size * 0.70                       // art spans 70% of the icon
let scale = target / Double(max(lines.width, lines.height))
let dw = Double(lines.width) * scale, dh = Double(lines.height) * scale
let out = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                    space: space, bitmapInfo: info)!
out.interpolationQuality = .high
out.draw(lines, in: CGRect(x: (size - dw) / 2, y: (size - dh) / 2, width: dw, height: dh))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL,
                                           UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, out.makeImage()!, nil)
CGImageDestinationFinalize(dest)
