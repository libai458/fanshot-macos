import AppKit
import Foundation

// MARK: - Capture Modes

enum CaptureMode: String, Sendable {
    case area
    case window
    case fullscreen
    case ocr
    case colorPicker
}

enum PostCaptureBehavior: String, CaseIterable, Identifiable, Codable, Sendable {
    case copyOnly
    case copyAndEdit
    case copyAndPin

    var id: String { rawValue }

    var label: String {
        switch self {
        case .copyOnly: return "仅复制到剪贴板（极速）"
        case .copyAndEdit: return "复制并打开编辑器"
        case .copyAndPin: return "复制并置顶贴图"
        }
    }
}

enum ToastPosition: String, CaseIterable, Identifiable, Codable, Sendable {
    case topCenter
    case bottomCenter
    case nearCursor

    var id: String { rawValue }

    var label: String {
        switch self {
        case .topCenter: return "屏幕顶部"
        case .bottomCenter: return "屏幕底部"
        case .nearCursor: return "鼠标附近"
        }
    }
}

enum ExportImageFormat: String, CaseIterable, Identifiable, Codable {
    case png = "PNG"
    case jpeg = "JPEG"

    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }
}

// MARK: - Annotation Tools

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select
    case arrow
    case rect
    case ellipse
    case line
    case pen
    case highlighter
    case text
    case counter
    case pixelate
    case blur
    case crop

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return "选择"
        case .arrow: return "箭头"
        case .rect: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .pen: return "画笔"
        case .highlighter: return "荧光笔"
        case .text: return "文字"
        case .counter: return "序号"
        case .pixelate: return "马赛克"
        case .blur: return "模糊"
        case .crop: return "裁剪"
        }
    }

    var shortcutKey: String {
        switch self {
        case .select: return "V"
        case .arrow: return "A"
        case .rect: return "R"
        case .ellipse: return "O"
        case .line: return "L"
        case .pen: return "P"
        case .highlighter: return "H"
        case .text: return "T"
        case .counter: return "N"
        case .pixelate: return "M"
        case .blur: return "B"
        case .crop: return "X"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle.fill"
        case .pixelate: return "checkerboard.rectangle"
        case .blur: return "drop.halffull"
        case .crop: return "crop"
        }
    }

    var isDrawingTool: Bool {
        self != .select && self != .crop
    }
}

// MARK: - Annotation Model

