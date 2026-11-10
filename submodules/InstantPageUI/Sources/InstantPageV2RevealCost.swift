import Foundation
import UIKit
import QuartzCore

/// Opaque per-layout reveal-cost description. Public surface is just `total` (the running
/// length used to drive `TextRevealController`); internals are coupled to `applyReveal`'s
/// view-tree walk (same module, same file).
public struct InstantPageV2RevealCostMap {
    public let total: Int
    fileprivate let topLevelEntries: [Entry]
}

extension InstantPageV2RevealCostMap {
    fileprivate enum Entry {
        case text(start: Int, end: Int)
        case nonText(start: Int, end: Int)
        case thinking(start: Int)
        case details(start: Int, end: Int, body: InstantPageV2RevealCostMap?)
        case codeBlock(start: Int, end: Int)
        case table(start: Int, end: Int, rows: [TableRow], title: InstantPageV2RevealCostMap?)
        /// An item that `revealsInstantly`: no cost, hidden until the cursor reaches `start`, then shown whole.
        case instant(start: Int)
    }

    fileprivate struct TableRow {
        let startCount: Int
        let cells: [InstantPageV2RevealCostMap?]
    }
}

// Reveal cost is in width units (points along the reading direction). The unit is uniform
// across all item kinds, so the streaming reveal pace ("points per second") is visually
// consistent — wide tables and media take proportionally longer than narrow inline text.
//
// For text items, the cost is the sum of glyph ink widths across all lines (the total ink
// extent in reading direction). For non-text items, the cost is `item.frame.width`. Zero-width
// items (e.g. anchors) contribute 0 and are revealed instantly when the cursor reaches them.

private func textInkWidth(_ textItem: InstantPageTextItem) -> Int {
    var total: CGFloat = 0.0
    for line in textItem.lines {
        if let chars = line.characterRects {
            for r in chars where !r.isEmpty {
                total += r.width
            }
        } else {
            total += line.frame.width
        }
    }
    return max(0, Int(total.rounded()))
}

private func itemWidthCost(_ item: InstantPageV2LaidOutItem) -> Int {
    return max(0, Int(item.frame.width.rounded()))
}

/// Convert a width-budget (cost in points) into a character count for a text item.
/// Walks the item's lines and per-glyph rects accumulating widths until the budget runs out;
/// returns the character index of the first glyph not yet fully covered. Used to bridge the
/// width-based cost map to the per-character mask API on `InstantPageV2TextView`.
private func charCountForWidthBudget(textItem: InstantPageTextItem, widthBudget: Int) -> Int {
    var remaining = CGFloat(widthBudget)
    var count = 0
    for line in textItem.lines {
        if remaining <= 0 { break }
        guard let chars = line.characterRects else {
            let lineWidth = line.frame.width
            if remaining >= lineWidth {
                count += line.range.length
                remaining -= lineWidth
            } else {
                let frac = remaining / max(lineWidth, 0.001)
                count += Int((CGFloat(line.range.length) * frac).rounded(.down))
                remaining = 0
            }
            continue
        }
        var lineDone = false
        for r in chars {
            let w = max(0, r.width)
            if remaining >= w {
                remaining -= w
                count += 1
            } else {
                lineDone = true
                break
            }
        }
        if lineDone {
            break
        }
    }
    return count
}

/// The characters of a text item, as the reveal counts them (`charCountForWidthBudget`).
private func textCharacterCount(_ textItem: InstantPageTextItem) -> Int {
    var count = 0
    for line in textItem.lines {
        count += line.characterRects?.count ?? line.range.length
    }
    return count
}

/// The inverse of `charCountForWidthBudget`: the smallest width budget that reveals `characterCount` characters.
private func widthBudgetForCharCount(textItem: InstantPageTextItem, characterCount: Int) -> Int {
    var remaining = characterCount
    var budget: CGFloat = 0.0
    for line in textItem.lines {
        if remaining <= 0 {
            break
        }
        if let chars = line.characterRects {
            for r in chars {
                if remaining <= 0 {
                    break
                }
                budget += max(0, r.width)
                remaining -= 1
            }
        } else {
            let length = line.range.length
            if remaining >= length {
                budget += line.frame.width
                remaining -= length
            } else {
                budget += line.frame.width * CGFloat(remaining) / CGFloat(max(1, length))
                remaining = 0
            }
        }
    }
    return Int(budget.rounded(.up))
}

/// Table cells in the order `computeEntries` gives them their costs: rows top to bottom, cells left to right.
private func tableCellsInRevealOrder(_ table: InstantPageV2TableItem) -> [InstantPageV2TableCell] {
    return tableCellIndicesInRevealOrder(table).map { table.cells[$0] }
}

