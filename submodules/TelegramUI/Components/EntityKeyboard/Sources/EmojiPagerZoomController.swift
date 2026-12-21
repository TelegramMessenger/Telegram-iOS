import Foundation

/// What the emoji/sticker grid's zoom needs from `EmojiPagerContentComponent.View`: `MediaPanelZoomHost` over
/// `EmojiPagerGridPass`es.
protocol EmojiPagerZoomHost: MediaPanelZoomHost where Pass == EmojiPagerGridPass {
}

/// Pinch to zoom in the emoji/sticker grid: the shared `MediaPanelZoomController` (the controller Task 8 built here,
/// moved there unchanged so the GIF grid drives the same one) over the grid's passes.
typealias EmojiPagerZoomController<Host: EmojiPagerZoomHost> = MediaPanelZoomController<Host>

extension EmojiPagerGridPass: MediaPanelZoomPass {
}
