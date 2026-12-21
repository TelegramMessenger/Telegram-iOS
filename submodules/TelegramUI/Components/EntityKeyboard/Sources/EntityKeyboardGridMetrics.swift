import Foundation
import UIKit
import Display

/// The grid of an emoji or sticker layout at one width: today's computation from the width, or an explicit column count
/// (the chat media panel's pinch zoom, `MediaPanelZoomLevels`).
struct EntityKeyboardGridMetrics: Equatable {
    var itemsPerRow: Int
    var visibleItemSize: CGFloat
    var nativeItemSize: CGFloat
    var playbackItemSize: CGFloat
    var horizontalSpacing: CGFloat
    var itemInsets: UIEdgeInsets

    private struct Rules {
        var minItemsPerRow: Int
        var nativeItemSize: CGFloat
        var playbackItemSize: CGFloat
        var minSpacing: CGFloat
        var sideInset: CGFloat
    }

    private static func rules(layoutType: EmojiPagerContentComponent.ItemLayoutType, width: CGFloat) -> Rules {
        switch layoutType {
        case .compact:
            if width >= 420.0 {
                return Rules(minItemsPerRow: 8, nativeItemSize: 40.0, playbackItemSize: 48.0, minSpacing: 2.0, sideInset: 5.0)
            } else {
                return Rules(minItemsPerRow: 8, nativeItemSize: 40.0, playbackItemSize: 48.0, minSpacing: 9.0, sideInset: 7.0)
            }
        case .detailed:
            return Rules(minItemsPerRow: 5, nativeItemSize: 70.0, playbackItemSize: 96.0, minSpacing: 12.0, sideInset: 10.0)
        }
    }

    /// The width the items of a row share, between the layout type's side insets (not yet recentred).
    private static func itemHorizontalSpace(rules: Rules, width: CGFloat, containerInsets: UIEdgeInsets) -> CGFloat {
        return width - (containerInsets.left + rules.sideInset) - (containerInsets.right + rules.sideInset)
    }

    /// Today's items per row at this width: as many native-size items as fit, at least the layout type's minimum.
    static func stockColumns(layoutType: EmojiPagerContentComponent.ItemLayoutType, width: CGFloat, containerInsets: UIEdgeInsets) -> Int {
        let rules = self.rules(layoutType: layoutType, width: width)
        let space = self.itemHorizontalSpace(rules: rules, width: width, containerInsets: containerInsets)
        return max(rules.minItemsPerRow, Int((space + rules.minSpacing) / (rules.nativeItemSize + rules.minSpacing)))
    }

    /// The playback size of a cell: today's for the layout type, or the cell's when the cell is larger.
    static func playbackSize(layoutType: EmojiPagerContentComponent.ItemLayoutType, visibleItemSize: CGFloat) -> CGFloat {
        let stock: CGFloat
        switch layoutType {
        case .compact:
            stock = 48.0
        case .detailed:
            stock = 96.0
        }
        return max(stock, ceil(visibleItemSize))
    }

    /// With `columns == nil` or the stock count, today's grid (items capped at the native size); with another count,
    /// items fill the row at the layout type's minimum spacing, uncapped. The side insets are recentred on the band either way.
    static func emoji(layoutType: EmojiPagerContentComponent.ItemLayoutType, width: CGFloat, containerInsets: UIEdgeInsets, columns: Int?) -> EntityKeyboardGridMetrics {
        let rules = self.rules(layoutType: layoutType, width: width)
        let space = self.itemHorizontalSpace(rules: rules, width: width, containerInsets: containerInsets)

        let itemsPerRow: Int
        let visibleItemSize: CGFloat
        // The stock count takes today's (capped) path, so the stock step of a zoomable grid is today's layout at every width.
        if let columns, columns != self.stockColumns(layoutType: layoutType, width: width, containerInsets: containerInsets) {
            itemsPerRow = max(1, columns)
            visibleItemSize = floor((space - rules.minSpacing * CGFloat(itemsPerRow - 1)) / CGFloat(itemsPerRow))
        } else {
            itemsPerRow = self.stockColumns(layoutType: layoutType, width: width, containerInsets: containerInsets)
            let proposedItemSize = floor((space - rules.minSpacing * CGFloat(itemsPerRow - 1)) / CGFloat(itemsPerRow))
            visibleItemSize = min(proposedItemSize, rules.nativeItemSize)
        }
        let horizontalSpacing: CGFloat
        if itemsPerRow > 1 {
            horizontalSpacing = floorToScreenPixels((space - visibleItemSize * CGFloat(itemsPerRow)) / CGFloat(itemsPerRow - 1))
        } else {
            horizontalSpacing = 0.0
        }

        let gridWidth = visibleItemSize * CGFloat(itemsPerRow) + horizontalSpacing * CGFloat(itemsPerRow - 1)
        let sideInsets = entityKeyboardGridSideInsets(width: width, gridWidth: gridWidth, leftInset: containerInsets.left, rightInset: containerInsets.right)

        return EntityKeyboardGridMetrics(
            itemsPerRow: itemsPerRow,
            visibleItemSize: visibleItemSize,
            nativeItemSize: rules.nativeItemSize,
            playbackItemSize: self.playbackSize(layoutType: layoutType, visibleItemSize: visibleItemSize),
            horizontalSpacing: horizontalSpacing,
            itemInsets: UIEdgeInsets(top: containerInsets.top, left: sideInsets.left, bottom: containerInsets.bottom, right: sideInsets.right)
        )
    }

    /// How much larger (or smaller) a cell is than the stock level's at the same width: fixed-size content drawn into an
    /// item (a static emoji's glyph, the stars effect) scales by it to keep its proportion to the cell. 1 at the stock level.
    static func contentScale(visibleItemSize: CGFloat, stockVisibleItemSize: CGFloat) -> CGFloat {
        if visibleItemSize == stockVisibleItemSize || stockVisibleItemSize <= 0.0 {
            return 1.0
        }
        return visibleItemSize / stockVisibleItemSize
    }

    /// GIFs per row: today's (as many 120 pt cells as fit, at least 3), or the explicit count.
    static func gifItemsPerRow(width: CGFloat, containerInsets: UIEdgeInsets, columns: Int?) -> Int {
        if let columns {
            return max(1, columns)
        }
        let itemHorizontalSpace = width - containerInsets.left - containerInsets.right
        return max(3, Int(floor(itemHorizontalSpace / 120.0)))
    }
}
