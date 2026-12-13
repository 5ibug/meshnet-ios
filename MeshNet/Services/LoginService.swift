import Foundation

/// 浏览器授权登录（对应 Go internal/client/engine.go 的 browserLogin）。
struct AuthPrompt: Equatable {
    var code: String
    var url: URL
    var expires: Date
}

enum LoginService {
    /// 发起授权：生成（或沿用）设备密钥，返回授权码和网址。
    static func start(server rawServer: String, hostname: String) async throws -> (AuthPrompt, AuthStartResponse) {
        let server = ControlAPI.normalize(rawServer.isEmpty ? AppGroup.defaultServer : rawServer)
        var st = try MeshState.load()
        if st.server != server { st.server = server; st.token = "" }
        if st.privateKey == nil { st.privateKey = .generate(); st.token = "" }
        try st.save()

        let resp = try await ControlAPI(server: server).authStart(hostname: hostname, nodeKey: st.privateKey!.publicKeyBase64)
        guard let url = URL(string: resp.url) else { throw ControlError.badURL }
        let prompt = AuthPrompt(code: resp.code, url: url, expires: Date().addingTimeInterval(TimeInterval(resp.expiresIn)))
        return (prompt, resp)
    }

    /// 轮询直到用户在网页上批准（或拒绝、过期、取消），成功后写入 state.json。
    static func waitForApproval(_ start: AuthStartResponse, prompt: AuthPrompt) async throws -> MeshState {
        var st = try MeshState.load()
        guard let key = st.privateKey else { throw ControlError.unauthorized }
        let api = ControlAPI(server: st.server)
        let interval = UInt64(max(start.interval, 1)) * 1_000_000_000
        while true {
            try Task.checkCancellation()
            do {
                let r = try await api.authPoll(code: start.code, nodeKey: key.publicKeyBase64)
                st = try MeshState.load() // 期间可能有别的写入，重新读取再合并
                st.token = r.token
                if let u = r.user, !u.isEmpty { st.user = u }
                st.disconnected = false
                try st.save()
                return st
            } catch ControlError.authPending {
            } catch let e as ControlError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 网络抖动：继续等待
            }
            if Date() > prompt.expires { throw ControlError.authExpired }
            try await Task.sleep(nanoseconds: interval)
        }
    }

    /// 注销：通知服务器移除本设备并清除本机令牌（VPN 未运行时由主程序执行）。
    static func logout() async {
        guard var st = try? MeshState.load() else { return }
        if !st.token.isEmpty {
            try? await ControlAPI(server: st.server).logout(token: st.token)
        }
        st.token = ""
        st.disconnected = false
        try? st.save()
    }
}
