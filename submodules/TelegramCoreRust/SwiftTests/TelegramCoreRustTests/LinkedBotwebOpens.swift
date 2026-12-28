#if RUST_REFERENCE
import Foundation
@testable import TelegramCore

func observeLinkedBotwebOpens(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedBotwebThreads(input, host: host)
}
#endif
