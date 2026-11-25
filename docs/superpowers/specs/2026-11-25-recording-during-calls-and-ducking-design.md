# Voice messages during calls, and less ducking during calls (`ConcurrentManagedAudioSession`)

Status: implemented 2026-11-25; the group-call voice message and the ducking property were checked on a device
(see "Device results"). Part of the concurrent audio session (`2026-10-09-concurrent-audio-session-design.md`).
Both changes apply only under the concurrent session, the default since it landed; with the stack (Debug Settings ▸
"Concurrent Audio Session [Restart App]" off, or the server's killswitch on), nothing changes.

## Why

The concurrent session's open items were these two (parent design, "Open items"):
- **A recorder during a call still waits.** The device probe showed that an input-only RemoteIO captures next to the
  call's Voice-Processing I/O unit and neither stops (probe step 14). So what was left was policy.
- **Media played during a call is ducked a lot.** The call's VPIO unit ducks every other audio the app plays, and on
  the Duo the user heard it (2026-11-23).

## Goals, non-goals, anti-goals

- **Goals.**
  - A voice message can be recorded during a 1:1 or group call. While it records, the call's microphone is muted, so
    the other side does not hear the dictation.
  - Media played during a call is ducked less, and only while someone in the call speaks.
- **Non-goals.**
  - Video messages during a call: they keep waiting until the call ends (user's decision). They need the camera,
    which a video call may use, and their capture may reconfigure the session under the call.
  - Mixing in-call media into the call's own audio output (the larger alternative to the ducking change).
- **Anti-goals.**
  - Any change with the switch off.
  - The call's audio setup changing because of a recorder: the call stays the fixed point and the route owner.
  - Unmuting a call that the user muted, or that an admin muted in a group call.

## Approaches

**Recording.**
1. **The session reports "a recorder is running during a call", and the calls mute themselves (chosen).**
2. **The chat's recording screen mutes the call.** Rejected: the screen does not know whether the recorder got the
   session or is only waiting (switch off, a video message). It would also have to repeat the switch check. The
   session knows exactly.

**Ducking.**
1. **Apple's ducking control on the call's VPIO unit (chosen):** `kAUVoiceIOProperty_OtherAudioDuckingConfiguration`,
   iOS 17+.
2. **Mixing in-call media into the call's audio device's playout, as tones are mixed.** Rejected for now: a much larger
   change to the call's audio device. It stays the parent design's open item.

## Design

### A. Voice messages during a call

- **Opt-in (builder's call, made in review of the code).** A voice message cannot be told from a video message by its
  type: `voiceMessageRecording` and the video-message camera both push `.record(…, video: false, …)`. So a client
  says it may record during calls with a new flag, `recordsDuringCalls` (on `ManagedAudioSessionClientParams` and
  both closure-API `push` overloads, default `false`), as with `restartsAudioOnActivation`. `ManagedAudioRecorder`
  (voice messages) passes `true`. Nobody else does.
- **Policy.** A recorder that records during calls coexists with a call, instead of waiting for it. A recorder without
  the flag waits as before. A call that arrives while recording still suspends the recorder.
  `ManagedAudioSessionImpl` ignores the flag.
- **The session under the call.** The recorder joins the call's session unchanged, as players do: no session write,
  and the call keeps the route.
- **Signal.** `ManagedAudioSession.isRecordingDuringCall() -> Signal<Bool, NoError>` is true while an active call
  holder and an active recorder that has asked for the session are both admitted. The protocol's default
  implementation returns `.single(false)`, which the stack session and the test doubles use.
- **Muting.**
  - `PresentationCall` (a 1:1 call, including one moved to a conference) and `PresentationGroupCall` subscribe to the
    signal while they hold the session.
  - When it turns true and the call is not muted, the call mutes itself and remembers that it did.
  - When it turns false, the call unmutes only if it muted itself and nobody has changed the mute since. A user's or
    the UI's mute call clears the memory. In a group call an admin's mute is respected: `setIsMuted` already refuses
    to unmute when the user cannot unmute.

### B. Less ducking during calls

- tgcalls' `VoiceProcessingAudioUnit`, used by every call path (1:1 v2 instances and group calls), sets
  `kAUVoiceIOProperty_OtherAudioDuckingConfiguration` = {advanced ducking on, `kAUVoiceIOOtherAudioDuckingLevelMin`} when
  it initializes the unit. It does so on iOS 17+ and only when a process-wide flag is set.
  - Advanced ducking ducks other audio only while there is voice activity in the call.
  - The minimum level ducks least.
- **The flag.** tgcalls exposes a setter. The `TgVoipWebrtc` Objective-C API and then `TelegramVoip` forward it. The app
  sets it at launch from the switch, where the switch is read (`MediaManager`).
- **tgcalls is its own repository.** The change is a commit there plus a gitlink bump here. The tgcalls commit has to be
  pushed before this branch lands on a shared master, or every other checkout fails to update its submodule.

## Verification

- **Unit tests.**
  - Policy (host): a recorder that records during calls coexists with a call; one without the flag still waits; a call
    still suspends a recorder.
  - Session: such a recorder is admitted under a call with no session write; `isRecordingDuringCall` turns true and
    false; a video-message-style recorder still waits; the stack session reports false.
  - Calls: the mute and restore rules, if `TelegramCallsUITests` can host them.
- **Device, switch on.**
  - Record a voice message during a 1:1 call and during a group call: the other side does not hear you, the message
    records clearly, and the mute is restored afterwards. Muting yourself before recording leaves you muted after.
  - Play a video during a call, with someone else in the call: it is ducked less. On loudspeaker, check whether they
    hear the video.

## Left to the builder

The exact names of the policy helpers, where the mute memory lives, and the log wording.

## The chat's gates (found on the device and in review)

The audio session's policy was not the only block. The chat has two gates of its own before a recording reaches the
session:

- **During any group call**, the input panel disables the record button (`ChatTextInputPanelNode`,
  `interfaceState.hasActiveGroupCall`). A touch shows "You can't record voice and video messages during a voice chat".
- **During a 1:1 call**, the press handler was meant to refuse with "Call in Progress" (`ChatControllerLoadDisplayNode`,
  `sharedContext.hasOngoingCall`). That gate is dead: the flag's three setters in `SharedAccountContext` have been
  inside a comment block since 3e74304640 (2025-02-06), so it is always false. On master a recording during a 1:1 call
  is not refused; its session waits behind the call.

Under the concurrent session (`ManagedAudioSession.admitsVoiceMessagesDuringCalls`, true only for it, and reflecting
the session actually running, not the switch) the rule is `MediaRecordingDuringCall.swift` in `ChatTextInputPanelNode`:
- **The record button stays enabled during a group call, in both modes.** A disabled button turns every touch into the
  refusal, so a short tap could no longer switch from video back to voice (found on the device).
- **A voice message records during any call.**
- **A video message is refused at the press**, with its own text, before any access prompt:
  - a group call: a tooltip over the button, "You can't record video messages during a voice chat" (or "a live
    stream"), shown directly rather than through `displayRestrictedInfo`, which reports the chat's bans first;
  - a 1:1 call, read from the call manager (`currentCallSignal`), not from the dead flag: the "Call in Progress"
    alert, "Please end your call before recording a video message". Without it the round-video camera screen opened
    and stayed black, its session waiting behind the call (found in review).

**With the production stack nothing changes**: the button is disabled during a group call with the old tooltip, the
press handler asks only the dead flag, and it does not refuse for a group call. The flag is not revived: it also drives
preloading and raise-to-listen, and reviving it would change the production stack.

## Device results (iPhone Air, 2026-11-25, switch on)

- **Group call, a voice message.**
  - The recorder was admitted next to the call, joined its session unchanged, and `isRecordingDuringCall` went true,
    then false (`ConcurrentManagedAudioSession recording during call true/false` in the log).
  - The other participant did not hear the dictation.
  - The message played back clearly.
  - The microphone was unmuted again afterwards.
- **1:1 call, a voice message.** Recorded and sent as in a group call. (At the time the 1:1 gate was dead, so this
  went through unchecked; the call-manager gate admits it the same way.)
- **Muted before recording.** The call stayed muted after the recording: only what the recording changed is restored.
- **Video mode during a call.** A short tap switches to video and back; holding in video mode is refused with the
  video-only text, and no recorder is pushed.
- **Ducking.** The call's VPIO unit logged `Other audio ducking: advanced, minimum level` at every call. The property
  is set without error, and the line reaches a console log (`TG_LOG_TO_CONSOLE`). By ear, media played during a call
  is ducked noticeably less (the user's judgement, no A/B measurement).
- **Media on loudspeaker during a call.** The other side hears it as expected.
- **After the review fixes (71b5738f2c).** In a 1:1 call, holding in video mode shows the "Call in Progress" alert
  for a video message and opens no camera; a voice message records with the call muted. In a group call a short
  tap switches modes, video is refused with its own tooltip, and a voice message records.
