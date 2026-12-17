# MeshNet iOS 客户端：可行性与设计

> 对应 Go 仓库 `github.com/5ibug/meshnet` 0.6.4。文中 `internal/...` 路径都指 Go 仓库。
> 本仓库（`meshnet-ios`）只放 iOS 工程；Go 侧需要的改动见第 7 章，由 Go 仓库自己实现。

## 0. 结论

| 问题 | 结论 |
|---|---|
| 能不能在 iOS 上跑 MeshNet | **能**。`NEPacketTunnelProvider` 扩展里跑 Go 核心（wireguard-go + magicsock + 中继），和 WireGuard 官方 iOS 应用的结构相同。已验证：`internal/client`、`internal/magicsock`、`internal/relay` 现在不改代码就能用 `GOOS=ios GOARCH=arm64 CGO_ENABLED=1` 编译通过。 |
| 复用 Go 还是 Swift 重写 | **复用 Go**（gomobile bind 出 `Mesh.xcframework`，只链接进扩展）。打洞、选路、多倍发包、中继多区域与证书固定、MagicDNS 加起来三千多行，重写一份 Swift 的维护成本远高于加一层绑定。 |
| 50MB 内存上限 | 可以做到，但要调参：`GOMAXPROCS(2)`、`SetMemoryLimit(~28MB)`、缩小 wireguard-go 和 magicsock 的队列（见第 4 章）。目标：扩展足迹峰值 < 40MB。 |
| 登录 | 主程序里用 **Swift** 实现浏览器授权（`/api/auth/start` + `/api/auth/poll`），生成 Curve25519 密钥（CryptoKit），把 Go 能直接读的 `state.json` 写到 App Group。主程序不链接 Go。 |
| 账号 | **免费账号（Personal Team）不能使用 Network Extension 能力**（已实测：Xcode 报 "Personal development teams … do not support the Network Extensions capability"；App Group 也签不进去），所以 VPN 扩展在真机上签不了名，也跑不起来；模拟器本身也不能运行 Packet Tunnel。免费账号能做的是：界面、登录、设备列表（主程序直接读控制服务器）。要在真机上真正连通，需要付费的 Apple Developer Program（个人 99 美元/年即可调试和 Ad Hoc 分发；上架 App Store 的 VPN 类应用要求组织账号）。 |

## 1. 进程与职责

```
┌──────────── 主程序 MeshNet（SwiftUI）────────────┐        ┌──── 扩展 MeshNetTunnel（Packet Tunnel，≈50MB）────┐
│ 登录：Swift 调 /api/auth/start、/api/auth/poll   │        │ PacketTunnelProvider                              │
│ 设备列表：Swift 长轮询 /api/netmap（未连接时）   │  IPC   │   └ Mesh.xcframework（gomobile）                   │
│ 连接/断开：NETunnelProviderManager               │◀──────▶│       Backend.Run：wireguard-go、magicsock、relay  │
│ 直连/中继、延迟：向扩展要 status（已连接时）     │        │   setTunnelNetworkSettings / utun fd              │
└────────────────────────┬─────────────────────────┘        └────────────────────────┬──────────────────────────┘
                         └──────── App Group：state.json（登录状态）、status.json（最近状态）────────┘
```

- **主程序不链接 Go**：登录、设备列表都是简单的 HTTPS + JSON，Swift 直接写比再带一份 Go 运行时（≈15MB）划算，模拟器里也能完整跑。
- **扩展只做数据面**：读 `state.json` 拿私钥和令牌，跑 Go 引擎；状态通过 `handleAppMessage` 回给主程序。
- 两个进程都要写 `state.json`（主程序写登录结果，扩展在令牌失效时清令牌）。约定：主程序只在 VPN 未运行时写；VPN 运行时的注销等操作通过 IPC 交给扩展做。写入统一用"临时文件 + rename"，和 Go 的 `State.Save` 一致。

### 1.1 `state.json` 格式（与 Go `internal/client/state.go` 一致）

```json
{
  "server": "https://mesh.5ibug.net",
  "user": "alice",
  "private_key": "<base64 32 字节，已 clamp>",
  "token": "<设备令牌>",
  "disconnected": false
}
```

Swift 侧用 `Codable` 读写，未知字段原样保留（Go 侧以后加字段不会被主程序抹掉）。私钥生成：32 字节随机数，`k[0] &= 248; k[31] = (k[31] & 127) | 64`，公钥用 `Curve25519.KeyAgreement.PrivateKey(rawRepresentation:).publicKey`，与 Go `key.Private.Public()` 结果相同。

