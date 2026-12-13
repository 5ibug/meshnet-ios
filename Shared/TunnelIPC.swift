import Foundation

/// 主程序通过 sendProviderMessage 发给扩展的命令。
struct TunnelCommand: Codable {
    enum Kind: String, Codable { case status, logout, loglines }
    var cmd: Kind

    var data: Data { try! JSONEncoder().encode(self) }
    init(_ cmd: Kind) { self.cmd = cmd }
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
