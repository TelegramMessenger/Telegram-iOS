import Foundation

/// What can start a dice message's roll (🎲 🎯 🏀 ⚽ 🎳 🎰) once it has its value.
public enum ChatDiceRollTrigger {
    /// The message came in while the chat was open.
    case arrival
    /// The message came on screen: the chat opened, or it was scrolled back into view.
    case appearance
    /// The message was tapped.
    case tap
}

/// When a dice message rolls to its value again. Dice follow the chat's animated stickers, which play whenever they are
/// on screen and sticker animations are not stopped, and animated emoji, which replay on a tap. A sticker loops while it
/// is on screen; a dice rolls once each time it comes on screen, since a looping roll keeps landing on the same value.
///
/// A sent dice has no value until the server's arrives and rolls from `.rolling` to it on its own, so nothing here starts
/// it; nor does anything start a roll over one that is still running. A roll held back only by stopped sticker
/// animations is the item node's to play once they resume.
public enum ChatDiceRollPolicy {
    /// Product choices (#206): a dice rolls each time it comes on screen, not only when it arrives, and a tap replays it
    /// besides showing the dice tooltip.
    public static let rollsOnAppearance = true
    public static let rollsOnTap = true
    
    public static func shouldRoll(
        _ trigger: ChatDiceRollTrigger,
        value: Int32?,
        isIncoming: Bool,
        isAnimating: Bool,
        animationsStopped: Bool,
        rollsOnAppearance: Bool = ChatDiceRollPolicy.rollsOnAppearance,
        rollsOnTap: Bool = ChatDiceRollPolicy.rollsOnTap
    ) -> Bool {
        guard let value, value != 0 else {
            return false
        }
        if isAnimating {
            return false
        }
        switch trigger {
        case .arrival:
            return isIncoming && !animationsStopped
        case .appearance:
            return rollsOnAppearance && !animationsStopped
        case .tap:
            // Asked for, as an animated emoji's replay on a tap is: not held back by stopped sticker animations.
            return rollsOnTap
        }
    }
}
