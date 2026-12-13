import SwiftUI

struct AuthWaitingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.copyText) private var copyText
    let prompt: AuthPrompt

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    Text("批准此设备")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("请在打开的网页中登录账号并批准此设备，也可以在电脑浏览器中打开下方链接批准。")
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 14) {
                    Text("授权码")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button {
                        copyText(prompt.code)
                    } label: {
                        HStack(spacing: 10) {
                            Text(prompt.code)
                                .font(.largeTitle.monospaced().bold())
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                            Image(systemName: "doc.on.doc")
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制授权码")
                    .accessibilityValue(prompt.code)
                    Divider()
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        countdown(at: context.date)
                    }
                }
                .padding(20)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 20))

                Button {
                    model.showAuthBrowser = true
                } label: {
                    Label("打开授权网页", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .systemBackground))

                VStack(spacing: 8) {
                    Text(prompt.url.absoluteString)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    ShareLink(item: prompt.url) {
                        Label("分享链接", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }
                }

                Button("取消", role: .cancel, action: model.cancelLogin)
                    .frame(minHeight: 44)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 460)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func countdown(at date: Date) -> some View {
        let seconds = Int(ceil(prompt.expires.timeIntervalSince(date)))
        if seconds > 0 {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                let time = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                Text("等待批准，剩余 \(time)")
                    .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else {
            Text("授权码已过期，请取消后重新登录。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
