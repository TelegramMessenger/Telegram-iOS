import Foundation

/// The drags of a press its widget takes for itself (SDK v1 §5.5): with `horizontal` the chat's horizontal gestures
/// (swipe-to-reply, the back swipe) stay off the touch. A vertical drag is never the widget's, whatever it declares:
/// the chat always scrolls (the user, 2026-10-23: "widgets should not be able to prevent vertical scrolling, ever").
public struct MessageWidgetGestureClaim: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let horizontal = MessageWidgetGestureClaim(rawValue: 1 << 0)
}

/// What a press answered when it went down (SDK v1 §5.5): the drags it claims for the widget, whether it landed on
/// something the widget handles, and whether its hold is the widget's (`touch-action: none`: the widget gets
/// `contextmenu`, the bubble opens no menu), else the bubble's (a hold opens the message's menu).
public struct MessageWidgetPress: Equatable {
    public var claim: MessageWidgetGestureClaim
    public var takesTaps: Bool
    public var hold: Bool = false

    /// No live widget answered (none booted, or it stopped: a stopped widget is a picture): the bubble's.
    public static let none = MessageWidgetPress(claim: [], takesTaps: false)
    /// The widget did not answer within the wait (a busy game): its taps and its hold are taken for it (no menu, the
    /// chat's lock and step-back), its drags are the chat's.
    public static let unanswered = MessageWidgetPress(claim: [], takesTaps: true, hold: true)
    /// An iPad pointer's press, as the policy's mouse answers it whatever its touch-action: its holds and sideways drags
    /// are the widget's (`MessageWidgetCore.touch`).
    public static let pointer = MessageWidgetPress(claim: .horizontal, takesTaps: true, hold: true)

    public init(claim: MessageWidgetGestureClaim, takesTaps: Bool, hold: Bool = false) {
        self.claim = claim
        self.takesTaps = takesTaps
        self.hold = hold
    }
}

extension MessageWidgetGestureClaim: Codable {}
extension MessageWidgetPress: Codable {}
