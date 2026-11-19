import Foundation
import UIKit
import TelegramCore

/// The badges on a forward header's name line (the source's avatar and name under "Forwarded from"), as a bubble's
/// author line badges its sender: the third-party verification icon left of the name, the verified check right of it.
/// Both take the 16pt compact check's size (the avatar's too) and its 3pt gap from the name.
public enum ChatMessageForwardInfoBadges {
    public static let iconSize = CGSize(width: 16.0, height: 16.0)
    public static let spacing: CGFloat = 3.0

    public struct Content: Equatable {
        /// The third-party (bot) verification icon, a custom emoji.
        public var verificationIconFileId: Int64?
        public var isVerified: Bool

        public init(verificationIconFileId: Int64?, isVerified: Bool) {
            self.verificationIconFileId = verificationIconFileId
            self.isVerified = isVerified
        }
    }

    /// `peer` is the forward's source, nil for a hidden sender. Without a name line (a PSA header names the source in
    /// its title) there is nowhere to put a badge. A scam or fake label takes the check's place, as on the author line.
    public static func content(peer: EnginePeer?, hasNameLine: Bool) -> Content {
        guard let peer, hasNameLine else {
            return Content(verificationIconFileId: nil, isVerified: false)
        }
        return Content(verificationIconFileId: peer.verificationIconFileId, isVerified: peer.isVerified && !peer.isScam && !peer.isFake)
    }

    /// What the third-party icon takes from the name's line, before the name.
    public static func leadingWidth(_ content: Content) -> CGFloat {
        return content.verificationIconFileId != nil ? self.iconSize.width + self.spacing : 0.0
    }

    /// What the check takes from the name's line, after the name.
    public static func trailingWidth(_ content: Content) -> CGFloat {
        return content.isVerified ? self.iconSize.width + self.spacing : 0.0
    }

    /// The third-party icon takes the place `nameFrame` would have had and the name follows it; the check follows the
    /// name and the `viaWidth` of a "via @bot" after it. Both are centred on the name's line.
    public static func layout(content: Content, nameFrame: CGRect, viaWidth: CGFloat) -> (name: CGRect, verificationIcon: CGRect?, verifiedCheck: CGRect?) {
        let iconY = nameFrame.minY + floor((nameFrame.height - self.iconSize.height) / 2.0)
        var verificationIcon: CGRect?
        if content.verificationIconFileId != nil {
            verificationIcon = CGRect(origin: CGPoint(x: nameFrame.minX, y: iconY), size: self.iconSize)
        }
        let name = nameFrame.offsetBy(dx: self.leadingWidth(content), dy: 0.0)
        var verifiedCheck: CGRect?
        if content.isVerified {
            verifiedCheck = CGRect(origin: CGPoint(x: name.maxX + viaWidth + self.spacing, y: iconY), size: self.iconSize)
        }
        return (name, verificationIcon, verifiedCheck)
    }
}
