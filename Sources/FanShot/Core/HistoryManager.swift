import AppKit
import Foundation

@MainActor
final class HistoryManager: ObservableObject {
    static let shared = HistoryManager()

    @Published private(set) var items: [CaptureHistoryItem] = []

    private let folderURL: URL
    private let metadataURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folderURL = appSupport.appendingPathComponent("FanShot/History", isDirectory: true)
        metadataURL = folderURL.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        load()
    }

    func record(image: CGImage, scaleFactor: CGFloat) {
        guard let png = image.pngData() else { return }
        let id = UUID()
        let filename = "\(id.uuidString).png"
        let fileURL = folderURL.appendingPathComponent(filename)
        do {
            try png.write(to: fileURL, options: .atomic)
        } catch {
            return
        }

        let item = CaptureHistoryItem(
            id: id,
            timestamp: Date(),
            width: image.width,
            height: image.height,
            scaleFactor: scaleFactor,
            filename: filename
        )
        items.insert(item, at: 0)

        let maxCount = max(5, AppSettings.shared.maxHistoryCount)
        while items.count > maxCount {
            let removed = items.removeLast()
            let oldURL = folderURL.appendingPathComponent(removed.filename)
            try? FileManager.default.removeItem(at: oldURL)
        }
        save()
    }

    func loadImage(for item: CaptureHistoryItem) -> CGImage? {
        let url = folderURL.appendingPathComponent(item.filename)
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              let cg = rep.cgImage else {
            return nil
        }
        return cg
    }

    func loadThumbnail(for item: CaptureHistoryItem, maxSize: CGFloat = 36) -> NSImage? {
        guard let cg = loadImage(for: item) else { return nil }
        let ratio = min(maxSize / CGFloat(cg.width), maxSize / CGFloat(cg.height), 1.0)
        let size = NSSize(width: max(12, CGFloat(cg.width) * ratio), height: max(12, CGFloat(cg.height) * ratio))
        let img = NSImage(size: size)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size))
        img.unlockFocus()
        return img
    }

    func clearAll() {
        for item in items {
            let url = folderURL.appendingPathComponent(item.filename)
            try? FileManager.default.removeItem(at: url)
        }
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([CaptureHistoryItem].self, from: data) else {
            return
        }
        items = decoded.filter { FileManager.default.fileExists(atPath: folderURL.appendingPathComponent($0.filename).path) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }
}
