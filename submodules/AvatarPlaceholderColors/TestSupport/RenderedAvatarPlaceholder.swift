import Foundation
import UIKit
import AvatarPlaceholderColors

/// The gradient a rendered round placeholder (drawn top to bottom from a `[bottom, top]` pair) has: the index into
/// `avatarPlaceholderGradientColors` whose colours are nearest to the image's near the top of its circle, or nil when
/// gray is nearest.
public func renderedAvatarPlaceholderGradientIndex(_ image: UIImage) -> Int? {
    guard let cgImage = image.cgImage, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        return nil
    }
    let width = cgImage.width
    let height = cgImage.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    // Row 0 of the bitmap is the image's top; sample the middle column a little below the top of the circle, above the
    // letters.
    let row = max(1, height / 12)
    let offset = (row * width + width / 2) * 4
    let sample = (r: CGFloat(pixels[offset]) / 255.0, g: CGFloat(pixels[offset + 1]) / 255.0, b: CGFloat(pixels[offset + 2]) / 255.0)
    let fraction = CGFloat(row) / CGFloat(height)

    func distance(_ colors: [UIColor]) -> CGFloat {
        var bottom: (r: CGFloat, g: CGFloat, b: CGFloat) = (0, 0, 0)
        var top: (r: CGFloat, g: CGFloat, b: CGFloat) = (0, 0, 0)
        colors[0].getRed(&bottom.r, green: &bottom.g, blue: &bottom.b, alpha: nil)
        colors[1].getRed(&top.r, green: &top.g, blue: &top.b, alpha: nil)
        let r = top.r + (bottom.r - top.r) * fraction - sample.r
        let g = top.g + (bottom.g - top.g) * fraction - sample.g
        let b = top.b + (bottom.b - top.b) * fraction - sample.b
        return r * r + g * g + b * b
    }

    var best: (index: Int?, distance: CGFloat) = (nil, distance(avatarPlaceholderGrayscaleColors))
    for (index, colors) in avatarPlaceholderGradientColors.enumerated() {
        let value = distance(colors)
        if value < best.distance {
            best = (index, value)
        }
    }
    return best.index
}
