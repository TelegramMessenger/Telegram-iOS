import XCTest
import Postbox
@testable import TelegramCore

final class InvoiceContractTests: XCTestCase {
    func testCurrentInvoiceStoresBothTypesForStartParameterAndSubscription() throws {
        initializeAccountManagement()
        let photo = webPhoto()
        let receipt = MessageId(peerId: PeerId(4_294_967_338), namespace: 2, id: 73)
        let media = TelegramExtendedMedia.preview(dimensions: .init(width: 640, height: 360), immediateThumbnailData: Data([1, 2]), videoDuration: 0)
        let invoice = makeInvoice(photo: photo, receipt: receipt, extended: media, period: 2_592_000, flags: .init(rawValue: 1_073_741_827), version: 19)

        let expected = PostboxEncoder()
        expected.encodeString("Annual", forKey: "t")
        expected.encodeString("Premium access", forKey: "d")
        expected.encodeString("EUR", forKey: "c")
        expected.encodeInt64(9_007_199_254_740_993, forKey: "ta")
        expected.encodeString("checkout", forKey: "sp")
        expected.encodeInt32(1_073_741_827, forKey: "f")
        expected.encodeObject(photo, forKey: "p")
        expected.encodeObject(media, forKey: "m")
        expected.encodeInt32(2_592_000, forKey: "sp")
        expected.encodeInt64(4_294_967_338, forKey: "r.p")
        expected.encodeInt32(2, forKey: "r.n")
        expected.encodeInt32(73, forKey: "r.i")
        expected.encodeInt32(19, forKey: "vrs")

        let data = encode(invoice)
        XCTAssertEqual(data, expected.makeData())
        let decoded = TelegramMediaInvoice(decoder: decoder(data))
        XCTAssertEqual(decoded.title, "Annual")
        XCTAssertEqual(decoded.description, "Premium access")
        XCTAssertEqual(decoded.currency, "EUR")
        XCTAssertEqual(decoded.totalAmount, 9_007_199_254_740_993)
        XCTAssertEqual(decoded.startParam, "checkout")
        XCTAssertEqual(decoded.subscriptionPeriod, 2_592_000)
        XCTAssertEqual(decoded.receiptMessageId, receipt)
        XCTAssertEqual(decoded.flags.rawValue, 1_073_741_827)
        XCTAssertEqual(decoded.extendedMedia, media)
        XCTAssertEqual(decoded.version, 19)
        XCTAssertNil(decoded.id)
        XCTAssertTrue(decoded.peerIds.isEmpty)
        let decodedPhoto = try XCTUnwrap(decoded.photo)
        let resource = try XCTUnwrap(decodedPhoto.resource as? HttpReferenceMediaResource)
        XCTAssertEqual(resource.url, "https://example.test/invoice.png")
        XCTAssertEqual(resource.size, 512)
        XCTAssertEqual(decodedPhoto.mimeType, "image/png")
        XCTAssertEqual(decodedPhoto.size, 512)
    }

    func testLegacyInvoiceDefaultsAndWritesExplicitOptionalNils() {
        let legacy = PostboxEncoder()
        legacy.encodeString("legacy-link", forKey: "sp")
        let invoice = TelegramMediaInvoice(decoder: decoder(legacy.makeData()))

        XCTAssertEqual(invoice.title, "")
        XCTAssertEqual(invoice.description, "")
        XCTAssertEqual(invoice.currency, "")
        XCTAssertEqual(invoice.totalAmount, 0)
        XCTAssertEqual(invoice.startParam, "legacy-link")
        XCTAssertEqual(invoice.flags.rawValue, 0)
        XCTAssertEqual(invoice.version, 0)
        XCTAssertNil(invoice.photo)
        XCTAssertNil(invoice.extendedMedia)
        XCTAssertNil(invoice.subscriptionPeriod)
        XCTAssertNil(invoice.receiptMessageId)
        XCTAssertEqual(TelegramMediaInvoice.lastVersion, 1)
        XCTAssertEqual(TelegramMediaInvoiceFlags().rawValue, 0)
        XCTAssertEqual(TelegramMediaInvoiceFlags.isTest.rawValue, 1)
        XCTAssertEqual(TelegramMediaInvoiceFlags.shippingAddressRequested.rawValue, 2)

        let expected = PostboxEncoder()
        expected.encodeString("", forKey: "t")
        expected.encodeString("", forKey: "d")
        expected.encodeString("", forKey: "c")
        expected.encodeInt64(0, forKey: "ta")
        expected.encodeString("legacy-link", forKey: "sp")
        expected.encodeInt32(0, forKey: "f")
        for key in ["p", "m", "sp", "r.p", "r.n", "r.i"] {
            expected.encodeNil(forKey: key)
        }
        expected.encodeInt32(0, forKey: "vrs")
        XCTAssertEqual(encode(invoice), expected.makeData())
    }

