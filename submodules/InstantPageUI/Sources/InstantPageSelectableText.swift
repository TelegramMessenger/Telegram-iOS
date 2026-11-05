import Foundation
import UIKit

/// A page's selectable text in reading order, each item at the origin it is drawn at in the space `effectiveFrame`
/// measures: what one range selection across the page spans (`InstantPageMultiTextAdapter` over it, driven by
/// `TextSelectionNode`). Covers what the hosts' `textItemAtLocation` hit-tests: top-level text, a scrollable block's
/// text (a table's cells, a wide paragraph) shifted by its horizontal scroll, and a details block's title and, while it
/// is expanded, its content. A details block whose node is not loaded contributes nothing.
public func instantPageSelectableTextEntries(
    items: [InstantPageItem],
    effectiveFrame: (InstantPageItem) -> CGRect,
    scrollableContentOffset: (InstantPageScrollableItem) -> CGPoint,
    detailsNode: (InstantPageDetailsItem) -> InstantPageDetailsNode?
) -> [InstantPageMultiTextAdapter.Entry] {
    var result: [InstantPageMultiTextAdapter.Entry] = []
    func append(_ item: InstantPageTextItem, _ origin: CGPoint) {
        if item.selectable && !item.attributedString.string.isEmpty {
            result.append(InstantPageMultiTextAdapter.Entry(item: item, frameOrigin: origin))
        }
    }
    for item in items {
        let frame = effectiveFrame(item)
        if let item = item as? InstantPageTextItem {
            append(item, frame.origin)
        } else if let item = item as? InstantPageScrollableItem {
            let contentOffset = scrollableContentOffset(item)
            for (textItem, origin) in item.selectableTextItems() {
                append(textItem, CGPoint(x: frame.minX + origin.x - contentOffset.x, y: frame.minY + origin.y))
            }
        } else if let item = item as? InstantPageDetailsItem, let node = detailsNode(item) {
            for entry in node.selectableTextEntries() {
                append(entry.item, CGPoint(x: frame.minX + entry.frameOrigin.x, y: frame.minY + entry.frameOrigin.y))
            }
        }
    }
    return result
}
