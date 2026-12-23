# Keep playing when a CallKit call ends: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Under `ConcurrentManagedAudioSession`, players admitted under a CallKit call keep playing when the call ends,
instead of pausing.

**Architecture:** When CallKit deactivates its session, the manager no longer deactivates holders that opted in
(`restartsAudioOnActivation`). It marks them instead. Once no call holder is present, or once CallKit activates
again, it re-runs their `manualActivate`. The two players opt in and make their activation restart audio that the
system stopped: `ChunkMediaPlayerV2` re-applies its rate, and `MediaPlayerAudioRenderer` stops and restarts its graph.

**Tech Stack:** Swift, SwiftSignalKit, AVFoundation / AudioToolbox, XCTest (`ios_unit_test`), Bazel via `Make.py`.

**Spec:** `docs/superpowers/specs/2026-11-23-audio-restart-after-callkit-design.md` (and the parent design
`docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md`).

## Global Constraints

- **The stack session (`ManagedAudioSessionImpl`) behaves exactly as today.** It ignores the new flag.
- **Clients that do not opt in behave exactly as today:** they are deactivated at CallKit's deactivation.
- **No time windows or timers** in the new logic.
- **Nothing resumes that the user paused:** a player's activation never starts playback when it is paused.
- **The build fails on warnings.** `TelegramAudio` and `MediaPlayer` build with `-warnings-as-errors`, so dead
  `is` / `as?` checks and unused variables fail it.
- **Swift 6.4 miscompile:** never write a local `let` closure with `[weak x]` that also captures a `var` (root
  `CLAUDE.md`). Use a strong capture.
- **This worktree's session refuses `source` inside a Bash command.** Run `Make.py` through a script file. The
  test run is `zsh /tmp/asm-rebase.QeO1/test-audio.sh`; its body is `source ~/.zshrc 2>/dev/null`, `cd` to the
  worktree, then the root `CLAUDE.md`'s `Make.py … test … --target //submodules/TelegramAudio:TelegramAudioTests`.
  The device build is `zsh /tmp/asm-rebase.QeO1/build-device.sh`.
- **Count the test results.** After a test run, confirm in
  `bazel-testlogs/submodules/TelegramAudio/TelegramAudioTests/test.log` that the new tests executed. A bundle
  that fails to load still prints green.

## Review Focus

1. **Back-to-back calls:** CallKit deactivates call 1 while call 2's holder is already there, then CallKit
   activates for call 2. The marked player must restart then, joining call 2's session unchanged; it must not stay
   silent until call 2 ends. Test: `testRestartWhenCallKitActivatesForTheNextCall` (Task 1).
2. **An interruption or `dropAll` while a restart is pending:** the holder is deactivated, the mark is cleared, and
   no restart happens later. Test: `testInterruptionCancelsAPendingRestart` (Task 1).
3. **The marked player is released before the call's holder goes:** no activation for it, and the session is
   released normally (`deactivate notify`, `clear route`). Test: `testReleasedPlayerIsNotRestarted` (Task 1).
4. **The user paused the video during the call:** it stays paused after the hang-up. The players' own guards
   handle this, and the simulator has no audio I/O, so it is checked on the device (Task 4).
5. **A voice message kept rendering through a temporary deactivation** (stack session, a mixable recording on
   top). Its next activation must not stop and restart the graph, or every user hears a glitch. This is guarded by
   the renderer's own flag (Task 3) and checked in review: no test host can run the graph.

---

### Task 1: The opt-in flag and the manager's restart

**Files:**
- Modify: `submodules/TelegramAudio/Sources/ManagedAudioSession.swift`: `ManagedAudioSessionClientParams` and the
  closure-API `push` in `public extension ManagedAudioSession`.
- Modify: `submodules/TelegramAudio/Sources/ConcurrentManagedAudioSession.swift`: `Holder`,
  `callKitDeactivatedAudioSession`, `callKitActivatedAudioSession`, `updatePass`, `deactivateHolder`.
- Test: `submodules/TelegramAudio/Tests/ConcurrentManagedAudioSessionTests.swift`.

**Interfaces:**
- Produces:
  - `ManagedAudioSessionClientParams.restartsAudioOnActivation: Bool`, with init parameter
    `restartsAudioOnActivation: Bool = false` right after `activateImmediately`.
  - The closure-API `push(audioSessionType:outputMode:once:activateImmediately:restartsAudioOnActivation:manualActivate:deactivate:headsetConnectionStatusChanged:availableOutputsChanged:)`,
    where the new parameter defaults to `false`.
  - The log line `ConcurrentManagedAudioSession restart <id> after CallKit`.

