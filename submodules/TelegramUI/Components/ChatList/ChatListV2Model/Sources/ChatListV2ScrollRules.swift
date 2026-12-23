import Foundation
import CoreGraphics

/// The list's scroll position in the old screen's terms (`ListViewVisibleContentOffset`, reference section 7): the
/// distance of the first row's top from the resting top inset, negative when pulled down.
public enum ChatListV2ScrollOffset: Equatable {
    case known(CGFloat)
    /// The first row is not loaded: the list is scrolled past the header.
    case unknown
    /// There are no rows.
    case none
}

/// The header's scroll geometry (`ChatListNavigationBar`, `ChatListControllerNode`; reference sections 7 and 21).
public enum ChatListV2HeaderMetrics {
    /// The search field folds over offsets 0...54 (`ChatListNavigationBar.searchScrollHeight`).
    public static let searchFold: CGFloat = 54.0
    /// The expanded stories row (`ChatListNavigationBar.storiesScrollHeight`), also the pull's temporary inset.
    public static let storiesHeight: CGFloat = 96.0
    public static let storiesUnlock: CGFloat = -65.0
    public static let storiesRelock: CGFloat = -61.0
    /// A drag from the top that passes this turns the stories pull's inset on.
    public static let storiesPullOn: CGFloat = -1.0
    /// Scrolling past this turns it off.
    public static let storiesPullOff: CGFloat = 4.0
    /// Releases at most this fast (points per millisecond) inside the fold or the strip are stopped.
    public static let slowReleaseVelocity: CGFloat = 0.8
    public static let snapMidpoint: CGFloat = 27.0
    /// The list opens with the search field folded.
    public static let initialOffset: CGFloat = 54.0

    /// The offsets where the header's pose bends: a recording inserts a vertex where the content crosses one, so the
    /// header's linear keyframes stay on its pose between the flight's vertices.
    public static func kinks(allowsAvatarsExpansion: Bool) -> [CGFloat] {
        if allowsAvatarsExpansion {
            return [searchFold, 0.0, storiesRelock, storiesUnlock, -storiesHeight]
        } else {
            return [searchFold, 0.0]
        }
    }
}

/// The reference offset of a list whose first row's top is `insetEdgeOffset` above CoreList's top inset edge, which
/// the stories pull moves down by `storiesInset`. Known only while the first row is loaded.
public func chatListV2ReferenceOffset(insetEdgeOffset: CGFloat, firstRowLoaded: Bool, hasRows: Bool, storiesInset: CGFloat) -> ChatListV2ScrollOffset {
    if !hasRows {
        return .none
    }
    if !firstRowLoaded {
        return .unknown
    }
    return .known(insetEdgeOffset - storiesInset)
}

/// The offset the header is given (`ChatListControllerNode.updateNavigationScrolling`): clamped to the fold, with an
/// unknown or missing offset treated as fully scrolled.
public func chatListV2HeaderInput(_ offset: ChatListV2ScrollOffset) -> CGFloat {
    switch offset {
    case let .known(value):
        let clamped = min(value, ChatListV2HeaderMetrics.searchFold)
        if abs(clamped) < 0.1 {
            return 0.0
        }
        return clamped
    case .unknown, .none:
        return ChatListV2HeaderMetrics.searchFold
    }
}

/// Whether a release is stopped instead of flung (`ChatListControllerNode.shouldStopScrolling`): a slow release
/// inside the search fold or the open strip's range.
public func chatListV2ReleaseStops(offset: ChatListV2ScrollOffset, velocityPointsPerMs: CGFloat, storiesInset: CGFloat) -> Bool {
    if abs(velocityPointsPerMs) > ChatListV2HeaderMetrics.slowReleaseVelocity {
        return false
    }
    let clipped = chatListV2HeaderInput(offset)
    if clipped > 0.0 && clipped < ChatListV2HeaderMetrics.searchFold {
        return true
    }
    if clipped < 0.0 && clipped > -storiesInset {
        return true
    }
    return false
}

