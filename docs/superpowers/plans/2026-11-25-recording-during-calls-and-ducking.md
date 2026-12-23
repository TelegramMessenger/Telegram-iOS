# Voice messages during calls, less ducking, review nits: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Under `ConcurrentManagedAudioSession`, three things:
- a voice message can be recorded during a call, with the call muted meanwhile;
- media is ducked less during calls;
- the three deferred review nits are fixed.

**Architecture:**
- **Policy:** it gains a per-holder flag, `recordsDuringCalls`, through a small holder description. A recorder with the
  flag coexists with a call.
- **Session:** it reports `isRecordingDuringCall()`, and both call types mute themselves while it is true.
- **Ducking:** tgcalls' VPIO unit sets Apple's ducking control when a process-wide flag is set. The app sets the flag
  at launch from the switch.

**Tech Stack:** Swift, SwiftSignalKit, Objective-C++, AudioToolbox, XCTest (`ios_unit_test`, host `swift_test`), Bazel
via `Make.py`.

**Spec:** `docs/superpowers/specs/2026-11-25-recording-during-calls-and-ducking-design.md` (and the parent design
`docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md`).

## Global Constraints

- **With the switch off nothing changes.** `ManagedAudioSessionImpl` ignores `recordsDuringCalls` and never reports
  recording during a call, and the ducking flag stays false.
- **Video messages still wait behind a call.** Only `ManagedAudioRecorder` (voice messages) passes
  `recordsDuringCalls: true`.
- **The call stays the fixed point and the route owner.** A recorder under a call joins the call's session unchanged.
- **Never unmute a call the user muted, or one an admin muted** (`setIsMuted(action:)` already refuses an unmute when
  `!canUnmute`).
- **Ducking:** {advanced ducking on, `kAUVoiceIOOtherAudioDuckingLevelMin`}, iOS 17+, and only on the VPIO subtype
  (not when `disable_recording_`).
- **The build fails on warnings** (`-warnings-as-errors`). Swift 6.4: no local `let` closure with `[weak x]` that
  also captures a `var`.
- **tgcalls is a submodule.**
  - Commit there on a new local branch, `audio-session-multi-ducking`, from its current HEAD `c27e6ad`.
  - Bump the gitlink here in the same task.
  - Never push.
  - The final message must say that the tgcalls commit has to be pushed before this branch lands on a shared master.
- **Scripts.** This worktree's session refuses `source` inline, so `Make.py` runs through scripts:
  - tests: `zsh /tmp/asm-rebase.QeO1/test-targets.sh <label>...`, which prints the PASSED/FAILED lines, the
    `Executed N tests` lines and the failing cases;
  - full simulator build: `zsh /tmp/asm-rebase.QeO1/build-sim.sh`;
  - device build: `zsh /tmp/asm-rebase.QeO1/build-device.sh`.
- **Read the build's own result.** Each script's last line is `MAKE EXIT: <code>`. A test counts only if its
  `Executed N tests` line shows it ran.

## Review Focus

1. **A recorder admitted under a call, then the call ends while it records.** The recorder keeps recording, the signal
   turns false, and the call (now gone) does nothing. Test: `testRecordingDuringCallTurnsFalseWhenTheCallEnds` (Task 2).
2. **The user unmutes during the recording, or was already muted before it.** The end of the recording must not change
   their choice. Tests: `testUserChangeDuringRecordingIsKept`, `testAlreadyMutedCallStaysMuted` (Task 3).
3. **A recording during a CallKit call, before CallKit has activated the session (ringing).** The recorder waits, as
   media does. Test: `testARecorderThatRecordsDuringCallsWaitsUntilTheCallsSessionIsLive` (Task 2, policy).
4. **A video message pushed during a call.** It still waits, and the signal stays false. Test:
   `testVideoMessageRecorderStillWaitsBehindACall` (Task 2).
5. **The group call is in push-to-talk.** The user holds the mute button down (`.muted(isPushToTalkActive: true)`, which
   is effectively muted), so the recording does not change it and does not unmute it afterwards. Covered by
   `testAlreadyMutedCallStaysMuted`; the group call passes `isMuted: action.isEffectivelyMuted` (Task 3).

---

