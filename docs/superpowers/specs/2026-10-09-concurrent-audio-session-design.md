# Concurrent audio session (`ConcurrentManagedAudioSession`)

Status: design + implementation on branch `feature/audio-session-multi` (2026-10-09); landed on master on
2026-11-25 as the default session. Debug Settings ▸ "Concurrent Audio Session [Restart App]" or the server's killswitch
`ios_killswitch_disable_concurrent_audio_session` bring back the stack at the next launch (`ConcurrentAudioSessionSwitch`,
`submodules/TelegramAudio/CLAUDE.md`). The device probe ran on 2026-11-23 (iPhone19,4, iOS 27.2.1),
with and without another app playing, and has answered every question it asks: see "Device probe" ▸
"Results".

## Problem

`ManagedAudioSessionImpl` is a stack. Exactly one holder is active; pushing a holder deactivates the
one below it (and waits for that to finish), except that a `.voiceCall` holder is never deactivated —
anything pushed on top of a call simply waits until the call is gone. So today:

- nothing plays during a call (a voice message, a video with sound, a notification sound preview all
  wait behind the call holder);
- starting playback during a voice/video-message recording stops the recording (there is a
  proximity-sensor special case in `SharedMediaPlayer` just to avoid that);
- every push bounces the previous client: a recording that mixes with other audio still
  "temporarily" deactivates in-app playback, an `.ambient` emoji sound deactivates the music player.

The goal is a second implementation of the same `ManagedAudioSession` protocol in which compatible
clients hold the session at the same time, without changing any client.

## What constrains it (facts, with sources)

`AVAudioSession` is a process-wide singleton, so "several clients at once" can only mean one session
configuration that serves all of them. The configuration changes as clients come and go, and some
changes cannot be applied to a session whose I/O is running:

1. **Deactivation stops every running I/O object in the process.** iOS 27.1 SDK header,
   `-[AVAudioSession setActive:error:]`: "When deactivating a session, the caller is required to first
   stop or pause all running I/Os … if the session has running I/Os at the time that deactivation is
   requested, the session will be deactivated" (and since iOS 26.0 it no longer even returns
   `AVAudioSessionErrorCodeIsBusy`). Any configuration change implemented as
   deactivate → reconfigure → activate therefore stops every other client.
2. **Mixing and ducking are decided at activation.** `AVAudioSessionCategoryOptionMixWithOthers`:
   "Controls whether other active audio apps will be interrupted or mixed with when your app's audio
   session goes active." `…DuckOthers`: "the other audio will be ducked for as long as the current
   session is active. You will need to deactivate your audio session when you want to restore full
   volume playback (un-duck)." So *letting another app resume* (non-mixable → mixable) has an effect
   only through a deactivation; whether *interrupting* another app (mixable → non-mixable) takes effect
   in place, or needs a re-activation, is not documented. On a device it takes effect in place (probe
   question 6).
3. **Category options are not sticky.** "If an application changes its category, it should reassert
   the options, since they are not sticky across category changes." A category change also resets
   `overrideOutputAudioPort` (observed in this codebase: `SharedCallAudioContext` init comment), and
   is a route change (`AVAudioSessionRouteChangeReasonCategoryChange`).
4. **A call's session is not ours to reshape.** The call's audio device (webrtc ADM, VPIO unit inside
   tgcalls) checks the live session against `RTCAudioSessionConfiguration` when it starts and calls
   `setCategory:` itself when they differ, which resets the speaker override
   (`SharedCallAudioContext.init`). Under CallKit the system activates/deactivates the session.
   And when *another* app hosts a call, activating `playAndRecord` fails with
   `InsufficientPriority` (same header).
5. **Voice processing ducks the app's own other audio.** WWDC23 10235 and an Apple engineer on the
   developer forums (thread 829753): VPIO ducks "other audio that is not part of the voice processing
   output … if your app has a secondary audio output stream alongside the voice processing stream …
   its volume will be significantly reduced." Whether that audio is in the echo canceller's reference
   is not documented.
6. **AVAudioEngine voice processing can only be toggled on a stopped engine** (`AVAudioIONode.h`), and
   toggling it with an input format the session does not provide raises an Objective-C exception
   (`IsFormatSampleRateAndChannelCountValid(format)`) — measured here, it kills the process.

## Clients (survey, 2026-10-09)

