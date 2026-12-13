import Foundation

/// 扩展里运行的网络引擎。正式实现是 Go 核心（Mesh.xcframework，见 GoTunnelEngine）；
/// 没有集成 Go 核心时用 MissingEngine，启动即报错。
protocol TunnelEngine: AnyObject {
    func start() throws
    func stop(userInitiated: Bool)
    /// client.Status 的 JSON。
    func statusJSON() -> String
    func logout() throws
    func networkChanged()
    func sleep()
    func wake()
    func trimMemory()
}

/// 引擎回调宿主（PacketTunnelProvider）的接口，对应 Go 门面的 Host。
protocol TunnelEngineHost: AnyObject {
    /// 按配置设置系统 VPN 并返回 utun fd。在引擎的线程上调用，可以阻塞。
    func openTUN(_ config: TunConfig) throws -> Int32
    func updateRoutes(_ routes: [String]) throws
    func engineStatusChanged(_ statusJSON: String)
    func log(_ message: String)
}

final class MissingEngine: TunnelEngine {
    func start() throws { throw TunnelError.coreMissing }
    func stop(userInitiated: Bool) {}
    func statusJSON() -> String { #"{"state":"stopped","error":"MeshNet 网络核心尚未集成到此版本"}"# }
    func logout() throws { throw TunnelError.coreMissing }
    func networkChanged() {}
    func sleep() {}
    func wake() {}
    func trimMemory() {}
}

#if canImport(Mesh)
import Mesh

/// Go 核心的适配层。接口按 docs/design.md 7.1 的门面草案编写，Go 侧门面实现后按实际生成的 API 调整。
final class GoTunnelEngine: NSObject, TunnelEngine, MeshHostProtocol {
    private let engine: MeshEngine
    private weak var host: TunnelEngineHost?

    init(statePath: String, hostname: String, version: String, host: TunnelEngineHost) throws {
        self.host = host
        let cfg = MeshConfig()
        cfg.statePath = statePath
        cfg.hostname = hostname
        cfg.version = version
        cfg.lowMemory = true
        var err: NSError?
        let box = HostBox()
        guard let e = MeshNewEngine(cfg, box, &err) else { throw err ?? TunnelError.engine("创建引擎失败") }
        engine = e
        super.init()
        box.target = self
    }

    func start() throws { try engine.start() }
    func stop(userInitiated: Bool) { engine.stop(userInitiated) }
    func statusJSON() -> String { engine.status() }
    func logout() throws { try engine.logout() }
    func networkChanged() { engine.networkChanged() }
    func sleep() { engine.sleep() }
    func wake() { engine.wake() }
    func trimMemory() { engine.trimMemory() }

    // MeshHostProtocol（gomobile 生成）
    func openTUN(_ cfgJSON: String?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        guard let host, let data = cfgJSON?.data(using: .utf8) else { throw TunnelError.tunNotFound }
        ret0_?.pointee = try host.openTUN(JSONDecoder().decode(TunConfig.self, from: data))
    }
    func updateRoutes(_ routesJSON: String?) throws {
        let routes = (try? JSONDecoder().decode([String].self, from: Data((routesJSON ?? "[]").utf8))) ?? []
        try host?.updateRoutes(routes)
    }
    func protectFD(_ fd: Int32) -> Bool { true }
    func onStatus(_ statusJSON: String?) { host?.engineStatusChanged(statusJSON ?? "{}") }
    func log(_ msg: String?) { host?.log(msg ?? "") }

    /// 打破 Go 持有宿主、宿主持有 Go 的循环引用。
    private final class HostBox: NSObject, MeshHostProtocol {
        weak var target: GoTunnelEngine?
        func openTUN(_ cfgJSON: String?, ret0_: UnsafeMutablePointer<Int32>?) throws {
            guard let t = target else { throw TunnelError.tunNotFound }
            try t.openTUN(cfgJSON, ret0_: ret0_)
        }
        func updateRoutes(_ routesJSON: String?) throws { try target?.updateRoutes(routesJSON) }
        func protectFD(_ fd: Int32) -> Bool { true }
        func onStatus(_ statusJSON: String?) { target?.onStatus(statusJSON) }
        func log(_ msg: String?) { target?.log(msg) }
    }
}
#endif
