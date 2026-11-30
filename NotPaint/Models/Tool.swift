import AppKit
import SwiftUI

enum PaintTool: String, CaseIterable, Identifiable {
    case select
    case pencil
    case eraser
    case line
    case rectangle
    case ellipse
    case fill
    case colorPicker

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return "Select"
        case .pencil: return "Pencil / Brush"
        case .eraser: return "Eraser"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .fill: return "Fill Bucket"
        case .colorPicker: return "Color Picker"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "rectangle.dashed"
        case .pencil: return "pencil"
        case .eraser: return "eraser"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "oval"
        case .fill: return "drop.fill"
        case .colorPicker: return "eyedropper"
        }
    }

    var isShapeTool: Bool {
        switch self {
        case .line, .rectangle, .ellipse:
            return true
        default:
            return false
        }
    }

    var supportsShapeFill: Bool {
        self == .rectangle || self == .ellipse
    }
}

enum ShapeFillMode: String, CaseIterable, Identifiable {
    case outline
    case fillAndOutline
    case invertedFillAndOutline
    case solidFill

    var id: String { rawValue }

    var label: String {
        switch self {
        case .outline: return "Outline Only (Color 1)"
        case .fillAndOutline: return "Outline (Color 1) + Fill (Color 2)"
        case .invertedFillAndOutline: return "Outline (Color 2) + Fill (Color 1)"
        case .solidFill: return "Solid Fill (Color 1)"
        }
    }
}

enum ActiveColorSlot {
    case primary
    case secondary
}

enum CanvasBackground: String, CaseIterable, Identifiable {
    case white
    case black
    case transparent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .white: return "White"
        case .black: return "Black"
        case .transparent: return "Transparent"
        }
    }

    var rgbaBytes: (UInt8, UInt8, UInt8, UInt8) {
        switch self {
        case .white: return (255, 255, 255, 255)
        case .black: return (0, 0, 0, 255)
        case .transparent: return (0, 0, 0, 0)
        }
    }

    var nsColor: NSColor? {
        switch self {
        case .white: return .white
        case .black: return .black
        case .transparent: return nil
        }
    }
}

struct PaletteColor: Identifiable {
    let id: String
    let name: String
    let nsColor: NSColor

    var color: Color { Color(nsColor: nsColor) }

    init(name: String, r: Int, g: Int, b: Int) {
        self.id = name
        self.name = name
        self.nsColor = NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }

    // Classic 20-color MSPaint palette (two rows of 10)
    static let classicRow1: [PaletteColor] = [
        PaletteColor(name: "Black", r: 0, g: 0, b: 0),
        PaletteColor(name: "Dark Gray", r: 127, g: 127, b: 127),
        PaletteColor(name: "Dark Red", r: 136, g: 0, b: 21),
        PaletteColor(name: "Red", r: 237, g: 28, b: 36),
        PaletteColor(name: "Orange", r: 255, g: 127, b: 39),
        PaletteColor(name: "Yellow", r: 255, g: 242, b: 0),
        PaletteColor(name: "Green", r: 34, g: 177, b: 76),
        PaletteColor(name: "Turquoise", r: 0, g: 162, b: 232),
        PaletteColor(name: "Indigo", r: 63, g: 72, b: 204),
        PaletteColor(name: "Purple", r: 163, g: 73, b: 164),
    ]

    static let classicRow2: [PaletteColor] = [
        PaletteColor(name: "White", r: 255, g: 255, b: 255),
        PaletteColor(name: "Light Gray", r: 195, g: 195, b: 195),
        PaletteColor(name: "Brown", r: 185, g: 122, b: 87),
        PaletteColor(name: "Rose", r: 255, g: 174, b: 201),
        PaletteColor(name: "Gold", r: 255, g: 201, b: 14),
        PaletteColor(name: "Light Yellow", r: 239, g: 228, b: 176),
        PaletteColor(name: "Lime", r: 181, g: 230, b: 29),
        PaletteColor(name: "Light Turquoise", r: 153, g: 217, b: 234),
        PaletteColor(name: "Blue Gray", r: 112, g: 146, b: 190),
        PaletteColor(name: "Lavender", r: 200, g: 191, b: 231),
    ]
}
