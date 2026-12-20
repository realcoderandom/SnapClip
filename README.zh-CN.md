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
    <a href="https://realcoderandom.github.io/SnapClip/"><strong>官网</strong></a> ·
    <a href="https://github.com/realcoderandom/SnapClip/releases/latest"><strong>下载 SnapClip</strong></a> ·
    <a href="#安装">安装</a> · <a href="#功能">功能</a> · <a href="#快捷键">快捷键</a> ·
    <a href="#从源码构建">从源码构建</a>
  </p>
</div>

![SnapClip 框选订单接口的报错，用马赛克遮住授权令牌，用红色序号箭头标出 504 Gateway Timeout](docs/assets/scenes/01-annotate.zh-CN.webp)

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

- **剪贴板历史**：搜索、筛选复制过的文本、链接和图片。右键选择「置顶」，把常用命令和 AI 提示词留在列表顶部。
- **截图**：截取窗口或区域，添加标注、给敏感信息打码，在本机识别文字或二维码。
- **屏幕贴图**：让文字或图片浮在其他窗口上方。

<details>
<summary>动图演示 · 在 AI 编程助手里复用置顶的代码审查提示词</summary>

在 AI 输入框按 `⌥⇧V`，选中置顶的提示词，按空格预览。按 `↵` 复制全文，再按 `⌘V` 粘贴，补上这次想问的问题，比如「同一个请求重试时，会不会生成两笔订单？」

![从剪贴板历史选择置顶的提示词，粘贴到 AI 输入框，再补充重复下单的问题](docs/assets/workflow.zh-CN.gif)

</details>

### 剪贴板历史

先复制了公司名，又复制了邮箱。要把公司名填进 Excel，先选中单元格 `A3`，按 `⌥⇧V` 打开剪贴板历史。用 `↓` 选中公司名，再按 `⌘↵` 粘贴。

![Excel 中的 A3 单元格留空，SnapClip 剪贴板历史中已选中邮箱下方的公司名「杭州青屿文化创意有限公司」](docs/assets/scenes/excel-history.zh-CN.webp)

默认按 `↵` 复制并收起面板，按 `⌘↵` 粘贴到原应用。点右上角「… → 默认操作」可对调这两个操作。没有辅助功能权限或粘贴目标时，两者都只复制。

打开面板就能打字搜索。按 `Tab` 切换分类，用 `↑` / `↓` 选择记录。单击记录或按空格可原位展开详情，再按空格收起。短文本可以直接拖选。图片标题旁显示尺寸。展开后，把鼠标放在缩略图上可查看格式和文件大小，单击可放大。

长文本在列表中最多展开四行。选中记录或将鼠标移到该行，点「预览全文」或按 `⌘Y` 在面板内阅读。点 `AA` 调整字号和行距，按 `⌘F` 查找正文，用 `⌘G` 和 `⇧⌘G` 在匹配处之间跳转。按 `⌘C` 复制选中文字，未选取时复制全文。按 `Esc` 依次关闭查找、返回列表。

排查重复订单时，在历史里搜 `is_test`，按 `⌘Y` 打开之前复制的 SQL。拖选其中的 `WHERE` 条件，复制到新查询里。

![在 SnapClip 历史记录里搜索 is_test，打开 SQL 全文，只选中五行 WHERE 条件](docs/assets/scenes/02-sql-partial.zh-CN.webp)

<details>
<summary>动图演示 · 复制筛选条件，查找重复订单</summary>

![在 SnapClip 全文阅读面板中选取五行 WHERE 条件，粘贴到新查询，找到两笔请求号相同的订单](docs/assets/clipboard.zh-CN.gif)

</details>

双击记录、点行尾序号或按 `⌘1` 到 `⌘9` 都能执行默认操作。序号对应当前结果的前九条，按住 `⌘` 可高亮显示。双击默认开启，可在右上角「…」中关闭「双击执行回车操作」。

按 `⌘P` 将记录贴到屏幕，成功后面板自动收起。右键点记录可选择「复制并保留窗口」、置顶或删除。

点右上角「… → 清空未置顶记录…」并确认，可清空所有分类中的未置顶记录，包括当前搜索未显示的内容。删除或清空后，可在 8 秒内点顶部的「撤销」恢复记录。

点右上角「… → 键盘快捷键」或按 `⌘/` 可查看常用快捷键。

### 截图

分享报错截图前，按 `⌃1` 框选接口响应，按 `4` 给授权令牌打码。再按 `8`，从空白处拖向报错信息，画出带箭头的序号。按 `↵` 复制标注好的截图。

