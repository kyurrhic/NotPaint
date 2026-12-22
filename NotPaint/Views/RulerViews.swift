import AppKit

// MARK: - Sticky Pixel Rulers

final class RulerCornerView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: bounds.maxX - 0.5, y: 0))
        border.line(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
        border.move(to: NSPoint(x: 0, y: 0.5))
        border.line(to: NSPoint(x: bounds.maxX, y: 0.5))
        border.lineWidth = 0.5
        border.stroke()
    }
}

final class RulerStripView: NSView {
    enum Orientation {
        case horizontal
        case vertical
    }

    let orientation: Orientation
    var zoomScale: CGFloat = 1.0
    var scrollOrigin: CGFloat = 0
    var canvasMargin: CGFloat = 20
    var canvasLength: Int = 1024
    var cursorCoord: CGFloat? = nil

    override var isFlipped: Bool { true }

    init(orientation: Orientation) {
        self.orientation = orientation
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()

        let majorStep = rulerMajorStep(for: zoomScale)
        let minorStep = max(majorStep / 5, 1)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setStrokeColor(NSColor.secondaryLabelColor.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(1.0)

        let visibleSpan = orientation == .horizontal ? bounds.width : bounds.height
        let firstVisiblePixel = max(0, Int(floor((scrollOrigin - canvasMargin) / zoomScale)))
        let lastVisiblePixel = min(canvasLength, Int(ceil((scrollOrigin + visibleSpan - canvasMargin) / zoomScale)))

        let startTick = (firstVisiblePixel / minorStep) * minorStep
        if startTick <= lastVisiblePixel {
            var px = startTick
            while px <= lastVisiblePixel {
                let pos = canvasMargin + CGFloat(px) * zoomScale - scrollOrigin
                let isMajor = (px % majorStep == 0)

                if orientation == .horizontal {
                    let tickH: CGFloat = isMajor ? 9 : 4
                    let aligned = floor(pos) + 0.5
                    ctx.move(to: CGPoint(x: aligned, y: bounds.height - tickH))
                    ctx.addLine(to: CGPoint(x: aligned, y: bounds.height))
                    if isMajor {
                        NSString(string: "\(px)").draw(at: NSPoint(x: pos + 2, y: 1), withAttributes: attrs)
                    }
                } else {
                    let tickW: CGFloat = isMajor ? 8 : 4
                    let aligned = floor(pos) + 0.5
                    ctx.move(to: CGPoint(x: bounds.width - tickW, y: aligned))
                    ctx.addLine(to: CGPoint(x: bounds.width, y: aligned))
                    if isMajor && px > 0 {
                        let label = NSString(string: "\(px)")
                        let textSize = label.size(withAttributes: attrs)
                        let textX = max(2, bounds.width - tickW - 2 - textSize.width)
                        label.draw(at: NSPoint(x: textX, y: pos + 1), withAttributes: attrs)
                    }
                }

                px += minorStep
            }
        }
        ctx.strokePath()

        // Cursor position indicator
        if let coord = cursorCoord {
            let pos = canvasMargin + coord * zoomScale - scrollOrigin
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.0)
            if orientation == .horizontal {
                ctx.move(to: CGPoint(x: pos, y: 0))
                ctx.addLine(to: CGPoint(x: pos, y: bounds.height))
            } else {
                ctx.move(to: CGPoint(x: 0, y: pos))
                ctx.addLine(to: CGPoint(x: bounds.width, y: pos))
            }
            ctx.strokePath()
        }

        // Bottom / right separator line
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(0.5)
        if orientation == .horizontal {
            ctx.move(to: CGPoint(x: 0, y: bounds.height - 0.5))
            ctx.addLine(to: CGPoint(x: bounds.width, y: bounds.height - 0.5))
        } else {
            ctx.move(to: CGPoint(x: bounds.width - 0.5, y: 0))
            ctx.addLine(to: CGPoint(x: bounds.width - 0.5, y: bounds.height))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func rulerMajorStep(for zoomScale: CGFloat) -> Int {
        if zoomScale >= 4.0 { return 20 }
        if zoomScale >= 2.0 { return 50 }
        if zoomScale >= 0.75 { return 100 }
        if zoomScale >= 0.35 { return 200 }
        return 400
    }
}
