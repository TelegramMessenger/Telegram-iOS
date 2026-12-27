import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class AdditionalMediaTests: XCTestCase {
    func testWidgetPostboxKeepsIndependentFlagsAndOpaqueState() {
        let widget = TelegramMediaWidget(decoder: read {
            $0.encodeInt32(360, forKey: "w")
            $0.encodeInt32(180, forKey: "h")
            $0.encodeData(Data([120, 218]), forKey: "p")
            $0.encodeInt32(69, forKey: "f")
            $0.encodeData(Data([0, 255]), forKey: "cd")
            $0.encodeData(Data([128, 0]), forKey: "pd")
            $0.encodeInt64(-9_007_199_254_740_993, forKey: "ph")
            $0.encodeInt64(9_007_199_254_740_993, forKey: "wi")
            $0.encodeInt32(-1, forKey: "im")
        })
        XCTAssertEqual(widget.width, 360)
        XCTAssertEqual(widget.height, 180)
        XCTAssertEqual(widget.payload, Data([120, 218]))
        XCTAssertTrue(widget.isCopy)
        XCTAssertFalse(widget.canQuery)
        XCTAssertTrue(widget.backgroundQuery)
        XCTAssertEqual(widget.chatData, Data([0, 255]))
        XCTAssertEqual(widget.publicData, Data([128, 0]))
        XCTAssertEqual(widget.publicDataHash, -9_007_199_254_740_993)
        XCTAssertEqual(widget.widgetId, 9_007_199_254_740_993)
        XCTAssertTrue(widget.invertMedia)
        XCTAssertNil(widget.id)
        XCTAssertTrue(widget.peerIds.isEmpty)

        let encoded = read { widget.encode($0) }
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("w"), 360)
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("h"), 180)
        XCTAssertEqual(encoded.decodeDataForKey("p"), Data([120, 218]))
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("im"), 1)
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("f"), 5)
        XCTAssertEqual(encoded.decodeDataForKey("cd"), Data([0, 255]))
        XCTAssertEqual(encoded.decodeDataForKey("pd"), Data([128, 0]))
        XCTAssertEqual(encoded.decodeOptionalInt64ForKey("ph"), -9_007_199_254_740_993)
        XCTAssertEqual(encoded.decodeOptionalInt64ForKey("wi"), 9_007_199_254_740_993)
    }

    func testLegacyWidgetDefaultsAndOmissionOfMissingState() {
        let legacy = TelegramMediaWidget(decoder: read {
            $0.encodeInt32(120, forKey: "w")
            $0.encodeData(Data([1, 2, 3]), forKey: "p")
        })
        XCTAssertEqual(legacy.width, 120)
        XCTAssertEqual(legacy.height, 0)
        XCTAssertEqual(legacy.payload, Data([1, 2, 3]))
        XCTAssertFalse(legacy.isCopy)
        XCTAssertFalse(legacy.canQuery)
        XCTAssertFalse(legacy.backgroundQuery)
        XCTAssertFalse(legacy.invertMedia)
        XCTAssertNil(legacy.chatData)
        XCTAssertNil(legacy.publicData)
        XCTAssertNil(legacy.publicDataHash)
        XCTAssertNil(legacy.widgetId)
        let encoded = read { legacy.encode($0) }
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("f"), 0)
        XCTAssertEqual(encoded.decodeOptionalInt32ForKey("im"), 0)
        for key in ["cd", "pd", "ph", "wi"] {
            XCTAssertFalse(encoded.containsKey(key), key)
        }
        let empty = TelegramMediaWidget(decoder: read { _ in })
        XCTAssertEqual(empty.width, 0)
        XCTAssertEqual(empty.height, 0)
        XCTAssertEqual(empty.payload, Data())
    }

    func testWidgetForwardKeepsSharedStateAndDropsChatStateAndQueryPermissions() {
        let original = makeWidget()
        let forward = original.forwardedCopy()
        XCTAssertEqual(forward.width, 360)
        XCTAssertEqual(forward.height, 180)
        XCTAssertEqual(forward.payload, Data([1, 2, 3]))
        XCTAssertTrue(forward.isCopy)
        XCTAssertFalse(forward.canQuery)
        XCTAssertFalse(forward.backgroundQuery)
        XCTAssertTrue(forward.invertMedia)
        XCTAssertNil(forward.chatData)
        XCTAssertEqual(forward.publicData, Data([4]))
        XCTAssertEqual(forward.publicDataHash, 5)
        XCTAssertEqual(forward.widgetId, 6)
        XCTAssertEqual(read { forward.encode($0) }.decodeOptionalInt32ForKey("f"), 1)
        XCTAssertEqual(read { original.encode($0) }.decodeOptionalInt32ForKey("f"), 6)

        let normalCaption = original.withUpdatedCaptionInversion(false)
        XCTAssertEqual(normalCaption, makeWidget(invertMedia: false))
        XCTAssertNotEqual(normalCaption, original)
        XCTAssertEqual(normalCaption.withUpdatedCaptionInversion(true), original)
    }

    func testWidgetEqualityIncludesDimensionsPermissionsStateAndCaptionInversion() {
        let original = makeWidget()
        XCTAssertEqual(original, TelegramMediaWidget(decoder: read { original.encode($0) }))
        XCTAssertTrue(original.isSemanticallyEqual(to: makeWidget()))
        let alternatives = [
            makeWidget(width: 361), makeWidget(height: 181), makeWidget(payload: Data([1, 2])),
            makeWidget(isCopy: true), makeWidget(canQuery: false), makeWidget(backgroundQuery: false),
            makeWidget(chatData: nil), makeWidget(publicData: Data()), makeWidget(publicDataHash: 0),
            makeWidget(widgetId: 7), makeWidget(invertMedia: false)
        ]
        for (index, changed) in alternatives.enumerated() {
            XCTAssertFalse(original.isSemanticallyEqual(to: changed), "changed field \(index)")
        }
        XCTAssertFalse(original.isEqual(to: makeGame()))
    }

    func testWidgetLoadsKnownZlibAndGzipPayloadsAndRejectsInvalidStreams() throws {
        let html = "<!doctype html><b>café ☕</b>"
        let zlib = try XCTUnwrap(Data(base64Encoded: "eNqzUUzJTy6pLEhVyCjJzbGzSbJLTkw7vFLh0YypNvpJdgC5BwwV"))
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAA/7NRTMlPLqksSFXIKMnNsbNJsktOTDu8UuHRjKk2+kl2AJ3KQ4YfAAAA"))
        let invalidUTF8 = try XCTUnwrap(Data(base64Encoded: "eNr7DwABAAEA"))
        XCTAssertEqual(TelegramMediaWidget(width: 0, height: 0, payload: zlib).html(), html)
        XCTAssertEqual(TelegramMediaWidget(width: 0, height: 0, payload: gzip).html(), html)
        let local = try XCTUnwrap(TelegramMediaWidget(html: html, width: 250, height: 90))
        XCTAssertEqual(local.width, 250)
        XCTAssertEqual(local.height, 90)
        XCTAssertEqual(Data(local.payload.prefix(2)), Data([0x78, 0xda]))
        XCTAssertEqual(local.html(), html)
        for payload in [Data(), Data([0x1f]), Data([0x78, 0x00]), Data(zlib.dropFirst(2).dropLast(4)), Data(zlib.dropLast()), invalidUTF8] {
            XCTAssertNil(TelegramMediaWidget(width: 0, height: 0, payload: payload).html())
        }
    }

    func testGamePostboxDecodesAndReencodesRealImageAndFileObjects() {
        initializeAccountManagement()
        let image = makeImage(17)
        let file = makeFile(24)
        let game = TelegramMediaGame(decoder: read {
            $0.encodeInt64(9_007_199_254_740_993, forKey: "i")
            $0.encodeInt64(-45, forKey: "h")
            $0.encodeString("game-short", forKey: "n")
            $0.encodeString("Game Title", forKey: "t")
            $0.encodeString("A game description", forKey: "d")
            $0.encodeObject(image, forKey: "p")
            $0.encodeObject(file, forKey: "f")
        })
        XCTAssertEqual(game.id, MediaId(namespace: 11, id: 9_007_199_254_740_993))
        XCTAssertTrue(game.peerIds.isEmpty)
        XCTAssertEqual(game.accessHash, -45)
        XCTAssertEqual(game.name, "game-short")
        XCTAssertEqual(game.title, "Game Title")
        XCTAssertEqual(game.description, "A game description")
        XCTAssertEqual(game.image?.imageId, MediaId(namespace: Namespaces.Media.CloudImage, id: 17))
        XCTAssertEqual(game.file?.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 24))
        let encoded = read { game.encode($0) }
        XCTAssertEqual(encoded.decodeOptionalInt64ForKey("i"), 9_007_199_254_740_993)
        XCTAssertEqual(encoded.decodeOptionalInt64ForKey("h"), -45)
        XCTAssertEqual(encoded.decodeOptionalStringForKey("n"), "game-short")
        XCTAssertEqual(encoded.decodeOptionalStringForKey("t"), "Game Title")
        XCTAssertEqual(encoded.decodeOptionalStringForKey("d"), "A game description")
        XCTAssertEqual((encoded.decodeObjectForKey("p") as? TelegramMediaImage)?.imageId, image.imageId)
        XCTAssertEqual((encoded.decodeObjectForKey("f") as? TelegramMediaFile)?.resource.id, MediaResourceId("telegram-local-file-24"))
        XCTAssertEqual(TelegramMediaGame(decoder: read { game.encode($0) }), game)
    }

    func testGameMissingPostboxFieldsDefaultAndEncodeExplicitNilMedia() {
        let game = TelegramMediaGame(decoder: read { $0.encodeString("legacy", forKey: "n") })
        XCTAssertEqual(game.id, MediaId(namespace: 11, id: 0))
        XCTAssertEqual(game.accessHash, 0)
        XCTAssertEqual(game.name, "legacy")
        XCTAssertEqual(game.title, "")
        XCTAssertEqual(game.description, "")
        XCTAssertNil(game.image)
        XCTAssertNil(game.file)
        let encoded = read { game.encode($0) }
        XCTAssertTrue(encoded.decodeNilForKey("p"))
        XCTAssertTrue(encoded.decodeNilForKey("f"))
        let empty = TelegramMediaGame(decoder: read { _ in })
        XCTAssertEqual(empty.name, "")
    }

    func testGameEqualityIncludesMediaAndAllStoredText() {
        let game = makeGame()
        XCTAssertTrue(game.isSemanticallyEqual(to: makeGame()))
        let changes = [
            makeGame(id: 78), makeGame(accessHash: 26), makeGame(name: "Short"),
            makeGame(title: "Other"), makeGame(description: "Other"), makeGame(image: makeImage(1)), makeGame(file: makeFile(2))
        ]
        for (index, change) in changes.enumerated() {
            XCTAssertNotEqual(game, change, "changed field \(index)")
        }
        let complete = makeGame(image: makeImage(1), file: makeFile(2))
        XCTAssertEqual(complete, makeGame(image: makeImage(1), file: makeFile(2)))
        XCTAssertNotEqual(complete, makeGame(image: makeImage(3), file: makeFile(2)))
        XCTAssertNotEqual(complete, makeGame(image: makeImage(1), file: makeFile(3)))
        XCTAssertFalse(game.isEqual(to: makeWidget()))
    }

    func testMapPostboxDecodesCoordinatesLiveSettingsAndNestedFields() throws {
        let venue = makeVenue()
        let address = makeAddress()
        let map = TelegramMediaMap(decoder: read {
            $0.encodeDouble(51.5, forKey: "la")
            $0.encodeDouble(-0.125, forKey: "lo")
            $0.encodeInt32(270, forKey: "hdg")
            $0.encodeDouble(12.5, forKey: "acc")
            $0.encodeObject(venue, forKey: "ve")
            $0.encodeObject(address, forKey: "adr")
            $0.encodeInt32(2_147_483_647, forKey: "bt")
            $0.encodeInt32(75, forKey: "pnr")
        })
        XCTAssertEqual(map.latitude, 51.5)
        XCTAssertEqual(map.longitude, -0.125)
        XCTAssertEqual(map.heading, 270)
        XCTAssertEqual(map.accuracyRadius, 12.5)
        XCTAssertEqual(map.liveBroadcastingTimeout, liveLocationIndefinitePeriod)
        XCTAssertEqual(map.liveProximityNotificationRadius, 75)
        XCTAssertNil(map.id)
        XCTAssertTrue(map.peerIds.isEmpty)
        XCTAssertEqual(map.venue?.title, "Archive")
        XCTAssertEqual(map.venue?.type, "museum")
        XCTAssertEqual(map.address?.country, "GB")
        XCTAssertEqual(map.address?.city, "London")

        let fields = read { map.encode($0) }
        XCTAssertEqual(fields.decodeOptionalDoubleForKey("la"), 51.5)
        XCTAssertEqual(fields.decodeOptionalDoubleForKey("lo"), -0.125)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("hdg"), 270)
        XCTAssertEqual(fields.decodeOptionalDoubleForKey("acc"), 12.5)
        XCTAssertEqual(try XCTUnwrap(fields.decodeObjectForKey("ve", decoder: { MapVenue(decoder: $0) }) as? MapVenue).title, "Archive")
        XCTAssertEqual(try XCTUnwrap(fields.decodeObjectForKey("adr", decoder: { MapGeoAddress(decoder: $0) }) as? MapGeoAddress).street, "West Road")
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("bt"), 2_147_483_647)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("pnr"), 75)
    }

    func testLegacyMapKeepsOptionalFieldsAbsentAndCanonicalizesThemAsNil() {
        let map = TelegramMediaMap(decoder: read { $0.encodeDouble(-4.5, forKey: "la") })
        XCTAssertEqual(map.latitude, -4.5)
        XCTAssertEqual(map.longitude, 0)
        XCTAssertNil(map.heading)
        XCTAssertNil(map.accuracyRadius)
        XCTAssertNil(map.venue)
        XCTAssertNil(map.address)
        XCTAssertNil(map.liveBroadcastingTimeout)
        XCTAssertNil(map.liveProximityNotificationRadius)
        let fields = read { map.encode($0) }
        for key in ["hdg", "acc", "ve", "adr", "bt", "pnr"] {
            XCTAssertTrue(fields.decodeNilForKey(key), key)
        }
        XCTAssertEqual(TelegramMediaMap(decoder: read { map.encode($0) }), map)
    }

    func testVenueAndGeoAddressHaveDistinctOptionalFieldEncoding() {
        let venue = MapVenue(decoder: read {
            $0.encodeString("Museum", forKey: "ti")
            $0.encodeString("directory", forKey: "pr")
            $0.encodeString("place-7", forKey: "id")
        })
        XCTAssertEqual(venue.title, "Museum")
        XCTAssertEqual(venue.provider, "directory")
        XCTAssertEqual(venue.id, "place-7")
        XCTAssertNil(venue.address)
        XCTAssertNil(venue.type)
        let venueFields = read { venue.encode($0) }
        XCTAssertEqual(venueFields.decodeOptionalStringForKey("ti"), "Museum")
        XCTAssertTrue(venueFields.decodeNilForKey("ad"))
        XCTAssertEqual(venueFields.decodeOptionalStringForKey("pr"), "directory")
        XCTAssertEqual(venueFields.decodeOptionalStringForKey("id"), "place-7")
        XCTAssertTrue(venueFields.decodeNilForKey("ty"))
        let unnamed = MapVenue(decoder: read { _ in })
        XCTAssertEqual(unnamed.title, "")
        for key in ["ad", "pr", "id", "ty"] {
            XCTAssertTrue(read { unnamed.encode($0) }.decodeNilForKey(key), key)
        }
        let completeVenue = read { makeVenue().encode($0) }
        XCTAssertEqual(completeVenue.decodeOptionalStringForKey("ad"), "West Road")
        XCTAssertEqual(completeVenue.decodeOptionalStringForKey("ty"), "museum")

        let address = MapGeoAddress(decoder: read {
            $0.encodeString("GB", forKey: "gp_co")
            $0.encodeString("London", forKey: "gp_ci")
        })
        XCTAssertEqual(address.country, "GB")
        XCTAssertEqual(address.city, "London")
        XCTAssertNil(address.state)
        XCTAssertNil(address.street)
        let addressFields = read { address.encode($0) }
        XCTAssertEqual(addressFields.decodeOptionalStringForKey("gp_co"), "GB")
        XCTAssertFalse(addressFields.containsKey("gp_sta"))
        XCTAssertEqual(addressFields.decodeOptionalStringForKey("gp_ci"), "London")
        XCTAssertFalse(addressFields.containsKey("gp_str"))
        let complete = read { makeAddress().encode($0) }
        XCTAssertEqual(complete.decodeOptionalStringForKey("gp_sta"), "England")
        XCTAssertEqual(complete.decodeOptionalStringForKey("gp_str"), "West Road")
        XCTAssertEqual(MapGeoAddress(decoder: read { _ in }).country, "")
    }

    func testMapEqualityTracksLiveSettingsAndVenueIdentity() {
        let original = makeMap()
        XCTAssertTrue(original.isSemanticallyEqual(to: makeMap()))
        XCTAssertEqual(original, makeMap(venue: makeVenue(title: "Renamed"), address: makeAddress(city: "Bristol")))
        XCTAssertEqual(makeVenue(), makeVenue(title: "Renamed"))
        XCTAssertNotEqual(makeAddress(), makeAddress(country: "IE"))
        XCTAssertNotEqual(makeAddress(), makeAddress(state: nil))
        XCTAssertNotEqual(makeAddress(), makeAddress(city: "Bristol"))
        XCTAssertNotEqual(makeAddress(), makeAddress(street: "East Road"))
        let distinct = [
            makeMap(latitude: 51.75), makeMap(longitude: -0.25), makeMap(heading: nil), makeMap(accuracy: 13.5),
            makeMap(venue: nil), makeMap(venue: makeVenue(address: "East Road")), makeMap(venue: makeVenue(provider: nil)),
            makeMap(venue: makeVenue(id: "place-8")), makeMap(venue: makeVenue(type: "park")),
            makeMap(timeout: 3_600), makeMap(proximity: nil)
        ]
        for (index, changed) in distinct.enumerated() {
            XCTAssertNotEqual(original, changed, "changed field \(index)")
        }
        XCTAssertFalse(original.isEqual(to: makeGame()))
    }

    private func read(_ write: (PostboxEncoder) -> Void) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        write(encoder)
        return PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
    }

    private func makeWidget(
        width: Int32 = 360,
        height: Int32 = 180,
        payload: Data = Data([1, 2, 3]),
        isCopy: Bool = false,
        canQuery: Bool = true,
        backgroundQuery: Bool = true,
        chatData: Data? = Data([3]),
        publicData: Data? = Data([4]),
        publicDataHash: Int64? = 5,
        widgetId: Int64? = 6,
        invertMedia: Bool = true
    ) -> TelegramMediaWidget {
        return TelegramMediaWidget(
            width: width, height: height, payload: payload, isCopy: isCopy, canQuery: canQuery,
            backgroundQuery: backgroundQuery, chatData: chatData, publicData: publicData,
            publicDataHash: publicDataHash, widgetId: widgetId, invertMedia: invertMedia
        )
    }

    private func makeImage(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func makeFile(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "image/webp", size: 12, attributes: [], alternativeRepresentations: []
        )
    }

    private func makeGame(id: Int64 = 77, accessHash: Int64 = 25, name: String = "short", title: String = "Game", description: String = "Description", image: TelegramMediaImage? = nil, file: TelegramMediaFile? = nil) -> TelegramMediaGame {
        return TelegramMediaGame(gameId: id, accessHash: accessHash, name: name, title: title, description: description, image: image, file: file)
    }

    private func makeVenue(title: String = "Archive", address: String? = "West Road", provider: String? = "directory", id: String? = "place-7", type: String? = "museum") -> MapVenue {
        return MapVenue(title: title, address: address, provider: provider, id: id, type: type)
    }

    private func makeAddress(country: String = "GB", state: String? = "England", city: String? = "London", street: String? = "West Road") -> MapGeoAddress {
        return MapGeoAddress(country: country, state: state, city: city, street: street)
    }

    private func makeMap(
        latitude: Double = 51.5,
        longitude: Double = -0.125,
        heading: Int32? = 270,
        accuracy: Double? = 12.5,
        venue: MapVenue? = MapVenue(title: "Archive", address: "West Road", provider: "directory", id: "place-7", type: "museum"),
        address: MapGeoAddress? = MapGeoAddress(country: "GB", state: "England", city: "London", street: "West Road"),
        timeout: Int32? = 2_147_483_647,
        proximity: Int32? = 75
    ) -> TelegramMediaMap {
        return TelegramMediaMap(
            latitude: latitude, longitude: longitude, heading: heading, accuracyRadius: accuracy,
            venue: venue, address: address, liveBroadcastingTimeout: timeout, liveProximityNotificationRadius: proximity
        )
    }
}
