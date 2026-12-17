import SwiftUI

extension PeerItem {
    // 断开后到下一次网络地图返回前，列表里可能还保留上次隧道的路径和延迟。
    func forDisplay(connected: Bool) -> PeerItem {
        guard !connected else { return self }
        var item = self
        item.path = online ? .unknown : .offline
        item.lan = false
        item.idle = false
        item.latencyMs = nil
        item.directAddress = nil
        return item
    }
}

private extension PeerItem {
    var systemInfo: (name: String, icon: String) {
        switch os.lowercased() {
        case "darwin": return ("macOS", "laptopcomputer")
        case "windows": return ("Windows", "pc")
        case "linux": return ("Linux", "server.rack")
        case "ios": return ("iOS", "iphone")
        case "android":
            if #available(iOS 17, *) { return ("Android", "smartphone") }
            return ("Android", "candybarphone")
        default: return (os.isEmpty ? "未知" : os, "desktopcomputer")
        }
    }

    var latency: String? {
        guard !idle, let ms = latencyMs, ms.isFinite, ms >= 0 else { return nil }
        return ms < 1 ? "小于 1 ms" : String(format: "%.0f ms", ms.rounded())
    }

    func lastOnline(at now: Date) -> String {
        guard let lastSeen else { return "暂无在线记录" }
        guard now.timeIntervalSince(lastSeen) >= 60 else { return "刚刚在线" }
        return lastSeen.relativeTime(at: now) + "在线"
    }
}

extension Date {
    func relativeTime(at now: Date) -> String {
        Self.relativeFormatter.localizedString(for: self, relativeTo: now)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateTimeStyle = .numeric
        return formatter
    }()
}

extension PeerItem.Path {
    func title(lan: Bool, relay: String? = nil) -> String {
        switch self {
        case .direct: return lan ? "局域网直连" : "直连"
        case .relay:
            if let relay, !relay.isEmpty { return "中继（\(relay)）" }
            return "中继"
        case .offline: return "离线"
        case .unknown: return "在线"
        }
    }
}

struct PathBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let path: PeerItem.Path
    var lan = false
    var idle = false
    var relay: String?

    private var style: (title: String, color: Color) {
        // 空闲：直连过（"上次…"由行内小字说明）或一直没有流量，都不算中继
        if idle, path != .offline { return ("空闲", .secondary) }
        let title = path.title(lan: lan, relay: relay)
        switch path {
        case .direct: return (title, colorScheme == .dark ? .green : Color(red: 0.04, green: 0.43, blue: 0.24))
        case .relay: return (title, colorScheme == .dark ? .orange : Color(red: 0.64, green: 0.30, blue: 0.01))
        case .offline, .unknown: return (title, .secondary)
        }
    }

    var body: some View {
        Text(style.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(style.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(style.color.opacity(0.12), in: Capsule())
    }
}

struct PeerRow: View {
    @EnvironmentObject private var model: AppModel
    let peer: PeerItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            device
            if let result = model.pingResults[peer.ip] {
                PingSummary(result: result)
            }
        }
        .padding(.vertical, 5)
        .opacity(peer.online ? 1 : 0.72)
        .accessibilityElement(children: .combine)
    }

    private var device: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: peer.systemInfo.icon)
                .font(.title3)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(peer.online ? Color.accentColor : .secondary)
                .frame(width: 40, height: 40)
                .background((peer.online ? Color.accentColor : .secondary).opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 11))
                .accessibilityLabel(peer.systemInfo.name)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    identity.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 4) {
                        PathBadge(path: peer.path, lan: peer.lan, idle: peer.idle)
                        connectionNote
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 6) {
                    identity
                    PathBadge(path: peer.path, lan: peer.lan, idle: peer.idle)
                    connectionNote
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(peer.name).font(.body.weight(.medium))
                if model.pinging.contains(peer.ip) {
                    ProgressView().controlSize(.small).accessibilityLabel("正在检测")
                }
            }
            Text(peer.ip.isEmpty ? "暂无 IP" : peer.ip)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var connectionNote: some View {
        if !peer.online {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(peer.lastOnline(at: context.date)).font(.caption).foregroundStyle(.secondary)
            }
        } else if peer.idle, peer.path == .direct {
            Text(peer.lan ? "上次局域网直连" : "上次直连").font(.caption).foregroundStyle(.secondary)
        } else if let latency = peer.latency {
            Text(latency).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct PeerDetailView: View {
    @EnvironmentObject private var model: AppModel
    let id: PeerItem.ID

    var body: some View {
        List {
            // 只保留设备标识，轮询更新时详情跟随列表变化。
            if let current = model.peers.first(where: { $0.id == id }) {
                let peer = current.forDisplay(connected: model.vpn == .connected)
                Section("设备信息") {
                    InfoRow(title: "名称", value: peer.name)
                    InfoRow(title: "虚拟 IP", value: peer.ip, copyable: true)
                    InfoRow(title: "域名", value: peer.dnsName, copyable: true)
                    InfoRow(title: "系统", value: peer.systemInfo.name)
                }

                Section("连接信息") {
                    LabeledContent("路径") {
                        PathBadge(path: peer.path, lan: peer.lan, idle: peer.idle)
                    }
                    InfoRow(title: "直连地址", value: peer.directAddress)
                    InfoRow(title: "延迟", value: peer.latency)
                    if !peer.online {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            InfoRow(title: "上次在线", value: peer.lastOnline(at: context.date))
                        }
                    }
                }

                Section("延迟检测") {
                    PingButton(peer: peer, title: "测延迟")
                    if model.vpn != .connected {
                        Text("连接 VPN 后才能检测").foregroundStyle(.secondary)
                    } else if !peer.online {
                        Text("设备已离线").foregroundStyle(.secondary)
                    }
                    if let result = model.pingResults[peer.ip] {
                        PingDetails(result: result)
                    }
                }
            } else {
                Text("设备已不在列表中。").foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设备详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PingDetails: View {
    let result: PingResult

    var body: some View {
        if let error = result.error, !error.isEmpty {
            Text(error).foregroundStyle(.red)
        } else {
            InfoRow(title: "最小延迟", value: result.minMs.map(LatencyFormat.ms))
            InfoRow(title: "平均延迟", value: result.avgMs.map(LatencyFormat.ms))
            InfoRow(title: "最大延迟", value: result.maxMs.map(LatencyFormat.ms))
            InfoRow(title: "丢包", value: LatencyFormat.loss(result.lossPct))
            LabeledContent("连接方式") {
                PathBadge(path: result.displayPath, lan: result.lan == true)
            }
            if let addr = result.addr, !addr.isEmpty {
                InfoRow(title: "直连地址", value: addr)
            }
            if let relay = result.relay, !relay.isEmpty {
                InfoRow(title: "中继名称", value: relay)
            }
            if let rtts = result.rtts, !rtts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("各包往返时间")
                    ForEach(rtts.indices, id: \.self) { index in
                        let ms = rtts[index]
                        LabeledContent("第 \(index + 1) 包") {
                            Text(ms < 0 ? "超时" : LatencyFormat.ms(ms))
                                .foregroundStyle(ms < 0 ? Color.red : .primary)
                        }
                        .font(.subheadline.monospacedDigit())
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}
