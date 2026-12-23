import Foundation

/// The stories strip's peers in order (CLC:2056-2079): the server's order, or, while stories opened from the expanded
/// strip are viewed (`keepsFixedOrder`), the fixed order's peers that are still there, then the new ones in the server's
/// order.
public func chatListV2OrderedStoryPeers<Id: Hashable>(raw: [Id], fixed: [Id], keepsFixedOrder: Bool) -> [Id] {
    var result: [Id] = []
    var seen = Set<Id>()
    if keepsFixedOrder {
        let present = Set(raw)
        for id in fixed where present.contains(id) && !seen.contains(id) {
            result.append(id)
            seen.insert(id)
        }
    }
    for id in raw where !seen.contains(id) {
        result.append(id)
        seen.insert(id)
    }
    return result
}
