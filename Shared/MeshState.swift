import Foundation

/// 本机登录状态，对应 Go internal/client/state.go 的 State，文件为 App Group 里的 state.json。
///
/// 只解析 iOS 用到的字段，其他字段（Go 侧以后新增的）原样保留，写回时不会丢失。
struct MeshState {
    private var fields: [String: Any]

    init() { fields = [:] }

    var server: String {
        get { fields["server"] as? String ?? "" }
        set { fields["server"] = newValue }
    }
    var user: String {
        get { fields["user"] as? String ?? "" }
        set { fields["user"] = newValue }
    }
    var token: String {
        get { fields["token"] as? String ?? "" }
        set { fields["token"] = newValue }
    }
    var disconnected: Bool {
        get { fields["disconnected"] as? Bool ?? false }
        set { fields["disconnected"] = newValue ? true : nil }
    }
    var privateKey: MeshPrivateKey? {
        get { (fields["private_key"] as? String).flatMap(MeshPrivateKey.init(base64:)) }
        set { fields["private_key"] = newValue?.base64 }
    }

    var isLoggedIn: Bool { !token.isEmpty && privateKey != nil }

    /// 读取状态；文件不存在时返回空状态。
    static func load(from url: URL = AppGroup.stateURL) throws -> MeshState {
        guard let data = try? Data(contentsOf: url) else { return MeshState() }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var s = MeshState()
        s.fields = obj
        return s
    }

    func save(to url: URL = AppGroup.stateURL) throws {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
        try AppGroup.writeAtomically(data, to: url)
    }
}