struct Annotation: Identifiable, Equatable {
    let id: UUID
    var tool: AnnotationTool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint]
    var color: NSColor
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var text: String
    var counterNumber: Int
    var mosaicIntensity: CGFloat

    init(
        id: UUID = UUID(),
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint? = nil,
        points: [CGPoint] = [],
        color: NSColor = NSColor(hex: 0xFF3B30),
        lineWidth: CGFloat = 3.0,
        fontSize: CGFloat = 18.0,
        text: String = "",
        counterNumber: Int = 1,
        mosaicIntensity: CGFloat = 12.0
    ) {
        self.id = id
        self.tool = tool
        self.start = start
        self.end = end ?? start
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.text = text
        self.counterNumber = counterNumber
        self.mosaicIntensity = mosaicIntensity
    }

    static func == (lhs: Annotation, rhs: Annotation) -> Bool {
        lhs.id == rhs.id &&
        lhs.tool == rhs.tool &&
        lhs.start == rhs.start &&
        lhs.end == rhs.end &&
        lhs.points == rhs.points &&
        lhs.color.hexString == rhs.color.hexString &&
        lhs.lineWidth == rhs.lineWidth &&
        lhs.fontSize == rhs.fontSize &&
        lhs.text == rhs.text &&
        lhs.counterNumber == rhs.counterNumber &&
        lhs.mosaicIntensity == rhs.mosaicIntensity
    }

    var boundingRect: CGRect {
        switch tool {
        case .pen, .highlighter:
            guard let first = points.first else {
                return CGRect(origin: start, size: .zero)
            }
            var minX = first.x, maxX = first.x
            var minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            let pad = max(lineWidth, 6)
            return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
        case .counter:
            let radius = max(14, 10 + lineWidth * 1.4)
            return CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
        case .text:
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let display = text.isEmpty ? " " : text
            let size = (display as NSString).boundingRect(
                with: CGSize(width: 2000, height: 2000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            ).size
            return CGRect(x: start.x - 4, y: start.y - 2, width: max(40, size.width + 12), height: max(fontSize + 8, size.height + 8))
        case .rect, .ellipse, .pixelate, .blur:
            return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).normalized
        case .arrow, .line:
            let pad = max(10, lineWidth * 2.5)
            return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
                .normalized
                .insetBy(dx: -pad, dy: -pad)
        case .select, .crop:
            return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).normalized
        }
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        start = CGPoint(x: start.x + dx, y: start.y + dy)
        end = CGPoint(x: end.x + dx, y: end.y + dy)
        if !points.isEmpty {
            points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }

    func hitTest(_ point: CGPoint) -> Bool {
        switch tool {
        case .arrow, .line:
            return distanceFromPoint(point, toSegmentFrom: start, to: end) <= max(10, lineWidth * 2.5)
        case .pen, .highlighter:
            guard points.count >= 2 else {
                return hypot(point.x - start.x, point.y - start.y) <= max(12, lineWidth * 2)
            }
            let threshold = max(10, lineWidth * (tool == .highlighter ? 1.8 : 2.0))
            for i in 0..<(points.count - 1) {
                if distanceFromPoint(point, toSegmentFrom: points[i], to: points[i + 1]) <= threshold {
                    return true
                }
            }
            return false
        case .rect:
            let r = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).normalized
            let outer = r.insetBy(dx: -max(8, lineWidth), dy: -max(8, lineWidth))
            let inner = r.insetBy(dx: max(8, lineWidth), dy: max(8, lineWidth))
            return outer.contains(point) && (inner.isEmpty || !inner.contains(point))
        case .ellipse:
            let r = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).normalized
            guard r.width > 1, r.height > 1 else { return false }
            let rx = r.width / 2, ry = r.height / 2
            let nx = (point.x - r.midX) / rx
            let ny = (point.y - r.midY) / ry
            let dist = hypot(nx, ny)
            let tol = max(0.18, Double(lineWidth + 8) / Double(min(rx, ry)))
            return abs(dist - 1.0) <= tol
        case .counter, .text, .pixelate, .blur:
            return boundingRect.insetBy(dx: -4, dy: -4).contains(point)
        case .select, .crop:
            return false
        }
    }

    private func distanceFromPoint(_ p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        return hypot(p.x - projX, p.y - projY)
    }
}

// MARK: - Window Snapshot Info

struct CapturableWindowInfo: Identifiable {
    let id: CGWindowID
    let frame: CGRect // AppKit/Quartz top-left global coordinates
    let title: String
    let ownerName: String
}

struct ScreenCaptureSnapshot {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect // AppKit global coordinates (bottom-left origin)
    let scaleFactor: CGFloat
    let image: CGImage
    let windows: [CapturableWindowInfo] // In overlay view coordinates (top-left origin relative to this screen)
}

// MARK: - OCR / QR Result

struct OCRResult {
    let text: String
    let qrCodes: [String]
    let lineCount: Int
}

// MARK: - History Record

struct CaptureHistoryItem: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let width: Int
    let height: Int
    let scaleFactor: CGFloat
    let filename: String

    var displaySize: String { "\(width) × \(height)" }
    var displayTime: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: timestamp)
    }
}

// MARK: - Palette Presets

enum ColorPalette {
    static let swatches: [NSColor] = [
        NSColor(hex: 0xFF3B30), // Red
        NSColor(hex: 0xFF9500), // Orange
        NSColor(hex: 0xFFCC00), // Yellow
        NSColor(hex: 0x34C759), // Green
        NSColor(hex: 0x007AFF), // Blue
        NSColor(hex: 0xAF52DE), // Purple
        NSColor(hex: 0x1C1C1E), // Charcoal
        NSColor(hex: 0xFFFFFF)  // White
    ]
}
