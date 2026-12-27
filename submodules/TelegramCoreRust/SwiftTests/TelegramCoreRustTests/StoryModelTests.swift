import XCTest
import Postbox
@testable import TelegramCore

final class StoryModelTests: XCTestCase {
    private let frame = MediaArea.Coordinates(x: 13.25, y: 76, width: 42, height: 7.5, rotation: -32.5, cornerRadius: nil)
    private let geometry: [String: Double] = ["x": 13.25, "y": 76, "width": 42, "height": 7.5, "rotation": -32.5]

    private func decode(_ fields: [String: Any]) throws -> MediaArea {
        try JSONDecoder().decode(MediaArea.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testStoredAreaTagsAndPayloads() throws {
        let pin = MediaArea.Venue(latitude: -33.5, longitude: 151.25, venue: nil, address: nil, queryId: nil, resultId: nil)
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))
        let message = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 81)
        let cases: [(MediaArea, [String: Any])] = [
            (.venue(coordinates: frame, venue: pin), ["type": 0, "value": ["latitude": -33.5, "longitude": 151.25]]),
            (.reaction(coordinates: frame, reaction: .builtin("🔥"), flags: [.isDark, .isFlipped]), ["type": 1, "value": ["v": "🔥"], "flags": 3]),
            (.reaction(coordinates: frame, reaction: .custom(9007199254740993), flags: [.isFlipped]), ["type": 1, "value": ["cfid": 9007199254740993], "flags": 2]),
            (.reaction(coordinates: frame, reaction: .stars, flags: .init()), ["type": 1, "value": ["star": 0], "flags": 0]),
            (.channelMessage(coordinates: frame, messageId: message), ["type": 2, "value": ["peerId": ["iv": 8589934634], "namespace": 0, "id": 81] as [String: Any]]),
            (.link(coordinates: frame, url: "https://t.me/a?x=1&y=2"), ["type": 3, "value": "https://t.me/a?x=1&y=2"]),
            (.weather(coordinates: frame, emoji: "❄️", temperature: -4.5, color: -1), ["type": 4, "value": "❄️", "temperature": -4.5, "color": -1]),
            (.starGift(coordinates: frame, slug: "Globe-21"), ["type": 5, "value": "Globe-21"])
        ]
        for (area, payload) in cases {
            var fields = payload
            fields["coordinates"] = geometry
            XCTAssertEqual(area.coordinates, frame)
            XCTAssertEqual(try decode(fields), area)
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(area))
            XCTAssertEqual(try XCTUnwrap(encoded as? NSDictionary), fields as NSDictionary)
        }
    }

    func testLegacyDefaultsAndUnknownReactionBits() throws {
        let weather = try decode(["type": 4, "coordinates": geometry, "value": "☀️", "temperature": 0])
        XCTAssertEqual(weather, .weather(coordinates: frame, emoji: "☀️", temperature: 0, color: 0))
        var fields: [String: Any] = ["type": 1, "coordinates": geometry, "value": ["v": "👏"]]
        XCTAssertEqual(try decode(fields), .reaction(coordinates: frame, reaction: .builtin("👏"), flags: []))
        fields["flags"] = 65
        let flagged = try decode(fields)
        XCTAssertEqual(flagged, .reaction(coordinates: frame, reaction: .builtin("👏"), flags: .init(rawValue: 65)))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(flagged)) as? [String: Any]
        XCTAssertEqual(encoded?["flags"] as? Int, 65)
    }

    func testRoundedVenuePreservesEmbeddedPostboxObjects() throws {
        initializeAccountManagement()
        var rounded = frame
        rounded.cornerRadius = 2.75
        let place = MapVenue(title: "Café", address: "1 Park St", provider: "maps", id: "001", type: "cafe")
        let address = MapGeoAddress(country: "AU", state: "NSW", city: "Sydney", street: "Park St")
        let pin = MediaArea.Venue(latitude: -33.5, longitude: 151.25, venue: place, address: address, queryId: Int64.max, resultId: "nearby:7")
        let data = try JSONEncoder().encode(MediaArea.venue(coordinates: rounded, venue: pin))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["coordinates"] as? [String: Double])?["cornerRadius"], 2.75)
        guard case let .venue(coordinates, decoded) = try JSONDecoder().decode(MediaArea.self, from: data) else {
            return XCTFail("Expected a venue")
        }
        XCTAssertEqual(coordinates, rounded)
        XCTAssertEqual(decoded, pin)
        XCTAssertEqual(decoded.venue?.title, "Café")
        XCTAssertEqual(decoded.address?.city, "Sydney")
    }

    func testUnknownTagAndIncompleteAreasAreRejected() throws {
        XCTAssertThrowsError(try decode(["type": 6])) { error in
            guard case MediaArea.DecodingError.generic = error else { return XCTFail("Unexpected error: \(error)") }
        }
        for field in geometry.keys {
            var partial = geometry
            partial.removeValue(forKey: field)
            XCTAssertThrowsError(try decode(["type": 3, "coordinates": partial, "value": "https://t.me"]), field)
        }
        XCTAssertThrowsError(try decode(["type": 4, "coordinates": geometry, "value": "🌤"]))
        XCTAssertThrowsError(try decode(["type": 5, "coordinates": geometry, "value": 123]))
        XCTAssertThrowsError(try decode(["type": 0, "coordinates": geometry, "value": ["latitude": 1]]))
    }
}
