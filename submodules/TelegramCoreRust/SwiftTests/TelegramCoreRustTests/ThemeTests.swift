import XCTest
import Postbox
@testable import TelegramCore

final class ThemeTests: XCTestCase {
    private let settings = WallpaperSettings(blur: true, motion: false, colors: [0xffffffff, 0x80000000, 7], intensity: -45, rotation: 270, emoticon: "🌧")
    private let night = TelegramThemeSettings(baseTheme: .night, accentColor: 0xffffffff, outgoingAccentColor: 0x80000000, messageColors: [0x80ffffff, 0x40, 0xffffffff], animateMessageColors: true, wallpaper: .color(0x123456))
    private let day = TelegramThemeSettings(baseTheme: .day, accentColor: 7, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: nil)

    private func fields(_ data: Data) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: data))
    }

    private func record<T: Decodable>(_ type: T.Type, _ write: (PostboxEncoder) -> Void) throws -> T {
        let encoder = PostboxEncoder()
        write(encoder)
        return try AdaptedPostboxDecoder().decode(type, from: encoder.makeData())
    }

    private func file(_ id: Int64, resource: Int64 = 51) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: resource), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: "image/png", size: 800, attributes: [], alternativeRepresentations: [])
    }

    private func wallpaperFile() -> TelegramWallpaper.File {
        .init(id: 17, accessHash: -88, isCreator: true, isDefault: false, isPattern: true, isDark: true,
              slug: "ink", file: file(82), settings: settings)
    }

    func testLegacyMessagePairsAndModernArrayPrecedence() throws {
        func decode(_ colors: [Int32]?, bottom: Int32?) throws -> TelegramThemeSettings {
            try record(TelegramThemeSettings.self) {
                $0.encodeInt32(99, forKey: "baseTheme")
                $0.encodeInt32(-1, forKey: "accent")
                $0.encodeInt32(.min, forKey: "topMessage")
                if let bottom { $0.encodeInt32(bottom, forKey: "bottomMessage") }
                if let colors { $0.encodeInt32Array(colors, forKey: "messageColors") }
            }
        }
        let legacy = try decode(nil, bottom: -2)
        XCTAssertEqual(legacy.baseTheme, .classic)
        XCTAssertEqual(legacy.accentColor, UInt32.max)
        XCTAssertNil(legacy.outgoingAccentColor)
        XCTAssertNil(legacy.wallpaper)
        XCTAssertFalse(legacy.animateMessageColors)
        XCTAssertEqual(legacy.messageColors, [0x80000000, 0xfffffffe])
        XCTAssertEqual(try decode([], bottom: 3).messageColors, [0x80000000, 3])
        XCTAssertEqual(try decode([7, 8, 9], bottom: 3).messageColors, [7, 8, 9])
        XCTAssertEqual(try decode(nil, bottom: nil).messageColors, [])
    }

    func testThemeSettingsUseSignedPostboxValuesAndCurrentKeys() throws {
        let data = try AdaptedPostboxEncoder().encode(night)
        let wire = fields(data)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("baseTheme"), 2)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("accent"), -1)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("outgoingAccent"), .min)
        XCTAssertEqual(wire.decodeInt32ArrayForKey("messageColors"), [-2130706433, 64, -1])
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("animateMessageColors"), 1)
        XCTAssertFalse(wire.containsKey("topMessage"))
        XCTAssertFalse(wire.containsKey("bottomMessage"))
        XCTAssertEqual(wire.decode(TelegramWallpaperNativeCodable.self, forKey: "wallpaper")?.value, .color(0x123456))
        XCTAssertEqual(try AdaptedPostboxDecoder().decode(TelegramThemeSettings.self, from: data), night)
        let sparse = fields(try AdaptedPostboxEncoder().encode(day))
        XCTAssertTrue(sparse.decodeNilForKey("outgoingAccent"))
        XCTAssertFalse(sparse.containsKey("wallpaper"))
        XCTAssertEqual(sparse.decodeOptionalInt32ForKey("animateMessageColors"), 0)
    }

    func testLegacySingleSettingIsUsedOnlyWhenArrayIsAbsent() throws {
        func theme(_ array: [TelegramThemeSettings]?) throws -> TelegramTheme {
            try record(TelegramThemeNativeCodable.self) {
                $0.encodeInt64(9_007_199_254_740_993, forKey: "id")
                $0.encodeInt64(-90, forKey: "accessHash")
                $0.encodeString("sky", forKey: "slug")
                $0.encodeString("Sky", forKey: "title")
                $0.encode(self.day, forKey: "settings")
                if let array { $0.encodeArray(array, forKey: "settingsArray") }
                $0.encodeInt32(0, forKey: "isCreator")
                $0.encodeInt32(-1, forKey: "isDefault")
            }.value
        }
        let legacy = try theme(nil)
        XCTAssertEqual(legacy.id, 9_007_199_254_740_993)
        XCTAssertEqual(legacy.settings, [day])
        XCTAssertFalse(legacy.isCreator)
        XCTAssertTrue(legacy.isDefault)
        XCTAssertNil(legacy.emoticon)
        XCTAssertNil(legacy.installCount)
        XCTAssertEqual(try theme([night]).settings, [night])
        XCTAssertEqual(try theme([]).settings, [])
        let wire = fields(try AdaptedPostboxEncoder().encode(TelegramThemeNativeCodable(legacy)))
        XCTAssertTrue(wire.decodeNilForKey("file"))
        XCTAssertFalse(wire.containsKey("settings"))
        XCTAssertEqual(wire.decodeArray([TelegramThemeSettings].self, forKey: "settingsArray"), [day])
    }

    func testThemeFileAndOrderedChatThemeCache() throws {
        initializeAccountManagement()
        let theme = TelegramTheme(id: 11, accessHash: -1, slug: "moon", emoticon: "🌙", title: "Moon", file: file(82), settings: [night, day], isCreator: true, isDefault: false, installCount: 18)
        let other = TelegramTheme(id: 12, accessHash: 0, slug: "sun", emoticon: nil, title: "Sun", file: nil, settings: nil, isCreator: false, isDefault: true, installCount: nil)
        let data = try AdaptedPostboxEncoder().encode(ChatThemes(chatThemes: [theme, other], hash: Int64.max))
        let wire = fields(data)
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("h"), Int64.max)
        XCTAssertEqual(wire.decodeArray([TelegramThemeNativeCodable].self, forKey: "c")?.map { $0.value.id }, [11, 12])
        let decoded = try AdaptedPostboxDecoder().decode(ChatThemes.self, from: data)
        XCTAssertEqual(decoded.chatThemes, [theme, other])
        let restored = try XCTUnwrap(decoded.chatThemes.first?.file)
        XCTAssertEqual(restored.size, 800)
        XCTAssertEqual(restored.mimeType, "image/png")
        XCTAssertEqual((restored.resource as? LocalFileMediaResource)?.fileId, 51)
        XCTAssertNotEqual(decoded, ChatThemes(chatThemes: [theme, other], hash: 0))
        XCTAssertNotEqual(decoded, ChatThemes(chatThemes: [other, theme], hash: Int64.max))
    }

    func testWallpaperSettingsPreferLegacyColorsWhenBothFormatsExist() throws {
        let legacy = try record(WallpaperSettings.self) {
            $0.encodeInt32(0, forKey: "b")
            $0.encodeInt32(-2, forKey: "m")
            $0.encodeInt32(-1, forKey: "c")
            $0.encodeInt32(.min, forKey: "bc")
            $0.encodeInt32Array([123], forKey: "colors")
        }
        XCTAssertEqual(legacy, WallpaperSettings(motion: true, colors: [0xffffffff, 0x80000000]))
        let data = try AdaptedPostboxEncoder().encode(settings)
        let wire = fields(data)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("b"), 1)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("m"), 0)
        XCTAssertEqual(wire.decodeInt32ArrayForKey("colors"), [-1, .min, 7])
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("i"), -45)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("r"), 270)
        XCTAssertEqual(wire.decodeOptionalStringForKey("e"), "🌧")
        XCTAssertFalse(wire.containsKey("c"))
        XCTAssertEqual(try AdaptedPostboxDecoder().decode(WallpaperSettings.self, from: data), settings)
    }

    func testLegacyGradientAndMissingFileFallback() throws {
        let legacy = try record(TelegramWallpaperNativeCodable.self) {
            $0.encodeInt32(4, forKey: "v")
            $0.encode(self.settings, forKey: "settings")
            $0.encodeInt32(-1, forKey: "c1")
            $0.encodeInt32(22, forKey: "c2")
            $0.encodeInt32Array([1, 2, 3], forKey: "colors")
        }
        XCTAssertEqual(legacy.value, .gradient(.init(id: nil, colors: [0xffffffff, 22], settings: settings)))
        let missingFile = try record(TelegramWallpaperNativeCodable.self) {
            $0.encodeInt32(3, forKey: "v")
            $0.encode(self.settings, forKey: "settings")
        }
        XCTAssertEqual(missingFile.value, .color(0xffffff))
    }

    func testWallpaperDiscriminatorsAndNestedResources() throws {
        initializeAccountManagement()
        let preview = TelegramMediaImageRepresentation(dimensions: .init(width: 80, height: 40), resource: LocalFileMediaResource(fileId: 31), progressiveSizes: [3, 12], immediateThumbnailData: nil)
        let cases: [(Int32, TelegramWallpaper)] = [
            (0, .builtin(settings)), (1, .color(0xfffffffe)), (2, .image([preview], settings)),
            (3, .file(wallpaperFile())), (4, .gradient(.init(id: 91, colors: [1, 2, 0xffffffff], settings: settings))),
            (5, .emoticon("✨"))
        ]
        for (tag, value) in cases {
            let data = try AdaptedPostboxEncoder().encode(TelegramWallpaperNativeCodable(value))
            let wire = fields(data)
            let restored = try AdaptedPostboxDecoder().decode(TelegramWallpaperNativeCodable.self, from: data).value
            XCTAssertEqual(wire.decodeOptionalInt32ForKey("v"), tag)
            XCTAssertEqual(restored, value)
            XCTAssertEqual(restored.hasWallpaper, tag != 1)
            XCTAssertTrue(restored.isBasicallyEqual(to: value))
            for (otherTag, other) in cases where tag != otherTag {
                XCTAssertNotEqual(restored, other)
                XCTAssertFalse(restored.isBasicallyEqual(to: other))
            }
            switch restored {
            case .builtin:
                XCTAssertEqual(wire.decode(WallpaperSettings.self, forKey: "settings"), settings)
            case .color:
                XCTAssertEqual(wire.decodeOptionalInt32ForKey("c"), -2)
            case let .image(items, _):
                XCTAssertEqual(items.first?.progressiveSizes, [3, 12])
                XCTAssertEqual((items.first?.resource as? LocalFileMediaResource)?.fileId, 31)
            case let .file(value):
                XCTAssertEqual(wire.decodeOptionalInt64ForKey("id"), 17)
                XCTAssertEqual(wire.decodeOptionalInt64ForKey("accessHash"), -88)
                XCTAssertEqual(wire.decodeOptionalInt32ForKey("isPattern"), 1)
                XCTAssertEqual(wire.decodeOptionalStringForKey("slug"), "ink")
                XCTAssertEqual((value.file.resource as? LocalFileMediaResource)?.fileId, 51)
            case .gradient:
                XCTAssertEqual(wire.decodeOptionalInt64ForKey("id"), 91)
                XCTAssertEqual(wire.decodeInt32ArrayForKey("colors"), [1, 2, -1])
            case .emoticon:
                XCTAssertEqual(wire.decodeOptionalStringForKey("e"), "✨")
            }
        }
    }

    func testWallpaperUpdatesPreserveSourceAndBasicIdentity() {
        let sources: [TelegramWallpaper] = [
            .builtin(settings), .gradient(.init(id: 1, colors: [4, 5], settings: settings)),
            .image([], settings), .file(wallpaperFile())
        ]
        var changed = settings
        changed.motion = true
        for source in sources {
            let updated = source.withUpdatedSettings(changed)
            XCTAssertEqual(source.settings, settings)
            XCTAssertEqual(updated.settings, changed)
            XCTAssertNotEqual(source, updated)
            XCTAssertTrue(source.isBasicallyEqual(to: updated))
            XCTAssertEqual(updated.withUpdatedSettings(settings), source)
        }
        for fixed in [TelegramWallpaper.color(5), .emoticon("🪐")] {
            XCTAssertNil(fixed.settings)
            XCTAssertEqual(fixed.withUpdatedSettings(settings), fixed)
        }
        let gradient = TelegramWallpaper.gradient(.init(id: 9, colors: [1, 2], settings: settings))
        XCTAssertTrue(gradient.isBasicallyEqual(to: .gradient(.init(id: nil, colors: [1, 2], settings: changed))))
        XCTAssertFalse(gradient.isBasicallyEqual(to: .gradient(.init(id: 9, colors: [2, 1], settings: settings))))
    }

    func testEverySettingsFieldAffectsEquality() {
        func palette(_ base: TelegramBaseTheme = .day, accent: UInt32 = 7, outgoing: UInt32? = nil, colors: [UInt32] = [], animated: Bool = false, wallpaper: TelegramWallpaper? = nil) -> TelegramThemeSettings {
            TelegramThemeSettings(baseTheme: base, accentColor: accent, outgoingAccentColor: outgoing, messageColors: colors, animateMessageColors: animated, wallpaper: wallpaper)
        }
        XCTAssertEqual(day, palette())
        for change in [palette(.classic), palette(accent: 8), palette(outgoing: 0), palette(colors: [1]), palette(animated: true), palette(wallpaper: .color(0))] {
            XCTAssertNotEqual(change, day)
        }
        let plain = WallpaperSettings()
        for change in [WallpaperSettings(blur: true), WallpaperSettings(motion: true), WallpaperSettings(colors: [1]), WallpaperSettings(intensity: 0), WallpaperSettings(rotation: 0), WallpaperSettings(emoticon: "")] {
            XCTAssertNotEqual(change, plain)
        }
    }

    func testThemeEqualityOnlyUsesMediaIdentityForItsFile() {
        func theme(_ media: TelegramMediaFile?, id: Int64 = 1, hash: Int64 = 2, slug: String = "sky", emoji: String? = nil, title: String = "Sky", styles: [TelegramThemeSettings]? = nil, creator: Bool = false, standard: Bool = false, installs: Int32? = nil) -> TelegramTheme {
            TelegramTheme(id: id, accessHash: hash, slug: slug, emoticon: emoji, title: title, file: media, settings: styles, isCreator: creator, isDefault: standard, installCount: installs)
        }
        XCTAssertEqual(theme(file(10)), theme(file(10, resource: 88)))
        let plain = theme(nil)
        for other in [
            theme(nil, id: 3), theme(nil, hash: 4), theme(nil, slug: "ink"), theme(nil, emoji: "⭐"),
            theme(nil, title: "Ink"), theme(file(10)), theme(nil, styles: []), theme(nil, creator: true),
            theme(nil, standard: true), theme(nil, installs: 0)
        ] {
            XCTAssertNotEqual(other, plain)
        }
    }

    func testFileIdentityAndBasicComparison() {
        let original = wallpaperFile()
        let wallpaper = TelegramWallpaper.file(original)
        var other = original
        other.file = file(82, resource: 99)
        XCTAssertEqual(original, other)
        for path: WritableKeyPath<TelegramWallpaper.File, Int64> in [\.id, \.accessHash] {
            other = original
            other[keyPath: path] += 1
            XCTAssertNotEqual(original, other)
            XCTAssertTrue(wallpaper.isBasicallyEqual(to: .file(other)))
        }
        for path: WritableKeyPath<TelegramWallpaper.File, Bool> in [\.isCreator, \.isDefault, \.isPattern, \.isDark] {
            other = original
            other[keyPath: path].toggle()
            XCTAssertNotEqual(original, other)
            XCTAssertTrue(wallpaper.isBasicallyEqual(to: .file(other)))
        }
        other = original
        other.file = file(83)
        XCTAssertNotEqual(original, other)
        XCTAssertTrue(wallpaper.isBasicallyEqual(to: .file(other)))
        other = original
        other.slug = "new"
        XCTAssertNotEqual(original, other)
        XCTAssertFalse(wallpaper.isBasicallyEqual(to: .file(other)))
        other = original
        other.settings.intensity = nil
        XCTAssertFalse(wallpaper.isBasicallyEqual(to: .file(other)))
        other = original
        other.settings.colors.reverse()
        XCTAssertFalse(wallpaper.isBasicallyEqual(to: .file(other)))
    }

    func testEmoticonWallpaperPlaceholderAndChatThemeKeys() {
        let placeholder = TelegramWallpaper.emoticonWallpaper(emoticon: "🌙")
        guard case let .file(item) = placeholder else { return XCTFail() }
        XCTAssertEqual(item.id, -1)
        XCTAssertEqual(item.accessHash, -1)
        XCTAssertEqual(item.slug, "")
        XCTAssertEqual(item.file.fileId, MediaId(namespace: 0, id: 0))
        XCTAssertEqual(item.settings.emoticon, "🌙")
        XCTAssertNotEqual(placeholder, .emoticon("🌙"))
        let encoder = PostboxEncoder()
        ChatTheme.emoticon("🌙").encode(encoder)
        let wire = fields(encoder.makeData())
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("type"), 0)
        XCTAssertEqual(wire.decodeOptionalStringForKey("emoticon"), "🌙")
        let decoded = ChatTheme(decoder: fields(encoder.makeData()))
        XCTAssertEqual(decoded, .emoticon("🌙"))
        XCTAssertFalse(decoded.isEmpty)
        XCTAssertTrue(ChatTheme.emoticon("").isEmpty)
    }
}