- [ ] **Step 1: Write the failing tests.** Add `restartsAudioOnActivation: Bool = false` to the test helper
  `push(...)` and pass it through. Then add these tests. Each starts with `session.callKitActivatedAudioSession()`,
  a call pushed with `requestSession: false`, a player `.play(mixWithOthers: false)` pushed with
  `restartsAudioOnActivation: true`, and `settle()`. At that point `player.activations == 1`.
  - `testOptedInPlayerIsRestartedNotDeactivatedWhenCallKitCallEnds`: dispose the call, `settle()`,
    `backend.clearLog()`, `callKitDeactivatedAudioSession()`, `settle()`. Then:
    - `player.deactivations == 0`
    - `player.activations == 2`
    - `backend.log` contains `"configure playback default options=0"` before `"activate"`.
  - `testRestartWaitsForTheCallsHolderWhenCallKitDeactivatesFirst`: `callKitDeactivatedAudioSession()`,
    `settle()`. Then `player.deactivations == 0`, `player.activations == 1` and `backend.log == []`. Dispose the
    call and `settle()`. Then `player.activations == 2`, `player.deactivations == 0`, and `backend.log` contains
    `"configure playback default options=0"`.
  - `testRestartWhenCallKitActivatesForTheNextCall`: `callKitDeactivatedAudioSession()`, push `call2`
    (`.voiceCall`, `requestSession: false`), and only then dispose the first call, so call 2 is in place before
    call 1's removal runs. `settle()`. Then `player.activations == 1`. Call
    `callKitActivatedAudioSession()` and `settle()`. Then `player.activations == 2`,
    `player.deactivations == 0` and `backend.log == []`: it joins CallKit's session unchanged.
  - `testInterruptionCancelsAPendingRestart`: `callKitDeactivatedAudioSession()`, then `session.dropAll()`,
    `settle()`. Then `player.deactivations == 1`. Dispose the call and `settle()`. Then
    `player.activations == 2`: it is re-admitted normally after its deactivation, not through the restart, and
    there is no third activation.
  - `testReleasedPlayerIsNotRestarted`: `callKitDeactivatedAudioSession()`, dispose the player, `settle()`,
    `backend.clearLog()`, dispose the call, `settle()`. Then `backend.log == ["deactivate notify", "clear route"]`.
  - Leave the existing `testNobodyWritesTheSessionWhileCallKitOwnsIt` unchanged. It now pins "a client that does
    not opt in is still deactivated" (`player.deactivations == 1`).

- [ ] **Step 2: Run the tests and confirm the new ones fail.** Run `zsh /tmp/asm-rebase.QeO1/test-audio.sh`.
  Expected: a compile error, because the helper's `restartsAudioOnActivation` argument does not exist yet.

- [ ] **Step 3: Add the flag to the API.**
  - Add `ManagedAudioSessionClientParams.restartsAudioOnActivation` and the closure-API parameter (see
    Interfaces). The closure API forwards it into the params.
  - The `activate:` convenience overload stays without it: AVPlayer clients use that overload, and they must not
    opt in.
  - `ManagedAudioSessionImpl` needs no change.

- [ ] **Step 4: Implement the restart in `ConcurrentManagedAudioSession`.**
  - `Holder` gets two fields: `let restartsAudioOnActivation: Bool`, copied from the params, and
    `var needsRestart = false`.
  - `callKitDeactivatedAudioSession`: for each holder that is active, has requested the session and is not a
    call, if `restartsAudioOnActivation` is set, set `needsRestart = true`; otherwise call `deactivateHolder` as
    today.
  - `updatePass`'s admission loop skips holders with `needsRestart`, so they are not deactivated while they wait.
  - `deactivateHolder` clears `needsRestart`.
  - At the end of `updatePass`, and in `callKitActivatedAudioSession` after it sets the flag, restart the marked
    holders when `self.activeCall == nil || self.callKitAudioSessionIsActive`. For each marked holder that is
    still in `holders`, in order:
    1. clear `needsRestart`;
    2. set `hasRequestedSession = false`;
    3. log the restart line;
    4. call `holder.manualActivate(control)`.

    The client's own `setupAndActivate` / `activate` then writes the configuration and activates the session
    through `applySession`. Under a live CallKit session, `applySession` already takes the "joins CallKit's
    session unchanged" path.

- [ ] **Step 5: Run the tests and confirm they pass.** Run `zsh /tmp/asm-rebase.QeO1/test-audio.sh`. Expected:
  `MAKE EXIT: 0`, and in `test.log` `Executed N tests, with 0 failures`, where N = 54 + 5 = 59.

- [ ] **Step 6: Commit.** Add the three files and commit with the message
  `feat(audio): the concurrent session restarts opted-in players after CallKit's deactivation instead of pausing them`.

