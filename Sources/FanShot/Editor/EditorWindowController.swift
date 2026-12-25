import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let viewModel: EditorViewModel
    private let canvasView: EditorCanvasView
    private let scrollView: NSScrollView
    private let onPinImage: (CGImage, CGFloat) -> Void
    private let onShowOCR: (OCRResult) -> Void
    private var onCloseCallback: (() -> Void)?
    private var cancellables = Set<AnyCancellable>()

    init(
        image: CGImage,
        scaleFactor: CGFloat,
        onPinImage: @escaping (CGImage, CGFloat) -> Void,
        onShowOCR: @escaping (OCRResult) -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.viewModel = EditorViewModel(image: image, scaleFactor: scaleFactor)
        self.canvasView = EditorCanvasView(viewModel: viewModel)
        self.scrollView = NSScrollView()
        self.onPinImage = onPinImage
        self.onShowOCR = onShowOCR
        self.onCloseCallback = onClose

        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "FanShot"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 320)
        super.init(window: window)
        window.delegate = self
        window.keyHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        setupLayout(in: window)
        observeViewModel()
        fitWindowToImage(window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayout(in window: NSWindow) {
        let container = NSView()
        container.wantsLayer = true

        let toolbarView = EditorToolbarView(
            viewModel: viewModel,
            onUndo: { [weak self] in self?.performUndo() },
            onRedo: { [weak self] in self?.performRedo() },
            onOCR: { [weak self] in self?.performOCR() },
            onPin: { [weak self] in self?.performPin() },
            onCopy: { [weak self] in self?.performCopy() },
            onSave: { [weak self] in self?.performSave() },
            onApplyCrop: { [weak self] in self?.performApplyCrop() },
            onCancelCrop: { [weak self] in self?.performCancelCrop() }
        )
        let toolbarHost = NSHostingView(rootView: toolbarView)
        toolbarHost.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Centered clip view so smaller screenshots sit neatly in the middle of the editor canvas backdrop.
        let clipView = CenteredClipView()
        clipView.backgroundColor = NSColor(windowBackgroundColor: true)
        clipView.drawsBackground = true
        scrollView.contentView = clipView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = canvasView

        // Subtle shadow around screenshot inside editor
        canvasView.wantsLayer = true
        canvasView.layer?.shadowColor = NSColor.black.cgColor
        canvasView.layer?.shadowOpacity = 0.18
        canvasView.layer?.shadowRadius = 10
        canvasView.layer?.shadowOffset = CGSize(width: 0, height: -2)

        container.addSubview(toolbarHost)
        container.addSubview(divider)
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            toolbarHost.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            toolbarHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            toolbarHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            divider.topAnchor.constraint(equalTo: toolbarHost.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        window.contentView = container
    }

    private func observeViewModel() {
        viewModel.$currentTool
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.canvasView.commitActiveTextIfNeeded()
                self?.window?.invalidateCursorRects(for: self?.canvasView ?? NSView())
                self?.canvasView.needsDisplay = true
            }
            .store(in: &cancellables)
    }

    private func fitWindowToImage(_ window: NSWindow) {
        let imgSize = viewModel.canvasPointSize
        let screenFrame = (NSScreen.main?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetW = min(screenFrame.width - 80, max(920, imgSize.width + 64))
        let targetH = min(screenFrame.height - 80, max(380, imgSize.height + 120))
        window.setContentSize(NSSize(width: targetW, height: targetH))
        window.center()
    }

    func showAndActivate() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Actions

    func performUndo() {
        canvasView.commitActiveTextIfNeeded()
        viewModel.undo()
        canvasView.syncFrame()
    }

    func performRedo() {
        canvasView.commitActiveTextIfNeeded()
        viewModel.redo()
        canvasView.syncFrame()
    }

    func performApplyCrop() {
        viewModel.applyCrop()
        canvasView.syncFrame()
        if let w = window {
            fitWindowToImage(w)
        }
    }

    func performCancelCrop() {
        viewModel.cancelCrop()
        canvasView.needsDisplay = true
    }

    func performCopy() {
        canvasView.commitActiveTextIfNeeded()
        guard let flattened = viewModel.renderFlattened() else { return }
        ClipboardHelper.copyImage(flattened, pointSize: viewModel.canvasPointSize)
        ToastHUD.show("已复制到剪贴板", systemImage: "doc.on.doc.fill")
    }

    func performSave() {
        canvasView.commitActiveTextIfNeeded()
        guard let flattened = viewModel.renderFlattened() else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = AppSettings.shared.suggestedFilename()
        panel.allowedContentTypes = [AppSettings.shared.exportFormat == .png ? .png : .jpeg]
        panel.directoryURL = URL(fileURLWithPath: AppSettings.shared.defaultSaveFolder)

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let ext = url.pathExtension.lowercased()
            let data: Data? = (ext == "jpg" || ext == "jpeg")
                ? flattened.jpegData(compressionQuality: AppSettings.shared.jpegQuality)
                : flattened.pngData()
            if let data {
                do {
                    try data.write(to: url, options: .atomic)
                    ToastHUD.show("已保存：\(url.lastPathComponent)", systemImage: "checkmark.circle.fill")
                } catch {
                    ToastHUD.show("保存失败", systemImage: "xmark.circle.fill")
                }
            }
        }
    }

    func performPin() {
        canvasView.commitActiveTextIfNeeded()
        guard let flattened = viewModel.renderFlattened() else { return }
        onPinImage(flattened, viewModel.scaleFactor)
        window?.close()
    }

    func performOCR() {
        canvasView.commitActiveTextIfNeeded()
        guard let flattened = viewModel.renderFlattened() else { return }
        viewModel.isRecognizingOCR = true
        Task { @MainActor in
            let result = await OCRService.shared.recognize(image: flattened)
            viewModel.isRecognizingOCR = false
            onShowOCR(result)
        }
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        // Don't steal keys while typing inside an inline text field.
        if window?.firstResponder is NSTextView || window?.firstResponder is NSTextField {
            return false
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags.contains(.command) {
            switch chars {
            case "c": performCopy(); return true
            case "s": performSave(); return true
            case "p": performPin(); return true
            case "z":
                if flags.contains(.shift) { performRedo() } else { performUndo() }
                return true
            case "w":
                window?.close()
                return true
            default:
                return false
            }
        }

        switch event.keyCode {
        case 51, 117: // Delete / Forward Delete
            viewModel.deleteSelected()
            canvasView.needsDisplay = true
            return true
        case 36, 76: // Enter
            if viewModel.currentTool == .crop && viewModel.cropRect != nil {
                performApplyCrop()
                return true
            }
        case 53: // Esc
            if viewModel.currentTool == .crop && viewModel.cropRect != nil {
                performCancelCrop()
                return true
            }
        default:
            break
        }

        if flags.isEmpty {
            if let matched = AnnotationTool.allCases.first(where: { $0.shortcutKey.lowercased() == chars }) {
                viewModel.currentTool = matched
                return true
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        canvasView.commitActiveTextIfNeeded()
        onCloseCallback?()
        onCloseCallback = nil
    }
}

private final class EditorWindow: NSWindow {
    var keyHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }
}

private final class CenteredClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        if doc.frame.width < rect.width {
            rect.origin.x = (doc.frame.width - rect.width) / 2
        }
        if doc.frame.height < rect.height {
            rect.origin.y = (doc.frame.height - rect.height) / 2
        }
        return rect
    }
}

private extension NSColor {
    convenience init(windowBackgroundColor: Bool) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? NSColor(hex: 0x1E1E22) : NSColor(hex: 0xE9EBEF)
        }
    }
}
