import XCTest
@testable import ChatCompanion

private final class RecordingPuppet: CompanionPuppet {
    var clips: [String] = []
    var effects: [String] = []
    var expressions: [String: Float] = [:]
    var pulses: [String] = []
    var look: (yaw: Float, pitch: Float, weight: Float) = (0, 0, 0)
    var idleMotion: Float = 0
    var playingUntil: Double = 0
    var now: Double = 0

    func companionPlayOnce(_ clip: String) -> Double {
        self.clips.append(clip)
        self.playingUntil = self.now + 3.0
        return 3.0
    }
    func companionPlayEffect(_ item: String, clip: String) { self.effects.append(item) }
    var companionIsPlayingOnce: Bool { return self.now < self.playingUntil }
    func companionSetExpression(_ morph: String, node: String, weight: Float, speed: Float) {
        self.expressions["\(node)|\(morph)"] = weight
    }
    func companionPulseExpression(_ morph: String, node: String, peak: Float, duration: Float) {
        self.pulses.append("\(node)|\(morph)")
    }
    func companionSetLook(yaw: Float, pitch: Float, weight: Float) { self.look = (yaw, pitch, weight) }
    func companionSetIdleMotion(_ amount: Float) { self.idleMotion = amount }
}

final class CompanionBehaviorTests: XCTestCase {
    private var puppet: RecordingPuppet!
    private var behavior: CompanionBehavior!

    override func setUp() {
        super.setUp()
        self.puppet = RecordingPuppet()
        // A fixed random source keeps blinks and glances at their earliest times.
        self.behavior = CompanionBehavior(puppet: self.puppet, random: { 0.0 })
    }

    private func run(_ seconds: Double, step: Double = 1.0 / 30.0) {
        var t = 0.0
        while t < seconds {
            self.puppet.now += step
            self.behavior.tick(step)
            t += step
        }
    }

    func testEmojiFeelings() {
        XCTAssertEqual(CompanionFeeling(emoji: "❤️"), .love)
        XCTAssertEqual(CompanionFeeling(emoji: "❤"), .love)
        XCTAssertEqual(CompanionFeeling(emoji: "😂"), .laugh)
        XCTAssertEqual(CompanionFeeling(emoji: "👍"), .cheer)
        XCTAssertEqual(CompanionFeeling(emoji: "😢"), .sad)
        XCTAssertEqual(CompanionFeeling(emoji: "😱"), .surprise)
        XCTAssertEqual(CompanionFeeling(emoji: "👎"), .angry)
        XCTAssertEqual(CompanionFeeling(emoji: "🐳"), .other)
    }

    func testIdleBlinksAndStartsBreathing() {
        XCTAssertEqual(self.puppet.idleMotion, 1.0)
        self.run(3.0)
        XCTAssertTrue(self.puppet.pulses.contains("mesh/eye.L|closed_t"))
        XCTAssertTrue(self.puppet.pulses.contains("mesh/eye.R|closed_t"))
    }

    func testAppearingWaves() {
        self.behavior.handle(.appeared)
        XCTAssertTrue(self.puppet.clips.isEmpty)
        self.run(0.6)
        XCTAssertEqual(self.puppet.clips, ["utyan_hey"])
    }

    func testLoveReactionKissesWithHeartsAndRespectsSpacing() {
        self.behavior.handle(.reaction("😍"))
        XCTAssertEqual(self.puppet.clips, ["utyan_kiss"])
        XCTAssertEqual(self.puppet.effects, ["utyan_hearts"])
        self.behavior.handle(.reaction("😂"))
        XCTAssertNil(self.puppet.expressions["mesh/beak|loool"], "a second reaction within the spacing is dropped")
        self.run(1.1)
        self.behavior.handle(.reaction("😂"))
        XCTAssertEqual(self.puppet.expressions["mesh/beak|loool"], 1.0)
        XCTAssertEqual(self.puppet.expressions["mesh/beak.mouth|loool"], 1.0)
    }

    func testFaceIsReleased() {
        self.behavior.handle(.reaction("😮"))
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|shoke"], 1.0)
        self.run(1.5)
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|shoke"], 0.0)
        XCTAssertEqual(self.puppet.expressions["mesh/beak|shoke"], 0.0)
    }

