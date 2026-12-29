import AppKit
import CoreGraphics

@MainActor
final class CaptureOverlayView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private let snapshot: ScreenCaptureSnapshot
    private let pixelSampler: PixelSampler
    private weak var coordinator: CaptureOverlayCoordinator?
    private let initialMode: CaptureMode

    private var isWindowMode: Bool
    private var isColorPickerMode: Bool
    private var isRulerMode: Bool = false
    private var showMagnifier: Bool

    private var mousePos: CGPoint = .zero
    private var isDragging = false
    private var dragStart: CGPoint = .zero
    private var selectionRect: CGRect = .zero
    private var hoveredWindow: CapturableWindowInfo?
    private var rulerStart: CGPoint?
    private var rulerEnd: CGPoint?

    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, snapshot: ScreenCaptureSnapshot, mode: CaptureMode, coordinator: CaptureOverlayCoordinator) {
        self.snapshot = snapshot
        self.pixelSampler = PixelSampler(image: snapshot.image)
        self.initialMode = mode
        self.coordinator = coordinator
        self.isWindowMode = (mode == .window)
        self.isColorPickerMode = (mode == .colorPicker)
        self.showMagnifier = AppSettings.shared.showMagnifierByDefault || mode == .colorPicker
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.isOpaque = false

        // Initialize mouse position relative to this view if cursor is on this screen.
        let globalMouse = NSEvent.mouseLocation
        let localX = globalMouse.x - snapshot.screenFrame.minX
        let localY = snapshot.screenFrame.maxY - globalMouse.y
        self.mousePos = CGPoint(x: max(0, min(bounds.width, localX)), y: max(0, min(bounds.height, localY)))
        updateHoveredWindow()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Drawing

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Background screenshot is hosted in a static GPU-cached NSImageView underneath this view,
        // so we only draw the dim mask, selection frame, magnifier, and hint bar here.

        // 1. Dim overlay outside active selection / hovered window.
        let dimColor = isColorPickerMode
            ? NSColor.black.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.38)

        let activeRect: CGRect = {
            if isColorPickerMode { return .zero }
            if isRulerMode { return .zero }
            if isWindowMode, let win = hoveredWindow { return win.frame }
            return selectionRect.normalized
        }()

        if activeRect.width >= 1 && activeRect.height >= 1 {
            // Even-odd fill to punch a crystal-clear hole.
            ctx.saveGState()
            ctx.setFillColor(dimColor.cgColor)
            ctx.beginPath()
            ctx.addRect(bounds)
            ctx.addRect(activeRect)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            // Crisp border around active selection/window.
            let accent = isWindowMode ? NSColor(hex: 0x34C759) : NSColor(hex: 0x0A84FF)
            ctx.saveGState()
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(isWindowMode ? 2.5 : 1.5)
            ctx.stroke(activeRect.insetBy(dx: 0.5, dy: 0.5))
            ctx.restoreGState()

            // Subtle corner brackets for area selection.
            if !isWindowMode {
                drawCornerHandles(for: activeRect, color: .white, in: ctx)
            }

            // Dimensions pill above or inside selection.
            let pxW = Int(round(activeRect.width * snapshot.scaleFactor))
            let pxH = Int(round(activeRect.height * snapshot.scaleFactor))
            var badgeText = "\(pxW) × \(pxH)"
            if isWindowMode, let win = hoveredWindow, !win.ownerName.isEmpty {
                badgeText = "\(win.ownerName)  ·  \(pxW) × \(pxH)"
            }
            drawPillBadge(badgeText, anchorRect: activeRect, in: ctx)
        } else {
            ctx.setFillColor(dimColor.cgColor)
            ctx.fill(bounds)
        }

        // 3. Draw Pixel Ruler measurement if active.
        if isRulerMode {
            drawRulerOverlay(in: ctx)
        }

        // 4. Draw Magnifier Loupe near cursor.
        if showMagnifier && (!isDragging || selectionRect.width < 2 || isColorPickerMode || isRulerMode) {
            drawMagnifier(at: mousePos, in: ctx)
        }

        // 5. Draw compact bottom shortcut hint bar on the main/active screen.
        if bounds.contains(mousePos) {
            drawHintBar(in: ctx)
        }
    }

    private func drawCornerHandles(for rect: CGRect, color: NSColor, in ctx: CGContext) {
        let len = min(14, min(rect.width, rect.height) * 0.25)
        guard len >= 4 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(2.5)
        ctx.setLineCap(.round)

        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1)
        ]
        for (p, sx, sy) in corners {
            ctx.move(to: CGPoint(x: p.x + sx * len, y: p.y))
            ctx.addLine(to: p)
            ctx.addLine(to: CGPoint(x: p.x, y: p.y + sy * len))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawPillBadge(_ text: String, anchorRect: CGRect, in ctx: CGContext) {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pillW = size.width + 16
        let pillH: CGFloat = 24
        var x = anchorRect.minX
        var y = anchorRect.minY - pillH - 8
        if y < 8 { y = anchorRect.minY + 8 }
        if x + pillW > bounds.width - 8 { x = bounds.width - pillW - 8 }
        x = max(8, x)

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.78).cgColor)
        let path = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
        (text as NSString).draw(at: CGPoint(x: pillRect.minX + 8, y: pillRect.minY + (pillH - size.height) / 2), withAttributes: attrs)
        ctx.restoreGState()
    }

    private func drawRulerOverlay(in ctx: CGContext) {
        guard let start = rulerStart, let end = rulerEnd else {
            // Draw subtle crosshair guidelines across the screen in ruler mode
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(hex: 0xFF9500).withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: CGPoint(x: 0, y: mousePos.y))
            ctx.addLine(to: CGPoint(x: bounds.width, y: mousePos.y))
            ctx.move(to: CGPoint(x: mousePos.x, y: 0))
            ctx.addLine(to: CGPoint(x: mousePos.x, y: bounds.height))
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        let dx = end.x - start.x
        let dy = end.y - start.y
        let pxW = Int(round(abs(dx) * snapshot.scaleFactor))
        let pxH = Int(round(abs(dy) * snapshot.scaleFactor))
        let pxDiag = Int(round(hypot(dx, dy) * snapshot.scaleFactor))

        ctx.saveGState()
        // Horizontal and vertical projection lines
        ctx.setStrokeColor(NSColor(hex: 0xFF9500).withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.move(to: start)
        ctx.addLine(to: CGPoint(x: end.x, y: start.y))
        ctx.addLine(to: end)
        ctx.strokePath()

        // Direct measurement line
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setStrokeColor(NSColor(hex: 0xFF9500).cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()

        // Endpoint dots
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8))
        ctx.fillEllipse(in: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8))
        ctx.restoreGState()

        let text = "ΔX \(pxW)px · ΔY \(pxH)px · 直线 \(pxDiag)px"
        drawPillBadge(text, anchorRect: CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(dx), height: abs(dy)), in: ctx)
    }

    private func drawMagnifier(at point: CGPoint, in ctx: CGContext) {
        let gridRadius = 6 // 13x13 pixels
        let gridCount = gridRadius * 2 + 1
        let cellSize: CGFloat = 10
        let loupeSize = CGFloat(gridCount) * cellSize
        let infoHeight: CGFloat = 46
        let totalHeight = loupeSize + infoHeight

        // Position loupe offset from cursor, keeping it inside screen bounds.
        var lx = point.x + 22
        var ly = point.y + 22
        if lx + loupeSize > bounds.width - 10 { lx = point.x - loupeSize - 22 }
        if ly + totalHeight > bounds.height - 10 { ly = point.y - totalHeight - 22 }
        lx = max(10, lx)
        ly = max(10, ly)

        let px = Int(floor(point.x * snapshot.scaleFactor))
        let py = Int(floor(point.y * snapshot.scaleFactor))
        let cropRect = CGRect(
            x: px - gridRadius,
            y: py - gridRadius,
            width: gridCount,
            height: gridCount
        )

        let panelRect = CGRect(x: lx, y: ly, width: loupeSize, height: totalHeight)
        let loupeRect = CGRect(x: lx, y: ly, width: loupeSize, height: loupeSize)

        ctx.saveGState()
        // Outer card shadow & clip (compact blur for zero-lag redraws)
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        let cardPath = CGPath(roundedRect: panelRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setFillColor(NSColor(hex: 0x1C1C1E).cgColor)
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.addPath(cardPath)
        ctx.clip()

        // Pixel patch
        ctx.interpolationQuality = .none
        if let patch = snapshot.image.croppingTopLeft(cropRect) {
            // Compute draw offset if near image edges
            let drawX = lx + (max(0, -cropRect.minX)) * cellSize
            let drawY = ly + (max(0, -cropRect.minY)) * cellSize
            let drawW = CGFloat(patch.width) * cellSize
            let drawH = CGFloat(patch.height) * cellSize

            ctx.saveGState()
            ctx.translateBy(x: 0, y: drawY * 2 + drawH)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(patch, in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
            ctx.restoreGState()
        }

        // Subtle pixel grid
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<gridCount {
            let offset = CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: lx + offset, y: ly))
            ctx.addLine(to: CGPoint(x: lx + offset, y: ly + loupeSize))
            ctx.move(to: CGPoint(x: lx, y: ly + offset))
            ctx.addLine(to: CGPoint(x: lx + loupeSize, y: ly + offset))
        }
        ctx.strokePath()

        // Center pixel highlight box
        let centerRect = CGRect(
            x: lx + CGFloat(gridRadius) * cellSize,
            y: ly + CGFloat(gridRadius) * cellSize,
            width: cellSize,
            height: cellSize
        )
        ctx.setStrokeColor(NSColor(hex: 0x0A84FF).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(centerRect)

        // Separator between loupe and info footer
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.15).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: lx, y: ly + loupeSize))
        ctx.addLine(to: CGPoint(x: lx + loupeSize, y: ly + loupeSize))
        ctx.strokePath()

        // Color swatch + HEX + coordinates (O(1) direct buffer read)
        let sampleColor = pixelSampler.color(atTopLeftX: px, y: py)
        let swatchRect = CGRect(x: lx + 8, y: ly + loupeSize + 8, width: 14, height: 14)
        ctx.setFillColor(sampleColor.cgColor)
        ctx.addPath(CGPath(roundedRect: swatchRect, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor)
        ctx.setLineWidth(0.8)
        ctx.addPath(CGPath(roundedRect: swatchRect, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.strokePath()

        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        (sampleColor.hexString as NSString).draw(at: CGPoint(x: lx + 28, y: ly + loupeSize + 7), withAttributes: hexAttrs)

        let posStr = "X:\(px)  Y:\(py)"
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72)
        ]
        (posStr as NSString).draw(at: CGPoint(x: lx + 8, y: ly + loupeSize + 27), withAttributes: subAttrs)

        // Subtle outer border
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(cardPath)
        ctx.strokePath()
        ctx.restoreGState()

        _ = loupeRect
    }

    private func drawHintBar(in ctx: CGContext) {
        let modeHint: String
        if isColorPickerMode {
            modeHint = "点击复制色值 HEX  ·  ESC 取消"
        } else if isRulerMode {
            modeHint = "像素尺模式：拖拽测量距离  ·  R 退出尺子  ·  ESC 取消"
        } else if isWindowMode {
            modeHint = "点击复制  ·  ⌘点击贴图  ·  ⌥点击编辑  ·  Space 区域  ·  C 取色  ·  ESC 取消"
        } else {
            modeHint = "拖拽复制  ·  ⌘松开贴图  ·  ⌥松开编辑  ·  Space 窗口  ·  R 尺子  ·  C 取色  ·  ESC 取消"
        }

        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.95)
        ]
        let size = (modeHint as NSString).size(withAttributes: attrs)
        let barW = size.width + 28
        let barH: CGFloat = 30
        let barRect = CGRect(
            x: (bounds.width - barW) / 2,
            y: bounds.height - barH - 28,
            width: barW,
            height: barH
        )
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
        let path = CGPath(roundedRect: barRect, cornerWidth: 15, cornerHeight: 15, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.75)
        ctx.addPath(path)
        ctx.strokePath()
        (modeHint as NSString).draw(at: CGPoint(x: barRect.minX + 14, y: barRect.minY + (barH - size.height) / 2), withAttributes: attrs)
        ctx.restoreGState()
    }

    // MARK: - Window Hover Helper

    private func updateHoveredWindow() {
        hoveredWindow = snapshot.windows.first { $0.frame.contains(mousePos) }
    }

    private func currentPoint(for event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: max(0, min(bounds.width, p.x)), y: max(0, min(bounds.height, p.y)))
    }

    // MARK: - Mouse Events

    override func mouseMoved(with event: NSEvent) {
        mousePos = currentPoint(for: event)
        if isWindowMode {
            updateHoveredWindow()
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = currentPoint(for: event)
        mousePos = p

        if isColorPickerMode {
            let px = Int(floor(p.x * snapshot.scaleFactor))
            let py = Int(floor(p.y * snapshot.scaleFactor))
            coordinator?.finishWithColor(pixelSampler.color(atTopLeftX: px, y: py))
            return
        }

        if isRulerMode {
            isDragging = true
            rulerStart = p
            rulerEnd = p
            needsDisplay = true
            return
        }

        if isWindowMode {
            updateHoveredWindow()
            if let win = hoveredWindow {
                commitRect(win.frame, behaviorOverride: overrideBehavior(for: event.modifierFlags))
            }
            return
        }

        isDragging = true
        dragStart = p
        selectionRect = CGRect(origin: p, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = currentPoint(for: event)
        mousePos = p
        guard isDragging else { return }

        if isRulerMode {
            rulerEnd = p
            needsDisplay = true
            return
        }

        selectionRect = CGRect(
            x: dragStart.x,
            y: dragStart.y,
            width: p.x - dragStart.x,
            height: p.y - dragStart.y
        ).normalized
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false

        if isRulerMode {
            needsDisplay = true
            return
        }

        let rect = selectionRect.normalized
        if rect.width >= 4 && rect.height >= 4 {
            commitRect(rect, behaviorOverride: overrideBehavior(for: event.modifierFlags))
        } else {
            selectionRect = .zero
            needsDisplay = true
        }
    }

    override func cancelOperation(_ sender: Any?) {
        coordinator?.cancel()
    }

    override func rightMouseDown(with event: NSEvent) {
        coordinator?.cancel()
    }

    // MARK: - Keyboard Events

    override func keyDown(with event: NSEvent) {
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1

        switch keyCode {
        case 53: // ESC
            coordinator?.cancel()
        case 49: // Space
            if !isColorPickerMode {
                isWindowMode.toggle()
                isRulerMode = false
                selectionRect = .zero
                updateHoveredWindow()
                needsDisplay = true
            }
        case 36, 76: // Return / Enter
            if isColorPickerMode {
                let px = Int(floor(mousePos.x * snapshot.scaleFactor))
                let py = Int(floor(mousePos.y * snapshot.scaleFactor))
                coordinator?.finishWithColor(pixelSampler.color(atTopLeftX: px, y: py))
            } else if isWindowMode, let win = hoveredWindow {
                commitRect(win.frame, behaviorOverride: overrideBehavior(for: event.modifierFlags))
            } else if selectionRect.normalized.width >= 4 && selectionRect.normalized.height >= 4 {
                commitRect(selectionRect.normalized, behaviorOverride: overrideBehavior(for: event.modifierFlags))
            }
        case 123: moveCursor(dx: -step, dy: 0) // Left
        case 124: moveCursor(dx: step, dy: 0)  // Right
        case 125: moveCursor(dx: 0, dy: step)  // Down
        case 126: moveCursor(dx: 0, dy: -step) // Up
        default:
            switch chars {
            case "c":
                let px = Int(floor(mousePos.x * snapshot.scaleFactor))
                let py = Int(floor(mousePos.y * snapshot.scaleFactor))
                coordinator?.finishWithColor(pixelSampler.color(atTopLeftX: px, y: py))
            case "l":
                showMagnifier.toggle()
                needsDisplay = true
            case "r":
                if !isColorPickerMode {
                    isRulerMode.toggle()
                    isWindowMode = false
                    rulerStart = nil
                    rulerEnd = nil
                    needsDisplay = true
                }
            case "w": moveCursor(dx: 0, dy: -step)
            case "s": moveCursor(dx: 0, dy: step)
            case "a": moveCursor(dx: -step, dy: 0)
            case "d": moveCursor(dx: step, dy: 0)
            default:
                super.keyDown(with: event)
            }
        }
    }

    private func moveCursor(dx: CGFloat, dy: CGFloat) {
        mousePos = CGPoint(
            x: max(0, min(bounds.width, mousePos.x + dx)),
            y: max(0, min(bounds.height, mousePos.y + dy))
        )
        if isDragging && !isRulerMode {
            selectionRect = CGRect(
                x: dragStart.x,
                y: dragStart.y,
                width: mousePos.x - dragStart.x,
                height: mousePos.y - dragStart.y
            ).normalized
        } else if isWindowMode {
            updateHoveredWindow()
        }
        needsDisplay = true
    }

    private func overrideBehavior(for flags: NSEvent.ModifierFlags) -> PostCaptureBehavior? {
        if flags.contains(.command) { return .copyAndPin }
        if flags.contains(.option) { return .copyAndEdit }
        return nil
    }

    private func commitRect(_ pointRect: CGRect, behaviorOverride: PostCaptureBehavior? = nil) {
        let pixelRect = CGRect(
            x: pointRect.minX * snapshot.scaleFactor,
            y: pointRect.minY * snapshot.scaleFactor,
            width: pointRect.width * snapshot.scaleFactor,
            height: pointRect.height * snapshot.scaleFactor
        ).integral
        guard let cropped = snapshot.image.croppingTopLeft(pixelRect) else {
            coordinator?.cancel()
            return
        }
        coordinator?.finishWithImage(cropped, scaleFactor: snapshot.scaleFactor, mode: initialMode, behaviorOverride: behaviorOverride)
    }
}
