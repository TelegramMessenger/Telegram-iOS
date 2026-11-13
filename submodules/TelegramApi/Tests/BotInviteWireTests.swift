import Foundation
import XCTest
@testable import TelegramApi

final class BotInviteWireTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    func testRequestAndAggregateReply() {
        let bot: Api.InputUser = .inputUser(.init(userId: 5, accessHash: 7))
        let user: Api.InputUser = .inputUser(.init(userId: 11, accessHash: 13))
        let (_, payload, response) = Api.functions.messages.inviteUsersToBot(bot: bot, users: [user])
        XCTAssertEqual(payload.makeData(), bytes(
            "fb ef b7 1d c6 58 11 f2 05 00 00 00 00 00 00 00 07 00 00 00 00 00 00 00 15 c4 b5 1c 01 00 00 00 c6 58 11 f2 0b 00 00 00 00 00 00 00 0d 00 00 00 00 00 00 00"
        ))
        XCTAssertEqual(response.parse(Buffer(data: bytes("b5 75 72 99"))), .boolTrue)
        XCTAssertEqual(response.parse(Buffer(data: bytes("37 97 79 bc"))), .boolFalse)
    }

    func testServiceActionCarriesOriginalInviter() throws {
        let raw = bytes("7b b1 09 e5 18 17 16 15 14 13 12 11")
        let action = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.MessageAction)
        guard case let .messageActionBotInvite(data) = action else { return XCTFail("Unexpected action") }
        XCTAssertEqual(data.inviterId, 0x1112131415161718)
        let encoded = Buffer()
        action.serialize(encoded, true)
        XCTAssertEqual(encoded.makeData(), raw)
        XCTAssertNil(Api.parse(Buffer(data: Data(raw.dropLast()))))
    }

    func testPeerSettingsFlagsAndLegacyWire() throws {
        let fields: [(String, Int64?, Int64?)] = [
            ("00 00 00 00", nil, nil),
            ("01 00 08 00 0b 00 00 00 00 00 00 00", 11, nil),
            ("00 00 10 00 16 00 00 00 00 00 00 00", nil, 22),
            ("05 00 18 00 0b 00 00 00 00 00 00 00 16 00 00 00 00 00 00 00", 11, 22)
        ]
        for (payload, inviter, owner) in fields {
            let raw = bytes("4b c8 41 24 " + payload)
            let settings = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.PeerSettings)
            guard case let .peerSettings(data) = settings else { return XCTFail("Unexpected settings") }
            XCTAssertEqual(data.botInviterId, inviter)
            XCTAssertEqual(data.botOwnerId, owner)
            let encoded = Buffer()
            settings.serialize(encoded, true)
            XCTAssertEqual(encoded.makeData(), raw)
        }
        let legacy = try XCTUnwrap(Api.parse(Buffer(data: bytes("f7 41 77 f4 05 00 00 00"))) as? Api.PeerSettings)
        guard case let .peerSettingsLegacy(data) = legacy else { return XCTFail("Unexpected legacy settings") }
        XCTAssertEqual(data.flags, 5)
    }
}
