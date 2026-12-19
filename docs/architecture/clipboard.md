# 剪贴板历史与粘贴

[架构总览](README.md)

系统剪贴板、历史库和面板的生命周期不同。系统剪贴板随时可能被其他应用改写，历史库按采集顺序处理事件，面板只展示最近发布的快照。排查丢失、乱序或粘贴错误时，先确定问题发生在哪一步。

## 从复制到历史记录

```mermaid
flowchart TD
    PB["NSPasteboard"] -->|轮询| M["ClipboardMonitor"]
    M -->|文本或图片字节| W["ClipboardWriter 串行队列"]
    W -->|元数据与全文| DB[("history.sqlite")]
    W -->|原图| PNG["Images/*.png"]
    W -->|摘要快照| S["ClipboardStore"]
    DB -->|只读连接| R["ClipboardSearchReader"]
    R -->|命中 ID、分页摘要和文字预览| S
    S --> UI["历史面板与菜单"]
    UI -->|选中记录| A["AppCoordinator"]
    A -->|请求回写| M
    M -->|写入并跳过自身变更| PB
```

[ClipboardMonitor](../../Sources/SnapClipCore/Clipboard/ClipboardMonitor.swift) 在主线程轮询 `changeCount`，默认间隔 0.35 秒。启动时以当前版本为基线，睡眠时暂停，唤醒时立即检查。轮询之间连续复制的内容可能只留下最后一次。历史记录的来源取首次采样时的前台应用。

- 偏好设置和历史记录右键共用[排除应用名单](../design/clipboard-app-exclusions.md)。[AppSettings](../../Sources/SnapClipCore/Models/AppSettings.swift) 在本机保存 [Bundle ID 和显示名](../../Sources/SnapClipCore/Clipboard/ClipboardSourceApp.swift)，按完整 ID 忽略大小写匹配。命中时只记下已处理的剪贴板版本，在读取文件、文本和图片前退出。不修改系统剪贴板、已有历史或 SnapClip 的主动写入行为。
- 名单非空时，监视器在被排除应用失去前台时核对版本，并在轮询先于通知时参考上次前台应用。应用自报的 `org.nspasteboard.source` 只能作为额外跳过依据。快速切换、后台写入和浏览器扩展仍可能造成误判。延迟重试的图片始终沿用首次来源并复核当前规则。恢复记录前先跳过仍待处理的匹配版本，避免补录。
- 默认跳过带有隐藏、临时、自动生成或 1Password 标记的内容。过滤依赖来源应用提供标记，未标记的敏感文本仍可能入库。复制文件时跳过文件 URL 及伴随的图标和文件名。
- 同一份内容优先取 PNG，其次取 TIFF，再取字符串。主线程取出字节，写队列负责 TIFF 转换、尺寸读取和入库，避免后来的文本越过较慢的图片。
- [ClipboardImageBuffer](../../Sources/SnapClipCore/Clipboard/ClipboardImageBuffer.swift) 在排队的源数据超过预算时尝试用临时文件做内存映射，写入前先移除文件的目录项。容量不足时，外部图片只在剪贴板版本未变时重试。截图则可从仍有效的剪贴板数据提供者取回 PNG。队列排空后允许单张超大图进入，队列预算不能用来推算进程内存上限。

## 存储、去重与排序

[AppCoordinator](../../Sources/SnapClipApp/App/AppCoordinator.swift) 创建 [ClipboardStore](../../Sources/SnapClipCore/Clipboard/ClipboardStore.swift) 时启用后台打开和分页摘要。打开数据库、迁移和后续写入共用一个先进先出的队列。主线程上的 `@Observable` Store 只接受版本更新的快照。回调按提交顺序交付，多个回调可以共享一份最新快照。需要读到先前所有写入时调用 `waitForPendingChanges()`。

默认目录为 `~/Library/Application Support/SnapClip/`。[SQLite 实现](../../Sources/SnapClipCore/Clipboard/ClipboardSQLiteDatabase.swift) 使用 WAL，按 `PRAGMA user_version` 迁移，当前结构版本为 4。

