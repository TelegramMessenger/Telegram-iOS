# Audio session: the stack and the concurrent session (`TelegramAudio`)

`ManagedAudioSession` has two implementations. `ConcurrentManagedAudioSession`, the default, admits compatible
holders at once and gives the session the one configuration that serves them all. `ManagedAudioSessionImpl`, the stack
it replaced, is the fallback: one holder is active, every push deactivates the one below it, and anything pushed on top
of a `.voiceCall` waits for the call to end — so nothing plays during a call and playback stops a recording. The stack
runs when Debug Settings ▸ "Concurrent Audio Session [Restart App]" is off or the server's killswitch
`ios_killswitch_disable_concurrent_audio_session` is on (any value, `false` too): `ConcurrentAudioSessionSwitch`. The decisions are pure functions in `AudioSessionConcurrencyPolicy.swift`
(host test: `./build-input/bazel-9.2.0-darwin-arm64 test
//submodules/TelegramAudio:AudioSessionConcurrencyPolicyTests`); both implementations route through
the same `AudioSessionBackend.swift` code, which also holds the call audio menu's route
classification (`audioSessionOutputs(route:hasLoudspeaker:)`, pinned by `AudioSessionOutputsTests`). Design, client
survey and the compatibility matrix:
[`docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md`](../../docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md).

None of the following shows up as a build error:

- **The choice is made at launch, from `UserDefaults`.** `MediaManager`'s shared session is created (and touched by
  `AppDelegate`) before account settings and the app configuration load. The Debug Settings switch is mirrored to
  `ExperimentalUISettings.concurrentAudioSessionDefaultsKey` (absent means on). The killswitch is remembered as the
  last production server configuration stated it (`AccountContext` writes it; a fresh store's default configuration
  and test-server accounts are skipped), so it takes effect at the next launch, and a fresh install runs the concurrent
  session until a server says otherwise.
- **A call's configuration is a fixed point.** The call's audio device compares the live session
  with its `RTCAudioSessionConfiguration` when it starts and calls `setCategory:` itself if they
  differ, which resets the speaker override. So while a call holder is active only the call writes
  the session; anyone admitted under it is activated with no session change at all.
- **Deactivating the session stops every running I/O object in the process** (SDK header; since
  iOS 26 it no longer even returns `IsBusy`), and mixing/ducking toward other apps is decided at
  activation. The concurrent session therefore never deactivates under admitted holders; letting
  another app resume waits until the session is released.
- **`SwiftSignalKit.Queue.async` runs inline on its own queue**, so a client's `deactivate` signal
  that is `.complete()` / `.single(Void())` (camera, media editor, AVPlayer gallery content, the
  legacy bridge) completes inside `start()`. Bookkeep the deactivation *before* starting the signal;
  the stack used to store its disposable afterwards, by index, and wedged (pinned by
  `SynchronousDeactivationTests`).
- **A value the session reports can overtake an earlier one.** Its work runs on its own queue, or on the caller's
  thread through `queue.sync` (a call without CallKit sets up with `setup(synchronous: true)` from the main thread),
  and SwiftSignalKit delivers inline when already on the target queue. So a main-queue subscriber gets a value sent
  during a synchronous setup at once, ahead of one sent just before from the session's queue. `isActive()` feeds the
  wakeup manager (`AppDelegate`'s `hasActiveAudioSession`), which keeps the account online in the background during
  a call only while it is true. A redundant first `false` landing after the call's `true` took the account offline
  for a whole group call. Report only changes (`lastReportedIsActive` starts `false`); pinned by
  `testACallsSynchronousSetupOnTheMainThreadIsNotOvertakenByAStaleInactive`. A real change in each direction within
  one main-thread turn can still reorder.
- **CallKit deactivates its session at every call's end, and that stops all audio in the app.** Clients that pass
  `restartsAudioOnActivation` are not deactivated then: the concurrent session hands the session back and re-runs
  their `manualActivate`, so their activation must be safe to re-run and must restart audio the system stopped.
  The video player replaces its `AVSampleBufferAudioRenderer`: after the deactivation it still reports
  "rendering" but plays nothing. The voice-message and music renderer stops and restarts its graph. AVPlayer
  clients (`activate:` overload) cannot opt in: their activation calls `play()`. Design:
  `docs/superpowers/specs/2026-11-23-audio-restart-after-callkit-design.md`.
- **A voice message records during a call; a video message does not.** They push the same session type, so the
  voice recorder opts in with `recordsDuringCalls`.
  - Such a recorder coexists with a call and joins its session unchanged.
  - The session reports `isRecordingDuringCall()`. 1:1 and group calls mute themselves while it is true and restore
    only what they changed (`CallMuteDuringRecording`); a group call subscribes in `init`, because with the shared
    audio context it never pushes a session of its own.
  - The chat checks `admitsVoiceMessagesDuringCalls` at two gates: the input panel's during a group call (it keeps
    the record button enabled, so a tap still switches to and from video) and the press handler's, which refuses a
    video message during either call with its own text (`mediaRecordingCallRefusal`).
  - **`sharedContext.hasOngoingCall` is never set**: its setters have been commented out since 2025-02, so the old
    1:1 "Call in Progress" gate never fires. The concurrent session's gate reads the call manager's
    `currentCallSignal`; the production stack keeps the dead flag, unchanged.
  - Design: `docs/superpowers/specs/2026-11-25-recording-during-calls-and-ducking-design.md`.
- **Media played during a call is ducked less** under this session. `MediaManager` sets
  `OngoingCallContext.AudioDevice.setReducesOtherAudioDucking` at launch from the switch, and tgcalls' VPIO unit then
  sets `kAUVoiceIOProperty_OtherAudioDuckingConfiguration` (advanced, minimum; iOS 17+). The unit logs
  `Other audio ducking: advanced, minimum level`.
- **Measuring needs a device.** In the `ios_unit_test` host every I/O unit fails
  `AudioUnitInitialize` with -10851, and `AVAudioEngine` voice processing toggled with an input
  format the session does not provide raises an Objective-C exception (process death, not a Swift
  error). A device probe (`AudioSessionProbe`) ran the transitions against live RemoteIO, VPIO and
  AVAudioEngine I/O. It was deleted once its questions were answered; its results are in the design doc.
  To measure a new iOS version, restore it from git:
  `git show 0f70a06175:submodules/TelegramAudio/Sources/AudioSessionProbe.swift`, plus its Debug Settings row
  in `DebugController.swift` at that commit.
- **The macOS SwiftPM package (`Package.swift`) builds `Macos/`, not `Sources/`**: none of the above is in
  Telegram-Mac's copy.
