# 构建、分发与验证

[架构总览](README.md)

## 从源码到应用包

SwiftPM 和 Xcode 共用 [App](../../Sources/SnapClipApp)、[Core](../../Sources/SnapClipCore) 和[测试](../../Tests/SnapClipCoreTests)目录。两套入口分别由 [Package.swift](../../Package.swift) 和 [project.pbxproj](../../SnapClip.xcodeproj/project.pbxproj) 定义。变更目标依赖、系统库或最低系统版本时，需要核对两处配置。

| 从仓库根目录执行 | 用途 |
| --- | --- |
| `make build` | 编译 SwiftPM 产物，快速检查代码能否构建 |
| `make test` | 执行 `swift test`，运行 Core 测试 |
| `make app` | 和 Xcode 共用 Debug 产物 `build/Debug/SnapClip.app` |
| `make release` | 用 SwiftPM 构建 Release 版 `build/SnapClip.app` |
| `make run` | 先构建 Debug 应用包，再通过 macOS 打开它 |
| `make xcode` | 打开原生 Xcode 工程。应用目标名为 `SnapClip`，对应 SwiftPM 的 `SnapClipApp` 可执行目标 |
| `make dmg` / `make dmg-all` | 生成本机架构安装包，或分别生成 Apple 芯片和 Intel 安装包 |

[Makefile](../../Makefile) 将应用打包交给 [bundle_app.sh](../../scripts/bundle_app.sh)。日常调试调用 `xcodebuild`，与 Xcode 的 ⌘R 共用同一目录和 [Debug 签名配置](../../Resources/Debug.xcconfig)。在本机的 `Resources/Debug.local.xcconfig` 设置 `CODE_SIGN_IDENTITY` 可以跨构建使用同一张证书。该文件由 Git 忽略。

Release 和显式覆盖输出目录、版本、更新地址或公钥的预览包沿用 SwiftPM。脚本从 SwiftPM 取得可执行文件，填充 [Info.plist](../../Resources/Info.plist)，复制图标与翻译资源，再用 [SnapClip.entitlements](../../Resources/SnapClip.entitlements) 签名。应用标识为 `com.snapclip.app`，`LSUIElement` 与启动时的 `.accessory` 策略对应。登录项和依赖主包资源的功能应使用完整的 `.app` 验证。

[L10n](../../Sources/SnapClipCore/Localization/L10n.swift) 从 `Bundle.main` 读取翻译，缺失时使用源码中的默认值。新增文案时同步检查[简体中文](../../Resources/zh-Hans.lproj)和[英文](../../Resources/en.lproj)的 `Localizable.strings`，数量变化的文案还涉及 `Localizable.stringsdict`，系统权限描述在 `InfoPlist.strings`。新增语言或资源文件时，同时更新打包脚本和 Xcode 资源配置。

## 分发链路

[发布工作流](../../.github/workflows/release-dmg.yml) 在 GitHub 的 `macos-15` 构建机上指定 Xcode 16.4，启动时核对实际版本。应用的最低运行版本保持为 macOS 14.0。

[package_dmg.sh](../../scripts/package_dmg.sh) 分别为 `arm64` 和 `x86_64` 构建 Release 应用。签名后，[兼容性检查](../../scripts/check_macos_compatibility.py) 核对主应用的 `LSMinimumSystemVersion` 和对应架构的 Mach-O `minos` 均为 14.0。内嵌的 Sparkle 框架和辅助程序也必须包含目标架构，最低版本可以更低。检查通过后才用 `hdiutil` 封装 DMG。更新清单中的 `minimumSystemVersion` 必须与应用声明一致。

工作流支持推送 `v*` 标签和手动触发。标签去掉开头的 `v` 后作为版本号，非标签运行读取手动输入或模板版本。工作流先运行测试，再打包两个架构并生成 SHA-256 校验文件。只有匹配发布标签的运行才发布 GitHub Release。核对某个安装包的版本时，应读取产物中的 `CFBundleShortVersionString` 和 `CFBundleVersion`，打包时的 `APP_VERSION` 和 `APP_BUILD_NUMBER` 可以覆盖模板值。

## 更新检查

以下描述适用于包含 [UpdateManager](../../Sources/SnapClipApp/App/UpdateManager.swift) 的源码。仓库标签 `v0.4.1`（`0541815`）尚未包含这条路径。签名配置和发布验证见[应用内更新发布说明](../updates.md)。

