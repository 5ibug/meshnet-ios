import Foundation

/// 主程序和 Packet Tunnel 扩展共用的标识与文件位置。
enum AppGroup {
    /// App Group 与 Bundle ID 前缀来自 Info.plist（构建参数 MESH_APP_GROUP / MESH_BUNDLE_PREFIX），
    /// 用别的开发者账号签名时只需改构建参数。
    static let identifier = info("MeshAppGroup") ?? "group.net.5ibug.meshnet"
    static let bundlePrefix = info("MeshBundlePrefix") ?? "net.5ibug.meshnet"
    static let tunnelBundleID = bundlePrefix + ".tunnel"
    static let defaultServer = "https://mesh.5ibug.net"

    private static func info(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String, !v.isEmpty, !v.hasPrefix("$(") else { return nil }
        return v
    }

    /// App Group 共享目录。没有签名（如部分模拟器构建）时退回本进程的 Application Support，
    /// 这时主程序和扩展看不到同一份文件，但主程序本身仍可运行。
    static var container: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeshNet", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 与 Go 客户端格式相同的登录状态（私钥、令牌）。
    static var stateURL: URL { container.appendingPathComponent("state.json") }
    /// 扩展最近一次写出的运行状态（client.Status JSON）。
    static var statusURL: URL { container.appendingPathComponent("status.json") }
    /// 扩展日志。
    static var logURL: URL { container.appendingPathComponent("tunnel.log") }

    /// 原子写入：先写临时文件再改名，与 Go 的 State.Save 一致；开机解锁后扩展可读。
    static func writeAtomically(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
