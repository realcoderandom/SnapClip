<div align="center">
  <img src="Resources/AppIcon.png" width="88" height="88" alt="SnapClip" />
  <h1>SnapClip</h1>
  <p><strong>一款轻量级 macOS 剪贴板与截图工具</strong></p>
  <p>
    <a href="README.md">English</a> · <strong>简体中文</strong>
  </p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-222222?logo=apple" alt="macOS 14 及以上" />
    <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&amp;logoColor=white" alt="Swift 6" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-2874CA" alt="MIT 许可证" /></a>
  </p>
  <p>
    <a href="https://realcoderandom.github.io/SnapClip/"><strong>官网</strong></a> ·
    <a href="https://github.com/realcoderandom/SnapClip/releases/latest"><strong>下载 SnapClip</strong></a> ·
    <a href="#功能">功能</a> · <a href="#安装">安装</a> · <a href="#快捷键">快捷键</a> ·
    <a href="#从源码构建">从源码构建</a>
  </p>
</div>

![SnapClip 框选订单接口的报错，用马赛克遮住授权令牌，用红色序号箭头标出 504 Gateway Timeout](docs/assets/scenes/01-annotate.zh-CN.webp)

## 功能

- **剪贴板历史**：毫秒级全文检索文本、链接与图片。支持置顶常用命令和 AI 提示词、长文本预览（`⌘Y`）以及直接拖选局部片段复制。
- **截图与 GIF 录制**：截取区域、窗口或展开中的菜单（`⌃1`），支持箭头、序号、马赛克/模糊/实色打码标注，以及最长 30 秒 GIF 录制（`G`）。
- **屏幕贴图与实况选字**：把截图或文字浮在其他窗口上方（`P` / `⌘P`）。无需切窗，直接在贴图上划词复制字段名或带缩进的等宽代码。
- **端侧 OCR 与二维码识别**：基于 Apple Vision 本地提取文字（`O`）或扫描二维码（`Q`），可选自动为新图片建索引，让图片里的内容也能直接搜到。

![在 SnapClip 历史记录里搜索 is_test，打开 SQL 全文，只选中五行 WHERE 条件](docs/assets/scenes/02-sql-partial.zh-CN.webp)

![订单接口的响应字段表贴在 createOrder.ts 旁边，截图中的 idempotency_key 已选中](docs/assets/scenes/03-pin-select.zh-CN.webp)

> 完整交互细节、动图演示与进阶技巧见 [使用指南](docs/guide.zh-CN.md)。

## 安装

支持 **macOS 14 Sonoma 及以上**。

