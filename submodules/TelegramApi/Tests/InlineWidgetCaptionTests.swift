import Foundation
import XCTest
@testable import TelegramApi

final class InlineWidgetCaptionTests: XCTestCase {
    func testInputWidgetCaptionAndFlagsRoundTrip() throws {
        for inverted in [false, true] {
            for optionalFields in [false, true] {
                let flags: Int32 = (inverted ? 1 << 6 : 0) | (optionalFields ? (1 << 2) | (1 << 3) | (1 << 5) : 0)
                let entities: [Api.MessageEntity]? = optionalFields ? [.messageEntityBold(.init(offset: 0, length: 3))] : nil
                let value = Api.InputBotInlineMessage.inputBotInlineMessageWidget(.init(flags: flags, width: 300, height: 120, html: "<p>demo</p>", publicData: optionalFields ? "{\"name\":\"世界\"}" : nil, chatData: optionalFields ? "{\"count\":1}" : nil, replyMarkup: nil, message: "Top caption", entities: entities))
                let output = Buffer()
                Api.serializeObject(value, buffer: output, boxed: true)
                XCTAssertEqual(Array(output.makeData().prefix(4)), [0xf0, 0xa3, 0x97, 0xf5])
                let parsed = try XCTUnwrap(Api.parse(output) as? Api.InputBotInlineMessage)
                guard case let .inputBotInlineMessageWidget(data) = parsed else { return XCTFail("Wrong constructor") }
                XCTAssertEqual(data.flags, flags)
                XCTAssertEqual(data.message, "Top caption")
                XCTAssertEqual(data.publicData, optionalFields ? "{\"name\":\"世界\"}" : nil)
                XCTAssertEqual(data.chatData, optionalFields ? "{\"count\":1}" : nil)
                XCTAssertEqual(data.entities?.count, optionalFields ? 1 : nil)
                let encodedAgain = Buffer()
                Api.serializeObject(parsed, buffer: encodedAgain, boxed: true)
                XCTAssertEqual(encodedAgain.makeData(), output.makeData())
            }
        }
    }

    func testInputWidgetIdCaptionAndFlagsRoundTrip() throws {
        for inverted in [false, true] {
            for optionalFields in [false, true] {
                let flags: Int32 = (inverted ? 1 << 3 : 0) | (optionalFields ? (1 << 0) | (1 << 2) : 0)
                let entities: [Api.MessageEntity]? = optionalFields ? [.messageEntityBold(.init(offset: 0, length: 3))] : nil
                let value = Api.InputBotInlineMessage.inputBotInlineMessageWidgetId(.init(flags: flags, widgetId: 42, chatData: optionalFields ? "{\"count\":1}" : nil, replyMarkup: nil, message: "ID caption", entities: entities))
                let output = Buffer()
                Api.serializeObject(value, buffer: output, boxed: true)
                XCTAssertEqual(Array(output.makeData().prefix(4)), [0x2b, 0x79, 0x8b, 0xfe])
                let parsed = try XCTUnwrap(Api.parse(output) as? Api.InputBotInlineMessage)
                guard case let .inputBotInlineMessageWidgetId(data) = parsed else { return XCTFail("Wrong constructor") }
                XCTAssertEqual(data.flags, flags)
                XCTAssertEqual(data.widgetId, 42)
                XCTAssertEqual(data.message, "ID caption")
                XCTAssertEqual(data.chatData, optionalFields ? "{\"count\":1}" : nil)
                XCTAssertEqual(data.entities?.count, optionalFields ? 1 : nil)
                let encodedAgain = Buffer()
                Api.serializeObject(parsed, buffer: encodedAgain, boxed: true)
                XCTAssertEqual(encodedAgain.makeData(), output.makeData())
            }
        }
    }

    func testReceivedWidgetCaptionHashAndFlagsRoundTrip() throws {
        for inverted in [false, true] {
            for optionalFields in [false, true] {
                let flags: Int32 = (inverted ? 1 << 5 : 0) | (optionalFields ? (1 << 0) | (1 << 1) | (1 << 3) | (1 << 4) : 0)
                let entities: [Api.MessageEntity]? = optionalFields ? [.messageEntityBold(.init(offset: 0, length: 3))] : nil
                let value = Api.BotInlineMessage.botInlineMessageWidget(.init(flags: flags, width: 300, height: 120, payload: Buffer(data: Data([1, 2, 3])), publicData: optionalFields ? "{\"name\":\"世界\"}" : nil, publicDataHash: optionalFields ? 123456789 : nil, chatData: optionalFields ? "{\"count\":1}" : nil, replyMarkup: nil, widgetId: optionalFields ? 42 : nil, message: "Received caption", entities: entities))
                let output = Buffer()
                Api.serializeObject(value, buffer: output, boxed: true)
                XCTAssertEqual(Array(output.makeData().prefix(4)), [0x34, 0x78, 0xa1, 0xba])
                let parsed = try XCTUnwrap(Api.parse(output) as? Api.BotInlineMessage)
                guard case let .botInlineMessageWidget(data) = parsed else { return XCTFail("Wrong constructor") }
                XCTAssertEqual(data.flags, flags)
                XCTAssertEqual(data.message, "Received caption")
                XCTAssertEqual(data.publicData, optionalFields ? "{\"name\":\"世界\"}" : nil)
                XCTAssertEqual(data.publicDataHash, optionalFields ? 123456789 : nil)
                XCTAssertEqual(data.chatData, optionalFields ? "{\"count\":1}" : nil)
                XCTAssertEqual(data.widgetId, optionalFields ? 42 : nil)
                XCTAssertEqual(data.entities?.count, optionalFields ? 1 : nil)
                XCTAssertEqual(data.payload.makeData(), Data([1, 2, 3]))
                let encodedAgain = Buffer()
                Api.serializeObject(parsed, buffer: encodedAgain, boxed: true)
                XCTAssertEqual(encodedAgain.makeData(), output.makeData())
            }
        }
    }
}
