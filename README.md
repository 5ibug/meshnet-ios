# MeshNet iOS

[MeshNet](https://github.com/5ibug/meshnet) 的 iOS 客户端：SwiftUI 主程序 + Packet Tunnel 扩展。

设计与可行性见 [docs/design.md](docs/design.md)。

## 目录

| 目录 | 内容 |
|---|---|
| `MeshNet/` | 主程序：登录（浏览器授权）、设备列表、连接/断开 |
| `MeshNetTunnel/` | Packet Tunnel 扩展：运行 Go 网络核心 |
| `Shared/` | 两者共用：App Group 路径、`state.json`、控制服务器 API、IPC |
| `Config/` | Info.plist、entitlements |
| `MESHNET_COMMIT` | 构建网络核心用的 Go 仓库提交（发版时改为对应 tag 的提交） |
| `scripts/build-core.sh` | 用 gomobile 把 Go 仓库的 `mobile/` 构建为 `Frameworks/Mesh.xcframework` |
| `scripts/sign-adhoc.sh` | 用描述文件 + p12 重签名，Ad Hoc 真机测试 |

## 构建

需要 Xcode 16 及以上（工程使用文件夹同步组，新增文件不用改工程）。

先构建 Go 核心。网络核心是 Go 仓库里 iOS 和 Android 共用的 `mobile/` 包：把 [meshnet](https://github.com/5ibug/meshnet) 放在 `../meshnet`，检出 `MESHNET_COMMIT` 里的提交；gomobile 和 gobind 的版本要与 Go 仓库 `go.mod` 里的 `golang.org/x/mobile` 一致（不一致时脚本会给出安装命令）。没有 `Frameworks/Mesh.xcframework` 时也能编译，只是 VPN 扩展启动会报"网络核心尚未集成"。

```sh
scripts/build-core.sh
```

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build
```

- 模拟器能运行主程序（登录、设备列表），不能运行 VPN 扩展。
- 调试启动参数（仅 Debug）：`-MeshDemo` 显示演示数据，`-MeshDemoLogin` 显示等待批准页。
- 真机连接需要付费 Apple Developer 账号（Network Extension 能力）；在 Xcode 里给两个 target 选择 Team 即可，或用下面的 Ad Hoc 重签名。

## Ad Hoc 真机测试（现成的描述文件 + p12）

Bundle ID 前缀和 App Group 必须与描述文件一致；只有一个 App ID 的描述文件也能同时签主程序和扩展。

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/adhoc CODE_SIGNING_ALLOWED=NO MESH_BUNDLE_PREFIX=<Bundle ID> MESH_APP_GROUP=<App Group> build
cp -R build/adhoc/Build/Products/Release-iphoneos/MeshNet.app /tmp/
scripts/sign-adhoc.sh /tmp/MeshNet.app <profile.mobileprovision> <certificate.p12> <密码文件> <App Group>
xcrun devicectl device install app --device <设备 UDID> /tmp/MeshNet.app
```

## 发布未签名 IPA

供用户自行签名安装（签名说明见 [docs/signing.md](docs/signing.md)）。版本号（`MARKETING_VERSION`）与 MeshNet 主版本一致。

```sh
scripts/build-core.sh
xcodebuild archive -project MeshNet.xcodeproj -scheme MeshNet -configuration Release -destination 'generic/platform=iOS' \
  -archivePath build/release/MeshNet.xcarchive -derivedDataPath build/archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/release/ipa/Payload && cp -R build/release/MeshNet.xcarchive/Products/Applications/MeshNet.app build/release/ipa/Payload/
(cd build/release/ipa && zip -qry -X ../MeshNet-ios.ipa Payload) && rm -rf build/release/ipa
```

## 免费账号真机调试

免费账号（Personal Team）不支持 Network Extension 和 App Group，按正常设置签名会失败。可以去掉这两项能力装到真机上测试登录和设备列表（VPN 不可用）：

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet -destination 'id=<设备 UDID>' \
  -derivedDataPath build/dd -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=<个人团队 ID> CODE_SIGN_ENTITLEMENTS=Config/FreeTeam.entitlements build
xcrun devicectl device install app --device <设备 UDID> build/dd/Build/Products/Debug-iphoneos/MeshNet.app
```

首次安装后要在手机「设置 → 通用 → VPN 与设备管理」里信任开发者。签名 7 天后过期，需要重新安装。

Bundle ID：`net.5ibug.meshnet`、`net.5ibug.meshnet.tunnel`；App Group：`group.net.5ibug.meshnet`。

## 许可证

[GNU General Public License v3.0](LICENSE)。

网络核心来自 [meshnet](https://github.com/5ibug/meshnet)（GPL-3.0）。依赖的第三方库（wireguard-go、golang.org/x 等）使用各自的 MIT / BSD 许可证。