打开剪贴板历史、识别结果或下拉菜单后，按截图快捷键（默认 `⌃1`）即可截取当前画面。按住 `⌥` 点按可选中整个面板或菜单。要把菜单和子菜单一起截下来，直接拖动框选。要截取历史面板后面的内容，选面板里的「更多选项 → 局部截屏」。

<details>
<summary>动图演示 · 截取接口文档里的字段表，贴在代码旁边</summary>

![框选订单接口的响应字段表，按 P 贴到屏幕，切回编辑器后从贴图中复制 request_id](docs/assets/capture.zh-CN.gif)

</details>

**录制 GIF**：框选后按 `G` 或选「更多 → 录制 GIF」，最长 30 秒（含鼠标指针），停止后可预览、重录或保存。

### 屏幕贴图

在接口文档里按 `⌃1` 框选响应字段表，再按 `P` 贴到屏幕。切回编辑器，字段表仍浮在代码旁边。把鼠标移到贴图上，等光标变成文本光标后，拖选 `idempotency_key`，按 `⌘C` 就能只复制字段名。

![订单接口的响应字段表贴在 createOrder.ts 旁边，截图中的 idempotency_key 已选中](docs/assets/scenes/03-pin-select.zh-CN.webp)

没有选中文字时，`⌘C` 复制整张图片。拖动空白处或按住空格键拖动可移动贴图。

复制等宽代码时，SnapClip 会根据截图估算缩进、行内空格和空行。选中完整一行可带上缩进，单独选取变量名不会额外加空格。如果行号或右侧注释打乱了顺序，右键选择「识别文字」，在面板里检查并编辑后再复制。

超过 400 万像素的图片需要右键选择「选择图中文字」。在「设置 → 通用」中关闭「贴图实况文本」后，仍可手动识别全文和二维码。

### 文字与二维码识别

框选后，点击工具栏的「识别文字」（`O`）只提取文字，点击「识别二维码」（`Q`）只读取二维码内容。在剪贴板历史中选中图片，或右键点击屏幕贴图，也可以分别使用这两个功能。

在剪贴板历史中展开图片，点缩略图下方的「识别文字」或「识别二维码」。已有结果会直接打开，也可以右键点对应按钮复制结果。在浮层中可选取或临时编辑文字、逐条复制二维码内容，或从「…」菜单重新识别、清除结果。按 `Esc` 返回列表，临时编辑不会覆盖原识别结果。

开启「自动识别新图片」后，可以在剪贴板历史中搜索新图片里的文字和二维码内容。图片行显示一行命中摘要，点对应的识别按钮可定位到匹配处。

## 快捷键

可以在「偏好设置 → 快捷键」里自定义以下全局快捷键。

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
| `T` / `⌘↵` | 添加文字 / 完成编辑。输入时按 `↵` 换行 |
| `V` | 选择标注，按住 `Shift` 点选多个，双击文字或序号可编辑 |
| `⌘A` / `⌘D` / `⌫` | 全选标注、复制一份、删除 |
| 方向键 | 移动 1 像素，按住 `Shift` 移动 10 像素 |
| 按住 `Shift` 绘制 | 正方形、正圆，或按 45° 间隔限定方向 |
| `Tab` | 隐藏或显示工具栏。拖动左侧手柄可移动工具栏 |
| 按住 `⌥` | 悬停时选整个窗口，框选或调整大小时暂停吸附 |
| `O` / `Q` | 识别文字 / 识别二维码 |
| `S` / `P` | 保存为 PNG / 贴到屏幕 |
| `G` | 录制选区为 GIF |
| `⌘Z` | 撤销标注、取消拖动，或在确认新选区前恢复原选区 |
| `⇧⌘Z` | 重做 |
| `Esc` | 取消当前操作或退回上一步 |

</details>

<details>
<summary>在剪贴板历史中</summary>

