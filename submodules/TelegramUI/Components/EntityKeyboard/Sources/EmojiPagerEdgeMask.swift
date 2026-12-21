import Foundation
import UIKit

/// The height of the soft edge's gradient image.
let emojiPagerEdgeMaskGradientHeight: CGFloat = 66.0
/// Where, as a fraction of its height, the soft edge's gradient image starts to let content through.
let emojiPagerEdgeMaskFadeStart: CGFloat = 0.4

/// The frames of the emoji pager's edge mask (`maskEdge`) in a content `size` high, under a pack icon row
/// `topPanelHeight` high laid out inside the keyboard. A hard edge (`.clip`) shows the content from the row's bottom
/// down to the bottom panel. A soft one (`.fade`) fades it in below the row: the gradient's transparent part ends at
/// the row's bottom, the gradient fill (shown at rest, when nothing is behind the row) covers the gradient below the
/// row, and the fill starts where the gradient ends.
func emojiPagerEdgeMaskFrames(
    size: CGSize,
    topPanelHeight: CGFloat,
    bottomPanelHeight: CGFloat,
    isHard: Bool
) -> (gradient: CGRect, gradientFill: CGRect, fill: CGRect) {
    let gradientHeight = emojiPagerEdgeMaskGradientHeight
    if isHard {
        let gradient = CGRect(x: 0.0, y: 0.0, width: size.width, height: gradientHeight)
        let fillHeight = size.height - topPanelHeight - bottomPanelHeight
        let fill = CGRect(x: 0.0, y: topPanelHeight, width: size.width, height: fillHeight)
        return (gradient: gradient, gradientFill: gradient, fill: fill)
    }
    let gradientY = topPanelHeight - gradientHeight * emojiPagerEdgeMaskFadeStart
    let gradient = CGRect(x: 0.0, y: gradientY, width: size.width, height: gradientHeight)
    let gradientFill = CGRect(x: 0.0, y: topPanelHeight, width: size.width, height: gradient.maxY - topPanelHeight)
    let fill = CGRect(x: 0.0, y: gradient.maxY, width: size.width, height: max(0.0, size.height - gradient.maxY))
    return (gradient: gradient, gradientFill: gradientFill, fill: fill)
}
