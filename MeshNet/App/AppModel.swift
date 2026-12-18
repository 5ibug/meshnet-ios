import Foundation
import SwiftUI
import UIKit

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

/// 延迟检测页"其他设备之间"的一行（来自 /api/links，已去掉与本机有关的条目）。
struct LinkItem: Identifiable, Hashable {
    var id: String { from + ">" + to }
    var from: String
    var to: String
    var fromName: String
    var toName: String
    var direct: Bool
    var lan: Bool
    /// 最近没有流量，延迟是上一次测得的
    var idle: Bool
    var latencyMs: Double?
    var lossPct: Double?
    /// 走中继时经过的中继名称
    var relay: String?
    /// 测量方上报的时间
    var updated: Date?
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

    // 消息中心
    /// 全部公告（新的在前）
    @Published private(set) var messages: [MeshMessage] = []
    @Published private(set) var unreadCount = 0
    /// 当前要弹窗确认的强制公告（一次一条，acknowledgePopup 后显示下一条）
    @Published private(set) var popup: MeshMessage?
    /// 读取消息出错（旧服务器为"服务器版本较旧，不支持消息中心"）
    @Published private(set) var messagesError: String?
    /// 服务器支持消息中心（旧服务器隐藏入口）
    @Published private(set) var messagesSupported = true

    // 延迟检测
    /// 本机到各设备的检测结果，键为设备虚拟 IP（出错时 PingResult.error 有说明）
    @Published private(set) var pingResults: [String: PingResult] = [:]
    /// 正在检测的设备虚拟 IP
    @Published private(set) var pinging: Set<String> = []
    /// 是否在逐台检测全部设备
    @Published private(set) var pingingAll = false
    /// 其他设备之间的连接
    @Published private(set) var links: [LinkItem] = []
    @Published private(set) var linksError: String?
    @Published private(set) var linksLoading = false

