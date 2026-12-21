import Foundation

/// Seals and opens the copies of an account's MTProto login keys that live outside its encrypted database. Closures, so
/// that TelegramCore never imports CryptoKit; the app supplies the real cipher.
public struct LoginKeyCipher {
    public let seal: (Data) -> Data?
    /// nil: the bytes are not sealed, or do not authenticate.
    public let open: (Data) -> Data?

    public init(seal: @escaping (Data) -> Data?, open: @escaping (Data) -> Data?) {
        self.seal = seal
        self.open = open
    }
}

/// What an encoder or decoder of an account record's attributes does with login keys, passed in `userInfo`.
struct LoginKeyCoding {
    let cipher: LoginKeyCipher?
    let seals: Bool
}

extension CodingUserInfoKey {
    static let loginKeyCoding = CodingUserInfoKey(rawValue: "TelegramCore.loginKeyCoding")!
}
