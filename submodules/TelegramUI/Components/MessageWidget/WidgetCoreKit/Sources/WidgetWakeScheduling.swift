import Foundation

/// Where a widget's core asks for its wakes: main's run loop in the app (`MessageWidgetTimers`), a record the reply
/// carries in the runtime extension, whose wakes the app times. A wake's body runs inside a task of the widget's, and
/// not at all once its handle was cancelled.
public protocol WidgetWakeScheduling: AnyObject {
    /// Callable from any thread.
    func schedule(after delay: TimeInterval, key: String, _ body: @escaping () -> Void) -> WidgetWakeHandle
}

public protocol WidgetWakeHandle: AnyObject {
    /// Any thread: the body will not run after this returns.
    func cancel()
}
