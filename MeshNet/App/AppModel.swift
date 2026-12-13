import Foundation
import SwiftUI

/// 设备列表里的一行。
struct PeerItem: Identifiable, Hashable {
    enum Path: Hashable {
        /// 点对点直连
        case direct
        /// 经中继转发
        case relay
        /// 对端离线
        case offline
        /// 本机 VPN 未连接，不知道路径（只知道对端在线与否）
        case unknown
    }

    var id: String { ip.isEmpty ? name : ip }
    var name: String
    var dnsName: String?
    var ip: String
    var os: String
    var online: Bool
    var path: Path
    /// 直连地址在局域网内（path 为 direct 时显示"局域网直连"）
    var lan = false
    /// 空闲：没有流量、暂停探测（path 与 lan 是空闲前的路径）
    var idle = false
    var latencyMs: Double?
    /// 直连地址（如 192.168.1.8:41700）
    var directAddress: String?
    var lastSeen: Date?
}

/// 本机信息。
struct SelfInfo: Equatable {
    var name: String
    var ip: String
    var dnsName: String?
    var user: String
    var server: String
}

/// 主程序状态机。界面只读取这里的属性、调用这里的方法。
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case needsLogin
        /// 等待用户在浏览器中批准
        case loggingIn(AuthPrompt)
        case loggedIn
    }

    enum VPNState: Equatable {
        case unavailable(String)
        case disconnected
        case connecting
        case connected
        case disconnecting
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var vpn: VPNState = .disconnected
    @Published private(set) var selfInfo: SelfInfo?
    @Published private(set) var peers: [PeerItem] = []
    /// 是否连着中继服务器（VPN 已连接时才有意义）
    @Published private(set) var relayConnected = false
    /// VPN 扩展的内存占用与剩余量（MB，已连接时才有）
    @Published private(set) var tunnelMemory: (used: Double, available: Double)?
    /// 最近一次出错信息（界面以提示条显示，dismissError 清除）
    @Published var errorMessage: String?
    /// 是否显示应用内浏览器（登录授权页）。登录成功后自动关闭。
    @Published var showAuthBrowser = false

    /// 设备名（登录时上报，之后作为 VPN 配置参数）
    @Published var hostname: String {
        didSet { UserDefaults.standard.set(hostname, forKey: "hostname") }
    }
    /// 登录用的服务器地址
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "server") }
    }

    var isBusy: Bool { vpn == .connecting || vpn == .disconnecting }

    private let tunnel = TunnelController()
    private var loginTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var netmap: MeshNetMap?
    private var tunnelStatus: TunnelStatus?
    private var isActive = true
    private let demo: Bool

    init() {
        let defaults = UserDefaults.standard
        hostname = defaults.string(forKey: "hostname") ?? "iphone"
        serverURL = defaults.string(forKey: "server") ?? AppGroup.defaultServer
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        demo = args.contains("-MeshDemo") || args.contains("-MeshDemoLogin")
        #else
        demo = false
        #endif
        tunnel.onChange = { [weak self] s in self?.tunnelChanged(s) }
        tunnel.onError = { [weak self] msg in self?.errorMessage = "连接失败：\(msg)" }
    }

    // MARK: - 界面调用的方法

    /// 启动时调用一次。
    func start() async {
        if demo { loadDemo(); return }
        await tunnel.load()
        tunnelChanged(tunnel.status)
        let st = try? MeshState.load()
        if let st, st.isLoggedIn {
            phase = .loggedIn
            selfInfo = SelfInfo(name: hostname, ip: "", dnsName: nil, user: st.user, server: st.server)
            restartPolling()
        } else {
            phase = .needsLogin
        }
    }

    /// 前后台切换：后台时停止轮询，省电省流量。
    func setActive(_ active: Bool) {
        isActive = active
        if active { restartPolling() } else { pollTask?.cancel() }
    }

    /// 发起浏览器授权登录。
    func login() {
        loginTask?.cancel()
        errorMessage = nil
        let server = serverURL, name = hostname.trimmingCharacters(in: .whitespaces)
        loginTask = Task {
            do {
                let (prompt, resp) = try await LoginService.start(server: server, hostname: name.isEmpty ? "iphone" : name)
                phase = .loggingIn(prompt)
                showAuthBrowser = true
                let st = try await LoginService.waitForApproval(resp, prompt: prompt)
                showAuthBrowser = false
                selfInfo = SelfInfo(name: name, ip: "", dnsName: nil, user: st.user, server: st.server)
                phase = .loggedIn
                restartPolling()
            } catch is CancellationError {
            } catch {
                showAuthBrowser = false
                phase = .needsLogin
                errorMessage = error.localizedDescription
            }
        }
    }

    /// 取消正在进行的登录。
    func cancelLogin() {
        loginTask?.cancel()
        loginTask = nil
        showAuthBrowser = false
        phase = .needsLogin
    }

    func connect() {
        if demo { vpn = .connected; return }
        guard let st = try? MeshState.load(), st.isLoggedIn else { phase = .needsLogin; return }
        errorMessage = nil
        Task {
            do {
                try await tunnel.connect(server: st.server, hostname: hostname)
            } catch {
                errorMessage = "连接失败：\(error.localizedDescription)"
            }
        }
    }

    func disconnect() {
        if demo { vpn = .disconnected; return }
        tunnel.disconnect()
    }

    /// 注销本设备并回到登录页。
    func logout() {
        Task {
            pollTask?.cancel()
            if vpn == .connected {
                // 运行中由扩展注销（避免两个进程同时写 state.json），再断开
                _ = try? await tunnel.send(TunnelCommand(.logout))
                tunnel.disconnect()
            }
            // 扩展没有运行或没能注销时由主程序完成（令牌已清空时只是本地保存一次）
            await LoginService.logout()
            netmap = nil
            tunnelStatus = nil
            peers = []
            selfInfo = nil
            phase = .needsLogin
        }
    }

    func dismissError() { errorMessage = nil }

    /// 下拉刷新。
    func refresh() async {
        if demo { return }
        if vpn == .connected, let s = await tunnel.fetchStatus() {
            tunnelStatus = s
        } else if let st = try? MeshState.load(), st.isLoggedIn {
            do {
                netmap = try await ControlAPI(server: st.server).fetchNetMap(token: st.token, since: 0) ?? netmap
            } catch {
                handle(error)
            }
        }
        rebuild()
    }

    // MARK: - 内部

    private func tunnelChanged(_ s: TunnelController.Status) {
        switch s {
        case .unavailable(let why): vpn = .unavailable(why)
        case .disconnected: vpn = .disconnected
        case .connecting: vpn = .connecting
        case .connected: vpn = .connected
        case .disconnecting: vpn = .disconnecting
        }
        if s != .connected { tunnelStatus = nil }
        restartPolling()
    }

    /// VPN 已连接：每 2 秒向扩展要状态（含直连/中继）；未连接：自己长轮询网络地图。
    private func restartPolling() {
        pollTask?.cancel()
        guard isActive, phase == .loggedIn, !demo else { return }
        if vpn == .connected {
            pollTask = Task { [tunnel] in
                while !Task.isCancelled {
                    if let s = await tunnel.fetchStatus() {
                        tunnelStatus = s
                        rebuild()
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        } else {
            pollTask = Task {
                var since: Int64 = 0
                while !Task.isCancelled {
                    guard let st = try? MeshState.load(), st.isLoggedIn else { phase = .needsLogin; return }
                    do {
                        if let nm = try await ControlAPI(server: st.server).fetchNetMap(token: st.token, since: since) {
                            netmap = nm
                            since = nm.version
                            rebuild()
                        }
                    } catch is CancellationError {
                        return
                    } catch {
                        if (error as? URLError)?.code == .cancelled { return }
                        handle(error)
                        try? await Task.sleep(nanoseconds: 10_000_000_000)
                    }
                }
            }
        }
    }

    private func handle(_ error: Error) {
        if case ControlError.unauthorized = error {
            if var st = try? MeshState.load() {
                st.token = ""
                try? st.save()
            }
            pollTask?.cancel()
            peers = []
            phase = .needsLogin
            errorMessage = ControlError.unauthorized.localizedDescription
        }
    }

    /// 由网络地图或扩展状态生成界面数据。扩展状态（已连接时）优先，它带有直连/中继信息。
    private func rebuild() {
        let st = try? MeshState.load()
        if let s = tunnelStatus, let me = s.selfNode {
            selfInfo = SelfInfo(name: me.name, ip: me.ip, dnsName: s.dnsName, user: s.user ?? st?.user ?? "", server: s.server ?? st?.server ?? "")
            relayConnected = s.relayConnected ?? false
            tunnelMemory = s.memoryMB.map { ($0, s.memoryAvailableMB ?? 0) }
            peers = (s.peers ?? []).map { p in
                PeerItem(name: p.name, dnsName: p.dnsName, ip: p.ip, os: p.os ?? "", online: p.online,
                         path: p.path == "direct" ? .direct : p.path == "relay" ? .relay : .offline,
                         lan: p.lan ?? false, idle: p.idle ?? false, latencyMs: p.latencyMs, directAddress: p.addr, lastSeen: Self.valid(p.lastSeen))
            }.sorted(by: Self.order)
        } else if let nm = netmap {
            let me = nm.selfNode
            selfInfo = SelfInfo(name: me.name, ip: me.ip, dnsName: Self.fqdn(me.name), user: st?.user ?? "", server: st?.server ?? "")
            relayConnected = false
            tunnelMemory = nil
            peers = (nm.peers ?? []).map { n in
                PeerItem(name: n.name, dnsName: Self.fqdn(n.name), ip: n.ip, os: n.os, online: n.online,
                         path: n.online ? .unknown : .offline, latencyMs: nil, directAddress: nil, lastSeen: Self.valid(n.lastSeen))
            }.sorted(by: Self.order)
        }
    }

    /// Go 的零值时间（0001-01-01）表示没有记录。
    private static func valid(_ d: Date?) -> Date? {
        guard let d, d.timeIntervalSince1970 > 0 else { return nil }
        return d
    }

    /// 在线的排前面，同组按名称排序。
    private static func order(_ a: PeerItem, _ b: PeerItem) -> Bool {
        if a.online != b.online { return a.online }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    /// 与 Go protocol.FQDN 一致的 MagicDNS 域名（只处理 ASCII 名称；中文名由扩展状态给出 punycode）。
    private static func fqdn(_ name: String) -> String? {
        let n = name.lowercased()
        guard !n.isEmpty, n.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return n + ".mesh"
    }

    // MARK: - 演示数据（仅 DEBUG，启动参数 -MeshDemo）

    private func loadDemo() {
        if ProcessInfo.processInfo.arguments.contains("-MeshDemoLogin") {
            // 等待浏览器批准的界面（不打开浏览器）
            phase = .loggingIn(AuthPrompt(code: "QX7M-K2PD", url: URL(string: AppGroup.defaultServer + "/user/authorize?code=QX7M-K2PD")!,
                                          expires: Date().addingTimeInterval(600)))
            return
        }
        hostname = "iphone"
        selfInfo = SelfInfo(name: "iphone", ip: "10.88.0.12", dnsName: "iphone.mesh", user: "alice", server: AppGroup.defaultServer)
        relayConnected = true
        vpn = .connected
        let now = Date()
        peers = [
            PeerItem(name: "mac-mini", dnsName: "mac-mini.mesh", ip: "10.88.0.2", os: "darwin", online: true, path: .direct, lan: true, latencyMs: 4.2, directAddress: "192.168.1.20:41700", lastSeen: now),
            PeerItem(name: "nas", dnsName: "nas.mesh", ip: "10.88.0.5", os: "linux", online: true, path: .relay, latencyMs: 38.5, directAddress: nil, lastSeen: now),
            PeerItem(name: "office-pc", dnsName: "office-pc.mesh", ip: "10.88.0.7", os: "windows", online: true, path: .direct, latencyMs: 12.9, directAddress: "203.0.113.8:41700", lastSeen: now),
            PeerItem(name: "old-laptop", dnsName: "old-laptop.mesh", ip: "10.88.0.9", os: "linux", online: false, path: .offline, latencyMs: nil, directAddress: nil, lastSeen: now.addingTimeInterval(-86400 * 3)),
        ]
        phase = .loggedIn
    }
}
