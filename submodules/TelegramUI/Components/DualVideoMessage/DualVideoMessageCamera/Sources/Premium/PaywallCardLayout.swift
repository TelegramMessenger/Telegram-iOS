import UIKit
import Display

/// Where the paywall's card lies on the screen, worked out apart from its views: 6 pt in from the sides and the bottom, a
/// square for the phone on top, the texts and the button under it; in the middle of a tablet's screen. On the iPhone Duo
/// it keeps clear of the corner blocks and, beside its strip in landscape, stays in the screen's middle.
struct PaywallCardLayout: Equatable {
    struct Screen: Equatable {
        var size: CGSize
        var safeInsets: UIEdgeInsets
        var isTablet: Bool
        /// The screen's own (`ContainerViewLayout.screenCornerRadii`).
        var cornerRadii: CornerRadii
        var reservedCorners: ContainerViewLayoutCorners
    }

    /// The card, in the paywall's view.
    var card: CGRect
    /// The square's height (its width is the card's; a short screen makes it shorter).
    var media: CGFloat
    var topRadius: CGFloat
    var bottomLeftRadius: CGFloat
    var bottomRightRadius: CGFloat

    /// Telegram's phone is drawn for a 390 pt square.
    var phoneScale: CGFloat {
        return min(self.card.width, self.media) / 390.0
    }

    /// Under the square, with a description of three lines (`textRoom`): the name's middle 40 pt down, the description 60,
    /// the dots' middle 135, the button 154–206, then 30 to the card's bottom edge. A longer one pushes what is under it
    /// down (`textOverflow`).
    private static let bottomInset: CGFloat = 30.0
    private static let underMedia: CGFloat = 206.0
    private static let textRoom: CGFloat = 66.0
    /// The toast over the card (`GlassToastView`): its usual height, and the gap under it. The card never comes so high
    /// that a toast is off the screen.
    private static let toastHeight: CGFloat = 52.0
    static let toastGap: CGFloat = 10.0
    private static let toastRoom: CGFloat = 8.0 + toastHeight + toastGap

    /// What the texts under the square take past a one-line title (the `textHeight` of `compute` and `textOverflow`): the
    /// description, and the title's lines after its first, which push the description down.
    static func textHeight(title: CGFloat, titleLine: CGFloat, description: CGFloat) -> CGFloat {
        return description + max(0.0, title - titleLine)
    }

    /// How much further down the dots and the button go for a description this high.
    static func textOverflow(_ textHeight: CGFloat) -> CGFloat {
        return max(0.0, textHeight - self.textRoom)
    }

    /// The card's width, which the descriptions are laid out in (`textHeight` comes from it).
    static func width(_ screen: Screen) -> CGFloat {
        if screen.isTablet {
            return min(screen.size.width - 20.0, floor(max(screen.size.width, screen.size.height) / 2.0))
        }
        var width = min(screen.size.width - 12.0, 540.0)
        if screen.size.width > screen.size.height, screen.safeInsets.left != screen.safeInsets.right {
            // (Beside the Duo's strip: the strip's width on both sides, so the card stays in the middle.)
            width = min(width, screen.size.width - 2.0 * max(screen.safeInsets.left, screen.safeInsets.right))
        }
        return width
    }

    /// `textHeight`: the tallest of the pages' descriptions at the card's width.
    static func compute(_ screen: Screen, textHeight: CGFloat) -> PaywallCardLayout {
        let size = screen.size
        let rest = self.underMedia + self.textOverflow(textHeight) + self.bottomInset
        let width = self.width(screen)
        let x = floor((size.width - width) / 2.0)
        if screen.isTablet {
            // A floating panel's screen: in the middle, round all over.
            let media = max(160.0, min(width, size.height - screen.safeInsets.top - screen.safeInsets.bottom - 40.0 - rest, size.height - 2.0 * self.toastRoom - rest))
            let height = media + rest
            return PaywallCardLayout(card: CGRect(x: x, y: floor((size.height - height) / 2.0), width: width, height: height), media: media, topRadius: 38.0, bottomLeftRadius: 38.0, bottomRightRadius: 38.0)
        }
        // (Clear of a corner block it would otherwise run up under.)
        var top = screen.safeInsets.top
        if let block = screen.reservedCorners.topLeft, x < block.width {
            top = max(top, block.height)
        }
        if let block = screen.reservedCorners.topRight, x + width > size.width - block.width {
            top = max(top, block.height)
        }
        let media = max(160.0, min(width, size.height - max(top + 10.0, self.toastRoom) - 6.0 - rest))
        let height = media + rest
        let bottom: (left: CGFloat, right: CGFloat)
        if let radii = screen.cornerRadii.sheetBottomCornerRadii(inset: 6.0) {
            bottom = radii
        } else {
            let radius = max(24.0, screen.cornerRadii.bottomLeft) - 2.0
            bottom = (radius, radius)
        }
        return PaywallCardLayout(card: CGRect(x: x, y: size.height - 6.0 - height, width: width, height: height), media: media, topRadius: 36.5, bottomLeftRadius: bottom.left, bottomRightRadius: bottom.right)
    }

    /// How far to the sides the toast over the card may reach: 12 pt in from the screen's, and clear of a corner block
    /// beside it.
    func toastLimits(_ screen: Screen) -> ClosedRange<CGFloat> {
        let toastTop = self.card.minY - Self.toastGap - Self.toastHeight
        var left: CGFloat = 12.0
        var right = screen.size.width - 12.0
        if let block = screen.reservedCorners.topLeft, block.height > toastTop {
            left = max(left, block.width)
        }
        if let block = screen.reservedCorners.topRight, block.height > toastTop {
            right = min(right, screen.size.width - block.width)
        }
        return left ... max(left, right)
    }
}

extension PaywallCardLayout.Screen {
    init(layout: ContainerViewLayout) {
        self.init(
            size: layout.size,
            safeInsets: UIEdgeInsets(
                top: max(layout.safeInsets.top, layout.statusBarHeight ?? 0.0),
                left: layout.safeInsets.left,
                bottom: max(layout.safeInsets.bottom, layout.intrinsicInsets.bottom),
                right: layout.safeInsets.right
            ),
            isTablet: layout.deviceMetrics.type == .tablet,
            cornerRadii: layout.screenCornerRadii,
            reservedCorners: layout.reservedCorners
        )
    }
}
