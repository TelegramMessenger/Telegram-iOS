import Foundation

/// What opened a call's Picture in Picture window.
enum CallPictureInPictureStartTrigger: Equatable {
    /// The user left the app from a call screen (the system's automatic start).
    case leftApp
    /// The user closed the call screen inside the app (back, swipe down, minimize).
    case closedScreen
}

/// A call's Picture in Picture window as the coordinator tracks it (spec "When it appears and closes"). The trigger
/// decides whether the app coming back restores the call screen: only a window opened by leaving the app does.
struct CallPictureInPictureSession: Equatable {
    private(set) var isActive: Bool = false
    private(set) var trigger: CallPictureInPictureStartTrigger? = nil
    private var pendingTrigger: CallPictureInPictureStartTrigger? = nil
    /// The call ended, or the coordinator let go of the window: its stop brings no call screen back.
    private var isEnded: Bool = false

    /// The next `willStart` comes from closing the screen.
    mutating func requestStartAfterScreenClose() {
        self.pendingTrigger = .closedScreen
    }

    mutating func willStart() {
        self.isActive = true
        self.trigger = self.pendingTrigger ?? .leftApp
        self.pendingTrigger = nil
    }

    /// Back to idle; a pending request is dropped, so a later automatic start is not taken for a closed screen.
    mutating func failedToStart() {
        self = CallPictureInPictureSession()
    }

    mutating func didStop() {
        self = CallPictureInPictureSession()
    }

    /// The call ended while the window is open; the window is closing.
    mutating func callEnded() {
        self.isEnded = true
    }

    /// The coordinator is done with the window (the call ended or was replaced): idle at once, before the window has
    /// stopped, so nothing waits on it, and its stop restores nothing.
    mutating func invalidate() {
        self = CallPictureInPictureSession()
        self.isEnded = true
    }

    var restoresScreenWhenAppBecomesActive: Bool {
        return self.isActive && self.trigger == .leftApp && !self.isEnded
    }

    /// Whether the window's stop may bring the call screen back (the system asks on every stop, the coordinator's
    /// own included): not for a call that ended, whose screen would open over what the user is doing.
    var restoresScreenOnStop: Bool {
        return !self.isEnded
    }

    /// An open window keeps the group screen from being pushed at a 1:1 → conference upgrade.
    var allowsGroupScreenPushOnUpgrade: Bool {
        return !self.isActive
    }

    /// A call screen appearing closes the window only while the app is active: the in-place swap of the 1:1 screen
    /// for the group screen at an upgrade can make the group screen appear while the user is in another app.
    func stopsWhenScreenAppears(isAppActive: Bool) -> Bool {
        return self.isActive && isAppActive
    }
}

/// Group-call Picture in Picture: off in this build for now, else the server's killswitch decides (any value under the
/// key turns it off). Read once, when a call's coordinator is created (app-configuration reads are expensive).
enum CallPictureInPictureSwitch {
    static let appConfigurationKey = "ios_killswitch_disable_group_call_pip"
    /// Off for now (the user, 2026-12-09: "Disable group chat pip for now"): group and conference calls open no window,
    /// whatever the server says, as under the killswitch; 1:1 calls keep theirs. `true` brings it back, the killswitch
    /// then working as before.
    static let isOnForGroupCalls = false

    static func isEnabledForGroupCalls(appConfigurationData: [String: Any]?, isOnForGroupCalls: Bool = CallPictureInPictureSwitch.isOnForGroupCalls) -> Bool {
        return isOnForGroupCalls && appConfigurationData?[CallPictureInPictureSwitch.appConfigurationKey] == nil
    }
}