| Client | Type pushed | On deactivate |
|---|---|---|
| `MediaPlayerAudioRenderer` (voice/music/legacy video; AUGraph → RemoteIO) | `.playWithPossiblePortOverride` (voice), `.play(false)` (music, previews), `.ambient` (emoji sounds, `once`) | temporary: keeps rendering; else stops the graph and pauses the player |
| `ChunkMediaPlayerV2` (default video path; AVSampleBufferAudioRenderer) | `.play(false)` or `.ambient` | pauses or continues muted, ignores `temporary` |
| `PlatformVideoContent`/`SystemVideoContent` (AVPlayer) | `.play(false)` | pauses |
| `NotificationSoundSelection` (AVAudioPlayer) | `.play(true)` | stops |
| `ManagedAudioRecorder` (input-only RemoteIO; tone via a second RemoteIO) | `.record(speaker: beginWithTone, video: false, withOthers: !pauseMusic)` | stops the recording |
| Camera / media editor / round-video camera (AVCaptureSession, `usesApplicationAudioSession`) | `.record(_, video, withOthers)` | nothing — capture continues |
| Legacy bridge (`TelegramInitializeLegacyComponents`) | `.record(video: true)` / `.play(false)`, `once` | `interrupted` callback |
| `SharedCallAudioContext` (1:1 and group calls) | `.voiceCall`; streams `.play(true)` | drops the call's control, ADM told the session is inactive |
| `PresentationGroupCall` stream without shared context | `.play(false)` | `leave()` |

Paused players keep their holders. Several clients bypass the manager entirely (AVPlayers in the
story editor, WKWebViews, `AVSpeechSynthesizer`).

## Design

### Classes and the compatibility matrix

Each holder is classified by its type:

- **C** call: `.voiceCall`, `.videoCall`
- **R** recorder: `.record` (mixing if `withOthers`)
- **F** foreground player: `.play(mixWithOthers: false)`, `.playWithPossiblePortOverride`
- **M** mixable player: `.play(mixWithOthers: true)`, `.ambient`

When a holder N is pushed while an older holder O exists:

| N \ O | C | R | F | M |
|---|---|---|---|---|
| **C** | N waits | N suspends O | N suspends O | N suspends O |
| **R, mixing** | N waits | N suspends O | coexist | coexist |
| **R, not mixing** | N waits | N suspends O | N suspends O | N suspends O |
| **F** | coexist | coexist | N suspends O | coexist |
| **M** | coexist | coexist | coexist | coexist |

Rows that equal today's behaviour are kept on purpose: a call takes the session from everything and
a second call waits for the first (that ordering is what lets `SharedCallAudioContext` retire the
previous call's device after pushing the new holder, the fix for two VPIO units starting at once); a
recorder waits behind a call (pinned by `ManagedAudioSessionHolderPolicyTests`); "Pause Music While
Recording" pauses in-app playback too; a new foreground player pauses the previous one. What changes:
players coexist with calls and recorders, mixing recorders no longer bounce playback, and mixable
sounds never displace anything.

"Coexist" under a call starts only once the call's session is live: CallKit has activated it
(`callKitActivatedAudioSession`), or a call without CallKit has set it up through its control. The
call's holder exists well before that — from ringing for an incoming call, from CallKit's start
action for an outgoing one — and until then everything pushed after the call waits, as with the
stack; otherwise a voice message tapped while a call rings would play over the ringtone in a
session CallKit has not activated. Media that was playing when the call arrived is suspended by the
call's push in either case, before CallKit activates anything. A call from another app reaches us
as an interruption and deactivates every non-call holder, as with the stack.

"Suspends" is today's non-temporary deactivation; the suspended holder is re-activated when its
suspender goes, exactly as a stack holder is re-activated when the holder above it is removed.
Admission is a pure function of the ordered holder list: a holder waits if an older holder makes it
wait; it is suspended if a newer *admitted* holder suspends it. No activation runs while any
deactivation is in flight (the same gate as today).

### One configuration for the admitted set

- **A call is a fixed point.** While a call holder is admitted, the configuration is exactly the
  call's, and only the call's own controls write to `AVAudioSession`. Everyone else admitted under it
  gets its activation callback without any session write — no `setCategory`, no `setActive`, no route
  change — so the ADM never sees a session that differs from its configuration and the call's output
  override is never reset by someone else. While CallKit has the session activated nobody but a
  call writes it either — including after the call's holder is gone, because CallKit's
  `didDeactivate` can arrive later. A call (or CallKit) reconfigures the session without telling the
  manager, so after one the last configuration it wrote is not trusted and the next one is written
  even if equal. The session is released (with `clearRouteSelection`) when the last holder goes
  even if the manager never wrote it, because a call's output selection pins the preferred input
  and the override.
- Otherwise the configuration is the union of the admitted holders' needs: `playAndRecord` if any
  recorder (or a voice player that needs it), else `playback` if any player, else `ambient`; mode
  `videoRecording` if a video recorder is admitted; options are the union of each holder's options,
  restricted to those the category accepts; `mixWithOthers` only if every admitted holder mixes.
  For a single holder the union equals what `ManagedAudioSessionImpl` applies (pinned by tests over
  every type).
- Options are always re-sent in full with the category (fact 3).
- **The route has one owner**: the admitted holder of the highest class (C > R > F > M, newest wins
  a tie). Its type and output mode decide `overrideOutputAudioPort` and the preferred input, using the
  same code as `ManagedAudioSessionImpl`. Other holders' `setOutputMode` is recorded and applied when
  they become the owner.
- `headsetConnectionStatusChanged` and `availableOutputsChanged` go to every admitted holder (the
  stack delivered them to the first active one only).

### When the session is changed under running clients

- When the admitted set changes, the new configuration is applied in place (no deactivation).
- **Relaxing mixability (non-mixable → mixable) never bounces under other clients.** The one
  deactivation the stack performs on setup — `setActive(false)` before `.play(mixWithOthers: true)` /
  `.ambient` — is performed only when the holder being set up is the only admitted holder. Otherwise
  the change is applied in place and the other app stays interrupted until our session deactivates.
- **Tightening (mixable → non-mixable)** is applied in place followed by `setActive(true)`. On a device
  the in-place change alone interrupts the other app, and the re-assert then has nothing left to do
  (probe question 6). It stays as a guard.
- When the last holder goes, the session deactivates as today (1 s later, or at once after a call or a
  recording), with `notifyOthersOnDeactivation`.
- Interruptions and `dropAll` deactivate every admitted holder except calls, as today.

### Why not move everything to AVAudioEngine

It does not remove the constraint: the session is still a process singleton, so the same
category/mixing/activation rules apply to one engine as to many units — and an engine adds two of its
own: it stops on every configuration change (category change, route change) and has to be restarted,
and voice processing can only be toggled while it is stopped (fact 6), so every call start and end
would stop the one engine that also renders every player. Today the app has no live AVAudioEngine
use (`TonePlayer` is dead code); moving calls would mean replacing tgcalls' VPIO ADM (muted-speech
detection, tone mixing, the 2026-09 start/retry and activation-count fixes) with a new ADM. The one
real gain — in-app audio during a call becoming part of the voice-processing output instead of
"other audio" that VPIO ducks (fact 5) — can be had without it, by mixing that audio into the call
ADM's playout the way `AudioDeviceIOS::setTone` already mixes tones. Recorded as a follow-up.

