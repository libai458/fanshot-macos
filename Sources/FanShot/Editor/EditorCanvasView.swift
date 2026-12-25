import AppKit
import CoreGraphics

@MainActor
final class EditorViewModel: ObservableObject {
    @Published var baseImage: CGImage
    @Published var scaleFactor: CGFloat
    @Published var currentTool: AnnotationTool = .arrow
    @Published var currentColor: NSColor = NSColor(hex: 0xFF3B30)
    @Published var currentLineWidth: CGFloat = 3.0
    @Published var currentFontSize: CGFloat = 18.0
    @Published var mosaicIntensity: CGFloat = 14.0

    @Published var annotations: [Annotation] = []
    @Published var selectedAnnotationID: UUID?
    @Published var nextCounterNumber: Int = 1
    @Published var cropRect: CGRect?

    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var isRecognizingOCR: Bool = false

    private struct Snapshot {
        let baseImage: CGImage
        let annotations: [Annotation]
        let nextCounterNumber: Int
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    var canvasPointSize: CGSize {
        let s = max(1, scaleFactor)
        return CGSize(width: CGFloat(baseImage.width) / s, height: CGFloat(baseImage.height) / s)
    }

    init(image: CGImage, scaleFactor: CGFloat) {
        self.baseImage = image
        self.scaleFactor = max(1, scaleFactor)
    }

    func pushUndoState() {
        undoStack.append(Snapshot(baseImage: baseImage, annotations: annotations, nextCounterNumber: nextCounterNumber))
        if undoStack.count > 50 { undoStack.removeFirst() }
        redoStack.removeAll()
        syncUndoFlags()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(Snapshot(baseImage: baseImage, annotations: annotations, nextCounterNumber: nextCounterNumber))
        baseImage = prev.baseImage
        annotations = prev.annotations
        nextCounterNumber = prev.nextCounterNumber
        selectedAnnotationID = nil
        cropRect = nil
        syncUndoFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(baseImage: baseImage, annotations: annotations, nextCounterNumber: nextCounterNumber))
        baseImage = next.baseImage
        annotations = next.annotations
        nextCounterNumber = next.nextCounterNumber
        selectedAnnotationID = nil
        cropRect = nil
        syncUndoFlags()
    }

    func deleteSelected() {
        guard let id = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
        pushUndoState()
        annotations.remove(at: idx)
        selectedAnnotationID = nil
    }

    func applyCrop() {
        guard let rawCrop = cropRect?.normalized, rawCrop.width >= 8, rawCrop.height >= 8 else {
            cropRect = nil
            return
        }
        let canvasBounds = CGRect(origin: .zero, size: canvasPointSize)
        let clamped = rawCrop.intersection(canvasBounds)
        guard !clamped.isNull, clamped.width >= 8, clamped.height >= 8 else {
            cropRect = nil
            return
        }

        // Flatten current annotations first so mosaic/strokes stay aligned, then crop pixels cleanly.
        let source = renderFlattened() ?? baseImage
        let pixelRect = CGRect(
            x: clamped.minX * scaleFactor,
            y: clamped.minY * scaleFactor,
            width: clamped.width * scaleFactor,
            height: clamped.height * scaleFactor
        ).integral
        guard let cropped = source.croppingTopLeft(pixelRect) else {
            cropRect = nil
            return
        }

        pushUndoState()
        baseImage = cropped
        annotations.removeAll()
        selectedAnnotationID = nil
        cropRect = nil
    }

    func cancelCrop() {
        cropRect = nil
        if currentTool == .crop {
            currentTool = .select
        }
    }

    func renderFlattened() -> CGImage? {
        ImageRenderer.render(
            baseImage: baseImage,
            annotations: annotations,
            canvasPointSize: canvasPointSize
        )
    }

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }
}