/// The indices into `table.cells` of `tableCellsInRevealOrder`.
private func tableCellIndicesInRevealOrder(_ table: InstantPageV2TableItem) -> [Int] {
    let groupedByY = Dictionary(grouping: table.cells.indices, by: { table.cells[$0].frame.minY })
    return groupedByY.keys.sorted().flatMap { rowY in
        (groupedByY[rowY] ?? []).sorted(by: { table.cells[$0].frame.minX < table.cells[$1].frame.minX })
    }
}

private func revealedCharacters(items: [InstantPageV2LaidOutItem], entries: [InstantPageV2RevealCostMap.Entry], revealedCount: Int) -> Int {
    func textCharacters(_ textItem: InstantPageTextItem, start: Int, end: Int) -> Int {
        if revealedCount <= start {
            return 0
        }
        if revealedCount >= end {
            return textCharacterCount(textItem)
        }
        return charCountForWidthBudget(textItem: textItem, widthBudget: revealedCount - start)
    }
    var result = 0
    for i in 0 ..< min(items.count, entries.count) {
        switch (entries[i], items[i]) {
        case let (.text(start, end), .text(text)):
            result += textCharacters(text.textItem, start: start, end: end)
        case let (.codeBlock(start, end), .codeBlock(block)):
            result += textCharacters(block.textItem, start: start, end: end)
        case let (.details(start, _, body), .details(details)):
            result += textCharacters(details.titleTextItem, start: start, end: start + textInkWidth(details.titleTextItem))
            if let body, let inner = details.innerLayout, details.isExpanded {
                result += revealedCharacters(items: inner.items, entries: body.topLevelEntries, revealedCount: revealedCount)
            }
        case let (.table(_, _, rows, title), .table(table)):
            if let title, let titleLayout = table.titleSubLayout {
                result += revealedCharacters(items: titleLayout.items, entries: title.topLevelEntries, revealedCount: revealedCount)
            }
            let cellMaps = rows.flatMap { $0.cells }
            for (cell, cellMap) in zip(tableCellsInRevealOrder(table), cellMaps) {
                if let cellMap, let subLayout = cell.subLayout {
                    result += revealedCharacters(items: subLayout.items, entries: cellMap.topLevelEntries, revealedCount: revealedCount)
                }
            }
        default:
            break
        }
    }
    return result
}

/// The revealed count at which `remaining` more characters of text are revealed, or nil when these items hold fewer
/// (they are then subtracted from `remaining`).
private func revealedCountForCharacters(items: [InstantPageV2LaidOutItem], entries: [InstantPageV2RevealCostMap.Entry], remaining: inout Int) -> Int? {
    func inText(_ textItem: InstantPageTextItem, start: Int) -> Int? {
        let count = textCharacterCount(textItem)
        if remaining <= count {
            return start + widthBudgetForCharCount(textItem: textItem, characterCount: remaining)
        }
        remaining -= count
        return nil
    }
    for i in 0 ..< min(items.count, entries.count) {
        switch (entries[i], items[i]) {
        case let (.text(start, _), .text(text)):
            if let result = inText(text.textItem, start: start) {
                return result
            }
        case let (.codeBlock(start, _), .codeBlock(block)):
            if let result = inText(block.textItem, start: start) {
                return result
            }
        case let (.details(start, _, body), .details(details)):
            if let result = inText(details.titleTextItem, start: start) {
                return result
            }
            if let body, let inner = details.innerLayout, details.isExpanded, let result = revealedCountForCharacters(items: inner.items, entries: body.topLevelEntries, remaining: &remaining) {
                return result
            }
        case let (.table(_, _, rows, title), .table(table)):
            if let title, let titleLayout = table.titleSubLayout, let result = revealedCountForCharacters(items: titleLayout.items, entries: title.topLevelEntries, remaining: &remaining) {
                return result
            }
            let cellMaps = rows.flatMap { $0.cells }
            for (cell, cellMap) in zip(tableCellsInRevealOrder(table), cellMaps) {
                if let cellMap, let subLayout = cell.subLayout, let result = revealedCountForCharacters(items: subLayout.items, entries: cellMap.topLevelEntries, remaining: &remaining) {
                    return result
                }
            }
        default:
            break
        }
    }
    return nil
}

public extension InstantPageV2RevealCostMap {
    /// The characters of text revealed at `revealedCount`, in reading order (text, code, details, table cells): a
    /// place in the content rather than in this layout's ink widths.
    func revealedCharacterCount(revealedCount: Int, layout: InstantPageV2Layout) -> Int {
        return revealedCharacters(items: layout.items, entries: self.topLevelEntries, revealedCount: revealedCount)
    }

