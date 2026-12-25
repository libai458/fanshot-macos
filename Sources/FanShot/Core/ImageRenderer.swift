import AppKit
import CoreGraphics
import CoreImage

enum ImageRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Draws the final flattened CGImage at native pixel resolution, applying mosaic/blur filters
    /// and all vector annotations in top-left canvas point space.
    static func render(
        baseImage: CGImage,
        annotations: [Annotation],
        canvasPointSize: CGSize
    ) -> CGImage? {
        let pixelW = baseImage.width
        let pixelH = baseImage.height
        guard pixelW > 0, pixelH > 0,
              canvasPointSize.width > 0, canvasPointSize.height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        // Draw original image normally (bottom-left CoreGraphics coords).
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        let scaleX = CGFloat(pixelW) / canvasPointSize.width
        let scaleY = CGFloat(pixelH) / canvasPointSize.height

        // First pass: apply pixelate / blur regions directly on top of the current bitmap.
        for ann in annotations where ann.tool == .pixelate || ann.tool == .blur {
            let pointRect = ann.boundingRect
            guard pointRect.width >= 2, pointRect.height >= 2 else { continue }
            let pixelRect = CGRect(
                x: pointRect.minX * scaleX,
                y: pointRect.minY * scaleY,
                width: pointRect.width * scaleX,
                height: pointRect.height * scaleY
            ).integral
            let clamped = pixelRect.intersection(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
            guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { continue }

            guard let current = ctx.makeImage(),
                  let filtered = applyFilter(
                    to: current,
                    topLeftRect: clamped,
                    tool: ann.tool,
                    intensity: ann.mosaicIntensity * max(1, (scaleX + scaleY) * 0.5)
                  ) else {
                continue
            }

            let cgRect = clamped.flippedVertically(inHeight: CGFloat(pixelH))
            ctx.saveGState()
            ctx.clip(to: cgRect)
            ctx.draw(filtered, in: cgRect)
            ctx.restoreGState()
        }

        // Second pass: flip to top-left canvas point space and draw vector annotations + text.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        for ann in annotations where ann.tool != .pixelate && ann.tool != .blur {
            drawAnnotation(ann, in: ctx)
        }

        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    static func applyFilter(to image: CGImage, topLeftRect: CGRect, tool: AnnotationTool, intensity: CGFloat) -> CGImage? {
        guard let patch = image.croppingTopLeft(topLeftRect) else { return nil }
        let ciInput = CIImage(cgImage: patch)
        let extent = ciInput.extent

        let output: CIImage?
        if tool == .pixelate {
            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(ciInput, forKey: kCIInputImageKey)
            filter?.setValue(max(6, intensity), forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
            output = filter?.outputImage?.cropped(to: extent)
        } else {
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(ciInput.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(max(4, intensity * 0.85), forKey: kCIInputRadiusKey)
            output = filter?.outputImage?.cropped(to: extent)
        }

        guard let finalCI = output else { return nil }
        return ciContext.createCGImage(finalCI, from: extent)
    }

    /// Draws a single annotation in a flipped (top-left origin) context.
    static func drawAnnotation(_ ann: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        switch ann.tool {
        case .rect:
            let r = CGRect(x: ann.start.x, y: ann.start.y, width: ann.end.x - ann.start.x, height: ann.end.y - ann.start.y).normalized
            ctx.setStrokeColor(ann.color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            let path = CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()

        case .ellipse:
            let r = CGRect(x: ann.start.x, y: ann.start.y, width: ann.end.x - ann.start.x, height: ann.end.y - ann.start.y).normalized
            ctx.setStrokeColor(ann.color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            ctx.strokeEllipse(in: r)

        case .line:
            ctx.setStrokeColor(ann.color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: ann.start)
            ctx.addLine(to: ann.end)
            ctx.strokePath()

        case .arrow:
            drawArrow(from: ann.start, to: ann.end, color: ann.color, lineWidth: ann.lineWidth, in: ctx)

        case .pen:
            drawFreehand(points: ann.points, color: ann.color, lineWidth: ann.lineWidth, alpha: 1.0, in: ctx)

        case .highlighter:
            drawFreehand(points: ann.points, color: ann.color, lineWidth: max(14, ann.lineWidth * 4.5), alpha: 0.36, in: ctx)

        case .counter:
            let radius = max(14, 10 + ann.lineWidth * 1.4)
            let circleRect = CGRect(x: ann.start.x - radius, y: ann.start.y - radius, width: radius * 2, height: radius * 2)
            // Subtle shadow for crisp legibility on any background
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setFillColor(ann.color.cgColor)
            ctx.fillEllipse(in: circleRect)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: circleRect.insetBy(dx: 1, dy: 1))

            let textColor: NSColor = isLightColor(ann.color) ? .black : .white
            let numStr = "\(ann.counterNumber)" as NSString
            let font = NSFont.systemFont(ofSize: radius * 1.05, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor
            ]
            let size = numStr.size(withAttributes: attrs)
            numStr.draw(at: CGPoint(x: ann.start.x - size.width / 2, y: ann.start.y - size.height / 2), withAttributes: attrs)

        case .text:
            guard !ann.text.isEmpty else { break }
            let font = NSFont.systemFont(ofSize: ann.fontSize, weight: .semibold)
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(isLightColor(ann.color) ? 0.55 : 0.25)
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 2.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: ann.color,
                .shadow: shadow
            ]
            (ann.text as NSString).draw(at: ann.start, withAttributes: attrs)

        case .pixelate, .blur, .select, .crop:
            break
        }
        ctx.restoreGState()
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(length * 0.6, max(14, lineWidth * 4.5))
        let headWidth = max(10, lineWidth * 3.1)

        // Subtle shadow
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: NSColor.black.withAlphaComponent(0.25).cgColor)

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (headLength * 0.65),
            y: end.y - sin(angle) * (headLength * 0.65)
        )

        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let left = CGPoint(
            x: end.x - cos(angle) * headLength + sin(angle) * (headWidth / 2),
            y: end.y - sin(angle) * headLength - cos(angle) * (headWidth / 2)
        )
        let right = CGPoint(
            x: end.x - cos(angle) * headLength - sin(angle) * (headWidth / 2),
            y: end.y - sin(angle) * headLength + cos(angle) * (headWidth / 2)
        )
        let notch = CGPoint(
            x: end.x - cos(angle) * (headLength * 0.72),
            y: end.y - sin(angle) * (headLength * 0.72)
        )

        ctx.setFillColor(color.cgColor)
        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: left)
        ctx.addLine(to: notch)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawFreehand(points: [CGPoint], color: NSColor, lineWidth: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        guard !points.isEmpty else { return }
        ctx.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let p = points[0]
            ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2, width: lineWidth, height: lineWidth))
            return
        }

        ctx.beginPath()
        ctx.move(to: points[0])
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[i].x + points[i + 1].x) / 2,
                    y: (points[i].y + points[i + 1].y) / 2
                )
                ctx.addQuadCurve(to: mid, control: points[i])
            }
            if let last = points.last {
                ctx.addLine(to: last)
            }
        }
        ctx.strokePath()
    }

    private static func isLightColor(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return false }
        let lum = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return lum > 0.72
    }
}
