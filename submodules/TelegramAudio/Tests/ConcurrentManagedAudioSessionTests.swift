import XCTest
import SwiftSignalKit
@testable import TelegramAudio

/// One client of the session, recording what the session did to it.
private final class TestClient {
    let name: String
    private let lock = NSLock()
    private var _events: [String] = []
    private(set) var control: ManagedAudioSessionControl?
    var disposable: Disposable?

    init(_ name: String) {
        self.name = name
    }

    var events: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self._events
    }

    func record(_ event: String, control: ManagedAudioSessionControl? = nil) {
        self.lock.lock()
        self._events.append(event)
        if let control {
            self.control = control
        }
        self.lock.unlock()
    }

    var activations: Int {
        return self.events.filter({ $0 == "activated" }).count
    }

    var deactivations: Int {
        return self.events.filter({ $0.hasPrefix("deactivated") }).count
    }
}

/// The values a signal delivered, from any thread.
private final class CollectedValues<T> {
    private let lock = NSLock()
    private var _values: [T] = []

    var values: [T] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self._values
    }

    func append(_ value: T) {
        self.lock.lock()
        self._values.append(value)
        self.lock.unlock()
    }
}

final class ConcurrentManagedAudioSessionTests: XCTestCase {
    private var clients: [TestClient] = []

    override func tearDown() {
        for client in self.clients {
            client.disposable?.dispose()
        }
        self.clients.removeAll()
        super.tearDown()
    }

    private func makeSession() -> (ConcurrentManagedAudioSession, RecordingAudioSessionBackend) {
        let backend = RecordingAudioSessionBackend()
        return (ConcurrentManagedAudioSession(backend: backend, observesSystemNotifications: false), backend)
    }

    /// Pushes a client that records activations and deactivations. With `requestSession` it asks
    /// for the session on activation the way most clients do (`setupAndActivate`).
    @discardableResult
    private func push(_ session: ManagedAudioSession, _ name: String, _ type: ManagedAudioSessionType, outputMode: AudioSessionOutputMode = .system, once: Bool = false, recordsDuringCalls: Bool = false, restartsAudioOnActivation: Bool = false, requestSession: Bool = true, synchronousDeactivation: Bool = false) -> TestClient {
        let client = TestClient(name)
        self.clients.append(client)
        client.disposable = session.push(audioSessionType: type, outputMode: outputMode, once: once, recordsDuringCalls: recordsDuringCalls, restartsAudioOnActivation: restartsAudioOnActivation, manualActivate: { [weak client] control in
            client?.record("activated", control: control)
            if requestSession {
                control.setupAndActivate(synchronous: false, { _ in })
            }
        }, deactivate: { [weak client] temporary in
            client?.record("deactivated temporary=\(temporary)")
            if synchronousDeactivation {
                return .complete()
            }
            return Signal { subscriber in
                DispatchQueue.main.async {
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        })
        return client
    }

    private func settle() {
        let settled = self.expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            settled.fulfill()
        }
        self.wait(for: [settled], timeout: 2.0)
    }

    // MARK: - What coexists

    func testPlayerJoinsACallWithoutTouchingTheCallsSession() {
        let (session, backend) = self.makeSession()
        let call = self.push(session, "call", .voiceCall)
        self.settle()
        XCTAssertEqual(call.activations, 1)
        XCTAssertTrue(backend.log.contains("configure playAndRecord voiceChat options=7"), "\(backend.log)")

        backend.clearLog()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        let sound = self.push(session, "sound", .play(mixWithOthers: true))
        self.settle()

        XCTAssertEqual(player.activations, 1, "a player is admitted under a call")
        XCTAssertEqual(sound.activations, 1)
        XCTAssertEqual(call.deactivations, 0, "the call keeps its session")
        XCTAssertEqual(backend.log, [], "nobody but the call writes to the session while the call is active")
    }

    func testPlaybackDoesNotStopARecording() {
        let (session, _) = self.makeSession()
        let recorder = self.push(session, "recorder", .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: true))
        self.settle()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        XCTAssertEqual(recorder.deactivations, 0)
        XCTAssertEqual(player.activations, 1)
        XCTAssertTrue(session.getIsRecordingActive())
    }

