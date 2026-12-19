# 截图、标注、贴图与识别

[架构总览](README.md)

一次截图只处理一个显示器。选区、标注和五种静态导出动作都基于同一帧快照。窗口边界决定裁剪范围，其他窗口遮住的内容不会被还原。[录制 GIF](#录制-gif) 复用选区，重新采集该区域的实时画面。

## 从触发到关闭

菜单栏、全局快捷键、剪贴板面板和识别结果中的重新截图都进入 [AppCoordinator.startRegionCapture](../../Sources/SnapClipApp/App/AppCoordinator.swift)。协调器在主线程上管理权限任务、显示器会话和覆盖层，避免重复启动。

```mermaid
flowchart TD
    A["触发截图"] --> B{"屏幕录制权限"}
    B -->|已获准| C["锁定目标显示器，按触发方式处理面板"]
    B -->|未获准| Z["结束本次请求"]
    C --> D["获取屏幕图像和窗口列表"]
    D -->|会话仍有效| E["显示覆盖层，编辑选区与标注"]
    E -->|选区稳定| F["冻结导出参数，在后台裁剪和合成"]
    E -->|未标注的选区按 G| R["倒计时"]
    R -->|取消| E
    R -->|首帧就绪| T["实时录制选区"]
    T -->|停止或到时| V["循环预览"]
    V -->|重录| R
    V -->|保存或放弃| H
    F -->|准备失败或取消| E
    F -->|复制或保存| G{"写入成功"}
    G -->|失败、取消或复制已过期| E
    G -->|成功| H["关闭覆盖层"]
    F -->|贴图或识别| H
    E -->|退出截图| H
```

1. **检查权限**　截图与设置页共享[屏幕录制授权状态](runtime.md#权限边界)。仅在获得授权后创建截图会话。ScreenCaptureKit 仍可能拒绝实际请求，协调器会记下结果。其他抓屏错误可重试。
2. **选择显示器**　优先选择鼠标所在屏幕，找不到时依次尝试主屏和第一块屏幕。[CaptureDisplaySession](../../Sources/SnapClipApp/App/CaptureDisplaySession.swift) 保存显示器 ID、屏幕位置、尺寸和缩放因子。
3. **处理面板与菜单**　快捷键截图保留历史面板、识别结果、展开的菜单和已显示的详情预览。点击菜单中的截图命令或识别结果中的「重新框选」会先收起菜单和面板。两种路径都先收起状态提示。抓屏前有窗口刚收起时，等待一次显示刷新，最多等 120 毫秒。
4. **获取快照**　[ScreenCaptureService](../../Sources/SnapClipCore/Capture/ScreenCaptureService.swift) 调用 `SCScreenshotManager` 截取不含鼠标指针的图像，并行读取按前后顺序排列的窗口信息。图像和悬停命中列表都排除本次收起的窗口。面板和贴图可单独选中。快捷键截取菜单时，命中列表还包含本进程的菜单、子菜单及预览。快照完成后，[CaptureMenuTracker](../../Sources/SnapClipApp/App/CaptureMenuTracker.swift) 结束菜单跟踪，等 AppKit 退出菜单事件循环后再让覆盖层接管键盘。覆盖层显示后才收起实际面板。
5. **结束会话**　抓屏期间由会话接收 Esc，覆盖层显示后由 [CaptureOverlayController](../../Sources/SnapClipApp/Features/Capture/CaptureOverlayController.swift) 接管按键。目标屏幕消失，或其位置、尺寸、缩放因子发生变化，都会使会话失效。`finishCaptureOverlay()` 取消任务、解除观察、停止悬停探测、清空预览缓存并收起面板。异步回调还要核对会话或覆盖层实例，避免旧结果影响下一次截图。

## 坐标与交互

| 边界 | 单位和原点 | 转换规则 |
| --- | --- | --- |
| AppKit → 覆盖层 | 全局点，纵轴向上 | 鼠标转为显示器左上角局部点，`x = mouse.x - frame.minX`，`y = frame.maxY - mouse.y` |
| Quartz 窗口 → 选区 | 全局点，纵轴向下 | 窗口先与 `SCDisplay.frame` 求交，再减去该显示器原点 |
| 选区 → 图像 | 局部点 → 左上角像素 | `ScreenCaptureService.pixelRect` 按图像和视图的实际宽高分别换算，左上向下取整、右下向上取整，并限制在图像内。尺寸提示与导出共用这段逻辑 |
| 选区 → 贴图 | 局部点 → AppKit 全局点 | 初始原点为 `(frame.minX + selection.minX, frame.maxY - selection.maxY)`，宽高沿用选区点数 |

[CaptureSelectionState](../../Sources/SnapClipCore/Capture/CaptureSelectionState.swift) 持有选区、拖动模式、草稿和已提交标注。修改交互时尤其要保持以下行为。

- [悬停探测](../../Sources/SnapClipCore/Capture/CaptureHoverSession.swift) 先命中最前方窗口，再由独立 actor 从快照中查找窗口内的更小区域。按下鼠标时锁定当时命中的目标。按住 Option 可选择整个窗口，也可在框选和缩放时绕过[边缘吸附](../../Sources/SnapClipCore/Capture/CaptureEdgeSnapper.swift)。
- 标注锚定在显示器局部点上。移动或缩放裁剪框时只改变可见范围。画笔或打码笔离开选区再进入会分成多段，但一次撤销会移除整笔。确认新选区后才清空原标注。
- 移动、缩放或标注期间收到导出命令，只暂存第一条。`endDrag` 先处理抬起鼠标时的最后一个采样点，再对有效编辑执行一次命令。取消拖动会丢弃待执行命令。

## 预览、合成与交付

[CaptureOverlayView](../../Sources/SnapClipApp/Features/Capture/CaptureOverlayView.swift) 分层绘制草稿和已提交标注。[CapturePreviewCache](../../Sources/SnapClipCore/Capture/CapturePreviewCache.swift) 按屏幕点尺寸串行生成马赛克与模糊预览，可在空闲时预热模糊效果，内存紧张时取消预热。效果尚未生成或生成失败时，画布保留不透明遮罩。

[CaptureExportRequest](../../Sources/SnapClipCore/Capture/CaptureExportRequest.swift) 固定动作、快照、屏幕矩形、选区和标注，交给后台任务。[CaptureAnnotationRenderer](../../Sources/SnapClipCore/Capture/CaptureAnnotationRenderer.swift) 在原图上裁剪，以取整后的实际裁剪原点对齐标注，按绘制顺序合成。相邻同模式的打码笔迹可合批处理。**选区内的打码效果一旦生成失败，整次导出停止**。复制、保存、贴图和两种识别都经过这一检查。

| 动作 | `AppCoordinator.deliverCapture` 及后续处理 |
| --- | --- |
| 复制 | 渲染前从 [ClipboardMonitor](../../Sources/SnapClipCore/Clipboard/ClipboardMonitor.swift) 取得 `CopyTicket`，编码 PNG 后校验复制序号和系统剪贴板的 `changeCount`。更新的复制操作优先。写入剪贴板成功即可关闭覆盖层，[历史入库](clipboard.md#从复制到历史记录)另有异步结果 |
| 保存 | 暂时隐藏覆盖层，并行进行 PNG 编码和文件选择。用户确认后在后台原子写入，取消或失败则恢复编辑 |
| 贴图 | 关闭覆盖层，把合成的 `CGImage` 与屏幕矩形交给贴图窗口 |
| 识别文字、识别二维码 | 先准备识别用的合成图，再关闭覆盖层并打开对应模式的结果面板。识别失败可以在该面板重试 |

### 贴图的生命周期

从截图直接贴到屏幕时，如果选区没有标注且像素面积不超过整屏的一半，导出任务会按原尺寸复制选区像素，让贴图窗口不再持有整屏快照。贴图保留原有色彩空间和位深，不使用识别图片的长边上限。创建独立位图失败时沿用原裁剪图。更大的选区和已经合成标注的图片跳过这次复制。

[PinWindowManager](../../Sources/SnapClipApp/Features/Pin/PinWindowManager.swift) 按 [PinItem](../../Sources/SnapClipCore/Models/PinItem.swift) 的 UUID 持有各自的窗口控制器。截图传入 `CGImage`，历史图片按需读取文件数据，历史文字和识别结果传入字符串。贴图仅在内存中管理，与历史记录的置顶标记相互独立。

[PinWindowGeometry](../../Sources/SnapClipCore/Pin/PinWindowGeometry.swift) 处理图片等比缩放、文本自由调整大小和显示器移除后的可拖动区域恢复。图片的复制、保存和识别使用原内容，窗口缩放和透明度只影响显示。关闭窗口会清理交互任务和屏幕观察，已经发起的截图贴图复制仍可完成，并受复制票据约束。

每张贴图通过 `PinItem.image` 共享同一份全尺寸图像。截图直接引用已合成的 `CGImage`。从历史创建的普通静态图片只建一次 ImageIO 图像，首次绘制时解码并允许缓存。实况文本复用它，手动识别和扫码在长边不超过 2560 像素时也复用它。超出此限制的历史图片仍使用 ImageIO 缩略图通道做手动识别。带方向标记或有多帧的文件保留原生显示方式。历史贴图复制与保存始终使用原始 PNG 字节。

图片贴图默认启用实况文本。[PinLiveTextQueue](../../Sources/SnapClipCore/Pin/PinLiveTextQueue.swift) 在指针进入图片内容区 300 毫秒后串行调度，自动识别仅限真实尺寸不超过 400 万像素的静态图片。停在工具栏或缩放边缘、移动和缩放贴图、打开右键菜单都会中止待触发的自动请求。回到内容区重新计时。右键「选择图中文字」可跳过等待和尺寸限制，手动选字期间只保留最后一张仍在悬停的贴图，手动请求结束后再为它计时。

[PinLiveTextCoordinator](../../Sources/SnapClipApp/Features/Pin/PinLiveTextCoordinator.swift) 只分析最终的贴图像素，按需创建 VisionKit 分析器，所有贴图复用一个选字层。鼠标离开内容区且没有选区时，30 秒后释放该层。关闭设置或收到内存压力通知时清除结果并取消任务。

工具栏和缩放边框优先接收点击。文字区域将拖选交给 VisionKit，空白处或按住空格拖动时移动窗口。选中文字后，⌘C 通过 `copyTextToClipboard` 记录所选文字，Esc 先清除选区。此功能独立于手动全文识别、二维码识别以及剪贴板图片后台索引。

## 录制 GIF

[GIFRecordingSession](../../Sources/SnapClipApp/Features/Capture/GIFRecordingSession.swift) 在倒计时期间保留截图供取消时恢复。首帧就绪后释放快照和截图快捷键，只保留显示器观察。录制中可用原有的全局截图快捷键停止。重录完成前保留上一段，取消保存回到预览。

[GIFRegionRecorder](../../Sources/SnapClipCore/Capture/GIFRegionRecorder.swift) 配置 `SCStream` 的显示器局部选区，排除本应用窗口并保留已有贴图。使用 3 个系统缓冲，采集回调复制像素后立即归还缓冲。编码繁忙时，待处理队列仅保留最新帧。

[GIFStreamWriter](../../Sources/SnapClipCore/Capture/GIFStreamWriter.swift) 比较相邻帧，按实际时间合并停留时长。首帧之后只写变化矩形。[GIFImageBlock](../../Sources/SnapClipCore/Capture/GIFImageBlock.swift) 使用 Image I/O 压缩单帧并组装局部调色板。预览按文件偏移读取各帧，在同一画布上绘制。私有临时文件由录制、预览和保存任务共同持有，最后一个持有者释放时删除。保存通过同目录临时副本原子替换目标，不调用剪贴板和历史写入接口。

## 本机识别与资源释放

[VisionRecognitionService](../../Sources/SnapClipCore/Vision/VisionRecognitionService.swift) 由协调器创建，供截图、贴图和剪贴板共享。服务内的 `Worker` actor 逐个解码、缩放和识别。文件请求只在 URL、尺寸上限和工作类型全部相同时复用进行中的任务。取消一个订阅不会中止其他订阅所依赖的文件分析。

| 工作类型 | Vision 请求 |
| --- | --- |
| `.manual(.text)` | [OCRPreprocessor](../../Sources/SnapClipCore/Vision/OCRPreprocessor.swift) 对符合条件的小字截图尝试灰度放大和对比度增强，随后只做文字识别 |
| `.manual(.qrCode)` | 跳过文字增强，只检测 QR 码 |
| `.clipboardIndex` | 用户开启自动识别后，[ClipboardVisionIndexer](../../Sources/SnapClipCore/Vision/ClipboardVisionIndexer.swift) 低优先级调度，在一次未增强的分析中同时请求文字与二维码 |

- **图像内存**　默认目标长边上限为 2560 像素。截图导出会提前缩小过大的识别图。对于面积不超过整屏一半的无标注小裁剪，尽量复制出独立位图，避免结果面板重试时连带保留整屏像素。
- **进程隔离**　[VisionProcess](../../Sources/SnapClipCore/Vision/VisionProcess.swift) 用 `--snapclip-vision-worker` 启动同一可执行文件。[入口](../../Sources/SnapClipApp/App/SnapClipApp.swift) 在创建 `NSApplication` 前分流。父子进程通过本地 Unix 套接字传输控制消息与[位图像素](../../Sources/SnapClipCore/Vision/VisionBitmap.swift)。空闲约 5 秒后释放连接，子进程随之退出并释放模型缓存。
- **故障处理**　位图格式不支持、子进程启动失败或普通通信故障时，可在应用进程内执行 Vision。子进程明确返回的识别错误直接上报。接收超时会终止子进程并返回超时错误，避免重复执行卡住的任务。
- **结果归属**　[VisionResultSession](../../Sources/SnapClipCore/Vision/VisionResultSession.swift) 用请求 ID 和取消状态过滤迟到的结果。成功后释放分析闭包，失败时保留供重试。[结果面板](../../Sources/SnapClipApp/Features/Vision/VisionResultPanelController.swift) 关闭时取消订阅、清空编辑内容与重试请求。取消订阅不保证已经运行的同步 Vision 调用立即停止。

## 修改时如何验证

排查截图延迟时，可在 Instruments 中查看 `SnapClip` 子系统的 `Capture` 事件。`Capture startup` 从创建显示器会话开始，包含 `Capture snapshot` 抓屏耗时，成功时标记 `Overlay ready`。导出阶段的 `Composite` 和 `Encode clipboard PNG` 分别记录标注合成与剪贴板 PNG 编码耗时。

| 改动 | 对应测试 | 仍需在 macOS 上观察 |
| --- | --- | --- |
| GIF 录制 | [选区、帧队列、编码、回放和保存重试](../../Tests/SnapClipCoreTests/Capture/GIFRecordingTests.swift) | 检查录制框、控制条不入镜，切换屏幕、休眠、重录、保存失败和取消后的行为 |
| 启动与坐标 | [权限与错误分类](../../Tests/SnapClipCoreTests/Capture/CaptureStartupTests.swift)、[裁剪与命中](../../Tests/SnapClipCoreTests/Capture/ScreenCaptureServiceTests.swift) | 从菜单和快捷键分别启动，在不同缩放比例的副屏截图，中途断开该屏幕 |
| 选区与标注 | [悬停](../../Tests/SnapClipCoreTests/Capture/Selection/CaptureHoverSelectionTests.swift)、[手势与撤销](../../Tests/SnapClipCoreTests/Capture/Selection/CaptureInteractionTests.swift)、[像素合成](../../Tests/SnapClipCoreTests/Capture/Markup/CaptureAnnotationRendererTests.swift) | 跨出选区再画回，调整裁剪范围，比较预览与导出的打码覆盖范围 |
| 交付与贴图 | [五种导出](../../Tests/SnapClipCoreTests/Capture/CaptureExportTests.swift)、[复制竞争](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardCopyTicketTests.swift)、[贴图可达性](../../Tests/SnapClipCoreTests/Pin/PinWindowReachabilityTests.swift) | 取消保存后继续编辑，在另一应用复制时确认旧截图不会覆盖新内容 |
| 贴图选字 | [原图复用](../../Tests/SnapClipCoreTests/Pin/PinItemTests.swift)、[实况文本调度](../../Tests/SnapClipCoreTests/Pin/PinLiveTextQueueTests.swift) | 从历史和截图各贴一张图片，测试内容区和工具栏间移动、跨贴图手动选字、复制和保存 |
| 识别与取消 | [模式与并发](../../Tests/SnapClipCoreTests/Vision/VisionRecognitionServiceTests.swift)、[位图传输](../../Tests/SnapClipCoreTests/Vision/VisionBitmapTests.swift)、[结果生命周期](../../Tests/SnapClipCoreTests/Vision/VisionResultSessionTests.swift) | 用同时包含文字和二维码的图片切换模式，快速关闭结果面板，观察空闲子进程退出 |
