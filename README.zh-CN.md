<div align="center">
  <img src="Resources/AppIcon.png" width="96" height="96" alt="SnapClip App Icon" />
  <h1>SnapClip</h1>
  <p>
    极简、极速的 macOS 原生桌面生产力增强工具，将<strong>剪贴板历史回溯</strong>、<strong>智能截屏与标注</strong>、<strong>屏幕贴图</strong>与<strong>端侧 AI 识别 (OCR / 二维码)</strong>深度整合为无缝的信息捕获与重组闭环。
  </p>
  <p>
    <a href="README.md">English</a> | <strong>简体中文</strong>
  </p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
</div>

---

## 核心闭环

1. **剪贴板历史回溯 (`⌥⇧V`)**
   - 菜单栏的「最近复制」默认按复制时间显示最近 5 条，不受置顶顺序影响。悬停或用方向键选中条目，稍作停留即可在菜单旁预览内容、来源和复制时间。链接预览省略账号、密码、查询参数和片段。点击或按回车可复制完整内容，不会自动粘贴。
   - 在「偏好设置 → 通用 → 历史记录」中可选择显示 3 条、5 条或 8 条。共享屏幕时可选择「关闭」来隐藏菜单摘要和悬停预览。
   - 后台低开销监听 `NSPasteboard`（自动忽略 1Password 等密码管理器的敏感/临时剪贴板内容）。
   - 基于 SQLite 持久化与 **FTS5 Trigram 全文检索**，支持文本、链接、图片记录与内容哈希去重、置顶收藏、类型筛选、一键直接粘贴与删除撤销（`⌘Z`）。
   - **智能语义识别**：自动识别颜色值（HEX/RGB 色块预览）、邮箱、电话、本地文件路径（支持在访达中显示）及代码片段。
   - 回车、双击和 `⌘1–⌘9` 共用「默认操作」，可选直接粘贴或仅复制。面板支持快速预览（`Space` / `⌘Y`）、自定义尺寸与弹出位置，以及快捷键速查（`⌘/`）。
   - **图片端侧 OCR & 二维码索引**：默认按需识别省电（也可切换低优先级后台自动索引），识别结果自动缓存，可直接在剪贴板历史中用文字搜到历史截图。

2. **智能截屏与标注 (`⌥⇧A`)**
   - 基于 `ScreenCaptureKit` (`SCScreenshotManager`) 冻结当前屏幕。**移动鼠标自动预选窗口、侧栏、卡片或图片**。边界不清晰时保留外围区域或整窗。单击或按回车锁定高亮区域，也可以直接拖动框选。
   - 实时显示应用名与像素尺寸，锁定后支持整体拖动和八方向调整选区。
   - **内置矢量标注与隐私打码**：
     - 矩形框（`1`）、箭头（`2`）、自由画笔（`3`）、马赛克像素化 / 高斯模糊笔刷（`4`），支持逐步撤销（`⌘Z`）。
     - 提供 5 种高对比度颜色（红/黄/蓝/绿/白）与 3 档线宽/笔刷大小。
   - 截屏后的浮动操作菜单一键：**复制**（`↵`，自动入库剪贴板）、**贴图**（`P`，原位悬浮置顶）、**OCR / 二维码识别**（`O`）、**保存 PNG**（`S`）。

3. **屏幕贴图 (`⌥⇧P` 或截屏/剪贴板一键贴图)**
   - 无边框始终置顶浮窗（`NSPanel`），支持图片与可选中文本卡片。
   - 拖拽移动、滚轮平滑缩放、悬停快捷栏与右键菜单支持调整透明度（`100%` / `85%` / `65%` / `45%`）、重置缩放、复制、对贴图二次执行 OCR/二维码识别、`Esc` 关闭。

4. **端侧 AI 识别 (Apple Vision)**
   - 深度集成在截屏操作菜单、剪贴板历史与屏幕贴图右键菜单中，完全基于 Apple `Vision` 框架本地运行（支持中/英/日文本 OCR + 二维码/条形码解析），零网络延迟、数据不出本机。
   - 识别结果支持一键打开二维码链接、复制全文或直接生成文本贴图。

