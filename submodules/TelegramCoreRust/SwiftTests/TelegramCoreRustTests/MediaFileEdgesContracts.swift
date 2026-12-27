import Foundation
import FlatBuffers
import FlatSerialization
import Postbox
import XCTest
@testable import TelegramCore

final class MediaFileEdgesContracts: XCTestCase {
    private typealias Attribute = TelegramMediaFileAttribute

    func testStickerPackWireTagsAndLegacyTONRepresentation() throws {
        let numeric = StickerPackReference.id(id: 9_007_199_254_740_993, accessHash: -67)
        let legacy: [StickerPackReference] = [.id(id: 9_007_199_254_740_993, accessHash: -67), .name("pack_🎨"), .animatedEmoji, .dice("🎯"), .animatedEmojiAnimations, .premiumGifts]
        for (index, reference) in legacy.enumerated() {
            let box = self.fields(self.postbox(reference))
            XCTAssertEqual(box.decodeOptionalInt32ForKey("r"), Int32(index))
            XCTAssertEqual(StickerPackReference(decoder: box), reference)
            let json = try JSONEncoder().encode(reference)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
            XCTAssertEqual(object["r"] as? Int, index)
            XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: json), reference)
        }
        let id = self.fields(self.postbox(numeric))
        XCTAssertEqual(id.decodeOptionalInt64ForKey("i"), 9_007_199_254_740_993)
        XCTAssertEqual(id.decodeOptionalInt64ForKey("h"), -67)
        XCTAssertEqual(self.fields(self.postbox(StickerPackReference.name("pack_🎨"))).decodeOptionalStringForKey("n"), "pack_🎨")
        XCTAssertEqual(self.fields(self.postbox(StickerPackReference.dice("🎯"))).decodeOptionalStringForKey("e"), "🎯")
        XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: Data("{\"r\":3}".utf8)), .dice("🎲"))
        XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: Data("{\"r\":6}".utf8)), .iconChannelStatusEmoji)
        XCTAssertEqual(try JSONDecoder().decode(StickerPackReference.self, from: Data("{\"r\":7}".utf8)), .tonGifts)
        let postboxDice = PostboxEncoder()
        postboxDice.encodeInt32(3, forKey: "r")
        XCTAssertEqual(StickerPackReference(decoder: self.fields(postboxDice.makeData())), .dice("🎲"))
        let ton = self.fields(self.postbox(StickerPackReference.tonGifts))
        XCTAssertEqual(ton.decodeOptionalInt32ForKey("r"), 6)
        XCTAssertEqual(StickerPackReference(decoder: ton), .iconChannelStatusEmoji)

        let modern = legacy + [.emojiGenericAnimations, .iconStatusEmoji, .iconTopicEmoji, .iconChannelStatusEmoji, .tonGifts]
        for (index, pack) in modern.enumerated() {
            var builder = FlatBufferBuilder(initialSize: 128)
            let offset = pack.encodeToFlatBuffers(builder: &builder)
            builder.finish(offset: offset)
            var bytes = ByteBuffer(data: builder.data)
            let wire: TelegramCore_StickerPackReference = FlatBuffers_getRoot(byteBuffer: &bytes)
            XCTAssertEqual(Int(wire.valueType.rawValue), index + 1)
            let restored = try StickerPackReference(flatBuffersObject: wire)
            for (comparisonIndex, candidate) in modern.enumerated() {
                XCTAssertEqual(restored == candidate, index == comparisonIndex)
            }
        }
        XCTAssertNotEqual(numeric, .id(id: 9_007_199_254_740_993, accessHash: -68))
        XCTAssertNotEqual(StickerPackReference.name("pack_🎨"), .name("pack"))
        XCTAssertNotEqual(StickerPackReference.dice("🎯"), .dice("🎲"))
    }

    func testAttributeCodecsKeepMaskWaveformCustomEmojiAndRoundVideoMetadata() throws {
        let coords = StickerMaskCoords(n: 4, x: -0.125, y: 0.625, zoom: 1.25)
        let size = PixelDimensions(width: 318, height: 214)
        let metadata = TelegramMediaVideoDisplayMetadata(events: [.init(pts: 7, isInstant: true, data: .shape(.hexagon))])
        let variants: [Attribute] = [
            .FileName(fileName: "β.webp"),
            .Sticker(displayText: "🙂", packReference: .name("mask"), maskData: coords),
            .ImageSize(size: size),
            .Animated,
            .Video(duration: 2.25, size: size, flags: [.instantRoundVideo, .isSilent], preloadSize: 400, coverTime: 0.75, videoCodec: "av01", displayMetadata: metadata),
            .Audio(isVoice: true, duration: 321, title: "title", performer: "artist", waveform: Data([0, 255, 128])),
            .HasLinkedStickers, .hintFileIsLarge, .hintIsValidated, .NoPremium,
            .CustomEmoji(isPremium: false, isSingleColor: true, alt: "🟠", packReference: .id(id: 818, accessHash: -9))
        ]
        for (index, attribute) in variants.enumerated() {
            let data = self.postbox(attribute)
            let stored = self.fields(data)
            XCTAssertEqual(stored.decodeOptionalInt32ForKey("t"), Int32(index))
            XCTAssertEqual(Attribute(decoder: self.fields(data)), attribute)
            XCTAssertEqual(try self.flatAttribute(attribute), attribute)
        }

        let mask = self.fields(self.postbox(coords))
        XCTAssertEqual(mask.decodeOptionalInt32ForKey("n"), 4)
        XCTAssertEqual(mask.decodeOptionalDoubleForKey("x"), -0.125)
        XCTAssertEqual(mask.decodeOptionalDoubleForKey("y"), 0.625)
        XCTAssertEqual(mask.decodeOptionalDoubleForKey("z"), 1.25)
        let sound = self.fields(self.postbox(variants[5]))
        XCTAssertEqual(sound.decodeOptionalInt32ForKey("iv"), 1)
        XCTAssertEqual(sound.decodeOptionalInt32ForKey("du"), 321)
        XCTAssertEqual(sound.decodeOptionalStringForKey("ti"), "title")
        XCTAssertEqual(sound.decodeOptionalStringForKey("pe"), "artist")
        XCTAssertEqual(sound.decodeDataForKey("wf"), Data([0, 255, 128]))

        let sparseAudio = Attribute.Audio(isVoice: false, duration: 0, title: nil, performer: nil, waveform: nil)
        let sparseBytes = self.postbox(sparseAudio)
        let sparse = self.fields(sparseBytes)
        XCTAssertFalse(sparse.containsKey("ti"))
        XCTAssertFalse(sparse.containsKey("pe"))
        XCTAssertFalse(sparse.containsKey("wf"))
        XCTAssertEqual(Attribute(decoder: self.fields(sparseBytes)), sparseAudio)
        XCTAssertEqual(try self.flatAttribute(sparseAudio), sparseAudio)

        let legacyEmoji = PostboxEncoder()
        legacyEmoji.encodeInt32(10, forKey: "t")
        XCTAssertEqual(Attribute(decoder: self.fields(legacyEmoji.makeData())), .CustomEmoji(isPremium: true, isSingleColor: false, alt: "", packReference: nil))
        let sparseSticker = Attribute.Sticker(displayText: "", packReference: nil, maskData: nil)
        let sticker = self.fields(self.postbox(sparseSticker))
        XCTAssertTrue(sticker.decodeNilForKey("pr"))
        XCTAssertTrue(sticker.decodeNilForKey("mc"))
        XCTAssertEqual(try self.flatAttribute(sparseSticker), sparseSticker)

        let emptyMetadata = Attribute.Video(duration: 1.5, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: .init(events: []))
        let noMetadata = Attribute.Video(duration: 1.5, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let video = self.fields(self.postbox(emptyMetadata))
        XCTAssertTrue(video.decodeNilForKey("vc"))
        XCTAssertTrue(video.decodeNilForKey("dm"))
        XCTAssertEqual(Attribute(decoder: self.fields(self.postbox(emptyMetadata))), noMetadata)
        XCTAssertEqual(try self.flatAttribute(emptyMetadata), noMetadata)
    }

    func testPostboxAndFlatFilePreserveNestedPhotoDataAndLegacySizePrecedence() throws {
        initializeAccountManagement()
        let cover = self.cover(24)
        let thumbResource = self.cloud(25, "f")
        let videoThumbnail = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 31, height: 51), resource: thumbResource)
        let preview = self.preview()
        let alternate = self.file(id: 93, mime: "video/webm", attributes: [.FileName(fileName: "alt.webm")])
        let file = self.file(partial: .savedGif, previews: [preview], thumbnails: [videoThumbnail], cover: cover, imageBytes: Data([0, 9, 23]), size: 9_007_199_254_740_993, attributes: [.FileName(fileName: "base.bin")], alternatives: [alternate])
        let postbox = self.postbox(file)
        let stored = self.fields(postbox)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("s64"), 9_007_199_254_740_993)
        XCTAssertFalse(stored.containsKey("s"))
        XCTAssertEqual(stored.decodeDataForKey("itd"), Data([0, 9, 23]))
        for restored in [TelegramMediaFile(decoder: self.fields(postbox)), try self.flat(file)._parse(), try JSONDecoder().decode(TelegramMediaFile.self, from: JSONEncoder().encode(file))] {
            XCTAssertEqual(restored.fileId.id, 77)
            XCTAssertEqual(restored.resource.id, MediaResourceId("telegram-local-file-77"))
            XCTAssertEqual(restored.previewRepresentations.first?.progressiveSizes, [2, 5])
            XCTAssertEqual(restored.videoThumbnails.first?.dimensions, PixelDimensions(width: 31, height: 51))
            XCTAssertEqual(restored.videoThumbnails.first?.resource.id, thumbResource.id)
            XCTAssertEqual(restored.videoCover?.id, cover.id)
            XCTAssertEqual(restored.immediateThumbnailData, Data([0, 9, 23]))
            XCTAssertEqual(restored.partialReference, .savedGif)
            XCTAssertEqual(restored.alternativeRepresentations.map(\.fileName), ["alt.webm"])
        }
        XCTAssertEqual(videoThumbnail, videoThumbnail)
        XCTAssertEqual(videoThumbnail, TelegramMediaFile.VideoThumbnail(decoder: self.fields(self.postbox(videoThumbnail))))
        XCTAssertNotEqual(videoThumbnail, .init(dimensions: .init(width: 30, height: 51), resource: thumbResource))
        XCTAssertNotEqual(videoThumbnail, .init(dimensions: videoThumbnail.dimensions, resource: self.cloud(25, "x")))

        let legacy32 = self.legacyFile(size: -31, size64: nil)
        XCTAssertEqual(legacy32.size, -31)
        XCTAssertTrue(legacy32.resource is EmptyMediaResource)
        XCTAssertTrue(legacy32.alternativeRepresentations.isEmpty)
        XCTAssertEqual(self.legacyFile(size: 100, size64: 0).size, 0)
        XCTAssertNil(self.legacyFile(size: nil, size64: nil).size)

        let alternativeRecord = PostboxEncoder()
        let key = WriteBuffer()
        file.fileId.encodeToBuffer(key)
        alternativeRecord.encodeBytes(key, forKey: "i")
        let mixed: [Media] = [cover, alternate]
        alternativeRecord.encodeObjectArrayWithEncoder(mixed, forKey: "arep") { value, encoder in
            encoder.encodeRootObject(value)
        }
        let filtered = TelegramMediaFile(decoder: self.fields(alternativeRecord.makeData()))
        XCTAssertEqual(filtered.alternativeRepresentations.map(\.fileId.id), [93])

        XCTAssertNil(try self.flat(self.file(size: Int64.min))._parse().size)
        XCTAssertEqual(try self.flat(self.file(size: 0))._parse().size, 0)

        let wrong = PostboxEncoder()
        wrong.encodeRootObject(cover)
        let invalid = try JSONSerialization.data(withJSONObject: ["data": wrong.makeData().base64EncodedString()])
        XCTAssertThrowsError(try JSONDecoder().decode(TelegramMediaFile.self, from: invalid)) { error in
            XCTAssertTrue(error is TelegramMediaFileDecodingError)
        }
    }

    func testStrictAndSemanticEqualityUseDifferentFields() {
        let source = CloudDocumentMediaResource(datacenterId: 2, fileId: 90, accessHash: 15, size: 32, fileReference: Data([1, 2]), fileName: "one")
        let renewed = CloudDocumentMediaResource(datacenterId: 2, fileId: 90, accessHash: 16, size: 32, fileReference: Data([3, 4]), fileName: "two")
        let cover = self.cover(42)
        let a = self.file(id: 101, attributes: [.FileName(fileName: "a")])
        let b = self.file(id: 102, attributes: [.FileName(fileName: "b")])
        let thumbnail = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 4, height: 7), resource: self.cloud(40, "f"))
        let previews = [self.preview()]
        let base = self.file(partial: .savedGif, resource: source, previews: previews, thumbnails: [thumbnail], cover: cover, imageBytes: Data([17]), size: 32, attributes: [.Animated], alternatives: [a, b])
        let changedThumbnail = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 8, height: 9), resource: self.cloud(41, "z"))
        let cases: [(TelegramMediaFile, Bool, Bool)] = [
            (base.withUpdatedResource(renewed), false, true),
            (base.withUpdatedPartialReference(nil), false, false),
            (base.withUpdatedImmediateThumnailData(nil), false, false),
            (base.withUpdatedAttributes([.NoPremium]), false, true),
            (base.withUpdatedVideoCover(nil), false, true),
            (base.withUpdatedSize(33), false, false),
            (base.withUpdatedPreviewRepresentations([]), false, false),
            (base.withUpdatedPreviewRepresentations([self.preview(width: 99)]), false, false),
            (base.withUpdatedPreviewRepresentations([self.preview(progressive: [7])]), true, false),
            (self.file(partial: .savedGif, resource: source, previews: previews, cover: cover, imageBytes: Data([17]), size: 32, attributes: [.Animated], alternatives: [a, b]), true, false),
            (self.file(partial: .savedGif, resource: source, previews: previews, thumbnails: [changedThumbnail], cover: cover, imageBytes: Data([17]), size: 32, attributes: [.Animated], alternatives: [a, b]), true, true),
            (self.file(partial: .savedGif, resource: source, previews: previews, thumbnails: [thumbnail], cover: cover, imageBytes: Data([17]), size: 32, attributes: [.Animated], alternatives: [b, a]), false, false),
            (self.file(partial: .savedGif, resource: source, previews: previews, thumbnails: [thumbnail], cover: cover, imageBytes: Data([17]), mime: "video/mp4", size: 32, attributes: [.Animated], alternatives: [a, b]), false, false),
            (self.file(id: 78, partial: .savedGif, resource: source, previews: previews, thumbnails: [thumbnail], cover: cover, imageBytes: Data([17]), size: 32, attributes: [.Animated], alternatives: [a, b]), false, false)
        ]
        for (index, entry) in cases.enumerated() {
            XCTAssertEqual(base.isEqual(to: entry.0), entry.1, "Strict comparison at \(index)")
            XCTAssertEqual(base.isSemanticallyEqual(to: entry.0), entry.2, "Semantic comparison at \(index)")
        }
        XCTAssertFalse(base.isEqual(to: cover))
        XCTAssertFalse(base.isSemanticallyEqual(to: cover))
        XCTAssertTrue(base.isSemanticallyEqual(to: base))
        XCTAssertFalse(self.file(mime: "text/plain").isDisplayablePass)
        XCTAssertTrue(self.file(mime: "application/vnd.apple.pkpass").isDisplayablePass)
    }

    func testAccessorsClassifyStickersAndMediaWithoutParsingTheWholeFile() throws {
        let sticker = Attribute.Sticker(displayText: "🌾", packReference: .name("file_sticker"), maskData: nil)
        let base = self.file(mime: "image/webp", attributes: [.FileName(fileName: "first.webp"), sticker, .FileName(fileName: "later.webp")])
        for item in try self.accessors(base) {
            XCTAssertEqual(item.id, MediaId(namespace: Namespaces.Media.CloudFile, id: 77))
            XCTAssertEqual(item.fileName, "first.webp")
            XCTAssertEqual(item.stickerDisplayText, "🌾")
            XCTAssertNil(item.customEmojiAlt)
            XCTAssertTrue(item.isSticker)
            XCTAssertTrue(item.isStaticSticker)
            XCTAssertFalse(item.isStaticEmoji)
            XCTAssertFalse(item.isAnimated)
            XCTAssertFalse(item.isVideo)
            XCTAssertFalse(item.isInstantVideo)
            XCTAssertFalse(item.isVideoSticker)
            XCTAssertFalse(item.isVideoEmoji)
            XCTAssertFalse(item.isCustomEmoji)
            XCTAssertFalse(item.isPremiumEmoji)
            XCTAssertFalse(item.isCustomTemplateEmoji)
            XCTAssertFalse(item.internal_isHardcodedTemplateEmoji)
            XCTAssertFalse(item.noPremium)
            XCTAssertFalse(item.hasLinkedStickers)
            XCTAssertFalse(item.isVoice)
            XCTAssertFalse(item.isMusic)
            XCTAssertNil(item.preloadSize)
            XCTAssertNil(item.dimensions)
            XCTAssertNil(item.premiumEffect)
            XCTAssertNil(item.immediateThumbnailData)
        }
        for item in try self.accessors(base.withUpdatedSize(307_199)) {
            XCTAssertTrue(item.isStaticSticker)
        }
        for item in try self.accessors(base.withUpdatedSize(307_200)) {
            XCTAssertFalse(item.isStaticSticker)
        }
        for item in try self.accessors(self.file(mime: "video/webm", attributes: [sticker])) {
            XCTAssertTrue(item.isVideoSticker)
            XCTAssertFalse(item.isVideoEmoji)
        }
        for item in try self.accessors(self.file(mime: "video/webm")) {
            XCTAssertFalse(item.isVideoSticker)
            XCTAssertFalse(item.isVideoEmoji)
            XCTAssertNil(item.fileName)
            XCTAssertNil(item.stickerDisplayText)
        }

        let attributes: [Attribute] = [sticker, .Animated, .FileName(fileName: "animation.tgs")]
        let animated = self.file(mime: "application/x-tgsticker", attributes: attributes)
        for item in try self.accessors(animated) {
            XCTAssertTrue(item.isSticker)
            XCTAssertTrue(item.isAnimatedSticker)
            XCTAssertTrue(item.isAnimated)
            XCTAssertFalse(item.isStaticSticker)
            XCTAssertEqual(item.dimensions, PixelDimensions(width: 512, height: 512))
        }
        let secret = self.file(namespace: Namespaces.Media.CloudSecretFile, mime: "application/x-tgsticker", attributes: attributes)
        for item in try self.accessors(secret) {
            XCTAssertFalse(item.isSticker)
            XCTAssertFalse(item.isStaticSticker)
            XCTAssertFalse(item.isAnimated)
            XCTAssertFalse(item.isAnimatedSticker)
            XCTAssertNil(item.dimensions)
        }
    }

    func testAccessorResolvesEmojiPackIdentityAndPremiumEffectAcrossRepresentations() throws {
        let template = Attribute.CustomEmoji(isPremium: true, isSingleColor: false, alt: "α", packReference: .id(id: 1_269_403_972_611_866_647, accessHash: -4))
        let ordinaryThumb = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 4, height: 7), resource: LocalFileMediaResource(fileId: 18))
        let wrongThumb = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 4, height: 7), resource: self.cloud(42, "x"))
        let effect = TelegramMediaFile.VideoThumbnail(dimensions: .init(width: 11, height: 12), resource: self.cloud(43, "f"))
        let rich = self.file(thumbnails: [ordinaryThumb, wrongThumb, effect], imageBytes: Data([3, 0, 83]), mime: "video/webm", attributes: [.NoPremium, .HasLinkedStickers, template])
        for item in try self.accessors(rich) {
            XCTAssertEqual(item.customEmojiAlt, "α")
            XCTAssertTrue(item.isCustomEmoji)
            XCTAssertTrue(item.isCustomTemplateEmoji)
            XCTAssertTrue(item.isPremiumEmoji)
            XCTAssertTrue(item.isVideoEmoji)
            XCTAssertTrue(item.isVideoSticker)
            XCTAssertFalse(item.isStaticEmoji)
            XCTAssertTrue(item.noPremium)
            XCTAssertTrue(item.hasLinkedStickers)
            XCTAssertTrue(item.isPremiumSticker)
            XCTAssertEqual(item.premiumEffect, effect)
            XCTAssertEqual(item.immediateThumbnailData, Data([3, 0, 83]))
        }
        let colored = Attribute.CustomEmoji(isPremium: false, isSingleColor: true, alt: "β", packReference: .name("mono"))
        let staticEmoji = self.file(thumbnails: [ordinaryThumb, wrongThumb], mime: "image/webp", attributes: [colored])
        for item in try self.accessors(staticEmoji) {
            XCTAssertTrue(item.isStaticEmoji)
            XCTAssertTrue(item.isCustomTemplateEmoji)
            XCTAssertFalse(item.isPremiumEmoji)
            XCTAssertFalse(item.isPremiumSticker)
            XCTAssertNil(item.premiumEffect)
        }
        let missingPack = self.file(attributes: [.CustomEmoji(isPremium: false, isSingleColor: true, alt: "", packReference: nil)])
        XCTAssertFalse(TelegramMediaFile.Accessor(missingPack).isCustomTemplateEmoji)
        XCTAssertTrue(try self.flat(missingPack).isCustomTemplateEmoji)

        let identities: [(StickerPackReference?, Bool)] = [
            (.id(id: 773_947_703_670_341_676, accessHash: 1), true),
            (.id(id: 2_964_141_614_563_343, accessHash: 2), true),
            (.id(id: 1_269_403_972_611_866_647, accessHash: 3), false),
            (.name("mono"), false), (nil, false)
        ]
        for (pack, expected) in identities {
            let item = self.file(attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "γ", packReference: pack)])
            for representation in try self.accessors(item) {
                XCTAssertEqual(representation.internal_isHardcodedTemplateEmoji, expected)
            }
        }
    }

    func testAccessorUsesFirstVideoDimensionsPreloadAndAudioFlags() throws {
        let imageSize = PixelDimensions(width: 19, height: 23)
        let videoSize = PixelDimensions(width: 300, height: 500)
        let video = Attribute.Video(duration: 6.25, size: videoSize, flags: [.instantRoundVideo], preloadSize: 512, coverTime: nil, videoCodec: nil)
        let secondVideo = Attribute.Video(duration: 2, size: imageSize, flags: [], preloadSize: 0, coverTime: nil, videoCodec: nil)
        let song = Attribute.Audio(isVoice: false, duration: 18, title: "song", performer: nil, waveform: nil)
        let voice = Attribute.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: nil)
        let mixed = self.file(mime: "video/mp4", attributes: [video, .ImageSize(size: imageSize), secondVideo, voice, song])
        for item in try self.accessors(mixed) {
            XCTAssertTrue(item.isVideo)
            XCTAssertTrue(item.isInstantVideo)
            XCTAssertEqual(item.preloadSize, 512)
            XCTAssertEqual(item.dimensions, videoSize)
            XCTAssertFalse(item.isMusic)
            XCTAssertTrue(item.isVoice)
        }
        let fields = mixed.withUpdatedAttributes([.ImageSize(size: imageSize), secondVideo, video, song, voice])
        let eager = TelegramMediaFile.Accessor(fields)
        let flat = try self.flat(fields)
        for item in [eager, flat] {
            XCTAssertFalse(item.isInstantVideo)
            XCTAssertEqual(item.dimensions, imageSize)
            XCTAssertFalse(item.isMusic)
        }
        XCTAssertEqual(eager.preloadSize, 0)
        XCTAssertNil(flat.preloadSize)
        XCTAssertTrue(eager.isVoice)
        XCTAssertFalse(flat.isVoice)

        for item in try self.accessors(self.file(mime: "audio/mpeg", attributes: [song])) {
            XCTAssertTrue(item.isMusic)
            XCTAssertFalse(item.isVoice)
            XCTAssertFalse(item.isVideo)
        }
        for item in try self.accessors(self.file(mime: "audio/ogg", attributes: [voice])) {
            XCTAssertFalse(item.isMusic)
            XCTAssertTrue(item.isVoice)
        }
    }

    func testAccessorEqualityDistinguishesEagerIdentityAndSerializedBytes() throws {
        let original = self.file(thumbnails: [.init(dimensions: .init(width: 1, height: 2), resource: self.cloud(7, "f"))])
        let sameValue = self.file(thumbnails: [.init(dimensions: .init(width: 9, height: 2), resource: self.cloud(7, "f"))])
        let eager = TelegramMediaFile.Accessor(original)
        let other = TelegramMediaFile.Accessor(sameValue)
        let flat = try self.flat(original)
        let changedBytes = try self.flat(sameValue)
        XCTAssertTrue(eager._parse() === original)
        XCTAssertEqual(eager, TelegramMediaFile.Accessor(original))
        XCTAssertNotEqual(eager, other)
        XCTAssertEqual(original, sameValue)
        XCTAssertEqual(flat, eager)
        XCTAssertEqual(flat, try self.flat(original))
        XCTAssertNotEqual(flat, changedBytes)
        XCTAssertEqual(changedBytes, other)
        XCTAssertNotEqual(flat, try self.flat(self.file(id: 78)))
    }

    private func legacyFile(size: Int32?, size64: Int64?) -> TelegramMediaFile {
        let key = WriteBuffer()
        MediaId(namespace: Namespaces.Media.CloudFile, id: 19).encodeToBuffer(key)
        let encoder = PostboxEncoder()
        encoder.encodeBytes(key, forKey: "i")
        if let size { encoder.encodeInt32(size, forKey: "s") }
        if let size64 { encoder.encodeInt64(size64, forKey: "s64") }
        return TelegramMediaFile(decoder: self.fields(encoder.makeData()))
    }

    private func file(
        id: Int64 = 77, namespace: Int32 = Namespaces.Media.CloudFile, partial: PartialMediaReference? = nil,
        resource: TelegramMediaResource? = nil, previews: [TelegramMediaImageRepresentation] = [],
        thumbnails: [TelegramMediaFile.VideoThumbnail] = [], cover: TelegramMediaImage? = nil,
        imageBytes: Data? = nil, mime: String = "application/octet-stream", size: Int64? = nil,
        attributes: [Attribute] = [], alternatives: [TelegramMediaFile] = []
    ) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: partial,
            resource: resource ?? LocalFileMediaResource(fileId: id), previewRepresentations: previews,
            videoThumbnails: thumbnails, videoCover: cover, immediateThumbnailData: imageBytes, mimeType: mime,
            size: size, attributes: attributes, alternativeRepresentations: alternatives)
    }

    private func preview(width: Int32 = 52, progressive: [Int32] = [2, 5]) -> TelegramMediaImageRepresentation {
        return TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: 70),
            resource: LocalFileMediaResource(fileId: 18), progressiveSizes: progressive, immediateThumbnailData: Data([1, 2]))
    }

    private func cover(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [self.preview()],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func cloud(_ id: Int64, _ spec: String) -> CloudDocumentSizeMediaResource {
        return CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 17, sizeSpec: spec, fileReference: Data([1, 4]))
    }

    private func fields(_ data: Data) -> PostboxDecoder {
        return PostboxDecoder(buffer: MemoryBuffer(data: data))
    }

    private func postbox(_ value: PostboxCoding) -> Data {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return encoder.makeData()
    }

    private func flatAttribute(_ value: Attribute) throws -> Attribute {
        var builder = FlatBufferBuilder(initialSize: 128)
        let offset = value.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        return try Attribute(flatBuffersData: builder.data)
    }

    private func flat(_ file: TelegramMediaFile) throws -> TelegramMediaFile.Accessor {
        var builder = FlatBufferBuilder(initialSize: 512)
        let offset = file.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        let data = builder.data
        var bytes = ByteBuffer(data: data)
        return try XCTUnwrap(TelegramMediaFile.Accessor(verifying: &bytes, data: data, source: "MediaFileEdgesContracts"))
    }

    private func accessors(_ file: TelegramMediaFile) throws -> [TelegramMediaFile.Accessor] {
        return [TelegramMediaFile.Accessor(file), try self.flat(file)]
    }
}
