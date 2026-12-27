import XCTest
import Postbox
@testable import TelegramCore

final class RightsTests: XCTestCase {
    func testPermissionMasksAndCount() throws {
        try replay("admin-rights") { input in
            let flags = try adminFlags(input)
            let rights = TelegramChatAdminRights(rights: flags)
            let encoder = PostboxEncoder()
            rights.encode(encoder)
            let bytes = encoder.makeData()
            XCTAssertEqual(PostboxDecoder(buffer: MemoryBuffer(data: bytes)).decodeOptionalInt32ForKey("f"), flags.rawValue)
            XCTAssertEqual(TelegramChatAdminRights(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes))), rights)
            let json = try JSONEncoder().encode(rights)
            XCTAssertEqual(String(decoding: json, as: UTF8.self), "{\"f\":\(flags.rawValue)}")
            XCTAssertEqual(try JSONDecoder().decode(TelegramChatAdminRights.self, from: json), rights)
            return [flags.rawValue, flags.count] as [Any]
        }
    }

    func testLegacyDefaultsAndBanExpiry() throws {
        let empty = PostboxEncoder().makeData()
        XCTAssertEqual(TelegramChatAdminRights(decoder: PostboxDecoder(buffer: MemoryBuffer(data: empty))).rights.rawValue, 0)
        XCTAssertThrowsError(try JSONDecoder().decode(TelegramChatAdminRights.self, from: Data("{}".utf8)))
        let flags: TelegramChatBannedRightsFlags = [.banSendText, .banSendPhotos, .banPinMessages]
        let ban = TelegramChatBannedRights(flags: flags, untilDate: Int32.max)
        let encoder = PostboxEncoder()
        ban.encode(encoder)
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        XCTAssertEqual(decoder.decodeOptionalInt32ForKey("f"), 34209792)
        XCTAssertEqual(decoder.decodeOptionalInt32ForKey("d"), Int32.max)
        XCTAssertEqual(TelegramChatBannedRights(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))), ban)
        XCTAssertNotEqual(ban, TelegramChatBannedRights(flags: flags, untilDate: 0))
        XCTAssertNotEqual(ban, TelegramChatBannedRights(flags: [], untilDate: Int32.max))
    }
}

func adminFlags(_ input: [String: Any]) throws -> TelegramChatAdminRightsFlags {
    let presets: [String: TelegramChatAdminRightsFlags] = [
        "channel": .allChannel, "community": .allCommunity, "all": .all,
        "broadcast": .internal_broadcastSpecific, "group": .internal_groupSpecific
    ]
    let flags: TelegramChatAdminRightsFlags
    if let preset = input["preset"] as? String {
        flags = try XCTUnwrap(presets[preset])
    } else {
        flags = TelegramChatAdminRightsFlags(rawValue: try XCTUnwrap(input["raw"] as? Int32))
    }
    return flags
}
