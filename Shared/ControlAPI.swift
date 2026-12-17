import Foundation

enum ControlError: LocalizedError, Equatable {
    case unauthorized
    case authPending
    case authDenied(String)
    case authExpired
    case server(Int, String)
    case badURL
    /// 服务器没有这个接口（旧版本）
    case unsupported

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "登录已失效，请重新登录"
        case .authPending: return "等待批准"
        case .authDenied(let m): return m.isEmpty ? "登录请求已被拒绝" : "登录请求已被拒绝：\(m)"
        case .authExpired: return "授权码已过期，请重新登录"
        case .server(_, let m): return "服务器返回错误：\(m)"
        case .badURL: return "服务器地址无效"
        case .unsupported: return "服务器版本较旧，不支持消息中心"
        }
    }
}

/// 控制服务器 HTTP API（对应 Go internal/client/api.go）。
struct ControlAPI {
    let server: String
    var session: URLSession = ControlAPI.defaultSession

    /// 超时要大于服务端长轮询的 25 秒。
    static let defaultSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 45
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func normalize(_ server: String) -> String {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty, !s.contains("://") { s = "https://" + s }
        return s
    }

    func authStart(hostname: String, nodeKey: String) async throws -> AuthStartResponse {
        try await request("POST", "/api/auth/start", body: AuthStartRequest(hostname: hostname, os: "ios", nodeKey: nodeKey, machineID: MachineID.hashed()))
    }

    /// 查询浏览器授权结果：尚未批准时抛出 .authPending。
    func authPoll(code: String, nodeKey: String) async throws -> RegisterResponse {
        do {
            return try await request("POST", "/api/auth/poll", body: AuthPollRequest(code: code, nodeKey: nodeKey))
        } catch ControlError.server(let status, let msg) {
            switch status {
            case 202: throw ControlError.authPending
            case 403: throw ControlError.authDenied(msg == "登录请求已被拒绝" ? "" : msg)
            case 410: throw ControlError.authExpired
            default: throw ControlError.server(status, msg)
            }
        }
    }

    /// 长轮询网络地图：since 与服务器版本相同时服务器挂起至多 25 秒，无变化返回 nil。
    func fetchNetMap(token: String, since: Int64) async throws -> MeshNetMap? {
        do {
            return try await request("GET", "/api/netmap?since=\(since)", token: token)
        } catch ControlError.server(204, _) {
            return nil
        }
    }

    /// 注销本设备。
    func logout(token: String) async throws {
        do {
            let _: Empty? = try await request("DELETE", "/api/device", token: token)
        } catch ControlError.server(204, _) {}
    }

    /// 消息中心的公告列表（新的在前）。旧服务器没有这个接口时抛出 .unsupported。
    func fetchMessages(token: String) async throws -> MessagesResponse {
        do {
            return try await request("GET", "/api/messages", token: token)
        } catch ControlError.server(404, _) {
            throw ControlError.unsupported
        }
    }

    /// 把公告标记为已读。ids 不能为空：空数组在服务器上表示全部已读（包括还没弹出的强制公告）。
    func markMessagesRead(token: String, ids: [Int64]) async throws {
        guard !ids.isEmpty else { return }
        do {
            let _: Empty? = try await request("POST", "/api/messages/read", token: token, body: MessagesReadRequest(ids: ids))
        } catch ControlError.server(204, _) {}
    }

    /// 同账号设备之间的连接情况（各设备最近一次上报）。
    func fetchLinks(token: String) async throws -> LinksResponse {
        try await request("GET", "/api/links", token: token)
    }

    private struct Empty: Decodable {}

    private func request<T: Decodable>(_ method: String, _ path: String, token: String? = nil,
                                       body: (some Encodable)? = Optional<Int>.none) async throws -> T {
        guard let base = URL(string: server), let url = URL(string: path, relativeTo: base) else {
            throw ControlError.badURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token, !token.isEmpty { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, token != nil { throw ControlError.unauthorized }
        guard status == 200 else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
                ?? HTTPURLResponse.localizedString(forStatusCode: status)
            throw ControlError.server(status, msg)
        }
        return try MeshJSON.decoder.decode(T.self, from: data)
    }
}
