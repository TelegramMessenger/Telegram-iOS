import Foundation
import UIKit

/// Turns UIKit's automatic scroll edge effects (iOS 26) off on a scroll view nested in page or message content: a table,
/// a scrollable formula, a slideshow. Such a scroll view moves with the content around it, and where it passes under a
/// bar's glass (a chat's navigation bar, the News header, the tab bar) UIKit draws a soft blur at its edges that rides
/// with it, a haze at a position in the list. The content draws its own edges, as the app's helper scroll views do
/// (`ScrollToTopView`, `NavigationModalContainer`, the News feed's gallery strip).
func instantPageHideAutomaticEdgeEffects(_ scrollView: UIScrollView) {
    if #available(iOS 26.0, *) {
        scrollView.topEdgeEffect.isHidden = true
        scrollView.bottomEdgeEffect.isHidden = true
        scrollView.leftEdgeEffect.isHidden = true
        scrollView.rightEdgeEffect.isHidden = true
    }
}
