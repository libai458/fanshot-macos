import AppKit
import CoreGraphics
import ScreenCaptureKit

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未授予屏幕录制权限。请在“系统设置 → 隐私与安全性 → 屏幕录制”中允许 FanShot。"
        case .displayNotFound:
            return "未找到可用的显示器。"
        case .captureFailed(let detail):
            return "截图失败：\(detail)"
        }
    }
}

@MainActor
final class ScreenCaptureService {
    static let shared = ScreenCaptureService()
    private init() {}

    func hasPermission(requestIfNeeded: Bool = false) -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        if requestIfNeeded {
            return CGRequestScreenCaptureAccess()
        }
        return false
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures all currently attached displays via ScreenCaptureKit, along with visible window bounds
    /// converted into each screen's top-left local overlay coordinate system.
    func captureAllScreens(excludingOwnPID: Bool = true) async throws -> [ScreenCaptureSnapshot] {
        // Call ScreenCaptureKit directly instead of pre-throwing from CGRequestScreenCaptureAccess(),
        // because CGRequestScreenCaptureAccess() shows the system prompt asynchronously and returns
        // false immediately, causing a duplicate custom alert right on top of the system dialog.
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch let error as NSError {
            if error.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && (error.code == -3801 || error.code == -3802) {
                throw ScreenCaptureError.permissionDenied
            }
            if !hasPermission(requestIfNeeded: false) {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let nsScreens = NSScreen.screens
        guard !nsScreens.isEmpty else {
            throw ScreenCaptureError.displayNotFound
        }

        let excludedApps = excludingOwnPID
            ? content.applications.filter { $0.processID == myPID }
            : []

        // Build ordered front-to-back window list from CGWindowListCopyWindowInfo for exact Z-order.
        let orderedWindows = fetchOrderedWindows(excludingPID: excludingOwnPID ? myPID : nil)

        var snapshots: [ScreenCaptureSnapshot] = []
        for nsScreen in nsScreens {
            guard let displayID = nsScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                continue
            }

            let scale = nsScreen.backingScaleFactor
            let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int(round(nsScreen.frame.width * scale))
            config.height = Int(round(nsScreen.frame.height * scale))
            config.scalesToFit = false
            config.showsCursor = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB

            let cgImage: CGImage
            do {
                cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            } catch {
                throw ScreenCaptureError.captureFailed(error.localizedDescription)
            }

            // Convert Quartz global top-left window rects into this screen's local top-left overlay coords.
            let quartzDisplayBounds = CGDisplayBounds(displayID)
            let localWindows: [CapturableWindowInfo] = orderedWindows.compactMap { win in
                let clipped = win.frame.intersection(quartzDisplayBounds)
                guard !clipped.isNull, clipped.width >= 20, clipped.height >= 20 else { return nil }
                let localRect = CGRect(
                    x: clipped.origin.x - quartzDisplayBounds.origin.x,
                    y: clipped.origin.y - quartzDisplayBounds.origin.y,
                    width: clipped.width,
                    height: clipped.height
                )
                return CapturableWindowInfo(
                    id: win.id,
                    frame: localRect,
                    title: win.title,
                    ownerName: win.ownerName
                )
            }

            snapshots.append(
                ScreenCaptureSnapshot(
                    displayID: displayID,
                    screenFrame: nsScreen.frame,
                    scaleFactor: scale,
                    image: cgImage,
                    windows: localWindows
                )
            )
        }

        if snapshots.isEmpty {
            throw ScreenCaptureError.displayNotFound
        }
        return snapshots
    }

    private func fetchOrderedWindows(excludingPID: pid_t?) -> [CapturableWindowInfo] {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var result: [CapturableWindowInfo] = []
        for dict in infoList {
            guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = dict[kCGWindowAlpha as String] as? Double, alpha > 0.01 else { continue }
            if let pid = dict[kCGWindowOwnerPID as String] as? pid_t, pid == excludingPID {
                continue
            }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"],
                  let y = boundsDict["Y"],
                  let w = boundsDict["Width"],
                  let h = boundsDict["Height"],
                  w >= 30, h >= 30 else {
                continue
            }
            let winID = CGWindowID(dict[kCGWindowNumber as String] as? UInt32 ?? 0)
            let owner = dict[kCGWindowOwnerName as String] as? String ?? ""
            let title = dict[kCGWindowName as String] as? String ?? ""
            result.append(
                CapturableWindowInfo(
                    id: winID,
                    frame: CGRect(x: x, y: y, width: w, height: h),
                    title: title,
                    ownerName: owner
                )
            )
        }
        return result
    }
}