## Device probe

Deleted on 2026-11-25, after it had answered every question below. To measure again (a new iOS version), restore
it: `git show 0f70a06175:submodules/TelegramAudio/Sources/AudioSessionProbe.swift`, and its Debug Settings row in
`DebugController.swift` at the same commit.

`AudioSessionProbe` (TelegramAudio, Debug Settings ▸ "Audio Session Probe") ran a fixed script
against live I/O — a RemoteIO output (player), an `AVAudioEngine` (player), an input-only RemoteIO
(recorder) and a VPIO unit (call) — and reports per step the API result and duration, which I/O kept
producing callbacks, the notifications received and the session state. The simulator's test host has
no audio I/O (every unit fails `AudioUnitInitialize` with -10851), so only a device run means
anything. Run it with music playing in another app. It must answer:

1. Do running RemoteIO / AVAudioEngine outputs survive an in-place `playback → playAndRecord`
   (steps 05–06) and `playAndRecord → playback` (17–18) change? Does the engine stop?
2. Can a second RemoteIO capture input while another unit renders (07)? Can VPIO start next to them
   and do all keep running (14)?
3. Mixability in place: does adding `mixWithOthers` let the other app resume (09)? Does removing it
   interrupt the other app in place (11), or only after `setActive(true)` (12)? Is the speaker
   override kept across a same-category option change (09)?
4. After a deactivation with running I/O (22) and re-activation (23), does I/O resume on its own?
5. Durations of `setCategory`/`setActive` in place (the report times every step).
6. Tightening with the other app still playing: does dropping `mixWithOthers` in place
   (`playback+mixWithOthers` → `playback`, 29) or an in-place `ambient` → `playback` (33) interrupt
   the other app, or only the `setActive(true)` that follows (30, 34)? Added after the first runs,
   because steps 11–12 cannot answer it: there the other app has been interrupted since 02.

### Results (2026-11-23, iPhone19,4, iOS 27.2.1 (24B91034))

Three runs: nothing else playing, then Spotify playing, then Spotify playing again with steps
27–35 added. Steps 01–26 gave the same I/O results in all three.

1. **RemoteIO survives every in-place change.** Player A kept its render callbacks through category,
   mode and option changes, the speaker override, and a call starting and stopping (05, 08, 09, 11,
   13, 17, 19, 21, 25). This is the path the app's players take (`MediaPlayerAudioRenderer`).
   **AVAudioEngine stops on every change that changes the route or the I/O configuration** (05, 08,
   09, 17, 19, each with `AVAudioEngineConfigurationChange`), and `start()` brings it back in 2–3 ms
   (06, 15, 18). It keeps running through a change that keeps the route (25, `playback` → `ambient`
   on the speaker). An engine whose voice processing was turned off does not start again (21: error
   `'what'`, 2003329396); a fresh engine does (21b). That is one more reason against "everything on
   AVAudioEngine".
