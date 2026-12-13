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
| `scripts/build-core.sh` | 从 Go 仓库构建 `Frameworks/Mesh.xcframework` |

## 构建

需要 Xcode 16 及以上（工程使用文件夹同步组，新增文件不用改工程）。

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build
```

- 模拟器能运行主程序（登录、设备列表），不能运行 VPN 扩展。
- 调试启动参数（仅 Debug）：`-MeshDemo` 显示演示数据，`-MeshDemoLogin` 显示等待批准页。
- 真机连接需要付费 Apple Developer 账号（Network Extension 能力），以及 Go 侧的 `mobile` 门面包；在 Xcode 里给两个 target 选择 Team 即可。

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