### Task 1: The review nits

**Files:**
- Modify: `submodules/TelegramAudio/Sources/ConcurrentManagedAudioSession.swift`: the class doc (lines 15–17),
  `remove(id:)`, `applySession`, `deactivateHolder`'s removal path, and `updateDerivedState`.
- Test: `submodules/TelegramAudio/Tests/ConcurrentManagedAudioSessionTests.swift`.

**Interfaces:**
- Produces: no API change.

- [ ] **Step 1: Write the failing tests.**
  - `testSessionKeepsItsGraceAfterARecorderLeftBeforeTheLastPlayer`:
    - push a player `.play(mixWithOthers: false)`, then a mixing recorder
      `.record(speaker: false, video: false, withOthers: true)`, and `settle()`;
    - dispose the recorder, `settle()`, `backend.clearLog()`, dispose the player, `settle()`: then
      `XCTAssertFalse(backend.log.contains("deactivate notify"))` (still in its 1 s grace);
    - wait 1.2 s (an expectation, as in `settle()`): then
      `XCTAssertEqual(backend.log, ["deactivate notify", "clear route"])`.
  - `testPlaybackIsReportedActiveUnderCallKit`:
    - `session.callKitActivatedAudioSession()`;
    - push a call (`requestSession: false`), then a player `.play(mixWithOthers: false)`;
    - subscribe to `session.isPlaybackActive()`, collecting values, and `settle()`;
    - then `XCTAssertEqual(values.last, true)`.

- [ ] **Step 2: Run the tests and confirm both fail.**
  Run: `zsh /tmp/asm-rebase.QeO1/test-targets.sh //submodules/TelegramAudio:TelegramAudioTests`.
  Expected: two failures, at the `contains` assertion and at the `values.last` assertion.

- [ ] **Step 3: Implement.**
  - **Immediate release.** Decide it when `holders` becomes empty: true only if the holder whose removal emptied it
    is a call (`.voiceCall` or `.videoCall`) or a recorder. That covers `remove(id:)` and `deactivateHolder`'s
    removal of `once` / `removesAfterDeactivation` holders. Delete the `releasesImmediately = …` assignment in
    `applySession`.
  - **`updateDerivedState`.** Count requesters while `self.appliedConfiguration != nil || self.isCallSessionLive`,
    instead of only when `appliedConfiguration != nil`.
  - **Class doc.** Replace the "a paused player that keeps its holder does not keep the session non-mixable" clause:
    a holder shapes the configuration from its first request until it is deactivated or removed, so a paused player
    that keeps its holder keeps shaping it (`ChunkMediaPlayerV2` holds the session whenever sound is enabled).

- [ ] **Step 4: Run the tests and confirm they pass.** Same command. Expected: `MAKE EXIT: 0`, `Executed 66 tests,
  with 0 failures`.

- [ ] **Step 5: Commit.** Message: `fix(audio): the concurrent session's release grace, playback state under CallKit,
  and class doc (review nits)`.

### Task 2: Policy and session: a recorder that records during calls, and the signal

**Files:**
- Modify:
  - `submodules/TelegramAudio/Sources/AudioSessionConcurrencyPolicy.swift`;
  - `submodules/TelegramAudio/Sources/ManagedAudioSession.swift`: `ManagedAudioSessionClientParams`, the protocol,
    and both closure-API `push` overloads;
  - `submodules/TelegramAudio/Sources/ConcurrentManagedAudioSession.swift`.
- Test:
  - `submodules/TelegramAudio/Tests/Policy/AudioSessionConcurrencyPolicyTests.swift` (host);
  - `submodules/TelegramAudio/Tests/ConcurrentManagedAudioSessionTests.swift`.