文件放在 `containerURL(forSecurityApplicationGroupIdentifier: "group.net.5ibug.meshnet")` 下，文件保护等级 `completeUntilFirstUserAuthentication`（否则开机后未解锁前扩展读不到，按需连接会失败）。

> 安全加固（后续）：私钥和令牌移到共享钥匙串（`kSecAttrAccessGroup`），`state.json` 只留非敏感字段。

## 2. 在 Packet Tunnel 扩展里跑 MeshNet

### 2.1 启动顺序

1. `startTunnel(options:completionHandler:)`：读 `state.json`，没有令牌就 `completionHandler(错误)`，主程序提示重新登录。
2. 创建 Go 引擎（`MeshNewEngine(config, host)`），`engine.start()`。Go 内部就是现有的 `client.Backend.Run`：`EnsureLogin`（已有令牌直接通过）→ `FetchNetMap` → 调 `MakeTUN(self, prefix, mtu)`。
3. `MakeTUN` 由 Go 门面转成 `host.openTUN(cfgJSON)` 回调到 Swift。Swift 构造 `NEPacketTunnelNetworkSettings` 并 `setTunnelNetworkSettings`：
   - `NEIPv4Settings(addresses: [self], subnetMasks: ["255.255.255.255"])`，`includedRoutes = [虚拟网段]`（另加对端的子网路由，见 2.4）；
   - `mtu = 1280`；
   - `NEDNSSettings(servers: [MagicDNSIP])`，`matchDomains = ["mesh"]`：只有 `*.mesh` 交给 MagicDNS（`10.88.255.254`），其他域名照常走系统 DNS。iOS 支持按域名分流，**不需要**像 Android 那样做 DNS 转发。
4. 设置完成后 Swift 找到扩展进程里的 utun 文件描述符（遍历 fd，`getsockopt(fd, SYSPROTO_CONTROL, UTUN_OPT_IFNAME)` 返回 `utunN` 的那个，WireGuard 官方应用的做法），作为 `openTUN` 的返回值交给 Go；Go 用 `tun.CreateTUNFromFile` 包装。数据包不经过 Swift，零拷贝。
5. Go 引擎 TUN 建好后，Swift 才调 `startTunnel` 的 `completionHandler(nil)`，系统显示"已连接"。超时（30 秒）则报错。

兜底方案：如果将来 Apple 改了 utun fd 的行为，改用公开 API `packetFlow.readPackets/writePackets`，Swift 批量搬运数据包给 Go（门面里预留 `InputPackets`/`PacketWriter`）。

### 2.2 生命周期

| 回调 | 处理 |
|---|---|
| `startTunnel` | 见 2.1 |
| `stopTunnel(with:)` | `engine.stop()`；`reason == .userInitiated` 时 Go 写 `Disconnected=true` |
| `handleAppMessage` | JSON 命令：`status`（返回 `client.Status` JSON）、`logout`、`loglines` |
| `sleep` / `wake` | `engine.sleep()` / `engine.wake()`（唤醒后等同网络变化：重新 STUN、重连中继） |
| 网络变化 | 扩展内 `NWPathMonitor` → `engine.networkChanged()`，替代桌面版 5 秒轮询网卡的 `netmonLoop`；重连期间 `reasserting = true` |
| 内存压力 | `DispatchSource.makeMemoryPressureSource` → `engine.trimMemory()`（`debug.FreeOSMemory()`） |

### 2.3 状态推送给主程序

- 主程序在前台、VPN 已连接时，每 2 秒 `sendProviderMessage({"cmd":"status"})`，扩展返回 `client.Status` JSON（`state`、`self`、`prefix`、`relay_connected`、`peers[].path = direct|relay|offline`、延迟、流量……字段与桌面 `meshnet status --json` 相同）。
- 扩展每 30 秒和每次状态变化时把最新状态写到 App Group 的 `status.json`，主程序冷启动时先显示它。
- VPN 未连接时，主程序自己用设备令牌长轮询 `/api/netmap` 显示设备列表（在线/离线），路径一栏显示"未连接"。

### 2.4 尚需真机验证的点

