import Foundation
import CoreGraphics

public struct ChatListV2EdgeInsets: Equatable {
    public var top: CGFloat
    public var bottom: CGFloat

    public init(top: CGFloat, bottom: CGFloat) {
        self.top = top
        self.bottom = bottom
    }
}

/// A visible row for the indicator: its index, its edge (the top row's top, the bottom row's bottom) and its height.
public struct ChatListV2ScrollIndicatorItem: Equatable {
    public var index: Int
    public var offset: CGFloat
    public var height: CGFloat

    public init(index: Int, offset: CGFloat, height: CGFloat) {
        self.index = index
        self.offset = offset
        self.height = height
    }
}

/// The scroll indicator's frame, or nil when the list fits (`ListViewImpl`, ListView.swift:4594-4712): the content is
/// estimated at 44 pt a row from the first and last visible rows, the indicator 3 pt wide, 3 pt from the side, at
/// least 12 pt tall (6 at the ends); with `followsOverscroll` its top follows the first row pulled below the inset.
public func chatListV2ScrollIndicatorFrame(size: CGSize, insets: ChatListV2EdgeInsets, indicatorInsets: ChatListV2EdgeInsets, sideInset: CGFloat, topItem: ChatListV2ScrollIndicatorItem, bottomItem: ChatListV2ScrollIndicatorItem, itemCount: Int, followsOverscroll: Bool) -> CGRect? {
    let averageRangeItemHeight: CGFloat = 44.0

    let upperItemsHeight = floor(averageRangeItemHeight * CGFloat(topItem.index))
    let approximateContentHeight = CGFloat(itemCount) * averageRangeItemHeight

    var convertedTopBoundary: CGFloat
    if topItem.offset < insets.top {
        convertedTopBoundary = (topItem.offset - insets.top) * averageRangeItemHeight / topItem.height
    } else {
        convertedTopBoundary = topItem.offset - insets.top
    }
    convertedTopBoundary -= upperItemsHeight
    let approximateOffset = -convertedTopBoundary

    var convertedBottomBoundary: CGFloat
    if bottomItem.offset > size.height - insets.bottom {
        convertedBottomBoundary = ((size.height - insets.bottom) - bottomItem.offset) * averageRangeItemHeight / bottomItem.height
    } else {
        convertedBottomBoundary = (size.height - insets.bottom) - bottomItem.offset
    }
    convertedBottomBoundary += CGFloat(bottomItem.index + 1) * averageRangeItemHeight

    let approximateVisibleHeight = max(0.0, convertedBottomBoundary - approximateOffset)
    let approximateScrollingProgress = approximateOffset / (approximateContentHeight - approximateVisibleHeight)

    let indicatorSideInset: CGFloat = 3.0 + sideInset
    var indicatorTopInset: CGFloat = 3.0
    if followsOverscroll && topItem.index == 0 {
        indicatorTopInset = max(topItem.offset + 3.0 - insets.top, 3.0)
    }
    let indicatorBottomInset: CGFloat = 3.0
    let minIndicatorContentHeight: CGFloat = 12.0
    let minIndicatorHeight: CGFloat = 6.0

    let visibleHeightWithoutIndicatorInsets = size.height - indicatorInsets.top - indicatorInsets.bottom - indicatorTopInset - indicatorBottomInset
    let indicatorHeight: CGFloat
    if approximateContentHeight <= 0.0 {
        indicatorHeight = 0.0
    } else {
        indicatorHeight = max(minIndicatorContentHeight, floor(visibleHeightWithoutIndicatorInsets * (size.height - insets.top - insets.bottom) / approximateContentHeight))
    }

    let upperBound = indicatorInsets.top + indicatorTopInset
    let lowerBound = size.height - indicatorInsets.bottom - indicatorTopInset - indicatorBottomInset - indicatorHeight
    let indicatorOffset = ceil(upperBound * (1.0 - approximateScrollingProgress) + lowerBound * approximateScrollingProgress)

    var indicatorFrame = CGRect(origin: CGPoint(x: size.width - 3.0 - indicatorSideInset, y: indicatorOffset), size: CGSize(width: 3.0, height: indicatorHeight))
    if indicatorFrame.minY < indicatorInsets.top + indicatorTopInset {
        indicatorFrame.size.height -= indicatorInsets.top + indicatorTopInset - indicatorFrame.minY
        indicatorFrame.origin.y = indicatorInsets.top + indicatorTopInset
        indicatorFrame.size.height = max(minIndicatorHeight, indicatorFrame.height)
    }
    if indicatorFrame.maxY > size.height - (indicatorInsets.bottom + indicatorTopInset + indicatorBottomInset) {
        indicatorFrame.size.height -= indicatorFrame.maxY - (size.height - (indicatorInsets.bottom + indicatorTopInset))
        indicatorFrame.size.height = max(minIndicatorHeight, indicatorFrame.height)
        indicatorFrame.origin.y = size.height - (indicatorInsets.bottom + indicatorBottomInset) - indicatorFrame.height
    }
    if indicatorFrame.origin.y.isNaN {
        indicatorFrame.origin.y = indicatorTopInset
    }
    if indicatorHeight >= visibleHeightWithoutIndicatorInsets {
        return nil
    }
    return indicatorFrame
}
