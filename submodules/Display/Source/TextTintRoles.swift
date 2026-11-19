import Foundation
import UIKit

/// A text in several colours drawn so its colours animate as layer properties: one layer per colour role, the role's runs
/// drawn white and the other runs clear, coloured by the layer's multiply colour; the emoji in a layer of their own,
/// untinted (as `SplitTintTextView` splits one colour from the emoji). A run's role is `roleKey` (an `Int`), 0 when absent.
/// The texts differ only in colours and decorations, so every layer lays out alike.
public enum TextTintRoles {
    /// A run's colour role, an `Int`; a run without one, or with a negative one, is role 0.
    public static let roleKey = NSAttributedString.Key("TextTintRole")

    /// How many layers the text needs: its highest role plus one.
    public static func roleCount(_ text: NSAttributedString) -> Int {
        var highest = 0
        text.enumerateAttribute(TextTintRoles.roleKey, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            if let role = value as? Int {
                highest = max(highest, role)
            }
        }
        return highest + 1
    }

    /// The text of `role`'s layer: that role's runs white, the others clear. An explicit underline colour is dropped, so an
    /// underline takes its run's colour, hence the role's tint.
    public static func roleText(_ text: NSAttributedString, role: Int) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: result.length)
        result.removeAttribute(.underlineColor, range: whole)
        text.enumerateAttribute(TextTintRoles.roleKey, in: whole, options: []) { value, range, _ in
            // A negative role is role 0.
            let runRole = max(0, (value as? Int) ?? 0)
            result.addAttribute(.foregroundColor, value: runRole == role ? UIColor.white : UIColor.clear, range: range)
        }
        return result
    }

    /// The text of the emoji layer: white, without the decorations (underlines, strikethroughs, backgrounds), which the
    /// role layers draw in their tints.
    public static func emojiText(_ text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: result.length)
        for key in [NSAttributedString.Key.underlineStyle, .underlineColor, .strikethroughStyle, NSAttributedString.Key("TelegramBackground")] {
            result.removeAttribute(key, range: whole)
        }
        result.addAttribute(.foregroundColor, value: UIColor.white, range: whole)
        return result
    }
}
