import Foundation
import TelegramCore

public let newsFeedAppConfigurationKey = "news_feed"

/// Who may use the feed, as the app config's `news_feed` says. The server applies the same rule to every `feed.*`
/// method: `premium` answers `PREMIUM_ACCOUNT_REQUIRED` to an account without Telegram Premium, `disabled` answers
/// `ACCESS_DENIED`.
public enum NewsFeedAccess: Equatable {
    /// `enabled`: every account.
    case enabled
    /// `premium`: accounts with Telegram Premium only.
    case premium
    /// `disabled`: no account.
    case disabled
}

/// `news_feed` as the server sent it; nil when it is missing, of another type or an unknown string.
public func newsFeedAccess(appConfiguration: AppConfiguration) -> NewsFeedAccess? {
    guard let data = appConfiguration.data, let value = data[newsFeedAppConfigurationKey] as? String else {
        return nil
    }
    switch value {
    case "enabled":
        return .enabled
    case "premium":
        return .premium
    case "disabled":
        return .disabled
    default:
        return nil
    }
}

/// Whether News is shown (the tab, Add to News) and its feeds (`feed.getFeed`, `feed.getForYou`) are available to this
/// account. Never while the feed API is parked (`newsFeedApiIsAvailable`); then as `news_feed` says: `enabled` always,
/// `premium` with Telegram Premium, `disabled` never, and never without a known `news_feed` (missing, another type, an
/// unknown string). Never for a support account, whose app keeps to Chats and Settings. `apiIsAvailable` is a
/// parameter only so tests can pin the app-config rule in either build.
public func isNewsFeedEnabled(appConfiguration: AppConfiguration, isPremium: Bool, isSupportAccount: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    guard apiIsAvailable, !isSupportAccount else {
        return false
    }
    switch newsFeedAccess(appConfiguration: appConfiguration) {
    case .enabled:
        return true
    case .premium:
        return isPremium
    case .disabled, nil:
        return false
    }
}
