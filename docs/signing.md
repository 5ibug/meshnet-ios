# MeshNet iOS：自行签名安装说明

发布的 `MeshNet-ios.ipa` 是**未签名**包（Release、arm64、最低 iOS 16），需要用户用自己的证书和描述文件签名后安装。

## 包结构

```
Payload/MeshNet.app                          主程序
Payload/MeshNet.app/PlugIns/MeshNetTunnel.appex   VPN 扩展（Packet Tunnel，内含 Go 网络核心）
```

两个 bundle 都要签名，**先签扩展，再签主程序**。网络核心是静态链接在扩展里的，没有单独的 framework。

## 账号要求

- 需要**付费**的 Apple Developer Program 账号（个人或公司均可）。免费 Apple ID（Personal Team）不支持 Network Extension：能装上、能登录和查看设备列表，但无法连接 VPN。
- 描述文件需要包含 **Network Extensions（Packet Tunnel）** 和 **App Groups** 两项能力，并包含要安装的设备（开发 / Ad Hoc 描述文件）。

## Bundle ID

| bundle | 包内默认值 | 要求 |
|---|---|---|
| 主程序 | `net.5ibug.meshnet` | 可以改成自己的 App ID |
| VPN 扩展 | `net.5ibug.meshnet.tunnel` | 必须以主程序 Bundle ID 加 `.` 开头，例如 `<主程序 ID>.tunnel` |

主程序会从包里实际的扩展读取扩展的 Bundle ID，改名不影响使用。

## Entitlements

主程序和扩展需要的 entitlements 相同（`<TEAMID>`、`<BUNDLE_ID>`、`<APP_GROUP>` 换成自己的）：

```xml
<key>application-identifier</key>
<string><TEAMID>.<BUNDLE_ID></string>
<key>com.apple.developer.team-identifier</key>
<string><TEAMID></string>
<key>com.apple.developer.networking.networkextension</key>
<array>
	<string>packet-tunnel-provider</string>
</array>
<key>com.apple.security.application-groups</key>
<array>
	<string><APP_GROUP></string>
</array>
<key>keychain-access-groups</key>
<array>
	<string><TEAMID>.*</string>
</array>
<key>get-task-allow</key>
<false/>
```

- `networkextension` 只需要 `packet-tunnel-provider` 一项。
- **主程序和扩展必须使用同一个 App Group**：登录状态（`state.json`）放在 App Group 里，扩展从那里读取。包内默认的 App Group 是 `group.net.5ibug.meshnet`。改用自己的 App Group 时有两种做法：
  1. 不改包内容：应用启动时如果描述文件里没有默认的 App Group，会自动改用描述文件允许的 App Group（有多个时按名称排序取第一个）。所以**描述文件最好只包含一个 App Group**，主程序和扩展的描述文件里也要是同一个。
  2. 或者把两个 `Info.plist` 里的 `MeshAppGroup` 改成自己的 App Group。
- 用开发描述文件签名时 `get-task-allow` 为 `true`。

## 用 codesign 手动签名（示例）

```sh
unzip MeshNet-ios.ipa -d out
APP=out/Payload/MeshNet.app
# 1. 如需改 Bundle ID
plutil -replace CFBundleIdentifier -string <BUNDLE_ID> "$APP/Info.plist"
plutil -replace CFBundleIdentifier -string <BUNDLE_ID>.tunnel "$APP/PlugIns/MeshNetTunnel.appex/Info.plist"
# 2. 放入描述文件（扩展、主程序各一份；如果一份描述文件同时覆盖两者，可以用同一份）
cp tunnel.mobileprovision "$APP/PlugIns/MeshNetTunnel.appex/embedded.mobileprovision"
cp app.mobileprovision "$APP/embedded.mobileprovision"
# 3. 先签扩展，再签主程序
codesign -f -s "<证书名称或 SHA-1>" --entitlements tunnel.entitlements --generate-entitlement-der "$APP/PlugIns/MeshNetTunnel.appex"
codesign -f -s "<证书名称或 SHA-1>" --entitlements app.entitlements --generate-entitlement-der "$APP"
# 4. 重新打包
(cd out && zip -qry ../MeshNet-signed.ipa Payload)
```

用第三方签名工具时请确认：工具会一起签 `PlugIns` 里的扩展（不能删掉扩展），并把描述文件里的 Network Extension 和 App Group 能力写进两个 bundle 的签名。

已验证：只包含一个 App ID 的 Ad Hoc 描述文件，可以同时用于主程序和扩展（扩展 Bundle ID 设为 `<该 App ID>.tunnel`），系统接受安装，VPN 正常连接。

已验证（0.6.5，iPhone 18 Pro）：拿发布的未签名 IPA，只改两个 Bundle ID、不改 `MeshAppGroup`，用一份包含 5 个 App Group 的 Ad Hoc 描述文件签名后安装：主程序和扩展都自动用了描述文件里的 App Group，登录状态保留，VPN 连接正常，同一局域网内的 Mac 显示"局域网直连"。

## 安装后

1. 打开 MeshNet，用浏览器登录并批准本设备。
2. 点"连接"，系统会提示添加 VPN 配置，需要输入锁屏密码确认。
3. 连接后，设备列表显示局域网直连 / 直连 / 中继 / 空闲。
