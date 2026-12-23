import Foundation
import UIKit

/// The sender's third-party verification icon (a bot-verification custom emoji) on a bubble's author line. It sits left
/// of the name, as the chat header draws it left of the title. It is the size of the verified check right of the name
/// (the chat list's 16pt compact check) and keeps the check's 3pt gap from the name, as the forward header's badges do.
public enum ChatMessageAuthorVerificationIcon {
    public static let size = CGSize(width: 16.0, height: 16.0)
    public static let spacing: CGFloat = 3.0

    /// What the icon takes from the name's line, its spacing included; zero without an icon.
    public static func leadingWidth(iconSize: CGSize?) -> CGFloat {
        guard let iconSize else {
            return 0.0
        }
        return iconSize.width + self.spacing
    }

    /// The icon takes the place `nameFrame` would have had, centred on the name's line, and the name follows it. Without
    /// an icon the name keeps `nameFrame`.
    public static func layout(nameFrame: CGRect, iconSize: CGSize?) -> (name: CGRect, icon: CGRect?) {
        guard let iconSize else {
            return (nameFrame, nil)
        }
        let icon = CGRect(origin: CGPoint(x: nameFrame.minX, y: nameFrame.minY + floor((nameFrame.height - iconSize.height) / 2.0)), size: iconSize)
        return (nameFrame.offsetBy(dx: self.leadingWidth(iconSize: iconSize), dy: 0.0), icon)
    }
}