    /// The smallest revealed count that reveals `characterCount` characters of text; `total` when the page has fewer.
    func revealedCount(forCharacterCount characterCount: Int, layout: InstantPageV2Layout) -> Int {
        if characterCount <= 0 {
            return 0
        }
        var remaining = characterCount
        return revealedCountForCharacters(items: layout.items, entries: self.topLevelEntries, remaining: &remaining) ?? self.total
    }
}

/// A streamed page's reveal position carried to its next layout. A new draft or the final message can be formatted or
/// structured differently (bold that closes only at the end, lines that become a list), and can add or drop blocks
/// before the position (the final message quotes the prompt above the reply), so the same count of ink-width points
/// reveals different content. What was shown stays shown, and nothing past it is shown at once but what was added
/// before it:
/// - when the item the position is in is continued in the new layout (`instantPageV2MatchItems`), the position is the
///   same characters into that item, everything before the item revealed;
/// - otherwise it is carried by the characters of text it reveals in reading order, and goes at least past the items
///   before it that the new layout continues.
///
/// Within one layout it is the identity.
public func instantPageV2RevealedCount(carrying revealedCount: Int, from previousMap: InstantPageV2RevealCostMap, layout previousLayout: InstantPageV2Layout, to map: InstantPageV2RevealCostMap, layout: InstantPageV2Layout) -> Int {
    let characters = previousMap.revealedCharacterCount(revealedCount: revealedCount, layout: previousLayout)
    // The progress into what follows the last whole character: part of a glyph, or of an item that is not text.
    let remainder = max(0, revealedCount - previousMap.revealedCount(forCharacterCount: characters, layout: previousLayout))
    let byCharacters = min(map.total, map.revealedCount(forCharacterCount: characters, layout: layout) + remainder)
    return min(map.total, revealedCountCarriedByItem(revealedCount, from: previousMap, layout: previousLayout, to: map, layout: layout, byCharacters: byCharacters))
}

private extension InstantPageV2RevealCostMap.Entry {
    var range: (start: Int, end: Int) {
        switch self {
        case let .text(start, end), let .nonText(start, end), let .codeBlock(start, end):
            return (start, end)
        case let .details(start, end, _):
            return (start, end)
        case let .table(start, end, _, _):
            return (start, end)
        case let .thinking(start), let .instant(start):
            return (start, start)
        }
    }
}

private func revealedCountCarriedByItem(_ revealedCount: Int, from previousMap: InstantPageV2RevealCostMap, layout previousLayout: InstantPageV2Layout, to map: InstantPageV2RevealCostMap, layout: InstantPageV2Layout, byCharacters: Int) -> Int {
    let oldItems = previousLayout.items
    let newItems = layout.items
    let oldEntries = previousMap.topLevelEntries
    let newEntries = map.topLevelEntries
    guard oldItems.count == oldEntries.count, newItems.count == newEntries.count else {
        return byCharacters
    }
    // The item the position is in: the last one that costs anything and whose reveal has begun.
    var cursorIndex: Int?
    for i in 0 ..< oldEntries.count {
        let range = oldEntries[i].range
        if range.end > range.start && range.start < revealedCount {
            cursorIndex = i
        }
    }
    guard let cursorIndex else {
        return byCharacters
    }

    var newIndexForOld: [Int?] = Array(repeating: nil, count: oldItems.count)
    for (newIndex, oldIndex) in instantPageV2MatchItems(from: oldItems, to: newItems).enumerated() {
        if let oldIndex {
            newIndexForOld[oldIndex] = newIndex
        }
    }

    // How far into the new item `newIndex` the reveal of old item `oldIndex` reaches, `progress` points into it; nil
    // for a container, whose content the characters carry.
    func carried(from oldIndex: Int, progress: Int, to newIndex: Int) -> Int? {
        let oldRange = oldEntries[oldIndex].range
        let newRange = newEntries[newIndex].range
        let newCost = newRange.end - newRange.start
        func inText(_ oldText: InstantPageTextItem, _ newText: InstantPageTextItem) -> Int {
            let isComplete = progress >= oldRange.end - oldRange.start
            let characters = isComplete ? textCharacterCount(oldText) : charCountForWidthBudget(textItem: oldText, widthBudget: progress)
            let remainder = isComplete ? 0 : max(0, progress - widthBudgetForCharCount(textItem: oldText, characterCount: characters))
            return min(newCost, widthBudgetForCharCount(textItem: newText, characterCount: characters) + remainder)
        }
        switch (oldItems[oldIndex], newItems[newIndex]) {
        case let (.text(oldText), .text(newText)):
            return inText(oldText.textItem, newText.textItem)
        case let (.codeBlock(oldBlock), .codeBlock(newBlock)):
            return inText(oldBlock.textItem, newBlock.textItem)
        case (.details, _), (.table, _):
            return nil
        default:
            return min(newCost, progress)
        }
    }

    if let newIndex = newIndexForOld[cursorIndex] {
        let newStart = newEntries[newIndex].range.start
        if let within = carried(from: cursorIndex, progress: revealedCount - oldEntries[cursorIndex].range.start, to: newIndex) {
            return newStart + within
        }
        return max(byCharacters, newStart)
    }
    // The item the position is in is gone: what was shown of the last item before it that the new layout continues
    // stays shown.
    for oldIndex in stride(from: cursorIndex - 1, through: 0, by: -1) {
        guard let newIndex = newIndexForOld[oldIndex] else {
            continue
        }
        let oldRange = oldEntries[oldIndex].range
        let newStart = newEntries[newIndex].range.start
        let within = carried(from: oldIndex, progress: oldRange.end - oldRange.start, to: newIndex) ?? 0
        return max(byCharacters, newStart + within)
    }
    return byCharacters
}

