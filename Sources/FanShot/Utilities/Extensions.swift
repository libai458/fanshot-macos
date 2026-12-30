import AppKit
import CoreGraphics

// MARK: - NSColor Hex & Convenience

extension NSColor {
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var rgbString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "rgb(0, 0, 0)" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return "rgb(\(r), \(g), \(b))"
    }

    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    convenience init?(hexString: String) {
        var cleaned = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

// MARK: - CGImage / NSImage Helpers

extension CGImage {
    func toNSImage(pointSize: CGSize? = nil) -> NSImage {
        let size = pointSize ?? CGSize(width: width, height: height)
        return NSImage(cgImage: self, size: size)
    }

    func pngData() -> Data? {
        let rep = NSBitmapImageRep(cgImage: self)
        return rep.representation(using: .png, properties: [:])
    }

    func jpegData(compressionQuality: CGFloat = 0.9) -> Data? {
        let rep = NSBitmapImageRep(cgImage: self)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }

    /// Reads the sRGB pixel color at pixel coordinates where (0, 0) is top-left.
    /// Fallback method; prefer `PixelSampler` for hot paths like mouse movement.
    func pixelColor(atTopLeftPoint p: CGPoint) -> NSColor? {
        let x = Int(floor(p.x))
        let y = Int(floor(p.y))
        guard x >= 0, y >= 0, x < width, y < height,
              let tiny = cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(tiny, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = CGFloat(pixel[3]) / 255.0
        guard a > 0 else { return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0) }
        return NSColor(
            srgbRed: min(1, CGFloat(pixel[0]) / 255.0 / a),
            green: min(1, CGFloat(pixel[1]) / 255.0 / a),
            blue: min(1, CGFloat(pixel[2]) / 255.0 / a),
            alpha: a
        )
    }

    /// Crops using top-left pixel coordinates.
    func croppingTopLeft(_ rect: CGRect) -> CGImage? {
        let clamped = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { return nil }
        return cropping(to: clamped)
    }
}

// MARK: - CGRect Helpers

extension CGRect {
    var normalized: CGRect {
        CGRect(
            x: min(minX, maxX),
            y: min(minY, maxY),
            width: abs(width),
            height: abs(height)
        )
    }

    func flippedVertically(inHeight totalHeight: CGFloat) -> CGRect {
        CGRect(
            x: origin.x,
            y: totalHeight - maxY,
            width: width,
            height: height
        )
    }
}

// MARK: - Toast HUD

@MainActor
final class ToastHUD {
    private static var window: NSPanel?
    private static var dismissWorkItem: DispatchWorkItem?

    static func show(
        _ message: String,
        systemImage: String = "checkmark.circle.fill",
        duration: TimeInterval = 1.6,
        position: ToastPosition = .bottomCenter,
        iconTint: NSColor = .white,
        anchorPoint: NSPoint? = nil
    ) {
        dismissWorkItem?.cancel()
        window?.orderOut(nil)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let visual = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        visual.material = .hudWindow
        visual.state = .active
        visual.blendingMode = .behindWindow
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 12
        visual.layer?.masksToBounds = true
        visual.layer?.borderWidth = 0.75
        visual.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        icon.contentTintColor = iconTint
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false

        visual.addSubview(icon)
        visual.addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: visual.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: visual.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
        ])

        panel.contentView = visual
        visual.layoutSubtreeIfNeeded()
        let fittingSize = visual.fittingSize
        let width = min(420, max(140, fittingSize.width))
        let height: CGFloat = 40

        let anchor = anchorPoint ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let origin: NSPoint
            switch position {
            case .topCenter:
                origin = NSPoint(x: vf.midX - width / 2, y: vf.maxY - height - 22)
            case .bottomCenter:
                origin = NSPoint(x: vf.midX - width / 2, y: vf.minY + 80)
            case .nearCursor:
                var x = anchor.x - width / 2
                var y = anchor.y + 22
                if y + height > vf.maxY - 10 { y = anchor.y - height - 18 }
                x = max(vf.minX + 10, min(x, vf.maxX - width - 10))
                y = max(vf.minY + 10, y)
                origin = NSPoint(x: x, y: y)
            }
            panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        }

        panel.alphaValue = 1
        panel.displayIfNeeded()
        panel.orderFrontRegardless()

        window = panel

        let item = DispatchWorkItem { [weak panel] in
            panel?.orderOut(nil)
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }
}

// MARK: - Clipboard Helpers

@MainActor
enum ClipboardHelper {
    static func copyImage(_ cgImage: CGImage, pointSize: CGSize) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // Write a single NSPasteboardItem with PNG (and TIFF fallback/rep) instead of calling
        // setData + writeObjects([nsImage]), which appends TWO separate items and makes apps
        // like Apple Notes paste the screenshot twice.
        let item = NSPasteboardItem()
        if let png = cgImage.pngData() {
            item.setData(png, forType: .png)
        }
        let nsImage = NSImage(cgImage: cgImage, size: pointSize)
        if let tiff = nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
        ClipboardMonitor.shared.acknowledgeCurrentChangeCount()
    }

    static func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        ClipboardMonitor.shared.acknowledgeCurrentChangeCount()
    }
}
