import Foundation

/// 主程序通过 sendProviderMessage 发给扩展的命令。
struct TunnelCommand: Codable {
    /// ping：实时检测到对端的延迟（只有扩展有隧道），返回 PingResult 的 JSON 或 {"error":…}
    enum Kind: String, Codable { case status, logout, loglines, ping }
    var cmd: Kind
    /// ping 的对端（建议传虚拟 IP）
    var peer: String?
    /// ping 的探测包数，0 表示默认 5 个
    var count: Int?

    var data: Data { try! JSONEncoder().encode(self) }
    init(_ cmd: Kind) { self.cmd = cmd }
    static func ping(_ peer: String, count: Int = 0) -> TunnelCommand {
        var c = TunnelCommand(.ping)
        c.peer = peer
        c.count = count
        return c
    }
    init?(data: Data) {
        guard let c = try? JSONDecoder().decode(TunnelCommand.self, from: data) else { return nil }
        self = c
    }
}

/// 系统 VPN 配置里传给扩展的参数键（NETunnelProviderProtocol.providerConfiguration）。
enum TunnelConfigKey {
    static let hostname = "hostname"
}

/// startTunnel / IPC 中扩展返回的错误。
enum TunnelError: LocalizedError {
    case notLoggedIn
    case coreMissing
    case tunNotFound
    case timeout
    case engine(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "尚未登录"
        case .coreMissing: return "MeshNet 网络核心尚未集成到此版本"
        case .tunNotFound: return "找不到虚拟网卡"
        case .timeout: return "连接超时"
        case .engine(let m): return m
        }
    }
}

/// 扩展的错误经系统转交给主程序时只保留 NSError 的 userInfo，所以把说明文字放进去。
extension TunnelError: CustomNSError {
    static var errorDomain: String { "MeshNetTunnel" }
    var errorCode: Int {
        switch self {
        case .notLoggedIn: return 1
        case .coreMissing: return 2
        case .tunNotFound: return 3
        case .timeout: return 4
        case .engine: return 5
        }
    }
    var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: errorDescription ?? ""] }
}
