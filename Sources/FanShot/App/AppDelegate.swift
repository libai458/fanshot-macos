import AppKit
import Carbon
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlayCoordinator = CaptureOverlayCoordinator()
    private let ocrWindowController = OCRResultWindowController()
    private var editorControllers: [EditorWindowController] = []
    private var pinnedControllers: [UUID: PinnedWindowController] = [:]
    private var settingsWindow: NSWindow?
    private var isCapturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupStatusBar()
        registerGlobalHotKeys()

        // Prompt politely once if Screen Recording permission is not granted yet.
        if !ScreenCaptureService.shared.hasPermission(requestIfNeeded: false) {
            ToastHUD.show("首次使用请允许屏幕录制权限", systemImage: "camera.viewfinder", duration: 2.5)
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 FanShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.unregisterAll()
    }

    // MARK: - Status Bar

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "FanShot")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "FanShot — 轻量截图与标注"
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let areaItem = makeMenuItem("区域截图", symbol: "crop", key: "2", modifiers: [.command, .shift], action: #selector(actionAreaCapture))
        let winItem = makeMenuItem("窗口截图", symbol: "macwindow", key: "1", modifiers: [.command, .shift], action: #selector(actionWindowCapture))
        let fullItem = makeMenuItem("全屏截图", symbol: "rectangle.dashed", key: "3", modifiers: [.option, .shift], action: #selector(actionFullscreenCapture))
        let ocrItem = makeMenuItem("区域 OCR / 二维码识别", symbol: "text.viewfinder", key: "o", modifiers: [.option, .shift], action: #selector(actionOCRCapture))
        let colorItem = makeMenuItem("屏幕取色器", symbol: "eyedropper", key: "c", modifiers: [.option, .shift], action: #selector(actionColorPicker))

        menu.addItem(areaItem)
        menu.addItem(winItem)
        menu.addItem(fullItem)
        menu.addItem(.separator())
        menu.addItem(ocrItem)
        menu.addItem(colorItem)
        menu.addItem(.separator())

        // History submenu
        let historyMenu = NSMenu()
        let historyItems = HistoryManager.shared.items
        if historyItems.isEmpty {
            let empty = NSMenuItem(title: "暂无截图记录", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            historyMenu.addItem(empty)
        } else {
            for (index, item) in historyItems.prefix(12).enumerated() {
                let title = "\(item.displayTime)  ·  \(item.displaySize)"
                let menuItem = NSMenuItem(title: title, action: #selector(actionOpenHistory(_:)), keyEquivalent: "")
                menuItem.tag = index
                menuItem.target = self
                menuItem.image = HistoryManager.shared.loadThumbnail(for: item, maxSize: 28)
                historyMenu.addItem(menuItem)
            }
            historyMenu.addItem(.separator())
            let clearItem = NSMenuItem(title: "清空历史记录", action: #selector(actionClearHistory), keyEquivalent: "")
            clearItem.target = self
            historyMenu.addItem(clearItem)
        }
        let historyParent = NSMenuItem(title: "最近截图 (\(historyItems.count))", action: nil, keyEquivalent: "")
        historyParent.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        historyParent.submenu = historyMenu
        menu.addItem(historyParent)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(actionOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出 FanShot", action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeMenuItem(
        _ title: String,
        symbol: String,
        key: String,
        modifiers: NSEvent.ModifierFlags,
        action: Selector
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    // MARK: - Global Hotkeys

    private func registerGlobalHotKeys() {
        let cmdShift = UInt32(cmdKey | shiftKey)
        let optShift = UInt32(optionKey | shiftKey)

        HotKeyManager.shared.register(keyCode: UInt32(kVK_ANSI_2), modifiers: cmdShift) { [weak self] in
            self?.startCapture(mode: .area, fromMenu: false)
        }
        HotKeyManager.shared.register(keyCode: UInt32(kVK_ANSI_1), modifiers: cmdShift) { [weak self] in
            self?.startCapture(mode: .window, fromMenu: false)
        }
        HotKeyManager.shared.register(keyCode: UInt32(kVK_ANSI_3), modifiers: optShift) { [weak self] in
            self?.startCapture(mode: .fullscreen, fromMenu: false)
        }
        HotKeyManager.shared.register(keyCode: UInt32(kVK_ANSI_O), modifiers: optShift) { [weak self] in
            self?.startCapture(mode: .ocr, fromMenu: false)
        }
        HotKeyManager.shared.register(keyCode: UInt32(kVK_ANSI_C), modifiers: optShift) { [weak self] in
            self?.startCapture(mode: .colorPicker, fromMenu: false)
        }
    }

    // MARK: - Menu Actions

    @objc private func actionAreaCapture() { startCapture(mode: .area, fromMenu: true) }
    @objc private func actionWindowCapture() { startCapture(mode: .window, fromMenu: true) }
    @objc private func actionFullscreenCapture() { startCapture(mode: .fullscreen, fromMenu: true) }
    @objc private func actionOCRCapture() { startCapture(mode: .ocr, fromMenu: true) }
    @objc private func actionColorPicker() { startCapture(mode: .colorPicker, fromMenu: true) }

    @objc private func actionOpenHistory(_ sender: NSMenuItem) {
        let items = HistoryManager.shared.items
        guard sender.tag >= 0, sender.tag < items.count else { return }
        let item = items[sender.tag]
        if let cg = HistoryManager.shared.loadImage(for: item) {
            openEditor(image: cg, scaleFactor: item.scaleFactor)
        }
    }

    @objc private func actionClearHistory() {
        HistoryManager.shared.clearAll()
        ToastHUD.show("已清空历史记录")
    }

    @objc private func actionOpenSettings() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "FanShot 偏好设置"
        win.isReleasedWhenClosed = false
        win.contentView = NSHostingView(rootView: SettingsView())
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = win
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Capture Pipeline

    private func startCapture(mode: CaptureMode, fromMenu: Bool) {
        guard !isCapturing else { return }
        isCapturing = true

        let launchCapture: @MainActor @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                do {
                    let snapshots = try await ScreenCaptureService.shared.captureAllScreens(excludingOwnPID: true)
                    if mode == .fullscreen {
                        self.isCapturing = false
                        let mouse = NSEvent.mouseLocation
                        let target = snapshots.first(where: { $0.screenFrame.contains(mouse) }) ?? snapshots[0]
                        self.handleCapturedImage(target.image, scaleFactor: target.scaleFactor, mode: mode)
                        return
                    }

                    self.overlayCoordinator.start(
                        snapshots: snapshots,
                        mode: mode,
                        onComplete: { [weak self] image, scale, finishedMode in
                            self?.isCapturing = false
                            self?.handleCapturedImage(image, scaleFactor: scale, mode: finishedMode)
                        },
                        onColorPicked: { [weak self] color in
                            self?.isCapturing = false
                            let hex = color.hexString
                            ClipboardHelper.copyText(hex)
                            ToastHUD.show("已复制色值 \(hex)", systemImage: "eyedropper.halffull")
                        },
                        onCancel: { [weak self] in
                            self?.isCapturing = false
                        }
                    )
                } catch {
                    self.isCapturing = false
                    self.showPermissionOrErrorAlert(error)
                }
            }
        }

        if fromMenu {
            // Brief yield only when launched from status menu so the menu closes cleanly before snapshot.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: launchCapture)
        } else {
            // Instant zero-delay launch for global hotkeys.
            launchCapture()
        }
    }

    private func handleCapturedImage(_ image: CGImage, scaleFactor: CGFloat, mode: CaptureMode) {
        if AppSettings.shared.playSoundOnCapture {
            NSSound(named: "Tink")?.play()
        }

        if mode == .ocr {
            ToastHUD.show("正在识别文字…", systemImage: "text.viewfinder", duration: 1.0)
            Task { @MainActor in
                let result = await OCRService.shared.recognize(image: image)
                if !result.text.isEmpty {
                    ClipboardHelper.copyText(result.text)
                }
                ocrWindowController.show(result: result)
            }
            return
        }

        HistoryManager.shared.record(image: image, scaleFactor: scaleFactor)

        let pointSize = CGSize(width: CGFloat(image.width) / max(1, scaleFactor), height: CGFloat(image.height) / max(1, scaleFactor))
        if AppSettings.shared.autoCopyOnCapture {
            ClipboardHelper.copyImage(image, pointSize: pointSize)
        }

        if AppSettings.shared.openEditorAfterAreaCapture || mode == .fullscreen {
            openEditor(image: image, scaleFactor: scaleFactor)
        } else {
            ToastHUD.show("已截图并复制到剪贴板", systemImage: "checkmark.circle.fill")
        }
    }

    private func openEditor(image: CGImage, scaleFactor: CGFloat) {
        var controllerRef: EditorWindowController?
        let controller = EditorWindowController(
            image: image,
            scaleFactor: scaleFactor,
            onPinImage: { [weak self] pinnedCG, pinnedScale in
                self?.openPin(image: pinnedCG, scaleFactor: pinnedScale)
            },
            onShowOCR: { [weak self] result in
                self?.ocrWindowController.show(result: result)
            },
            onClose: { [weak self] in
                if let ref = controllerRef {
                    self?.editorControllers.removeAll { $0 === ref }
                }
            }
        )
        controllerRef = controller
        editorControllers.append(controller)
        controller.showAndActivate()
    }

    private func openPin(image: CGImage, scaleFactor: CGFloat) {
        let id = UUID()
        let pin = PinnedWindowController(
            image: image,
            scaleFactor: scaleFactor,
            onEdit: { [weak self] cg, scale in
                self?.openEditor(image: cg, scaleFactor: scale)
            },
            onOCR: { [weak self] result in
                self?.ocrWindowController.show(result: result)
            },
            onClose: { [weak self] in
                self?.pinnedControllers.removeValue(forKey: id)
            }
        )
        pinnedControllers[id] = pin
        pin.show()
    }

    private func showPermissionOrErrorAlert(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "无法开始截图"
        alert.informativeText = error.localizedDescription
        if let capError = error as? ScreenCaptureError, case .permissionDenied = capError {
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                ScreenCaptureService.shared.openScreenRecordingSettings()
            }
        } else {
            alert.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
