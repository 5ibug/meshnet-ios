import Foundation

/// 扩展日志：追加写入 App Group 的 tunnel.log，超过 256KB 时保留后一半。主程序在账号页显示。
enum TunnelLog {
    private static let queue = DispatchQueue(label: "meshnet.tunnel.log")
    private static let maxSize = 256 << 10

    static func append(_ message: String) {
        let line = "\(timestamp()) \(message)\n"
        queue.async {
            let url = AppGroup.logURL
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                let size = h.offsetInFile
                try? h.close()
                if size > maxSize, let d = try? Data(contentsOf: url) {
                    try? AppGroup.writeAtomically(d.suffix(maxSize / 2), to: url)
                }
            } else {
                try? AppGroup.writeAtomically(Data(line.utf8), to: url)
            }
        }
    }

    /// 最近的日志（最多 maxBytes 字节）。
    static func read(maxBytes: Int = 64 << 10) -> String {
        guard let d = try? Data(contentsOf: AppGroup.logURL) else { return "" }
        return String(decoding: d.suffix(maxBytes), as: UTF8.self)
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
}
