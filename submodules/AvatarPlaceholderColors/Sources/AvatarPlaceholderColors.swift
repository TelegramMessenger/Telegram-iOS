import Foundation
import UIKit
import TelegramCore

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255.0, green: CGFloat((rgb >> 8) & 0xff) / 255.0, blue: CGFloat(rgb & 0xff) / 255.0, alpha: 1.0)
    }
}

/// The gradients of a peer's placeholder avatar (the circle with its initials), each `[bottom, top]`.
/// `AvatarNode` and the extensions that draw placeholders (notifications, Siri intents, widgets) all pick one with
/// `avatarPlaceholderGradientIndex`, so a peer without a photo has the same colour in the app and in them.
public let avatarPlaceholderGradientColors: [[UIColor]] = [
    [UIColor(rgb: 0xff516a), UIColor(rgb: 0xff885e)],
    [UIColor(rgb: 0xffa85c), UIColor(rgb: 0xffcd6a)],
    [UIColor(rgb: 0x665fff), UIColor(rgb: 0x82b1ff)],
    [UIColor(rgb: 0x54cb68), UIColor(rgb: 0xa0de7e)],
    [UIColor(rgb: 0x4acccd), UIColor(rgb: 0x00fcfd)],
    [UIColor(rgb: 0x2a9ef1), UIColor(rgb: 0x72d5fd)],
    [UIColor(rgb: 0xd669ed), UIColor(rgb: 0xe0a2f3)],
]

/// The placeholder of a peer that has no gradient (`avatarPlaceholderGradientIndex` returns nil), `[bottom, top]`.
public let avatarPlaceholderGrayscaleColors: [UIColor] = [
    UIColor(rgb: 0xb1b1b1), UIColor(rgb: 0xcdcdcd)
]

/// The gradient for `color`'s hue, for name colours that have no fixed place in the palette.
public func avatarPlaceholderGradientIndex(color: UIColor) -> Int {
    var hue: CGFloat = 0.0
    if !color.getHue(&hue, saturation: nil, brightness: nil, alpha: nil) {
        hue = 0.0
    }
    if hue > 0.9 || hue < 0.02 {
        return 0
    } else if hue < 0.1 {
        return 1
    } else if hue < 0.4 {
        return 3
    } else if hue < 0.5 {
        return 4
    } else if hue < 0.6 {
        return 5
    } else if hue < 0.75 {
        return 2
    } else {
        return 6
    }
}

/// The index into `avatarPlaceholderGradientColors` for a name colour. A preset above 13 has no fixed place in the
/// palette: `presetMainColor` gives its main colour from the account's reply colour options, and the gradient follows its
/// hue. Without `presetMainColor` such a preset takes the gradient of its raw value.
public func avatarPlaceholderGradientIndex(nameColor: PeerColor, presetMainColor: ((PeerNameColor) -> UIColor)?) -> Int {
    let count = avatarPlaceholderGradientColors.count
    switch nameColor {
    case let .preset(color):
        if let presetMainColor, color.rawValue > 13 {
            return avatarPlaceholderGradientIndex(color: presetMainColor(color)) % count
        } else {
            // Non-negative for a raw value out of range, which would otherwise index outside the palette.
            return (Int(color.rawValue) % count + count) % count
        }
    case let .collectible(collectibleColor):
        return avatarPlaceholderGradientIndex(color: UIColor(rgb: collectibleColor.accentColor)) % count
    }
}

/// The index into `avatarPlaceholderGradientColors` of a peer's placeholder, or nil for a peer that has none (the
/// `.max` namespace, drawn gray).
///
/// `nameColor` is the peer's `nameColor`, which users and channels derive from their id when they have no colour of
/// their own; basic groups have none and take the gradient from their id.
public func avatarPlaceholderGradientIndex(peerId: EnginePeer.Id, nameColor: PeerColor?, presetMainColor: ((PeerNameColor) -> UIColor)?) -> Int? {
    if peerId.namespace == .max {
        return nil
    }
    if let nameColor {
        return avatarPlaceholderGradientIndex(nameColor: nameColor, presetMainColor: presetMainColor)
    } else {
        return abs(Int(clamping: peerId.id._internalGetInt64Value())) % avatarPlaceholderGradientColors.count
    }
}

/// The index into `avatarPlaceholderGradientColors` of `peer`'s placeholder as `AvatarNode` picks it, for a process
/// without an `AccountContext`: presets above 13 take their colour from the account's reply colour options
/// (`currentAvailableColorOptions(transaction:scope: .replies)`). Nil for a peer drawn gray.
public func avatarPlaceholderGradientIndex(peer: EnginePeer, availableReplyColors: EngineAvailableColorOptions) -> Int? {
    return avatarPlaceholderGradientIndex(peerId: peer.id, nameColor: peer.nameColor, presetMainColor: { color in
        return avatarPlaceholderPresetMainColor(color, availableReplyColors: availableReplyColors)
    })
}

/// The colours of a placeholder, `[bottom, top]`: the gradient of `gradientIndex`, or gray for none (or one out of range).
public func avatarPlaceholderColors(gradientIndex: Int?) -> [UIColor] {
    if let gradientIndex, avatarPlaceholderGradientColors.indices.contains(gradientIndex) {
        return avatarPlaceholderGradientColors[gradientIndex]
    } else {
        return avatarPlaceholderGrayscaleColors
    }
}

/// The part of a cache key that identifies a rendered placeholder: peers with the same letters can have different
/// gradients, so a placeholder cached by its letters alone would show one peer's colour for another.
public func avatarPlaceholderCacheKey(letters: [String], gradientIndex: Int?) -> String {
    return "\(gradientIndex.flatMap { "\($0)" } ?? "gray")-\(letters.joined(separator: ","))"
}

/// The main colour of a preset above 13 in the account's reply colour options, as `PeerNameColors.get(_:)`
/// (AccountContext) gives it, for a process without an `AccountContext`: the first background colour of the option, or
/// `PeerNameColors`' fallback blue when the options do not have it.
public func avatarPlaceholderPresetMainColor(_ color: PeerNameColor, availableReplyColors: EngineAvailableColorOptions) -> UIColor {
    if let option = availableReplyColors.options.last(where: { $0.key == color.rawValue && !$0.value.light.background.colors.isEmpty }) {
        return UIColor(rgb: option.value.light.background.colors[0])
    } else {
        return UIColor(rgb: 0x368ad1)
    }
}
