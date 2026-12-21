import Foundation
import CoreGraphics

/// One of the two pictures of the side-by-side file's frame: the main side (the left camera's, large) or the secondary
/// side (the other camera's, small).
public enum DualRoundVideoFrameSide: Equatable {
    case main
    case secondary
}

/// Where each side sits in the file's frame, in file pixels with y down. Each side holds its camera's picture over the
/// camera's item's canvas square (the circle plus `canvasInset` each side), as the compositor fills that item.
public struct DualRoundVideoFrameGeometry: Codable, Equatable {
    public var width: Int
    public var height: Int
    public var main: CGRect
    public var secondary: CGRect

    /// The secondary side's edge in pixels: a 224 circle with the main side's canvas margin (spec, F-C), so a flip,
    /// which draws each face over the whole shape, never smears that face's edge.
    public static let secondarySide = 272

    /// 848×848: main `(0, 0, 576, 576)`, secondary `(576, 0, 272, 272)`, the rest constant white. Square because the
    /// server keeps `round_message` only for a square file. Its limit of 640 px a side does not apply to a video that
    /// carries display metadata (layer 239; checked on the test server 2026-12-17).
    public static let standard = DualRoundVideoFrameGeometry(
        width: 576 + secondarySide,
        height: 576 + secondarySide,
        main: CGRect(x: 0, y: 0, width: 576, height: 576),
        secondary: CGRect(x: 576, y: 0, width: secondarySide, height: secondarySide)
    )

    public init(width: Int, height: Int, main: CGRect, secondary: CGRect) {
        self.width = width
        self.height = height
        self.main = main
        self.secondary = secondary
    }

    /// The frame has a size, and each side has a size and lies inside the frame, an edge that touches the frame's
    /// edge included (the standard secondary side ends exactly at the right one). What a recorded message's metadata
    /// must hold for it to play dual; a zero or negative frame size, a NaN or a side that leaves the frame does not (a side
    /// is read standardized, so a negative size on a side inside the frame passes).
    public var isSane: Bool {
        guard self.width > 0, self.height > 0 else {
            return false
        }
        let frame = CGRect(x: 0.0, y: 0.0, width: CGFloat(self.width), height: CGFloat(self.height))
        for rect in [self.main, self.secondary] {
            guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite else {
                return false
            }
            guard rect.width > 0.0, rect.height > 0.0, rect.minX >= frame.minX, rect.minY >= frame.minY, rect.maxX <= frame.maxX, rect.maxY <= frame.maxY else {
                return false
            }
        }
        return true
    }

    public func rect(of side: DualRoundVideoFrameSide) -> CGRect {
        switch side {
        case .main:
            return self.main
        case .secondary:
            return self.secondary
        }
    }

    /// The side as a part of the frame's unit square, y down: a layer's `contentsRect` that shows only that side.
    public func contentsRect(of side: DualRoundVideoFrameSide) -> CGRect {
        let rect = self.rect(of: side)
        let width = CGFloat(self.width)
        let height = CGFloat(self.height)
        return CGRect(x: rect.minX / width, y: rect.minY / height, width: rect.width / width, height: rect.height / height)
    }
}
