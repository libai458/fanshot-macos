import Foundation
import Combine

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    @Published var defaultSaveFolder: String {
        didSet { defaults.set(defaultSaveFolder, forKey: "defaultSaveFolder") }
    }

    @Published var exportFormat: ExportImageFormat {
        didSet { defaults.set(exportFormat.rawValue, forKey: "exportFormat") }
    }

    @Published var jpegQuality: Double {
        didSet { defaults.set(jpegQuality, forKey: "jpegQuality") }
    }

    @Published var autoCopyOnCapture: Bool {
        didSet { defaults.set(autoCopyOnCapture, forKey: "autoCopyOnCapture") }
    }

    @Published var postCaptureBehavior: PostCaptureBehavior {
        didSet { defaults.set(postCaptureBehavior.rawValue, forKey: "postCaptureBehavior") }
    }

    @Published var leftClickStartsCapture: Bool {
        didSet { defaults.set(leftClickStartsCapture, forKey: "leftClickStartsCapture") }
    }

    @Published var showMagnifierByDefault: Bool {
        didSet { defaults.set(showMagnifierByDefault, forKey: "showMagnifierByDefault") }
    }

    @Published var maxHistoryCount: Int {
        didSet { defaults.set(maxHistoryCount, forKey: "maxHistoryCount") }
    }

    @Published var playSoundOnCapture: Bool {
        didSet { defaults.set(playSoundOnCapture, forKey: "playSoundOnCapture") }
    }

    @Published var filenamePrefix: String {
        didSet { defaults.set(filenamePrefix, forKey: "filenamePrefix") }
    }

    private init() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
        self.defaultSaveFolder = defaults.string(forKey: "defaultSaveFolder") ?? desktop
        if let raw = defaults.string(forKey: "exportFormat"), let fmt = ExportImageFormat(rawValue: raw) {
            self.exportFormat = fmt
        } else {
            self.exportFormat = .png
        }
        let q = defaults.double(forKey: "jpegQuality")
        self.jpegQuality = q > 0 ? q : 0.92
        self.autoCopyOnCapture = defaults.object(forKey: "autoCopyOnCapture") as? Bool ?? true
        if let raw = defaults.string(forKey: "postCaptureBehavior"),
           let behavior = PostCaptureBehavior(rawValue: raw) {
            self.postCaptureBehavior = behavior
        } else {
            self.postCaptureBehavior = .copyOnly
        }
        self.leftClickStartsCapture = defaults.object(forKey: "leftClickStartsCapture") as? Bool ?? true
        self.showMagnifierByDefault = defaults.object(forKey: "showMagnifierByDefault") as? Bool ?? true
        let maxH = defaults.integer(forKey: "maxHistoryCount")
        self.maxHistoryCount = maxH > 0 ? maxH : 20
        self.playSoundOnCapture = defaults.object(forKey: "playSoundOnCapture") as? Bool ?? false
        self.filenamePrefix = defaults.string(forKey: "filenamePrefix") ?? "FanShot"
    }

    func suggestedFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let cleanPrefix = filenamePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = cleanPrefix.isEmpty ? "FanShot" : cleanPrefix
        return "\(prefix)_\(formatter.string(from: Date())).\(exportFormat.fileExtension)"
    }
}
