# SnapClip 区域 GIF 录制

首版设计 · macOS 14+ · [实现与验证](../architecture/capture.md#录制-gif)

沿用截图框选。选好区域，按 `G`，演示操作，再按一次截图快捷键停止。看完循环预览，决定是否保存为 GIF。

**录制只产生本地文件。** SnapClip 不把动图、单帧、缩略图、文件地址或路径写入系统剪贴板和历史。用户在其他应用中的正常复制照常记录。

## 交互

| 阶段 | 用户看到的内容 | 行为 |
| --- | --- | --- |
| 框选 | 「更多」首项「录制 GIF　G」 | 标准和紧凑布局共用入口，主工具栏宽度、回车复制和 `S` 保存 PNG 都保持原样 |
| 准备 | 选区外侧显示「3 · 取消」 | 收起冻结画面，恢复桌面操作。倒计时 3 秒，点击取消或按 `Esc` 回到原选区 |
| 录制 | 细红框，框外显示「● 00:06 / 00:30　■ 停止」 | 点击停止、再次按当前截图快捷键或从菜单栏停止。到 30 秒自动停止 |
| 预览 | 循环播放，显示时长、分辨率、文件大小 | 「放弃」「重录」「保存…」。重录沿用原区域，取消重录或新片段生成失败可回到上一段 |
| 保存 | 系统保存面板，默认名 `SnapClip-日期-时间.gif` | 取消或写入失败回到预览，成功后提示「GIF 已保存」并关闭 |

- 固定录制单个显示器上的矩形。选择窗口也只取当时的矩形，窗口移动时录制框保持原位。记录画面中的指针，不录音。
- 只有选区已确定、没有拖动、输入、标注或导出任务时才能录制。存在标注时入口禁用，提示「请先清空标注」。尤其不能让用户以为静态打码会在动态画面中生效。输入文字时 `G` 始终交给输入框。
- 开始后撤掉截图的单键快捷键，`Esc`、回车等按键交回前台应用。红框不拦鼠标，控制条不抢焦点。优先放在选区下方，其次上方或侧边。全屏时保留屏幕边缘的停止按钮，也可从菜单栏停止。
- 建议首版最高 10 帧/秒，长边上限 1280 像素，等比缩小、不放大小选区。暂缓暂停、裁剪时长、动态标注和画质设置。

## 接入现有截图

[截图服务](../../Sources/SnapClipCore/Capture/ScreenCaptureService.swift) 只获取一次快照。[静态导出](../../Sources/SnapClipCore/Capture/CaptureExportRequest.swift) 仍处理复制、PNG、贴图和识别。录制从选区另开一条实时采集流程。

1. **交接选区**　[工具栏](../../Sources/SnapClipApp/Features/Capture/CaptureToolbar.swift) 和 [G 键](../../Sources/SnapClipCore/Capture/CaptureKeyCommand.swift) 进入同一个 `requestGIFRecording()`。[覆盖层](../../Sources/SnapClipApp/Features/Capture/CaptureOverlayController.swift) 检查 `finalizedRect`、输入及编辑状态。只向录制会话传显示器 ID、屏幕几何、缩放和局部选区，不传静态截图。等菜单退出后隐藏覆盖层，首帧成功再释放它。
2. **管理会话**　[AppCoordinator](../../Sources/SnapClipApp/App/AppCoordinator.swift) 持有唯一的 `GIFRecordingSession`。复用 [CaptureDisplaySession](../../Sources/SnapClipApp/App/CaptureDisplaySession.swift) 的屏幕校验与刷新等待。切换时单独关闭覆盖层，保留显示器观察。把截图快捷键的停止分支放在现有 `!isCapturing` 守卫之前。[菜单栏](../../Sources/SnapClipApp/Features/MenuBar/StatusBarController.swift) 录制中显示「停止录制」。同一时刻只允许一个截图或录制会话。
3. **实时采集**　Core 层的 `GIFRegionRecorder` 使用 [SCStream](https://developer.apple.com/documentation/screencapturekit/scstream) 和显示器过滤器，按显示器左上角局部坐标设 [sourceRect](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/sourcerect)。输出宽高另按源像素比例计算。校验选区边界，禁止空矩形回退到整屏。通过[应用过滤](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init%28display%3Aexcludingapplications%3Aexceptingwindows%3A%29)排除 SnapClip 的界面，已有贴图按窗口 ID 作为例外保留。只接收屏幕帧，设 `showsCursor = true`、`capturesAudio = false`、`minimumFrameInterval = 1/10 s`，流队列深度 3。
4. **流式编码**　串行处理[完整帧](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos)，转成不透明 sRGB 像素。首帧写全图，其后逐行比较，只编码变化区域的外接矩形。相同画面合并停留时间。编码忙时只保留最新待处理帧，丢帧后按时间戳补足延迟。首个有效帧起计，停止时按同一时间基准补齐末帧，静止画面也能按时结束。
5. **生成文件**　`GIFStreamWriter` 用 Image I/O 编码单幅图像，再按 [GIF89a](https://www.w3.org/Graphics/GIF/spec-gif89a.txt) 写入偏移、局部色表、延迟和压缩数据。只解析内部生成的数据，逐段校验长度、尺寸、透明索引和交错标志。保留上一帧画面，延迟按累计时间取整至百分之一秒。循环次数设为 0。全程写入独立的私有临时目录，停止时封口并校验可解码。
6. **预览与保存**　预览按需解码，限制缓存帧数。通过 [NSSavePanel](https://developer.apple.com/documentation/appkit/nssavepanel) 选定路径，在目标目录写入临时副本后原子替换。失败保留原片，可换目录重试。成功、放弃、正常退出时清理本次临时文件，启动时清理本应用遗留的过期会话。

**剪贴板隔离**　录制模块只交付文件 URL 和元数据。绕开 `beginCopy`、`publishImagePNG`、`ClipboardStore` 和图片识别队列，不暂停 [ClipboardMonitor](../../Sources/SnapClipCore/Clipboard/ClipboardMonitor.swift)。无需新增历史类型或修改数据库。

## 编码验证

在一台 Apple 芯片 Mac 上用 Swift 6.3.3 优化构建，macOS 26.7.3。每组生成 300 帧 1280 × 720 合成画面，目标时长 30 秒。峰值取独立测试进程的最大常驻内存，耗时仅统计编码流程。结果为单次样本，不含屏幕采集、应用窗口和预览开销。

| 方案与画面 | 峰值内存 | 累计编码耗时 | GIF 大小 |
| --- | ---: | ---: | ---: |
| 先存 PNG，再由 Image I/O 整段合成，列表与指针移动 | 1864 MiB | 2.91 秒，另需 PNG 落盘 | 0.36 MiB |
| 逐帧写入，同样的列表与指针移动 | 44 MiB | 0.16 秒 | 0.45 MiB |
| 逐帧写入，整幅渐变持续变化 | 96 MiB | 3.34 秒 | 43.00 MiB |

三组均回读核对尺寸、帧数、总时长与循环标记，逐帧方案还抽查了指针位置。建议采用逐帧写入。代价是需要维护 GIF 数据块拼装逻辑，小范围变化样本的成品略大。实际大小取决于画面变化，预览应读取文件字节数。

## 落地顺序与验收

1. **先验证编码器。** 用合成帧覆盖静止、长停顿、丢帧、整屏滚动、单像素变化及末帧。对照原图检查偏移、拖影和色差，在不同播放器验证循环。测试磁盘不足、编码失败与临时文件清理。
2. **接通区域录制。** 真机验证 1×、Retina、副屏负坐标、全屏和贴边选区。检查选区外像素、红框和计时器均未入镜，鼠标、滚动和键盘可操作原应用。断屏、缩放变化、休眠或权限被撤销时立即停采，不切换到别的屏幕。可完整封口的片段进入预览，无有效帧则退出并提示。
3. **验证交付和隔离。** 停止、到时和流中断共用幂等收尾。验证取消倒计时、快速重录、取消保存、失败重试及退出。无外部复制时核对系统剪贴板内容与 `changeCount`、历史记录和 OCR 队列均未变。录制中另复制一条文本，确认只新增该文本。回归普通截图的复制、保存与打码。