    /// 问题反馈地址
    let feedbackURL = MeshLinks.feedback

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
    private var messagesTask: Task<Void, Never>?
    private var messagesLoadedAt: Date?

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
        // 设备标识写入 App Group，扩展读同一个值交给 Go 核心
        if let id = UIDevice.current.identifierForVendor?.uuidString { MachineID.store(id) }
        await tunnel.load()
        tunnelChanged(tunnel.status)
        let st = try? MeshState.load()
        if let st, st.isLoggedIn {
            phase = .loggedIn
            selfInfo = SelfInfo(name: hostname, ip: "", dnsName: nil, user: st.user, server: st.server)
            restartPolling()
            refreshMessages()
        } else {
            phase = .needsLogin
        }
    }

    /// 前后台切换：后台时停止轮询，省电省流量。
    func setActive(_ active: Bool) {
        isActive = active
        if active {
            restartPolling()
            // 回到前台时刷新公告（最多每分钟一次）
            if messagesLoadedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { refreshMessages() }
        } else {
            pollTask?.cancel()
        }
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
                refreshMessages()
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
            messages = []
            unreadCount = 0
            popup = nil
            pingResults = [:]
            links = []
            phase = .needsLogin
        }
    }

    func dismissError() { errorMessage = nil }

    // MARK: - 消息中心

    /// 后台刷新公告列表（启动、登录、回到前台、扩展报告未读数变化时调用）。
    func refreshMessages() {
        guard !demo, phase == .loggedIn else { return }
        messagesTask?.cancel()
        messagesTask = Task { await loadMessages() }
    }

    /// 读取公告列表，并决定要弹出的强制公告。
    func loadMessages() async {
        if demo { return }
        guard let st = try? MeshState.load(), st.isLoggedIn else { return }
        do {
            apply(try await ControlAPI(server: st.server).fetchMessages(token: st.token))
            messagesError = nil
            messagesSupported = true
        } catch ControlError.unsupported {
            messagesSupported = false
            messagesError = ControlError.unsupported.localizedDescription
        } catch is CancellationError {
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            messagesError = error.localizedDescription
            handle(error)
        }
    }

    /// 打开消息中心后调用：把未读的普通消息标为已读（只传具体 ID，强制公告仍要弹窗确认）。
    func markNoticesRead() async {
        let ids = messages.filter { !$0.read && !$0.isPopup }.map(\.id)
        guard !ids.isEmpty else { return }
        if demo {
            messages = messages.map { m in var m = m; if ids.contains(m.id) { m.read = true }; return m }
            unreadCount = messages.filter { !$0.read }.count
            return
        }
        await markRead(ids)
    }

    /// 弹窗里点"知道了"：标记这条强制公告已读，再显示下一条。
    func acknowledgePopup() async {
        guard let p = popup else { return }
        popup = nil
        if demo {
            messages = messages.map { m in var m = m; if m.id == p.id { m.read = true }; return m }
            unreadCount = messages.filter { !$0.read }.count
            popup = messages.first { $0.isPopup && !$0.read }
            return
        }
        await markRead([p.id])
    }

    private func markRead(_ ids: [Int64]) async {
        guard let st = try? MeshState.load(), st.isLoggedIn else { return }
        let api = ControlAPI(server: st.server)
        do {
            try await api.markMessagesRead(token: st.token, ids: ids)
            apply(try await api.fetchMessages(token: st.token))
        } catch {
            messagesError = error.localizedDescription
            handle(error)
        }
    }

    private func apply(_ r: MessagesResponse) {
        messages = r.messages ?? []
        unreadCount = r.unread
        messagesLoadedAt = Date()
        // 一次一条：正在显示的那条确认前不换
        if popup == nil || !(messages.contains { $0.id == popup?.id && !$0.read }) {
            popup = messages.last { $0.isPopup && !$0.read } // 最早的先弹
        }
    }

    // MARK: - 延迟检测

    /// 实时检测本机到这台设备的延迟（在扩展里执行，约 2～4 秒）。
    func ping(_ peer: PeerItem) async {
        guard !peer.ip.isEmpty, !pinging.contains(peer.ip) else { return }
        pinging.insert(peer.ip)
        defer { pinging.remove(peer.ip) }
        if demo {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            pingResults[peer.ip] = Self.demoPing(peer)
            return
        }
        guard vpn == .connected else {
            pingResults[peer.ip] = Self.pingError(peer, "VPN 未连接")
            return
        }
        do {
            let data = try await tunnel.send(.ping(peer.ip))
            if let data, let r = try? MeshJSON.decoder.decode(PingResult.self, from: data) {
                pingResults[peer.ip] = r
            } else {
                let msg = data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0)["error"] } ?? "没有检测结果"
                pingResults[peer.ip] = Self.pingError(peer, msg)
            }
        } catch {
            pingResults[peer.ip] = Self.pingError(peer, error.localizedDescription)
        }
    }

    /// 逐台检测全部在线设备（不并发）。
    func pingAll() async {
        guard !pingingAll else { return }
        pingingAll = true
        defer { pingingAll = false }
        for p in peers where p.online {
            if Task.isCancelled { break }
            await ping(p)
        }
    }

    /// 读取其他设备之间的连接（去掉与本机有关的条目）。
    func loadLinks() async {
        if demo { loadDemoLinks(); return }
        guard let st = try? MeshState.load(), st.isLoggedIn else { return }
        linksLoading = true
        defer { linksLoading = false }
        do {
            let r = try await ControlAPI(server: st.server).fetchLinks(token: st.token)
            let devices = r.devices ?? []
            let selfID = tunnelStatus?.selfNode?.id ?? netmap?.selfNode.id
                ?? devices.first { !(selfInfo?.ip ?? "").isEmpty && $0.ip == selfInfo?.ip }?.id
            let names = Dictionary(devices.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            links = (r.links ?? []).filter { $0.from != selfID && $0.to != selfID }.map { l in
                LinkItem(from: l.from, to: l.to, fromName: names[l.from] ?? l.from, toName: names[l.to] ?? l.to,
                         direct: l.direct, lan: l.lan ?? false, idle: l.idle ?? false, latencyMs: l.latencyMs,
                         lossPct: l.lossPct, relay: l.relay, updated: Self.valid(l.updated))
            }.sorted { ($0.fromName, $0.toName) < ($1.fromName, $1.toName) }
            linksError = nil
        } catch ControlError.server(404, _) {
            linksError = "服务器版本较旧，不支持查看其他设备之间的连接"
        } catch {
            linksError = error.localizedDescription
            handle(error)
        }
    }

    private static func pingError(_ peer: PeerItem, _ msg: String) -> PingResult {
        PingResult(peer: peer.name, ip: peer.ip, sent: 0, recv: 0, rtts: nil, lossPct: 100,
                   path: peer.online ? "relay" : "offline", error: msg)
    }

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
                        let before = (tunnelStatus?.unread, tunnelStatus?.popups?.map(\.id))
                        tunnelStatus = s
                        rebuild()
                        // 核心每 15 分钟刷新一次公告；数量变了就重新读取列表（决定弹窗和未读数）
                        if before.0 != s.unread || before.1 != s.popups?.map(\.id) { refreshMessages() }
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
        let day: TimeInterval = 86400
        messages = [
            MeshMessage(id: 3, kind: "popup", title: "服务器维护通知",
                        body: "本周六 02:00–04:00 升级服务器，期间中继可能断开几分钟。\n已建立的直连不受影响。",
                        time: now.addingTimeInterval(-3600), read: false),
            MeshMessage(id: 2, kind: "notice", title: "0.7.0 新功能",
                        body: "新增消息中心、延迟检测和问题反馈入口。\n在设备列表左滑可以测延迟。",
                        time: now.addingTimeInterval(-day), read: false),
            MeshMessage(id: 1, kind: "notice", title: "欢迎使用 MeshNet",
                        body: "有问题可以在设置里点\u{201C}问题反馈\u{201D}。", time: now.addingTimeInterval(-day * 10), read: true),
        ]
        unreadCount = 2
        if !ProcessInfo.processInfo.arguments.contains("-MeshDemoNoPopup") { popup = messages[0] }
        for p in peers where p.online { pingResults[p.ip] = Self.demoPing(p) }
        phase = .loggedIn
    }

    private static func demoPing(_ p: PeerItem) -> PingResult {
        let lan = p.lan, relay = p.path == .relay
        let base = lan ? 3.8 : relay ? 41.0 : 13.0
        let rtts = [base + 0.4, base - 0.3, base + 1.1, base, base + 0.2]
        return PingResult(peer: p.name, ip: p.ip, sent: 5, recv: 5, rtts: rtts, minMs: rtts.min(), avgMs: base + 0.28,
                          maxMs: rtts.max(), lossPct: 0, path: relay ? "relay" : "direct",
                          addr: p.directAddress, lan: lan, relay: relay ? "上海" : nil, error: nil)
    }

    private func loadDemoLinks() {
        let now = Date()
        links = [
            LinkItem(from: "a", to: "b", fromName: "mac-mini", toName: "nas", direct: true, lan: true, idle: false,
                     latencyMs: 1.9, lossPct: 0, relay: nil, updated: now.addingTimeInterval(-40)),
            LinkItem(from: "a", to: "c", fromName: "mac-mini", toName: "office-pc", direct: false, lan: false, idle: false,
                     latencyMs: nil, lossPct: nil, relay: "上海", updated: now.addingTimeInterval(-40)),
            LinkItem(from: "c", to: "b", fromName: "office-pc", toName: "nas", direct: true, lan: false, idle: true,
                     latencyMs: 27.5, lossPct: 0, relay: nil, updated: now.addingTimeInterval(-600)),
        ]
    }
}
