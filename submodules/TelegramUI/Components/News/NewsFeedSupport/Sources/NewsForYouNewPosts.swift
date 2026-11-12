import Foundation
import CoreGraphics

/// The posts an open's refresh put above For you's rows that the user has not scrolled to yet: the New posts pill
/// counts the ones above the screen, as Added's counts unread posts above it. For you has no read state, so "seen"
/// follows Added's reading instead: a post whole on screen is seen, and so is every new post below it (Added marks
/// read up to the newest post wholly on screen). A post seen stays seen, so scrolling back down never counts it again.
public struct NewsForYouNewPosts: Equatable {
    public private(set) var unseen = Set<AnyHashable>()

    public init() {
    }

    public mutating func add(_ keys: [AnyHashable]) {
        self.unseen.formUnion(keys)
    }

    public mutating func removeAll() {
        self.unseen.removeAll()
    }

    /// `identities`: the list's rows in order; `rows`: the loaded rows' frames, in the list's coordinates. What is left
    /// is the posts above the topmost row whole on screen. A post that is no row (hidden, or its channel's) goes too:
    /// kept, it would hold the pill's count at nothing while still counting as unseen.
    public mutating func noteVisible(identities: [AnyHashable], rows: [(index: Int, frame: CGRect)], viewport: CGRect) {
        guard !self.unseen.isEmpty else {
            return
        }
        if let first = rows.first(where: { $0.index == 0 }), first.frame.minY >= viewport.minY - 0.5 {
            // The list's top is on screen: every post is on screen or below it, the first one too however tall (no row
            // above it could be whole on screen first).
            self.unseen.removeAll()
            return
        }
        if let topmost = newsTopmostWholeRowIndex(rows: rows, viewport: viewport) {
            self.unseen.formIntersection(identities.prefix(topmost))
        } else {
            // No row is whole on screen (one taller than it): nothing more is seen.
            self.unseen.formIntersection(identities)
        }
    }

    /// The unseen posts above the first row on screen (one cut by the top edge is on screen).
    public func countAbove(identities: [AnyHashable], rows: [(index: Int, frame: CGRect)], viewport: CGRect) -> Int {
        guard !self.unseen.isEmpty, let firstVisible = rows.first(where: { $0.frame.maxY > viewport.minY + 1.0 }) else {
            return 0
        }
        var count = 0
        for identity in identities.prefix(firstVisible.index) where self.unseen.contains(identity) {
            count += 1
        }
        return count
    }
}

/// The topmost row lying entirely inside `viewport` (0.5 pt tolerance), as `newsNewestFullyVisiblePosition` reads.
func newsTopmostWholeRowIndex(rows: [(index: Int, frame: CGRect)], viewport: CGRect) -> Int? {
    let bounds = viewport.insetBy(dx: -0.5, dy: -0.5)
    var result: Int?
    for row in rows where bounds.contains(row.frame) {
        if let current = result, current <= row.index {
            continue
        }
        result = row.index
    }
    return result
}
