<div align="center">

<img src="docs/images/logo.svg" width="88" alt="MeshNet">

# MeshNet for iOS

**在 iPhone 上加入你的 MeshNet 私有网络**

用虚拟 IP 或 `设备名.mesh` 访问家里和公司的电脑、NAS；能直连就直连，连不上自动中继，基于 WireGuard 全程加密。

[![Version](https://img.shields.io/github/v/tag/5ibug/meshnet-ios?label=%E7%89%88%E6%9C%AC&color=2859ed)](https://github.com/5ibug/meshnet-ios/tags) [![License](https://img.shields.io/github/license/5ibug/meshnet-ios?label=%E8%AE%B8%E5%8F%AF%E8%AF%81)](LICENSE) [![iOS](https://img.shields.io/badge/iOS-16%2B-555)](#安装) [![Swift](https://img.shields.io/badge/SwiftUI-Packet%20Tunnel-f05138)](#从源码编译)

[官网](https://mesh.5ibug.net) · [下载](https://mesh.5ibug.net/download/latest/ios) · [主仓库](https://github.com/5ibug/meshnet) · [问题反馈](https://github.com/5ibug/meshnet/issues)

</div>

## 截图

<table>
  <tr>
    <td width="25%"><img src="docs/images/ios-home.png" alt="已连接主页"></td>
    <td width="25%"><img src="docs/images/ios-peer.png" alt="设备详情"></td>
    <td width="25%"><img src="docs/images/ios-latency.png" alt="延迟检测"></td>
    <td width="25%"><img src="docs/images/ios-messages.png" alt="消息中心"></td>
  </tr>
  <tr>
    <td align="center">已连接：设备列表与连接方式</td>
    <td align="center">设备详情与延迟检测</td>
    <td align="center">延迟检测：本机到各设备、其他设备之间</td>
    <td align="center">消息中心</td>
  </tr>
  <tr>
    <td><img src="docs/images/ios-login.png" alt="登录"></td>
    <td><img src="docs/images/ios-popup.png" alt="强制公告"></td>
    <td><img src="docs/images/ios-home-dark.png" alt="深色模式"></td>
    <td><img src="docs/images/ios-latency-dark.png" alt="深色模式：延迟检测"></td>
  </tr>
  <tr>
    <td align="center">浏览器授权登录</td>
    <td align="center">重要公告弹窗</td>
    <td align="center">深色模式</td>
    <td align="center">深色模式：延迟检测</td>
  </tr>
</table>

截图为模拟器演示数据（Debug 启动参数 `-MeshDemo`）。

## 功能

| 特性 | 说明 |
|---|---|
| **浏览器授权登录** | 在网页上登录账号、核对授权码后批准本机，App 里不输入密码；也可以填自建的服务器地址 |
| **一键连接** | 系统 VPN（Packet Tunnel 扩展）运行 MeshNet 网络核心，获得固定的虚拟 IP |
| **能直连就直连** | 同一局域网内走局域网直连，其他情况打洞直连，连不上自动经中继；设备列表实时显示“局域网直连 / 直连 / 中继 / 空闲” |
| **MagicDNS** | 用 `nas.mesh`、`office-pc.mesh` 访问其他设备，只接管 `.mesh` 域名，不影响其他上网 |
| **子网路由** | 其他设备转发的局域网（如 `192.168.1.0/24`）自动加入路由；账号的虚拟网段在网页面板修改后自动换用新地址 |
| **延迟检测** | 设备列表左滑或长按“测延迟”；“延迟检测”页逐台检测本机到其他设备，并显示其他设备之间的连接情况 |
| **消息中心** | 首页铃铛显示未读数；重要公告弹窗显示，每台设备只弹一次 |
| **换网自动恢复** | Wi-Fi 与蜂窝网络切换时立即重新建立连接 |
| **省内存** | 扩展常驻约 10 MB（系统上限 50 MB），收到内存压力时主动释放 |
| **问题反馈** | 账号页“问题反馈”直接打开 [GitHub Issues](https://github.com/5ibug/meshnet/issues) |

## 安装

从官网下载 [MeshNet-ios.ipa](https://mesh.5ibug.net/download/latest/ios)（iOS 16 及以上）。

安装包**没有签名**，需要自行签名后安装：

- 需要**付费的 Apple 开发者账号**。苹果只允许付费账号使用 VPN 扩展（Network Extension）；免费 Apple ID 签名后能安装和登录，但无法连接。
- 描述文件要开启 **Network Extensions（Packet Tunnel）** 和 **App Groups**，签名时连同 `PlugIns/MeshNetTunnel.appex`（VPN 扩展）一起签。
- App Group 不需要和原来的一致：App 运行时从描述文件读取实际的 App Group。

详细步骤（证书、描述文件、常见签名工具的设置）见 [docs/signing.md](docs/signing.md)。

安装后：

1. 打开 MeshNet，点“用浏览器登录”，在网页上登录账号并批准本设备。
2. 打开首页的连接开关，第一次会请求添加 VPN 配置，按提示允许。
3. 连接后在设备列表查看其他设备，点进去可以复制 IP、域名或测延迟。

## 从源码编译

需要 Xcode 16 及以上（工程使用文件夹同步组，新增文件不用改工程）。

### 1. 构建网络核心

网络核心是主仓库里 iOS 和 Android 共用的 Go 包 [`mobile/`](https://github.com/5ibug/meshnet/tree/main/mobile)，用 gomobile 打包成 `Frameworks/Mesh.xcframework`（不提交到仓库）：

```sh
git clone https://github.com/5ibug/meshnet ../meshnet
git -C ../meshnet checkout $(cat MESHNET_COMMIT)
scripts/build-core.sh
```

- `MESHNET_COMMIT` 记录这个版本使用的主仓库提交；`../meshnet` 检出的不是它时脚本会提示。
- gomobile / gobind 的版本要与主仓库 `go.mod` 里的 `golang.org/x/mobile` 一致，不一致时脚本停止并给出安装命令。
- 没有 `Mesh.xcframework` 时 App 也能编译，只是连接时会报“网络核心尚未集成”。

### 2. 编译 App

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build
```

- 模拟器能运行主程序（登录、设备列表、消息中心），不能运行 VPN 扩展。
- 调试启动参数（仅 Debug）：`-MeshDemo` 演示数据，`-MeshDemoNoPopup` 不弹公告，`-MeshDemoLogin` 等待批准页，`-MeshDemoScreen messages|latency|account|<设备 IP>` 直接打开对应页面。
- 真机连接需要付费 Apple 开发者账号：在 Xcode 里给两个 target 选择 Team，或用下面的 Ad Hoc 重签名。

Bundle ID：`net.5ibug.meshnet`、`net.5ibug.meshnet.tunnel`；App Group：`group.net.5ibug.meshnet`（构建设置 `MESH_BUNDLE_PREFIX`、`MESH_APP_GROUP` 可以改）。

### Ad Hoc 真机测试（现成的描述文件 + p12）

Bundle ID 前缀和 App Group 必须与描述文件一致；只有一个 App ID 的描述文件也能同时签主程序和扩展。

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/adhoc CODE_SIGNING_ALLOWED=NO MESH_BUNDLE_PREFIX=<Bundle ID> MESH_APP_GROUP=<App Group> build
cp -R build/adhoc/Build/Products/Release-iphoneos/MeshNet.app /tmp/
scripts/sign-adhoc.sh /tmp/MeshNet.app <profile.mobileprovision> <certificate.p12> <密码文件> <App Group>
xcrun devicectl device install app --device <设备 UDID> /tmp/MeshNet.app
```

### 免费账号真机调试

免费账号（Personal Team）不支持 Network Extension 和 App Group，按正常设置签名会失败。可以去掉这两项能力装到真机上测试登录和设备列表（不能连接）：

```sh
xcodebuild -project MeshNet.xcodeproj -scheme MeshNet -destination 'id=<设备 UDID>' \
  -derivedDataPath build/dd -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=<个人团队 ID> CODE_SIGN_ENTITLEMENTS=Config/FreeTeam.entitlements build
xcrun devicectl device install app --device <设备 UDID> build/dd/Build/Products/Debug-iphoneos/MeshNet.app
```

首次安装后要在手机「设置 → 通用 → VPN 与设备管理」里信任开发者。签名 7 天后过期，需要重新安装。

### 发布未签名 IPA

版本号（`MARKETING_VERSION`）与 MeshNet 主版本一致，发版时把 `MESHNET_COMMIT` 改成主仓库对应 tag 的提交。

```sh
scripts/build-core.sh
xcodebuild archive -project MeshNet.xcodeproj -scheme MeshNet -configuration Release -destination 'generic/platform=iOS' \
  -archivePath build/release/MeshNet.xcarchive -derivedDataPath build/archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/release/ipa/Payload && cp -R build/release/MeshNet.xcarchive/Products/Applications/MeshNet.app build/release/ipa/Payload/
(cd build/release/ipa && zip -qry -X ../MeshNet-ios.ipa Payload) && rm -rf build/release/ipa
```

## 项目结构

| 目录 | 内容 |
|---|---|
| `MeshNet/` | 主程序（SwiftUI）：登录、设备列表、连接开关、消息中心、延迟检测 |
| `MeshNetTunnel/` | Packet Tunnel 扩展：运行 Go 网络核心，设置系统 VPN |
| `Shared/` | 两者共用：App Group、`state.json`、控制服务器 API、进程间命令、设备标识 |
| `Config/` | Info.plist、entitlements |
| `MESHNET_COMMIT` | 构建网络核心使用的主仓库提交 |
| `scripts/` | `build-core.sh`（构建网络核心）、`sign-adhoc.sh`（Ad Hoc 重签名） |
| `docs/` | [设计说明](docs/design.md)（可行性、内存、真机验证记录）、[签名说明](docs/signing.md) |

主程序和扩展是两个进程：登录状态保存在 App Group 的 `state.json`（与 Go 客户端格式相同）；主程序通过 `sendProviderMessage` 向扩展查询连接状态和测延迟，VPN 未连接时直接向服务器读取设备列表和消息。

## 与主仓库的关系

[meshnet](https://github.com/5ibug/meshnet) 是 MeshNet 的主仓库：服务端、桌面客户端、命令行，以及各平台共用的 Go 网络核心。本仓库只包含 iOS 工程，网络核心来自主仓库的 `mobile/` 包（gomobile 绑定，Swift 前缀 `Mesh`）。

- 版本号与主仓库一致；每个版本对应的主仓库提交记在 `MESHNET_COMMIT`。
- 网络核心或协议的问题请到主仓库[反馈](https://github.com/5ibug/meshnet/issues)；其他客户端：[meshnet-android](https://github.com/5ibug/meshnet-android)、[meshnet-fnos](https://github.com/5ibug/meshnet-fnos)。

## 许可证

[GNU General Public License v3.0](LICENSE)。

网络核心来自 [meshnet](https://github.com/5ibug/meshnet)（GPL-3.0）。依赖的第三方库（wireguard-go、golang.org/x 等）使用各自的 MIT / BSD 许可证。
