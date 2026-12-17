import CryptoKit
import Foundation

/// 设备唯一标识（machine ID）：服务器按它记录公告已读（强制公告每台设备只弹一次）和统计机器数。
///
/// 原始值是主程序的 `identifierForVendor`（同一开发者的应用全部卸载后才会变），由主程序写入 App Group，
/// 扩展读同一个值传给 Go 核心（`Config.MachineID`）。发给服务器的是加盐 SHA-256，与 Go `client.hashMachineID` 一致。
enum MachineID {
    private static var url: URL { AppGroup.container.appendingPathComponent("machine-id") }

    /// App Group 里保存的原始值；主程序还没写过时为 nil（核心会改用随机值）。
    static func raw() -> String? {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// 主程序启动时写入（值没变时不写）。
    static func store(_ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, v != raw() else { return }
        try? AppGroup.writeAtomically(Data(v.utf8), to: url)
    }

    /// 发给服务器的形式（64 位十六进制）；没有原始值时为 nil。
    static func hashed() -> String? {
        guard let v = raw() else { return nil }
        let sum = SHA256.hash(data: Data(("meshnet-machine:" + v).utf8))
        return sum.map { String(format: "%02x", $0) }.joined()
    }
}
