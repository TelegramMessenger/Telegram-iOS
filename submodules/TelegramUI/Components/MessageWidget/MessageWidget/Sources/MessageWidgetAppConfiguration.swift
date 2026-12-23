import Foundation
import WidgetCoreValues

/// The app configuration's widget switches, for every account at once (M7's review): the kill switch
/// (`ios_killswitch_disable_message_widgets`), where widgets run (`ios_widgets_isolation`), the isolation log
/// (`ios_widgets_isolation_log`) and the engine (`ios_widgets_engine`) are process-wide, while each account has its own
/// configuration. Every live account context sets its own (a temporary one sets none, and one that goes takes its own
/// with it), and the strictest applies: the kill switch if any account engages it, the strictest mode, the log if any
/// account asks for it, and QuickJS when any account says `quickjs` (JSC is the default; so a server rollback always
/// takes effect). Any thread.
public enum MessageWidgetAppConfiguration {
    /// One account's switches.
    public struct Switches: Equatable {
        public var killSwitch: Bool
        public var isolation: MessageWidgetIsolation.Mode
        public var log: Bool
        public var engine: MessageWidgetEngineKind

        public init(killSwitch: Bool = false, isolation: MessageWidgetIsolation.Mode = .off, log: Bool = false, engine: MessageWidgetEngineKind = .jsc) {
            self.killSwitch = killSwitch
            self.isolation = isolation
            self.log = log
            self.engine = engine
        }

        /// From an app configuration, through `lookup` (a key's value, nil when absent): the one builder, the app's
        /// (AccountContextImpl, over its configuration's JSON) and the tests'.
        public init(lookup: (String) -> Any?) {
            self.killSwitch = lookup(MessageWidgetKillSwitch.appConfigurationKey) != nil
            self.isolation = MessageWidgetIsolation.Mode(configurationValue: lookup(MessageWidgetIsolation.appConfigurationKey))
            self.log = lookup(MessageWidgetIsolationLog.appConfigurationKey) != nil
            self.engine = MessageWidgetEngine.vote(configurationValue: lookup(MessageWidgetEngine.appConfigurationKey))
        }

        /// From an app configuration's data.
        public init(data: [String: Any]?) {
            self.init(lookup: { data?[$0] })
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
        MessageWidgetEngine.serverEngine = all.contains { $0.engine == .quickJS } ? .quickJS : .jsc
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
