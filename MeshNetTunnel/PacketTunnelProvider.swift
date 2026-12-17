import Network
import NetworkExtension
import os

final class PacketTunnelProvider: NEPacketTunnelProvider, TunnelEngineHost {
    private let logger = Logger(subsystem: AppGroup.tunnelBundleID, category: "tunnel")
    private var engine: TunnelEngine?
    private var pathMonitor: NWPathMonitor?
    private var memoryPressure: DispatchSourceMemoryPressure?
    private var memoryTimer: DispatchSourceTimer?
    private var startCompletion: ((Error?) -> Void)?
    private let queue = DispatchQueue(label: "net.5ibug.meshnet.tunnel")

    // MARK: - 生命周期

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let groupOK = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) != nil
        log("启动隧道：App Group \(AppGroup.identifier)\(groupOK ? "" : "（不可用）")，状态文件\(FileManager.default.fileExists(atPath: AppGroup.stateURL.path) ? "存在" : "不存在")")
        guard let state = try? MeshState.load(), state.isLoggedIn else {
            log("启动失败：尚未登录（读不到登录状态）")
            completionHandler(TunnelError.notLoggedIn)
            return
        }
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        let hostname = proto?.providerConfiguration?[TunnelConfigKey.hostname] as? String ?? "iphone"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

        let engine: TunnelEngine
        do {
            engine = try makeEngine(hostname: hostname, version: version)
        } catch {
            log("启动失败：\(error.localizedDescription)")
            completionHandler(error)
            return
        }
        self.engine = engine
        queue.sync { startCompletion = completionHandler }
        queue.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finishStart(TunnelError.timeout) }
        do {
            try engine.start() // 成功建好 TUN 后由 openTUN 调 finishStart(nil)
        } catch {
            finishStart(error)
            return
        }
        startMonitors()
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        log("停止隧道，原因 \(reason.rawValue)")
        pathMonitor?.cancel()
        memoryPressure?.cancel()
        memoryTimer?.cancel()
        engine?.stop(userInitiated: reason == .userInitiated)
        writeStatus(engine?.statusJSON())
        engine = nil
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let cmd = TunnelCommand(data: messageData) else {
            completionHandler?(nil)
            return
        }
        switch cmd.cmd {
        case .status:
            completionHandler?(Self.withMemory(engine?.statusJSON() ?? "{}"))
        case .logout:
            do {
                try engine?.logout()
                completionHandler?(Data("{}".utf8))
            } catch {
                completionHandler?(Self.errorJSON(error.localizedDescription))
            }
            cancelTunnelWithError(nil)
        case .loglines:
            completionHandler?(try? Data(contentsOf: AppGroup.logURL))
        case .ping:
            // 一次检测要几秒；放到后台队列，不阻塞状态查询
            guard let engine, let peer = cmd.peer, !peer.isEmpty else {
                completionHandler?(Self.errorJSON(engine == nil ? "还没有连接" : "缺少检测对象"))
                return
            }
            let count = cmd.count ?? 0
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    completionHandler?(Data(try engine.ping(peer, count: count).utf8))
                } catch {
                    completionHandler?(Self.errorJSON(error.localizedDescription))
                }
            }
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        engine?.sleep()
        completionHandler()
    }

    override func wake() {
        engine?.wake()
    }

    // MARK: - TunnelEngineHost

    func openTUN(_ config: TunConfig) throws -> Int32 {
        let settings = try config.networkSettings()
        try applySettings(settings)
        currentTunConfig = config
        guard let fd = findTunnelFileDescriptor() else { throw TunnelError.tunNotFound }
        log("虚拟网卡已建立：\(config.ip)，网段 \(config.prefix)")
        finishStart(nil)
        return fd
    }

    func updateRoutes(_ routes: [String]) throws {
        guard let current = currentTunConfig else { return }
        var cfg = current
        cfg.routes = routes
        try applySettings(cfg.networkSettings())
        currentTunConfig = cfg
    }

    func engineStatusChanged(_ statusJSON: String) {
        writeStatus(statusJSON)
    }

    func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        TunnelLog.append(message)
    }

    // MARK: - 内部

    /// 最近一次设置的 TUN 配置（子网路由变化时在它基础上更新）。
    private var currentTunConfig: TunConfig?

    private func makeEngine(hostname: String, version: String) throws -> TunnelEngine {
        #if canImport(Mesh)
        return try GoTunnelEngine(statePath: AppGroup.stateURL.path, hostname: hostname, version: version, host: self)
        #else
        return MissingEngine()
        #endif
    }

    private func applySettings(_ settings: NEPacketTunnelNetworkSettings) throws {
        let sem = DispatchSemaphore(value: 0)
        var err: Error?
        setTunnelNetworkSettings(settings) { e in
            err = e
            sem.signal()
        }
        if sem.wait(timeout: .now() + 10) == .timedOut { throw TunnelError.timeout }
        if let err { throw err }
    }

    private func finishStart(_ error: Error?) {
        queue.async { [weak self] in
            guard let self, let done = self.startCompletion else { return }
            self.startCompletion = nil
            if let error { self.log("启动失败: \(error.localizedDescription)") }
            done(error)
        }
    }

    private func startMonitors() {
        // 核心收到 networkChanged 会立即重建连接（重置 P2P 路径、重连中继），所以只在底层网络真的变了时调用。
        // 系统几秒就会重复报告一次同样的网络，扩展自己的 utun、AWDL 等 .other 网卡变化也会触发回调，都要滤掉。
        let monitor = NWPathMonitor(prohibitedInterfaceTypes: [.other])
        var last: String?
        monitor.pathUpdateHandler = { [weak self] path in
            let sig = Self.pathSignature(path)
            defer { last = sig }
            guard let prev = last, sig != prev else { return } // 首次回调只是当前状态
            self?.log("网络变化：\(sig)")
            if path.status == .satisfied { self?.engine?.networkChanged() }
        }
        monitor.start(queue: queue)
        pathMonitor = monitor

        let mem = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        mem.setEventHandler { [weak self] in
            self?.log("内存压力，释放缓存")
            self?.engine?.trimMemory()
        }
        mem.resume()
        memoryPressure = mem
        startMemoryLog()
    }

    /// 底层网络的标识：可用的物理网卡（名称和类型）与网关。只有它变了才算网络变化。
    private static func pathSignature(_ path: Network.NWPath) -> String {
        guard path.status == .satisfied else { return "不可用" }
        let ifs = path.availableInterfaces.filter { $0.type != .other }.map { iface -> String in
            switch iface.type {
            case .wifi: return "\(iface.name)(Wi-Fi)"
            case .cellular: return "\(iface.name)(蜂窝)"
            case .wiredEthernet: return "\(iface.name)(有线)"
            default: return iface.name
            }
        }
        let gateways = path.gateways.map { "\($0)" }.sorted()
        return ifs.joined(separator: ", ") + (gateways.isEmpty ? "" : "，网关 " + gateways.joined(separator: ", "))
    }

    private static func errorJSON(_ message: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data("{}".utf8)
    }

    /// 在 client.Status JSON 里附上扩展进程的内存占用（MB），用于观察 50MB 上限。
    private static func withMemory(_ json: String) -> Data {
        guard var obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            return Data(json.utf8)
        }
        let m = MemoryUsage.current()
        obj["ios_memory_mb"] = m.footprintMB
        obj["ios_memory_available_mb"] = m.availableMB
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data(json.utf8)
    }

    private func startMemoryLog() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 60, repeating: 60)
        t.setEventHandler { [weak self] in
            let m = MemoryUsage.current()
            self?.log(String(format: "内存：已用 %.1f MB，剩余 %.1f MB", m.footprintMB, m.availableMB))
        }
        t.resume()
        memoryTimer = t
    }

    private func writeStatus(_ json: String?) {
        guard let json else { return }
        try? AppGroup.writeAtomically(Data(json.utf8), to: AppGroup.statusURL)
    }
}
