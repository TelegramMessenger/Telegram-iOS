import Foundation
import XCTest
@testable import BroadcastPlayback

// The listener-to-speaker handoff rule, as GroupInstanceCustomImpl.cpp has it (2266-2290, 2464-2520, 2837-2953).
final class BroadcastHandoffCoordinatorTests: XCTestCase {
    private final class Recorder {
        var states: [BroadcastHandoffCoordinator.NetworkState] = []
        var playing: [Bool] = []
    }

    private func makeCoordinator(_ env: ScriptedEnvironment) -> (BroadcastHandoffCoordinator, Recorder) {
        let coordinator = BroadcastHandoffCoordinator(schedule: { delay, action in
            return env.schedule(after: delay, action)
        })
        let recorder = Recorder()
        coordinator.networkStateUpdated = { state in
            recorder.states.append(state)
        }
        coordinator.broadcastPlayingUpdated = { isPlaying in
            recorder.playing.append(isPlaying)
        }
        return (coordinator, recorder)
    }

    private func state(_ isConnected: Bool, transitioning: Bool, _ mode: BroadcastHandoffCoordinator.Mode) -> BroadcastHandoffCoordinator.NetworkState {
        return BroadcastHandoffCoordinator.NetworkState(isConnected: isConnected, isTransitioningFromBroadcastToRtc: transitioning, mode: mode)
    }

    // A listener in broadcast mode at 0.2 s (the coordinator created at 0).
    private func listening(_ env: ScriptedEnvironment) -> (BroadcastHandoffCoordinator, Recorder) {
        let (coordinator, recorder) = self.makeCoordinator(env)
        env.advance(by: 0.2)
        coordinator.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        env.advance(by: 0.3)
        return (coordinator, recorder)
    }

    func testAListenerConnectsAtTheNextStatusTick() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.makeCoordinator(env)
        env.advance(by: 0.2)
        coordinator.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true])
        XCTAssertEqual(coordinator.networkState, self.state(false, transitioning: false, .broadcast))
        env.advance(by: 0.29)
        XCTAssertFalse(coordinator.networkState.isConnected)
        env.advance(by: 0.01)
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: false, .broadcast))
        XCTAssertEqual(recorder.states.last, self.state(true, transitioning: false, .broadcast))
    }

    func testPromotionKeepsBroadcastUntilRtcConnects() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.listening(env)
        XCTAssertTrue(coordinator.networkState.isConnected)

        // requestCall(movingFromBroadcastToRtc: true): none with keep, the rejoin, then rtc.
        coordinator.setMode(.none, keepBroadcastIfWasEnabled: true)
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: true, .none))
        XCTAssertTrue(coordinator.isBroadcastPlaying)
        env.advance(by: 1.0)
        coordinator.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: true, .rtc))
        XCTAssertTrue(coordinator.isBroadcastPlaying)
        env.advance(by: 1.0)
        XCTAssertTrue(coordinator.isBroadcastPlaying)

        coordinator.setRtcConnected(true)
        XCTAssertFalse(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true, false])
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: false, .rtc))
    }

    func testLeavingBroadcastWithoutKeepStopsAtOnce() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.listening(env)
        coordinator.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertFalse(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true, false])
        XCTAssertEqual(coordinator.networkState, self.state(false, transitioning: false, .rtc))
        coordinator.setRtcConnected(true)
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: false, .rtc))
    }

    func testRtcConnectedWhileStillInNoneEndsBroadcast() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.listening(env)
        coordinator.setMode(.none, keepBroadcastIfWasEnabled: true)
        coordinator.setRtcConnected(true)
        XCTAssertFalse(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true, false])
        XCTAssertEqual(coordinator.networkState, self.state(false, transitioning: false, .none))
    }

    func testReenteringBroadcastWhileKeptContinuesPlaying() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.listening(env)
        coordinator.setMode(.none, keepBroadcastIfWasEnabled: true)
        coordinator.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true])
        // Entering broadcast clears "broadcast connected" until the next tick.
        XCTAssertEqual(coordinator.networkState, self.state(false, transitioning: false, .broadcast))
        env.advance(by: 0.5)
        XCTAssertEqual(coordinator.networkState, self.state(true, transitioning: false, .broadcast))
        // Still marked kept: an RTC change ends it, as in the engine.
        coordinator.setRtcConnected(true)
        XCTAssertFalse(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true, false])
    }

    func testUnchangedValuesDoNotNotify() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.listening(env)
        let states = recorder.states.count
        env.advance(by: 3.0)
        coordinator.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        coordinator.setRtcConnected(false)
        XCTAssertEqual(recorder.states.count, states)
        XCTAssertEqual(recorder.playing, [true])
    }

    func testStopCancelsTheTick() {
        let env = ScriptedEnvironment()
        let (coordinator, recorder) = self.makeCoordinator(env)
        env.advance(by: 0.2)
        coordinator.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        coordinator.stop()
        XCTAssertFalse(coordinator.isBroadcastPlaying)
        XCTAssertEqual(recorder.playing, [true, false])
        env.advance(by: 2.0)
        XCTAssertFalse(coordinator.networkState.isConnected)
    }
}
