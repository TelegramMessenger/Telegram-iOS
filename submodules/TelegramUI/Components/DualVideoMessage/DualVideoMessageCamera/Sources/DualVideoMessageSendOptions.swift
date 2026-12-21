import Foundation
import AccountContext
import TelegramCore

/// How the message goes, as the chat's send menu chose it (a long press on the preview's Send); a tap on Send sends with
/// none of them.
public struct DualVideoMessageSendOptions: Equatable {
    /// Nil: the chat's own setting.
    public var silentPosting: Bool?
    public var scheduleTime: Int32?
    public var repeatPeriod: Int32?

    public init(silentPosting: Bool? = nil, scheduleTime: Int32? = nil, repeatPeriod: Int32? = nil) {
        self.silentPosting = silentPosting
        self.scheduleTime = scheduleTime
        self.repeatPeriod = repeatPeriod
    }

    /// The menu's Send (as a tap on Send), Send Without Sound, Send When Online. (Schedule and Set a Reminder go through the
    /// chat's time picker, whose choice is `init(silentPosting:scheduleTime:repeatPeriod:)`.)
    public init(menuMode: ChatSendMessageActionSheetControllerSendMode) {
        switch menuMode {
        case .generic:
            self.init()
        case .silently:
            self.init(silentPosting: true)
        case .whenOnline:
            self.init(scheduleTime: scheduleWhenOnlineTimestamp)
        }
    }
}
