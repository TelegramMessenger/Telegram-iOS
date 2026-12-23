import Foundation
import Postbox

/// The account's stored colour options, for a process without a `TelegramEngine` that reads them in its own
/// transaction (the Notification Service extension, for its placeholder avatars).
public func currentAvailableColorOptions(transaction: Transaction, scope: PeerColorsScope) -> EngineAvailableColorOptions {
    return _internal_cachedAvailableColorOptions(transaction: transaction, scope: scope)
}
