# MuseEditor 发布

MuseEditor 的应用产物为 `MuseEditor.app`，沿用原 Sparkle 更新通道：

`https://some.im/api/v1/public/app-updates/appcast.xml?app_id=qeditor&platform=macos&channel=stable`

发布约束：

1. App Bundle ID 必须为 `im.some.qeditor`。
2. `CFBundleShortVersionString` 使用语义化版本，`CFBundleVersion` 必须严格递增。
3. DMG 和 App 必须完成 Developer ID 签名、公证与装订。
4. 更新包必须使用与 `SUPublicEDKey` 匹配的 Sparkle Ed25519 私钥签名。
5. 发布元数据必须写入 `app_id=qeditor`，不得写入 `app_id=willdeep`。
6. 私钥、Token 和公证凭据只能保存在 Keychain 或本机忽略文件中，禁止提交。
