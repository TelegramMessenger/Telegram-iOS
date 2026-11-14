import Foundation

/// The app configuration's widget switches, for every account at once (M7's review): the kill switch
/// (`ios_killswitch_disable_message_widgets`), where widgets run (`ios_widgets_isolation`) and the isolation log
/// (`ios_widgets_isolation_log`) are process-wide, while each account has its own configuration. Every live account
/// context sets its own (a temporary one sets none, and one that goes takes its own with it), and the strictest applies:
/// the kill switch if any account engages it, the strictest mode, the log if any account asks for it. Any thread.
public enum MessageWidgetAppConfiguration {
    /// One account's switches.
    public struct Switches: Equatable {
        public var killSwitch: Bool
        public var isolation: MessageWidgetIsolation.Mode
        public var log: Bool

        public init(killSwitch: Bool = false, isolation: MessageWidgetIsolation.Mode = .off, log: Bool = false) {
            self.killSwitch = killSwitch
            self.isolation = isolation
            self.log = log
        }

        /// From an app configuration's data.
        public init(data: [String: Any]?) {
            self.killSwitch = data?[MessageWidgetKillSwitch.appConfigurationKey] != nil
            self.isolation = MessageWidgetIsolation.Mode(configurationValue: data?[MessageWidgetIsolation.appConfigurationKey])
            self.log = data?[MessageWidgetIsolationLog.appConfigurationKey] != nil
        }
    }

    private static let lock = NSLock()
    private static var accounts: [AnyHashable: Switches] = [:]

    /// `owner`'s switches (nil: it went), and the strictest across every owner applied.
    public static func set(_ switches: Switches?, owner: AnyHashable) {
        MessageWidgetAppConfiguration.lock.lock()
        MessageWidgetAppConfiguration.accounts[owner] = switches
        let all = Array(MessageWidgetAppConfiguration.accounts.values)
        MessageWidgetAppConfiguration.lock.unlock()
        let strictest = all.map(\.isolation).max(by: { MessageWidgetAppConfiguration.rank($0) < MessageWidgetAppConfiguration.rank($1) }) ?? .off
        // Every setting lands before the bubbles hear of it (the notice is posted later, on the main queue).
        MessageWidgetKillSwitch.isEngaged = all.contains { $0.killSwitch }
        MessageWidgetIsolation.serverMode = strictest
        MessageWidgetIsolationLog.sink = all.contains { $0.log } ? MessageWidgetIsolationLog.appLogger : nil
    }

    private static func rank(_ mode: MessageWidgetIsolation.Mode) -> Int {
        switch mode {
        case .off:
            return 0
        case .isolate:
            return 1
        case .isolateOrDisable:
            return 2
        }
    }
}