- **运行时**　[AppCoordinator](../../Sources/SnapClipApp/App/AppCoordinator.swift) 在主应用内启动 Sparkle。裸可执行文件跳过启动，Vision 子进程也不会创建协调器。更新器可用时，[设置页](../../Sources/SnapClipApp/Features/Settings/SettingsView.swift)提供自动检查开关，[菜单栏](../../Sources/SnapClipApp/Features/MenuBar/StatusBarController.swift)提供手动检查入口。计划检查发现新版本时更新菜单提示，由用户主动打开更新界面。
- **网络边界**　Sparkle 从 GitHub Releases 请求对应架构的更新清单。若 Xcode 构建的 `SUFeedURL` 仍以 `appcast-auto.xml` 结尾，`UpdateManager` 会按当前运行的架构选择清单。默认启用定期检查，关闭自动安装。剪贴板入库、截图和 Vision 识别独立于这条网络路径。
- **构建与校验**　打包脚本嵌入 Sparkle 框架，并根据实际产物架构填充清单地址。标签发布时，工作流准备版本说明，调用 `scripts/generate_appcasts.sh` 分别生成 `appcast-arm64.xml` 与 `appcast-x86_64.xml`，校验清单和 DMG 签名。
- **发布条件**　工作流接受由一至三段数字组成的版本号。签名步骤需要与包内 `SUPublicEDKey` 匹配的 `SPARKLE_PRIVATE_KEY`。缺少密钥或签名校验失败会中止发布。应用代码签名、Sparkle 更新签名和下载文件的 SHA-256 校验分别处理。

## 自动化测试

在 macOS 上使用 Xcode 16 或更高版本。[测试目录](../../Tests/SnapClipCoreTests)按功能分组，所有子目录共用 `SnapClipCoreTests` 测试目标。运行单个套件时直接使用套件名，例如 `swift test --filter ClipboardSQLiteUndoTests`。

| 改动范围 | 优先检查 |
| --- | --- |
| 热键、上限与菜单 | [注册冲突及回滚](../../Tests/SnapClipCoreTests/App/AppSettingsHotKeyTests.swift)、[保留策略](../../Tests/SnapClipCoreTests/Clipboard/History/HistoryLimitTests.swift)、[最近记录排序](../../Tests/SnapClipCoreTests/Clipboard/History/ClipboardStoreTests.swift) |
| 历史、图片和检索 | [剪贴板回归检查](clipboard.md#修改时如何验证)，特别是跨队列顺序、删除后重启和全文搜索 |
| 截图、贴图与识别 | [截图验证表](capture.md#修改时如何验证)，覆盖选区、渲染、导出、子进程使用的位图和请求取消 |
| 本地化与资源 | [LocalizationTests](../../Tests/SnapClipCoreTests/App/LocalizationTests.swift) 显式读取源码目录中的语言包。另需检查构建后的应用是否包含这些文件 |
| 含 Sparkle 的发布构建 | `make test-updates` 使用临时密钥检查两种架构的安装包和更新清单，并验证不匹配的密钥会被拒绝。该脚本独立于 `make test` |

## 桌面验证

Core 测试不驱动完整的菜单栏应用。下表列出需要在真实桌面检查的行为，使用可丢弃的测试内容即可。

| 场景 | 观察结果 |
| --- | --- |
| 在外部编辑器呼出历史面板，用中文输入法组字后按回车 | 组字期间由输入法处理按键。提交历史项时有权限可粘贴到原应用，无权限仅复制。切到第三个应用后不向其发送粘贴 |
| 展开历史面板子菜单或菜单栏最近记录预览，分别用默认和自定义截图键截图 | 菜单、子菜单和已显示的预览保留在快照中，可以分别选中。结束后再次按快捷键仍可截图 |
| 点击菜单内的截图命令，再在不同缩放的副屏执行相同动作 | 菜单与详情预览已收起，贴图仍可见。选区像素尺寸和导出一致，取消保存可继续编辑 |
| 同时含文字和二维码的图片，分别手动识别、开启后台识别后复制另一张新图 | 手动结果按模式显示。符合条件的新图可通过文字和二维码内容检索，关闭结果面板后旧请求不会重新打开窗口 |
| 录制快捷键后取消、切换设置页或关闭设置 | 之前有效的快捷键恢复，菜单提示与实际注册结果一致 |
| 在独立测试环境删除一条记录后正常退出，再次启动 | 已结束撤销窗口的记录不再出现。仍保留的图片可以加载，历史上限和面板偏好延续 |
