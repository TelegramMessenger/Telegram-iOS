import Foundation

/// The callbacks of `object` (its stored optional closures) that are still nil, by property name in declaration order,
/// except those in `exempt`. A page's interaction host forwards each row and notice action to such a callback, which the
/// screen assigns (`ChatListV2Screen.setupPageHost`); one left nil is a tap that does nothing, as the mini app's OPEN
/// button and five header notices were in chat list v2's first version (#328). Reads stored properties only (`Mirror`).
public func chatListV2UnassignedCallbacks(of object: Any, exempt: Set<String> = Set()) -> [String] {
    var result: [String] = []
    for child in Mirror(reflecting: object).children {
        guard let label = child.label, !exempt.contains(label) else {
            continue
        }
        let value = Mirror(reflecting: child.value)
        guard value.displayStyle == .optional, value.children.isEmpty else {
            continue
        }
        // `Optional<(…) -> …>`: a function type's name is the only way to tell a closure from another optional.
        if String(describing: type(of: child.value)).contains("->") {
            result.append(label)
        }
    }
    return result
}
