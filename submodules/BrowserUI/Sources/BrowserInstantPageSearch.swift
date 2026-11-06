import Foundation
import UIKit
import AsyncDisplayKit
import Display
import InstantPageUI

/// In-article search of an Instant View page: the matches of the current query and the nodes highlighting them.
final class BrowserInstantPageSearchState {
    struct Match {
        let entry: InstantPageSearchableTextItem
        /// The match's rects, one per line, relative to the text item's frame origin.
        let localRects: [CGRect]
    }

    let query: String
    var matches: [Match]
    var currentIndex: Int
    /// Highlights of the matches near the visible area, by match index.
    var highlightNodes: [Int: LinkHighlightingNode] = [:]

    init(query: String, matches: [Match], currentIndex: Int) {
        self.query = query
        self.matches = matches
        self.currentIndex = currentIndex
    }
}

private let searchResultColor = UIColor(rgb: 0xffd60a, alpha: 0.4)
private let currentSearchResultColor = UIColor(rgb: 0xff9500, alpha: 0.6)

extension BrowserInstantPageContent {
    /// Searches the page for `query`, makes the first match current and scrolls to it. Returns the number of matches.
    func updateSearch(query: String?) -> Int {
        self.removeSearchHighlights()
        self.searchState = nil

        guard let query, let items = self.currentLayout?.items else {
            return 0
        }
        let matches = searchMatches(query: query, items: items)
        if matches.isEmpty {
            return 0
        }
        self.searchState = BrowserInstantPageSearchState(query: query, matches: matches, currentIndex: 0)
        // The keyboard is up while the query is typed.
        self.scrollToCurrentSearchResult(keyboardVisible: true)
        self.updateSearchHighlights()
        return matches.count
    }

    /// Moves the current match by `offset`, wrapping around, and scrolls to it. Returns the new index and the match count.
    func moveToSearchResult(offset: Int) -> (Int, Int) {
        guard let searchState = self.searchState, !searchState.matches.isEmpty else {
            return (0, 0)
        }
        let count = searchState.matches.count
        searchState.currentIndex = ((searchState.currentIndex + offset) % count + count) % count
        self.scrollToCurrentSearchResult(keyboardVisible: false)
        self.updateSearchHighlights()
        return (searchState.currentIndex, count)
    }

    /// A new page layout has new text items: searches it again, keeping the current match where it can.
    func updateSearchAfterPageLayout() {
        guard let searchState = self.searchState, let items = self.currentLayout?.items else {
            return
        }
        self.removeSearchHighlights()
        searchState.matches = searchMatches(query: searchState.query, items: items)
        searchState.currentIndex = max(0, min(searchState.currentIndex, searchState.matches.count - 1))
    }

    /// Places highlights on the matches near the visible area, the current one in its own color.
    func updateSearchHighlights() {
        guard let searchState = self.searchState else {
            return
        }
        let bounds = self.scrollNode.view.bounds
        let visibleBounds = bounds.insetBy(dx: 0.0, dy: -bounds.height * 0.5)

        var visibleIndices = Set<Int>()
        for index in 0 ..< searchState.matches.count {
            guard let rects = self.pageRects(for: searchState.matches[index]), let union = unionRect(rects), union.intersects(visibleBounds) else {
                continue
            }
            visibleIndices.insert(index)

            let node: LinkHighlightingNode
            if let current = searchState.highlightNodes[index] {
                node = current
            } else {
                node = LinkHighlightingNode(color: searchResultColor)
                node.isUserInteractionEnabled = false
                searchState.highlightNodes[index] = node
                self.scrollNode.addSubnode(node)
            }
            node.frame = union
            node.updateRects(rects.map { $0.offsetBy(dx: -union.minX, dy: -union.minY) }, color: index == searchState.currentIndex ? currentSearchResultColor : searchResultColor)
        }
        for (index, node) in searchState.highlightNodes where !visibleIndices.contains(index) {
            node.removeFromSupernode()
            searchState.highlightNodes.removeValue(forKey: index)
        }

        // A table or preformatted block scrolls sideways on its own; its highlights follow it.
        for node in self.visibleItemsWithNodes.values {
            self.observeSearchScrollableNodes(in: node)
        }
    }

    private func removeSearchHighlights() {
        guard let searchState = self.searchState else {
            return
        }
        for node in searchState.highlightNodes.values {
            node.removeFromSupernode()
        }
        searchState.highlightNodes.removeAll()
    }

    private func observeSearchScrollableNodes(in node: InstantPageNode) {
        if let node = node as? InstantPageScrollableNode {
            if node.contentOffsetUpdated == nil {
                node.contentOffsetUpdated = { [weak self] in
                    self?.updateSearchHighlights()
                }
            }
        } else if let node = node as? InstantPageDetailsNode {
            for child in node.contentNode.visibleItemsWithNodes.values {
                self.observeSearchScrollableNodes(in: child)
            }
        }
    }

