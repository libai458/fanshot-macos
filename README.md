# FanShot

轻量、原生的 macOS 菜单栏截图与标注工具（Swift + AppKit / SwiftUI + ScreenCaptureKit + Vision）。

- **极速零动画体验**：基于 `ScreenCaptureKit` 与 GPU 静态缓存背景，关闭系统过渡动画，选区与放大镜跟手流畅。
- **小巧原生**：Apple Silicon 原生 `arm64` 构建，打包后 `.app` 体积仅约 **2.2 MB**。
- **离线隐私优先**：OCR 与二维码识别完全基于 macOS 原生 `Vision` 框架在本地完成。

## 功能特性

- **多种截图模式**：区域截图、窗口智能吸附截图、全屏截图
- **选区增强**：实时像素级放大镜（`O(1)` 字节缓存采样、HEX 色值与坐标）、像素尺（`R`）、`Space` 切换区域/窗口、`WASD`/方向键 1px 微调（按住 `Shift` 10px）、`L` 开关放大镜、`C` 直接取色
- **标注编辑器**：选择/移动、箭头、矩形、椭圆、直线、画笔、荧光笔、文字、序号徽章、马赛克、高斯模糊、裁剪、撤销/重做
- **OCR 与二维码识别**：离线识别中文（简/繁）/英文/日文文字与二维码（支持一键复制 / 打开链接）
- **贴图置顶（Floating Pin）**：置顶悬浮参考图，支持滚轮缩放、双击编辑、右键调节透明度 / 复制 / 保存 / OCR
- **屏幕取色器**：独立放大镜取色，一键复制 HEX
- **历史记录**：菜单栏保留最近截图缩略图，可随时重新打开编辑
- **开机自动启动**：基于 `SMAppService.mainApp`，可在菜单栏或偏好设置中一键开关（建议将 `FanShot.app` 放入 `/Applications`）

## 高效默认工作流

- **单击图标秒截图**：**左键单击**菜单栏图标直接开始区域截图（0 延迟）；**右键单击**（或 `Ctrl` + 点击）展开完整菜单
- **默认极速复制**：松开鼠标直接写入剪贴板，不弹出编辑窗口（可在菜单栏「截图后默认行为」或偏好设置中切换）
- **按需贴图 / 编辑**：
  - 选区松开时按住 **`⌘`** 直接贴图，按住 **`⌥`** 直接打开编辑器
  - 或在截图后随时按 **`⌥ ⇧ P`** 将剪贴板 / 最近截图直接贴图，按 **`⌥ ⇧ E`** 打开编辑

## 默认全局快捷键

| 功能 | 快捷键 |
| :--- | :--- |
| 区域截图 | `⌘ ⇧ 2` |
| 窗口截图 | `⌘ ⇧ 1` |
| 全屏截图 | `⌥ ⇧ 3` |
| 贴图剪贴板 / 最近截图 | `⌥ ⇧ P` |
| 编辑最近截图 | `⌥ ⇧ E` |
| 区域 OCR / 二维码识别 | `⌥ ⇧ O` |
| 屏幕取色器 | `⌥ ⇧ C` |

## 环境要求

- **直接运行**：macOS 14.0+（Apple Silicon），**无需安装 Xcode 或 Swift**
- **从源码编译**：仅需轻量的 Xcode Command Line Tools（`xcode-select --install`，提供 `swift`、`iconutil`、`codesign`），**无需安装完整版 Xcode**

## 下载与使用（免编译）

1. 前往 [Releases](https://github.com/libai458/fanshot-macos/releases/latest) 下载 `FanShot-v1.0.0-arm64.zip`
2. 解压后将 `FanShot.app` 拖入「应用程序」文件夹并打开
3. 若首次打开时系统提示“无法验证开发者”（未进行 Apple 公证），可执行以下命令移除隔离属性后重试，或在 **系统设置 → 隐私与安全性** 中点击“仍要打开”：
   ```bash
   xattr -cr /Applications/FanShot.app
   ```
4. 首次截图时请在 **系统设置 → 隐私与安全性 → 录屏与系统录音** 中允许 `FanShot`

## 从源码构建与运行

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open dist/FanShot.app
```

> **签名说明**：`scripts/build_app.sh` 会优先自动查找钥匙串中的 `Apple Development` 证书进行签名（可通过 `CODESIGN_IDENTITY` 环境变量指定），使 macOS「屏幕录制」权限在多次重新编译后依然稳定保留；如果本地没有开发证书，则自动回退到 ad-hoc 签名（`-`）。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
