import Foundation
import UIKit

/// A text item of a V1 Instant View layout that in-article search looks in, with what is needed to place it on the page.
public struct InstantPageSearchableTextItem {
    public enum Container {
        /// The text item is itself an item of its list.
        case none
        /// The text item is drawn inside a horizontally scrollable item (a table cell, preformatted text), at
        /// `textItem.frame.origin + offset` in the scrollable item's content.
        case scrollable(InstantPageScrollableItem, offset: CGPoint)
        /// The text item is the title of a details block, drawn at `textItem.frame.origin` in the block. A title shows
        /// while its block is collapsed, so the block is not in `detailsPath`.
        case detailsTitle(InstantPageDetailsItem)
    }

    public let textItem: InstantPageTextItem
    public let container: Container
    /// The details blocks the text is inside, outermost first: each must be expanded for the text to show.
    public let detailsPath: [InstantPageDetailsItem]
}

/// Every text item in `items` in page order, descending into scrollable items and details blocks.
public func instantPageSearchableTextItems(_ items: [InstantPageItem]) -> [InstantPageSearchableTextItem] {
    var result: [InstantPageSearchableTextItem] = []
    collectInstantPageSearchableTextItems(items, detailsPath: [], result: &result)
    return result
}

private func collectInstantPageSearchableTextItems(_ items: [InstantPageItem], detailsPath: [InstantPageDetailsItem], result: inout [InstantPageSearchableTextItem]) {
    for item in items {
        if let item = item as? InstantPageTextItem {
            result.append(InstantPageSearchableTextItem(textItem: item, container: .none, detailsPath: detailsPath))
        } else if let item = item as? InstantPageScrollableItem {
            for (textItem, offset) in item.textItemsWithOffsets() {
                result.append(InstantPageSearchableTextItem(textItem: textItem, container: .scrollable(item, offset: offset), detailsPath: detailsPath))
            }
        } else if let item = item as? InstantPageDetailsItem {
            for case let textItem as InstantPageTextItem in item.titleItems {
                result.append(InstantPageSearchableTextItem(textItem: textItem, container: .detailsTitle(item), detailsPath: detailsPath))
            }
            collectInstantPageSearchableTextItems(item.items, detailsPath: detailsPath + [item], result: &result)
        }
    }
}

/// Maps characters that search treats as equal to one representative, keeping UTF-16 offsets: Russian "ё" matches "е".
private func instantPageSearchFolded(_ string: String) -> String {
    return string.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е")
}

/// The ranges of `query` in `text` within `range` (the whole text when nil), case-insensitive, without overlaps, in order.
/// An empty or whitespace-only query matches nothing.
public func instantPageTextSearchRanges(query: String, in text: String, range: NSRange? = nil) -> [NSRange] {
    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return []
    }
    let foldedText = instantPageSearchFolded(text) as NSString
    let foldedQuery = instantPageSearchFolded(query)
    var searchRange = range ?? NSRange(location: 0, length: foldedText.length)
    searchRange = NSIntersectionRange(searchRange, NSRange(location: 0, length: foldedText.length))

    var result: [NSRange] = []
    while searchRange.length > 0 {
        let found = foldedText.range(of: foldedQuery, options: [.caseInsensitive], range: searchRange)
        if found.location == NSNotFound || found.length == 0 {
            break
        }
        result.append(found)
        searchRange = NSRange(location: found.upperBound, length: searchRange.upperBound - found.upperBound)
    }
    return result
}

public extension InstantPageTextItem {
    /// The range of `attributedString` that the item's lines display.
    var displayedRange: NSRange {
        guard let first = self.lines.first, let last = self.lines.last else {
            return NSRange(location: 0, length: 0)
        }
        return NSRange(location: first.range.location, length: last.range.upperBound - first.range.location)
    }
}