## 快捷键一览

### 全局快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌥⇧V` | 打开 / 关闭剪贴板历史 |
| `⌥⇧A` | 启动智能截屏（窗口 / 区域 / 标注 / OCR） |
| `⌥⇧P` | 将剪贴板历史的首条记录贴到屏幕 |

### 截屏界面

可在「偏好设置 → 快捷键」查看截屏操作。每次截屏首次稳定悬停在局部区域时，尺寸旁会短暂显示「⌥ 选整窗」。重新框选时可按 `⌘Z` 恢复原选区和标注，确认新选区后原标注会清除。

| 快捷键 | 功能 |
| --- | --- |
| `1` / `2` / `3` / `4` | 切换矩形 / 箭头 / 自由画笔 / 马赛克与模糊工具 |
| 按住 `⌥` | 悬停时选整窗，拖动框选或调整边角时暂停吸附，松开恢复 |
| `⌘Z` | 拖动中取消本次操作，重新框选前恢复原选区，标注时撤销上一笔 |
| `↵` | 锁定高亮区域或窗口，已有选区时复制到剪贴板 |
| `P` | 原位贴图到桌面 |
| `O` | 端侧 OCR / 二维码识别 |
| `S` | 保存为 PNG |
| `Esc` | 拖动中取消本次操作，编辑时依次退出工具、返回框选、退出截屏 |

拖动框选或调整边角时，活动边会自动贴齐附近清晰的图像边界，并显示虚线。整体移动选区和绘制标注不受吸附影响。

移动或缩放选区只会改变裁剪范围，标注留在原图位置。切换马赛克与高斯模糊只影响新笔画。取消保存或写入失败时，原选区和标注会保留。

### 剪贴板历史面板

| 快捷键 | 功能 |
| --- | --- |
| `↑` / `↓`（`⌘↑` / `⌘↓`） | 进入列表并上下选择（跳到顶部 / 底部） |
| `Tab` / `⇧Tab` | 切换分类，列表中也可用 `⌘←` / `⌘→` |
| `⌘F` | 聚焦搜索框并选中搜索词 |
| `↵` / `⌘↵` | 默认操作（粘贴或复制） / 另一操作。无法粘贴时均为复制 |
| `⇧↵` | 按默认操作提交纯文本，图片仅使用已识别文字 |
| `⌘1` – `⌘9` | 对对应序号的记录执行默认操作 |
| `Space` / `⌘Y` | 快速预览。编辑搜索词时用 `⌘Y` |
| `⌘P` / `⌘E` / `⌘O` | 置顶条目 / 贴到屏幕 / 打开链接、邮箱或文件路径 |
| `⌘⌫` / `⌘Z` | 在列表中删除选中项 / 撤销删除。连续删除可在最后一次删除后的 8 秒内一起恢复 |
| `⌘/` | 打开 / 关闭快捷键速查表 |
| `Esc` | 退出预览或快捷键表 / 清空搜索 / 关闭面板 |

## 项目结构

```text
SnapClip/
├── Package.swift                      # SwiftPM 工程定义（Swift 6 / macOS 14+）
├── SnapClip.xcodeproj/                # 原生 Xcode 工程（可直接 Cmd+R 调试与打包）
├── Makefile                           # 常用构建/测试/打包命令
├── Resources/
│   ├── Info.plist                     # LSUIElement 菜单栏应用与权限描述
│   ├── SnapClip.entitlements          # 应用权限配置
│   └── AppIcon.{icns,png,svg}         # 应用图标资源
├── Sources/
│   ├── SnapClipCore/                  # 纯核心引擎（可独立单元测试）
│   │   ├── Models/                    # ClipboardItem, PinItem, VisionResult, AppSettings
│   │   ├── Clipboard/                 # ClipboardStore, SQLite FTS5 数据库, Monitor, TextInspector
│   │   ├── Capture/                   # ScreenCaptureService, 选区几何, 标注与渲染引擎
│   │   ├── Vision/                    # VisionRecognitionService, ClipboardVisionIndexer
│   │   └── System/                    # HotKeyManager (Carbon), PermissionsManager
│   └── SnapClipApp/                   # AppKit + SwiftUI 界面层
│       ├── App/                       # SnapClipApp, AppDelegate, AppCoordinator
│       ├── Shared/                    # FloatingPanel, PasteService, StatusHUD
│       └── Features/                  # MenuBar, Clipboard, Capture, Pin, Vision, Settings
├── Tests/
│   └── SnapClipCoreTests/             # 存储、语义解析、截屏标注与端侧 Vision 单元测试
└── scripts/
    ├── bundle_app.sh                  # SwiftPM 构建并封装为签名 .app
    ├── package_dmg.sh                 # 使用临时目录制作 DMG
    └── generate_app_icon.swift        # 生成应用图标资源
```

