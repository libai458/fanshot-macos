import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("截图行为") {
                Toggle("截图后自动复制到剪贴板", isOn: $settings.autoCopyOnCapture)
                Toggle("区域/窗口截图后打开标注编辑器", isOn: $settings.openEditorAfterAreaCapture)
                Toggle("选区时默认显示放大镜", isOn: $settings.showMagnifierByDefault)
                Toggle("截图完成播放提示音", isOn: $settings.playSoundOnCapture)
            }

            Section("文件与导出") {
                Picker("默认格式", selection: $settings.exportFormat) {
                    ForEach(ExportImageFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)

                TextField("文件名前缀", text: $settings.filenamePrefix)

                HStack {
                    Text("默认保存目录")
                    Spacer()
                    Text((settings.defaultSaveFolder as NSString).abbreviatingWithTildeInPath)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Button("选择…") {
                        pickFolder()
                    }
                }

                Stepper("保留最近历史数量：\(settings.maxHistoryCount) 条", value: $settings.maxHistoryCount, in: 5...100, step: 5)
            }

            Section("全局快捷键") {
                shortcutRow("区域截图", "⌘ ⇧ 2")
                shortcutRow("窗口截图", "⌘ ⇧ 1")
                shortcutRow("全屏截图", "⌥ ⇧ 3")
                shortcutRow("区域 OCR 识别", "⌥ ⇧ O")
                shortcutRow("屏幕取色器", "⌥ ⇧ C")
            }

            Section("权限") {
                HStack {
                    let granted = ScreenCaptureService.shared.hasPermission(requestIfNeeded: false)
                    Label(
                        granted ? "已授予屏幕录制权限" : "尚未授予屏幕录制权限",
                        systemImage: granted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundColor(granted ? .green : .orange)
                    Spacer()
                    Button("打开系统设置") {
                        ScreenCaptureService.shared.openScreenRecordingSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 470)
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: settings.defaultSaveFolder)
        if panel.runModal() == .OK, let url = panel.url {
            settings.defaultSaveFolder = url.path
        }
    }
}
