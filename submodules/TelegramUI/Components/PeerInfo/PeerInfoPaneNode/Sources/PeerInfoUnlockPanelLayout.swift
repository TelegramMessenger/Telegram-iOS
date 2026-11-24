import Foundation
import UIKit

/// Where a profile's Similar Bots / Similar Channels pane puts its Premium unlock panel (the "Show More" button and the
/// text under it) for an account without Premium, in the pane's coordinates.
public struct PeerInfoUnlockPanelLayout: Equatable {
    public let buttonFrame: CGRect
    public let textFrame: CGRect
    /// The panel's blurred background, from above the button down to the panel's bottom.
    public let backgroundFrame: CGRect
    /// How far the background reaches above the button.
    public let edgeEffectInset: CGFloat
    /// What the list keeps clear at its bottom, so that its last rows scroll out from under the panel.
    public let listBottomInset: CGFloat
}

/// The unlock panel of a pane of `size` whose rows start at `contentTopInset` (under the tabs), above a `bottomInset`
/// home indicator. `visibleHeight` is the screen bottom's y in the pane container's coordinates (negative while the
/// container is below the screen); `paneMinY` is the pane's y in the container (negative: the pane reaches up under
/// the navigation bar).
///
/// The panel keeps to the bottom of the screen, which moves within the pane as the profile scrolls (the pane reaches
/// below the screen until the profile is scrolled to it), but never below the pane's bottom, and never rises above the
/// rows: with only the tabs on screen it goes below the screen with the pane.
public func peerInfoUnlockPanelLayout(size: CGSize, paneMinY: CGFloat, contentTopInset: CGFloat, visibleHeight: CGFloat, bottomInset: CGFloat, sideInset: CGFloat, buttonSize: CGSize, textSize: CGSize) -> PeerInfoUnlockPanelLayout {
    let edgeEffectInset: CGFloat = 24.0
    let spacing: CGFloat = 13.0
    let buttonSideInset = sideInset + 30.0

    let panelHeight = edgeEffectInset + buttonSize.height + spacing + textSize.height + spacing + bottomInset
    let panelBottom = min(size.height, visibleHeight - paneMinY)
    let panelMinY = max(contentTopInset, panelBottom - panelHeight)

    let backgroundFrame = CGRect(x: 0.0, y: panelMinY, width: size.width, height: panelHeight)
    let buttonFrame = CGRect(origin: CGPoint(x: buttonSideInset, y: panelMinY + edgeEffectInset), size: buttonSize)
    let textFrame = CGRect(origin: CGPoint(x: floor((size.width - textSize.width) / 2.0), y: buttonFrame.maxY + spacing), size: textSize)
    return PeerInfoUnlockPanelLayout(buttonFrame: buttonFrame, textFrame: textFrame, backgroundFrame: backgroundFrame, edgeEffectInset: edgeEffectInset, listBottomInset: panelHeight)
}
