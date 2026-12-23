import Foundation

/// The bot's profile pages whose widget failed (the bot-profile widget design, §6.6 "Failures": no decode, a failed
/// start, a stop): the profile screens show the normal profile for that (account, bot, payload, flags) until the app
/// restarts, as the bubbles' registry remembers a failed start; a new payload or new flags clear it, and so does another
/// placement or engine, which the registry's key holds too. One per bot, so what it keeps stays bounded. Main thread
/// only.
public final class ProfileWidgetFailureMemory {
    /// What a page is made from: the widget's payload and its flags, and where it runs (the placement and the engine).
    public struct Widget: Equatable {
        public var payload: Data
        public var canQuery: Bool
        public var backgroundQuery: Bool
        public var host: AnyHashable

        public init(payload: Data, canQuery: Bool, backgroundQuery: Bool, host: AnyHashable) {
            self.payload = payload
            self.canQuery = canQuery
            self.backgroundQuery = backgroundQuery
            self.host = host
        }
    }

    private struct Bot: Hashable {
        let accountId: Int64
        let botId: Int64
    }

    public static let shared = ProfileWidgetFailureMemory()

    private var failed: [Bot: Widget] = [:]

    public init() {
    }

    public func recordFailure(accountId: Int64, botId: Int64, widget: Widget) {
        self.failed[Bot(accountId: accountId, botId: botId)] = widget
    }

    /// Whether a page may be made for `widget`: not while it is the bot's failed one. Any other payload or flags clear
    /// the bot's failure, so the failed one is tried again if it ever comes back.
    public func admits(accountId: Int64, botId: Int64, widget: Widget) -> Bool {
        let bot = Bot(accountId: accountId, botId: botId)
        guard let failed = self.failed[bot] else {
            return true
        }
        if failed == widget {
            return false
        }
        self.failed[bot] = nil
        return true
    }
}