| 快捷键 | 操作 |
| --- | --- |
| `↑` / `↓` | 上下选择记录，按住 `⌘` 直达顶部或底部 |
| `Tab` / `⇧Tab` | 切换分类筛选 |
| `⌘F` | 聚焦搜索框 |
| `↵` / `⌘↵` | 复制 / 粘贴（可在偏好设置里对调） |
| `⇧↵` | 以纯文本粘贴或复制（图片会用已识别的文字） |
| `⌘1` – `⌘9` | 按序号对记录执行默认操作 |
| `空格` / `⇧空格` | 展开或收起详情 / 在搜索框输入空格 |
| `⌘Y` | 打开或关闭快速预览，长文本进入全文阅读 |
| `⌘P` | 将选中记录贴到屏幕 |
| `⌘A` / `⌘C` | 在短文本行内全选、复制，未选取文字时复制整条 |
| `⌘⌫` / `⌘Z` | 删除记录 / 撤销删除。编辑搜索词时优先处理文字 |
| `⌘/` | 显示或隐藏常用快捷键 |
| `Esc` | 取消选取、关闭预览、清空搜索或收起面板 |

</details>

## 隐私与权限

剪贴板历史和图片保存在本机的 `~/Library/Application Support/SnapClip/`。在「偏好设置 → 通用 → 历史记录」里可以打开目录、调整条数上限或清空未置顶记录。检查更新会访问 GitHub Releases，剪贴板、截图和识别结果不会随请求上传。

其他应用标记为敏感、临时或自动生成的内容（比如密码管理器复制的密码）默认不会收录。投屏或共享屏幕前，可以把「菜单栏显示最近记录」设为「关闭」，避免菜单里露出内容预览。

要跳过某些应用的新复制内容，在「偏好设置 → 通用 → 历史记录 → 排除应用 → 管理…」中添加应用，也可以右键一条历史记录，选择「不再记录来自『应用名』的内容…」。已有记录保留，复制粘贴照常。恢复记录从下次复制开始，跳过的内容不会补录。SnapClip 主要根据前台应用判断来源，快速切换或后台复制时可能识别不准。

| 系统权限 | 说明 |
| --- | --- |
| 屏幕录制 | 用于截图和录制 GIF。 |
| 辅助功能 | 开启后选中记录可以直接粘贴进当前应用；不开启则仅复制到剪贴板。 |

## 从源码构建

需要 **Xcode 16 及以上版本**。当前源码已内置简体中文和英文界面，自动跟随系统语言（`v0.2.0` 预编译安装包仅含简体中文界面）。

```bash
git clone https://github.com/realcoderandom/SnapClip.git
cd SnapClip
make run
```

运行测试用 `make test`，想在 Xcode 里打开工程直接跑 `make xcode`。

**日常调试**用 Xcode 打开 `SnapClip.xcodeproj`，选择 SnapClip 后按 ⌘R。它和 `make run` 共用 `build/Debug/SnapClip.app`。同一用户只运行一个主实例，切换构建前先退出菜单栏中正在运行的 SnapClip。

若改完代码总要重新授权，可用 `security find-identity -v -p codesigning` 查看本机可用的代码签名证书。在 `Resources/Debug.local.xcconfig` 写入 `CODE_SIGN_IDENTITY = SnapClip Dev`，将示例名称换成自己的证书名。该文件只在本机 Debug 构建生效。切换签名后，首次截图可能需要重新授权并重启应用。没有本地配置时默认使用[临时签名](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)，代码变化后系统可能再次询问。

<details>
<summary>更多构建与打包命令</summary>

| 命令 | 说明 |
| --- | --- |
| `make app` | 使用 Xcode 构建 `build/Debug/SnapClip.app` |
| `make release` | 使用 SwiftPM 打包 `build/SnapClip.app` |
| `make dmg` / `make dmg-all` | 打包当前架构 DMG，或分别打包 Apple 芯片与 Intel 版本 |
| `make test-updates` | 用临时密钥构建并校验两个架构的更新包和清单 |
| `make clean-cache` / `make clean` | 清理编译缓存，或连同 `build/` 下的应用与安装包一起清空 |

需要用指定证书签名时，执行 `SIGN_IDENTITY="证书名称" make app`。更多细节见 [Makefile](Makefile) 和[打包脚本](scripts/bundle_app.sh)。

发布维护者首次配置签名时，请参阅[应用内更新发布说明](docs/updates.md)。

</details>

底层基于 Swift 6 构建：[SnapClipApp](Sources/SnapClipApp) 用 AppKit + SwiftUI 搭界面，[SnapClipCore](Sources/SnapClipCore) 通过 ScreenCaptureKit 截屏、Apple Vision 做端侧识别、SQLite FTS5 实现全文检索。

开发者可从[系统架构文档](docs/architecture/README.md)了解模块分工、关键流程和验证方法。

遇到 Bug 或有想法？欢迎提 [Issue](https://github.com/realcoderandom/SnapClip/issues)。本项目基于 [MIT 许可证](LICENSE)开源。