@MainActor
final class EditorCanvasView: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    let viewModel: EditorViewModel
    private var activeDraft: Annotation?
    private var dragOffset: CGPoint = .zero
    private var isDraggingAnnotation = false
    private var didPushUndoForDrag = false
    private var cropDragStart: CGPoint?
    private var activeTextField: NSTextField?
    private var editingTextOrigin: CGPoint = .zero

    init(viewModel: EditorViewModel) {
        self.viewModel = viewModel
        super.init(frame: NSRect(origin: .zero, size: viewModel.canvasPointSize))
        self.wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        viewModel.canvasPointSize
    }

    func syncFrame() {
        let size = viewModel.canvasPointSize
        setFrameSize(size)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Subtle checkerboard behind image (in case of transparent areas)
        NSColor(white: 0.94, alpha: 1.0).setFill()
        bounds.fill()

        // Draw base image flipped into top-left coords
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(viewModel.baseImage, in: bounds)
        ctx.restoreGState()

        // Collect committed + active draft annotations
        var all = viewModel.annotations
        if let draft = activeDraft {
            all.append(draft)
        }

        // Draw mosaic/blur previews accurately using ImageRenderer filter
        let scaleX = CGFloat(viewModel.baseImage.width) / max(1, bounds.width)
        let scaleY = CGFloat(viewModel.baseImage.height) / max(1, bounds.height)
        for ann in all where ann.tool == .pixelate || ann.tool == .blur {
            let rect = ann.boundingRect.intersection(bounds)
            guard !rect.isNull, rect.width >= 2, rect.height >= 2 else { continue }
            let pixelRect = CGRect(
                x: rect.minX * scaleX,
                y: rect.minY * scaleY,
                width: rect.width * scaleX,
                height: rect.height * scaleY
            ).integral
            if let patch = ImageRenderer.applyFilter(
                to: viewModel.baseImage,
                topLeftRect: pixelRect,
                tool: ann.tool,
                intensity: ann.mosaicIntensity * max(1, (scaleX + scaleY) * 0.5)
            ) {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: rect.minY * 2 + rect.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(patch, in: rect)
                ctx.restoreGState()
            } else {
                ctx.setFillColor(NSColor.gray.withAlphaComponent(0.4).cgColor)
                ctx.fill(rect)
            }
            if activeDraft?.id == ann.id || viewModel.selectedAnnotationID == ann.id {
                ctx.saveGState()
                ctx.setStrokeColor(NSColor(hex: 0x0A84FF).cgColor)
                ctx.setLineWidth(1.2)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(rect)
                ctx.restoreGState()
            }
        }

        // Draw vector annotations & text
        for ann in all where ann.tool != .pixelate && ann.tool != .blur {
            ImageRenderer.drawAnnotation(ann, in: ctx)
        }

        // Draw selection highlight rectangle
        if let selectedID = viewModel.selectedAnnotationID,
           let selected = viewModel.annotations.first(where: { $0.id == selectedID }) {
            let r = selected.boundingRect.insetBy(dx: -4, dy: -4)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(hex: 0x0A84FF).cgColor)
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(r)
            ctx.restoreGState()
        }

        // Draw crop overlay
        if viewModel.currentTool == .crop, let crop = viewModel.cropRect?.normalized, crop.width >= 2, crop.height >= 2 {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.beginPath()
            ctx.addRect(bounds)
            ctx.addRect(crop)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(crop)

            // Rule of thirds grid
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(0.75)
            for i in 1...2 {
                let x = crop.minX + crop.width * CGFloat(i) / 3
                let y = crop.minY + crop.height * CGFloat(i) / 3
                ctx.move(to: CGPoint(x: x, y: crop.minY))
                ctx.addLine(to: CGPoint(x: x, y: crop.maxY))
                ctx.move(to: CGPoint(x: crop.minX, y: y))
                ctx.addLine(to: CGPoint(x: crop.maxX, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()

            let pxW = Int(round(crop.width * viewModel.scaleFactor))
            let pxH = Int(round(crop.height * viewModel.scaleFactor))
            let info = "\(pxW) × \(pxH)  (回车确认 / Esc 取消)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let s = info.size(withAttributes: attrs)
            let pill = CGRect(x: crop.minX, y: max(6, crop.minY - 28), width: s.width + 14, height: 22)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.78).cgColor)
            ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.fillPath()
            info.draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + (22 - s.height) / 2), withAttributes: attrs)
        }
    }

    // MARK: - Inline Text Input

    func commitActiveTextIfNeeded() {
        guard let tf = activeTextField else { return }
        let trimmed = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        tf.removeFromSuperview()
        activeTextField = nil
        if !trimmed.isEmpty {
            viewModel.pushUndoState()
            let ann = Annotation(
                tool: .text,
                start: editingTextOrigin,
                color: viewModel.currentColor,
                lineWidth: viewModel.currentLineWidth,
                fontSize: viewModel.currentFontSize,
                text: tf.stringValue
            )
            viewModel.annotations.append(ann)
            viewModel.selectedAnnotationID = ann.id
            needsDisplay = true
        }
        window?.makeFirstResponder(self)
    }

    private func beginTextInput(at point: CGPoint) {
        commitActiveTextIfNeeded()
        editingTextOrigin = point

        let tf = NSTextField(frame: NSRect(x: point.x - 4, y: point.y - 2, width: max(180, bounds.width - point.x - 16), height: viewModel.currentFontSize + 14))
        tf.font = .systemFont(ofSize: viewModel.currentFontSize, weight: .semibold)
        tf.textColor = viewModel.currentColor
        tf.backgroundColor = NSColor.black.withAlphaComponent(0.18)
        tf.drawsBackground = true
        tf.isBordered = true
        tf.focusRingType = .none
        tf.placeholderString = "输入文字，回车完成"
        tf.delegate = self
        tf.wantsLayer = true
        tf.layer?.cornerRadius = 4

        addSubview(tf)
        activeTextField = tf
        window?.makeFirstResponder(tf)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitActiveTextIfNeeded()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline(_:)) {
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(cancelOperation(_:)) {
            activeTextField?.removeFromSuperview()
            activeTextField = nil
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    // MARK: - Mouse Events

    private func pointInCanvas(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: max(0, min(bounds.width, p.x)), y: max(0, min(bounds.height, p.y)))
    }

    override func mouseDown(with event: NSEvent) {
        if activeTextField != nil {
            commitActiveTextIfNeeded()
            return
        }

        window?.makeFirstResponder(self)
        let p = pointInCanvas(event)

        switch viewModel.currentTool {
        case .select:
            if let hit = viewModel.annotations.reversed().first(where: { $0.hitTest(p) }) {
                viewModel.selectedAnnotationID = hit.id
                dragOffset = p
                isDraggingAnnotation = true
                didPushUndoForDrag = false
            } else {
                viewModel.selectedAnnotationID = nil
            }
            needsDisplay = true

        case .text:
            beginTextInput(at: p)

        case .counter:
            viewModel.pushUndoState()
            let num = viewModel.nextCounterNumber
            let ann = Annotation(
                tool: .counter,
                start: p,
                color: viewModel.currentColor,
                lineWidth: viewModel.currentLineWidth,
                counterNumber: num
            )
            viewModel.nextCounterNumber += 1
            viewModel.annotations.append(ann)
            viewModel.selectedAnnotationID = ann.id
            needsDisplay = true

        case .crop:
            cropDragStart = p
            viewModel.cropRect = CGRect(origin: p, size: .zero)
            needsDisplay = true

        case .pen, .highlighter:
            viewModel.selectedAnnotationID = nil
            activeDraft = Annotation(
                tool: viewModel.currentTool,
                start: p,
                end: p,
                points: [p],
                color: viewModel.currentColor,
                lineWidth: viewModel.currentLineWidth
            )
            needsDisplay = true

        case .arrow, .rect, .ellipse, .line, .pixelate, .blur:
            viewModel.selectedAnnotationID = nil
            activeDraft = Annotation(
                tool: viewModel.currentTool,
                start: p,
                end: p,
                color: viewModel.currentColor,
                lineWidth: viewModel.currentLineWidth,
                mosaicIntensity: viewModel.mosaicIntensity
            )
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = pointInCanvas(event)

        if viewModel.currentTool == .select, isDraggingAnnotation, let selectedID = viewModel.selectedAnnotationID,
           let idx = viewModel.annotations.firstIndex(where: { $0.id == selectedID }) {
            let dx = p.x - dragOffset.x
            let dy = p.y - dragOffset.y
            if abs(dx) > 0.2 || abs(dy) > 0.2 {
                if !didPushUndoForDrag {
                    viewModel.pushUndoState()
                    didPushUndoForDrag = true
                }
                viewModel.annotations[idx].translate(dx: dx, dy: dy)
                dragOffset = p
                needsDisplay = true
            }
            return
        }

        if viewModel.currentTool == .crop, let start = cropDragStart {
            viewModel.cropRect = CGRect(x: start.x, y: start.y, width: p.x - start.x, height: p.y - start.y).normalized
            needsDisplay = true
            return
        }

        guard var draft = activeDraft else { return }

        if draft.tool == .pen || draft.tool == .highlighter {
            if let last = draft.points.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 {
                draft.points.append(p)
            }
            draft.end = p
        } else {
            var target = p
            if event.modifierFlags.contains(.shift) {
                let dx = p.x - draft.start.x
                let dy = p.y - draft.start.y
                if draft.tool == .rect || draft.tool == .ellipse {
                    let side = max(abs(dx), abs(dy))
                    target = CGPoint(
                        x: draft.start.x + (dx >= 0 ? side : -side),
                        y: draft.start.y + (dy >= 0 ? side : -side)
                    )
                } else if draft.tool == .line || draft.tool == .arrow {
                    let angle = round(atan2(dy, dx) / (.pi / 4)) * (.pi / 4)
                    let len = hypot(dx, dy)
                    target = CGPoint(x: draft.start.x + cos(angle) * len, y: draft.start.y + sin(angle) * len)
                }
            }
            draft.end = target
        }

        activeDraft = draft
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingAnnotation {
            isDraggingAnnotation = false
            didPushUndoForDrag = false
            return
        }

        if viewModel.currentTool == .crop {
            cropDragStart = nil
            needsDisplay = true
            return
        }

        guard let draft = activeDraft else { return }
        activeDraft = nil

        let isValid: Bool
        switch draft.tool {
        case .pen, .highlighter:
            isValid = !draft.points.isEmpty
        case .rect, .ellipse, .pixelate, .blur:
            let r = draft.boundingRect
            isValid = r.width >= 3 && r.height >= 3
        case .arrow, .line:
            isValid = hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 4
        default:
            isValid = true
        }

        if isValid {
            viewModel.pushUndoState()
            viewModel.annotations.append(draft)
            needsDisplay = true
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor: NSCursor = {
            switch viewModel.currentTool {
            case .select: return .arrow
            case .text: return .iBeam
            default: return .crosshair
            }
        }()
        addCursorRect(bounds, cursor: cursor)
    }
}