1. 前往 [GitHub Releases](https://github.com/realcoderandom/SnapClip/releases/latest) 下载最新 DMG（Apple 芯片选 `arm64`，Intel 芯片选 `x86_64`）。
2. 将 **SnapClip** 拖入「应用程序」文件夹并打开。
3. 点击菜单栏中的 SnapClip 图标即可使用，后续可通过菜单栏「检查更新…」应用内升级。

<details>
<summary>首次打开时被 macOS 拦截怎么办？</summary>

SnapClip 目前使用临时签名（ad hoc），尚未经过 Apple 公证。确认安装包来自本仓库的 GitHub Releases 后，按以下步骤打开：

1. 关闭弹窗，前往 **系统设置 → 隐私与安全性**。
2. 向下滚动到「安全性」，点击 SnapClip 旁的 **「仍要打开」**（部分 macOS 版本需先点「打开」才会出现该按钮）。
3. 按提示确认并验证身份。详见 [Apple 官方说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

</details>

## 快捷键

全局快捷键可在「偏好设置 → 快捷键」自定义；在剪贴板历史中按 `⌘/` 可随时查看快捷键速查表。

| 快捷键 | 操作 |
| --- | --- |
| `⌃1` | 开始截图 |
| `⌥⇧V` | 呼出 / 收起剪贴板历史 |

<details>
<summary>截图时</summary>

| 快捷键 | 操作 |
| --- | --- |
| `↵` | 确认高亮区域，已有选区时复制 |
| `1` / `2` / `3` / `4` | 矩形、箭头、画笔、打码（马赛克、模糊、实色） |
| `5` / `6` / `7` / `8` / `9` | 椭圆、直线、文字、序号、荧光笔 |
| `T` / `⌘↵` | 添加文字 / 完成编辑（输入时按 `↵` 换行） |
| `V` | 选择标注（`Shift` 多选，双击文字或序号编辑） |
| `⌘A` / `⌘D` / `⌫` | 全选标注、复制一份、删除 |
| 方向键 | 移动 1 像素（按住 `Shift` 移动 10 像素） |
| 按住 `Shift` 绘制 | 正方形、正圆，或按 45° 间隔吸附 |
| `Tab` | 隐藏或显示工具栏（拖动左侧手柄可移动） |
| 按住 `⌥` | 悬停选整个窗口，框选或缩放时暂停吸附 |
| `O` / `Q` | 识别文字 / 识别二维码 |
| `S` / `P` / `G` | 保存为 PNG / 贴到屏幕 / 录制 GIF |
| `⌘Z` / `⇧⌘Z` | 撤销 / 重做 |
| `Esc` | 取消当前操作或退回上一步 |

</details>

<details>
<summary>在剪贴板历史中</summary>

| 快捷键 | 操作 |
| --- | --- |
| `↑` / `↓` | 上下选择记录（按住 `⌘` 直达顶部或底部） |
| `Tab` / `⇧Tab` | 切换分类筛选 |
| `⌘F` | 聚焦搜索框 |
| `↵` / `⌘↵` | 复制 / 粘贴到原应用（可在偏好设置对调） |
| `⇧↵` | 以纯文本粘贴或复制（图片使用已识别文字） |
| `⌘1` – `⌘9` | 按序号对记录执行默认操作 |
| `空格` / `⇧空格` | 展开或收起详情 / 在搜索框输入空格 |
| `⌘Y` | 打开或关闭快速预览，长文本进入全文阅读 |
| `⌘P` | 将选中记录贴到屏幕 |
| `⌘A` / `⌘C` | 行内全选、复制（未选取时复制整条） |
| `⌘⌫` / `⌘Z` | 删除记录 / 撤销删除 |
| `⌘/` | 显示或隐藏快捷键 |
| `Esc` | 取消选取、关闭预览、清空搜索或收起面板 |

</details>

## 隐私与权限

- **纯本地存储**：剪贴板历史和图片仅保存在本机 `~/Library/Application Support/SnapClip/`。检查更新只访问 GitHub Releases，不会上传任何剪贴板、截图或识别数据。
- **敏感内容保护**：默认跳过密码管理器等标记为敏感或临时的内容；支持排除指定应用，投屏前可关闭菜单栏最近记录预览。

| 系统权限 | 说明 |
| --- | --- |
| 屏幕录制 | 用于截图和录制 GIF。 |
| 辅助功能 | 开启后可直接粘贴进当前应用；不开启则仅复制到剪贴板。 |

## 从源码构建

需要 **Xcode 16 及以上版本**，内置简体中文与英文界面并跟随系统语言。

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

运行测试用 `make test`，在 Xcode 中打开工程用 `make xcode`。

基于 Swift 6 构建：[SnapClipApp](Sources/SnapClipApp)（AppKit + SwiftUI）与 [SnapClipCore](Sources/SnapClipCore)（ScreenCaptureKit、Apple Vision、SQLite FTS5）。

<details>
<summary>更多构建、签名与打包命令</summary>

| 命令 | 说明 |
| --- | --- |
| `make app` | 使用 Xcode 构建 `build/Debug/SnapClip.app`（与 ⌘R 共用） |
| `make release` | 使用 SwiftPM 打包 `build/SnapClip.app` |
| `make dmg` / `make dmg-all` | 打包当前架构 DMG，或同时打包 Apple 芯片与 Intel 版本 |
| `make test-updates` | 用临时密钥构建并校验两个架构的更新包和清单 |
| `make clean-cache` / `make clean` | 清理编译缓存，或连同 `build/` 下的构建产物一并清空 |

日常调试若不想每次改动都重新授权，可在 `Resources/Debug.local.xcconfig` 中写入 `CODE_SIGN_IDENTITY = 你的证书名`（通过 `security find-identity -v -p codesigning` 查看本机证书）。

更多细节见[构建与验证指引](docs/architecture/build.md)与[应用内更新发布说明](docs/updates.md)。

</details>

- 系统架构文档：[docs/architecture/README.md](docs/architecture/README.md)
- 遇到 Bug 或有想法？欢迎提 [Issue](https://github.com/realcoderandom/SnapClip/issues)
- 开源协议：[MIT](LICENSE)
