import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var copyID: UUID?

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            switch model.phase {
            case .loading:
                VStack(spacing: 16) {
                    BrandIcon()
                    ProgressView("正在加载…")
                }
            case .needsLogin:
                LoginView()
            case .loggingIn(let prompt):
                AuthWaitingView(prompt: prompt)
            case .loggedIn:
                HomeView()
                    .sheet(item: Binding(get: { model.popup }, set: { _ in })) { message in
                        AnnouncementView(message: message)
                            .interactiveDismissDisabled()
                    }
            }
        }
        .sheet(isPresented: $model.showAuthBrowser) {
            if case .loggingIn(let prompt) = model.phase {
                SafariView(url: prompt.url)
            }
        }
        .safeAreaInset(edge: .top) {
            if let message = model.errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: model.dismissError) {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("关闭错误提示")
                }
                .padding(.leading, 14)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: 640)
                .padding(.horizontal)
            }
        }
        .environment(\.copyText) { value in
            UIPasteboard.general.string = value
            copyID = UUID()
            UIAccessibility.post(notification: .announcement, argument: "已复制")
        }
        .overlay(alignment: .bottom) {
            if copyID != nil {
                Label("已复制", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom)
                    .allowsHitTesting(false)
            }
        }
        .task(id: copyID) {
            guard copyID != nil else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled { copyID = nil }
        }
    }
}

// 按钮和长按菜单共用复制反馈，连续复制会重新计时。
private struct CopyTextKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var copyText: (String) -> Void {
        get { self[CopyTextKey.self] }
        set { self[CopyTextKey.self] = newValue }
    }
}