    func testMixingRecordingDoesNotBouncePlayback() {
        let (session, backend) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        backend.clearLog()
        let camera = self.push(session, "camera", .record(speaker: false, video: true, withOthers: true))
        self.settle()

        XCTAssertEqual(player.deactivations, 0, "the stack deactivated playback temporarily here")
        XCTAssertEqual(camera.activations, 1)
        XCTAssertFalse(backend.log.contains("deactivate"), "deactivating the session would stop the player's I/O: \(backend.log)")
        // playback + mixing recorder: playAndRecord, video mode, HFP + A2DP, and NOT mixable (the
        // player interrupts other apps).
        XCTAssertTrue(backend.log.contains("configure playAndRecord videoRecording options=6"), "\(backend.log)")
    }

    func testMixableSoundDoesNotDisplaceAnyone() {
        let (session, _) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        let sound = self.push(session, "emoji", .ambient, once: true)
        self.settle()
        XCTAssertEqual(player.deactivations, 0)
        XCTAssertEqual(sound.activations, 1)
    }

    // MARK: - What still displaces or waits (as the stack does)

    func testANewForegroundPlayerSuspendsThePreviousOneUntilItGoes() {
        let (session, _) = self.makeSession()
        let first = self.push(session, "first", .play(mixWithOthers: false))
        self.settle()
        let second = self.push(session, "second", .playWithPossiblePortOverride)
        self.settle()
        XCTAssertEqual(first.events, ["activated", "deactivated temporary=false"])
        XCTAssertEqual(second.activations, 1)

        second.disposable?.dispose()
        self.settle()
        XCTAssertEqual(first.activations, 2, "the suspended player gets the session back, as a stack holder does")
    }

    func testARecorderWaitsBehindACall() {
        let (session, _) = self.makeSession()
        let call = self.push(session, "call", .voiceCall)
        self.settle()
        let recorder = self.push(session, "recorder", .record(speaker: false, video: false, withOthers: true))
        self.settle()
        XCTAssertEqual(call.deactivations, 0)
        XCTAssertEqual(recorder.activations, 0)
        XCTAssertEqual(recorder.deactivations, 0, "waiting is not being suspended: a recorder's deactivate stops its recording")

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(recorder.activations, 1)
    }

    func testASecondCallWaitsForTheFirstHolderToGo() {
        // SharedCallAudioContext pushes the next call's holder before it retires the previous
        // context; the new holder must not start while the old one is there.
        let (session, _) = self.makeSession()
        let first = self.push(session, "first", .voiceCall)
        self.settle()
        let second = self.push(session, "second", .voiceCall)
        self.settle()
        XCTAssertEqual(first.deactivations, 0)
        XCTAssertEqual(second.activations, 0)
        first.disposable?.dispose()
        self.settle()
        XCTAssertEqual(second.activations, 1)
    }

    func testACallSuspendsPlaybackAndRecording() {
        let (session, _) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        let recorder = self.push(session, "recorder", .record(speaker: false, video: false, withOthers: true))
        self.settle()
        let call = self.push(session, "call", .voiceCall)
        self.settle()
        XCTAssertEqual(player.deactivations, 1)
        XCTAssertEqual(recorder.deactivations, 1)
        XCTAssertEqual(call.activations, 1)
    }