- 局域网直连（disco 发往 `192.168.x.x`）在扩展进程里是否受"本地网络"隐私权限限制。主程序 `Info.plist` 先加上 `NSLocalNetworkUsageDescription`。
- 对端子网路由（`Node.Routes`）变化时需要重新 `setTunnelNetworkSettings` 更新 `includedRoutes`，会造成短暂中断；第一版先在启动时带上已有的子网路由，变化时再整体刷新一次。
- 手机作为被访问端：熄屏后系统可能挂起扩展，中继长连接断开后服务端显示离线。第一版定位为"手机作为访问端"。

## 3. 复用 Go 核心：gomobile bind

- Go 的 `internal/` 只能被同一路径前缀下的包 import，所以 Go 仓库需要新增一个对外的门面包，例如 `github.com/5ibug/meshnet/mobile`，由它调用 `internal/client` 等。gomobile 只绑定这一个包。
- 产物：`gomobile bind -target=ios,iossimulator -iosversion 16 -o Mesh.xcframework`，放到本仓库 `Frameworks/Mesh.xcframework`（不提交，用 `scripts/build-core.sh` 从 Go 仓库的 `mobile/` 构建，Go 仓库提交固定在本仓库 `MESHNET_COMMIT`，见 9.1）。
- 只链接进扩展 target。扩展代码用 `#if canImport(Mesh)` 隔离：没有 framework 时扩展也能编译，启动时报"核心未集成"。
- 备选：如果 gomobile 产物有问题，可改用 `go build -buildmode=c-archive` + 手写 C 头文件（WireGuard 官方应用的做法），门面 API 不变。
- Android 可以直接复用同一个门面包（`gomobile bind -target=android`），平台差异放在 `Host` 回调里（见 7.1）。

## 4. 内存（Packet Tunnel 扩展约 50MB）

超出上限会被 jetsam 直接杀掉，表现为 VPN 自己断开。对策（由门面在 `Config.LowMemory=true` 时启用）：

```go
runtime.GOMAXPROCS(2)
debug.SetGCPercent(50)
debug.SetMemoryLimit(28 << 20)          // 给 Swift 和系统框架留约 20MB
// wireguard-go 的 iOS 队列常量是 var，需在 device.NewDevice 之前设置
device.QueueOutboundSize = 256
device.QueueInboundSize = 256
device.QueueHandshakeSize = 128
device.PreallocatedBuffersPerPool = 256
```

还需要 Go 侧小改的分配热点（7.2 列出）：`magicsock` 的 `udpRecv` 和 `relay` 客户端接收队列（各 1024 个包）、`readLoop` 每包一次分配、UDP 套接字 4MB 缓冲。子网路由的 gVisor 协议栈是按需启动的，手机不转发子网，不会占内存。

验收：真机 iperf 30 分钟（直连、中继各一次），Xcode Debug Navigator 附加到扩展进程看足迹，峰值 < 40MB；扩展每 30 秒把 `os_proc_available_memory()` 写进日志。

## 5. 登录流程

1. 主程序"登录"页：服务器地址（默认 `https://mesh.5ibug.net`，可改）、设备名（iOS 16 起 `UIDevice.current.name` 只返回 "iPhone"，所以让用户自己填，默认 "iphone"）。
2. 生成密钥（如果 `state.json` 里还没有），`POST /api/auth/start {hostname, os:"ios", node_key}`，得到 `{code, url, expires_in, interval}`。
3. 应用内 `SFSafariViewController` 打开 `url`（`/user/authorize?code=XXXX-XXXX`），用户登录网页账号后点批准。也可以把授权码/网址复制到电脑上批准。
4. 主程序每 `interval` 秒 `POST /api/auth/poll {code, node_key}`：202 继续等；200 拿到 `{token, user, self}`，写 `state.json`，关闭网页；403 被拒绝；410 过期。
5. 登录成功后显示设备列表；用户点"连接"时首次会弹系统"添加 VPN 配置"授权。
6. 注销：VPN 运行时发 IPC `logout` 给扩展；否则主程序直接 `DELETE /api/device` 并清令牌。

## 6. 工程结构

```
meshnet-ios/
├─ MeshNet.xcodeproj           手写工程（Xcode 16+ 的文件夹同步组，新增文件不用改工程）
├─ MeshNet/                    主程序（SwiftUI）
│  ├─ App/                     入口、AppModel（状态机）
│  ├─ Services/                登录、网络地图轮询、VPN 控制（NETunnelProviderManager）
│  └─ Views/                   界面（交给 Codex 实现）
├─ MeshNetTunnel/              Packet Tunnel 扩展
├─ Shared/                     两个 target 共用：App Group 路径、state.json、控制面 API、IPC 消息
├─ Config/                     Info.plist、entitlements
└─ docs/design.md
```