    func testLookPriorities() {
        self.behavior.handle(.userTyping(true))
        XCTAssertLessThan(self.puppet.look.pitch, 0, "typing looks down at the input")
        self.behavior.handle(.incomingMessage(isSticker: false))
        XCTAssertGreaterThan(self.puppet.look.pitch, 0, "a new message draws a brief look up")
        self.run(2.0)
        XCTAssertLessThan(self.puppet.look.pitch, 0, "then back to the input")
        self.behavior.setTouchLook(yaw: 0.5, pitch: 0.1)
        XCTAssertEqual(self.puppet.look.yaw, 0.5)
        self.behavior.clearTouchLook()
        self.behavior.handle(.userTyping(false))
        XCTAssertEqual(self.puppet.look.weight, 0)
    }

    func testTypingFollowsTheCaretAndThePeersStatus() {
        self.behavior.setUserTypingLook(yaw: -0.6, pitch: -0.4)
        self.behavior.setPeerTypingLook(yaw: -0.3, pitch: 0.3)
        XCTAssertEqual(self.puppet.look.weight, 0, "a target alone draws no look")
        self.behavior.handle(.peerTyping(true))
        XCTAssertEqual(self.puppet.look.yaw, -0.3, "the peer typing: toward the header")
        self.behavior.handle(.userTyping(true))
        XCTAssertEqual(self.puppet.look.yaw, -0.6, "the user typing wins: toward the caret")
        self.behavior.setUserTypingLook(yaw: -0.2, pitch: -0.4)
        XCTAssertEqual(self.puppet.look.yaw, -0.2, "and follows it as it moves")
        self.behavior.clearUserTypingLook()
        XCTAssertEqual(self.puppet.look.yaw, -0.25, "without a caret, the default look down")
        self.behavior.handle(.userTyping(false))
        XCTAssertEqual(self.puppet.look.pitch, 0.3)
    }

    func testYawnsBeforeSleeping() {
        self.run(CompanionBehavior.sleepDelay + 0.5)
        XCTAssertEqual(self.behavior.mood, .awake, "the yawn comes first")
        XCTAssertEqual(self.puppet.expressions["mesh/beak|shoke"], 1.0, "the beak opens wide")
        XCTAssertEqual(self.puppet.expressions["mesh/beak.mouth|shoke"], 1.0)
        XCTAssertGreaterThan(self.puppet.look.pitch, 0, "with the head lifted")
        self.run(CompanionBehavior.yawnDuration)
        XCTAssertEqual(self.behavior.mood, .asleep)
        XCTAssertEqual(self.puppet.expressions["mesh/beak|shoke"], 0.0, "and closes")
    }

    func testAnEventInterruptsTheYawn() {
        self.run(CompanionBehavior.sleepDelay + 0.5)
        self.behavior.handle(.incomingMessage(isSticker: false))
        XCTAssertEqual(self.puppet.expressions["mesh/beak|shoke"], 0.0)
        self.run(CompanionBehavior.yawnDuration + 1)
        XCTAssertEqual(self.behavior.mood, .awake, "the interrupted yawn does not end in sleep")
    }

    func testAShowcaseNeverSleeps() {
        let behavior = CompanionBehavior(puppet: self.puppet, random: { 0.0 }, allowsSleep: false, reactsToTouch: false)
        var t = 0.0
        while t < CompanionBehavior.sleepDelay + CompanionBehavior.yawnDuration + 1 {
            self.puppet.now += 1.0 / 30.0
            behavior.tick(1.0 / 30.0)
            t += 1.0 / 30.0
        }
        XCTAssertEqual(behavior.mood, .awake)
        XCTAssertNil(self.puppet.expressions["mesh/beak|shoke"], "no yawn either")
    }

    func testAShowcaseDoesNotReactToTouch() {
        let behavior = CompanionBehavior(puppet: self.puppet, random: { 0.0 }, allowsSleep: false, reactsToTouch: false)
        behavior.handle(.tap(.body))
        XCTAssertNil(self.puppet.expressions["mesh/beak|loool"])
        behavior.handle(.petting(true))
        XCTAssertNil(self.puppet.expressions["mesh/eye.L|closed_h"])
    }

    func testANewLookDoesNotWave() {
        self.behavior.handle(.lookChanged)
        self.run(0.6)
        XCTAssertEqual(self.puppet.clips, [], "the look screen spins the duck instead")
    }