## 快速开始

### 环境要求

- **macOS 14.0+**（Sonoma 及以上）
- **Xcode 16+** 或 **Swift 6.0+**

### 命令行构建与运行

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip

# 运行单元测试（包含存储去重/持久化、标注渲染与端侧 OCR/二维码真实识别测试）
make test

# 构建并打包为 build/SnapClip.app（Debug）
make app

# 构建 Release 版本 .app
make release

# 打包当前架构的 DMG，或分别打包 arm64 与 x86_64 两个 DMG
make dmg
make dmg-all

# 构建并启动应用
make run
```

### 本地文件与清理

- 日常开发用 `make run`，只跑测试用 `make test`。`make app`、`make release` 和 `make run` 共用 `build/SnapClip.app`。Xcode 的 ⌘R 会在自己的 DerivedData 目录生成独立副本。
- `make dmg` 和 `make dmg-all` 将安装包保存为 `build/SnapClip-<版本>-<架构>.dmg`。脚本退出时会清理打包用的临时应用。
- `make clean-cache` 清理项目内的 `.build/`，保留 `build/` 中的应用和 DMG。`make clean` 会把这两个目录都删除。两条命令都保留 Xcode 在项目外的缓存。
- 剪贴板历史和图片保存在 `~/Library/Application Support/SnapClip/`，可从「设置 → 通用 → 历史记录」点击文件夹图标打开。清理构建产物不会影响这些数据。

### 下载预构建 DMG

推送 `v*` 标签后，GitHub Actions 会自动分别构建 `arm64`（Apple Silicon）与 `x86_64`（Intel）两个 `.dmg` 安装包并发布到 Releases。由于当前 Release 使用免费的 ad-hoc 签名（未经过 Apple 公证），将 `SnapClip.app` 拖入 `/Applications` 后若首次打开被 macOS Gatekeeper 拦截，可执行以下命令后重新打开：

```bash
xattr -cr /Applications/SnapClip.app
```

### 使用 Xcode 打开

```bash
make xcode
# 或：open SnapClip.xcodeproj
```

## 系统权限与代码签名

- **屏幕录制权限**用于截取窗口或选定区域。首次截屏时由 macOS 提示授权。若权限尚未生效，可从 SnapClip 菜单选择「打开录屏权限设置…」，或前往「偏好设置 → 权限」。在系统设置中允许 SnapClip 后，按系统提示操作，再次触发截屏。
- **辅助功能权限**（可选，用于直接粘贴到前台应用）：
  在「系统设置 → 隐私与安全性 → 辅助功能」中允许 `SnapClip`；未授权时会自动降级为仅复制到剪贴板。
- **代码签名说明**：
  `scripts/bundle_app.sh` 与 `SnapClip.xcodeproj` 默认使用 ad-hoc 签名（`-`），若本机钥匙串存在名为 `SnapClip Dev` 的自签名证书则脚本会自动选用。由于 macOS 会在 ad-hoc 签名重新构建后重置屏幕录制/辅助功能授权，本地开发时可在「钥匙串访问」中创建一个名为 `SnapClip Dev` 的自签名代码签名证书（或通过 `SIGN_IDENTITY="你的证书名" make app` 指定），以在反复构建时保留系统权限。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
