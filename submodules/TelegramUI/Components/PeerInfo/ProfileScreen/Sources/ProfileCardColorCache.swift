import Foundation
import UIKit
import ProfileModel

/// The cards' colours over the coloured look's gradient, one `UIColor` per colour (the cost of a fling's header,
/// 2026-11-21). A card samples its backdrop at 8 stops and a recording does it at every vertex, so a fling's tail asked
/// for ~24,000 colours, each needing a new `CGColor`: about 0.3 µs whatever the constructor, most of it Core Graphics'
/// colour-space check. Above the screen's top and below the gradient's edge the backdrop is one colour, so most stops
/// ask for a colour asked for before. That colour, as the object made the first time, comes from here, and UIKit keeps its
/// `CGColor`. The key is the exact components, so a cached colour is the colour `UIColor(_:)` would make. The band's colours
/// change continuously with the scroll, so the cache starts over when it is full.
final class ProfileCardColorCache {
    static let limit = 512

    private struct Key: Hashable {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
    }

    private var colors: [Key: UIColor] = [:]

    var count: Int {
        return self.colors.count
    }

    func color(_ rgb: ProfileRGB) -> UIColor {
        let key = Key(r: rgb.r, g: rgb.g, b: rgb.b)
        if let color = self.colors[key] {
            return color
        }
        if self.colors.count >= ProfileCardColorCache.limit {
            self.colors.removeAll(keepingCapacity: true)
        }
        // `UIColor(_:)` (ProfileBackdropView.swift), spelled out: that file is not in the test library.
        let color = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
        self.colors[key] = color
        return color
    }
}
