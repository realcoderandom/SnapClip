# 应用生命周期、窗口与系统集成

[架构总览](README.md)

## 启动和退出

[SnapClipEntryPoint.main](../../Sources/SnapClipApp/App/SnapClipApp.swift) 先检查命令行参数。带 `--snapclip-vision-worker` 的进程只执行[识别任务](capture.md#本机识别与资源释放)，不创建菜单、不监听剪贴板。

主进程通过 [AppInstanceLock](../../Sources/SnapClipCore/System/AppInstanceLock.swift) 独占当前用户数据目录下的 `.instance.lock`。重复启动时新进程直接退出。进程结束时系统释放锁，文件保留供下次使用。成功取得锁后，[AppDelegate](../../Sources/SnapClipApp/App/AppDelegate.swift) 设置 `.accessory` 激活策略，并在应用生命周期内持有协调器与菜单控制器。

```mermaid
sequenceDiagram
    participant A as AppDelegate
    participant C as AppCoordinator
    participant S as ClipboardStore
    participant W as 串行写队列
    A->>C: 创建协调器
    C->>S: 按需检查历史文件是否存在
    C->>C: 初始化 AppSettings，确定历史上限
    C->>S: 创建 Store，启用后台加载和分页摘要
    S->>W: 排队打开数据库、迁移和加载
    C->>C: 创建服务，连接回调
    A->>A: 创建 StatusBarController
    A->>C: start()
    C->>C: 启动剪贴板监听，注册全局快捷键
    W-->>S: 发布首份历史快照
```

这里有两个顺序约束。首次打开数据库会创建文件，所以判断新旧安装要先于打开数据库。监听可以在加载完成前启动，因为打开和后来的写入共用同一队列。首份快照到达前，`revision == -1` 表示尚未加载，菜单暂不显示历史条数。含 [Sparkle 更新模块](build.md#更新检查)的构建还会在 `start()` 中尝试启动更新检查。

正常退出时，`applicationShouldTerminate` 返回 `.terminateLater`，重复请求复用同一次退出流程。

1. [AppCoordinator.stop](../../Sources/SnapClipApp/App/AppCoordinator.swift) 标记停止，结束截图，收起面板并释放预览资源。随后关闭设置，停止监听，注销热键，取消后台和行内识别。
2. [ClipboardDeletionSession.finish](../../Sources/SnapClipCore/Clipboard/ClipboardDeletionSession.swift) 等待先前提交的写入，结束撤销窗口，再等待写队列执行数据库维护。
3. 代理调用 `reply(toApplicationShouldTerminate:)` 允许退出。强制退出会跳过这条路径，[下次打开数据库时会处理遗留删除](clipboard.md#删除撤销与容量)。

## 窗口和焦点

历史面板和识别结果面板共用 [FloatingPanel](../../Sources/SnapClipApp/Shared/FloatingPanel.swift)。它们可以接收键盘输入，同时使用 `.nonactivatingPanel` 保留外部应用的激活状态。判断粘贴目标时要看系统前台应用，不能只看哪个窗口接收按键。

| 界面 | 谁管理 | 显示与关闭的影响 |
| --- | --- | --- |
| [菜单栏](../../Sources/SnapClipApp/Features/MenuBar/StatusBarController.swift) | `AppDelegate` 持有一个控制器 | 打开前构建菜单，展开期间保持行的位置稳定。关闭时取消缩略图任务并隐藏详情预览 |
| [历史面板](../../Sources/SnapClipApp/Features/Clipboard/ClipboardPanelController.swift) | 协调器按需创建并复用 | 每次显示都记录有效的外部前台应用。普通隐藏会取消传输，成功回写后的 `dismissAfterTransfer()` 保留待发的粘贴动作。点击其他应用时避免抢回焦点 |
| [截图覆盖层](../../Sources/SnapClipApp/Features/Capture/CaptureOverlayController.swift) | 协调器为一次截图创建一个显示器会话，抓屏成功后创建覆盖层 | 快捷键截图保留历史和识别结果面板的画面，菜单截图和重新框选先收起面板。目标屏幕消失、位置、尺寸或缩放变化时结束会话并释放覆盖层 |
| [识别结果面板](../../Sources/SnapClipApp/Features/Vision/VisionResultPanelController.swift) | 协调器复用控制器，每次展示创建新请求 | 打开前收起历史面板。只有用户发起的展示动作将其前置，异步结果只更新已有视图 |
| [屏幕贴图](../../Sources/SnapClipApp/Features/Pin/PinWindowManager.swift) | `PinWindowManager` 按 UUID 持有多个控制器 | 每个窗口可独立拖动、缩放和关闭。关闭贴图不改变历史置顶状态 |
| [偏好设置](../../Sources/SnapClipApp/Features/Settings/SettingsWindowController.swift) | 协调器在窗口打开期间复用控制器 | 使用会激活应用的 `NSWindow`。关闭时结束录制、轮询和本地事件监听，清除控制器引用 |

常驻的全局快捷键由 Carbon 接收。SnapClip 的菜单展开时，Carbon 可能等菜单关闭后才分发截图按键。[CaptureMenuTracker](../../Sources/SnapClipApp/App/CaptureMenuTracker.swift) 监听[菜单跟踪通知](https://developer.apple.com/documentation/appkit/nsmenu/didbegintrackingnotification)，仅暂停截图键的全局注册，在菜单事件循环中匹配当前设定的按键组合，菜单关闭后恢复注册。方向键和其他未匹配的按键仍交给菜单。

进入截图后，`CaptureHotKeySession` 临时注册[截图命令](../../Sources/SnapClipCore/Capture/CaptureKeyCommand.swift)，覆盖层也可通过本地按键事件处理相同的命令。截图工具栏的菜单展开期间暂停这些命令，让菜单处理回车和 Esc。

历史面板通过本地事件监听处理搜索、删除和预览。输入法尚有未提交的组合文本时，面板把按键交还给编辑器。修改按键逻辑时还要检查搜索框编辑状态，以免把撤销输入误判成撤销删除。

## 偏好设置如何生效

[AppSettings](../../Sources/SnapClipCore/Models/AppSettings.swift) 是主 actor 上的可观察对象。面板位置、尺寸、回车行为和菜单最近记录数等偏好写入 `UserDefaults`。涉及外部资源的更改还有额外步骤。

- **全局快捷键**　[HotKeyManager](../../Sources/SnapClipCore/System/HotKeyManager.swift) 按键码和修饰符识别组合。启动时先注册已保存的自定义组合，再尝试默认组合，跳过已禁用的动作。设置展示期望绑定和失败状态，菜单只展示实际注册成功的组合。截图会话中、正在退出或存在模态窗口时，协调器忽略全局热键回调。
- **录制与回滚**　`SettingsViewModel` 录制时暂时注销全局热键。取消、切换页签、窗口失焦或关闭都会恢复注册。新组合通过冲突检查且注册成功才写入偏好。全部重置要求所有默认组合都可用，失败时重新按原设置注册。
- **历史保留与识别**　[SettingsView](../../Sources/SnapClipApp/Features/Settings/SettingsView.swift) 先请求写队列核对和应用历史上限，成功后才保存偏好。菜单最近记录数设为零只隐藏预览。关闭自动识别会取消后台队列，已有识别结果保留。
- **登录时启动**　[LaunchAtLoginManager](../../Sources/SnapClipCore/System/LaunchAtLoginManager.swift) 仅在 `.app` 包中可用。注册或注销后重新读取 `SMAppService.mainApp.status`，操作失败时设置页提供系统设置入口。

## 权限边界

[PermissionsManager](../../Sources/SnapClipCore/System/PermissionsManager.swift) 读取系统授权。设置窗口显示、重新获得焦点或应用重新激活时刷新状态。窗口可见且仍缺权限时才定期复查，关闭后停止。

| 系统能力 | 检查时机 | 无法使用时 |
| --- | --- | --- |
| 屏幕录制 | 截图与设置共用 `ScreenRecordingAccess`，并发请求只允许一次检查。设置页授权操作不会顺带启动截图 | 首次请求未获准就结束。后续截图限频提示，用户可主动打开系统设置。实际截屏被拒绝时，即使预检仍通过也保留设置入口，允许重试 |
| 辅助功能 | 打开历史面板时刷新，发送按键前由 [PasteService](../../Sources/SnapClipApp/Shared/PasteService.swift) 再次校验 | 缺少授权或有效目标时只复制。焦点转移、内容被改写等情况会中止待发送的快捷键，详见[回写与跨应用粘贴](clipboard.md#回写与跨应用粘贴) |

## 异步结果由谁接收

`@MainActor` 让窗口操作与界面状态更新在主 actor 上执行，但一次 `await` 期间用户可能已经换了操作。定位旧结果覆盖新状态的问题时，可以检查各路径在返回后验证的条件。

| 路径 | 结果生效条件 |
| --- | --- |
| 抓屏与导出 | 当前仍持有发起任务的 `CaptureDisplaySession` 或覆盖层，任务未失效 |
| 异步复制与粘贴 | [复制票据](../../Sources/SnapClipCore/Clipboard/ClipboardMonitor.swift)的序号、剪贴板版本仍有效。粘贴另需目标进程仍在前台 |
| 历史搜索 | 当前查询、分类、面板会话和数据版本仍匹配 |
| 摘要分页 | [分页缓存](../../Sources/SnapClipCore/Clipboard/ClipboardSummaryPages.swift)核对任务取消状态、整页记录 ID 列表和数据版本。不同查询可复用同一页，隐藏面板时清空 |
| 识别 | [结果会话](../../Sources/SnapClipCore/Vision/VisionResultSession.swift)核对请求 ID。历史内的手动任务按记录 ID 和识别模式区分，后台任务只补齐缺失字段 |

对应测试包括[热键注册与回滚](../../Tests/SnapClipCoreTests/App/AppSettingsHotKeyTests.swift)、[截屏授权状态](../../Tests/SnapClipCoreTests/Capture/CaptureStartupTests.swift)和[粘贴权限降级](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardPermissionTests.swift)。实际焦点、输入法和系统弹窗需在[桌面环境验证](build.md#桌面验证)。
