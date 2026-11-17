import Foundation

/// The runtime extension path's events (deaths and their verdicts, hangs, held boots, evictions, failed starts, the app's
/// refusals) in the app's log, so a problem with isolation shows while it is on (the design's "Rollout"), and every
/// widget's stop and an in-app widget's failed start with the engine it ran (the replaceable-engine design's §9), so a
/// JSC rollout shows too. AccountContextImpl
/// sets the sink to the app's `Logger` while the app configuration carries `ios_widgets_isolation_log`; without one nothing
/// is formatted. Any thread.
public enum MessageWidgetIsolationLog {
    public static let appConfigurationKey = "ios_widgets_isolation_log"
    /// The app's log (AccountContextImpl: `Logger`), which `MessageWidgetAppConfiguration` makes the sink while an account's
    /// configuration asks for it.
    public static var appLogger: ((String) -> Void)?

    private static let lock = NSLock()
    private static var current: ((String) -> Void)?

    public static var sink: ((String) -> Void)? {
        get {
            MessageWidgetIsolationLog.lock.lock()
            defer {
                MessageWidgetIsolationLog.lock.unlock()
            }
            return MessageWidgetIsolationLog.current
        }
        set {
            MessageWidgetIsolationLog.lock.lock()
            MessageWidgetIsolationLog.current = newValue
            MessageWidgetIsolationLog.lock.unlock()
        }
    }

    static func log(_ text: @autoclosure () -> String) {
        guard let sink = MessageWidgetIsolationLog.sink else {
            return
        }
        sink(text())
    }
}
