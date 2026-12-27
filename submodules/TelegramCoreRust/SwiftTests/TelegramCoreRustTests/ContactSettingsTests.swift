import XCTest
import Postbox
@testable import TelegramCore

final class ContactSettingsTests: XCTestCase {
    func testWireSettingsAndStoredContactMetadata() throws {
        try replay("contact-settings") { input in
            if input["membership"] == nil {
                let settings = contactSettings(input)
                let encoder = PostboxEncoder()
                settings.encode(encoder)
                let bytes = encoder.makeData()
                let decoded = PeerStatusSettings(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes)))
                XCTAssertEqual(decoded, settings)
                XCTAssertEqual(PostboxDecoder(buffer: MemoryBuffer(data: bytes)).decodeOptionalInt32ForKey("flags"), settings.flags.rawValue)
                for id in [settings.botInviterId, settings.botOwnerId, settings.managingBot?.id].compactMap({ $0 }) {
                    XCTAssertEqual(id.namespace, Namespaces.Peer.CloudUser)
                }
            }
            return observeContactSettings(input)
        }
    }

    func testMissingSettingsAreDistinctFromANonChannelRequest() {
        let empty = PeerStatusSettings(decoder: PostboxDecoder(buffer: MemoryBuffer()))
        XCTAssertEqual(empty, PeerStatusSettings())
        XCTAssertNil(empty.requestChatIsChannel)
        XCTAssertNotEqual(empty, PeerStatusSettings(flags: [], requestChatIsChannel: false))
        XCTAssertFalse(empty.contains(.canReport))
        XCTAssertTrue(PeerStatusSettings(flags: [.canReport, .canBlock]).contains(.suspiciousPeer))
    }
}

private func contactSettings(_ input: [String: Any]) -> PeerStatusSettings {
    func long(_ key: String) -> Int64? { (input[key] as? String).map { Int64($0)! } }
    return PeerStatusSettings(apiSettings: .peerSettings(.init(
        flags: input["flags"] as! Int32, geoDistance: input["geo"] as? Int32,
        requestChatTitle: input["title"] as? String, requestChatDate: input["date"] as? Int32,
        businessBotId: long("bot"), businessBotManageUrl: input["url"] as? String,
        chargePaidMessageStars: long("stars"), registrationMonth: input["month"] as? String,
        phoneCountry: input["country"] as? String, nameChangeDate: input["nameDate"] as? Int32,
        photoChangeDate: input["photoDate"] as? Int32, botInviterId: long("inviter"), botOwnerId: long("owner")
    )))
}

func observeContactSettings(_ input: [String: Any]) -> Any {
    if let masks = input["membership"] as? [Int32] {
        var defaults = PeerStatusSettings()
        let initial = defaults == PeerStatusSettings(flags: [])
        let before = defaults.contains(.canReport)
        defaults.flags = .init(rawValue: input["flags"] as! Int32)
        let matches = masks.map { defaults.contains(.init(rawValue: $0)) }
        return ["empty": initial, "reportedBefore": before, "matches": matches] as [String: Any]
    }
    let settings = contactSettings(input)
    func peer(_ id: PeerId) -> String {
        return String(id.id._internalGetInt64Value())
    }
    var result: [String: Any] = ["flags": settings.flags.rawValue, "channel": settings.requestChatIsChannel as Any]
    result["title"] = settings.requestChatTitle
    result["date"] = settings.requestChatDate
    result["month"] = settings.registrationDate
    result["country"] = settings.phoneCountry
    result["nameDate"] = settings.nameChangeDate
    result["photoDate"] = settings.photoChangeDate
    result["inviter"] = settings.botInviterId.map(peer)
    result["owner"] = settings.botOwnerId.map(peer)
    if let bot = settings.managingBot {
        result["bot"] = peer(bot.id)
        result["url"] = bot.manageUrl
        result["paused"] = bot.isPaused
        result["canReply"] = bot.canReply
    }
    if let amount = settings.paidMessageStars {
        result["stars"] = String(amount.value)
        result["nanos"] = amount.nanos
    }
    return result
}