    private func scrollToCurrentSearchResult(keyboardVisible: Bool) {
        guard let searchState = self.searchState, searchState.currentIndex < searchState.matches.count else {
            return
        }
        let match = searchState.matches[searchState.currentIndex]
        guard let rect = self.revealSearchMatch(match) else {
            return
        }
        // Expanding details blocks changes the content size.
        let scrollView = self.scrollNode.view
        let minOffsetY = -scrollView.contentInset.top
        let maxOffsetY = max(minOffsetY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        
        let margin: CGFloat = 16.0
        let visibleMinY = scrollView.contentOffset.y + scrollView.contentInset.top + margin
        var visibleHeight = scrollView.bounds.height - scrollView.contentInset.top - scrollView.contentInset.bottom - margin * 2.0
        if keyboardVisible {
            // The keyboard covers the lower part of the page, which this view is not told about.
            visibleHeight *= 0.4
        }
        if rect.minY < visibleMinY || rect.maxY > visibleMinY + visibleHeight {
            let targetY = rect.minY - scrollView.contentInset.top - margin - max(0.0, visibleHeight - rect.height) * 0.4
            scrollView.setContentOffset(CGPoint(x: 0.0, y: max(minOffsetY, min(maxOffsetY, targetY))), animated: true)
        }
    }

    /// Makes the nodes a match is drawn in exist and show it: expands the details blocks around it, outermost first, as
    /// following an anchor does, and scrolls a table or preformatted block sideways to it. Returns the match's bounds
    /// in the scroll node's coordinates.
    ///
    /// Details blocks and scrollable items have nodes only near the visible area, so wherever one is missing the page
    /// first jumps to where it is laid out.
    private func revealSearchMatch(_ match: BrowserInstantPageSearchState.Match) -> CGRect? {
        var containerOrigin = CGPoint()
        var parentNode: InstantPageDetailsNode?
        for details in match.entry.detailsPath {
            if let parentNode {
                if !(parentNode.contentNode.currentExpandedDetails?[details.index] ?? details.initiallyExpanded) {
                    parentNode.contentNode.updateDetailsExpanded(details.index, true, animated: false)
                }
            } else if !(self.currentExpandedDetails?[details.index] ?? details.initiallyExpanded) {
                self.updateDetailsExpanded(details.index, true, animated: false)
            }
            var detailsNode = self.searchDetailsNode(for: details, in: parentNode)
            if detailsNode == nil {
                self.jumpToSearchItem(details, in: parentNode, containerOrigin: containerOrigin)
                detailsNode = self.searchDetailsNode(for: details, in: parentNode)
            }
            guard let detailsNode else {
                return nil
            }
            detailsNode.setExpanded(true, animated: false)
            let frame = self.searchFrame(for: details, in: parentNode)
            containerOrigin = CGPoint(x: containerOrigin.x + frame.minX, y: containerOrigin.y + frame.minY)
            parentNode = detailsNode
        }
        
        if case let .scrollable(item, _) = match.entry.container {
            var scrollableNode = self.scrollableNode(for: item)
            if scrollableNode == nil {
                self.jumpToSearchItem(item, in: parentNode, containerOrigin: containerOrigin)
                scrollableNode = self.scrollableNode(for: item)
            }
            if let scrollableNode, let rects = self.pageRects(for: match, clipped: false), let rect = unionRect(rects) {
                scrollableNode.scrollRectToVisible(scrollableNode.view.convert(rect, from: self.scrollNode.view), animated: false)
            }
        }
        
        return self.pageRects(for: match, clipped: false).flatMap(unionRect)
    }
    
    private func searchDetailsNode(for details: InstantPageDetailsItem, in parentNode: InstantPageDetailsNode?) -> InstantPageDetailsNode? {
        if let parentNode {
            return parentNode.contentNode.nodeForDetailsItem(details)
        } else {
            return self.nodeForDetailsItem(details)
        }
    }
    
    /// Scrolls, without animation, to the top of `item` in the content of `parentNode` (the page when nil), whose
    /// content starts at `containerOrigin`, so that the nodes there are made.
    private func jumpToSearchItem(_ item: InstantPageItem, in parentNode: InstantPageDetailsNode?, containerOrigin: CGPoint) {
        let scrollView = self.scrollNode.view
        let minOffsetY = -scrollView.contentInset.top
        let maxOffsetY = max(minOffsetY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let frame = self.searchFrame(for: item, in: parentNode)
        scrollView.contentOffset = CGPoint(x: 0.0, y: max(minOffsetY, min(maxOffsetY, containerOrigin.y + frame.minY - scrollView.contentInset.top)))
        // An unchanged offset does not scroll, which is what lays the nodes out.
        self.updateVisibleItems(visibleBounds: scrollView.bounds)
    }
    
    /// A match's rects in the scroll node's coordinates, or nil when the match is not on screen (inside a collapsed
    /// details block, or one without a node). Unless `clipped` is false, rects are cut to the scrollable item they are in.
    private func pageRects(for match: BrowserInstantPageSearchState.Match, clipped: Bool = true) -> [CGRect]? {
        let entry = match.entry

        // Walk down the details blocks to the node whose content holds the text.
        var containerOrigin = CGPoint()
        var containerNode: InstantPageDetailsNode?
        for details in entry.detailsPath {
            let expanded: Bool
            let frame: CGRect
            let node: InstantPageDetailsNode?
            if let parentNode = containerNode {
                expanded = parentNode.contentNode.currentExpandedDetails?[details.index] ?? details.initiallyExpanded
                frame = parentNode.effectiveFrameForItem(details)
                node = parentNode.contentNode.nodeForDetailsItem(details)
            } else {
                expanded = self.currentExpandedDetails?[details.index] ?? details.initiallyExpanded
                frame = self.effectiveFrameForItem(details)
                node = self.nodeForDetailsItem(details)
            }
            guard expanded, let node else {
                return nil
            }
            containerOrigin = CGPoint(x: containerOrigin.x + frame.minX, y: containerOrigin.y + frame.minY)
            containerNode = node
        }

        let textOrigin: CGPoint
        var clipRect: CGRect?
        switch entry.container {
        case .none:
            let frame = self.searchFrame(for: entry.textItem, in: containerNode)
            textOrigin = CGPoint(x: containerOrigin.x + frame.minX, y: containerOrigin.y + frame.minY)
        case let .scrollable(item, offset):
            let frame = self.searchFrame(for: item, in: containerNode).offsetBy(dx: containerOrigin.x, dy: containerOrigin.y)
            let contentOffset = containerNode?.contentNode.scrollableContentOffset(item: item) ?? self.scrollableContentOffset(item: item)
            textOrigin = CGPoint(x: frame.minX + offset.x - contentOffset.x + entry.textItem.frame.minX, y: frame.minY + offset.y + entry.textItem.frame.minY)
            if clipped {
                clipRect = frame
            }
        case let .detailsTitle(details):
            let frame = self.searchFrame(for: details, in: containerNode)
            textOrigin = CGPoint(x: containerOrigin.x + frame.minX + entry.textItem.frame.minX, y: containerOrigin.y + frame.minY + entry.textItem.frame.minY)
        }

        var rects = match.localRects.map { $0.offsetBy(dx: textOrigin.x, dy: textOrigin.y) }
        if let clipRect {
            rects = rects.map { $0.intersection(clipRect) }.filter { !$0.isNull && !$0.isEmpty }
        }
        return rects.isEmpty ? nil : rects
    }

    private func searchFrame(for item: InstantPageItem, in containerNode: InstantPageDetailsNode?) -> CGRect {
        if let containerNode {
            return containerNode.effectiveFrameForItem(item)
        } else {
            return self.effectiveFrameForItem(item)
        }
    }

    private func scrollableNode(for item: InstantPageScrollableItem) -> InstantPageScrollableNode? {
        for node in self.visibleItemsWithNodes.values {
            if let result = findScrollableNode(for: item, in: node) {
                return result
            }
        }
        return nil
    }
}

private func findScrollableNode(for item: InstantPageScrollableItem, in node: InstantPageNode) -> InstantPageScrollableNode? {
    if let node = node as? InstantPageScrollableNode {
        return node.item === item ? node : nil
    } else if let node = node as? InstantPageDetailsNode {
        for child in node.contentNode.visibleItemsWithNodes.values {
            if let result = findScrollableNode(for: item, in: child) {
                return result
            }
        }
    }
    return nil
}

private func searchMatches(query: String, items: [InstantPageItem]) -> [BrowserInstantPageSearchState.Match] {
    var result: [BrowserInstantPageSearchState.Match] = []
    for entry in instantPageSearchableTextItems(items) {
        let textItem = entry.textItem
        for range in instantPageTextSearchRanges(query: query, in: textItem.attributedString.string, range: textItem.displayedRange) {
            if let rects = textItem.textRangeRects(in: range)?.rects, !rects.isEmpty {
                result.append(BrowserInstantPageSearchState.Match(entry: entry, localRects: rects))
            }
        }
    }
    return result
}

private func unionRect(_ rects: [CGRect]) -> CGRect? {
    guard var result = rects.first else {
        return nil
    }
    for rect in rects.dropFirst() {
        result = result.union(rect)
    }
    return result
}