**Interfaces:**
- Produces:
  - `struct AudioSessionPolicyHolder: Equatable { let type: ManagedAudioSessionType; let recordsDuringCalls: Bool }`,
    with `init(type:recordsDuringCalls: Bool = false)`, in the policy file.
  - `func audioSessionAdmission(_ holders: [AudioSessionPolicyHolder], callSessionIsLive: Bool = true) -> [AudioSessionHolderAdmission]`.
    The existing type-based `audioSessionAdmission(_ types:callSessionIsLive:)` stays and forwards with
    `recordsDuringCalls: false`.
  - `func audioSessionHolderRelation(newer: AudioSessionPolicyHolder, older: AudioSessionPolicyHolder) -> AudioSessionHolderRelation`.
    A recorder whose `recordsDuringCalls` is true, pushed over a call, gives `.coexist`; anything else forwards to
    the type-based function.
  - `ManagedAudioSessionClientParams.recordsDuringCalls: Bool` (init parameter `recordsDuringCalls: Bool = false`,
    right after `restartsAudioOnActivation`), and the same parameter on both closure-API `push` overloads,
    `activate:` included, right after `once:`.
  - `ManagedAudioSession.isRecordingDuringCall() -> Signal<Bool, NoError>`, a protocol requirement with a default
    implementation `.single(false)` in `public extension ManagedAudioSession`.

- [ ] **Step 1: Write the failing tests.**
  - Policy (host), each with `voice = AudioSessionPolicyHolder(type: .voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: false), recordsDuringCalls: true)`:
    - `testARecorderThatRecordsDuringCallsCoexistsWithACall`:
      `audioSessionAdmission([AudioSessionPolicyHolder(type: .voiceCall), voice]) == [.admitted, .admitted]`.
    - `testARecorderThatRecordsDuringCallsWaitsUntilTheCallsSessionIsLive`: the same with
      `callSessionIsLive: false` gives `[.admitted, .waiting]`.
    - `testACallStillSuspendsARecorderThatRecordsDuringCalls`:
      `audioSessionAdmission([voice, AudioSessionPolicyHolder(type: .voiceCall)]) == [.suspended, .admitted]`.
  - Session: add `recordsDuringCalls: Bool = false` to the test helper `push(...)`, passed through. Each test sets up
    a call that has set its session up: `self.push(session, "call", .voiceCall)` (it requests the session), then
    `settle()`.
    - `testVoiceRecorderRecordsDuringACall`: `backend.clearLog()`, then push a recorder
      `.voiceMessageRecording(beginWithTone: false, pauseMusicOnRecording: false)` with `recordsDuringCalls: true`,
      and `settle()`. Then:
      - `recorder.activations == 1`
      - `call.deactivations == 0`
      - `backend.log == []`
    - `testVideoMessageRecorderStillWaitsBehindACall`: push `.record(speaker: false, video: false, withOthers: false)`
      without the flag. Then `activations == 0`, and the last value of `isRecordingDuringCall()` is `false`.
    - `testRecordingDuringCallSignal`: collect `isRecordingDuringCall()` values. They are `false`; then `true` once a
      voice recorder is admitted; then `false` after it is disposed.
    - `testRecordingDuringCallTurnsFalseWhenTheCallEnds`: with the voice recorder admitted, dispose the call and
      `settle()`. Then the last value is `false`, and `recorder.deactivations == 0`.
    - `testStackSessionNeverReportsRecordingDuringCall`: the first value of
      `ManagedAudioSessionImpl().isRecordingDuringCall()` is `false`.

- [ ] **Step 2: Run the tests and confirm they fail.**
  Run: `zsh /tmp/asm-rebase.QeO1/test-targets.sh //submodules/TelegramAudio:TelegramAudioTests //submodules/TelegramAudio:AudioSessionConcurrencyPolicyTests`.
  Expected: compile errors for the new API. Then, after a stub API with no behaviour (the flag and the protocol
  default only), the new behaviour tests fail. That second run is the RED to record.

- [ ] **Step 3: Implement.**
  - **Policy:** as in Interfaces.
  - **Session:**
    - `Holder` copies `recordsDuringCalls`, and `updatePass` passes `AudioSessionPolicyHolder`s to admission.
    - Add `isRecordingDuringCallValue` with a subscriber bag, published from `updateDerivedState`, as
      `isPlaybackActive` is. It is true when an active call holder exists and an active holder whose class is
      `.recorder` has `hasRequestedSession`.
    - Override `isRecordingDuringCall()` with `subscribe(to:current:)`.
    - Log changes: `ConcurrentManagedAudioSession recording during call <value>`.