| 数据 | 保存方式与边界 |
| --- | --- |
| `history.sqlite` 中的 `clipboard_items` | 保存 UUID、完整文本、来源、时间、置顶状态、图片文件名与尺寸、OCR 和二维码结果。`content_hash` 唯一。 |
| `Images/<UUID>.png` | 新图先原子写入文件，再插入记录。文件名由独立 UUID 生成，从 `imageFileName` 读取。文件和数据库不共享事务。成功加载历史后会清理无引用的 PNG。 |
| 旧版 `history.json` | 仅在库为空时尝试导入可解码记录，成功后尝试移为 `history.json.migrated`。清空当前历史不会清除这份旧归档。 |

文本按原始 UTF-8 字节计算 SHA-256，去掉首尾空白仅用于排除空内容和判断 HTTP(S) 链接。图片按 PNG 字节去重。重复内容复用原 ID、置顶和识别结果，更新 `updatedAt`，只补缺失的来源信息。SQLite 插入失败时，当前进程仍可能发布内存摘要，因此能在面板中看到记录并不能保证重启后仍可读取。

面板将置顶项排在前面，两组内部按更新时间倒序排列。菜单的 `recentItems` 按时间合并两组。[链接预览](../../Sources/SnapClipCore/Models/ClipboardItem.swift)会隐藏账号、密码、查询参数和片段。点击时，[菜单控制器](../../Sources/SnapClipApp/Features/MenuBar/StatusBarController.swift)用 ID 重新查找记录，复制完整内容。

## 搜索与预览

[历史面板](../../Sources/SnapClipApp/Features/Clipboard/ClipboardHistoryView.swift) 在空查询时按 `orderRevision` 复用列表位置。非空查询使用 `revision`，这样 OCR 或二维码结果更新后会重新搜索，同时保留未筛选列表的顺序。面板取消旧任务，应用结果前复核本次面板会话、查询、分类和版本。

1. `ClipboardSearchReader` 通过独立只读连接搜索已提交的正文、OCR、二维码内容和来源应用名。去掉首尾空白后，至少 3 个 Unicode 标量的查询使用 FTS5 trigram 短语匹配，更短的查询使用转义过的 `LIKE`。主表触发器维护外部内容索引 `clipboard_items_fts`。读取失败时，`searchIDs` 回退到内存摘要匹配，可能漏掉长文本尾部。
2. [ClipboardHistoryIndex](../../Sources/SnapClipCore/Clipboard/ClipboardHistoryIndex.swift) 将命中 ID 与当前快照相交，计算分类计数、分组和选中位置。桌面端常驻的 [ClipboardItem](../../Sources/SnapClipCore/Models/ClipboardItem.swift) 只保留正文和 OCR 各 128 字符的前缀。[ClipboardSummaryPages](../../Sources/SnapClipCore/Clipboard/ClipboardSummaryPages.swift) 按 64 条一页取扩展摘要，正文和 OCR 各取最多 2,048 字符，最多缓存 3 页。
3. [详情面板](../../Sources/SnapClipApp/Features/Clipboard/ClipboardDetailPane.swift) 先显示有限预览。正文或 OCR 摘要被截断时，`loadPreview` 在首次加载后通过只读连接取已提交的预览，避免排在图片转码后面。同一版本、记录和内容类型的并发预览共享一次读取，最后一个调用方取消时才取消底层任务。只有数据库读取出错才回退到写队列。匹配落在摘要之外时，按块读取命中上下文。展开或复制仍按原有顺序按需读取全文。
4. [ClipboardImageCache](../../Sources/SnapClipApp/Features/Clipboard/ClipboardImageCache.swift) 分开解码缩略图和大图，合并同一文件、同一尺寸的请求。快速预览的大图仅由可见视图持有。隐藏面板时取消图片请求并清空预览，持续空闲后释放缩略图和全文缓存。
5. 展开图片时，缩略图按原比例显示，搜索命中时补一行上下文。下方的[识别按钮](../../Sources/SnapClipApp/Features/Clipboard/ClipboardRecognitionActions.swift)分别处理文字和二维码。已有结果时，悬停可查看字数或二维码数量，右键可直接复制。若有限预览仍被截断，只提示已识别文字，避免把前缀长度当作总字数。
6. 点击识别按钮可查看已有结果或发起识别。手动识别完成后，只有当前会话中仍展开的原记录可以自动打开[识别浮层](../../Sources/SnapClipApp/Features/Clipboard/ClipboardRecognitionPopover.swift)。浮层按对应按钮定位，按需读取 OCR 全文或列出每个二维码。编辑只影响浮层内用于复制和贴图的副本。按 `Esc` 关闭浮层后，快捷键重新交由历史面板处理。