### Task 2: `ChunkMediaPlayerV2` opts in and re-applies its rate on activation

**Files:**
- Modify: `submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift`: the `push(params:)` in
  `updateInternalState` (around line 377) and its `setupAndActivate` completion.

**Interfaces:**
- Consumes: `ManagedAudioSessionClientParams(restartsAudioOnActivation:)` from Task 1.

- [ ] **Step 1: Opt in.** Pass `restartsAudioOnActivation: true` in the `ManagedAudioSessionClientParams`.

- [ ] **Step 2: Re-apply the rate on activation.**
  - In the `setupAndActivate` completion, before `self.updateInternalState()`, log the synchronizer's real rate:
    `Logger.shared.log("ChunkMediaPlayerV2", "audio session activated, synchronizer rate \(self.renderSynchronizer.rate), cached \(self.renderSynchronizerRate)")`.
  - Then invalidate the cached `renderSynchronizerRate`, so the next `updateInternalState` calls
    `renderSynchronizer.setRate` with the effective rate even when it equals the old cached value. Use any value
    `!=` every real rate; `-1.0` is fine.
  - Nothing else changes. The effective rate is still `0` when the player is paused or buffering.

- [ ] **Step 3: Build.** Run the full debug build (`Make.py build --continueOnError … debug_sim_arm64`, through a
  script as in Global Constraints). Expected: `MAKE EXIT: 0`.

- [ ] **Step 4: Commit.** Commit `ChunkMediaPlayerV2.swift` with the message
  `feat(media): ChunkMediaPlayerV2 restarts its audio when its session is handed back`.

### Task 3: `MediaPlayerAudioRenderer` opts in and restarts its graph on re-activation

**Files:**
- Modify: `submodules/MediaPlayer/Sources/MediaPlayerAudioRenderer.swift`: the `.manager` push (around line 441),
  its `deactivate` closure, and `audioSessionAcquired()` (around line 661).

**Interfaces:**
- Consumes: the closure-API `push(…restartsAudioOnActivation:…)` from Task 1.

- [ ] **Step 1: Opt in.** Pass `restartsAudioOnActivation: true` to `manager.push(…)`.

- [ ] **Step 2: Restart a stopped graph, but not one kept running on purpose.**
  - Add `private var keptRenderingThroughTemporaryDeactivation = false`.
  - In the `deactivate` closure, set it to `temporary`.
  - In `audioSessionAcquired()`, after `startAudioUnit()`:
    - if the graph exists, `AUGraphIsRunning` reports it running, and the flag is `false`, call `AUGraphStop`
      before the existing `AUGraphStart`;
    - in every case, clear the flag.
  - Keep the existing `closeAudioUnit()` fallback when `AUGraphStart` fails.

- [ ] **Step 3: Build.** Run the full debug build as in Task 2. Expected: `MAKE EXIT: 0`.

- [ ] **Step 4: Commit.** Commit `MediaPlayerAudioRenderer.swift` with the message
  `feat(media): the audio renderer restarts its graph when its session is handed back`.

### Task 4: Device verification and docs

**Files:**
- Modify: `docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md`. In "Open items", replace the
  bullet that begins "A player admitted under a CallKit call…" with what this change does.
- Modify: `docs/superpowers/specs/2026-11-23-audio-restart-after-callkit-design.md`: the status and the device
  results.
- Modify: `submodules/TelegramAudio/CLAUDE.md`: one bullet saying that CallKit's deactivation re-runs opted-in
  holders' activation, and that `restartsAudioOnActivation` means the client's activation is safe to re-run.

- [ ] **Step 1: Build for the device and install on the Air** (`00008150-001671A03E40401C`):
  - run `zsh /tmp/asm-rebase.QeO1/build-device.sh`;
  - run `zsh /tmp/asm-rebase.QeO1/install-device.sh 00008150-001671A03E40401C`;
  - launch with `--console`, `-e '{"TG_LOG_TO_CONSOLE":"1"}'` and `--terminate-existing`, with the log in
    `/tmp/asm-rebase.QeO1/air-console-restart.log`.

- [ ] **Step 2: Have the user run the four device checks** (the switch is on): hang up a CallKit call while each
  of these plays: a video, a voice message, music. Then pause a video during a call and hang up. Expected:
  - the first three keep playing, and the log shows `ConcurrentManagedAudioSession restart <id> after CallKit`;
  - the paused video stays paused;
  - the video player's log line records the synchronizer's real rate at the restart.

- [ ] **Step 3: Write the results into the docs listed above and commit them** with the message
  `docs(audio): playback continues through a CallKit call's end; device results`.
