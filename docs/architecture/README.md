# SnapClip 系统架构

SnapClip 是用 Swift 6 编写的 macOS 14+ 菜单栏应用。[AppCoordinator](../../Sources/SnapClipApp/App/AppCoordinator.swift) 连接窗口、快捷键和系统服务。剪贴板历史保存在本机，截图在内存中编辑，文字和二维码由 Apple Vision 在本机识别。这些功能无需服务器。[应用更新](build.md#更新检查)单独通过网络检查版本。

## 从问题找到实现

| 想了解的问题 | 阅读入口 |
| --- | --- |
| 应用何时开始监听？为什么录制快捷键时原来的组合键不响应？ | [应用生命周期、窗口与系统集成](runtime.md) |
| 一条复制记录如何入库、搜索、撤销删除，再粘贴回原应用？ | [剪贴板历史与粘贴](clipboard.md) |
| 选区如何映射到像素？打码、导出和识别共用哪张图？ | [截图、标注、贴图与识别](capture.md) |
| 如何构建完整应用？哪些行为需要在真实桌面验证？ | [构建、分发与验证](build.md) |

## 模块和进程

下图展示剪贴板、截图与识别的调用关系。实线表示服务调用或数据读写，虚线表示主应用与识别子进程的通信。

```mermaid
flowchart TB
    subgraph App["SnapClipApp · 菜单栏主进程"]
        UI["菜单、快捷键与视图回调"] --> C["AppCoordinator"]
        C --> Panels["历史面板、截图覆盖层、贴图与结果面板"]
    end
    subgraph Core["SnapClipCore · 在主进程中使用"]
        M["ClipboardMonitor"] --> S["ClipboardStore"]
        D["ScreenCaptureService"]
        V["VisionRecognitionService"]
    end
    C --> M
    C --> S
    C --> D
    C --> V
    M <--> PB["系统剪贴板"]
    S --> Files[("SQLite 与 PNG")]
    D --> SC["ScreenCaptureKit"]
    V -.->|本地套接字| W["Vision 子进程"]
```

编译依赖见 [Package.swift](../../Package.swift) 和 [Xcode 工程](../../SnapClip.xcodeproj/project.pbxproj)。App 和测试分别依赖 Core。Core 直接使用 AppKit、Carbon、ScreenCaptureKit、Vision 和 SQLite，不依赖 App 的窗口或视图类型。

| 源码位置 | 职责与边界 |
| --- | --- |
| [App](../../Sources/SnapClipApp/App) | 区分启动模式，装配服务，协调跨窗口动作、权限和异步任务 |
| [Features](../../Sources/SnapClipApp/Features) | AppKit 管理菜单、窗口、焦点和原生事件。SwiftUI 呈现面板内容，在截图覆盖层处理拖动手势并绘制标注 |
| [Shared](../../Sources/SnapClipApp/Shared) | 复用浮动面板、短时提示、粘贴服务和界面文案 |
| [Core](../../Sources/SnapClipCore) | 按功能组织剪贴板存储、截图几何与渲染、识别、贴图几何、系统适配、模型和本地化 |
| [SnapClipCoreTests](../../Tests/SnapClipCoreTests) | 通过 Swift Testing 验证 Core 的行为，包含临时数据库、模拟权限和合成图像等用例 |

## 一张截图如何变得可搜索

1. 用户选择「复制」。覆盖层固定选区和标注，[导出请求](../../Sources/SnapClipCore/Capture/CaptureExportRequest.swift) 在后台合成 PNG。用户若改选「保存」或「贴到屏幕」，这一步不会自动新增历史记录。
2. [ClipboardMonitor](../../Sources/SnapClipCore/Clipboard/ClipboardMonitor.swift) 检查复制请求是否仍有效，尝试写入系统剪贴板，并把图片交给历史写队列。界面可先反馈复制结果，历史保存的结果另行返回。
3. 用户开启自动识别且图片符合条件时，[ClipboardVisionIndexer](../../Sources/SnapClipCore/Vision/ClipboardVisionIndexer.swift) 根据文件 URL 排队分析。默认手动模式下，用户也可在历史详情中单独识别文字或二维码。
4. 协调器按记录 ID 把结果交给 [ClipboardStore](../../Sources/SnapClipCore/Clipboard/ClipboardStore.swift)。SQLite 触发器更新全文索引，已发布的内容版本变化触发面板重新搜索。仅更新识别结果不会把旧图排到最前。

排查「能粘贴图片却搜不到文字」时，可依次检查历史中是否存在图片、识别是否触发、记录是否有识别结果、当前查询和筛选是否命中。直接在截图工具栏识别只会打开结果面板，识别出的文字要经用户复制才会单独进入历史。

## 状态保存在哪里

| 状态 | 持有者 | 生命周期 |
| --- | --- | --- |
| 剪贴板当前内容 | macOS 的 `NSPasteboard.general` | 任意应用都能改写，历史面板读的是独立快照 |
| 历史正文、图片、置顶和识别结果 | [ClipboardStore](../../Sources/SnapClipCore/Clipboard/ClipboardStore.swift) | 默认位于 `~/Library/Application Support/SnapClip/`，数据库和图片文件跨启动保留 |
| 快捷键、保留上限、面板偏好 | [AppSettings](../../Sources/SnapClipCore/Models/AppSettings.swift) | 使用 `UserDefaults`。系统权限和登录项状态向 macOS 查询 |
| 截图、标注、识别结果面板与屏幕贴图 | [窗口控制器](../../Sources/SnapClipApp/Features)及各自会话 | 随会话或进程释放。用户另存的 PNG 位于用户选择的路径 |

## 如何维护这套文档

- 改动模块依赖、进程或数据归属时，更新本页的图和表。调整单个功能时，更新对应专题的流程、失败处理和验证用例。
- 用相对路径链接定义行为的源码和测试。涉及默认值或迁移时，分别核对全新安装与已有数据两条路径。
- 修改打包、权限或系统集成时，按[构建与验证指引](build.md)区分单元测试和桌面验证。功能概览与快捷键速查由[项目说明](../../README.zh-CN.md)维护，详细操作与交互说明见[使用指南](../guide.zh-CN.md)。