    func testPauseMusicWhileRecordingStillPausesInAppPlayback() {
        let (session, _) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        let _ = self.push(session, "recorder", .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: true))
        self.settle()
        XCTAssertEqual(player.events, ["activated", "deactivated temporary=false"])
    }

    func testInterruptionDeactivatesEveryoneButTheCall() {
        let (session, _) = self.makeSession()
        let call = self.push(session, "call", .voiceCall)
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        session.dropAll()
        self.settle()
        XCTAssertEqual(call.deactivations, 0)
        XCTAssertEqual(player.deactivations, 1)
    }

    // MARK: - The session underneath

    func testRelaxingAfterTheRecorderLeavesHappensInPlaceAndReappliesTheRoute() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "player", .play(mixWithOthers: false))
        let recorder = self.push(session, "recorder", .record(speaker: false, video: false, withOthers: true))
        self.settle()
        backend.clearLog()
        recorder.disposable?.dispose()
        self.settle()
        XCTAssertEqual(backend.log, [
            "configure playback default options=0",
            "route play(mixWithOthers: false) system"
        ], "back to playback in place, with no deactivation; the category change reset the override")
    }

    func testMixableSetupBouncesOnlyWhenItIsAlone() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "sound", .play(mixWithOthers: true))
        self.settle()
        XCTAssertEqual(Array(backend.log.prefix(2)), ["deactivate", "configure playback default options=1"], "alone, it bounces like the stack does")

        let (otherSession, otherBackend) = self.makeSession()
        let _ = self.push(otherSession, "player", .play(mixWithOthers: false))
        self.settle()
        otherBackend.clearLog()
        let _ = self.push(otherSession, "sound", .play(mixWithOthers: true))
        self.settle()
        XCTAssertFalse(otherBackend.log.contains("deactivate"), "next to a running player it must not: \(otherBackend.log)")
    }

    func testTighteningMixabilityReassertsActivation() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "camera", .record(speaker: false, video: true, withOthers: true))
        self.settle()
        backend.clearLog()
        let _ = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        XCTAssertEqual(Array(backend.log.prefix(2)), ["configure playAndRecord videoRecording options=6", "activate"], "\(backend.log)")
    }

    func testSessionIsReleasedWithNotifyOthersWhenTheLastHolderGoes() {
        let (session, backend) = self.makeSession()
        let recorder = self.push(session, "recorder", .record(speaker: false, video: false, withOthers: false))
        self.settle()
        backend.clearLog()
        recorder.disposable?.dispose()
        self.settle()
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"], "a recording releases at once")
    }

    /// Releasing at once is decided by the holder whose removal empties the session: a recorder that left
    /// earlier does not take the last player's grace away.
    func testSessionKeepsItsGraceAfterARecorderLeftBeforeTheLastPlayer() {
        let (session, backend) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        let recorder = self.push(session, "recorder", .record(speaker: false, video: false, withOthers: true))
        self.settle()
        recorder.disposable?.dispose()
        self.settle()
        backend.clearLog()

        player.disposable?.dispose()
        self.settle()
        XCTAssertFalse(backend.log.contains("deactivate notify"), "a player's session keeps its grace: \(backend.log)")

        let graceOver = self.expectation(description: "grace over")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            graceOver.fulfill()
        }
        self.wait(for: [graceOver], timeout: 3.0)
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"])
    }

    /// A player admitted under CallKit plays in CallKit's session, which this object never configured.
    func testPlaybackIsReportedActiveUnderCallKit() {
        let (session, _) = self.makeSession()
        session.callKitActivatedAudioSession()
        let _ = self.push(session, "call", .voiceCall, requestSession: false)
        let _ = self.push(session, "player", .play(mixWithOthers: false))
        let values = CollectedValues<Bool>()
        let disposable = session.isPlaybackActive().start(next: { value in
            values.append(value)
        })
        self.settle()
        disposable.dispose()
        XCTAssertEqual(values.values.last, true, "\(values.values)")
    }

    // MARK: - CallKit

    /// Under CallKit the call never writes the session (CallKit configures and activates it), and
    /// the call's holder can go before CallKit's `didDeactivate` arrives.
    func testNobodyWritesTheSessionWhileCallKitOwnsIt() {
        let (session, backend) = self.makeSession()
        session.callKitActivatedAudioSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        XCTAssertEqual(player.activations, 1)

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(backend.log, [], "the call's holder is gone but CallKit still owns the session")

        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.deactivations, 1, "CallKit's deactivation stopped the player's I/O: it pauses")
        XCTAssertEqual(player.activations, 1, "and is not activated again: an AVPlayer client's activation starts playback the user may have paused")
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"], "released, it lets the session go")
    }

    func testMediaWaitsUntilCallKitActivatesTheCallsSession() {
        // The call's holder exists from ringing (incoming) or from the start action (outgoing);
        // CallKit activates the session only on answer / connect.
        let (session, backend) = self.makeSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        XCTAssertEqual(call.activations, 1)
        XCTAssertEqual(player.activations, 0, "CallKit has not activated the call's session yet")
        XCTAssertEqual(player.deactivations, 0)

        session.callKitActivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.activations, 1)
        XCTAssertEqual(backend.log, [], "the player joins CallKit's session unchanged")
    }

    func testMediaWaitsUntilACallWithoutCallKitHasSetUpItsSession() {
        let (session, backend) = self.makeSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        XCTAssertEqual(player.activations, 0)

        call.control?.setupAndActivate(synchronous: false, { _ in })
        self.settle()
        XCTAssertEqual(player.activations, 1)
        XCTAssertTrue(backend.log.contains("configure playAndRecord voiceChat options=7"), "\(backend.log)")
        XCTAssertFalse(backend.log.contains("configure playback default options=0"), "the player joins the call's session unchanged: \(backend.log)")
    }

    func testConfigurationIsRewrittenAfterACallKitCall() {
        // CallKit reconfigured the session underneath; the configuration this object last wrote is
        // no longer what the session has, even when the next one is equal to it.
        let (session, backend) = self.makeSession()
        let player = self.push(session, "player", .play(mixWithOthers: false), restartsAudioOnActivation: true)
        self.settle()
        XCTAssertTrue(backend.log.contains("configure playback default options=0"))
        backend.clearLog()

        session.callKitActivatedAudioSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        self.settle()
        XCTAssertEqual(player.deactivations, 1)
        call.disposable?.dispose()
        session.callKitDeactivatedAudioSession()
        self.settle()

        // Re-admitted when the call's holder goes, and restarted after CallKit's deactivation.
        XCTAssertEqual(player.activations, 3)
        XCTAssertTrue(backend.log.contains("configure playback default options=0"), "\(backend.log)")
    }

    func testSessionIsReleasedAfterACallKitCallThatNeverWroteIt() {
        // The call's output selection (`applyVoiceChatOutputModeInCurrentAudioSession`) pins the
        // preferred input; releasing the session clears it, as the stack always did.
        let (session, backend) = self.makeSession()
        session.callKitActivatedAudioSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        self.settle()
        call.disposable?.dispose()
        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"])
    }

    // MARK: - Keeping playback going through a CallKit call's end

    /// A CallKit call with an opted-in player admitted under it. CallKit's deactivation at the call's end
    /// stops the player's I/O, but nothing should have interrupted it: the session is handed straight back.
    private func callKitCallWithRestartingPlayer() -> (ConcurrentManagedAudioSession, RecordingAudioSessionBackend, TestClient, TestClient) {
        let (session, backend) = self.makeSession()
        session.callKitActivatedAudioSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        let player = self.push(session, "player", .play(mixWithOthers: false), restartsAudioOnActivation: true)
        self.settle()
        XCTAssertEqual(player.activations, 1)
        return (session, backend, call, player)
    }

    func testOptedInPlayerIsRestartedNotDeactivatedWhenCallKitCallEnds() {
        let (session, backend, call, player) = self.callKitCallWithRestartingPlayer()
        call.disposable?.dispose()
        self.settle()
        backend.clearLog()

        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.deactivations, 0, "the player is not told it lost the session")
        XCTAssertEqual(player.activations, 2, "its activation runs again, restarting its audio")
        let log = backend.log
        guard let configure = log.firstIndex(of: "configure playback default options=0"), let activate = log.firstIndex(of: "activate") else {
            XCTFail("the session is set up for playback and activated: \(log)")
            return
        }
        XCTAssertLessThan(configure, activate, "\(log)")
    }

    func testRestartWaitsForTheCallsHolderWhenCallKitDeactivatesFirst() {
        let (session, backend, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.deactivations, 0, "it stays admitted while the call's holder is still there")
        XCTAssertEqual(player.activations, 1)
        XCTAssertEqual(backend.log, [])

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(player.activations, 2)
        XCTAssertEqual(player.deactivations, 0)
        XCTAssertTrue(backend.log.contains("configure playback default options=0"), "\(backend.log)")
    }

    /// A call suspends media that is already playing; a player waiting for its restart is no exception.
    func testNextCallSuspendsAPlayerWaitingForItsRestart() {
        let (session, _, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        let _ = self.push(session, "call2", .voiceCall, requestSession: false)
        call.disposable?.dispose()
        self.settle()
        session.callKitActivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.deactivations, 1, "the next call suspends it")
        XCTAssertEqual(player.activations, 1, "it is not restarted into the next call")

        // Another update pass changes nothing.
        let sound = self.push(session, "sound", .play(mixWithOthers: true))
        self.settle()
        sound.disposable?.dispose()
        self.settle()
        XCTAssertEqual(player.deactivations, 1)
        XCTAssertEqual(player.activations, 1)
    }

    /// CallKit activates for the next call while the first call's holder is still there: the player is
    /// admitted next to that call (its session is live), so it restarts in CallKit's session; once the
    /// first call's holder goes, the next call suspends it, as a call suspends any media.
    func testNextCallSuspendsAPlayerRestartedBeforeTheFirstCallsHolderWent() {
        let (session, backend, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        let _ = self.push(session, "call2", .voiceCall, requestSession: false)
        session.callKitActivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.activations, 2, "restarted next to the first call")
        XCTAssertEqual(player.deactivations, 0)
        XCTAssertEqual(backend.log, [], "it joins CallKit's session unchanged")

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(player.deactivations, 1, "the next call suspends it")
        XCTAssertEqual(player.activations, 2)
    }

    func testANewerForegroundPlayerSuspendsAPlayerWaitingForItsRestart() {
        let (session, _, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        let newer = self.push(session, "newer", .play(mixWithOthers: false))
        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(newer.activations, 1)
        XCTAssertEqual(player.deactivations, 1, "the newer foreground player suspends it, as it would any player")
        XCTAssertEqual(player.activations, 1, "and it is not restarted next to it")
    }

    /// If the session cannot be activated again (from the background, a non-mixable session can fail to
    /// interrupt another app), the player pauses as it did before: it must not run against stopped audio.
    func testRestartWhoseActivationFailsPausesThePlayer() {
        let (session, backend, call, player) = self.callKitCallWithRestartingPlayer()
        call.disposable?.dispose()
        self.settle()
        backend.failsActivation = true
        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(player.deactivations, 1)
    }

    func testInterruptionCancelsAPendingRestart() {
        let (session, _, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        session.dropAll()
        self.settle()
        XCTAssertEqual(player.deactivations, 1, "an interruption deactivates it as usual")

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(player.activations, 2, "re-admitted once after its deactivation, not restarted as well")
    }

    func testReleasedPlayerIsNotRestarted() {
        let (session, backend, call, player) = self.callKitCallWithRestartingPlayer()
        session.callKitDeactivatedAudioSession()
        player.disposable?.dispose()
        self.settle()
        backend.clearLog()

        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"])
    }

    /// The call's holder can go before CallKit's `didDeactivate`; CallKit still has the session activated
    /// then, and nobody but CallKit may write it. It is released once CallKit is done with it.
    func testSessionIsNotReleasedWhileCallKitStillOwnsIt() {
        let (session, backend) = self.makeSession()
        session.callKitActivatedAudioSession()
        let call = self.push(session, "call", .voiceCall, requestSession: false)
        self.settle()
        call.disposable?.dispose()
        self.settle()
        XCTAssertEqual(backend.log, [], "CallKit still has its session activated")

        session.callKitDeactivatedAudioSession()
        self.settle()
        XCTAssertEqual(backend.log, ["deactivate notify", "clear route"])
    }

    /// After a media-services reset the configuration last written is re-applied, but under CallKit that is
    /// a stale pre-call one: writing it would take the call's microphone away.
    func testMediaServicesResetUnderCallKitDoesNotRewriteTheCallsSession() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        session.callKitActivatedAudioSession()
        let _ = self.push(session, "call", .voiceCall, requestSession: false)
        self.settle()
        backend.clearLog()

        session.recoverFromMediaServicesLoss()
        self.settle()
        XCTAssertEqual(backend.log, [], "only CallKit and the call write the session during a CallKit call")
    }

    // MARK: - Recording during calls

    private let voiceMessage: ManagedAudioSessionType = .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: false)

    private func recordingDuringCallValues(_ session: ManagedAudioSession) -> (CollectedValues<Bool>, Disposable) {
        let values = CollectedValues<Bool>()
        let disposable = session.isRecordingDuringCall().start(next: { value in
            values.append(value)
        })
        return (values, disposable)
    }

    func testVoiceRecorderRecordsDuringACall() {
        let (session, backend) = self.makeSession()
        let call = self.push(session, "call", .voiceCall)
        self.settle()
        backend.clearLog()

        let recorder = self.push(session, "recorder", self.voiceMessage, recordsDuringCalls: true)
        self.settle()
        XCTAssertEqual(recorder.activations, 1, "a voice message records during the call")
        XCTAssertEqual(call.deactivations, 0)
        XCTAssertEqual(backend.log, [], "it joins the call's session unchanged")
    }

    func testVideoMessageRecorderStillWaitsBehindACall() {
        let (session, _) = self.makeSession()
        let _ = self.push(session, "call", .voiceCall)
        self.settle()
        let (values, disposable) = self.recordingDuringCallValues(session)

        let recorder = self.push(session, "video message", .record(speaker: false, video: false, withOthers: false))
        self.settle()
        disposable.dispose()
        XCTAssertEqual(recorder.activations, 0, "a recorder that did not opt in waits for the call to end")
        XCTAssertEqual(values.values.last, false)
    }

    /// The wakeup manager keeps the network in the background while `isActive()` is true (`AppDelegate`'s
    /// `hasActiveAudioSession`, subscribed at launch): a call that sets up its own session (no CallKit) must report it.
    func testACallsOwnSessionIsReportedActiveToAnEarlierSubscriber() {
        let (session, _) = self.makeSession()
        let values = CollectedValues<Bool>()
        let disposable = session.isActive().start(next: { value in
            values.append(value)
        })
        self.settle()
        XCTAssertEqual(values.values.last, false, "\(values.values)")

        let call = self.push(session, "call", .voiceCall)
        self.settle()
        XCTAssertEqual(values.values.last, true, "\(values.values)")

        call.disposable?.dispose()
        self.settle()
        disposable.dispose()
    }

    /// A call without CallKit sets its session up on the main thread, synchronously (`SharedCallAudioContext`:
    /// `setup(synchronous: true)`), so its `true` reaches a main-queue subscriber at once. Nothing the session sent
    /// before it from its own queue may land after it: the wakeup manager (`AppDelegate`'s `hasActiveAudioSession`)
    /// took the account offline in the background for a whole group call when a stale `false` did.
    func testACallsSynchronousSetupOnTheMainThreadIsNotOvertakenByAStaleInactive() {
        let (session, _) = self.makeSession()
        let values = CollectedValues<Bool>()
        let disposable = (session.isActive() |> deliverOnMainQueue).start(next: { value in
            values.append(value)
        })
        self.settle()

        let call = self.push(session, "call", .voiceCall, requestSession: false)
        // The session admits the call on its own queue while the main thread is busy, as it is in the app: whatever
        // the admission reports to the main queue waits behind this turn.
        let deadline = Date().addingTimeInterval(2.0)
        while call.activations == 0 && Date() < deadline {
            usleep(1000)
        }
        usleep(100_000)
        XCTAssertEqual(call.activations, 1)
        call.control?.setup(synchronous: true)
        self.settle()
        disposable.dispose()

        XCTAssertEqual(values.values.last, true, "\(values.values)")
    }

    func testRecordingDuringCallSignal() {
        let (session, _) = self.makeSession()
        let _ = self.push(session, "call", .voiceCall)
        self.settle()
        let (values, disposable) = self.recordingDuringCallValues(session)
        self.settle()
        XCTAssertEqual(values.values.last, false)

        let recorder = self.push(session, "recorder", self.voiceMessage, recordsDuringCalls: true)
        self.settle()
        XCTAssertEqual(values.values.last, true)

        recorder.disposable?.dispose()
        self.settle()
        disposable.dispose()
        XCTAssertEqual(values.values.last, false)
    }

    func testRecordingDuringCallTurnsFalseWhenTheCallEnds() {
        let (session, _) = self.makeSession()
        let call = self.push(session, "call", .voiceCall)
        self.settle()
        let recorder = self.push(session, "recorder", self.voiceMessage, recordsDuringCalls: true)
        self.settle()
        let (values, disposable) = self.recordingDuringCallValues(session)
        self.settle()
        XCTAssertEqual(values.values.last, true)

        call.disposable?.dispose()
        self.settle()
        disposable.dispose()
        XCTAssertEqual(values.values.last, false)
        XCTAssertEqual(recorder.deactivations, 0, "the recording goes on after the call")
    }

    func testOnlyTheConcurrentSessionAdmitsVoiceMessagesDuringCalls() {
        let (session, _) = self.makeSession()
        XCTAssertTrue(session.admitsVoiceMessagesDuringCalls)
        XCTAssertFalse(ManagedAudioSessionImpl().admitsVoiceMessagesDuringCalls)
    }

    func testStackSessionNeverReportsRecordingDuringCall() {
        let session = ManagedAudioSessionImpl()
        var first: Bool?
        let disposable = session.isRecordingDuringCall().start(next: { value in
            if first == nil {
                first = value
            }
        })
        disposable.dispose()
        XCTAssertEqual(first, false)
    }

    func testRouteOwnerIsTheCallsOutputModeNotThePlayers() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "call", .voiceCall, outputMode: .custom(.speaker))
        self.settle()
        XCTAssertTrue(backend.log.contains(where: { $0.hasPrefix("route voiceCall custom(") && $0.hasSuffix("speaker)") }), "\(backend.log)")
        backend.clearLog()
        let player = self.push(session, "player", .playWithPossiblePortOverride, outputMode: .custom(.builtin))
        self.settle()
        player.control?.setOutputMode(.custom(.builtin))
        self.settle()
        XCTAssertEqual(backend.log, [], "\(backend.log)")
    }

    // MARK: - Debug Settings ▸ "Recording: respect system microphone"

    /// The default session hands the option to the policy (#307): with it on, a voice message's session allows no
    /// Bluetooth HFP and asks for the speaker as its default output; off, it is the session it always was.
    func testRecordingFollowsTheRespectSystemMicrophoneOption() {
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "recorder", self.voiceMessage)
        self.settle()
        let off: AudioSessionCategoryOptions = [.allowBluetoothHFP, .mixWithOthers]
        XCTAssertTrue(backend.log.contains("configure playAndRecord default options=\(off.rawValue)"), "\(backend.log)")

        ManagedAudioSessionImpl.respectsSystemRecordingInput = true
        defer {
            ManagedAudioSessionImpl.respectsSystemRecordingInput = false
        }
        let (otherSession, otherBackend) = self.makeSession()
        let _ = self.push(otherSession, "recorder", self.voiceMessage)
        self.settle()
        let on: AudioSessionCategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        XCTAssertTrue(
            otherBackend.log.contains("configure playAndRecord default options=\(on.rawValue)"),
            "\(otherBackend.log)"
        )
    }

    // A player that ran beside a mixing recorder leaves: the session is written again (reapplySession) and must keep
    // the option's record options, or HFP comes back mid-recording.
    func testRecordingKeepsTheRespectSystemMicrophoneOptionAfterAPlayerLeaves() {
        ManagedAudioSessionImpl.respectsSystemRecordingInput = true
        defer {
            ManagedAudioSessionImpl.respectsSystemRecordingInput = false
        }
        let (session, backend) = self.makeSession()
        let _ = self.push(session, "recorder", self.voiceMessage)
        self.settle()
        let player = self.push(session, "player", .play(mixWithOthers: false))
        self.settle()
        player.disposable?.dispose()
        self.settle()
        let on: AudioSessionCategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        XCTAssertEqual(
            backend.log.last(where: { $0.hasPrefix("configure") }),
            "configure playAndRecord default options=\(on.rawValue)",
            "\(backend.log)"
        )
    }
}