public extension InstantPageV2Layout {
    func computeRevealCostMap() -> InstantPageV2RevealCostMap {
        var cursor = 0
        let entries = computeEntries(items: self.items, cursor: &cursor)
        return InstantPageV2RevealCostMap(total: cursor, topLevelEntries: entries)
    }
}

public extension InstantPageV2RevealCostMap {
    /// Size that the layout would occupy if only the items revealed up to `revealedCount`
    /// were visible. Width is the layout's full content width (we don't shrink horizontally,
    /// since text wraps to the layout-decided width and shrinking would cause visual jitter).
    /// Height is the bottom y of the revealed prefix:
    ///
    /// * Fully-revealed items contribute their full frame.maxY.
    /// * Partially-revealed text items contribute the bottom y of their last revealed line.
    /// * Partially-revealed tables contribute up to the last revealed row's bottom y.
    /// * Non-text items (formula, media, etc.) contribute only once revealedCount >= entry.endCount.
    /// * `details` / `codeBlock`: the whole container appears as soon as revealedCount > entry.start
    ///   (background and chrome pop in atomically, then inner text reveals char-by-char).
    ///
    /// Used by the rich-data bubble to size itself to the revealed prefix during AI streaming,
    /// mirroring TextBubble's `clippedGlyphCountLayout = textLayout.layoutForCharacterCount(...)`.
    func revealedContentSize(revealedCount: Int, layout: InstantPageV2Layout) -> CGSize {
        let bounds = computeRevealedBounds(items: layout.items, entries: self.topLevelEntries, revealedCount: revealedCount)
        if bounds.maxY <= 0.0 {
            return CGSize(width: layout.contentSize.width, height: 0.0)
        }
        // The full layout reserves a closing spacing after the last top-level block (see
        // `closingSpacing` in layoutBlockSequence). Mirror that so a partially-revealed
        // bubble has the same bottom padding as a fully-revealed one — otherwise the last
        // revealed line sits flush against the bubble's bottom edge.
        let lastItemMaxY = layout.items.map { $0.frame.maxY }.max() ?? 0.0
        let closingPad = max(0.0, layout.contentSize.height - lastItemMaxY)
        return CGSize(width: layout.contentSize.width, height: bounds.maxY + closingPad)
    }

    /// Returns the maxY of revealed items in `layout` coords (no closing pad). Use this to
    /// size the InstantPageV2View itself so its content never overflows past the revealed
    /// extent — the bubble's closing pad sits in containerNode space *outside* the pageView,
    /// not inside it (where unrevealed items would otherwise draw).
    func revealedItemsMaxY(revealedCount: Int, layout: InstantPageV2Layout) -> CGFloat {
        let bounds = computeRevealedBounds(items: layout.items, entries: self.topLevelEntries, revealedCount: revealedCount)
        return max(0.0, bounds.maxY)
    }
}

private func computeRevealedBounds(items: [InstantPageV2LaidOutItem], entries: [InstantPageV2RevealCostMap.Entry], revealedCount: Int) -> CGRect {
    var bounds: CGRect = .zero
    var initialized = false
    let n = min(items.count, entries.count)
    for i in 0 ..< n {
        guard let extent = revealedExtent(entry: entries[i], item: items[i], revealedCount: revealedCount) else {
            continue
        }
        if initialized {
            bounds = bounds.union(extent)
        } else {
            bounds = extent
            initialized = true
        }
    }
    return bounds
}