- [ ] **Step 4: Run the tests and confirm they pass.** Same command. Expected: `MAKE EXIT: 0`; TelegramAudioTests at
  71 tests with 0 failures; the policy tests at 21 with 0 failures.

- [ ] **Step 5: Commit.** Message: `feat(audio): a recorder that opts in records during a call under the concurrent
  session, which reports it`.

### Task 3: Voice recorder opts in; calls mute themselves while it records

**Files:**
- Create: `submodules/TelegramCallsUI/Sources/CallMuteDuringRecording.swift`.
- Modify:
  - `submodules/TelegramCallsUI/Sources/PresentationCall.swift`: `setIsMuted`, the init, and the deinit;
  - `submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift`: `setIsMuted(action:)`, the init, and the
    deinit;
  - `submodules/TelegramUI/Sources/ManagedAudioRecorder.swift:446`: its `push`.
- Test: `submodules/TelegramCallsUI/Tests/CallMuteDuringRecordingTests.swift`.

**Interfaces:**
- Consumes: `ManagedAudioSession.isRecordingDuringCall()`, and the `recordsDuringCalls:` parameter of the `activate:`
  push overload (Task 2).
- Produces, in `CallMuteDuringRecording.swift`:
  - `struct CallMuteDuringRecording { private(set) var didMute: Bool }`;
  - `mutating func recordingChanged(isRecording: Bool, isMuted: Bool) -> Bool?`, which returns the mute value to
    apply, or nil;
  - `mutating func muteChangedByUser()`.

- [ ] **Step 1: Write the failing tests** (`@testable import TelegramCallsUI`):
  - `testMutesWhileRecordingAndRestoresAfter`:
    - `recordingChanged(isRecording: true, isMuted: false) == true`;
    - then `recordingChanged(isRecording: false, isMuted: true) == false`.
  - `testAlreadyMutedCallStaysMuted`:
    - `recordingChanged(isRecording: true, isMuted: true) == nil`;
    - then `recordingChanged(isRecording: false, isMuted: true) == nil`.
  - `testUserChangeDuringRecordingIsKept`:
    - `recordingChanged(true, false) == true`;
    - then `muteChangedByUser()`;
    - then `recordingChanged(false, false) == nil`.
  - `testRepeatedTrueDoesNotReMute`:
    - `recordingChanged(true, false) == true`;
    - then `recordingChanged(true, true) == nil`.

- [ ] **Step 2: Run and confirm they fail.**
  Run: `zsh /tmp/asm-rebase.QeO1/test-targets.sh //submodules/TelegramCallsUI:TelegramCallsUITests`.
  Expected: a compile error (type missing), then the behaviour failures once a stub exists.

- [ ] **Step 3: Implement.**
  - `CallMuteDuringRecording`: as the tests define.
  - **`PresentationCall`:**
    - Subscribe in init: `audioSession.isRecordingDuringCall() |> deliverOnMainQueue`, and dispose in deinit.
    - On each value, apply what `recordingChanged(isRecording:isMuted: self.isMutedValue)` returns, through a private
      `applyIsMuted(_:)` that holds today's body of `setIsMuted`.
    - Public `setIsMuted` calls `muteChangedByUser()`, then `applyIsMuted`.
  - **`PresentationGroupCall`:** the same.
    - Public `setIsMuted(action:)` calls `muteChangedByUser()`, then a private `applyMuteAction(_:)` that holds
      today's body.
    - `isMuted` is `self.isMutedValue.isEffectivelyMuted`.
    - The applied values are `.muted(isPushToTalkActive: false)` and `.unmuted`.
  - **`ManagedAudioRecorder`:** pass `recordsDuringCalls: true` to its `push`.

- [ ] **Step 4: Run and confirm they pass.** Same command, then `zsh /tmp/asm-rebase.QeO1/build-sim.sh`. Expected:
  the tests at `0 failures`, and `MAKE EXIT: 0` for both.

- [ ] **Step 5: Commit.** Message: `feat(calls): a call mutes itself while a voice message records during it`.

### Task 4: Less ducking during calls (tgcalls, ObjC, Swift, launch)

