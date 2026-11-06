import Foundation
import UIKit

/// A page's selectable text in reading order, each item at the origin it is drawn at in the space `effectiveFrame`
/// measures: what one range selection across the page spans (`InstantPageMultiTextAdapter` over it, driven by
/// `TextSelectionNode`). Covers what the hosts' `textItemAtLocation` hit-tests: top-level text, a scrollable block's
/// text (a table's cells, a wide paragraph) shifted by its horizontal scroll, and a details block's title and, while it
/// is expanded, its content. A details block whose node is not loaded (off screen) is read from its layout, with the
/// details nested in it as they start out.
public func instantPageSelectableTextEntries(
    items: [InstantPageItem],
    effectiveFrame: (InstantPageItem) -> CGRect,
    scrollableContentOffset: (InstantPageScrollableItem) -> CGPoint,
    detailsNode: (InstantPageDetailsItem) -> InstantPageDetailsNode?,
    isDetailsExpanded: (InstantPageDetailsItem) -> Bool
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
            // `textItemsWithOffsets` gives where each text item's frame is drawn from, as the search reads it.
            for (textItem, offset) in item.textItemsWithOffsets() {
                append(textItem, CGPoint(x: frame.minX + offset.x + textItem.frame.minX - contentOffset.x, y: frame.minY + offset.y + textItem.frame.minY))
            }
        } else if let item = item as? InstantPageDetailsItem {
            if let node = detailsNode(item) {
                for entry in node.selectableTextEntries() {
                    append(entry.item, CGPoint(x: frame.minX + entry.frameOrigin.x, y: frame.minY + entry.frameOrigin.y))
                }
            } else {
                // As `InstantPageDetailsNode` lays it out: the title at the top, the content below `titleHeight`.
                for case let titleItem as InstantPageTextItem in item.titleItems {
                    append(titleItem, CGPoint(x: frame.minX + titleItem.frame.minX, y: frame.minY + titleItem.frame.minY))
                }
                if isDetailsExpanded(item) {
                    let content = instantPageSelectableTextEntries(
                        items: item.items,
                        effectiveFrame: { instantPageInitialEffectiveFrame($0, in: item.items) },
                        scrollableContentOffset: { instantPageScrollableInitialContentOffset($0) },
                        detailsNode: { _ in nil },
                        isDetailsExpanded: { $0.initiallyExpanded }
                    )
                    for entry in content {
                        append(entry.item, CGPoint(x: frame.minX + entry.frameOrigin.x, y: frame.minY + item.titleHeight + entry.frameOrigin.y))
                    }
                }
            }
        }
    }
    return result
}

/// An item's frame with the details blocks above it as they start out (`initiallyExpanded`), as
/// `InstantPageContentNode.effectiveFrameForItem` places it before any is toggled.
private func instantPageInitialEffectiveFrame(_ item: InstantPageItem, in items: [InstantPageItem]) -> CGRect {
    var origin = item.frame.origin
    for case let details as InstantPageDetailsItem in items where !details.initiallyExpanded {
        if item.frame.minY >= details.frame.maxY {
            origin.y += details.titleHeight - details.frame.height
        }
    }
    return CGRect(origin: origin, size: item.frame.size)
}