private func revealedExtent(entry: InstantPageV2RevealCostMap.Entry, item: InstantPageV2LaidOutItem, revealedCount: Int) -> CGRect? {
    switch entry {
    case let .text(start, end):
        if revealedCount <= start { return nil }
        if revealedCount >= end { return item.frame }
        if case let .text(textItem) = item {
            return revealedTextExtent(textItem: textItem.textItem, itemFrame: item.frame, localRevealedCount: revealedCount - start)
        }
        return item.frame
    case let .nonText(start, end):
        let _ = start
        if revealedCount < end { return nil }
        return item.frame
    case let .thinking(start), let .instant(start):
        // Revealed (and contributes its full height) once the cursor reaches its index position.
        // A top thinking block (start == 0) is revealed from the first frame.
        if revealedCount < start { return nil }
        return item.frame
    case let .codeBlock(start, _):
        if revealedCount <= start { return nil }
        // Block backdrop appears atomically once revealing reaches the block; inner text
        // is char-revealed inside. Bubble height grows by the full block height in one
        // step rather than mid-block.
        return item.frame
    case let .details(start, _, body):
        if revealedCount <= start { return nil }
        if case let .details(detailsItem) = item {
            // Title region appears as soon as the details block is reached.
            var bounds = CGRect(
                x: detailsItem.frame.minX,
                y: detailsItem.frame.minY,
                width: detailsItem.frame.width,
                height: detailsItem.titleFrame.maxY
            )
            if let body, let innerLayout = detailsItem.innerLayout, detailsItem.isExpanded {
                let bodyBounds = computeRevealedBounds(items: innerLayout.items, entries: body.topLevelEntries, revealedCount: revealedCount)
                if !bodyBounds.isEmpty {
                    let bodyAbs = bodyBounds.offsetBy(dx: detailsItem.frame.minX, dy: detailsItem.frame.minY + detailsItem.titleFrame.maxY)
                    bounds = bounds.union(bodyAbs)
                }
            }
            return bounds
        }
        return item.frame
    case let .table(start, end, rows, _):
        if revealedCount <= start { return nil }
        if revealedCount >= end { return item.frame }
        if case let .table(tableItem) = item {
            let gridOffsetY = tableItem.titleFrame?.height ?? 0.0
            var lastRevealedRowIndex: Int? = nil
            for (rowIdx, row) in rows.enumerated() {
                if revealedCount >= row.startCount {
                    lastRevealedRowIndex = rowIdx
                } else {
                    break
                }
            }
            let groupedByY = Dictionary(grouping: tableItem.cells, by: { $0.frame.minY })
            let sortedRowYs = groupedByY.keys.sorted()
            let heightInTable: CGFloat
            if let idx = lastRevealedRowIndex, idx < sortedRowYs.count {
                let rowY = sortedRowYs[idx]
                let cellsInRow = groupedByY[rowY] ?? []
                let rowMaxY = cellsInRow.map { $0.frame.maxY }.max() ?? 0.0
                heightInTable = gridOffsetY + rowMaxY
            } else {
                heightInTable = gridOffsetY
            }
            return CGRect(
                x: tableItem.frame.minX,
                y: tableItem.frame.minY,
                width: tableItem.frame.width,
                height: heightInTable
            )
        }
        return item.frame
    }
}

/// Returns the y-extent (= bottom of the last revealed line) of a text item given a
/// width-based local cursor. Walks lines summing per-line ink widths; the last line whose
/// preceding-line-widths-sum is < cursor is the last revealed line.
private func revealedTextExtent(textItem: InstantPageTextItem, itemFrame: CGRect, localRevealedCount: Int) -> CGRect {
    var remaining = CGFloat(localRevealedCount)
    var lastRevealedLineMaxY: CGFloat = 0.0
    for line in textItem.lines {
        if remaining <= 0 { break }
        lastRevealedLineMaxY = max(lastRevealedLineMaxY, line.frame.maxY)
        let lineWidth: CGFloat
        if let chars = line.characterRects {
            var sum: CGFloat = 0
            for r in chars where !r.isEmpty {
                sum += r.width
            }
            lineWidth = sum
        } else {
            lineWidth = line.frame.width
        }
        remaining -= lineWidth
    }
    return CGRect(x: itemFrame.minX, y: itemFrame.minY, width: itemFrame.width, height: lastRevealedLineMaxY)
}

