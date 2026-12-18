import SwiftUI

struct MessagesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if let error = model.messagesError, !error.isEmpty {
                Text(error).foregroundStyle(.red)
            } else if model.messages.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bell")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                    Text("暂无消息").font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }

            ForEach(model.messages) { message in
                Section {
                    MessageContent(message: message)
                        .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("消息中心")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.loadMessages()
            await model.markNoticesRead()
        }
        .refreshable { await model.loadMessages() }
    }
}

private struct MessageContent: View {
    let message: MeshMessage
    var expanded = false

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 16 : 10) {
            HStack(spacing: 8) {
                if !expanded, !message.read {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel("未读")
                }
                Text(verbatim: message.title)
                    .font(expanded ? .title2.bold() : .headline)
                    .accessibilityAddTraits(.isHeader)
                if !expanded, message.isPopup {
                    Text("公告")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                        .fixedSize()
                }
            }
            if let time = message.time {
                Text(time, formatter: Self.timestamp)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: message.body)
                .font(expanded ? .body : .subheadline)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AnnouncementView: View {
    @EnvironmentObject private var model: AppModel
    let message: MeshMessage

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label("公告", systemImage: "megaphone.fill")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                    MessageContent(message: message, expanded: true)
                }
                .padding(24)
            }
            Button {
                Task { await model.acknowledgePopup() }
            } label: {
                Text("知道了").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .font(.headline)
            .foregroundStyle(Color(uiColor: .systemBackground)) // 深色模式下强调色较浅，文字用黑色
            .padding(24)
        }
        .frame(maxWidth: 560)
        .presentationDetents([.medium, .large])
    }
}
