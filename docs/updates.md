# SnapClip 应用内更新发布说明

SnapClip 使用 [Sparkle 2](https://sparkle-project.org/documentation/) 从 GitHub Releases 获取更新。应用和内嵌的辅助程序保留临时代码签名。Sparkle 单独验证更新清单和 DMG 的 Ed25519 签名。首次运行和更新后的隐私权限仍由 macOS 管理。

## 首次配置

在存有 SnapClip 发布密钥的 Mac 上，使用对 `realcoderandom/SnapClip` 有 Actions Secret 管理权限的 GitHub 账号执行一次：

```sh
make setup-updates
```

[配置脚本](../scripts/setup_updates.sh) 使用 GitHub CLI，尚未登录时会引导登录。它从登录钥匙串读取服务 `https://sparkle-project.org` 下账号为 `com.snapclip.app` 的专用密钥，核对 [Info.plist](../Resources/Info.plist) 的 `SUPublicEDKey` 后，通过标准输入交给 `gh` 加密并设置仓库级 Actions Secret `SPARKLE_PRIVATE_KEY`。该命令会更新同名 Secret，不会发布版本。

如果 GitHub 返回 403，请检查当前 GitHub CLI 令牌的权限。使用[细粒度令牌](https://github.com/settings/personal-access-tokens)时，建议仅选择 `realcoderandom/SnapClip`，并为该仓库授予 **Secrets → Read and write** 权限。脚本会先检查 GitHub 加密公钥是否可读，写入后再查询 Secret 元数据。

请将该密钥安全备份到独立的加密存储。不要把私钥放进仓库、日志或聊天。迁移机器时应恢复原密钥。可在 `swift package resolve` 后使用以下命令检查当前钥匙串中的公钥：

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.snapclip.app -p
```

已分发的客户端只信任内置公钥。当前配置要求签名清单、匹配的应用标识和解包前验签，关闭了清单验签长期失败后的回退。丢失密钥后，单独替换公钥无法让旧客户端信任新包，需要用户手动安装带新公钥的版本。

## 验证和发布

1. 运行 `make test` 和 `make test-updates`。后者在临时目录使用一次性密钥打包两个架构，检查版本、架构、下载地址、清单和 DMG 签名，并验证错误密钥会导致失败。它不会访问发布密钥或上传文件。
2. 按原流程推送递增的 `vX.Y.Z` 标签。[发布工作流](../.github/workflows/release-dmg.yml) 用标签生成显示版本，用 `github.run_number` 写入 `CFBundleVersion`，从上一个版本标签之后的提交标题生成应用内更新说明。Sparkle 按构建号判断新旧，迁移工作流时要保持构建号递增。
3. [生成脚本](../scripts/generate_appcasts.sh) 将说明内嵌进两个独立的更新清单。密钥缺失或校验失败会阻止发布。手动对分支运行工作流可以仅构建 DMG，无需发布密钥。
4. 发布后核对 [Apple 芯片清单](https://github.com/realcoderandom/SnapClip/releases/latest/download/appcast-arm64.xml) 和 [Intel 清单](https://github.com/realcoderandom/SnapClip/releases/latest/download/appcast-x86_64.xml) 均可下载，各自指向同一标签下对应的 DMG。请勿手动修改已签名的文件。

首次发布清单之前，生产更新地址可能返回 404。v0.4.1 和更早版本需要手动升级一次。后续可用上一个含 Sparkle 的发行版在「应用程序」目录里检查更新，验证安装、重启、历史记录及系统权限。不要从只读 DMG 内运行更新测试。
