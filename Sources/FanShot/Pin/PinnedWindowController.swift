import AppKit
import CoreGraphics
import UniformTypeIdentifiers

@MainActor
final class PinnedWindowController: NSWindowController {
    private let image: CGImage
    private let scaleFactor: CGFloat
    private let originalSize: NSSize
    private var currentZoom: CGFloat = 1.0
    private let onEdit: (CGImage, CGFloat) -> Void
    private let onOCR: (OCRResult) -> Void
    private let onCloseCallback: () -> Void

    init(
        image: CGImage,
        scaleFactor: CGFloat,
        onEdit: @escaping (CGImage, CGFloat) -> Void,
        onOCR: @escaping (OCRResult) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.image = image
        self.scaleFactor = max(1, scaleFactor)
        self.originalSize = NSSize(
            width: max(40, CGFloat(image.width) / max(1, scaleFactor)),
            height: max(40, CGFloat(image.height) / max(1, scaleFactor))
        )
        self.onEdit = onEdit
        self.onOCR = onOCR
        self.onCloseCallback = onClose

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: originalSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        super.init(window: panel)

        let view = PinnedImageView(
            frame: NSRect(origin: .zero, size: originalSize),
            image: image,
            controller: self
        )
        panel.contentView = view
        panel.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        window?.orderFrontRegardless()
    }

    func adjustZoom(deltaY: CGFloat) {
        guard let panel = window else { return }
        let factor: CGFloat = deltaY > 0 ? 1.06 : 0.94
        let nextZoom = max(0.2, min(4.0, currentZoom * factor))
        guard abs(nextZoom - currentZoom) > 0.001 else { return }

        let oldFrame = panel.frame
        currentZoom = nextZoom
        let newW = originalSize.width * currentZoom
        let newH = originalSize.height * currentZoom
        let newOrigin = NSPoint(x: oldFrame.midX - newW / 2, y: oldFrame.midY - newH / 2)
        panel.setFrame(NSRect(origin: newOrigin, size: NSSize(width: newW, height: newH)), display: true)
    }

    func resetZoom() {
        guard let panel = window else { return }
        let oldFrame = panel.frame
        currentZoom = 1.0
        let newOrigin = NSPoint(
            x: oldFrame.midX - originalSize.width / 2,
            y: oldFrame.midY - originalSize.height / 2
        )
        panel.setFrame(NSRect(origin: newOrigin, size: originalSize), display: true)
    }

    func setOpacity(_ alpha: CGFloat) {
        window?.alphaValue = alpha
    }

    func copyImage() {
        ClipboardHelper.copyImage(image, pointSize: originalSize)
        ToastHUD.show("已复制贴图", systemImage: "doc.on.doc.fill")
    }

    func saveImage() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = AppSettings.shared.suggestedFilename()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.directoryURL = URL(fileURLWithPath: AppSettings.shared.defaultSaveFolder)
        panel.begin { [image] response in
            guard response == .OK, let url = panel.url else { return }
            let ext = url.pathExtension.lowercased()
            let data = (ext == "jpg" || ext == "jpeg") ? image.jpegData() : image.pngData()
            if let data {
                try? data.write(to: url, options: .atomic)
                ToastHUD.show("已保存：\(url.lastPathComponent)")
            }
        }
    }

    func openInEditor() {
        onEdit(image, scaleFactor)
        closePin()
    }

    func runOCR() {
        Task { @MainActor in
            let result = await OCRService.shared.recognize(image: image)
            onOCR(result)
        }
    }

    func closePin() {
        window?.orderOut(nil)
        onCloseCallback()
    }
}

@MainActor
private final class PinnedImageView: NSView {
    private let image: CGImage
    private weak var controller: PinnedWindowController?
    private var isHovering = false
    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, image: CGImage, controller: PinnedWindowController) {
        self.image = image
        self.controller = controller
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.cornerRadius = 6
        self.layer?.masksToBounds = true
        self.layer?.borderWidth = 1
        self.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: bounds)

        if isHovering {
            ctx.setStrokeColor(NSColor(hex: 0x0A84FF).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(bounds.insetBy(dx: 1, dy: 1))

            // Compact bottom hint overlay on hover
            let text = "滚轮缩放 · 双击编辑 · 右键菜单" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let s = text.size(withAttributes: attrs)
            let pill = CGRect(x: (bounds.width - s.width - 14) / 2, y: 8, width: s.width + 14, height: 20)
            if bounds.width > s.width + 20 && bounds.height > 40 {
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.68).cgColor)
                ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 10, cornerHeight: 10, transform: nil))
                ctx.fillPath()
                text.draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + (20 - s.height) / 2), withAttributes: attrs)
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            controller?.openInEditor()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > 0.1 {
            controller?.adjustZoom(deltaY: event.scrollingDeltaY)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(makeItem("复制图片", action: #selector(handleCopy)))
        menu.addItem(makeItem("保存图片…", action: #selector(handleSave)))
        menu.addItem(makeItem("在编辑器中打开", action: #selector(handleEdit)))
        menu.addItem(makeItem("OCR 文字识别", action: #selector(handleOCR)))
        menu.addItem(.separator())

        let opacityMenu = NSMenu()
        for pct in [100, 80, 60, 40] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(handleOpacity(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            opacityMenu.addItem(item)
        }
        let opacityParent = NSMenuItem(title: "透明度", action: nil, keyEquivalent: "")
        opacityParent.submenu = opacityMenu
        menu.addItem(opacityParent)

        menu.addItem(makeItem("重置为 100% 大小", action: #selector(handleResetZoom)))
        menu.addItem(.separator())
        menu.addItem(makeItem("关闭贴图", action: #selector(handleClose)))
        return menu
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func handleCopy() { controller?.copyImage() }
    @objc private func handleSave() { controller?.saveImage() }
    @objc private func handleEdit() { controller?.openInEditor() }
    @objc private func handleOCR() { controller?.runOCR() }
    @objc private func handleResetZoom() { controller?.resetZoom() }
    @objc private func handleClose() { controller?.closePin() }
    @objc private func handleOpacity(_ sender: NSMenuItem) {
        controller?.setOpacity(CGFloat(sender.tag) / 100.0)
    }
}