    func testReceiptRequiresThreeFieldsAndUsesTheirOriginalWidths() {
        for missing in ["r.p", "r.n", "r.i", ""] {
            let encoder = PostboxEncoder()
            if missing != "r.p" { encoder.encodeInt64(4_294_967_338, forKey: "r.p") }
            if missing != "r.n" { encoder.encodeInt32(2, forKey: "r.n") }
            if missing != "r.i" { encoder.encodeInt32(73, forKey: "r.i") }
            let decoded = TelegramMediaInvoice(decoder: decoder(encoder.makeData()))
            if missing.isEmpty {
                XCTAssertEqual(decoded.receiptMessageId?.peerId.toInt64(), 4_294_967_338)
                XCTAssertEqual(decoded.receiptMessageId?.namespace, 2)
                XCTAssertEqual(decoded.receiptMessageId?.id, 73)
            } else {
                XCTAssertNil(decoded.receiptMessageId, missing)
            }
        }

        let wrongWidth = PostboxEncoder()
        wrongWidth.encodeInt32(42, forKey: "r.p")
        wrongWidth.encodeInt32(2, forKey: "r.n")
        wrongWidth.encodeInt32(73, forKey: "r.i")
        XCTAssertNil(TelegramMediaInvoice(decoder: decoder(wrongWidth.makeData())).receiptMessageId)
    }

    func testLegacySubscriptionCanBeZeroWithoutAStartParameter() {
        initializeAccountManagement()
        let encoder = PostboxEncoder()
        encoder.encodeInt32(0, forKey: "sp")
        encoder.encodeObject(TelegramMediaUnsupported(), forKey: "p")
        let invoice = TelegramMediaInvoice(decoder: decoder(encoder.makeData()))

        XCTAssertEqual(invoice.startParam, "")
        XCTAssertEqual(invoice.subscriptionPeriod, 0)
        XCTAssertNil(invoice.photo)
    }