/// Where the list snaps when scrolling ends (`ChatListControllerNode.contentScrollingEnded`), or nil: the field to 0 or
/// 54 at the midpoint; the strip open when unlocked, else closed.
public func chatListV2SnapTarget(offset: ChatListV2ScrollOffset, storiesInset: CGFloat, storiesUnlocked: Bool) -> CGFloat? {
    let clipped = chatListV2HeaderInput(offset)
    if clipped > 0.0 && clipped < ChatListV2HeaderMetrics.searchFold {
        if clipped < ChatListV2HeaderMetrics.snapMidpoint {
            return 0.0
        } else {
            return ChatListV2HeaderMetrics.searchFold
        }
    }
    if clipped < 0.0 && clipped > -storiesInset {
        if storiesUnlocked {
            return -storiesInset
        } else {
            return 0.0
        }
    }
    return nil
}

/// The stories pull's temporary top inset (`ChatListControllerNode`'s `tempTopInset` and the list's
/// `startedScrollingAtUpperBound`): a drag from the top that passes −1 with stories shown makes the strip's 96 pt
/// scrollable, so the pull tracks the finger to −96; scrolling past +4 (or past the header) removes it.
public struct ChatListV2StoriesPull: Equatable {
    public private(set) var inset: CGFloat
    public private(set) var startedAtTop: Bool

    public init() {
        self.inset = 0.0
        self.startedAtTop = false
    }

    /// At the start of a drag (`didBeginInteractiveDragging`): the inset stays only for a pull that started at the top.
    public mutating func dragBegan(storiesShown: Bool) {
        if self.startedAtTop && storiesShown {
            self.inset = ChatListV2HeaderMetrics.storiesHeight
        } else {
            self.inset = 0.0
        }
    }

    /// The strip opened by the app (`scrollToStories`, CLCN:1986-2002), as a pull from the top opens it.
    public mutating func expand(storiesShown: Bool) {
        guard storiesShown else {
            return
        }
        self.startedAtTop = true
        self.inset = ChatListV2HeaderMetrics.storiesHeight
    }

    /// Stories vanished (CLC:2092-2094, `scrollToTopIfStoriesAreExpanded` CLCN:2666-2671): with the strip open (the list
    /// above its top) the pull ends and the list is to scroll to its top, which the result says. The next drag starts as a
    /// fresh one, as the old list's `startedScrollingAtUpperBound` is recomputed at every drag's start (CLN:3288-3297).
    public mutating func storiesVanished(offset: ChatListV2ScrollOffset) -> Bool {
        guard case let .known(value) = offset, value < 0.0 else {
            return false
        }
        self.inset = 0.0
        self.startedAtTop = false
        return true
    }

    /// At every offset change (`contentOffsetChanged`).
    public mutating func offsetChanged(_ offset: ChatListV2ScrollOffset, isTracking: Bool, storiesShown: Bool) {
        if isTracking && !self.startedAtTop && self.inset == 0.0 {
            if case let .known(value) = offset, value < ChatListV2HeaderMetrics.storiesPullOn, storiesShown {
                self.startedAtTop = true
                self.inset = ChatListV2HeaderMetrics.storiesHeight
            }
        }
        if self.startedAtTop && self.inset != 0.0 {
            switch offset {
            case let .known(value):
                if value > ChatListV2HeaderMetrics.storiesPullOff {
                    self.startedAtTop = false
                    self.inset = 0.0
                }
            case .unknown:
                self.startedAtTop = false
                self.inset = 0.0
            case .none:
                break
            }
        }
    }
}

/// Whether negative offsets open the stories strip (`updateNavigationScrolling`): for a drag that started at the top,
/// or while the strip is unlocked.
public func chatListV2AllowsAvatarsExpansion(startedAtTop: Bool, storiesUnlocked: Bool) -> Bool {
    return startedAtTop || storiesUnlocked
}

/// The offset at which the first row stays through a data pass, or nil. CoreList pins index 0 only at its min edge
/// (offset 0), but the list rests at 54 with the field folded; resting anywhere in the fold, the first row keeps its
/// place, so a chat moving to the top is seen arriving, as `ListViewImpl` showed it. Never while the list moves.
public func chatListV2RestPin(offset: ChatListV2ScrollOffset, isMoving: Bool) -> CGFloat? {
    if isMoving {
        return nil
    }
    guard case let .known(value) = offset else {
        return nil
    }
    if value > 0.0 && value <= ChatListV2HeaderMetrics.searchFold + 0.5 {
        return value
    }
    return nil
}
