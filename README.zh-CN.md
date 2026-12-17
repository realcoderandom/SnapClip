<div align="center">
  <img src="Resources/AppIcon.png" width="88" height="88" alt="SnapClip" />
  <h1>SnapClip</h1>
  <p><strong>一款轻量级剪贴板 & 截图工具</strong></p>
  <p>
    <a href="README.md">English</a> · <strong>简体中文</strong>
  </p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-222222?logo=apple" alt="macOS 14 及以上" />
    <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&amp;logoColor=white" alt="Swift 6" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-2874CA" alt="MIT 许可证" /></a>
  </p>
  <p>
    <a href="https://github.com/realcoderandom/SnapClip/releases/latest"><strong>下载 SnapClip</strong></a> ·
    <a href="#安装">安装</a> · <a href="#功能">功能</a> · <a href="#快捷键">快捷键</a> ·
    <a href="#从源码构建">从源码构建</a>
  </p>
</div>

![代码编辑器上方的剪贴板历史、截图标注工具和快捷键贴图](docs/assets/overview.zh-CN.webp)

## 安装

SnapClip 是一款原生 macOS 菜单栏应用，支持 **macOS 14 Sonoma 及以上**。前往 [GitHub Releases](https://github.com/realcoderandom/SnapClip/releases/latest) 下载 DMG 安装包即可——Apple 芯片（M 系列）选 `arm64`，Intel 芯片选 `x86_64`。

打开 DMG，把 SnapClip 拖进「应用程序」文件夹，再从那里双击打开。启动后，点击菜单栏里的 SnapClip 图标即可查看剪贴板历史。

### 应用内更新

从菜单栏选择「检查更新…」即可查看新版说明并安装。SnapClip 默认每天检查一次，有新版本时会在菜单栏图标上显示圆点。你可以在「偏好设置 → 通用」关闭「自动检查更新」。安装和重启都需要你确认。

使用 v0.4.1 或更早版本的用户需要手动安装一次带更新功能的版本。更新会保留本地历史和偏好设置。由于应用使用临时签名，macOS 可能要求重新授予屏幕录制或辅助功能权限。

### 首次打开时被 macOS 拦截怎么办？

DMG 中的 SnapClip 目前使用临时签名（ad hoc），尚未经过 Apple 公证。首次启动时，macOS 可能会提示无法验证开发者，或无法检查应用是否包含恶意软件。

如果看到上述提示，请先确认安装包来自本仓库的 GitHub Releases 且未被篡改，再按以下步骤操作。

1. 关闭提示，前往 **系统设置 → 隐私与安全性**。
2. 向下滚动到「安全性」，找到关于 SnapClip 的提示，点击 **「仍要打开」**。部分 macOS 版本需先点击「打开」才会显示这个选项。
3. 按照屏幕提示确认打开 SnapClip，必要时验证身份。

如果设置里没有 SnapClip 的提示，请重新双击「应用程序」里的 SnapClip，再回到设置查看。「仍要打开」按钮仅在尝试打开应用后约一小时内可用。详见 [Apple 官方说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

## 功能

- **剪贴板历史**：回看复制过的文本、链接和图片，支持搜索、筛选和置顶。
- **截图**：截取窗口或区域，添加标注、给敏感信息打码，在本机识别文字或二维码。
- **屏幕贴图**：让文字或图片浮在其他窗口上方。

![截取代码，在剪贴板历史中搜索 make，把之前复制的命令贴到屏幕上](docs/assets/workflow.zh-CN.gif)


### 剪贴板历史

![搜索「截图」，同时找到图片和文字记录](docs/assets/clipboard.zh-CN.webp)

### 截图

![框选代码并用箭头标注其中一行](docs/assets/capture.zh-CN.gif)


### 屏幕贴图

![移动贴图、缩放图片并调整透明度](docs/assets/pin.zh-CN.gif)

### 文字与二维码识别

框选后，点击工具栏的「识别文字」（`O`）只提取文字，点击「识别二维码」（`Q`）只读取二维码内容。在剪贴板历史中选中图片，或右键点击屏幕贴图，也可以分别使用这两个功能。

开启「自动识别新图片」后，可以在剪贴板历史中搜索新图片里的文字和二维码内容。

## 快捷键

这三个全局快捷键都可以在「偏好设置 → 快捷键」里自定义。

| 快捷键 | 操作 |
| --- | --- |
| `⌃1` | 开始截图 |
| `⌥⇧V` | 呼出 / 收起剪贴板历史 |
| `⌥⇧P` | 把剪贴板历史第一条直接贴到屏幕上 |

<details>
<summary>截图时</summary>

| 快捷键 | 操作 |
| --- | --- |
| `↵` | 确认高亮区域；已有选区时直接复制 |
| `1` / `2` / `3` / `4` | 切换矩形、箭头、画笔、打码（马赛克 / 模糊） |
| 按住 `⌥` | 悬停时选整个窗口；框选或调整大小时临时关闭吸附 |
| `O` / `Q` | 识别文字 / 识别二维码 |
| `S` / `P` | 保存为 PNG / 贴到屏幕 |
| `⌘Z` | 撤销标注、取消拖动，或在确认新选区前恢复原选区 |
| `Esc` | 每按一次退回一步（取消当前操作 → 退出标注工具 → 重新框选 → 退出截图） |

</details>

<details>
<summary>在剪贴板历史中</summary>

| 快捷键 | 操作 |
| --- | --- |
| `↑` / `↓` | 上下选择记录，按住 `⌘` 直达顶部或底部 |
| `Tab` / `⇧Tab` | 切换分类筛选 |
| `⌘F` | 聚焦搜索框 |
| `↵` / `⌘↵` | 粘贴 / 复制（可在偏好设置里对调） |
| `⇧↵` | 以纯文本粘贴或复制（图片会用已识别的文字） |
| `⌘1` – `⌘9` | 按序号对记录执行默认操作 |
| `空格` / `⌘Y` | 快速预览（输入搜索词时按 `⌘Y`） |
| `⌘P` | 置顶 / 取消置顶 |
| `⌘E` | 贴到屏幕上 |
| `⌘O` | 打开链接、邮箱或文件路径 |
| `⌘⌫` / `⌘Z` | 删除记录 / 撤销删除 |
| `⌘/` | 查看快捷键列表 |
| `Esc` | 关闭预览、清空搜索或收起面板 |

</details>

## 隐私与权限

剪贴板历史和图片保存在本机的 `~/Library/Application Support/SnapClip/`。在「偏好设置 → 通用 → 历史记录」里可以打开目录、调整条数上限或清空未置顶记录。检查更新会访问 GitHub Releases，剪贴板、截图和识别结果不会随请求上传。

其他应用标记为敏感、临时或自动生成的内容（比如密码管理器复制的密码）默认不会收录。投屏或共享屏幕前，可以把「菜单栏显示最近记录」设为「关闭」，避免菜单里露出内容预览。

| 系统权限 | 说明 |
| --- | --- |
| 屏幕录制 | 开启后才能使用截图功能。 |
| 辅助功能 | 开启后选中记录可以直接粘贴进当前应用；不开启则仅复制到剪贴板。 |

## 从源码构建

需要 **Xcode 16 及以上版本**。当前源码已内置简体中文和英文界面，自动跟随系统语言（`v0.2.0` 预编译安装包仅含简体中文界面）。

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

运行测试用 `make test`，想在 Xcode 里打开工程直接跑 `make xcode`。

<details>
<summary>更多构建与打包命令</summary>

| 命令 | 说明 |
| --- | --- |
| `make app` / `make release` | 构建 Debug 或 Release 版 `build/SnapClip.app` |
| `make dmg` / `make dmg-all` | 打包当前架构 DMG，或分别打包 Apple 芯片与 Intel 版本 |
| `make test-updates` | 用临时密钥构建并校验两个架构的更新包和清单 |
| `make clean-cache` / `make clean` | 清理编译缓存，或连同 `build/` 下的应用与安装包一起清空 |

需要用指定证书签名时，执行 `SIGN_IDENTITY="证书名称" make app`。更多细节见 [Makefile](Makefile) 和[打包脚本](scripts/bundle_app.sh)。

发布维护者首次配置签名时，请参阅[应用内更新发布说明](docs/updates.md)。

</details>

底层基于 Swift 6 构建：[SnapClipApp](Sources/SnapClipApp) 用 AppKit + SwiftUI 搭界面，[SnapClipCore](Sources/SnapClipCore) 通过 ScreenCaptureKit 截屏、Apple Vision 做端侧识别、SQLite FTS5 实现全文检索。

遇到 Bug 或有想法？欢迎提 [Issue](https://github.com/realcoderandom/SnapClip/issues)。本项目基于 [MIT 许可证](LICENSE)开源。
