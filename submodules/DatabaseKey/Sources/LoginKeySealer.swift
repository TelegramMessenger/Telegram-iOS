import Foundation
import CryptoKit

/// Seals login keys with a key derived from the database key, so that they are as protected as the database.
/// A sealed value is `marker` followed by `AES.GCM.SealedBox.combined` (nonce, ciphertext, tag).
@available(iOS 13.0, macOS 10.15, *)
public final class LoginKeySealer {
    public static let marker = Data([0x54, 0x47, 0x4c, 0x4b, 0x01]) // "TGLK" 0x01

    private let symmetricKey: SymmetricKey

    public init(key: Data, salt: Data) {
        precondition(key.count == 32, "the database key is 32 bytes")
        precondition(salt.count == 16, "the database salt is 16 bytes")
        self.symmetricKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: key),
            salt: salt,
            info: Data("org.telegram.login-keys.v1".utf8),
            outputByteCount: 32
        )
    }

    public func seal(_ plaintext: Data) -> Data? {
        guard let box = try? AES.GCM.seal(plaintext, using: self.symmetricKey), let combined = box.combined else {
            return nil
        }
        return LoginKeySealer.marker + combined
    }

    /// nil when the value has no marker or does not authenticate.
    public func open(_ sealed: Data) -> Data? {
        guard sealed.count > LoginKeySealer.marker.count, sealed.prefix(LoginKeySealer.marker.count) == LoginKeySealer.marker else {
            return nil
        }
        let combined = Data(sealed.dropFirst(LoginKeySealer.marker.count))
        guard let box = try? AES.GCM.SealedBox(combined: combined), let plaintext = try? AES.GCM.open(box, using: self.symmetricKey) else {
            return nil
        }
        return plaintext
    }
}
