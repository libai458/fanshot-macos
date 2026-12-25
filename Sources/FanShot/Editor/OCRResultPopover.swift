import AppKit
import SwiftUI

struct OCRResultView: View {
    let result: OCRResult
    @State private var editableText: String
    let onClose: () -> Void

    init(result: OCRResult, onClose: @escaping () -> Void) {
        self.result = result
        self._editableText = State(initialValue: result.text)
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("识别结果", systemImage: "text.viewfinder")
                    .font(.headline)
                Spacer()
                if result.lineCount > 0 {
                    Text("\(result.lineCount) 行")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if !result.qrCodes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("二维码 / 条码", systemImage: "qrcode")
                        .font(.subheadline.weight(.semibold))
                    ForEach(result.qrCodes, id: \.self) { payload in
                        HStack(spacing: 8) {
                            Text(payload)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(2)
                                .textSelection(.enabled)
                            Spacer()
                            Button("复制") {
                                ClipboardHelper.copyText(payload)
                                ToastHUD.show("已复制二维码内容")
                            }
                            .controlSize(.small)
                            if let url = URL(string: payload), url.scheme?.hasPrefix("http") == true {
                                Button("打开") {
                                    NSWorkspace.shared.open(url)
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    }
                }
            }

            if editableText.isEmpty && result.qrCodes.isEmpty {
                Text("未识别到文字或二维码。")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            } else {
                TextEditor(text: $editableText)
                    .font(.system(size: 13))
                    .frame(minHeight: 140)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            }

            HStack {
                Spacer()
                Button("关闭", action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button("复制全部文字") {
                    ClipboardHelper.copyText(editableText)
                    ToastHUD.show("已复制识别文字")
                }
                .buttonStyle(.borderedProminent)
                .disabled(editableText.isEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 440, minHeight: 260)
    }
}

@MainActor
final class OCRResultWindowController {
    private var window: NSWindow?

    func show(result: OCRResult) {
        window?.close()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "FanShot — OCR 与二维码识别"
        panel.isFloatingPanel = true
        panel.level = .floating

        let view = OCRResultView(result: result) { [weak panel] in
            panel?.close()
        }
        panel.contentView = NSHostingView(rootView: view)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = panel
    }
}