图片识别默认手动触发。开启自动识别后，应用将后续采集到的图片文件 URL 交给 [ClipboardVisionIndexer](../../Sources/SnapClipCore/Vision/ClipboardVisionIndexer.swift) 串行处理，不批量回扫旧库。它跳过已有识别结果、尺寸不符或重复排队的图片。等待队列满时，移除最早排队的任务以容纳新图。手动识别分别更新 OCR 或二维码列，后台任务返回时只补齐仍缺失的字段。用户删除记录时，协调器取消相关识别任务。识别模式和子进程的区别见[本机识别与资源释放](capture.md#本机识别与资源释放)。

## 列表操作

[面板控制器](../../Sources/SnapClipApp/Features/Clipboard/ClipboardPanelController.swift)打开面板时聚焦[搜索框](../../Sources/SnapClipApp/Features/Clipboard/ClipboardSearchField.swift)。`Tab` 和 `⇧Tab` 在顶栏切换分类。输入法组词时，按键交给系统处理。编辑非空搜索词时，`⌘⌫` 优先删除文字。搜索框有焦点时，`⌘Z` 撤销编辑，焦点回到列表后才撤销删除。

单击记录或按空格切换[选中行](../../Sources/SnapClipApp/Features/Clipboard/ClipboardRowView.swift)的详情，`⇧空格` 在搜索框输入空格，`⌘Y` 切换快速预览。长文本展开时用正文替换摘要。能在一行完整显示的[短文本](../../Sources/SnapClipCore/Clipboard/ClipboardInlineText.swift)沿用原生文本视图，拖选后按回车只传输所选部分。列表底部渐隐，并预留滚动空间让末行完整显示。反馈和「撤销」入口临时显示在顶栏。

双击默认执行回车操作，已有的开关设置会保留。第一次单击时保存记录 ID，第二次按下鼠标时先核对选中项，避免展开后误点移到光标下的其他内容。当前结果的前九条始终显示序号，按住 `⌘` 时高亮。点击序号或按 `⌘1` 到 `⌘9` 对整条记录执行默认操作，滚动列表不会重新编号。

右上角「…」和记录的右键菜单共用复制、粘贴和贴到屏幕操作。`⌘P` 将记录贴到屏幕，成功后收起面板，读取失败则保留面板并提示。复制并保留窗口、置顶和删除可从右键菜单进入。

## 删除、撤销与容量

| 操作 | 写队列的处理方式 |
| --- | --- |
| 删除记录、清空未置顶记录 | [ClipboardDeletionSession](../../Sources/SnapClipCore/Clipboard/ClipboardDeletionSession.swift) 为历史面板和设置共享一个默认 8 秒的撤销窗口。单条连删可合并。清空只处理确认集合中执行时仍未置顶的记录。 |
| 等待撤销 | 事务写入 `clipboard_pending_deletions`，用批次 ID、原行号和图片文件名标记。正文留在原表，普通查询和更新排除这些行。若重新复制相同内容，插入触发器用新记录替换待删行，撤销不会覆盖新记录。 |
| 撤销或到期 | 撤销时移除标记并恢复仍在的记录。到期或正常退出时删除待删行，提交后清理无引用图片。异常中断后，下次打开写连接会完成遗留删除。 |
| 超过容量或调低上限 | 只裁剪最旧的未置顶项，不进入撤销窗口。[设置页](../../Sources/SnapClipApp/Features/Settings/SettingsView.swift) 通过 `applyHistoryLimit` 在写队列重新核对将删除的数量，有变化且仍需删除时要求再次确认。 |

[AppSettings](../../Sources/SnapClipCore/Models/AppSettings.swift) 优先沿用已保存上限。没有设置值时，全新安装默认 100 条，检测到旧历史则沿用 300 条。因此，启动必须在创建 SQLite 文件前检查历史是否存在。

## 回写与跨应用粘贴

1. [ClipboardPanelController](../../Sources/SnapClipApp/Features/Clipboard/ClipboardPanelController.swift) 显示面板前记录原前台应用。按回车时，[权限判断](../../Sources/SnapClipCore/System/PermissionsManager.swift) 结合用户偏好决定操作。缺少辅助功能权限或有效目标时，默认和备用操作都只复制。
2. `AppCoordinator.transfer` 取消上一次传输，调用 `beginCopy()` 保存本次序号和剪贴板版本。异步读取完整文本或 PNG 后，`writeHistoryItem` 重新校验 `CopyTicket`。图片的纯文本操作要求已有非空 OCR。读取或写入失败时提示错误并保留面板。
3. 写入时，监视器记录自身写入的版本，避免下一轮重复入库。普通历史回写不改变排序。图片先提供 PNG，按需生成 TIFF。
4. 需要粘贴时，面板收起并尝试恢复焦点。[PasteService](../../Sources/SnapClipApp/Shared/PasteService.swift) 在 350 毫秒期限内复核权限、目标进程、前台应用和写入后的剪贴板版本，再向原进程发送 `⌘V`。切到第三个应用、再次复制或重开面板会中止待发按键。发送事件后无法确认目标应用是否接受内容。

**复制截图或图片贴图时，写入剪贴板和保存历史可以分别成功或失败。** `enqueueImagePNG` 发现票据过期会直接返回 `.superseded`，跳过历史队列。票据有效时，即使系统剪贴板写入失败，也会尝试保存历史。反过来，剪贴板写入成功后，图片文件仍可能保存失败。排查时应分别查看同步返回值和异步回调。

## 修改时如何验证

| 改动 | 对应测试 | 仍需在 macOS 上观察 |
| --- | --- | --- |
| 采集与识别 | [图片队列](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardImageBufferTests.swift)、[后台写入](../../Tests/SnapClipCoreTests/Clipboard/History/ClipboardBackgroundTests.swift) | 交替复制图片和文本，检查顺序。复制文件，确认图标未入库 |
| 排除应用 | [规则、来源与重试](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardExclusionTests.swift) | 在设置和历史右键中分别排除与恢复，验证快速切换时的采集、系统粘贴和旧记录保留 |
| 搜索与预览 | [搜索](../../Tests/SnapClipCoreTests/Clipboard/Search/ClipboardSearchTests.swift)、[摘要分页](../../Tests/SnapClipCoreTests/Clipboard/History/ClipboardMemoryTests.swift) | 搜索长文本尾部，快速切换查询和分类，复制后核对完整原文 |
| 列表操作 | [行内选取](../../Tests/SnapClipCoreTests/Clipboard/Panel/ClipboardInlineTextTests.swift)、[回车操作](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardPermissionTests.swift)、[面板与双击设置](../../Tests/SnapClipCoreTests/Clipboard/Panel/ClipboardPanelSettingsTests.swift) | 对调回车操作，分别用双击、行尾序号和键盘提交。检查中文选词、搜索空格、图片识别和贴图后的面板状态 |
| 删除与保留 | [数据库撤销](../../Tests/SnapClipCoreTests/Clipboard/History/ClipboardSQLiteUndoTests.swift)、[历史上限](../../Tests/SnapClipCoreTests/Clipboard/History/HistoryLimitTests.swift) | 在测试历史库删除图片，重新复制相同内容后撤销，确认只保留新记录 |
| 复制与粘贴 | [复制顺序](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardCopyTicketTests.swift)、[粘贴权限](../../Tests/SnapClipCoreTests/Clipboard/Transfer/ClipboardPermissionTests.swift) | 分别验证正常粘贴、无权限仅复制，以及切到第三个应用时取消粘贴 |
