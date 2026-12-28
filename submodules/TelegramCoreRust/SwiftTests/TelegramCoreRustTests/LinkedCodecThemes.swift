#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedAdapted<T: Encodable>(_ value: T) -> String {
    linkedHex(try! AdaptedPostboxEncoder().encode(value))
}

private func linkedThemeCodecs() -> [String: LinkedCodec] {
    var wallpaper = LinkedCodec(
        decode: { try AdaptedPostboxDecoder().decode(TelegramWallpaperNativeCodable.self, from: $0).value },
        encode: { try AdaptedPostboxEncoder().encode(TelegramWallpaperNativeCodable($0 as! TelegramWallpaper)) }
    )
    wallpaper.probe = { value, input in
        let value = value as! TelegramWallpaper
        let others = (input["records"] as! [String]).map { record in
            try? AdaptedPostboxDecoder().decode(TelegramWallpaperNativeCodable.self, from: linkedData(record)).value
        }
        let replacement = WallpaperSettings(blur: true, motion: true, colors: [1], intensity: 2, rotation: 3, emoticon: "z")
        return [
            "has": value.hasWallpaper,
            "settings": value.settings.map { linkedAdapted($0) as Any } ?? NSNull(),
            "updated": linkedAdapted(TelegramWallpaperNativeCodable(value.withUpdatedSettings(replacement))),
            "basically": String(others.map { other -> Character in
                guard let other else {
                    return "-"
                }
                return value.isBasicallyEqual(to: other) ? "1" : "0"
            })
        ] as [String: Any]
    }
    let theme = LinkedCodec(
        decode: { try AdaptedPostboxDecoder().decode(TelegramThemeNativeCodable.self, from: $0).value },
        encode: { try AdaptedPostboxEncoder().encode(TelegramThemeNativeCodable($0 as! TelegramTheme)) }
    )
    return [
        "wallpaper": wallpaper,
        "theme": theme,
        "themeSettings": linkedCodable(TelegramThemeSettings.self),
        "wallpaperSettings": linkedCodable(WallpaperSettings.self)
    ]
}

func observeLinkedCodecThemes(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        return (input["emoticons"] as! [String]).map { emoticon -> [Any] in
            let value = TelegramWallpaper.emoticonWallpaper(emoticon: emoticon)
            return [linkedAdapted(TelegramWallpaperNativeCodable(value)), UInt32(bitPattern: UInt32.max)]
        }
    }
    return try linkedCodecRun(input, linkedThemeCodecs())
}
#endif
