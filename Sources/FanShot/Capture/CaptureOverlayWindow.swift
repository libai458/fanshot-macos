import AppKit
import QuartzCore

@MainActor
final class CaptureOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    let overlayView: CaptureOverlayView
    var onCancelKey: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancelKey?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            onCancelKey?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    init(snapshot: ScreenCaptureSnapshot, mode: CaptureMode, coordinator: CaptureOverlayCoordinator) {
        let viewFrame = NSRect(origin: .zero, size: snapshot.screenFrame.size)
        let overlay = CaptureOverlayView(
            frame: viewFrame,
            snapshot: snapshot,
            mode: mode,
            coordinator: coordinator
        )
        self.overlayView = overlay

        super.init(
            contentRect: snapshot.screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.setFrame(snapshot.screenFrame, display: false)
        self.level = .screenSaver
        self.isOpaque = false
        self.hasShadow = false
        self.backgroundColor = .clear
        self.animationBehavior = .none
        self.isReleasedWhenClosed = false
        self.displaysWhenScreenProfileChanges = false
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.hidesOnDeactivate = false

        // Host the frozen screenshot in a GPU-cached static NSImageView underneath the transparent
        // overlay so dragging / moving the mouse never redraws the full Retina bitmap.
        let container = NSView(frame: viewFrame)
        container.wantsLayer = true

        let imageView = NSImageView(frame: viewFrame)
        imageView.image = NSImage(cgImage: snapshot.image, size: snapshot.screenFrame.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]

        overlay.frame = viewFrame
        overlay.autoresizingMask = [.width, .height]

        container.addSubview(imageView)
        container.addSubview(overlay)
        self.contentView = container
    }
}

@MainActor
final class CaptureOverlayCoordinator {
    private var windows: [CaptureOverlayWindow] = []
    private var onComplete: ((CGImage, CGFloat, CaptureMode, PostCaptureBehavior?) -> Void)?
    private var onColorPicked: ((NSColor) -> Void)?
    private var onCancel: (() -> Void)?
    private var didFinish = false
    private var localKeyMonitor: Any?
    private var escapeHotKeyID: UInt32?

    func start(
        snapshots: [ScreenCaptureSnapshot],
        mode: CaptureMode,
        onComplete: @escaping (CGImage, CGFloat, CaptureMode, PostCaptureBehavior?) -> Void,
        onColorPicked: @escaping (NSColor) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onComplete = onComplete
        self.onColorPicked = onColorPicked
        self.onCancel = onCancel
        self.didFinish = false

        windows = snapshots.map { snapshot in
            let win = CaptureOverlayWindow(snapshot: snapshot, mode: mode, coordinator: self)
            win.onCancelKey = { [weak self] in self?.cancel() }
            return win
        }

        // Guarantee ESC works even if the borderless overlay doesn't win keyboard focus immediately
        // (common on menu bar / accessory apps). Unregistered immediately in teardown().
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            }
            return event
        }
        escapeHotKeyID = HotKeyManager.shared.register(keyCode: 53, modifiers: 0) { [weak self] in
            self?.cancel()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0

        let mouse = NSEvent.mouseLocation
        var keyWindow = windows.first
        for win in windows {
            if win.frame.contains(mouse) {
                keyWindow = win
            }
            win.displayIfNeeded()
            win.orderFrontRegardless()
        }

        NSCursor.crosshair.push()
        NSApp.activate(ignoringOtherApps: true)
        if let keyWindow {
            keyWindow.makeKeyAndOrderFront(nil)
            keyWindow.makeFirstResponder(keyWindow.overlayView)
        }

        NSAnimationContext.endGrouping()
        CATransaction.commit()

        // Re-assert keyboard focus on the next tick for macOS .accessory apps.
        DispatchQueue.main.async { [weak self, weak keyWindow] in
            guard let self, !self.didFinish, let keyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            keyWindow.makeKeyAndOrderFront(nil)
            keyWindow.makeFirstResponder(keyWindow.overlayView)
        }
    }

    func finishWithImage(_ image: CGImage, scaleFactor: CGFloat, mode: CaptureMode, behaviorOverride: PostCaptureBehavior? = nil) {
        guard !didFinish else { return }
        didFinish = true
        let callback = onComplete
        teardown()
        callback?(image, scaleFactor, mode, behaviorOverride)
    }

    func finishWithColor(_ color: NSColor) {
        guard !didFinish else { return }
        didFinish = true
        let callback = onColorPicked
        teardown()
        callback?(color)
    }

    func cancel() {
        guard !didFinish else { return }
        didFinish = true
        let callback = onCancel
        teardown()
        callback?()
    }

    private func teardown() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let id = escapeHotKeyID {
            HotKeyManager.shared.unregister(id: id)
            escapeHotKeyID = nil
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0

        NSCursor.pop()
        for win in windows {
            win.onCancelKey = nil
            win.orderOut(nil)
        }
        windows.removeAll()

        NSAnimationContext.endGrouping()
        CATransaction.commit()

        onComplete = nil
        onColorPicked = nil
        onCancel = nil
    }
}
