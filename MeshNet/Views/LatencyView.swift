import SwiftUI

enum LatencyFormat {
    static func ms(_ value: Double) -> String {
        String(format: "%.1f ms", value)
    }

    static func loss(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + "%"
    }
}

extension PingResult {
    var displayPath: PeerItem.Path {
        switch path {
        case "direct": return .direct
        case "relay": return .relay
        case "offline": return .offline
        default: return .unknown
        }
    }
}

struct PingSummary: View {
    let result: PingResult

    var body: some View {
        Group {
            if let error = result.error, !error.isEmpty {
                Text(error).foregroundStyle(.red)
            } else {
                let average = result.avgMs.map(LatencyFormat.ms) ?? "—"
                let path = result.displayPath.title(lan: result.lan == true, relay: result.relay)
                Text("平均 \(average) · 丢包 \(LatencyFormat.loss(result.lossPct)) · \(path)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
    }
}

struct PingButton: View {
    @EnvironmentObject private var model: AppModel
    let peer: PeerItem
    let title: String

    var body: some View {
        let running = model.pinging.contains(peer.ip)
        Button {
            Task { await model.ping(peer) }
        } label: {
            HStack {
                if running { ProgressView().controlSize(.small) }
                Text(title)
            }
        }
        .disabled(model.vpn != .connected || !peer.online || peer.ip.isEmpty || running)
    }
}

struct LatencyView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            localSection
            linksSection
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("延迟检测")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadLinks() }
        .refreshable { await model.loadLinks() }
    }

    private var localSection: some View {
        let online = model.peers.filter(\.online)
        return Section {
            if model.vpn != .connected {
                Text("连接 VPN 后才能检测").foregroundStyle(.secondary)
            }
            if online.isEmpty {
                Text("暂无在线设备").foregroundStyle(.secondary)
            }
            ForEach(online) { peer in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(peer.name).font(.body.weight(.medium))
                            Text(peer.ip.isEmpty ? "暂无 IP" : peer.ip)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        PingButton(peer: peer, title: "检测")
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                            .accessibilityLabel("检测\(peer.name)的延迟")
                    }
                    if let result = model.pingResults[peer.ip] {
                        PingSummary(result: result)
                    }
                }
                .padding(.vertical, 5)
            }
        } header: {
            HStack {
                Text("本机到其他设备")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    Task { await model.pingAll() }
                } label: {
                    HStack {
                        if model.pingingAll { ProgressView().controlSize(.small) }
                        Text("全部检测")
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(model.vpn != .connected || model.pingingAll || online.isEmpty)
            }
            .textCase(nil)
        }
    }

    private var linksSection: some View {
        Section {
            if let error = model.linksError, !error.isEmpty {
                Text(error).foregroundStyle(.red)
            } else if model.links.isEmpty, !model.linksLoading {
                Text("暂无其他设备之间的连接数据").foregroundStyle(.secondary)
            }
            ForEach(model.links) { link in
                DeviceLinkRow(link: link)
            }
        } header: {
            HStack {
                Text("其他设备之间")
                    .font(.headline)
                    .foregroundStyle(.primary)
                if model.linksLoading {
                    ProgressView().controlSize(.small).accessibilityLabel("正在加载")
                }
            }
        }
    }
}

private struct DeviceLinkRow: View {
    let link: LinkItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(link.fromName) → \(link.toName)")
                .font(.body.weight(.medium))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { measurements }
                VStack(alignment: .leading, spacing: 6) { measurements }
            }
            if link.idle {
                Text("空闲，延迟为上次测得")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let updated = link.updated {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("\(updated.relativeTime(at: context.date))上报")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private var measurements: some View {
        PathBadge(path: link.direct ? .direct : .relay, lan: link.lan, relay: link.relay)
        if let ms = link.latencyMs {
            Text("延迟 \(LatencyFormat.ms(ms))").font(.subheadline.monospacedDigit())
        }
        if let loss = link.lossPct {
            Text("丢包 \(LatencyFormat.loss(loss))").font(.subheadline.monospacedDigit())
        }
    }
}
