import AppKit
import QuartzCore

@MainActor
final class CaptureOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    let overlayView: CaptureOverlayView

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

        windows = snapshots.map { CaptureOverlayWindow(snapshot: $0, mode: mode, coordinator: self) }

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
            keyWindow.makeKey()
            keyWindow.makeFirstResponder(keyWindow.overlayView)
        }

        NSAnimationContext.endGrouping()
        CATransaction.commit()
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0

        NSCursor.pop()
        for win in windows {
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
