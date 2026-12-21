import Foundation
import UIKit
import ComponentFlow

/// One placement of the emoji/sticker grid: an `ItemLayout` and the layers and views placed for it.
///
/// `EmojiPagerContentComponent.View.updateVisibleItems(pass:…)` places items into a pass's containers. The resting
/// grid is one pass (`View.restingPass`), whose containers are the view's own: the scroll view (content
/// coordinates), the mirror scroll view's layer (the tint twin) and the placeholders container. A pinch zoom adds a
/// second pass for the neighbouring level, with containers of its own.
///
/// Shared state (the active pack, fading masks, top-panel separator, accessibility, shimmer, search header, scroll
/// indicators, empty-state views) is not here: only the resting pass drives it.
final class EmojiPagerGridPass {
    /// Item, border and selection layers; content coordinates.
    let containerLayer: CALayer
    /// Group headers, premium and expand buttons; content coordinates.
    let containerView: UIView
    /// The tint twins of `containerLayer`'s and `containerView`'s content.
    let tintContainerLayer: CALayer
    /// Item placeholders and fill placeholders.
    let placeholdersContainerView: UIView

    var itemLayout: EmojiPagerContentComponent.View.ItemLayout?
    /// When set, new item layers register at this playback size (points) instead of their group layout's
    /// `playbackItemSize`, so two passes can share decodes.
    var itemPixelSize: CGFloat?
    /// During a pinch zoom: content (in this pass's coordinates) placed besides its viewport, what the pass shows
    /// while scaled down (`EmojiPagerZoomController`'s bind). Nil at rest.
    var zoomBoundRect: CGRect?
    /// Item layers at the pass's own size waiting for their first frame, each to replace the layer of its key
    /// that was made at another size (`itemPixelSize` of a zoom) or `contentScale` (another level).
    var pendingItemLayers: [EmojiKeyboardItemLayer.Key: EmojiKeyboardItemLayer] = [:]

    var visibleItemLayers: [EmojiKeyboardItemLayer.Key: EmojiKeyboardItemLayer] = [:]
    var visibleItemPlaceholderViews: [EmojiKeyboardItemLayer.Key: EmojiPagerContentComponent.View.ItemPlaceholderView] = [:]
    var visibleItemSelectionLayers: [EmojiKeyboardItemLayer.Key: EmojiPagerContentComponent.View.ItemSelectionLayer] = [:]
    var visibleFillPlaceholdersViews: [Int: EmojiPagerContentComponent.View.ItemPlaceholderView] = [:]
    var visibleGroupHeaders: [AnyHashable: GroupHeaderLayer] = [:]
    var visibleGroupBorders: [AnyHashable: EmojiPagerContentComponent.View.GroupBorderLayer] = [:]
    var visibleGroupPremiumButtons: [AnyHashable: ComponentView<Empty>] = [:]
    var visibleGroupExpandActionButtons: [AnyHashable: GroupExpandActionButton] = [:]

    init(containerLayer: CALayer, containerView: UIView, tintContainerLayer: CALayer, placeholdersContainerView: UIView) {
        self.containerLayer = containerLayer
        self.containerView = containerView
        self.tintContainerLayer = tintContainerLayer
        self.placeholdersContainerView = placeholdersContainerView
    }

    /// Removes every layer and view this pass placed (with their tint twins), at once. The containers stay.
    func removeAll() {
        for (_, itemLayer) in self.visibleItemLayers {
            itemLayer.setIsInHierarchy(false)
            itemLayer.underlyingContentLayer?.removeFromSuperlayer()
            itemLayer.tintContentLayer?.removeFromSuperlayer()
            itemLayer.removeFromSuperlayer()
        }
        self.visibleItemLayers.removeAll()
        self.pendingItemLayers.removeAll()

        for (_, view) in self.visibleItemPlaceholderViews {
            view.removeFromSuperview()
        }
        self.visibleItemPlaceholderViews.removeAll()

        for (_, layer) in self.visibleItemSelectionLayers {
            layer.removeFromSuperlayer()
            layer.tintContainerLayer.removeFromSuperlayer()
        }
        self.visibleItemSelectionLayers.removeAll()

        for (_, view) in self.visibleFillPlaceholdersViews {
            view.removeFromSuperview()
        }
        self.visibleFillPlaceholdersViews.removeAll()

        for (_, view) in self.visibleGroupHeaders {
            view.removeFromSuperview()
            view.tintContentLayer.removeFromSuperlayer()
        }
        self.visibleGroupHeaders.removeAll()

        for (_, layer) in self.visibleGroupBorders {
            layer.removeFromSuperlayer()
            layer.tintContainerLayer.removeFromSuperlayer()
        }
        self.visibleGroupBorders.removeAll()

        for (_, button) in self.visibleGroupPremiumButtons {
            button.view?.removeFromSuperview()
        }
        self.visibleGroupPremiumButtons.removeAll()

        for (_, button) in self.visibleGroupExpandActionButtons {
            button.removeFromSuperview()
            button.tintContainerLayer.removeFromSuperlayer()
        }
        self.visibleGroupExpandActionButtons.removeAll()
    }
}
