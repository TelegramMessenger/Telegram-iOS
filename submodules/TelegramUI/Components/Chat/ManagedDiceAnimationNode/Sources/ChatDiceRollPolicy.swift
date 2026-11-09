import Foundation

/// What can start a dice message's roll (🎲 🎯 🏀 ⚽ 🎳 🎰) once it has its value.
public enum ChatDiceRollTrigger {
    /// The message came in while the chat was open, received or sent from another device.
    case arrival
    /// The message is on screen while it is still unseen (`ChatDiceRollPolicy.isUnseen`, Telegram Android's
    /// `wasUnread`), as a received dice that came in while the chat was closed.
    case firstSight
    /// The message came on screen: the chat opened, or it was scrolled back into view.
    case appearance
    /// The message was tapped.
    case tap
}

/// When a dice message rolls to its value, after the reference client, Telegram Android (`ChatMessageCell
/// .setCurrentDiceValue`, `ChatActivity.processNewMessages`): a dice rolls once, when it comes in (received, or sent
/// from another device unless forwarded) or when a received one is first seen unread, and shows its value from then
/// on, whether scrolled back to or in a chat opened again. A tap shows the dice tooltip and replays nothing, and
/// nothing loops, whatever the sticker settings. Telegram Desktop also rolls a dice each time its chat is opened;
/// Android's rule is the one followed. Unlike Android, a reply thread or forum topic has no unread range here (as for
/// the one-time sticker effects), so a dice there rolls only on arrival.
///
/// A sent dice has no value until the server's arrives and rolls from `.rolling` to it on its own, so nothing here starts
/// it; nor does anything start a roll over one that is still running. Stopped sticker animations (the chat out of
/// focus) hold the automatic rolls back, and a roll held back only by them is the item node's to play once they resume.
public enum ChatDiceRollPolicy {
    /// Product choices (#206), off to match the reference: a dice replaying each time it comes on screen, and a tap
    /// replaying it besides showing the dice tooltip.
    public static let replaysOnAppearance = false
    public static let replaysOnTap = false
    
    /// Unseen as the one-time sticker effects are: received, inside the chat's unread range (newer than what was read
    /// when the chat opened, or read since), and not yet rolled.
    public static func isUnseen(isIncoming: Bool, messageId: Int32, unreadRange: Range<Int32>?, alreadyRolled: Bool) -> Bool {
        guard isIncoming, let unreadRange, unreadRange.contains(messageId) else {
            return false
        }
        return !alreadyRolled
    }
    
    public static func shouldRoll(
        _ trigger: ChatDiceRollTrigger,
        value: Int32?,
        isIncoming: Bool,
        isForwarded: Bool,
        isUnseen: Bool,
        isAnimating: Bool,
        animationsStopped: Bool,
        replaysOnAppearance: Bool = ChatDiceRollPolicy.replaysOnAppearance,
        replaysOnTap: Bool = ChatDiceRollPolicy.replaysOnTap
    ) -> Bool {
        guard let value, value != 0 else {
            return false
        }
        if isAnimating {
            return false
        }
        switch trigger {
        case .arrival:
            // Android rolls every new dice but a forwarded one of its own (`processNewMessages`); a dice sent from here
            // has no value yet when it is inserted.
            return (isIncoming || !isForwarded) && !animationsStopped
        case .firstSight:
            return isIncoming && isUnseen && !animationsStopped
        case .appearance:
            return replaysOnAppearance && !animationsStopped
        case .tap:
            // Asked for, as an animated emoji's replay on a tap is: not held back by stopped sticker animations.
            return replaysOnTap
        }
    }
}