private func computeEntries(items: [InstantPageV2LaidOutItem], cursor: inout Int) -> [InstantPageV2RevealCostMap.Entry] {
    var entries: [InstantPageV2RevealCostMap.Entry] = []
    for item in items {
        if item.revealsInstantly {
            // Zero cost, like a thinking block: the reveal spends no time on it, and positions after it are the
            // same as if it were not there.
            entries.append(.instant(start: cursor))
            continue
        }
        switch item {
        case let .text(text):
            let start = cursor
            cursor += textInkWidth(text.textItem)
            entries.append(.text(start: start, end: cursor))
        case let .codeBlock(block):
            let start = cursor
            cursor += textInkWidth(block.textItem)
            entries.append(.codeBlock(start: start, end: cursor))
        case let .details(details):
            let start = cursor
            cursor += textInkWidth(details.titleTextItem)
            var body: InstantPageV2RevealCostMap? = nil
            if details.isExpanded, let inner = details.innerLayout {
                var innerCursor = cursor
                let innerEntries = computeEntries(items: inner.items, cursor: &innerCursor)
                let innerTotal = innerCursor - cursor
                cursor = innerCursor
                body = InstantPageV2RevealCostMap(total: innerTotal, topLevelEntries: innerEntries)
            }
            entries.append(.details(start: start, end: cursor, body: body))
        case let .table(table):
            let start = cursor

            var titleMap: InstantPageV2RevealCostMap? = nil
            if let titleLayout = table.titleSubLayout {
                var titleCursor = cursor
                let titleEntries = computeEntries(items: titleLayout.items, cursor: &titleCursor)
                let titleTotal = titleCursor - cursor
                cursor = titleCursor
                titleMap = InstantPageV2RevealCostMap(total: titleTotal, topLevelEntries: titleEntries)
            }

            // Group cells by frame.minY (rows in top-to-bottom order); within each row, left-to-right.
            let groupedByY = Dictionary(grouping: table.cells, by: { $0.frame.minY })
            let sortedRowYs = groupedByY.keys.sorted()

            var rows: [InstantPageV2RevealCostMap.TableRow] = []
            for rowY in sortedRowYs {
                let cellsInRow = (groupedByY[rowY] ?? []).sorted(by: { $0.frame.minX < $1.frame.minX })
                let rowStart = cursor
                var cellMaps: [InstantPageV2RevealCostMap?] = []
                for cell in cellsInRow {
                    // Each cell consumes at least its frame.width worth of cursor advance,
                    // even if its inner text ink width is smaller (or it has no subLayout
                    // at all). Without this floor, narrow- or empty-cell tables ran through
                    // the cursor much faster than their visual width warrants — a 3-column
                    // table of "1"/"2"/"3" costs ~30pt while occupying ~200pt visually.
                    // Text inside a cell still char-reveals against its own ink widths; the
                    // "extra" cost (cell width − inner ink) is filler time during which the
                    // cell's text is fully revealed and the cursor is moving through padding
                    // before reaching the next cell.
                    let cellWidthFloor = max(0, Int(cell.frame.width.rounded()))
                    if let subLayout = cell.subLayout {
                        var cellCursor = cursor
                        let cellEntries = computeEntries(items: subLayout.items, cursor: &cellCursor)
                        let cellInnerCost = cellCursor - cursor
                        cursor += max(cellInnerCost, cellWidthFloor)
                        cellMaps.append(InstantPageV2RevealCostMap(total: cellInnerCost, topLevelEntries: cellEntries))
                    } else {
                        cellMaps.append(nil)
                        cursor += cellWidthFloor
                    }
                }
                rows.append(InstantPageV2RevealCostMap.TableRow(startCount: rowStart, cells: cellMaps))
            }
            entries.append(.table(start: start, end: cursor, rows: rows, title: titleMap))
        case .thinking:
            // Zero cost: do NOT advance the cursor. This is the linchpin — answer-content cursor
            // positions are identical whether or not thinking blocks are present, so adding/
            // removing a thinking block never jumps the answer's reveal position.
            entries.append(.thinking(start: cursor))
        case .formula, .inlineButton, .buttonRow, .document, .mediaImage, .mediaVideo, .mediaMap, .mediaCoverImage, .mediaAudio, .mediaPlaceholder, .slideshow,
             .divider, .listMarker, .blockQuoteBar, .shape, .imageOrnament, .anchor, .quoteFrame, .unsupportedContent:
            let start = cursor
            cursor += itemWidthCost(item)
            entries.append(.nonText(start: start, end: cursor))
        }
    }
    return entries
}

public extension InstantPageV2View {
    /// Push reveal state into the V2 view tree.
    ///
    /// - `revealedCount == nil` (and `costMap == nil`): clear all reveal state, removing
    ///   masks and showing every item fully.
    /// - Otherwise: walk `self.itemViews` alongside the cost map's `topLevelEntries`, updating
    ///   text views' per-character reveal, non-text views' visibility, table row masks, and
    ///   recursing into nested V2 views (details body, table cells, table title).
    ///
    /// `animated` controls non-text visibility cross-fades and table-row-mask growth; per-text-view
    /// glyph counts are written directly (smoothness comes from the display-link tick frequency).
    func applyReveal(revealedCount: Int?, costMap: InstantPageV2RevealCostMap?, animated: Bool) {
        guard let costMap, let revealedCount else {
            // Clear path
            for view in self.itemViews {
                clearRevealOn(view: view, animated: animated)
            }
            self.updateEmojiReveal(animated: animated)
            self.updateImageReveal(animated: animated)
            return
        }

        // Walk views + entries in lockstep. The orderings of itemViews and topLevelEntries
        // match because both are produced by walking layout.items in array order.
        let entries = costMap.topLevelEntries
        let entryCount = min(entries.count, self.itemViews.count)
        for i in 0 ..< entryCount {
            let view = self.itemViews[i]
            let entry = entries[i]
            applyRevealEntry(view: view, entry: entry, revealedCount: revealedCount, animated: animated)
        }
        // If counts mismatch (shouldn't in a clean apply right after update(layout:)), clear extras.
        if self.itemViews.count > entryCount {
            for i in entryCount ..< self.itemViews.count {
                clearRevealOn(view: self.itemViews[i], animated: animated)
            }
        }
        self.updateEmojiReveal(animated: animated)
        self.updateImageReveal(animated: animated)
    }
}

