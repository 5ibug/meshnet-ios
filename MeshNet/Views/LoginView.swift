import SwiftUI

/// MeshNet 的 logo，与主仓库 docs/images/logo.svg 相同（40×40 坐标系）。
struct BrandIcon: View {
    var size: CGFloat = 76

    var body: some View {
        Canvas { ctx, canvas in
            let k = canvas.width / 40
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: canvas), cornerRadius: 11 * k, style: .continuous),
                     with: .color(Color(red: 0x28 / 255, green: 0x59 / 255, blue: 0xed / 255)))
            var lines = Path()
            lines.addLines([pt(20, 8), pt(8.8, 26), pt(20, 32), pt(31.2, 26)])
            lines.closeSubpath()
            lines.addLines([pt(9, 26), pt(20, 21), pt(31, 26)])
            lines.addLines([pt(20, 8), pt(20, 21)])
            ctx.stroke(lines, with: .color(.white), style: StrokeStyle(lineWidth: 2.2 * k, lineJoin: .round))
            for (x, y, r) in [(20.0, 9.0, 3.6), (9.0, 26.0, 3.6), (31.0, 26.0, 3.6), (20.0, 21.0, 3.0)] {
                ctx.fill(Path(ellipseIn: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k)), with: .color(.white))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct LoginView: View {
    private enum Field { case hostname, server }

    @EnvironmentObject private var model: AppModel
    @State private var showServer = false
    @State private var submitting = false
    @FocusState private var focused: Field?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    BrandIcon().padding(.bottom, 6)
                    Text("MeshNet")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("把你的设备连成一个私有网络")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.vertical, 16)

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("设备名", systemImage: "iphone")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("设备名", text: $model.hostname)
                            .focused($focused, equals: .hostname)
                            .font(.title3.weight(.medium))
                            .frame(minHeight: 36)
                        Divider()
                        Text("设备名会显示在设备列表中，并用作本机域名，例如 iphone.mesh。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 16))

                    DisclosureGroup(isExpanded: $showServer) {
                        VStack(alignment: .leading, spacing: 10) {
                            Divider()
                            TextField("服务器地址", text: $model.serverURL,
                                      prompt: Text(AppGroup.defaultServer))
                                .focused($focused, equals: .server)
                                .keyboardType(.URL)
                                .frame(minHeight: 36)
                        }
                        .padding(.top, 6)
                    } label: {
                        Label("自定义服务器", systemImage: "server.rack")
                    }
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 16))
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focused = nil }
                .disabled(submitting)

                Button {
                    focused = nil
                    submitting = true
                    let name = model.hostname.trimmingCharacters(in: .whitespacesAndNewlines)
                    model.hostname = name.isEmpty ? "iphone" : name
                    model.login()
                } label: {
                    HStack {
                        if submitting {
                            ProgressView().tint(Color(uiColor: .systemBackground))
                            Text("正在请求授权…")
                        } else {
                            Label("用浏览器登录", systemImage: "safari")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .systemBackground))
                .disabled(submitting)
            }
            .frame(maxWidth: 460)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onReceive(model.$errorMessage) { error in
            if error != nil { submitting = false }
        }
    }
}
