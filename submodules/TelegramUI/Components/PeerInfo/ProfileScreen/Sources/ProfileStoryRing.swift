import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import AvatarNode
import AvatarStoryIndicatorComponent

/// The round avatar's story ring colours, today's rule (`PeerInfoAvatarTransformContainerNode.swift:128-164`): the
/// theme's by default; a star gift's inner and outer colours, or the profile colour's stories pair, for the unseen ring;
/// the seen ring in the bar's secondary colour over that look.
func profileStoryRingColors(context: AccountContext, theme: PresentationTheme, peer: EnginePeer?) -> AvatarStoryIndicatorComponent.Colors {
    var colors = AvatarNode.Colors(theme: theme)

    let regularNavigationContentsSecondaryColor: UIColor
    if case let .starGift(_, _, _, _, _, innerColorValue, outerColorValue, _, _) = peer?.emojiStatus?.content {
        let innerColor = UIColor(rgb: UInt32(bitPattern: innerColorValue))
        let outerColor = UIColor(rgb: UInt32(bitPattern: outerColorValue))
        regularNavigationContentsSecondaryColor = UIColor(white: 1.0, alpha: 0.6).blitOver(innerColor.withMultiplied(hue: 1.0, saturation: 2.2, brightness: 1.5), alpha: 1.0)

        let baseBackgroundColor = UIColor(white: 1.0, alpha: 0.75)
        let topColor = baseBackgroundColor.blendOver(background: innerColor.mixedWith(outerColor, alpha: 0.1)).withMultiplied(hue: 1.0, saturation: 1.2, brightness: 1.5)
        let bottomColor = baseBackgroundColor.blendOver(background: outerColor).withMultiplied(hue: 1.0, saturation: 1.2, brightness: 1.5)

        colors.unseenColors = [topColor, bottomColor]
        colors.unseenCloseFriendsColors = colors.unseenColors
        colors.seenColors = colors.unseenColors
    } else if let profileColor = peer?.profileColor {
        let backgroundColors = context.peerNameColors.getProfile(profileColor, dark: theme.overallDarkAppearance)
        regularNavigationContentsSecondaryColor = UIColor(white: 1.0, alpha: 0.6).blitOver(backgroundColors.main.withMultiplied(hue: 1.0, saturation: 2.2, brightness: 1.5), alpha: 1.0)

        let storyColors = context.peerNameColors.getProfile(profileColor, dark: theme.overallDarkAppearance, subject: .stories)
        var unseenColors: [UIColor] = [storyColors.main]
        if let secondary = storyColors.secondary {
            unseenColors.insert(secondary, at: 0)
        }
        colors.unseenColors = unseenColors
        colors.unseenCloseFriendsColors = colors.unseenColors
        colors.seenColors = colors.unseenColors
    } else {
        regularNavigationContentsSecondaryColor = theme.list.controlSecondaryColor
    }
    colors.seenColors = [regularNavigationContentsSecondaryColor, regularNavigationContentsSecondaryColor]

    return AvatarStoryIndicatorComponent.Colors(unseenColors: colors.unseenColors, unseenCloseFriendsColors: colors.unseenCloseFriendsColors, seenColors: colors.seenColors)
}