private func applyRevealEntry(view: InstantPageItemView, entry: InstantPageV2RevealCostMap.Entry,
                              revealedCount: Int, animated: Bool) {
    switch entry {
    case let .text(start, end):
        if let textView = view as? InstantPageV2TextView {
            let localWidth = max(0, min(revealedCount - start, end - start))
            let charCount = (localWidth >= (end - start))
                ? textView.item.textItem.attributedString.length
                : charCountForWidthBudget(textItem: textView.item.textItem, widthBudget: localWidth)
            textView.updateRevealCharacterCount(value: charCount, animated: animated)
        }
    case let .codeBlock(start, end):
        if let codeView = view as? InstantPageV2CodeBlockView {
            let localWidth = max(0, min(revealedCount - start, end - start))
            let charCount = (localWidth >= (end - start))
                ? codeView.textView.item.textItem.attributedString.length
                : charCountForWidthBudget(textItem: codeView.textView.item.textItem, widthBudget: localWidth)
            codeView.textView.updateRevealCharacterCount(value: charCount, animated: animated)
            let visible = revealedCount >= start
            applyVisibility(view: codeView, visible: visible, animated: animated)
        }
    case let .details(start, end, body):
        if let detailsView = view as? InstantPageV2DetailsView {
            let titleTextItem = detailsView.titleTextView.item.textItem
            let titleWidth = textInkWidth(titleTextItem)
            let titleLocal = max(0, min(revealedCount - start, titleWidth))
            let charCount = (titleLocal >= titleWidth)
                ? titleTextItem.attributedString.length
                : charCountForWidthBudget(textItem: titleTextItem, widthBudget: titleLocal)
            detailsView.titleTextView.updateRevealCharacterCount(value: charCount, animated: animated)
            if let body, let bodyView = detailsView.bodyView {
                bodyView.applyReveal(revealedCount: revealedCount, costMap: body, animated: animated)
            }
            let _ = end
        }
    case let .table(start, end, rows, title):
        if let tableView = view as? InstantPageV2TableView {
            applyTableReveal(tableView: tableView, start: start, end: end, rows: rows, title: title,
                             revealedCount: revealedCount, animated: animated)
        }
    case let .nonText(start, end):
        let visible = revealedCount >= end
        applyVisibility(view: view, visible: visible, animated: animated)
        let _ = start
    case let .thinking(start):
        // Whole-block 0.12s alpha fade-in at the index position; inner text is drawn fully
        // (never char-reveal-masked) — the shimmer is the only ongoing animation.
        let visible = revealedCount >= start
        applyVisibility(view: view, visible: visible, animated: animated)
    case let .instant(start):
        // Never animated: no glyph snippets, no fade, no row mask growing.
        if revealedCount >= start {
            clearRevealOn(view: view, animated: false)
        } else {
            applyVisibility(view: view, visible: false, animated: false)
        }
    }
}

private func applyVisibility(view: UIView, visible: Bool, animated: Bool) {
    let targetAlpha: CGFloat = visible ? 1.0 : 0.0
    if !animated {
        view.alpha = targetAlpha
        view.isHidden = !visible
        return
    }
    if visible {
        if view.alpha == 1.0 && !view.isHidden { return }
        view.isHidden = false
        let from = view.alpha
        view.alpha = 1.0
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = from
        anim.toValue = 1.0
        anim.duration = 0.12
        view.layer.add(anim, forKey: "opacity")
    } else {
        if view.alpha == 0.0 || view.isHidden { return }
        let from = view.alpha
        view.alpha = 0.0
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = from
        anim.toValue = 0.0
        anim.duration = 0.12
        view.layer.add(anim, forKey: "opacity")
        // Don't set isHidden so the animation can run; UIKit treats alpha==0 + hitTest as non-blocking.
    }
}

