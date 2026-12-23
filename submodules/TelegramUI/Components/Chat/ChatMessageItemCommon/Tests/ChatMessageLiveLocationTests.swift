import XCTest
import Postbox
import TelegramCore
import ChatMessageItemCommon

/// A live location's bubble shows "live" while its period runs, and the context menu offers to stop
/// sharing only for a live location this device is broadcasting: the one `LiveLocationManager`
/// stops for the chat.
final class ChatMessageLiveLocationTests: XCTestCase {
    private let user = makeUser(id: 2)
    private let now: Int32 = 100_000

    private func makeLiveMap(period: Int32?) -> TelegramMediaMap {
        return TelegramMediaMap(latitude: 55.75, longitude: 37.61, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: period, liveProximityNotificationRadius: nil)
    }

    private func makeOwnLiveLocation(sentAt timestamp: Int32, period: Int32?, localTags: LocalMessageTags = .OutgoingLiveLocation, extraFlags: MessageFlags = []) -> Message {
        return makeMessage(peer: self.user, author: makeUser(id: 1), timestamp: timestamp, isOutgoing: true, extraFlags: extraFlags, localTags: localTags, media: [self.makeLiveMap(period: period)])
    }

    func testRunningPeriodIsActive() {
        let message = self.makeOwnLiveLocation(sentAt: self.now - 60, period: 15 * 60)
        XCTAssertEqual(activeLiveLocationBroadcastingTimeout(message: message, timestamp: self.now), 15 * 60)
        XCTAssertTrue(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    func testIndefinitePeriodStaysActive() {
        let message = self.makeOwnLiveLocation(sentAt: self.now - 30 * 24 * 60 * 60, period: liveLocationIndefinitePeriod)
        XCTAssertEqual(activeLiveLocationBroadcastingTimeout(message: message, timestamp: self.now), liveLocationIndefinitePeriod)
        XCTAssertTrue(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    /// Stopping rewrites the period to end just before now, which is what makes the action go away.
    func testEndedPeriodIsNotActive() {
        let ended = self.makeOwnLiveLocation(sentAt: self.now - 60, period: 60)
        XCTAssertNil(activeLiveLocationBroadcastingTimeout(message: ended, timestamp: self.now))
        XCTAssertFalse(canStopOwnLiveLocation(message: ended, timestamp: self.now))

        let lastSecond = self.makeOwnLiveLocation(sentAt: self.now - 59, period: 60)
        XCTAssertTrue(canStopOwnLiveLocation(message: lastSecond, timestamp: self.now))
    }

    func testStaticLocationIsNotLive() {
        let message = self.makeOwnLiveLocation(sentAt: self.now - 60, period: nil)
        XCTAssertNil(activeLiveLocationBroadcastingTimeout(message: message, timestamp: self.now))
        XCTAssertFalse(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    func testScheduledWhenOnlineIsNotLive() {
        let message = self.makeOwnLiveLocation(sentAt: scheduleWhenOnlineTimestamp, period: liveLocationIndefinitePeriod)
        XCTAssertNil(activeLiveLocationBroadcastingTimeout(message: message, timestamp: self.now))
        XCTAssertFalse(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    func testSomeoneElsesLiveLocationCannotBeStopped() {
        let message = makeMessage(peer: self.user, author: self.user, timestamp: self.now - 60, isOutgoing: false, media: [self.makeLiveMap(period: 15 * 60)])
        XCTAssertEqual(activeLiveLocationBroadcastingTimeout(message: message, timestamp: self.now), 15 * 60)
        XCTAssertFalse(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    /// The account's live location sent from another device is not broadcast from here, so
    /// `LiveLocationManager.cancelLiveLocation` would not stop it.
    func testOwnLiveLocationFromAnotherDeviceCannotBeStoppedHere() {
        let message = self.makeOwnLiveLocation(sentAt: self.now - 60, period: 15 * 60, localTags: [])
        XCTAssertFalse(canStopOwnLiveLocation(message: message, timestamp: self.now))
    }

    func testUnsentOrFailedLiveLocationCannotBeStopped() {
        XCTAssertFalse(canStopOwnLiveLocation(message: self.makeOwnLiveLocation(sentAt: self.now - 60, period: 15 * 60, extraFlags: .Unsent), timestamp: self.now))
        XCTAssertFalse(canStopOwnLiveLocation(message: self.makeOwnLiveLocation(sentAt: self.now - 60, period: 15 * 60, extraFlags: .Failed), timestamp: self.now))
    }
}
