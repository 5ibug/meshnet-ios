import Foundation

/// 主程序和 Packet Tunnel 扩展共用的标识与文件位置。
enum AppGroup {
    /// App Group：优先用 Info.plist 的 MeshAppGroup（构建参数 MESH_APP_GROUP）；
    /// 用户自行重签名时签名工具通常只改 Bundle ID 和描述文件，不会改这个键，
    /// 所以描述文件里没有它时改用描述文件允许的 App Group（按名称排序取第一个，主程序和扩展结果一致）。
    static let identifier: String = {
        let fromInfo = info("MeshAppGroup") ?? "group.net.5ibug.meshnet"
        let allowed = embeddedProfileAppGroups()
        if allowed.isEmpty || allowed.contains(fromInfo) { return fromInfo }
        return allowed.sorted()[0]
    }()

    /// Packet Tunnel 扩展的 Bundle ID：从包里实际的扩展读取（重签名后 Bundle ID 可能被改过）。
    static let tunnelBundleID: String = {
        if Bundle.main.bundleURL.pathExtension == "appex", let id = Bundle.main.bundleIdentifier {
            return id
        }
        let plugins = Bundle.main.builtInPlugInsURL
        let items = plugins.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        for url in items where url.pathExtension == "appex" {
            guard let b = Bundle(url: url),
                  let ext = b.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  ext["NSExtensionPointIdentifier"] as? String == "com.apple.networkextension.packet-tunnel",
                  let id = b.bundleIdentifier else { continue }
            return id
        }
        return (info("MeshBundlePrefix") ?? "net.5ibug.meshnet") + ".tunnel"
    }()

    static let defaultServer = "https://mesh.5ibug.net"

    private static func info(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String, !v.isEmpty, !v.hasPrefix("$(") else { return nil }
        return v
    }

    /// 本进程包内 embedded.mobileprovision 允许的 App Group（没有描述文件时为空，如模拟器、App Store 包）。
    private static func embeddedProfileAppGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any],
              let groups = ent["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups.filter { !$0.contains("*") }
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