**Files:**
- Modify, in the tgcalls submodule:
  - `submodules/TgVoipWebrtc/tgcalls/tgcalls/platform/darwin/iOS/tgcalls_voice_processing_audio_unit.h`;
  - `submodules/TgVoipWebrtc/tgcalls/tgcalls/platform/darwin/iOS/tgcalls_voice_processing_audio_unit.mm`, in
    `Init()`.
- Modify, in this repository:
  - `submodules/TgVoipWebrtc/PublicHeaders/TgVoipWebrtc/OngoingCallThreadLocalContext.h` and
    `submodules/TgVoipWebrtc/Sources/OngoingCallThreadLocalContext.mm`: `SharedCallAudioDevice`;
  - `submodules/TelegramVoip/Sources/OngoingCallContext.swift`;
  - `submodules/TelegramUI/Sources/MediaManager.swift`: `sharedAudioSession`.

**Interfaces:**
- Produces:
  - `void SetReducesOtherAudioDucking(bool reduces);` in `webrtc::tgcalls_ios_adm`;
  - `+ (void)setReducesOtherAudioDucking:(bool)reduces;` on `SharedCallAudioDevice`;
  - `public static func setReducesOtherAudioDucking(_ value: Bool)` on `OngoingCallContext`.

- [ ] **Step 1: tgcalls.**
  - Add a `std::atomic<bool>` flag, default `false`, with its setter.
  - In `Init()`, after the unit is created and only when `!disable_recording_`, set
    `AUVoiceIOOtherAudioDuckingConfiguration{ true, kAUVoiceIOOtherAudioDuckingLevelMin }` on
    `kAUVoiceIOProperty_OtherAudioDuckingConfiguration`, `kAudioUnitScope_Global`, element 0. Do it under
    `if (@available(iOS 17.0, *))` and only when the flag is set.
  - Log failures with `RTCLogError`, and log success once with `RTCLog`.

- [ ] **Step 2: Forward the setter.**
  - `SharedCallAudioDevice.setReducesOtherAudioDucking:` calls the tgcalls setter.
  - `OngoingCallContext.setReducesOtherAudioDucking` calls the ObjC method.
  - `MediaManager`'s `sharedAudioSession` calls `OngoingCallContext.setReducesOtherAudioDucking(<the switch value it
    reads>)` (add `import TelegramVoip`).

- [ ] **Step 3: Build.** Run: `zsh /tmp/asm-rebase.QeO1/build-sim.sh`. Expected: `MAKE EXIT: 0`. No unit test can
  observe VPIO ducking, because the test host has no audio I/O. The device check is in Task 5.

- [ ] **Step 4: Commit.**
  - In the submodule, on a new branch `audio-session-multi-ducking`:
    `ios: optionally reduce the voice-processing unit's ducking of other audio`.
  - Here: the four files plus the `submodules/TgVoipWebrtc/tgcalls` gitlink, with the message
    `feat(calls): less ducking of in-app media during calls under the concurrent session`.

### Task 5: Device verification and docs

**Files:**
- Modify:
  - `docs/superpowers/specs/2026-11-25-recording-during-calls-and-ducking-design.md`: the status and the device
    results;
  - `docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md`: remove the two open items this resolves;
  - `submodules/TelegramAudio/CLAUDE.md`: one bullet on `recordsDuringCalls` and `isRecordingDuringCall`, and one on
    the ducking flag.

- [ ] **Step 1: Build and install on a device** (the Air `00008150-001671A03E40401C`, or the Duo):
  - `zsh /tmp/asm-rebase.QeO1/build-device.sh`;
  - `zsh /tmp/asm-rebase.QeO1/install-device.sh <udid>` (change its build check to a string from this build, e.g.
    `recording during call`);
  - launch with the log attached.
- [ ] **Step 2: The user's checks, with the switch on.**
  - Record a voice message during a 1:1 call and during a group call. Expected:
    - the log shows `recording during call true` / `false`;
    - the other side does not hear you;
    - the message plays back clearly;
    - the mute is restored.
  - Muted before recording: still muted after.
  - Play a video during a call: it is ducked less, and only while someone speaks. Check with the other side on
    loudspeaker whether they hear the video.
- [ ] **Step 3: Write the results into the docs, and commit** with the message
  `docs(audio): voice messages during calls and less ducking; device results`.