2. **Yes.** An input-only RemoteIO captures while the output renders (07). VPIO starts next to both,
   and all of them keep their callbacks (14). Stopping VPIO and the recorder leaves the players
   running (16).
3. **Relaxing never lets the other app back in.** Spotify was interrupted at 02. Adding
   `mixWithOthers` in place (09), `setActive(true)` while active (10) and an in-place change to
   `ambient` (25) all left it interrupted. Only deactivation with `notifyOthersOnDeactivation` brought it
   back, at once (22, 26). This matches "the other app stays interrupted until our session
   deactivates" above. **The speaker override is not kept across a same-category option change** (09:
   speaker → receiver), so fact 3 holds for options as well as categories. `reapplySession` already
   re-applies the route after any configuration change. Steps 11–12 measured nothing (see 6).
4. **No.** Deactivating with I/O running succeeds (22: `ok`, no `IsBusy`). After re-activation (23)
   both players stay stalled until they are restarted (24). This confirms that the session must
   never be deactivated under admitted holders.
5. In-place `setCategory` / `setMode` / override take 232–511 ms when they change the route or the I/O
   configuration, and 8–21 ms when they do not. `setActive(true)` while active takes 0 ms. Activation
   takes 9 ms alone and 765–786 ms when it interrupts another app (02, 23). Deactivating with I/O
   running takes 575 ms. All of these calls are synchronous.
6. **Tightening in place interrupts the other app at once.** Spotify kept playing beside a mixable
   session with player A running (27, 28: `other=true`). Dropping `mixWithOthers` in place
   interrupted it (29: `other=false`, 786 ms), and so did an in-place `ambient` → `playback` (33: 776
   ms). The `setActive(true)` that follows (30, 34) took 0 ms and changed nothing, so it is
   redundant on this iOS version. Player A kept rendering through both. Like an interrupting
   activation, an interrupting category change costs about 0.8 s.

What the results change: nothing for relaxing or tightening, which behave as designed. The re-assert in
`writeConfiguration` stays as a harmless guard (0 ms). A recorder during a call is possible as far as
the device is concerned (2), so what remains for it is policy.

## Rollout

Debug Settings ▸ "Concurrent Audio Session [Restart App]" (stored in `ExperimentalUISettings`,
mirrored to `UserDefaults` because the session object is created before account settings load).
Default off: `ManagedAudioSessionImpl` stays the production implementation.

## Found on the way: the stack wedges after a synchronous deactivation

`SwiftSignalKit.Queue.async` runs inline when called on its own queue, so a client whose
`deactivate` returns `.complete()` or `.single(Void())` (camera, media editor, round-video camera,
AVPlayer gallery content, the legacy bridge) completes *inside* `start()`. `ManagedAudioSessionImpl`
stored the returned disposable afterwards, by index: the completed holder kept a stale
"deactivating" marker, and from then on `updateHolders` activated nothing until that holder was
disposed (a new player pushed after it stayed silent). With a `once` holder (the legacy bridge) the
completion removes the record first, so the index write lands on the next record, or past the end of
the array when it was the last one (an interruption during a legacy recording). Reproduced by
`SynchronousDeactivationTests.testStackSession`; fixed separately from the concurrent session.

## Open items

- In-call media mixed into the call ADM playout (puts it in the AEC reference). VPIO's ducking of it is
  reduced instead: see `2026-11-25-recording-during-calls-and-ducking-design.md`.
- A recorder during a call: done for voice messages (`recordsDuringCalls`; the call joins its session unchanged
  and mutes itself meanwhile), in `2026-11-25-recording-during-calls-and-ducking-design.md`. Video messages
  still wait.
- `ChunkMediaPlayerV2` ignores `mixWithOthers`/`playAndRecord` (survey) — independent of this work,
  but it means stories always push a non-mixable holder on the default video path.
- Classification is by type only. A livestream's `SharedCallAudioContext` (`enableMicrophone:
  false`) pushes `.play(mixWithOthers: true)` and is therefore a mixable player: a voice message
  plays next to it instead of stopping it, and its audio device sees in-place category changes made
  for that voice message. `PresentationGroupCall`'s own stream holder is `.play(false)` and is still
  ended by the next foreground player, as with the stack. If either matters, the stream should push a
  type of its own.
- A player admitted under a CallKit call plays in CallKit's session. CallKit's deactivation at the end of
  the call stops its audio. Clients that opt in (`restartsAudioOnActivation`: the video player, and the
  voice-message and music player) are not deactivated; the manager hands the session straight back and
  re-runs their activation. Others still pause. See `2026-11-23-audio-restart-after-callkit-design.md`.
