import XCTest
import UIKit
import Display
@testable import EntityKeyboard

final class EntityKeyboardGridMetricsTests: XCTestCase {
    private let containerInsets = UIEdgeInsets(top: 9.0, left: 0.0, bottom: 9.0, right: 0.0)

    /// Captured from `EmojiPagerContentComponent.ItemLayout` before the metrics existed, side insets 0, at screen scale 1
    /// (the test process's `UIScreenScale`) and 3 (the app on the iPhone 17 Pro):
    /// (layout, width, itemsPerRow, visibleItemSize, nativeItemSize, playbackItemSize, horizontalSpacing, left, right).
    private let todayAtScale1: [(EmojiPagerContentComponent.ItemLayoutType, CGFloat, Int, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (.compact, 375.0, 8, 37.0, 40.0, 48.0, 9.0, 8.0, 8.0),
        (.compact, 393.0, 8, 39.0, 40.0, 48.0, 9.0, 9.0, 9.0),
        (.compact, 402.0, 8, 40.0, 40.0, 48.0, 9.0, 9.0, 9.0),
        (.compact, 420.0, 9, 40.0, 40.0, 48.0, 6.0, 6.0, 6.0),
        (.compact, 440.0, 10, 40.0, 40.0, 48.0, 3.0, 6.0, 6.0),
        (.compact, 1024.0, 24, 40.0, 40.0, 48.0, 2.0, 9.0, 9.0),
        (.detailed, 375.0, 5, 61.0, 70.0, 96.0, 12.0, 11.0, 11.0),
        (.detailed, 393.0, 5, 65.0, 70.0, 96.0, 12.0, 10.0, 10.0),
        (.detailed, 402.0, 5, 66.0, 70.0, 96.0, 13.0, 10.0, 10.0),
        (.detailed, 420.0, 5, 70.0, 70.0, 96.0, 12.0, 11.0, 11.0),
        (.detailed, 440.0, 5, 70.0, 70.0, 96.0, 17.0, 11.0, 11.0),
        (.detailed, 1024.0, 12, 70.0, 70.0, 96.0, 14.0, 15.0, 15.0),
    ]

    private let todayAtScale3: [(EmojiPagerContentComponent.ItemLayoutType, CGFloat, Int, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (.compact, 375.0, 8, 37.0, 40.0, 48.0, 9.0, 8.0, 8.0),
        (.compact, 393.0, 8, 39.0, 40.0, 48.0, 28.0 / 3.0, 23.0 / 3.0, 23.0 / 3.0),
        (.compact, 402.0, 8, 40.0, 40.0, 48.0, 29.0 / 3.0, 7.0, 7.0),
        (.compact, 420.0, 9, 40.0, 40.0, 48.0, 6.0, 6.0, 6.0),
        (.compact, 440.0, 10, 40.0, 40.0, 48.0, 10.0 / 3.0, 5.0, 5.0),
        (.compact, 1024.0, 24, 40.0, 40.0, 48.0, 7.0 / 3.0, 5.0, 5.0),
        (.detailed, 375.0, 5, 61.0, 70.0, 96.0, 37.0 / 3.0, 31.0 / 3.0, 31.0 / 3.0),
        (.detailed, 393.0, 5, 65.0, 70.0, 96.0, 12.0, 10.0, 10.0),
        (.detailed, 402.0, 5, 66.0, 70.0, 96.0, 13.0, 10.0, 10.0),
        (.detailed, 420.0, 5, 70.0, 70.0, 96.0, 37.0 / 3.0, 31.0 / 3.0, 31.0 / 3.0),
        (.detailed, 440.0, 5, 70.0, 70.0, 96.0, 52.0 / 3.0, 31.0 / 3.0, 31.0 / 3.0),
        (.detailed, 1024.0, 12, 70.0, 70.0, 96.0, 44.0 / 3.0, 34.0 / 3.0, 34.0 / 3.0),
    ]

    func testNilColumnsMatchesTodayAtCommonWidths() {
        let today: [(EmojiPagerContentComponent.ItemLayoutType, CGFloat, Int, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]
        if UIScreenScale == 1.0 {
            today = self.todayAtScale1
        } else if UIScreenScale == 3.0 {
            today = self.todayAtScale3
        } else {
            XCTFail("no values captured at screen scale \(UIScreenScale)")
            return
        }
        for (layoutType, width, itemsPerRow, visible, native, playback, spacing, left, right) in today {
            let metrics = EntityKeyboardGridMetrics.emoji(layoutType: layoutType, width: width, containerInsets: self.containerInsets, columns: nil)
            let label = "\(layoutType) \(width)"
            XCTAssertEqual(metrics.itemsPerRow, itemsPerRow, label)
            XCTAssertEqual(metrics.visibleItemSize, visible, accuracy: 0.001, label)
            XCTAssertEqual(metrics.nativeItemSize, native, accuracy: 0.001, label)
            XCTAssertEqual(metrics.playbackItemSize, playback, accuracy: 0.001, label)
            XCTAssertEqual(metrics.horizontalSpacing, spacing, accuracy: 0.001, label)
            XCTAssertEqual(metrics.itemInsets.left, left, accuracy: 0.001, label)
            XCTAssertEqual(metrics.itemInsets.right, right, accuracy: 0.001, label)
            XCTAssertEqual(metrics.itemInsets.top, 9.0, label)
            XCTAssertEqual(metrics.itemInsets.bottom, 9.0, label)
        }
    }

    func testStockColumnsByWidth() {
        XCTAssertEqual(EntityKeyboardGridMetrics.stockColumns(layoutType: .compact, width: 402.0, containerInsets: self.containerInsets), 8)
        XCTAssertEqual(EntityKeyboardGridMetrics.stockColumns(layoutType: .compact, width: 420.0, containerInsets: self.containerInsets), 9)
        XCTAssertEqual(EntityKeyboardGridMetrics.stockColumns(layoutType: .compact, width: 440.0, containerInsets: self.containerInsets), 10)
        for width: CGFloat in [402.0, 420.0, 440.0] {
            XCTAssertEqual(EntityKeyboardGridMetrics.stockColumns(layoutType: .detailed, width: width, containerInsets: self.containerInsets), 5)
        }
    }

    func testExplicitColumnsFillRow() {
        let width: CGFloat = 402.0
        let pixel = 1.0 / UIScreenScale
        for (layoutType, counts) in [(EmojiPagerContentComponent.ItemLayoutType.compact, [5, 8, 12]), (.detailed, [3, 5, 8])] {
            for n in counts {
                let metrics = EntityKeyboardGridMetrics.emoji(layoutType: layoutType, width: width, containerInsets: self.containerInsets, columns: n)
                XCTAssertEqual(metrics.itemsPerRow, n)
                let rowWidth = metrics.itemInsets.left + metrics.visibleItemSize * CGFloat(n) + metrics.horizontalSpacing * CGFloat(n - 1) + metrics.itemInsets.right
                XCTAssertEqual(rowWidth, width, accuracy: pixel, "\(layoutType) \(n)")
            }
        }
        let threeStickers = EntityKeyboardGridMetrics.emoji(layoutType: .detailed, width: width, containerInsets: self.containerInsets, columns: 3)
        XCTAssertGreaterThan(threeStickers.visibleItemSize, 96.0)
    }

    func testPlaybackGrowsWithCell() {
        let width: CGFloat = 402.0
        let threeStickers = EntityKeyboardGridMetrics.emoji(layoutType: .detailed, width: width, containerInsets: self.containerInsets, columns: 3)
        XCTAssertEqual(threeStickers.playbackItemSize, ceil(threeStickers.visibleItemSize))
        XCTAssertEqual(EntityKeyboardGridMetrics.emoji(layoutType: .detailed, width: width, containerInsets: self.containerInsets, columns: nil).playbackItemSize, 96.0)
        XCTAssertEqual(EntityKeyboardGridMetrics.emoji(layoutType: .compact, width: width, containerInsets: self.containerInsets, columns: nil).playbackItemSize, 48.0)
    }

    func testContentScaleKeepsStockProportion() {
        let width: CGFloat = 402.0
        let stock = EntityKeyboardGridMetrics.emoji(layoutType: .compact, width: width, containerInsets: self.containerInsets, columns: nil)
        let twelve = EntityKeyboardGridMetrics.emoji(layoutType: .compact, width: width, containerInsets: self.containerInsets, columns: 12)
        XCTAssertEqual(EntityKeyboardGridMetrics.contentScale(visibleItemSize: stock.visibleItemSize, stockVisibleItemSize: stock.visibleItemSize), 1.0)
        let scale = EntityKeyboardGridMetrics.contentScale(visibleItemSize: twelve.visibleItemSize, stockVisibleItemSize: stock.visibleItemSize)
        XCTAssertEqual(scale, twelve.visibleItemSize / stock.visibleItemSize, accuracy: 0.0001)

        // Stock: today's font and stars frame exactly.
        XCTAssertEqual(EmojiKeyboardItemLayer.staticEmojiFontSize(scaleFactor: 1.0, contentScale: 1.0), 32.0)
        XCTAssertEqual(EmojiKeyboardItemLayer.starsEffectFrame(contentScale: 1.0), CGRect(x: -3.0, y: -3.0, width: 42.0, height: 42.0))

        // 12 columns: the glyph keeps its stock proportion to the cell, so it fits a cell it used to overflow.
        let font = EmojiKeyboardItemLayer.staticEmojiFontSize(scaleFactor: 1.0, contentScale: scale)
        XCTAssertEqual(font / twelve.visibleItemSize, 32.0 / stock.visibleItemSize, accuracy: 0.0001)
        XCTAssertLessThan(font, twelve.visibleItemSize)
        let stars = EmojiKeyboardItemLayer.starsEffectFrame(contentScale: scale)
        XCTAssertEqual(stars.width / twelve.visibleItemSize, 42.0 / stock.visibleItemSize, accuracy: 0.0001)
        XCTAssertEqual(stars.minX / twelve.visibleItemSize, -3.0 / stock.visibleItemSize, accuracy: 0.0001)
    }

    func testStockColumnsMatchNilAtCommonWidths() {
        for layoutType in [EmojiPagerContentComponent.ItemLayoutType.compact, .detailed] {
            for width: CGFloat in [375.0, 393.0, 402.0, 420.0, 440.0, 1024.0] {
                let stockColumns = EntityKeyboardGridMetrics.stockColumns(layoutType: layoutType, width: width, containerInsets: self.containerInsets)
                let explicit = EntityKeyboardGridMetrics.emoji(layoutType: layoutType, width: width, containerInsets: self.containerInsets, columns: stockColumns)
                let stock = EntityKeyboardGridMetrics.emoji(layoutType: layoutType, width: width, containerInsets: self.containerInsets, columns: nil)
                XCTAssertEqual(explicit, stock, "\(layoutType) \(width)")
                XCTAssertEqual(EntityKeyboardGridMetrics.contentScale(visibleItemSize: explicit.visibleItemSize, stockVisibleItemSize: stock.visibleItemSize), 1.0, "\(layoutType) \(width)")
            }
        }
        for width: CGFloat in [375.0, 393.0, 402.0, 420.0, 440.0, 1024.0] {
            let stock = EntityKeyboardGridMetrics.gifItemsPerRow(width: width, containerInsets: self.containerInsets, columns: nil)
            XCTAssertEqual(EntityKeyboardGridMetrics.gifItemsPerRow(width: width, containerInsets: self.containerInsets, columns: stock), stock)
        }
    }

    func testGifColumns() {
        XCTAssertEqual(EntityKeyboardGridMetrics.gifItemsPerRow(width: 402.0, containerInsets: self.containerInsets, columns: nil), 3)
        XCTAssertEqual(EntityKeyboardGridMetrics.gifItemsPerRow(width: 402.0, containerInsets: self.containerInsets, columns: 2), 2)
        XCTAssertEqual(EntityKeyboardGridMetrics.gifItemsPerRow(width: 402.0, containerInsets: self.containerInsets, columns: 5), 5)
    }
}
