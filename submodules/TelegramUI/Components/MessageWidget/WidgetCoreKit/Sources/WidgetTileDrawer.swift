import CoreGraphics
import Foundation
import MessageWidgetRendering
import WidgetCoreValues
import WidgetRuntimeIOS

/// Draws a renderer's changes since its last draw as tiles. Where the widget's work runs, never on main (spec D2).
/// Nothing draws in `CALayer.draw(in:)`: LiteHTML's shadow code assumes an identity base CTM, which a layer's backing
/// context does not have at 2x/3x. Memory follows the widget's area (at most 900 pt high), not its CSS.
public final class WidgetTileDrawer {
    public let scale: CGFloat
    /// What the last draw was of: the renderer's generation and the document size.
    private var drawnGeneration: UInt64 = .max
    private var drawnSize: CGSize = .zero
    private var drawnCanvas: (color: CGColor, top: CGFloat)?
    private var drawnCorners: (left: CGColor?, right: CGColor?) = (nil, nil)

    public init(scale: CGFloat) {
        self.scale = scale
    }

    /// Whether `renderer` changed since the last draw (or was never drawn).
    public func needsDraw(_ renderer: WidgetTreeRenderer) -> Bool {
        return renderer.generation != self.drawnGeneration || renderer.documentSize != self.drawnSize
    }

    /// The tiles that changed since the last draw: every tile when the size changed (or on the first draw), else those
    /// the renderer's changed rects touch; none when nothing changed. A tile that cannot be drawn (nothing published
    /// yet) draws nothing: the result is the last size with no tiles, so main keeps the last frame.
    public func draw(_ renderer: WidgetTreeRenderer) -> WidgetFrame {
        let unchanged = WidgetFrame(size: self.drawnSize, scale: self.scale, tiles: [:], canvasColor: self.drawnCanvas?.color, canvasTop: self.drawnCanvas?.top ?? 0.0, bottomLeftColor: self.drawnCorners.left, bottomRightColor: self.drawnCorners.right)
        let size = renderer.documentSize
        let generation = renderer.generation
        if generation == self.drawnGeneration && size == self.drawnSize {
            return unchanged
        }
        let full = size != self.drawnSize || self.drawnGeneration == .max
        let dirty: [CGRect]? = full ? nil : renderer.changedRects(since: self.drawnGeneration)
        let keys = WidgetFrame.grid(for: size).filter { key in
            let rect = WidgetFrame.rect(forKey: key, size: size)
            return dirty.map { dirty in dirty.contains(where: { $0.intersects(rect) }) } ?? true
        }
        // The tiles are drawn in parallel (the user's goal, 2026-10-19: minimal boot and update latency; a boot draws
        // every tile, ~2/3 of the slowest boots' time): a published tree paints on any thread, and each tile is a
        // bitmap of its own. They share one effect store, so a filter or backdrop several tiles show is made once.
        let scale = self.scale
        let effects = WREffectStore()
        let images = UnsafeMutableBufferPointer<CGImage?>.allocate(capacity: keys.count)
        images.initialize(repeating: nil)
        defer {
            images.deinitialize()
            images.deallocate()
        }
        if keys.count > 1 {
            DispatchQueue.concurrentPerform(iterations: keys.count) { i in
                images[i] = renderer.image(rect: WidgetFrame.rect(forKey: keys[i], size: size), scale: scale, effects: effects)
            }
        } else if let key = keys.first {
            images[0] = renderer.image(rect: WidgetFrame.rect(forKey: key, size: size), scale: scale, effects: effects)
        }
        var tiles: [Int: CGImage] = [:]
        for (i, key) in keys.enumerated() {
            guard let image = images[i] else {
                return unchanged
            }
            tiles[key] = image
        }
        self.drawnGeneration = generation
        self.drawnSize = size
        self.drawnCanvas = renderer.canvas
        if size.width >= 1.0 && size.height >= 1.0 {
            // From the tiles just drawn; a corner whose tile was not drawn keeps its colour, its pixels unchanged (a new
            // size draws every tile).
            let scale = self.scale
            func corner(_ point: CGPoint, kept: CGColor?) -> CGColor? {
                let key = WidgetFrame.key(row: Int(point.y / WidgetFrame.tileSize), column: Int(point.x / WidgetFrame.tileSize))
                guard let image = tiles[key] else {
                    return kept
                }
                return WidgetTileDrawer.color(of: image, tile: WidgetFrame.rect(forKey: key, size: size), at: point, scale: scale)
            }
            self.drawnCorners = (corner(CGPoint(x: 0.0, y: size.height - 1.0), kept: self.drawnCorners.left),
                                 corner(CGPoint(x: size.width - 1.0, y: size.height - 1.0), kept: self.drawnCorners.right))
        } else {
            self.drawnCorners = (nil, nil)
        }
        return WidgetFrame(size: size, scale: self.scale, tiles: tiles, canvasColor: self.drawnCanvas?.color, canvasTop: self.drawnCanvas?.top ?? 0.0, bottomLeftColor: self.drawnCorners.left, bottomRightColor: self.drawnCorners.right)
    }

    /// The colour of the 1 pt square at `point` (document coordinates) in `image`, the tile drawn of `tile` at `scale`:
    /// its pixels averaged (8 bits a channel), unpremultiplied; nil where it is transparent.
    public static func color(of image: CGImage, tile: CGRect, at point: CGPoint, scale: CGFloat) -> CGColor? {
        let x0 = max(0, Int(floor((point.x - tile.minX) * scale))), x1 = min(image.width, Int(ceil((point.x + 1.0 - tile.minX) * scale)))
        let y0 = max(0, Int(floor((point.y - tile.minY) * scale))), y1 = min(image.height, Int(ceil((point.y + 1.0 - tile.minY) * scale)))
        guard x1 > x0, y1 > y0, let block = image.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)) else {
            return nil
        }
        let width = x1 - x0, height = y1 - y0
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(block, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else {
            return nil
        }
        let count = width * height
        var sums = [0, 0, 0, 0]
        for i in 0 ..< count {
            for c in 0 ..< 4 {
                sums[c] += Int(pixels[i * 4 + c])
            }
        }
        let pixel = sums.map { ($0 + count / 2) / count }
        guard pixel[3] > 0 else {
            return nil
        }
        let alpha = CGFloat(pixel[3]) / 255.0
        let channel: (Int) -> CGFloat = { min(1.0, CGFloat($0) / 255.0 / alpha) }
        return CGColor(srgbRed: channel(pixel[0]), green: channel(pixel[1]), blue: channel(pixel[2]), alpha: alpha)
    }
}
