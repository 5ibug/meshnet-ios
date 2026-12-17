import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmLogout = false
    @State private var loggingOut = false

    var body: some View {
        List {
            Section("登录信息") {
                InfoRow(title: "账号", value: model.selfInfo?.user)
                InfoRow(title: "服务器", value: model.selfInfo?.server)
                InfoRow(title: "本机设备名", value: model.selfInfo?.name)
            }

            Section {
                NavigationLink {
                    MessagesView()
                } label: {
                    LabeledContent("消息中心") {
                        Text("\(model.unreadCount) 条未读")
                            .foregroundStyle(model.unreadCount > 0 ? Color.accentColor : .secondary)
                    }
                }
                NavigationLink("延迟检测") { LatencyView() }
                Link(destination: model.feedbackURL) {
                    HStack {
                        Text("问题反馈")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .accessibilityHidden(true)
                    }
                }
            }

            Section {
                NavigationLink("扩展日志") { TunnelLogView() }
                if let m = model.tunnelMemory {
                    InfoRow(title: "扩展内存", value: String(format: "%.1f MB（剩余 %.1f MB）", m.used, m.available))
                }
                InfoRow(title: "应用版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            }

            Section {
                Button(role: .destructive) {
                    confirmLogout = true
                } label: {
                    HStack {
                        if loggingOut { ProgressView() }
                        Text(loggingOut ? "正在注销…" : "注销本设备")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(loggingOut)
                .confirmationDialog("确定要注销本设备吗？", isPresented: $confirmLogout, titleVisibility: .visible) {
                    Button("注销本设备", role: .destructive) {
                        loggingOut = true
                        model.logout()
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("注销会断开连接并将本设备移出网络。再次使用时需要重新登录。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InfoRow: View {
    @Environment(\.copyText) private var copyText
    let title: String
    let value: String?
    var copyable = false

    var body: some View {
        LabeledContent {
            if let value, !value.isEmpty {
                if copyable {
                    Button {
                        copyText(value)
                    } label: {
                        HStack {
                            Text(value)
                            Image(systemName: "doc.on.doc")
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("复制\(title)")
                    .accessibilityValue(value)
                } else {
                    Text(value).textSelection(.enabled)
                }
            } else {
                Text("暂无")
            }
        } label: {
            Text(title)
        }
    }
}

/// VPN 扩展写在 App Group 里的日志，用于排查连接问题。
struct TunnelLogView: View {
    @State private var text = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? "暂无日志" : text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                Color.clear.frame(height: 1).id("end")
            }
            // 打开和刷新后跳到最新的日志
            .onChange(of: text) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .navigationTitle("扩展日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                    .disabled(text.isEmpty)
            }
        }
        .refreshable { text = TunnelLog.read() }
        .onAppear { text = TunnelLog.read() }
    }
}
