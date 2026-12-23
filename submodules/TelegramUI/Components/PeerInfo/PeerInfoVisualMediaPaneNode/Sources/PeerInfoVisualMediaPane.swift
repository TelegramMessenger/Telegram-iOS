import Foundation
import AsyncDisplayKit
import TelegramCore
import PeerInfoPaneNode

public protocol PeerInfoVisualMediaPane: PeerInfoPaneNode {
    var contentType: PeerInfoVisualMediaPaneNode.ContentType { get }
    var calendarSource: SparseMessageCalendar? { get }
    var openCurrentDate: (() -> Void)? { get set }
    var paneDidScroll: (() -> Void)? { get set }
    func updateContentType(contentType: PeerInfoVisualMediaPaneNode.ContentType)
    func currentTopTimestamp() -> Int32?
    func scrollToItem(index: Int)
    func brieflyDisableTouchActions()
    func canZoom(isZoomIn: Bool) -> Bool
    func zoom(isZoomIn: Bool)
}

/// The SparseItemGrid pane (the photo/video grid on the shared-media-grid killswitch, and the lists) has no zoom (the
/// user's call, 2026-11-16): menus offer none for it.
extension PeerInfoVisualMediaPaneNode: PeerInfoVisualMediaPane {
    public func canZoom(isZoomIn: Bool) -> Bool {
        return false
    }

    public func zoom(isZoomIn: Bool) {
    }
}
