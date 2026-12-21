import Foundation
import UIKit
import Display

/// The symbols scattered over a collectible username's plate: the app's own icons.
public enum WalletUsernamePatternSymbol: CaseIterable, Hashable {
    case crown
    case heart
    case plane
    case premium
    case gram

    var imageName: String {
        switch self {
        case .crown:
            return "Wallet/UsernamePatternCrown"
        case .heart:
            return "Stories/InputLikeOn"
        case .plane:
            return "Share/QrPlaneIcon"
        case .premium:
            return "Peer Info/PremiumIcon"
        case .gram:
            return "Item List/Icons/Gram"
        }
    }
}

/// A four-pointed sparkle in a 24 × 24 box.
func walletUsernameSparklePath() -> CGPath {
    let path = CGMutablePath()
    let c: CGFloat = 12.0
    let k: CGFloat = 2.0
    path.move(to: CGPoint(x: c, y: 0.0))
    path.addQuadCurve(to: CGPoint(x: 24.0, y: c), control: CGPoint(x: c + k, y: c - k))
    path.addQuadCurve(to: CGPoint(x: c, y: 24.0), control: CGPoint(x: c + k, y: c + k))
    path.addQuadCurve(to: CGPoint(x: 0.0, y: c), control: CGPoint(x: c - k, y: c + k))
    path.addQuadCurve(to: CGPoint(x: c, y: 0.0), control: CGPoint(x: c - k, y: c - k))
    path.closeSubpath()
    return path
}

/// One item of a plate's pattern, at `center` (in the plate's points), fitted into `side` × `side`.
public struct WalletUsernamePatternPlacement: Hashable {
    public enum Item: Hashable {
        case symbol(WalletUsernamePatternSymbol)
        case sparkle
        case dot
    }

    public var item: Item
    public var center: CGPoint
    public var side: CGFloat

    public init(item: Item, center: CGPoint, side: CGFloat) {
        self.item = item
        self.center = center
        self.side = side
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.item)
        hasher.combine(Int(self.center.x * 10.0))
        hasher.combine(Int(self.center.y * 10.0))
        hasher.combine(Int(self.side * 10.0))
    }
}

/// The sheet header's pattern, as in the design: symmetric pairs around the name, whose centre is `center`.
/// The design's offsets are in pixels of an 892-pixel-wide sheet; `width` scales them.
public func walletUsernameHeaderPatternPlacements(center: CGPoint, width: CGFloat) -> [WalletUsernamePatternPlacement] {
    let unit = width / 892.0
    var result: [WalletUsernamePatternPlacement] = []
    func add(_ item: WalletUsernamePatternPlacement.Item, _ dx: CGFloat, _ dy: CGFloat, _ side: CGFloat) {
        result.append(WalletUsernamePatternPlacement(item: item, center: CGPoint(x: center.x + dx * unit, y: center.y + dy * unit), side: side * unit))
    }
    let symbolSide: CGFloat = 42.0
    let pairs: [(CGFloat, CGFloat, WalletUsernamePatternSymbol, WalletUsernamePatternSymbol)] = [
        (168.0, -145.0, .crown, .plane),
        (295.0, -80.0, .premium, .crown),
        (301.0, 22.0, .plane, .gram),
        (248.0, 138.0, .premium, .crown),
        (142.0, 203.0, .heart, .premium),
        (410.0, 99.0, .gram, .premium),
        (413.0, -138.0, .plane, .heart),
    ]
    for (dx, dy, left, right) in pairs {
        add(.symbol(left), -dx, dy, symbolSide)
        add(.symbol(right), dx, dy, symbolSide)
    }
    add(.symbol(.gram), 0.0, -180.0, symbolSide)
    add(.symbol(.plane), 0.0, 160.0, symbolSide)
    for (dx, dy) in [(77.0, -232.0), (155.0, -198.0), (255.0, -140.0), (345.0, 43.0), (244.0, 90.0)] as [(CGFloat, CGFloat)] {
        add(.sparkle, -dx, dy, 18.0)
        add(.sparkle, dx, dy, 18.0)
    }
    for (dx, dy) in [(205.0, -215.0), (360.0, -20.0), (190.0, 250.0)] as [(CGFloat, CGFloat)] {
        add(.dot, -dx, dy, 7.0)
        add(.dot, dx, dy, 7.0)
    }
    return result
}

