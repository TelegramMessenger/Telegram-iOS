#if RUST_REFERENCE
import Foundation
@testable import TelegramCore

func observeLinkedSecretOutStandalone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSecretOutMessages(input, host: host)
}
#endif
