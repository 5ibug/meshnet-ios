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
    enum CodingKeys: String, CodingKey { case hostname, os; case nodeKey = "node_key" }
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

    enum CodingKeys: String, CodingKey {
        case state, error, version, server, user, prefix, nat, peers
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
