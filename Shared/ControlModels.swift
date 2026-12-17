import Foundation

// 控制服务器的 JSON 结构，对应 Go internal/protocol/protocol.go。只列出 iOS 用到的字段。

struct MeshNode: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var os: String
    var nodeKey: String
    var ip: String
    var online: Bool
    var lastSeen: Date?
    var endpoints: [String]?
    var routes: [String]?
    var homeRelay: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, os, ip, online, endpoints, routes
        case nodeKey = "node_key"
        case lastSeen = "last_seen"
        case homeRelay = "home_relay"
    }
}

struct MeshRelayRegion: Codable, Hashable {
    var id: Int
    var code: String?
    var name: String?
}

struct MeshNetMap: Codable {
    var version: Int64
    var prefix: String
    var selfNode: MeshNode
    var peers: [MeshNode]?
    var relays: [MeshRelayRegion]?

    enum CodingKeys: String, CodingKey {
        case version, prefix, peers, relays
        case selfNode = "self"
    }
}

struct AuthStartRequest: Encodable {
    var hostname: String
    var os: String
    var nodeKey: String
    /// 加盐哈希后的设备标识（见 MachineID），为 nil 时不发送
    var machineID: String?
    enum CodingKeys: String, CodingKey { case hostname, os; case nodeKey = "node_key"; case machineID = "machine_id" }
}

struct AuthStartResponse: Decodable {
    var code: String
    var url: String
    var expiresIn: Int
    var interval: Int
    enum CodingKeys: String, CodingKey { case code, url; case expiresIn = "expires_in"; case interval }
}

struct AuthPollRequest: Encodable {
    var code: String
    var nodeKey: String
    enum CodingKeys: String, CodingKey { case code; case nodeKey = "node_key" }
}

struct RegisterResponse: Decodable {
    var token: String
    var user: String?
    var selfNode: MeshNode

    enum CodingKeys: String, CodingKey { case token, user; case selfNode = "self" }
}

/// 扩展运行中的状态，对应 Go internal/client/localapi.go 的 Status（子集）。
struct TunnelStatus: Codable {
    /// needs_login / logging_in / stopped / starting / running
    var state: String
    var error: String?
    var version: String?
    var server: String?
    var user: String?
    var selfNode: MeshNode?
    var prefix: String?
    var relayConnected: Bool?
    var nat: String?
    var dnsName: String?
    var magicDNS: String?
    var peers: [PeerInfo]?
    /// 扩展进程内存占用与剩余量（MB），由 iOS 扩展附加
    var memoryMB: Double?
    var memoryAvailableMB: Double?
    /// 消息中心未读数（核心连接期间每 15 分钟刷新的缓存）
    var unread: Int?
    /// 还没确认的强制公告
    var popups: [MeshMessage]?
    var feedbackURL: String?

    enum CodingKeys: String, CodingKey {
        case state, error, version, server, user, prefix, nat, peers, unread, popups
        case feedbackURL = "feedback_url"
        case memoryMB = "ios_memory_mb"
        case memoryAvailableMB = "ios_memory_available_mb"
        case selfNode = "self"
        case relayConnected = "relay_connected"
        case dnsName = "dns_name"
        case magicDNS = "magic_dns"
    }

    struct PeerInfo: Codable, Hashable {
        var name: String
        var ip: String
        var dnsName: String?
        var os: String?
        var online: Bool
        var lastSeen: Date?
        /// direct（直连）、relay（中继）、offline
        var path: String
        var addr: String?
        var latencyMs: Double?
        /// 直连地址在局域网内（direct 时显示"局域网直连"）
        var lan: Bool?
        /// 空闲：长时间没有流量、暂停探测；path 仍为 direct，addr/lan 是空闲前的路径
        var idle: Bool?
        var lossPct: Double?
        var rxBytes: UInt64?
        var txBytes: UInt64?

        enum CodingKeys: String, CodingKey {
            case name, ip, os, online, path, addr, lan, idle
            case dnsName = "dns_name"
            case lastSeen = "last_seen"
            case latencyMs = "latency_ms"
            case lossPct = "loss_pct"
            case rxBytes = "rx_bytes"
            case txBytes = "tx_bytes"
        }
    }
}

/// 消息中心的一条公告，对应 Go protocol.Message。正文是纯文本（可以换行）。
struct MeshMessage: Codable, Hashable, Identifiable {
    var id: Int64
    /// popup（强制公告，弹窗确认）或 notice（普通消息）
    var kind: String
    var title: String
    var body: String
    var time: Date?
    var read: Bool

    var isPopup: Bool { kind == "popup" }
}

struct MessagesResponse: Codable {
    var messages: [MeshMessage]?
    var unread: Int
}

struct MessagesReadRequest: Encodable {
    var ids: [Int64]
}

/// 其他设备上报的到另一台设备的连接，对应 Go protocol.LinkStatus。
struct LinkStatus: Codable, Hashable {
    var from: String
    var to: String
    var direct: Bool
    var lan: Bool?
    /// 最近没有流量，延迟是上一次测得的
    var idle: Bool?
    var latencyMs: Double?
    var lossPct: Double?
    /// 走中继时经过的中继名称
    var relay: String?
    var updated: Date?

    enum CodingKeys: String, CodingKey {
        case from, to, direct, lan, idle, relay, updated
        case latencyMs = "latency_ms"
        case lossPct = "loss_pct"
    }
}

struct LinksResponse: Codable {
    var devices: [MeshNode]?
    var links: [LinkStatus]?
}

/// 本机到对端的实时延迟检测结果，对应 Go client.PingResult。
struct PingResult: Codable, Hashable {
    var peer: String
    var ip: String?
    var sent: Int
    var recv: Int
    /// 每个探测包的往返毫秒数，-1 表示超时
    var rtts: [Double]?
    var minMs: Double?
    var avgMs: Double?
    var maxMs: Double?
    var lossPct: Double
    /// direct / relay / offline
    var path: String
    var addr: String?
    var lan: Bool?
    var relay: String?
    /// 无法检测的原因（对端离线等）
    var error: String?

    enum CodingKeys: String, CodingKey {
        case peer, ip, sent, recv, rtts, path, addr, lan, relay, error
        case minMs = "min_ms"
        case avgMs = "avg_ms"
        case maxMs = "max_ms"
        case lossPct = "loss_pct"
    }
}

/// 问题反馈地址，与 Go protocol.FeedbackURL 相同（主程序不链接 Go 核心）。
enum MeshLinks {
    static let feedback = URL(string: "https://github.com/5ibug/meshnet/issues")!
}

enum MeshJSON {
    /// Go 的 time.Time 是 RFC 3339，小数秒最多 9 位；零值 0001-01-01 视为 nil。
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let date = parseDate(s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "时间格式错误: \(s)"))
            }
            return date
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func parseDate(_ s: String) -> Date? {
        // 把小数秒截到 3 位，ISO8601DateFormatter 才能解析
        var str = s
        if let dot = str.firstIndex(of: ".") {
            var end = str.index(after: dot)
            while end < str.endIndex, str[end].isNumber { end = str.index(after: end) }
            let frac = str[str.index(after: dot)..<end].prefix(3)
            str = String(str[..<dot]) + "." + frac.padding(toLength: 3, withPad: "0", startingAt: 0) + String(str[end...])
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = str.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        guard let d = f.date(from: str) else { return nil }
        return d.timeIntervalSince1970 < 0 ? Date.distantPast : d
    }
}
