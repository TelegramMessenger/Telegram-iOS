import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

// The widget's Api cases, parked with the API (`TELEGRAM_BOT_PROFILE_WIDGET_API`).
#if TELEGRAM_BOT_PROFILE_WIDGET_API
final class BotProfileWidgetTests: XCTestCase {
    private func apiWidget(flags: Int32 = 3, publicData: String? = "pub", chatData: String? = "chat") -> Api.BotProfileWidget {
        var presence: Int32 = flags
        if publicData != nil {
            presence |= 1 << 2
        }
        if chatData != nil {
            presence |= 1 << 3
        }
        return .botProfileWidget(.init(flags: presence, payload: Buffer(data: Data([1, 2, 3])), publicData: publicData, publicDataHash: publicData == nil ? nil : 77, chatData: chatData))
    }

    func testApiMapping() {
        let widget = BotProfileWidget(apiWidget: self.apiWidget())
        XCTAssertTrue(widget.canQuery)
        XCTAssertTrue(widget.backgroundQuery)
        XCTAssertEqual(widget.payload, Data([1, 2, 3]))
        XCTAssertEqual(widget.publicData, Data("pub".utf8))
        XCTAssertEqual(widget.publicDataHash, 77)
        XCTAssertEqual(widget.chatData, Data("chat".utf8))
    }

    func testApiMappingWithoutOptionalStates() {
        let widget = BotProfileWidget(apiWidget: self.apiWidget(flags: 0, publicData: nil, chatData: nil))
        XCTAssertFalse(widget.canQuery)
        XCTAssertFalse(widget.backgroundQuery)
        XCTAssertNil(widget.publicData)
        XCTAssertNil(widget.publicDataHash)
        XCTAssertNil(widget.chatData)
    }

    func testCachedUserDataRoundTrips() {
        let widget = BotProfileWidget(apiWidget: self.apiWidget())
        let cached = CachedUserData().withUpdatedBotProfileWidget(widget)
        let encoder = PostboxEncoder()
        cached.encode(encoder)
        let decoded = CachedUserData(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded.botProfileWidget, widget)
        XCTAssertTrue(decoded.isEqual(to: cached))
    }

    func testOtherUpdatesKeepTheWidget() {
        let widget = BotProfileWidget(apiWidget: self.apiWidget())
        let cached = CachedUserData().withUpdatedBotProfileWidget(widget).withUpdatedAbout("about").withUpdatedShareTheme(.default)
        XCTAssertEqual(cached.botProfileWidget, widget)
        XCTAssertNil(cached.withUpdatedBotProfileWidget(nil).botProfileWidget)
    }

    func testStateUpdates() {
        let widget = BotProfileWidget(apiWidget: self.apiWidget())
        XCTAssertEqual(widget.withUpdatedChatData(nil).chatData, nil)
        let updated = widget.withUpdatedPublicData(Data("next".utf8), hash: 5)
        XCTAssertEqual(updated.publicData, Data("next".utf8))
        XCTAssertEqual(updated.publicDataHash, 5)
        XCTAssertEqual(updated.chatData, widget.chatData)
    }

    func testUpdateCarriesTheWidget() {
        let widget = self.apiWidget()
        let update = Api.Update.updateBotProfileWidget(.init(flags: 1, botId: 9, widget: widget))
        guard case let .updateBotProfileWidget(data) = update else {
            return XCTFail("Unexpected update")
        }
        XCTAssertEqual(data.botId, 9)
        XCTAssertNotNil(data.widget)
    }

    func testRequestsSerialize() {
        let bot: Api.InputUser = .inputUserSelf
        let (_, payload, _) = Api.functions.bots.getProfileWidgetPublicData(bot: bot, hash: 3)
        XCTAssertEqual(payload.makeData().prefix(4), Data([0x73, 0xd7, 0xa0, 0x72]))
        let (_, queryPayload, _) = Api.functions.bots.getProfileWidgetQueryAnswer(bot: bot, queryType: .widgetQueryTypeData(.init(flags: 0)), data: Buffer(data: Data([1])))
        XCTAssertEqual(queryPayload.makeData().prefix(4), Data([0x74, 0x80, 0x74, 0x85]))
    }

    func testPollDelayIsClampedToTheServersBounds() {
        XCTAssertEqual(botProfileWidgetPollDelay(period: 1), 5)
        XCTAssertEqual(botProfileWidgetPollDelay(period: 30), 30)
        XCTAssertEqual(botProfileWidgetPollDelay(period: 100000), 3600)
        XCTAssertEqual(botProfileWidgetPollDelay(period: -4), 5)
    }
}
#endif
