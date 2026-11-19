import CoreGraphics
import Foundation

/// A widget's pixels as 128 pt tiles (spec 2026-10-15 D4), each a CGImage the renderer rasterized into a bitmap context
/// of its own at `scale`. As a task's result it holds the tiles the task changed; as main's frame, every tile.
public struct WidgetFrame {
    public static let tileSize: CGFloat = 128.0

    /// The document size the tiles cover.
    public var size: CGSize
    public var scale: CGFloat
    /// Keyed by `key(row:column:)`.
    public var tiles: [Int: CGImage]
    /// WidgetTreeRenderer.canvas as the tiles were drawn: the view paints the colour from `canvasTop` down.
    public var canvasColor: CGColor? = nil
    public var canvasTop: CGFloat = 0.0
    /// The colour of the drawn widget's bottom-left and bottom-right pixel (1 pt square, unpremultiplied; nil where
    /// transparent): what a bubble's tail continues, as a photo's tail continues the photo.
    public var bottomLeftColor: CGColor? = nil
    public var bottomRightColor: CGColor? = nil

    public static func key(row: Int, column: Int) -> Int {
        return row << 16 | column
    }

    /// The tile's rect in document coordinates: 128 pt, cut to `size` at the right and bottom edges.
    public static func rect(forKey key: Int, size: CGSize) -> CGRect {
        let row = key >> 16, column = key & 0xffff
        let tile = CGRect(x: CGFloat(column) * WidgetFrame.tileSize, y: CGFloat(row) * WidgetFrame.tileSize, width: WidgetFrame.tileSize, height: WidgetFrame.tileSize)
        return tile.intersection(CGRect(origin: .zero, size: size))
    }

    /// Every tile key that covers `size`.
    public static func grid(for size: CGSize) -> [Int] {
        let columns = max(0, Int(ceil(size.width / WidgetFrame.tileSize)))
        let rows = max(0, Int(ceil(size.height / WidgetFrame.tileSize)))
        var keys: [Int] = []
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                keys.append(WidgetFrame.key(row: row, column: column))
            }
        }
        return keys
    }

    public init(size: CGSize, scale: CGFloat, tiles: [Int: CGImage], canvasColor: CGColor? = nil, canvasTop: CGFloat = 0.0, bottomLeftColor: CGColor? = nil, bottomRightColor: CGColor? = nil) {
        self.size = size
        self.scale = scale
        self.tiles = tiles
        self.canvasColor = canvasColor
        self.canvasTop = canvasTop
        self.bottomLeftColor = bottomLeftColor
        self.bottomRightColor = bottomRightColor
    }
}
