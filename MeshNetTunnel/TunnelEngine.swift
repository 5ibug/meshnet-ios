import Foundation

/// 扩展里运行的网络引擎。正式实现是 Go 核心（Mesh.xcframework，见 GoTunnelEngine）；
/// 没有集成 Go 核心时用 MissingEngine，启动即报错。
protocol TunnelEngine: AnyObject {
    func start() throws
    func stop(userInitiated: Bool)
    /// client.Status 的 JSON。
    func statusJSON() -> String
    func logout() throws
    /// 实时检测到对端的延迟，返回 PingResult 的 JSON。耗时数秒，不能在扩展的主队列上调用。
    func ping(_ peer: String, count: Int) throws -> String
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
    func ping(_ peer: String, count: Int) throws -> String { throw TunnelError.coreMissing }
    func networkChanged() {}
    func sleep() {}
    func wake() {}
    func trimMemory() {}
}

#if canImport(Mesh)
import Mesh

/// Go 核心（Mesh.xcframework，由 scripts/build-core.sh 生成）的适配层。
final class GoTunnelEngine: TunnelEngine {
    private let engine: MeshEngine
    private let bridge: HostBridge

    init(statePath: String, hostname: String, version: String, host: TunnelEngineHost) throws {
        let cfg = MeshConfig()
        cfg.statePath = statePath
        cfg.hostname = hostname
        cfg.version = version
        cfg.mtu = 1280
        cfg.lowMemory = true
        cfg.machineID = MachineID.raw() ?? "" // 主程序写入的 identifierForVendor；为空时核心用随机值
        bridge = HostBridge(host: host)
        var err: NSError?
        guard let e = MeshNewEngine(cfg, bridge, &err) else {
            throw err ?? TunnelError.engine("创建网络引擎失败")
        }
        engine = e
        host.log("Go 核心 \(MeshVersion())")
    }

    func start() throws { try engine.start() }
    func stop(userInitiated: Bool) { engine.stop(userInitiated) }
    func statusJSON() -> String { engine.status() }
    func logout() throws { try engine.logout() }
    func ping(_ peer: String, count: Int) throws -> String {
        var err: NSError?
        let r = engine.ping(peer, count: count, error: &err)
        if let err { throw err }
        return r
    }
    func networkChanged() { engine.networkChanged() }
    func sleep() { engine.sleep() }
    func wake() { engine.wake() }
    func trimMemory() { engine.trimMemory() }

    /// 实现 gomobile 生成的 MeshHost 协议，转给 PacketTunnelProvider。
    /// 弱引用宿主，避免 Go 持有的回调对象和扩展互相引用。
    private final class HostBridge: NSObject, MeshHostProtocol {
        weak var host: TunnelEngineHost?
        init(host: TunnelEngineHost) { self.host = host }

        func openTUN(_ cfgJSON: String?, ret0_: UnsafeMutablePointer<Int32>?) throws {
            guard let host else { throw TunnelError.tunNotFound }
            let cfg = try JSONDecoder().decode(TunConfig.self, from: Data((cfgJSON ?? "").utf8))
            ret0_?.pointee = try host.openTUN(cfg)
        }

        func updateRoutes(_ routesJSON: String?) throws {
            let routes = (try? JSONDecoder().decode([String].self, from: Data((routesJSON ?? "[]").utf8))) ?? []
            try host?.updateRoutes(routes)
        }

        func protectFD(_ fd: Int32) -> Bool { true }
        func onStatus(_ statusJSON: String?) { host?.engineStatusChanged(statusJSON ?? "{}") }
        func log(_ msg: String?) { host?.log(msg ?? "") }
    }
}
#endif
