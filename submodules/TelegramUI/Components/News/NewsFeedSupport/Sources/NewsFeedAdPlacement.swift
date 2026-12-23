import Foundation

/// Where a feed's answer puts its ads (`messages.sponsoredMessages`, layer 236): the first after `firstAfterPosts`
/// posts, then one every `postsBetween` posts.
public struct NewsAdSlots: Equatable {
    /// At least 1 (no ad above the first post); nil: no ads.
    public let firstAfterPosts: Int?
    /// At least 1; nil: one ad only.
    public let postsBetween: Int?

    /// A missing `first_after_posts` is `posts_between`; with neither there are no ads.
    public init(firstAfterPosts: Int32?, postsBetween: Int32?) {
        let between = postsBetween.map { max(1, Int($0)) }
        self.postsBetween = between
        if let first = firstAfterPosts.map({ Int($0) }) ?? between {
            self.firstAfterPosts = max(1, first)
        } else {
            self.firstAfterPosts = nil
        }
    }
}

/// The post a shown ad follows, and the post above that one, where the ad moves if its own post leaves the rows.
public struct NewsShownAdAnchor: Equatable {
    public var post: AnyHashable
    public var postAbove: AnyHashable?

    public init(post: AnyHashable, postAbove: AnyHashable?) {
        self.post = post
        self.postAbove = postAbove
    }
}

/// An ad after the post at `afterPost` (an index into the list's posts, post rows only).
public struct NewsAdPlacement: Equatable {
    public let ad: Data
    public let afterPost: Int

    public init(ad: Data, afterPost: Int) {
        self.ad = ad
        self.afterPost = afterPost
    }
}

/// The ads' places among a list's posts (`posts`, the post rows' identities in order), sorted by post, one ad per post
/// (the design of 2026-11-30, "Placement"):
/// - an ad the user has seen (`shown`) keeps its post, or the post above it once its own leaves, whatever the answer;
/// - the answer's other ads (`answer`, its order) fill the slots counted from the top, skipping a slot that has an ad or
///   lies within `postsBetween` posts of a shown one (with one ad only, a shown ad takes it); a slot past the last post
///   is not filled.
public func newsAdPlacements(posts: [AnyHashable], answer: [Data], slots: NewsAdSlots, shown: [Data: NewsShownAdAnchor]) -> [NewsAdPlacement] {
    var postIndex: [AnyHashable: Int] = [:]
    for (index, post) in posts.enumerated() where postIndex[post] == nil {
        postIndex[post] = index
    }
    var adAtPost: [Int: Data] = [:]
    // By post, then by id, so the order never depends on the dictionary's.
    func isBefore(_ lhs: (Data, Int), _ rhs: (Data, Int)) -> Bool {
        if lhs.1 != rhs.1 {
            return lhs.1 < rhs.1
        }
        return lhs.0.lexicographicallyPrecedes(rhs.0)
    }
    // Shown ads on their own posts first, so an ad whose post left never takes the post another keeps.
    let onOwnPost = shown.compactMap { id, anchor -> (Data, Int)? in
        return postIndex[anchor.post].map { (id, $0) }
    }.sorted(by: isBefore)
    for (id, index) in onOwnPost where adAtPost[index] == nil {
        adAtPost[index] = id
    }
    let onPostAbove = shown.compactMap { id, anchor -> (Data, Int)? in
        guard postIndex[anchor.post] == nil, let above = anchor.postAbove else {
            return nil
        }
        return postIndex[above].map { (id, $0) }
    }.sorted(by: isBefore)
    for (id, index) in onPostAbove where adAtPost[index] == nil {
        adAtPost[index] = id
    }
    let shownIndices = Array(adAtPost.keys)

    if let first = slots.firstAfterPosts {
        var seen = Set(shown.keys)
        var pending = answer.filter { seen.insert($0).inserted }
        var slot = first - 1
        while slot < posts.count, !pending.isEmpty {
            let isFarFromShown: Bool
            if let between = slots.postsBetween {
                isFarFromShown = shownIndices.allSatisfy { abs($0 - slot) >= between }
            } else {
                isFarFromShown = shownIndices.isEmpty
            }
            if adAtPost[slot] == nil, isFarFromShown {
                adAtPost[slot] = pending.removeFirst()
            }
            guard let between = slots.postsBetween else {
                break
            }
            slot += between
        }
    }
    return adAtPost.map { NewsAdPlacement(ad: $0.value, afterPost: $0.key) }.sorted(by: { $0.afterPost < $1.afterPost })
}

/// The anchors of the shown ads (`shown`) as `placements` placed them: their posts and the posts above, kept current
/// so an ad whose post leaves moves to the post now above it.
public func newsShownAdAnchors(placements: [NewsAdPlacement], posts: [AnyHashable], shown: Set<Data>) -> [Data: NewsShownAdAnchor] {
    var result: [Data: NewsShownAdAnchor] = [:]
    for placement in placements where shown.contains(placement.ad) && placement.afterPost < posts.count {
        result[placement.ad] = NewsShownAdAnchor(post: posts[placement.afterPost], postAbove: placement.afterPost > 0 ? posts[placement.afterPost - 1] : nil)
    }
    return result
}
