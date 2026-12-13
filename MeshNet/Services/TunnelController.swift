import Foundation
import NetworkExtension

/// 系统 VPN 配置与连接（NETunnelProviderManager）。
@MainActor
final class TunnelController {
    enum Status: Equatable {
        /// 不能使用 VPN（模拟器、缺少权限等），附原因
        case unavailable(String)
        case disconnected
        case connecting
        case connected
        case disconnecting
    }

    private(set) var status: Status = .disconnected {
        didSet { if status != oldValue { onChange?(status) } }
    }
    var onChange: ((Status) -> Void)?
    /// 连接失败（扩展启动后又停止）时报告原因
    var onError: ((String) -> Void)?

    private var manager: NETunnelProviderManager?
    /// 用户点了连接、还没连上：此时断开说明启动失败，要报告原因
    private var pendingStart = false
    private var sawConnecting = false
    private var observer: NSObjectProtocol?

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    func load() async {
        guard Self.isSupported else {
            status = .unavailable("模拟器不能运行 VPN 扩展，请在真机上连接")
            return
        }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = managers.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == AppGroup.tunnelBundleID }
            observe()
            refresh()
        } catch {
            // 没有 Network Extension 能力签名（如免费开发者账号）时系统返回 permission denied
            let ns = error as NSError
            if ns.domain == NEVPNErrorDomain || ns.localizedDescription.contains("permission denied") {
                status = .unavailable("此版本没有 VPN 权限（签名账号不支持 Network Extension），只能查看设备列表")
            } else {
                status = .unavailable("无法读取 VPN 配置：\(error.localizedDescription)")
            }
        }
    }

    /// 连接。首次会安装 VPN 配置（系统弹出"添加 VPN 配置"授权）。
    func connect(server: String, hostname: String) async throws {
        guard Self.isSupported else { throw TunnelError.engine("模拟器不能运行 VPN 扩展") }
        let m = manager ?? NETunnelProviderManager()
        let proto = (m.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppGroup.tunnelBundleID
        proto.serverAddress = URL(string: server)?.host ?? server
        proto.providerConfiguration = [TunnelConfigKey.hostname: hostname]
        m.protocolConfiguration = proto
        m.localizedDescription = "MeshNet"
        m.isEnabled = true
        try await m.saveToPreferences()
        try await m.loadFromPreferences() // 保存后必须重新加载，否则首次启动会失败
        manager = m
        observe()
        pendingStart = true
        sawConnecting = false
        try m.connection.startVPNTunnel()
        refresh()
    }

    func disconnect() {
        manager?.connection.stopVPNTunnel()
    }

    /// 向扩展发送命令并等待回复。
    func send(_ cmd: TunnelCommand) async throws -> Data? {
        guard let session = manager?.connection as? NETunnelProviderSession, status == .connected else { return nil }
        return try await withCheckedThrowingContinuation { cont in
            do {
                try session.sendProviderMessage(cmd.data) { cont.resume(returning: $0) }
            } catch {
                cont.resume(throwing: error)
            }
        }
    }

    func fetchStatus() async -> TunnelStatus? {
        guard let data = try? await send(TunnelCommand(.status)) else { return nil }
        return try? MeshJSON.decoder.decode(TunnelStatus.self, from: data)
    }

    private func observe() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        guard let c = manager?.connection else {
            status = .disconnected
            return
        }
        switch c.status {
        case .connected: status = .connected
        case .connecting, .reasserting: status = .connecting
        case .disconnecting: status = .disconnecting
        case .invalid, .disconnected: status = .disconnected
        @unknown default: status = .disconnected
        }
        if status == .connected { pendingStart = false }
        if pendingStart, status == .connecting { sawConnecting = true }
        if pendingStart, sawConnecting, c.status == .disconnected {
            pendingStart = false
            reportLastError(c)
        }
    }

    /// 连接中途断开：向系统要扩展最后报告的错误（startTunnel 的 completionHandler(错误)）。
    private func reportLastError(_ c: NEVPNConnection) {
        c.fetchLastDisconnectError { [weak self] error in
            guard let error else {
                Task { @MainActor in self?.onError?("VPN 扩展启动后立即停止，没有报告原因（可在账号页查看扩展日志）") }
                return
            }
            let ns = error as NSError
            let underlying = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription
            let msg = underlying ?? ns.localizedDescription
            Task { @MainActor in self?.onError?(msg) }
        }
    }
}