- Bundle ID：主程序 `net.5ibug.meshnet`，扩展 `net.5ibug.meshnet.tunnel`，App Group `group.net.5ibug.meshnet`。
- 最低系统：iOS 16。
- 能力：两个 target 都要 Network Extensions（Packet Tunnel）和 App Groups。

## 7. Go 仓库需要配合的改动

### 7.1 新增门面包 `mobile/`（`package mesh`，gomobile 绑定后 Swift 前缀为 `Mesh`）

只用 gomobile 支持的类型，复杂数据一律传 JSON 字符串。

```go
// Host 由宿主实现（iOS：PacketTunnelProvider；Android：VpnService）。在 Go 线程上调用，可以阻塞。
type Host interface {
	// OpenTUN 按 cfgJSON 配置系统 VPN 并返回 TUN 文件描述符（所有权交给 Go）。
	// cfgJSON: {"ip":"10.88.0.7","prefix":"10.88.0.0/16","mtu":1280,"dns":"10.88.255.254",
	//           "dns_suffix":"mesh","routes":["192.168.1.0/24"]}
	OpenTUN(cfgJSON string) (int32, error)
	// UpdateRoutes 在对端子网路由变化时调用（routesJSON 是网段数组），宿主重新设置 includedRoutes。
	UpdateRoutes(routesJSON string) error
	// ProtectFD 让套接字绕过 VPN（Android 调 VpnService.protect；iOS 返回 true）。
	ProtectFD(fd int32) bool
	// OnStatus 在状态变化时推送 client.Status 的 JSON（节流 ≥ 500ms）。
	OnStatus(statusJSON string)
	// Log 输出一行日志。
	Log(msg string)
}

type Config struct {
	StatePath string // App Group 里的 state.json
	Hostname  string
	Version   string
	MTU       int    // 0 表示 1280
	LowMemory bool   // iOS 扩展：启用第 4 章的运行时设置
	Verbose   bool
}

func NewEngine(cfg *Config, host Host) (*Engine, error)
func (e *Engine) Start() error            // 后台运行 Backend.Run，立即返回
func (e *Engine) Stop(userInitiated bool) // 取消并等待退出；userInitiated 时写 Disconnected
func (e *Engine) Status() string          // Backend.Status() 的 JSON
func (e *Engine) Logout() error           // Backend.Logout
func (e *Engine) NetworkChanged()         // 替代 netmonLoop：重新 STUN、重连中继、重置路径
func (e *Engine) Sleep()
func (e *Engine) Wake()
func (e *Engine) TrimMemory()             // debug.FreeOSMemory()
func Version() string
```

门面内部：`client.Options{StatePath, Hostname, Version, MTU, LocalAPI: "", MakeTUN: 调 Host.OpenTUN 后 tun.CreateTUNFromFile(os.NewFile(fd))}`，`client.NewBackend(o).Run(ctx)`；所有导出方法 `recover()`，把 panic 转成 error，避免带崩扩展。

### 7.2 `internal/` 的改动

