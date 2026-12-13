import CryptoKit
import Foundation
import Security

/// Curve25519 设备密钥（同时是 WireGuard 密钥），与 Go internal/key 兼容：JSON 中为 base64。
struct MeshPrivateKey: Equatable {
    let raw: Data

    init?(base64: String) {
        guard let d = Data(base64Encoded: base64), d.count == 32 else { return nil }
        raw = d
    }

    private init(raw: Data) { self.raw = raw }

    /// 生成新私钥（与 Go key.NewPrivate 相同：随机 32 字节并 clamp）。
    static func generate() -> MeshPrivateKey {
        var b = [UInt8](repeating: 0, count: 32)
        let rc = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        precondition(rc == errSecSuccess, "SecRandomCopyBytes 失败")
        b[0] &= 248
        b[31] = (b[31] & 127) | 64
        return MeshPrivateKey(raw: Data(b))
    }

    var base64: String { raw.base64EncodedString() }

    /// 公钥（base64），即设备在网络中的身份。
    var publicKeyBase64: String {
        // X25519 计算时总会 clamp 标量，结果与 Go curve25519.X25519(k, Basepoint) 相同。
        let k = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
        return k.publicKey.rawRepresentation.base64EncodedString()
    }
}
