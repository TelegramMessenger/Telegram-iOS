import XCTest
import Postbox
import FlatBuffers
// The flatc-generated TelegramCore_* types live in this module, not in TelegramCore.
import FlatSerialization
import TelegramApi
@testable import TelegramCore

/// Layer 239's `display_metadata` of `documentAttributeVideo` (flag 6): a round video message's layout as events. It
/// must survive the wire both ways and both stores, and a video stored before it existed must still read.
final class VideoDisplayMetadataTests: XCTestCase {
    private typealias Metadata = TelegramMediaVideoDisplayMetadata

    /// One event of every kind (the design's worked example, timescale 600).
    private let sample = TelegramMediaVideoDisplayMetadata(events: [
        .init(pts: 0, isInstant: true, data: .trackMap(primary: .init(x: 480, y: 480, w: 4800, h: 4800), secondary: .init(x: 5987, y: 227, w: 2267, h: 2267))),
        .init(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
        .init(pts: 0, isInstant: true, data: .shape(.circle)),
        .init(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false)),
        .init(pts: 1200, isInstant: false, data: .layout(swapped: true, pip: true)),
        .init(pts: 1280, isInstant: true, data: .trackMap(primary: .init(x: 5987, y: 227, w: 2267, h: 2267), secondary: .init(x: 480, y: 480, w: 4800, h: 4800))),
        .init(pts: 1800, isInstant: false, data: .shape(.heart)),
        .init(pts: 2400, isInstant: false, data: .pipMove(x: 4224, y: 1536)),
        .init(pts: 2700, isInstant: false, data: .pipMove(x: 1210, y: 4290)),
        .init(pts: 2700, isInstant: false, data: .pipCorner(left: true, bottom: true)),
        .init(pts: 3000, isInstant: true, data: .shape(.hexagon)),
        .init(pts: 3100, isInstant: false, data: .shape(.squircle)),
        .init(pts: 3200, isInstant: false, data: .trackMap(primary: .init(x: 480, y: 480, w: 4800, h: 4800), secondary: nil))
    ])

    private func video(_ displayMetadata: TelegramMediaVideoDisplayMetadata?) -> TelegramMediaFileAttribute {
        return .Video(duration: 5.0, size: PixelDimensions(width: 848, height: 848), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: displayMetadata)
    }

    private func displayMetadata(_ attribute: TelegramMediaFileAttribute?) -> TelegramMediaVideoDisplayMetadata? {
        guard case let .Video(_, _, _, _, _, _, displayMetadata) = attribute else {
            return nil
        }
        return displayMetadata
    }

    /// Serialized as the upload sends it, parsed as an incoming document reads it.
    private func wireRoundTrip(_ attribute: Api.DocumentAttribute) -> TelegramMediaFileAttribute? {
        let buffer = Buffer()
        attribute.serialize(buffer, true)
        guard let parsed = Api.parse(buffer) as? Api.DocumentAttribute else {
            return nil
        }
        return telegramMediaFileAttributesFromApiAttributes([parsed]).first
    }

    private func uploadedFlags(_ attribute: TelegramMediaFileAttribute) -> Int32? {
        guard case let .documentAttributeVideo(data) = inputDocumentAttributesFromFileAttributes([attribute]).first else {
            return nil
        }
        return data.flags
    }

    private func postboxRoundTrip(_ attribute: TelegramMediaFileAttribute) -> TelegramMediaFileAttribute {
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        return TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    private func flatBuffersRoundTrip(_ attribute: TelegramMediaFileAttribute) throws -> TelegramMediaFileAttribute {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = attribute.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var byteBuffer = ByteBuffer(data: builder.data)
        let object: TelegramCore_TelegramMediaFileAttribute = FlatBuffers_getRoot(byteBuffer: &byteBuffer)
        return try TelegramMediaFileAttribute(flatBuffersObject: object)
    }

    // MARK: - The wire

    func testApiRoundTrip() throws {
        let uploaded = try XCTUnwrap(inputDocumentAttributesFromFileAttributes([self.video(self.sample)]).first)
        let received = self.wireRoundTrip(uploaded)
        XCTAssertEqual(self.displayMetadata(received), self.sample)
        guard case let .Video(_, size, flags, _, _, _, _) = received else {
            return XCTFail("not a video: \(String(describing: received))")
        }
        XCTAssertTrue(flags.contains(.instantRoundVideo))
        XCTAssertEqual(size, PixelDimensions(width: 848, height: 848))
    }

    func testUploadSetsFlagSix() {
        XCTAssertEqual(self.uploadedFlags(self.video(self.sample)).map { $0 & (1 << 6) }, 1 << 6)
        XCTAssertEqual(self.uploadedFlags(self.video(nil)).map { $0 & (1 << 6) }, 0)
    }

    func testEmptyListIsNil() {
        let incoming = Api.DocumentAttribute.documentAttributeVideo(.init(flags: (1 << 0) | (1 << 6), duration: 5.0, w: 848, h: 848, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: .videoMessageDisplayMetadata(.init(events: []))))
        let received = self.wireRoundTrip(incoming)
        XCTAssertNotNil(received)
        XCTAssertNil(self.displayMetadata(received))
        XCTAssertEqual(self.uploadedFlags(self.video(TelegramMediaVideoDisplayMetadata(events: []))).map { $0 & (1 << 6) }, 0)
    }

    // MARK: - The stores

    func testPostboxRoundTrip() {
        XCTAssertEqual(self.postboxRoundTrip(self.video(self.sample)), self.video(self.sample))
        XCTAssertEqual(self.postboxRoundTrip(self.video(nil)), self.video(nil))
    }

    func testFlatBuffersRoundTrip() throws {
        XCTAssertEqual(try self.flatBuffersRoundTrip(self.video(self.sample)), self.video(self.sample))
        XCTAssertEqual(try self.flatBuffersRoundTrip(self.video(nil)), self.video(nil))
    }

    /// A video stored before the field existed: exactly the keys the old encoder wrote, and a FlatBuffers table
    /// without field 7.
    func testOldStoredVideoReadsNil() throws {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(4, forKey: "t")
        encoder.encodeDouble(5.0, forKey: "dur")
        encoder.encodeInt32(848, forKey: "w")
        encoder.encodeInt32(848, forKey: "h")
        encoder.encodeInt32(TelegramMediaVideoFlags.instantRoundVideo.rawValue, forKey: "f")
        encoder.encodeNil(forKey: "prs")
        encoder.encodeNil(forKey: "ct")
        encoder.encodeNil(forKey: "vc")
        let fromPostbox = TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(fromPostbox, self.video(nil))

        var builder = FlatBufferBuilder(initialSize: 1024)
        let start = TelegramCore_TelegramMediaFileAttribute_Video.startTelegramMediaFileAttribute_Video(&builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(duration: 5.0, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(width: 848, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(height: 848, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(flags: TelegramMediaVideoFlags.instantRoundVideo.rawValue, &builder)
        // No add(displayMetadata:): an old record.
        let value = TelegramCore_TelegramMediaFileAttribute_Video.endTelegramMediaFileAttribute_Video(&builder, start: start)
        let offset = TelegramCore_TelegramMediaFileAttribute.createTelegramMediaFileAttribute(&builder, valueType: .telegrammediafileattributeVideo, valueOffset: value)
        builder.finish(offset: offset)
        var byteBuffer = ByteBuffer(data: builder.data)
        let object: TelegramCore_TelegramMediaFileAttribute = FlatBuffers_getRoot(byteBuffer: &byteBuffer)
        XCTAssertEqual(try TelegramMediaFileAttribute(flatBuffersObject: object), self.video(nil))
    }
}
