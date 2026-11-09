import XCTest
import ManagedDiceAnimationNode

/// `ChatDiceRollPolicy`: when a dice message rolls to its value, like the chat's animated stickers and emoji replay.
final class ChatDiceRollPolicyTests: XCTestCase {
    private func shouldRoll(_ trigger: ChatDiceRollTrigger, value: Int32? = 4, isIncoming: Bool = true, isAnimating: Bool = false, animationsStopped: Bool = false, rollsOnAppearance: Bool = true, rollsOnTap: Bool = true) -> Bool {
        return ChatDiceRollPolicy.shouldRoll(trigger, value: value, isIncoming: isIncoming, isAnimating: isAnimating, animationsStopped: animationsStopped, rollsOnAppearance: rollsOnAppearance, rollsOnTap: rollsOnTap)
    }
    
    func testAReceivedDiceRollsWhenItArrives() {
        XCTAssertTrue(self.shouldRoll(.arrival))
    }
    
    func testASentDiceIsNotRolledOnArrival() {
        // It rolls from `.rolling` to the server's value on its own.
        XCTAssertFalse(self.shouldRoll(.arrival, isIncoming: false))
    }
    
    func testADiceRollsEachTimeItComesOnScreenWhicheverWayItWent() {
        XCTAssertTrue(self.shouldRoll(.appearance, isIncoming: true))
        XCTAssertTrue(self.shouldRoll(.appearance, isIncoming: false))
    }
    
    func testATapReplaysEitherWay() {
        XCTAssertTrue(self.shouldRoll(.tap, isIncoming: true))
        XCTAssertTrue(self.shouldRoll(.tap, isIncoming: false))
    }
    
    func testNothingStartsADiceWithoutItsValue() {
        // A sent dice before the server's value: nil, or 0 while it is being rolled.
        for trigger in [ChatDiceRollTrigger.arrival, .appearance, .tap] {
            XCTAssertFalse(self.shouldRoll(trigger, value: nil), "\(trigger)")
            XCTAssertFalse(self.shouldRoll(trigger, value: 0), "\(trigger)")
        }
    }
    
    func testNothingStartsARollOverOneStillRunning() {
        for trigger in [ChatDiceRollTrigger.arrival, .appearance, .tap] {
            XCTAssertFalse(self.shouldRoll(trigger, isAnimating: true), "\(trigger)")
        }
    }
    
    func testStoppedStickerAnimationsHoldBackOnlyTheAutomaticRolls() {
        XCTAssertFalse(self.shouldRoll(.arrival, animationsStopped: true))
        XCTAssertFalse(self.shouldRoll(.appearance, animationsStopped: true))
        XCTAssertTrue(self.shouldRoll(.tap, animationsStopped: true))
    }
    
    func testTheProductChoicesSwitchTheirTriggersOff() {
        XCTAssertFalse(self.shouldRoll(.appearance, rollsOnAppearance: false))
        XCTAssertTrue(self.shouldRoll(.arrival, rollsOnAppearance: false), "the arrival roll does not depend on the appearance one")
        XCTAssertFalse(self.shouldRoll(.tap, rollsOnTap: false))
    }
    
    func testTheShippedChoices() {
        XCTAssertTrue(ChatDiceRollPolicy.rollsOnAppearance)
        XCTAssertTrue(ChatDiceRollPolicy.rollsOnTap)
    }
}
