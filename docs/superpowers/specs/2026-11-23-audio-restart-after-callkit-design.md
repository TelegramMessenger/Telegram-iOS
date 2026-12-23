# Keep playing when a CallKit call ends (`ConcurrentManagedAudioSession`)

Status: implemented and device-checked on 2026-11-24 (see "Device results"). Part of the concurrent audio
session (`2026-10-09-concurrent-audio-session-design.md`), behind its Debug Settings switch.

## Why

Under the concurrent session, a video or a voice message can play during a 1:1 call (a CallKit call). When the call
ends, CallKit deactivates the audio session it activated. That is not a decision of ours, and it cannot be avoided: the
system deactivates CallKit's session at the end of every call. The deactivation stops every running audio unit in the
app (design doc fact 1). Today the session manager then treats the players as interrupted, so they pause. Measured
on the iPhone Air on 2026-11-23: the video paused at hang-up.

This is the one case where nothing should have interrupted the player. Only a technicality ends the session, and the
manager still wants it.

## Goals, non-goals, anti-goals

- **Goal.** A player admitted under a CallKit call keeps playing through the call's end. A gap of tens of
  milliseconds is acceptable. The sound moves from the earpiece to the loudspeaker, because playback without a call
  routes there.
- **Non-goals.** Nothing changes for system interruptions (another app's call, Siri, an alarm), for one player
  displacing another, for non-CallKit calls (group calls, where the end of the call is an in-place change with no
  deactivation), or for the stack session (`ManagedAudioSessionImpl`).
- **Anti-goals.**
  - No time windows.
  - Nothing resumes that the user paused.
  - No player is left "playing" against stopped audio.

## Approaches

1. **A deactivation cause.** The deactivate callback's `Bool` becomes an enum, and a "call ended" cause tells
   players to pause and resume when the session comes back. Rejected in favour of 2: the knowledge belongs to the
   manager, and the cause would make players pause and resume when they should not pause at all.
2. **The manager hands the session straight back (chosen).** It does not deactivate the players. It re-activates
   the session and re-runs their activation. Each player's activation restarts audio that the system stopped.
3. **Re-activate only, with no client involvement.** Impossible: after a deactivation, audio units do not restart on
   their own when the session is re-activated (probe step 23).

## Design

- **Opt-in.** The client parameters of `push` gain a `Bool`, `restartsAudioOnActivation` (default `false`), on both
  the closure API and `ManagedAudioSessionClientParams`. It says that re-running this client's activation while it
  is already active is safe and restarts its audio. `ManagedAudioSessionImpl` ignores it.
  - Clients that do not opt in keep today's behaviour at CallKit's deactivation: they are deactivated and pause.
  - Opting in is required, not just preferred. `SystemVideoContent` / `PlatformVideoContent` call `player.play()`
    in their activation and keep their holder while paused, so re-running it would restart a video that the user
    paused. The notification-sound preview and the legacy bridge also start playback in their activation.
- **At CallKit's deactivation** (`callKitDeactivatedAudioSession`):
  - The manager does not deactivate opted-in holders that were admitted under the call. It marks them as needing a
    restart.
  - It deactivates everyone else as today.
- **Handing the session back.** As soon as no call holder is present (at once in the order measured on the device,
  where the call's holder goes first), the manager:
  1. writes the configuration the remaining requesters need;
  2. activates the session;
  3. re-runs `manualActivate` for each marked holder;
  4. clears the marks.

  If CallKit's deactivation arrives while the call's holder is still there, the restart waits for its removal. The
  marked holders stay admitted meanwhile: the rule "admits nothing under a call until the call's session is live"
  must not deactivate them. They are silent until the restart. When calls run back to back, the next call suspends
  them (they pause), as a call suspends any media that is already playing. If CallKit activates for the next
  call before the first call's holder is gone, they restart next to the first call and are suspended once its
  holder goes.
- **Players opt in.**
  - **`ChunkMediaPlayerV2`.** On activation, if it is meant to be playing, it re-applies its synchronizer rate even
    when the cached rate already equals it. The system zeroes the rate when the session is lost, and the player
    otherwise never raises it again on its own.
  - **`MediaPlayerAudioRenderer`** (voice messages, music, emoji sounds). On activation, when its graph exists, it
    stops and restarts the graph instead of only calling `AUGraphStart`. The probe showed that stop followed by start
    restarts a unit (step 24).
  - Both players already skip playback in their activation when the user has paused, so a paused player stays paused.
- **Log.** `ConcurrentManagedAudioSession restart <id> after CallKit`. The video player also logs its synchronizer's
  real rate at that activation, which measures whether CallKit's deactivation zeroes it.

## Verification

- **Unit tests** (`ConcurrentManagedAudioSessionTests`, `RecordingAudioSessionBackend`):
  - CallKit activates, then a call and an opted-in player are admitted, the call's holder is removed and CallKit
    deactivates. The player receives no deactivation; the backend sees the playback configuration, then
    `setActive(true)`; the player's activation runs a second time.
  - The same with CallKit's deactivation arriving before the call's holder is removed: the restart happens on its
    removal.
  - A client that does not opt in is still deactivated.
- **Device** (the Air, switch on, log attached). Hang up a CallKit call while each of these plays: a video, a voice
  message, music. Each should keep playing. Then pause a video during a call and hang up: it should stay paused.

## Left to the builder

The exact names, where the marks are kept, and the log wording.

## Device results (iPhone Air, iOS 27, 2026-11-24)

Each check hangs up a CallKit call while something plays under it.

- **Voice message and music** keep playing. The renderer restarts its audio unit about 70 ms after CallKit's
  deactivation; the stop and then start takes about 70 ms, against about 1 ms for a first start.
- **A paused video** stays paused: its synchronizer rate is 0, and re-applying it keeps it at 0.
- **A playing video** keeps playing with its sound, after a short gap. The first build kept the picture going but
  lost the sound:
  - At the restart, the old `AVSampleBufferAudioRenderer` reported status 1 (rendering), no error and ready for
    more data, yet it played nothing.
  - The synchronizer's rate stayed 1.0, so CallKit's deactivation does not zero it, and re-applying it is only a
    safeguard.
  - The fix: the player replaces its audio renderer at the restart, as it does when it loses and regains the
    session.
- **Timing:** from CallKit's deactivation to the video player's restart takes about 30–40 ms. The session
  activates in 3–6 ms.

Changed from the design above, after review:
- A holder waiting for its restart is exempt from admission only while it waits for the call's session. A newer
  call, foreground player or recorder suspends it as it would anyone, and only admitted holders are restarted.
- In back-to-back calls the next call pauses the player, as a call pauses any media that is already playing.
- A restart whose session activation fails deactivates the holder, so it pauses as it did before restarts
  existed.
