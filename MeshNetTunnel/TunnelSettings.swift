import Foundation
import NetworkExtension

/// Go 核心请求建立虚拟网卡时传来的配置（见 docs/design.md 7.1 的 OpenTUN）。
struct TunConfig: Decodable {
    var ip: String
    var prefix: String
    var mtu: Int
    var dns: String?
    var dnsSuffix: String?
    var routes: [String]?

    enum CodingKeys: String, CodingKey {
        case ip, prefix, mtu, dns, routes
        case dnsSuffix = "dns_suffix"
    }

    /// 生成系统 VPN 设置：只接管虚拟网段与对端子网路由；DNS 只接管 *.mesh。
    func networkSettings() throws -> NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: [ip], subnetMasks: ["255.255.255.255"])
        v4.includedRoutes = try ([prefix] + (routes ?? [])).map { cidr in
            let (addr, mask) = try Self.parseCIDR(cidr)
            return NEIPv4Route(destinationAddress: addr, subnetMask: mask)
        }
        s.ipv4Settings = v4
        s.mtu = NSNumber(value: mtu > 0 ? mtu : 1280)
        if let dns, !dns.isEmpty {
            let d = NEDNSSettings(servers: [dns])
            d.matchDomains = [dnsSuffix ?? "mesh"]
            d.matchDomainsNoSearch = true
            s.dnsSettings = d
        }
        return s
    }

    /// "10.88.0.0/16" → ("10.88.0.0", "255.255.0.0")。只支持 IPv4（服务端只分配 IPv4）。
    static func parseCIDR(_ cidr: String) throws -> (String, String) {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, let bits = Int(parts[1]), (0...32).contains(bits) else {
            throw TunnelError.engine("网段格式错误: \(cidr)")
        }
        let m: UInt32 = bits == 0 ? 0 : ~UInt32(0) << (32 - UInt32(bits))
        let mask = [24, 16, 8, 0].map { String((m >> UInt32($0)) & 0xff) }.joined(separator: ".")
        return (String(parts[0]), mask)
    }
}

/// 找到系统为本扩展打开的 utun 控制套接字（setTunnelNetworkSettings 完成之后才存在）。
/// 与 WireGuard 官方 iOS 应用相同的做法：对每个 fd 询问接口名，是 utunN 的就是它。
func findTunnelFileDescriptor() -> Int32? {
    let sysprotoControl: Int32 = 2 // SYSPROTO_CONTROL
    let utunOptIfname: Int32 = 2   // UTUN_OPT_IFNAME
    var buf = [CChar](repeating: 0, count: Int(IFNAMSIZ))
    for fd: Int32 in 0...1024 {
        var len = socklen_t(buf.count)
        if getsockopt(fd, sysprotoControl, utunOptIfname, &buf, &len) == 0,
           String(cString: buf).hasPrefix("utun") {
            return fd
        }
    }
    return nil
}