private func applyTableReveal(tableView: InstantPageV2TableView, start: Int, end: Int,
                              rows: [InstantPageV2RevealCostMap.TableRow],
                              title: InstantPageV2RevealCostMap?,
                              revealedCount: Int, animated: Bool) {
    let _ = start
    let _ = end

    // Title sub-view, if present, recurses with the title's own sub-map.
    if let title, let titleSub = tableView.titleSubView {
        titleSub.applyReveal(revealedCount: revealedCount, costMap: title, animated: animated)
    }

    // Determine which row index the cursor is currently in (or past).
    // A row is "revealed" once revealedCount >= rowStartCount.
    var lastRevealedRowIndex: Int? = nil
    for (idx, row) in rows.enumerated() {
        if revealedCount >= row.startCount {
            lastRevealedRowIndex = idx
        } else {
            break
        }
    }

    // Recurse into each cell's sub-view. The cell maps are in reveal order (`tableCellIndicesInRevealOrder`);
    // the sub-views are in `item.cells` order, one per cell with a sub-layout. The two differ for a
    // right-to-left table (its frames are flipped) and for a spanning cell (it is listed when its span ends),
    // so each map goes to its own cell's view, not to the next view in line.
    var viewIndexByCellIndex: [Int: Int] = [:]
    for (cellIndex, cell) in tableView.item.cells.enumerated() where cell.subLayout != nil {
        viewIndexByCellIndex[cellIndex] = viewIndexByCellIndex.count
    }
    let cellMaps = rows.flatMap { $0.cells }
    for (cellIndex, cellMap) in zip(tableCellIndicesInRevealOrder(tableView.item), cellMaps) {
        guard let cellMap, let viewIndex = viewIndexByCellIndex[cellIndex], viewIndex < tableView.cellSubViews.count else {
            continue
        }
        tableView.cellSubViews[viewIndex].applyReveal(revealedCount: revealedCount, costMap: cellMap, animated: animated)
    }

    // Apply the row-mask on contentView. The mask exposes rows [0 ... lastRevealedRowIndex].
    // Compute the y-bound by taking the max maxY across cells in those rows.
    let gridOffsetY = tableView.item.titleFrame?.height ?? 0.0
    let maskHeight: CGFloat
    if let lastRevealedRowIndex {
        // Find the maxY among cells in rows [0 ... lastRevealedRowIndex]. Use the actual table item's
        // cells (the layout-time data, not the cost-map's logical row groupings).
        let groupedByY = Dictionary(grouping: tableView.item.cells, by: { $0.frame.minY })
        let sortedRowYs = groupedByY.keys.sorted()
        let safeIndex = min(lastRevealedRowIndex, sortedRowYs.count - 1)
        let rowY = sortedRowYs[safeIndex]
        let cellsInRow = groupedByY[rowY] ?? []
        let rowMaxY = cellsInRow.map { $0.frame.maxY }.max() ?? 0.0
        maskHeight = gridOffsetY + rowMaxY
    } else {
        // No rows revealed yet — but the title (if any) is still visible above the grid.
        maskHeight = (title != nil) ? gridOffsetY : 0.0
    }

    let maskFrame = CGRect(x: 0.0, y: 0.0, width: tableView.contentView.bounds.width, height: maskHeight)

    let maskLayer: CALayer
    if let existing = tableView.contentView.layer.mask {
        maskLayer = existing
    } else {
        let new = CALayer()
        new.backgroundColor = UIColor.white.cgColor
        tableView.contentView.layer.mask = new
        maskLayer = new
    }

    if animated && maskLayer.frame != maskFrame {
        let anim = CABasicAnimation(keyPath: "bounds")
        anim.fromValue = maskLayer.bounds
        anim.toValue = CGRect(origin: .zero, size: maskFrame.size)
        anim.duration = 0.12
        maskLayer.add(anim, forKey: "bounds")
    }
    maskLayer.frame = maskFrame
}

private func clearRevealOn(view: InstantPageItemView, animated: Bool) {
    if let textView = view as? InstantPageV2TextView {
        textView.updateRevealCharacterCount(value: nil, animated: animated)
    }
    if let codeView = view as? InstantPageV2CodeBlockView {
        codeView.textView.updateRevealCharacterCount(value: nil, animated: animated)
        applyVisibility(view: codeView, visible: true, animated: animated)
    }
    if let detailsView = view as? InstantPageV2DetailsView {
        detailsView.titleTextView.updateRevealCharacterCount(value: nil, animated: animated)
        detailsView.bodyView?.applyReveal(revealedCount: nil, costMap: nil, animated: animated)
    }
    if let tableView = view as? InstantPageV2TableView {
        tableView.titleSubView?.applyReveal(revealedCount: nil, costMap: nil, animated: animated)
        for cell in tableView.cellSubViews {
            cell.applyReveal(revealedCount: nil, costMap: nil, animated: animated)
        }
        tableView.contentView.layer.mask = nil
    }
    // Non-text item: ensure visible.
    applyVisibility(view: view, visible: true, animated: animated)
}
