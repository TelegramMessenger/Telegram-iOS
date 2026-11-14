import Foundation

/// Tells widget bubbles that whether, or where, a widget may run can have changed: the server's kill switch
/// (`MessageWidgetKillSwitch`) or isolation switch (`MessageWidgetIsolation`), which post it when they change, always
/// later on the main queue, so that a configuration's settings all land before any bubble lays out again (a pass between
/// two of them booted widgets in the app). A bubble decides in its layout pass, and a bubble
/// whose widget never changes size is not laid out again by itself, so each one observes this and asks for its own
/// relayout when the answer differs from its last pass: switching widgets off stops the running ones in an open chat,
/// and switching them on replaces the pills.
public enum MessageWidgetAvailability {
    public static let didChangeNotification = Notification.Name("MessageWidgetAvailabilityDidChange")

    /// Whether widgets render at all: not under the kill switch, and not where isolation is required and this build or
    /// platform has no extension (`MessageWidgetIsolation.Placement.disabled`). Any thread.
    public static var renderingEnabled: Bool {
        return !MessageWidgetKillSwitch.isEngaged && MessageWidgetIsolation.placement != .disabled
    }

    /// Posts `didChangeNotification` on the main queue, on a later turn.
    public static func noteChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: MessageWidgetAvailability.didChangeNotification, object: nil)
        }
    }
}