    func testSmoothMotionOnlyWhileSomethingHappens() {
        self.run(5.0)
        XCTAssertFalse(self.behavior.wantsSmoothMotion, "at rest")
        self.behavior.handle(.appeared)
        self.run(0.6)
        XCTAssertTrue(self.behavior.wantsSmoothMotion, "while the wave plays")
        self.run(3.0 + CompanionBehavior.smoothMotionTail + 0.1)
        XCTAssertFalse(self.behavior.wantsSmoothMotion, "a moment after it ends")
        self.behavior.handle(.tap(.head))
        XCTAssertTrue(self.behavior.wantsSmoothMotion, "a touch reaction")
        self.run(CompanionBehavior.smoothMotionTail + 1.0)
        XCTAssertFalse(self.behavior.wantsSmoothMotion)
        self.behavior.setTouchLook(yaw: 0.3, pitch: 0)
        self.run(2.0)
        XCTAssertTrue(self.behavior.wantsSmoothMotion, "while a finger is on it")
        self.behavior.clearTouchLook()
        self.run(CompanionBehavior.smoothMotionTail + 0.1)
        XCTAssertFalse(self.behavior.wantsSmoothMotion)
        self.behavior.handle(.userTyping(true))
        self.run(1.0)
        XCTAssertFalse(self.behavior.wantsSmoothMotion, "following the caret is slow enough at the rest rate")
    }

    func testFallsAsleepAndWakes() {
        self.run(CompanionBehavior.sleepDelay + CompanionBehavior.yawnDuration + 1)
        XCTAssertEqual(self.behavior.mood, .asleep)
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|closed_t"], 1.0)
        XCTAssertLessThan(self.puppet.idleMotion, 1.0)
        let clips = self.puppet.clips
        self.behavior.handle(.incomingMessage(isSticker: false))
        XCTAssertEqual(self.behavior.mood, .awake)
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|closed_t"], 0.0)
        XCTAssertEqual(self.puppet.clips, clips, "waking is the reaction")
        self.run(0.6)
        XCTAssertGreaterThanOrEqual(self.puppet.pulses.filter { $0 == "mesh/eye.L|closed_t" }.count, 2)
    }

    func testABumpOfTheChatWakesIt() {
        self.run(CompanionBehavior.sleepDelay + CompanionBehavior.yawnDuration + 1)
        XCTAssertEqual(self.behavior.mood, .asleep)
        let clips = self.puppet.clips
        self.behavior.handle(.bumped)
        XCTAssertEqual(self.behavior.mood, .awake)
        XCTAssertEqual(self.puppet.clips, clips, "the view springs it; nothing is played")
    }

    func testTypingKeepsItAwake() {
        self.behavior.handle(.peerTyping(true))
        self.run(CompanionBehavior.sleepDelay + 5)
        XCTAssertEqual(self.behavior.mood, .awake)
    }

    func testRepeatedTapsAnnoy() {
        self.behavior.handle(.tap(.head))
        self.run(0.3)
        self.behavior.handle(.tap(.head))
        self.run(0.3)
        self.behavior.handle(.tap(.head))
        XCTAssertEqual(self.puppet.expressions["mesh/beak|oops"], 1.0)
    }

    func testNothingInterruptsTheAngryReaction() {
        for _ in 0 ..< 3 {
            self.behavior.handle(.tap(.head))
            self.run(0.3)
        }
        XCTAssertEqual(self.puppet.expressions["mesh/beak|oops"], 1.0, "angry")
        self.behavior.handle(.tap(.body))
        self.behavior.handle(.reaction("❤️"))
        self.behavior.handle(.incomingMessage(isSticker: true))
        self.behavior.handle(.petting(true))
        self.run(0.2)
        XCTAssertNil(self.puppet.expressions["mesh/beak|loool"], "no laugh while angry")
        XCTAssertNil(self.puppet.expressions["mesh/beak|shoke"], "no surprise while angry")
        XCTAssertTrue(self.puppet.clips.isEmpty, "no kiss while angry")
        XCTAssertEqual(self.puppet.expressions["mesh/beak|oops"], 1.0, "still angry")
        self.behavior.handle(.petting(false))
        self.run(CompanionBehavior.angryDuration + 0.5)
        self.behavior.handle(.tap(.body))
        XCTAssertEqual(self.puppet.expressions["mesh/beak|loool"], 1.0, "reacts again afterwards")
    }

    func testPettingHoldsAHappyFace() {
        self.behavior.handle(.petting(true))
        self.run(5.0)
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|closed_h"], 1.0)
        self.behavior.handle(.petting(false))
        XCTAssertEqual(self.puppet.expressions["mesh/eye.L|closed_h"], 0.0)
    }
}
