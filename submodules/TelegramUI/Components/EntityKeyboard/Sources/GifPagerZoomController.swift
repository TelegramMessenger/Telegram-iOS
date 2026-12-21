import Foundation
import UIKit
import TelegramCore

/// What the GIF grid's zoom needs from `GifPagerContentComponent.View`: `MediaPanelZoomHost` over `GifPagerGridPass`es.
/// There is no pixel-size rule (a GIF layer decodes at the file's size; two layers of one file share a decode in
/// `BatchVideoRenderingContext`), so `playbackItemSize` and `itemPixelSize` carry nothing.
protocol GifPagerZoomHost: MediaPanelZoomHost where Pass == GifPagerGridPass {
}

/// Pinch to zoom in the GIF grid: the shared `MediaPanelZoomController` over the grid's passes, as the emoji/sticker
/// grid's `EmojiPagerZoomController`.
typealias GifPagerZoomController<Host: GifPagerZoomHost> = MediaPanelZoomController<Host>

/// What a GIF grid zoom lays its passes out for. An update that changes any of it finishes a running zoom before it
/// applies (MediaGrid's `endInteraction` before `reloadData`), so the landed pass is laid out against the content it
/// was built for.
struct GifPagerZoomContent: Equatable {
    var itemIds: [EngineMedia.Id]
    var isLoading: Bool
    var loadMoreToken: String?
    var isSearch: Bool
    var size: CGSize
    var insets: UIEdgeInsets
}

extension MediaPanelZoomController where Host: GifPagerZoomHost {
    /// Called by an update before its content applies: a zoom laid out for `previous` lands at once (on its settle's
    /// destination, or the nearer level) when `next` differs. The rest of a tracking gesture is ignored.
    func prepareForUpdate(from previous: GifPagerZoomContent?, to next: GifPagerZoomContent) {
        guard self.isZooming else {
            return
        }
        if previous != next {
            self.finish()
        }
    }
}