    func testExtendedPreviewEncodesExactFieldsAndExplicitNils() {
        let contents = Data([0, 255, 7])
        let preview = TelegramExtendedMedia.preview(dimensions: .init(width: 640, height: 360), immediateThumbnailData: contents, videoDuration: 0)
        let raw = decoder(encode(preview))
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("t"), 0)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("width"), 640)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("height"), 360)
        XCTAssertEqual(raw.decodeDataForKey("thumb"), contents)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("duration"), 0)

        let empty = TelegramExtendedMedia.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
        let emptyData = encode(empty)
        let emptyRaw = decoder(emptyData)
        XCTAssertEqual(emptyRaw.decodeOptionalInt32ForKey("t"), 0)
        for key in ["width", "height", "thumb", "duration"] {
            XCTAssertTrue(emptyRaw.decodeNilForKey(key), key)
        }
        XCTAssertEqual(TelegramExtendedMedia(decoder: decoder(emptyData)), empty)
    }

    func testExtendedPreviewRequiresBothDimensionsAndDefaultsTheType() {
        for key in ["width", "height"] {
            let encoder = PostboxEncoder()
            encoder.encodeInt32(20, forKey: key)
            encoder.encodeData(Data([9]), forKey: "thumb")
            let decoded = TelegramExtendedMedia(decoder: decoder(encoder.makeData()))
            XCTAssertEqual(decoded, .preview(dimensions: nil, immediateThumbnailData: Data([9]), videoDuration: nil))
        }
    }

    func testExtendedFullMediaUsesItsOwnStoredObjectAndEquality() throws {
        initializeAccountManagement()
        let full = TelegramExtendedMedia.full(media: TelegramMediaDice(emoji: "🎲", value: 4))
        let data = encode(full)
        let raw = decoder(data)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("t"), 1)
        let rawDice = try XCTUnwrap(raw.decodeObjectForKey("media") as? TelegramMediaDice)
        XCTAssertEqual(rawDice.emoji, "🎲")
        XCTAssertEqual(rawDice.value, 4)
        let decoded = TelegramExtendedMedia(decoder: decoder(data))
        XCTAssertEqual(decoded, full)
        XCTAssertNotEqual(decoded, .full(media: TelegramMediaDice(emoji: "🎲", value: 5)))

        let preview = TelegramExtendedMedia.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
        XCTAssertNotEqual(decoded, preview)
        XCTAssertNotEqual(preview, decoded)
    }

    func testExtendedPreviewEqualityChecksDimensionsThumbnailAndDuration() {
        let dimensions = PixelDimensions(width: 640, height: 360)
        let data = Data([1])
        let expected = TelegramExtendedMedia.preview(dimensions: dimensions, immediateThumbnailData: data, videoDuration: 0)
        XCTAssertEqual(expected, .preview(dimensions: dimensions, immediateThumbnailData: data, videoDuration: 0))
        XCTAssertNotEqual(expected, .preview(dimensions: nil, immediateThumbnailData: data, videoDuration: 0))
        XCTAssertNotEqual(expected, .preview(dimensions: dimensions, immediateThumbnailData: Data(), videoDuration: 0))
        XCTAssertNotEqual(expected, .preview(dimensions: dimensions, immediateThumbnailData: data, videoDuration: nil))
    }

    func testInvoiceEqualityChecksEachComparedFieldAndIgnoresPhotoAndMetadata() {
        let base = makeInvoice()
        XCTAssertFalse(base.isEqual(to: TelegramMediaUnsupported()))
        XCTAssertFalse(base.isSemanticallyEqual(to: TelegramMediaUnsupported()))
        let changed: [(String, TelegramMediaInvoice)] = [
            ("title", makeInvoice(title: "Monthly")),
            ("description", makeInvoice(description: "Different")),
            ("currency", makeInvoice(currency: "USD")),
            ("amount", makeInvoice(amount: Int64.min)),
            ("start parameter", makeInvoice(start: "elsewhere")),
            ("receipt", makeInvoice(receipt: .init(peerId: PeerId(7), namespace: 0, id: 3))),
            ("flags", makeInvoice(flags: .shippingAddressRequested)),
            ("extended media", makeInvoice(extended: .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil))),
            ("subscription period", makeInvoice(period: 0)),
            ("version", makeInvoice(version: 2))
        ]
        for (field, invoice) in changed {
            XCTAssertNotEqual(base, invoice, field)
            XCTAssertFalse(base.isSemanticallyEqual(to: invoice), field)
        }
        let photographed = makeInvoice(photo: webPhoto())
        photographed.id = MediaId(namespace: 0, id: 42)
        photographed.peerIds = [PeerId(43)]
        XCTAssertEqual(base, photographed)
        XCTAssertTrue(base.isSemanticallyEqual(to: photographed))
    }

    func testUpdatingExtendedMediaKeepsEveryInvoiceField() {
        let photo = webPhoto()
        let receipt = MessageId(peerId: PeerId(44), namespace: 2, id: 17)
        let original = makeInvoice(photo: photo, receipt: receipt, period: 30, flags: [.isTest, .shippingAddressRequested], version: 3)
        let media = TelegramExtendedMedia.full(media: TelegramMediaDice(emoji: "🎲", value: 6))
        let updated = original.withUpdatedExtendedMedia(media)

        XCTAssertFalse(updated === original)
        XCTAssertNil(original.extendedMedia)
        XCTAssertEqual(updated.extendedMedia, media)
        XCTAssertEqual(updated.title, "Annual")
        XCTAssertEqual(updated.description, "Premium access")
        XCTAssertTrue(updated.photo === photo)
        XCTAssertEqual(updated.receiptMessageId, receipt)
        XCTAssertEqual(updated.currency, "EUR")
        XCTAssertEqual(updated.totalAmount, 9_007_199_254_740_993)
        XCTAssertEqual(updated.startParam, "checkout")
        XCTAssertEqual(updated.subscriptionPeriod, 30)
        XCTAssertEqual(updated.flags.rawValue, 3)
        XCTAssertEqual(updated.version, 3)
    }

    private func makeInvoice(title: String = "Annual", description: String = "Premium access", photo: TelegramMediaWebFile? = nil, receipt: MessageId? = nil, currency: String = "EUR", amount: Int64 = 9_007_199_254_740_993, start: String = "checkout", extended: TelegramExtendedMedia? = nil, period: Int32? = nil, flags: TelegramMediaInvoiceFlags = [], version: Int32 = 1) -> TelegramMediaInvoice {
        TelegramMediaInvoice(title: title, description: description, photo: photo, receiptMessageId: receipt, currency: currency, totalAmount: amount, startParam: start, extendedMedia: extended, subscriptionPeriod: period, flags: flags, version: version)
    }

    private func webPhoto() -> TelegramMediaWebFile {
        TelegramMediaWebFile(resource: HttpReferenceMediaResource(url: "https://example.test/invoice.png", size: 512), mimeType: "image/png", size: 512, attributes: [])
    }

    private func encode(_ value: PostboxCoding) -> Data {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return encoder.makeData()
    }

    private func decoder(_ data: Data) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: data))
    }
}