| 位置 | 原因 | 改法 |
|---|---|---|
| `client.Options` | 手机上没有网卡轮询、端口映射 | 新增 `DisableNetMon`、`DisablePortMap`（透传到 `magicsock.Options`）、`DisableUpdateCheck`、`QueueLen`、`OnStatusChange func()` |
| `client/engine.go` `netmonLoop` | 5 秒轮询网卡耗电，iOS 有系统回调 | 把"检测到变化后"的处理抽成 `(*engine).rebind()`；新增 `Backend.NetworkChanged()` 调它；`DisableNetMon` 时不起轮询 |
| `client/backend.go` `updateLoop` | iOS 只能走 TestFlight/App Store 更新 | `DisableUpdateCheck` 时不启动 |
| `client/backend.go` | 长轮询收到 `ErrUnauthorized` 时只记错误，不清令牌 | 统一清 `State.Token`，状态变 `needs_login`（桌面也受益） |
| `client/tun_darwin.go`、`dnsconfig_darwin.go` | `darwin` 构建标签对 `GOOS=ios` 也成立，会编进去调用 `ifconfig`/`route` 的代码（`MakeTUN` 非空时不执行，但不干净） | 改为 `//go:build darwin && !ios`，`tun_other.go`/`dnsconfig_other.go` 覆盖 ios |
| `portmap/gateway_darwin.go` | iOS 沙盒不能 `exec /sbin/route` | 同上排除 ios，走 `gateway_other.go` |
| `magicsock/magicsock.go` `skipInterface` | 没覆盖 iOS 虚拟接口 | 增加前缀 `ipsec`、`awdl`、`llw`、`anpi`、`bridge`（保留 `en0`、`pdp_ip0`） |
| `magicsock.New` | `udpRecv` 容量 1024、`SetReadBuffer(4<<20)`、`readLoop` 每包 `append` 一次 | `Options.QueueLen`、`Options.SocketBuffer`；读缓冲用 `sync.Pool` |
| `relay/client.go` | `recv` 容量 1024，不可配 | `ClientOptions.QueueLen` |
| `build.sh` | 没有手机目标 | 新增 `ios` 目标：`gomobile bind -target=ios,iossimulator -iosversion 16 -o dist/mobile/Mesh.xcframework ./mobile` |
| 服务端 `internal/control/web/shared/common.js` | `OS_NAMES` 没有 ios | 加 `ios: "iOS"`（网页显示设备系统） |
| 服务端（可选）`/user/` | 只能通过链接批准 | 加"输入授权码批准"表单，方便在电脑上批准手机登录 |

Android 共用：同一个 `mobile` 包，Android 的 `Host.ProtectFD` 调 `VpnService.protect`；另外 Android 需要 `Host.Interfaces()`（Android 11+ `net.Interfaces()` 不可用）和 DNS 上游转发，这些在 iOS 上返回空即可，不影响 iOS。

## 8. 分发

- 免费账号：只能在模拟器/真机上跑主程序界面，VPN 不可用。
- 付费个人账号：真机调试、Ad Hoc（最多 100 台登记设备）、TestFlight 内部测试。
- App Store：审核指南 5.4 要求 VPN 类应用由组织账号发布；中国大陆区需要资质，基本不可行。

## 9. 真机验证记录（2026-12-14）

| 设备 / 签名 | 结果 |
|---|---|
| iPhone 14 Pro，免费 Personal Team（`Config/FreeTeam.entitlements`，无 VPN、无 App Group） | 浏览器授权登录成功，拿到虚拟 IP，设备列表（在线/离线）正常；VPN 显示"没有 VPN 权限" |
| iPhone 18 Pro，付费账号 Ad Hoc 描述文件（`scripts/sign-adhoc.sh`） | 只有一个 App ID 的描述文件也能同时签主程序和扩展，系统接受安装；添加 VPN 配置、启动扩展、扩展经 App Group 读到登录状态都正常 |
| 同上，接入 Go 核心（`go/` 门面原型） | **连通**：已连接、中继服务器已连接；到局域网内的 Mac 为 P2P 直连（32 ms），到其他设备走中继；从 Mac `ping` 手机虚拟 IP 0% 丢包 |
| 同上，内存 | 连接中、从 Mac 连续 `ping -i 0.02 -s 1200` 1500 个包（丢包 0.1%，平均 16.7 ms）后，扩展 phys_footprint **9.2 MB**，`os_proc_available_memory` 剩余 40.8 MB（即上限 50 MB）。尚未做长时间大吞吐（iperf）测试 |

