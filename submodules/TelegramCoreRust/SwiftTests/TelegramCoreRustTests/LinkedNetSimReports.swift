#if RUST_REFERENCE
import Foundation
@testable import TelegramCore

func observeLinkedNetSimReports(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try observeLinkedNetSimBind(input, host: host)
}
#endif
