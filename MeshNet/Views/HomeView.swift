import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.copyText) private var copyText
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ConnectionCard()
                        .padding(.vertical, 10)
                }

                Section {
                    if model.peers.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "laptopcomputer.and.iphone")
                                .font(.largeTitle)
                                .foregroundStyle(Color.accentColor)
                            Text("还没有其他设备")
                                .font(.headline)
                            Text("在电脑上安装 MeshNet 并登录同一账号，即可在这里看到它。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(model.peers) { peer in
                            NavigationLink(value: peer.id) {
                                PeerRow(peer: peer.forDisplay(connected: model.vpn == .connected))
                            }
                            .swipeActions {
                                pingAction(for: peer)
                                    .tint(.accentColor)
                            }
                            .contextMenu {
                                pingAction(for: peer)
                                if !peer.ip.isEmpty {
                                    Button {
                                        copyText(peer.ip)
                                    } label: {
                                        Label("复制 IP", systemImage: "doc.on.doc")
                                    }
                                }
                                if let dnsName = peer.dnsName, !dnsName.isEmpty {
                                    Button {
                                        copyText(dnsName)
                                    } label: {
                                        Label("复制域名", systemImage: "link")
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("设备")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .layoutPriority(1)
                        Spacer()
                        if !model.peers.isEmpty {
                            let online = model.peers.filter(\.online).count
                            Text("\(online) 台在线，共 \(model.peers.count) 台")
                                .font(.footnote)
                        }
                    }
                    .textCase(nil)
                }
            }
            .listStyle(.insetGrouped)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("MeshNet")
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if model.messagesSupported {
                        NavigationLink {
                            MessagesView()
                        } label: {
                            Image(systemName: "bell")
                                .font(.title3)
                                .frame(width: 36, height: 36)
                                .overlay(alignment: .topTrailing) {
                                    if model.unreadCount > 0 {
                                        Text(String(model.unreadCount))
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 4)
                                            .frame(minWidth: 17, minHeight: 17)
                                            .background(.red, in: Capsule())
                                            .fixedSize()
                                            .offset(x: 3)
                                    }
                                }
                        }
                        .accessibilityLabel("消息中心")
                        .accessibilityValue("\(model.unreadCount) 条未读")
                    }
                    NavigationLink {
                        AccountView()
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .font(.title2)
                            .accessibilityLabel("账号")
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                PeerDetailView(id: id)
            }
            .navigationDestination(for: DemoScreen.self) { screen in
                switch screen {
                case .messages: MessagesView()
                case .latency: LatencyView()
                case .account: AccountView()
                }
            }
        }
        .onAppear(perform: openDemoScreen)
    }

    /// 截图用（仅 DEBUG）：启动参数 -MeshDemoScreen messages|latency|account|<设备 IP> 直接打开对应页面。
    enum DemoScreen: Hashable { case messages, latency, account }

    private func openDemoScreen() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard path.isEmpty, let i = args.firstIndex(of: "-MeshDemoScreen"), i + 1 < args.count else { return }
        switch args[i + 1] {
        case "messages": path.append(DemoScreen.messages)
        case "latency": path.append(DemoScreen.latency)
        case "account": path.append(DemoScreen.account)
        case let id: path.append(id)
        }
        #endif
    }

    @ViewBuilder
    private func pingAction(for peer: PeerItem) -> some View {
        if model.vpn == .connected, peer.online, !peer.ip.isEmpty {
            Button {
                Task { await model.ping(peer) }
            } label: {
                Label("测延迟", systemImage: "waveform.path.ecg")
            }
            .disabled(model.pinging.contains(peer.ip))
        }
    }
}

private struct ConnectionCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.copyText) private var copyText
    @Environment(\.dynamicTypeSize) private var typeSize

    private var connected: Bool { model.vpn == .connected }

    private var status: String {
        switch model.vpn {
        case .unavailable: return "不可用"
        case .disconnected: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "已连接"
        case .disconnecting: return "正在断开"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { connected || model.vpn == .connecting },
                set: { enabled in
                    if enabled { model.connect() } else { model.disconnect() }
                }
            )) {
                HStack(spacing: 12) {
                    if model.isBusy {
                        ProgressView().frame(width: 40, height: 40)
                    } else if !typeSize.isAccessibilitySize {
                        Image(systemName: connected ? "checkmark.shield.fill" : "shield")
                            .font(.system(size: 22))
                            .foregroundStyle(connected ? Color.accentColor : .secondary)
                            .frame(width: 40, height: 40)
                            .background((connected ? Color.accentColor : .secondary).opacity(0.12),
                                        in: Circle())
                            .accessibilityHidden(true)
                    }
                    Text(status).font(.title2.bold())
                }
            }
            .tint(.accentColor)
            .disabled(model.isBusy || unavailable)
            .accessibilityLabel("VPN，\(status)")

            if case .unavailable(let reason) = model.vpn {
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("本机虚拟 IP")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let ip = model.selfInfo?.ip, !ip.isEmpty {
                    Button {
                        copyText(ip)
                    } label: {
                        HStack {
                            Text(ip)
                                .font(.title.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                            Image(systemName: "doc.on.doc")
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制本机 IP")
                    .accessibilityValue(ip)
                } else {
                    Text("等待获取 IP")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                if let domain = model.selfInfo?.dnsName, !domain.isEmpty {
                    Text(domain)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if connected {
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.relayConnected ? Color.green : .orange)
                        .frame(width: 8, height: 8)
                    Text(model.relayConnected ? "中继服务器已连接" : "中继服务器未连接")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var unavailable: Bool {
        if case .unavailable = model.vpn { return true }
        return false
    }
}
