import XCTest
import ManagedDiceAnimationNode

/// `ChatDiceRollPolicy`: when a dice message rolls to its value, after Telegram Android.
final class ChatDiceRollPolicyTests: XCTestCase {
    private func shouldRoll(_ trigger: ChatDiceRollTrigger, value: Int32? = 4, isIncoming: Bool = true, isForwarded: Bool = false, isUnseen: Bool = false, isAnimating: Bool = false, animationsStopped: Bool = false, replaysOnAppearance: Bool = false, replaysOnTap: Bool = false) -> Bool {
        return ChatDiceRollPolicy.shouldRoll(trigger, value: value, isIncoming: isIncoming, isForwarded: isForwarded, isUnseen: isUnseen, isAnimating: isAnimating, animationsStopped: animationsStopped, replaysOnAppearance: replaysOnAppearance, replaysOnTap: replaysOnTap)
    }
    
    func testAReceivedDiceRollsWhenItArrives() {
        XCTAssertTrue(self.shouldRoll(.arrival))
    }
    
    func testADiceSentFromAnotherDeviceRollsWhenItArrives() {
        XCTAssertTrue(self.shouldRoll(.arrival, isIncoming: false))
    }
    
    func testAForwardedDiceRollsOnArrivalOnlyWhenReceived() {
        XCTAssertTrue(self.shouldRoll(.arrival, isIncoming: true, isForwarded: true))
        XCTAssertFalse(self.shouldRoll(.arrival, isIncoming: false, isForwarded: true))
    }
    
    func testADiceSentFromHereIsNotRolledOnArrival() {
        // It has no value yet, and rolls from `.rolling` to the server's on its own.
        XCTAssertFalse(self.shouldRoll(.arrival, value: nil, isIncoming: false))
    }
    
    func testUnseenIsAReceivedDiceInTheUnreadRangeNotYetRolled() {
        XCTAssertTrue(ChatDiceRollPolicy.isUnseen(isIncoming: true, messageId: 10, unreadRange: 5 ..< 20, alreadyRolled: false))
        XCTAssertFalse(ChatDiceRollPolicy.isUnseen(isIncoming: true, messageId: 10, unreadRange: 5 ..< 20, alreadyRolled: true), "rolled already")
        XCTAssertFalse(ChatDiceRollPolicy.isUnseen(isIncoming: true, messageId: 4, unreadRange: 5 ..< 20, alreadyRolled: false), "read before the chat opened")
        XCTAssertFalse(ChatDiceRollPolicy.isUnseen(isIncoming: true, messageId: 10, unreadRange: nil, alreadyRolled: false), "no unread range (a thread)")
        XCTAssertFalse(ChatDiceRollPolicy.isUnseen(isIncoming: false, messageId: 10, unreadRange: 5 ..< 20, alreadyRolled: false), "sent")
    }
    
    func testAnUnreadReceivedDiceRollsWhenFirstSeen() {
        // Android's `wasUnread`: one that came in while the chat was closed rolls when the chat shows it.
        XCTAssertTrue(self.shouldRoll(.firstSight, isUnseen: true))
    }
    
    func testASeenOrSentDiceDoesNotRollOnSight() {
        XCTAssertFalse(self.shouldRoll(.firstSight, isUnseen: false), "already rolled, or read before this visit")
        XCTAssertFalse(self.shouldRoll(.firstSight, isIncoming: false, isUnseen: true))
    }
    
    func testADiceDoesNotReplayWhenItComesBackOnScreen() {
        // Scrolled back to, or in a chat opened again: Android shows its value.
        XCTAssertFalse(self.shouldRoll(.appearance, isIncoming: true))
        XCTAssertFalse(self.shouldRoll(.appearance, isIncoming: false))
    }
    
    func testATapDoesNotReplay() {
        // Android shows the dice tooltip only.
        XCTAssertFalse(self.shouldRoll(.tap, isIncoming: true))
        XCTAssertFalse(self.shouldRoll(.tap, isIncoming: false))
    }
    
    func testNothingStartsADiceWithoutItsValue() {
        // A sent dice before the server's value: nil, or 0 while it is being rolled.
        for trigger in [ChatDiceRollTrigger.arrival, .firstSight, .appearance, .tap] {
            XCTAssertFalse(self.shouldRoll(trigger, value: nil, isUnseen: true, replaysOnAppearance: true, replaysOnTap: true), "\(trigger)")
            XCTAssertFalse(self.shouldRoll(trigger, value: 0, isUnseen: true, replaysOnAppearance: true, replaysOnTap: true), "\(trigger)")
        }
    }
    
    func testNothingStartsARollOverOneStillRunning() {
        for trigger in [ChatDiceRollTrigger.arrival, .firstSight, .appearance, .tap] {
            XCTAssertFalse(self.shouldRoll(trigger, isUnseen: true, isAnimating: true, replaysOnAppearance: true, replaysOnTap: true), "\(trigger)")
        }
    }
    
    func testStoppedStickerAnimationsHoldBackOnlyTheAutomaticRolls() {
        XCTAssertFalse(self.shouldRoll(.arrival, animationsStopped: true))
        XCTAssertFalse(self.shouldRoll(.firstSight, isUnseen: true, animationsStopped: true))
        XCTAssertFalse(self.shouldRoll(.appearance, animationsStopped: true, replaysOnAppearance: true))
        XCTAssertTrue(self.shouldRoll(.tap, animationsStopped: true, replaysOnTap: true))
    }
    
    func testTheProductChoicesSwitchTheReplaysOn() {
        XCTAssertTrue(self.shouldRoll(.appearance, replaysOnAppearance: true))
        XCTAssertTrue(self.shouldRoll(.tap, replaysOnTap: true))
        XCTAssertTrue(self.shouldRoll(.arrival, replaysOnAppearance: false), "the arrival roll does not depend on them")
    }
    
    func testTheShippedChoicesFollowTheReference() {
        XCTAssertFalse(ChatDiceRollPolicy.replaysOnAppearance)
        XCTAssertFalse(ChatDiceRollPolicy.replaysOnTap)
    }
}
