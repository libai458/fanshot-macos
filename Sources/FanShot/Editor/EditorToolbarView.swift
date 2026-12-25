import SwiftUI

struct EditorToolbarView: View {
    @ObservedObject var viewModel: EditorViewModel
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onOCR: () -> Void
    let onPin: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    let onApplyCrop: () -> Void
    let onCancelCrop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // Drawing tools group
            HStack(spacing: 2) {
                ForEach(AnnotationTool.allCases) { tool in
                    Button {
                        if viewModel.currentTool == .crop && tool != .crop {
                            onCancelCrop()
                        }
                        viewModel.currentTool = tool
                    } label: {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 28, height: 26)
                            .foregroundColor(viewModel.currentTool == tool ? .white : .primary)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(viewModel.currentTool == tool ? Color.accentColor : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("\(tool.label) (\(tool.shortcutKey))")
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))

            Divider().frame(height: 20)

            // Color swatches
            HStack(spacing: 4) {
                ForEach(Array(ColorPalette.swatches.enumerated()), id: \.offset) { _, nsColor in
                    let isSelected = viewModel.currentColor.hexString == nsColor.hexString
                    Button {
                        viewModel.currentColor = nsColor
                    } label: {
                        Circle()
                            .fill(Color(nsColor: nsColor))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isSelected ? Color.accentColor : Color.primary.opacity(0.25),
                                        lineWidth: isSelected ? 2 : 0.75
                                    )
                                    .padding(isSelected ? -2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(nsColor.hexString)
                }
            }

            Divider().frame(height: 20)

            // Stroke width presets
            HStack(spacing: 3) {
                ForEach([2.0, 3.5, 6.0], id: \.self) { w in
                    let active = abs(viewModel.currentLineWidth - w) < 0.5
                    Button {
                        viewModel.currentLineWidth = w
                    } label: {
                        Circle()
                            .fill(active ? Color.accentColor : Color.primary.opacity(0.55))
                            .frame(width: CGFloat(w + 4), height: CGFloat(w + 4))
                            .frame(width: 20, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(active ? Color.accentColor.opacity(0.15) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("线条粗细 \(Int(w))")
                }
            }

            Spacer(minLength: 6)

            // Crop confirm/cancel when active
            if viewModel.currentTool == .crop && viewModel.cropRect != nil {
                Button("应用裁剪") { onApplyCrop() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("取消") { onCancelCrop() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Divider().frame(height: 20)
            }

            // Undo / Redo
            HStack(spacing: 2) {
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .disabled(!viewModel.canUndo)
                .help("撤销 (⌘Z)")

                Button(action: onRedo) {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .disabled(!viewModel.canRedo)
                .help("重做 (⌘⇧Z)")
            }

            Divider().frame(height: 20)

            // Actions: OCR, Pin, Save, Copy
            HStack(spacing: 6) {
                Button(action: onOCR) {
                    HStack(spacing: 4) {
                        if viewModel.isRecognizingOCR {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "text.viewfinder")
                        }
                        Text("OCR")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("识别文字与二维码")

                Button(action: onPin) {
                    HStack(spacing: 4) {
                        Image(systemName: "pin.fill")
                        Text("贴图")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("置顶贴图 (⌘P)")

                Button(action: onSave) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.down")
                        Text("保存")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("保存图片 (⌘S)")

                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text("复制")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("复制到剪贴板 (⌘C)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