/// A grid tile's pattern, as in the design: three symbols above the name, three below, dots at the top and bottom.
public func walletUsernameTilePatternPlacements(size: CGSize) -> [WalletUsernamePatternPlacement] {
    let side = min(size.width, size.height)
    var result: [WalletUsernamePatternPlacement] = []
    func add(_ item: WalletUsernamePatternPlacement.Item, _ x: CGFloat, _ y: CGFloat, _ itemSide: CGFloat) {
        result.append(WalletUsernamePatternPlacement(item: item, center: CGPoint(x: size.width * x, y: size.height * y), side: side * itemSide))
    }
    add(.symbol(.crown), 0.19, 0.18, 0.1)
    add(.symbol(.gram), 0.5, 0.14, 0.1)
    add(.symbol(.plane), 0.82, 0.18, 0.1)
    add(.symbol(.plane), 0.19, 0.82, 0.1)
    add(.symbol(.heart), 0.5, 0.85, 0.1)
    add(.symbol(.premium), 0.82, 0.82, 0.1)
    for (x, y) in [(0.34, 0.09), (0.66, 0.09), (0.34, 0.91), (0.66, 0.91)] as [(CGFloat, CGFloat)] {
        add(.dot, x, y, 0.024)
    }
    return result
}

private var walletUsernameTrimmedSymbolImages: [WalletUsernamePatternSymbol: UIImage] = [:]

/// The symbol's icon without its transparent margins, which differ from icon to icon: the pattern fits each one by
/// what is drawn, so that they come out the same size.
private func walletUsernameTrimmedSymbolImage(_ symbol: WalletUsernamePatternSymbol) -> UIImage? {
    if let image = walletUsernameTrimmedSymbolImages[symbol] {
        return image
    }
    guard let image = UIImage(bundleImageName: symbol.imageName), let cgImage = image.cgImage else {
        return nil
    }
    let width = cgImage.width
    let height = cgImage.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    var minX = width, minY = height, maxX = -1, maxY = -1
    if drawn {
        for y in 0 ..< height {
            for x in 0 ..< width where pixels[(y * width + x) * 4 + 3] > 8 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
    }
    var result = image
    if maxX >= minX, maxY >= minY, let cropped = cgImage.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) {
        result = UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }
    walletUsernameTrimmedSymbolImages[symbol] = result
    return result
}

private struct WalletUsernamePatternKey: Hashable {
    let width: Int
    let height: Int
    let color: UInt32
    let alpha: Int
    let placements: [WalletUsernamePatternPlacement]
    let clear: [Int]
}

private var walletUsernamePatternCache: [WalletUsernamePatternKey: UIImage] = [:]

/// The plate's pattern: `placements`, but those whose centre is in `clearRect` (the name), drawn in `color`.
func walletUsernamePatternImage(size: CGSize, color: UIColor, placements: [WalletUsernamePatternPlacement], clearRect: CGRect?) -> UIImage? {
    guard size.width >= 1.0, size.height >= 1.0 else {
        return nil
    }
    var rgba: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    color.getRed(&rgba.0, green: &rgba.1, blue: &rgba.2, alpha: &rgba.3)
    let key = WalletUsernamePatternKey(
        width: Int(size.width),
        height: Int(size.height),
        color: color.rgb,
        alpha: Int(rgba.3 * 100.0),
        placements: placements,
        clear: clearRect.map { [Int($0.minX), Int($0.minY), Int($0.width), Int($0.height)] } ?? []
    )
    if let image = walletUsernamePatternCache[key] {
        return image
    }
    if walletUsernamePatternCache.count > 32 {
        walletUsernamePatternCache.removeAll()
    }
    let image = generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(color.cgColor)

        var symbolImages: [WalletUsernamePatternSymbol: UIImage] = [:]
        for symbol in WalletUsernamePatternSymbol.allCases {
            if let image = walletUsernameTrimmedSymbolImage(symbol).flatMap({ generateTintedImage(image: $0, color: color) }) {
                symbolImages[symbol] = image
            }
        }
        let sparkle = walletUsernameSparklePath()

        for placement in placements {
            if let clearRect, clearRect.contains(placement.center) {
                continue
            }
            let point = placement.center
            let side = placement.side
            switch placement.item {
            case let .symbol(symbol):
                guard let image = symbolImages[symbol], let cgImage = image.cgImage, image.size.width > 0.0, image.size.height > 0.0 else {
                    continue
                }
                let fit = side / max(image.size.width, image.size.height)
                let imageSize = CGSize(width: image.size.width * fit, height: image.size.height * fit)
                context.saveGState()
                context.translateBy(x: point.x, y: point.y)
                // The context is flipped to UIKit's coordinates; CGImages draw bottom-up.
                context.scaleBy(x: 1.0, y: -1.0)
                context.draw(cgImage, in: CGRect(x: -imageSize.width / 2.0, y: -imageSize.height / 2.0, width: imageSize.width, height: imageSize.height))
                context.restoreGState()
            case .sparkle:
                context.saveGState()
                context.translateBy(x: point.x, y: point.y)
                context.scaleBy(x: side / 24.0, y: side / 24.0)
                context.translateBy(x: -12.0, y: -12.0)
                context.addPath(sparkle)
                context.fillPath()
                context.restoreGState()
            case .dot:
                context.fillEllipse(in: CGRect(x: point.x - side / 2.0, y: point.y - side / 2.0, width: side, height: side))
            }
        }
    })
    if let image {
        walletUsernamePatternCache[key] = image
    }
    return image
}
