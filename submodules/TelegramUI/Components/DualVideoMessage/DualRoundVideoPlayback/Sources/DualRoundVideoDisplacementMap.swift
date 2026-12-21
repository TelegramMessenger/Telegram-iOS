import Foundation
import UIKit
import QuartzCore
import Display

/// Maps for the private `displacementMap` filter (`CALayer.displacementMap()`), encoded as `SpaceWarpView` and the
/// liquid glass encode theirs: red and green carry an offset's x and y as `0.5 + 0.5 · offset / amount` (clamped),
/// blue and alpha are 1 (the filter scales its output by blue: a map with blue 0.5 left the picture half opaque).
///
/// An offset here is where the picture is sampled from, relative to the point drawn (`source − point`), in the
/// container's points. The filter's `inputAmount` turns it back: see `inputAmountPerAmount`.
enum DualRoundVideoDisplacementMap {
    /// The name of the map's sublayer, which the filter reads (`inputSourceSublayerName`).
    static let mapLayerName = "dualRoundVideoDisplacementMap"
    /// The filter's name, for `filters.<name>.inputAmount`.
    static let filterName = "dualRoundVideoDisplacement"
    /// `inputAmount = inputAmountPerAmount · amount` makes the picture sampled at `point + offset`. Measured (iOS 26
    /// simulator, the chat smoke harness's `calibrate` mode): the filter samples at `point + (R − 0.5) · inputAmount`
    /// (likewise G), in the filtered layer's own points, so it follows the layer's transform. The map holds
    /// `offset / amount` around 0.5 with a half-range of 0.5: twice the amount, positive.
    static let inputAmountPerAmount: CGFloat = 2.0

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// BGRA in memory: one `UInt32` per texel is `A << 24 | R << 16 | G << 8 | B`.
    private static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
    /// No offset: R = G = 128, B = A = 255.
    static let neutral: UInt32 = 0xFF8080FF

    /// One channel of an offset: 0 … 255.
    @inline(__always)
    static func encode(_ offset: CGFloat, amount: CGFloat) -> UInt32 {
        let normalized = amount > 0.0 ? min(max(offset / amount, -1.0), 1.0) : 0.0
        return UInt32((127.5 + 127.5 * normalized).rounded(.toNearestOrAwayFromZero))
    }

    @inline(__always)
    static func texel(_ offset: CGVector, amount: CGFloat) -> UInt32 {
        return 0xFF0000FF | (self.encode(offset.dx, amount: amount) << 16) | (self.encode(offset.dy, amount: amount) << 8)
    }

    /// A `width`×`height` map of `offset(x, y)` (texel indices, row 0 at the top).
    static func image(width: Int, height: Int, amount: CGFloat, offset: (Int, Int) -> CGVector) -> CGImage? {
        var texels = [UInt32](repeating: self.neutral, count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                texels[y * width + x] = self.texel(offset(x, y), amount: amount)
            }
        }
        return self.image(width: width, height: height, texels: texels)
    }

    /// A map of texels already encoded (`texel(_:amount:)`, `neutral`), row 0 at the top.
    static func image(width: Int, height: Int, texels: [UInt32]) -> CGImage? {
        guard width > 0, height > 0, texels.count == width * height else {
            return nil
        }
        let data = texels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: self.colorSpace, bitmapInfo: self.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The filter for a container whose map is its sublayer `mapLayerName`; nil where the system has none.
    static func makeFilter(amount: CGFloat) -> NSObject? {
        guard let filter = CALayer.displacementMap() else {
            return nil
        }
        filter.setValue(self.filterName, forKey: "name")
        filter.setValue(self.mapLayerName, forKey: "inputSourceSublayerName")
        filter.setValue((self.inputAmountPerAmount * amount) as NSNumber, forKey: "inputAmount")
        filter.setValue(NSValue(cgPoint: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        return filter
    }

    /// Changes the amount of the filter `makeFilter` put on `layer`.
    static func setAmount(_ amount: CGFloat, on layer: CALayer) {
        layer.setValue((self.inputAmountPerAmount * amount) as NSNumber, forKeyPath: "filters.\(self.filterName).inputAmount")
    }
}