| 同上，网络核心更新到 Go 仓库 420e6dd（没有流量即空闲） | 刚连上时各在线设备都显示"空闲"（不再是"中继"）；ping 后 Mac 变为"局域网直连"；停止流量约一分钟后回到"空闲" |
| 同上，网络核心更新到 Go 仓库 24500b4（空闲状态） | 停止流量约 75 秒后：Mac `meshnet status` 显示 iPhone"空闲（上次局域网直连 …）"，App 显示 Mac 为灰色"空闲 / 上次局域网直连"；再 ping 两边都恢复为"局域网直连"，0% 丢包 |
| 同上，网络核心更新到 Go 仓库 4f059b7（端点变化时保留上次直连） | ping 后 Mac 显示 iPhone"局域网直连 172.16.130.82:41700"，0% 丢包；停止流量约 20 秒后 Mac 显示"空闲（上次局域网直连 172.16.130.82:41700）"，App 显示 Mac 为"空闲 / 上次局域网直连"，后续采样仍保留（用户确认无问题，未做满数分钟观察） |
| 同上，网络核心改用 Go 仓库共用的 `mobile/`（64d5272，2026-12-17） | 连接正常，Mac 显示 iPhone 为"局域网直连"。未过滤时扩展每隔几秒报告一次"网络变化"，新核心每次都重建连接，60 秒 ping 丢 4 个；加上按物理网卡和网关过滤后，连接后日志里没有多余的重建，60 秒 ping 丢 1 个（P2P 路径在 IPv6/IPv4 间切换时）。关闭 Wi-Fi 改走蜂窝：经中继，30 个 ping 0% 丢包；重新打开 Wi-Fi：恢复"局域网直连"，20 个 ping 0% 丢包。子网路由变化未测 |
| 同上，0.7.0（meshnet v0.7.0，18ff4d2，2026-12-17） | 延迟检测：延迟检测页"全部检测"逐台检测 5 台在线设备，结果显示在各行（如 mac 12.4 ms、nas 20.1 ms，丢包 0%）。当时服务器仍是旧版本（`/api/messages`、`/api/links` 返回 404）：首页隐藏消息中心入口，"其他设备之间"显示"服务器版本较旧"。消息中心、强制公告弹窗、其他设备之间的连接、账号网段变化后换用新地址尚未在真机上验证（模拟器演示数据下检查过消息中心和弹窗界面） |
| 同上，网络核心更新到 Go 仓库 61d1554（局域网优先） | Mac 与 iPhone 同一局域网：App 显示 Mac 为"局域网直连 6 ms"；Mac `meshnet status` 显示 iPhone 为"局域网直连（IPv6 地址，12 ms）"；ping 0% 丢包 |

### 9.1 Go 门面（Go 仓库 `mobile/`）

门面包最初是本仓库 `go/` 里的原型（模块路径取 `github.com/5ibug/meshnet/mobile`，用 `replace` 只读引用 `../meshnet`），
在真机上验证后与 Android 的版本合并，搬进 Go 仓库的 `mobile/`（meshnet@64d5272），本仓库的 `go/` 已删除。
平台差异用 build tag 区分，iOS 的宿主接口在 `mobile/host_ios.go`；导出给 Swift 的接口与原型一致。
`scripts/build-core.sh` 用 gomobile 把它打成 `Frameworks/Mesh.xcframework`，扩展通过 `#if canImport(Mesh)` 自动启用。

- Go 仓库提交固定在本仓库 `MESHNET_COMMIT`，每次发版改成对应 tag 的提交；`../meshnet` 检出的不是这个提交时脚本给出提示。
- gomobile / gobind 用 Go 仓库 `go.mod` 里 `golang.org/x/mobile` 的版本，不一致时脚本停止并给出安装命令。

门面处理的 iOS 特有问题：
- `tunHolder`（`mobile/tunhold.go`）：`client.Backend` 每次断线重连都会重建并关闭网卡，而 iOS 的 utun 只能由系统建一次。
  持有者只读取一个真实 utun，每次连接给一个"视图"；视图的 `Close` 只结束旧 wireguard 设备的读取，不关闭 utun。
- 内存（`mobile/memory_ios.go`）：`GOMAXPROCS(2)`、`SetMemoryLimit(28MB)`、wireguard-go 队列 1024 → 256。
- `ListenAddr=":41700"`：指定端口时核心不做端口映射（iOS 拿不到默认网关）。
- `OnNetMap` 收集对端子网路由，变化时调 `Host.UpdateRoutes` 刷新 `includedRoutes`。
- `Engine.NetworkChanged`（扩展的 `NWPathMonitor` 在网络变化时调用）立即重建连接。原型只记日志，靠核心 5 秒一次的网卡轮询。
  iOS 每隔几秒就会重复报告同样的网络（扩展自己的 utun、AWDL 变化也会触发），所以扩展只在物理网卡（名称、类型）或网关变化时调用，
  否则核心会反复重置 P2P 路径、重连中继，表现为周期性丢包。
- `Stop` 后清掉上次的网卡配置，下次 `Start` 重新调用 `OpenTUN`。

## 10. 阶段计划

1. **第一阶段（本仓库已完成的部分）**：设计、工程骨架、主程序登录/设备列表/连接按钮，模拟器可运行；扩展里预留 Go 引擎接入点。
2. **第二阶段（需要 Go 门面 + 付费账号）**：接入 `Mesh.xcframework`，真机连通、内存测试、网络切换。
3. **第三阶段**：按需连接（On-Demand）、日志导出、钥匙串存密钥、TestFlight。
