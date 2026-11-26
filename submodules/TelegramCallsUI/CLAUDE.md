# TelegramCallsUI — agent notes

## Screen sharing

### Who captures

- **In-app, ScreenCaptureKit**: iOS 27+, built for a device, killswitch on and screen capture allowed
  (`SCContentSharingPicker.isAvailable`, false under Screen Time/MDM restrictions). Killswitch: app-config
  `ios_screencast_capturekit`, a number; absent or non-zero = on, `0` = off. `ScreencastCaptureKit.isEnabled
  (appConfiguration:)` is read once, when a call is created (app-config reads are expensive); the result is
  `usesScreenCaptureKit` on `PresentationGroupCallImpl`, `PresentationCallImpl` and `VideoChatCall`.
- **Otherwise the ReplayKit broadcast extension** (`Telegram/BroadcastUpload`): frames and audio through the
  shared buffer (`IpcScreencastFrameSource`), into the app's screencast instance; or, for group calls with
  `ios_use_inprocess_screencast` non-zero, the extension runs the instance itself (`ScreencastEmbeddedIPCContext`).
  The SCK path always runs the app's instance and writes `legacy` to `broadcast-coordination-type-v2`.
- **Entry points**: the video chat menu row (`VoiceChatShareScreenContextItem`) and the camera preview's screen tab
  (`VoiceChatCameraPreviewController`, used by `VideoChatScreen` and the private call's `CallControllerNodeV2`).
  Given `presentCaptureKitPicker` they call the call's `presentScreencastCaptureKitPicker()`; without it they keep the
  invisible `RPSystemBroadcastPickerView` over the control. In a private call the video button stops a share through
  `PresentationCallImpl.disableScreencast()` (`disableVideo()` does nothing while sharing: there is no camera capturer).

### ScreenCaptureKit is device-only

The framework is in the iPhoneOS SDK and in neither the simulator SDK nor its runtimes. Every use is inside
`#if canImport(ScreenCaptureKit)` and `@available(iOS 27.0, *)` (`Sources/Screencast/ScreenCaptureKitScreencastSource.swift`,
`@_weakLinked import`); everything else goes through the `ScreencastCaptureKit` facade, which compiles everywhere. It is
linked weakly and for devices only: `linkopts` in `BUILD`, a `select` on `@build_bazel_apple_support//constraints:simulator`
(`-weak_framework` fails to link against an SDK that lacks the framework). So:

- `debug_sim_arm64` compiles none of the capture; the compile check is a device build (`--configuration=debug_arm64`),
  and behaviour can only be checked on a device.
- Check the link: `otool -l` on `Payload/Telegram.app/Frameworks/TelegramUIFramework.framework/TelegramUIFramework`
  from the device `.ipa` shows ScreenCaptureKit under `LC_LOAD_WEAK_DYLIB` and never `LC_LOAD_DYLIB` (a strong load
  would stop iOS 15–26 from launching the app); the simulator binary references it not at all.
- `UIBackgroundModes` contains `screen-capture` (generated in `Telegram/BUILD`; `Telegram/Telegram-iOS/Info.plist` is
  the Xcode project's copy). Without it iOS stops the stream when the app goes to the background
  (`SCStreamErrorDomain` -3824, missing background mode). Whether App Store Connect accepts the value is checked with
  a TestFlight upload.

### Frame sources, ownership, one producer

- `ScreencastFrameSource` (`Sources/Screencast/ScreencastFrameSource.swift`): `isActive`, and a current sink compared by
  identity (`attach` / `detach` / `stop`; a call that is not the current sink cannot end the share). The group and
  conference screencast instance (`ScreencastInProcessIPCContext`) and the private call take one.
- On the SCK path a call's source is a `ScreencastSourceArbiter` of its capture handle and the extension's buffer. The
  first to become active wins and a later one is stopped, so `addExternalAudioData` never has two producers (that
  garbles the audio). A loser whose stop did nothing (it became active while the arbiter held no source, or it kept
  sharing) is stopped again whenever the arbiter takes the sources again, and takes over when the winner ends, so a
  running share never goes without a consumer. Tests: `Tests/ScreencastSourceArbiterTests.swift`.
- The capture is one per process (the picker is a singleton): `ScreenCaptureKitScreencastSource`. Each call gets its
  own handle, `ScreenCaptureKitScreencastClient` from `ScreencastCaptureKit.makeSource()`, because every call attaches
  as soon as it exists, a ringing one included. **A share belongs to the handle that presented the picker**: only its
  `isActive` turns true, only its sink gets frames and audio, and another call's stop or detach leaves it alone. The
  owner detaching ends the share, unless it handed it over first: a private call moving to the conference it was
  upgraded to calls `handOverShare(to:)` with the conference's handle (`resetAsMovedToConference`). The rules are
  `ScreencastShareOwnership` (simulator-testable; `Tests/ScreencastShareOwnershipTests.swift`). A group call that
  becomes the owner before it has call info requests its screencast at its first `.established`.
- An arbiter whose sink detaches lets go of its sources at once (and takes them again on the next attach), so ending
  a share never waits for an object to be freed.
- Ending a share: Telegram's stop (group `disableScreencast()` → the context → `source.stop`; private
  `disableScreencast()`); the system's stop (`stream(_:didStopWithError:)` → `isActive` false → the call's disable
  path); the call ending (group leave → `ScreencastIPCContext.invalidate()`; private termination → stop and detach).
  The private call does **not** stop its source when the source ended the share itself (`disableScreencast(reset:
  false)`): the extension honours a stop for its context for 10 s and would end a broadcast restarted within them.

### Video and audio from the capture

- `ScreencastFramePacer` / `ScreencastFrameScheduler`: at most 60 frames/s (a frame is accepted once 0.75 of the
  interval has passed, so 120 Hz gives 60 and a jittery 60 Hz keeps every frame), nothing while the capturer still
  converts the previous frame (`injectSampleBuffer`'s completion; a frame in flight for over 1 s stops holding the
  next one back, and only the latest frame's completion clears the mark: `ScreencastFrameInFlight`). A frame held back goes out only once the stream has been quiet for 50 ms (the last image of a
  scroll), never between fresh frames, which would stutter; and the latest image goes out again every 0.5 s while
  the screen is still (ScreenCaptureKit sends no image then, and a viewer who joins needs one). One clock: arrival
  time. Only `complete`/`started` frames carry an image (`ScreencastFrameStatus`); rotation from
  `SCStreamFrameInfo.videoOrientation`. Samples of any stream but the current one are dropped (a replaced stream
  delivers until its stop completes). Tests: `Tests/ScreencastFramePacerTests.swift`,
  `Tests/ScreencastFrameSchedulerTests.swift`.
- Capture size: the content rect at the display's pixel scale, rounded down to a multiple of 4
  (`ScreencastCaptureSize`). The capturer trims every frame to a multiple of 4 and, when that changes the size, copies
  and rescales the whole frame on the CPU first (`CustomExternalCapturer passPixelBuffer`).
- Audio: `capturesAudio`, 48 kHz, mono, `excludesCurrentProcessAudio` (no echo of the call's own playback), converted
  by `ScreencastAudioConverter` (`submodules/TelegramVoip`, shared with the extension) to 48 kHz mono s16 for any linear
  PCM, keeping the resampler's state across buffers; several channels are mixed to their mean (without the mix map
  AudioConverter keeps the first channel alone). Tests: `Tests/ScreencastAudioConverterTests.swift`. Private calls carry no app audio: no V2 engine implements external
  audio (`addExternalAudioSamples`).
- Log lines (`[Screencast] CaptureKit: …`): the first frame's pixel format and size, frames delivered per 5 s, every
  stop with its error code.

### Encoding (tgcalls)

- Group and conference screencast instance fed by the in-app capture only (`.screencastInApp` →
  `GroupInstanceDescriptor::iosInAppScreencast`, set by `ScreencastInProcessIPCContext(capturesInApp: true)`): VideoToolbox
  H264 (`DarwinInterface::makeVideoEncoderFactory` with `preferHardwareEncoding` for a screencast) advertised at level
  5.2 only (`TGRTCDefaultVideoEncoderFactory`, `highestH264Level`), up to 60 fps on every layer, the top or only layer at
  2 Mbit/s, the total at 2 Mbit/s + 32 kbit/s for audio (`tgcalls/group/ScreencastSendParameters.{h,cpp}`, host test
  `//submodules/TgVoipWebrtc:screencast_send_parameters_test`).
- **The screen is encoded as video, not as screen content, at sizes picked by pixels.** WebRTC already treats the group
  screencast as realtime video on iOS (`is_screencast` is not set there: frame rate kept, resolution adapted). A phone's
  screen is 2.5 to 5.7 Mpx (an unfolded iPhone Duo delivers 2007x2853), so:
  - the in-app capture hands frames over at **at most 1 Mpx** (`ScreencastCaptureSize.encodedSize`, sides multiples of
    4, scaled on the GPU with `VTPixelTransferSession` in `ScreenCaptureKitScreencastSource`): about the camera's bits
    per pixel at the 2 Mbit/s cap and 60 fps. No size is requested from ScreenCaptureKit: the picker filter's content rect does
    not describe the delivered frames (1280x720 at scale 3 for that 2007x2853 screen).
  - the group engine sizes its layers from the source's frame size (`iosScreencastLayerParameters(layerCount, width,
    height)`, rechecked every second for folding and rotation): top at most 1 Mpx, low layer 240p (240 lines on the
    short side), a middle layer 480p; never upscaled.
  - VideoToolbox's rate control is trusted (`CustomObjCVideoEncoderFactory`'s `trustsRateController`, reported as
    `has_trusted_rate_controller`), so WebRTC's frame dropper stays off for the in-app group screencast. A ReplayKit screencast (iOS 15–26, or the killswitch
  off), in-process or in the extension, encodes as before: software H264, the old caps.
  - **Never set `kVTCompressionPropertyKey_DataRateLimits` on a screen capture's encoder.** With any data rate limit
    (1.5× to 20× the average, 0.25 to 4 s windows) VideoToolbox's hardware H264 encoder starves itself: on the phone
    the top layer got 0.1–0.55 Mbit/s of a 2.6 Mbit/s target at QP 44–51 while the screen moved, which viewers saw as
    a smeared picture at a few frames per second. Without one it tracks the target. The screencast factory therefore
    builds `TGRTCVideoEncoderH264` with `screenContent` (`TGRTCDefaultVideoEncoderFactory ...screenContent:true`): no
    data rate limits, and `kVTCompressionPropertyKey_MinAllowedFrameQP` 20, without which a still screen keeps
    spending 0.8–1.7 Mbit/s refining an unchanged image. Logged as `TGRTCVideoEncoderH264: screen content, no data
    rate limits, minimum frame QP 20`. Measure a change on a Mac first: VideoToolbox's hardware encoder behaves the
    same there (a harness feeding scrolling text at 836x1192 and 60 fps with the encoder's session properties).
    Camera encoders (private calls, a private call's screen share on the camera transceiver) still set the limits.
- **Periodic bandwidth probes.** A still screen sends well below its estimate, and WebRTC probes only at start-up
  for content that is not marked as screen: a start-up probe that failed (seen on the Duo: replies bunched into 1 ms,
  "receive/send ratio too high") or one delay spike left the estimate near 0.5 Mbit/s for the whole share, and the
  next scroll got 0.1–0.4 Mbit/s. Both engines turn on `cricket::MediaConfig::video.periodic_alr_bandwidth_probing`
  for in-app share connections (a probe at twice the estimate every 5 s while the share is application-limited,
  15 ms / 4-6 KB, to the server only); the reference engine skips them within 10% of the cap
  (`iosScreencastFieldTrial`, its own field trials), the custom engine's field trials being the process's. The flag
  also lowers WebRTC's padding from what keeps the top layer allocated to the lowest layer's minimum.
  `//submodules/TgVoipWebrtc:screencast_probing_test` drives WebRTC's `ProbeController` with both.
- **Engines.** An in-app share's connection runs the engine of the call's main connection
  (`GroupCallEngineSelection`: the reference engine by default; the `ios_calls_group_custom_impl` killswitch or Debug
  Settings ▸ "Group calls: custom engine" go back to custom; stream-audio calls always custom). A share fed by the
  ReplayKit broadcast alone, and the extension's own instance, stay on the custom engine. Both group engines encode
  the in-app capture the same way, take its app audio
  (`addExternalAudioSamples` into a `FakeAudioDeviceModule`, `group/GroupExternalAudio.{h,cpp}`; the ObjC wrapper
  leaves the audio device hooks unset for every screencast so the engines reach it), and log `Screencast send
  parameters …` (`GroupRef: …` on the reference engine).
- **Debug: screen share as camera.** Debug Settings ▸ "Group calls: screen share as camera" (read when the call
  creates its engine; selects the reference engine): an in-app share goes out as the main connection's camera video
  (`.genericInAppScreenCapture`, the screencast's encoding) and no share connection is joined; app audio is not sent.
  Viewers then get the share the way they get a camera, which separates the server's handling of share connections
  from everything else. Stopping the share stops the capture and turns the video off
  (`PresentationGroupCallImpl.disableScreencast`).
  The vendored `UIDevice+H264Profile` table answers High 4.1 for recent iPhones, which caps the encoder near 20 fps at
  screen size; that is why the screencast factory advertises 5.2 itself. H264 is used when the SFU offers it, and the
  chosen codec is logged (`Screencast video codec: …`). Camera video is unchanged.
- **AV1 screen sharing** (either engine; with "screen share as camera" the screen stays H264): with Debug Settings ▸ "Group calls: AV1 screen sharing"
  (`groupCallAv1ScreenSharing`, read into `GroupCallEngineSelection.allowsAv1ScreenSharing` when the call creates its
  engine) the in-app share's context gets `allowAv1ScreencastSending` (`shareAllowsAv1Sending`: the in-app capture
  only). The share then sends both of its layers in software AV1 (WebRTC's AV1 simulcast, three temporal layers each,
  at most 30 fps) if the SFU lists AV1 in its join response, and in H264 if not; never AV1 on a chip before A18/M4 or
  in an encrypted call. Until the server maps the AV1 Dependency Descriptor the production bridge forwards only the low
  layer, so the switch stays off for real calls until then. The decision and its reason are logged as `GroupAv1: …`. Every client of
  this build receives AV1 (both engines). The rules: tgcalls `CLAUDE.md`, "AV1 in group calls".
- Private calls, iOS only (`kIosPrivateCallScreencast`; tgcalls is shared with Desktop and Android): every engine
  sends a capture flagged `isScreenCapture` (the iOS custom capturer always is). `InstanceV2Impl` (7/8/9/12/13) uses
  its screencast channel, H264 first, its `profile-level-id` raised to level 5.2 (`iosScreencastH264ProfileLevelId`;
  the device table's High 4.1 would cap the encoder near 19 fps at screen size); `InstanceV2ReferenceImpl` (10/11),
  `InstanceV2CompatImpl` (14) and the 18/19 host (`CallCoreHost`; `ReferenceCallCore` is never edited) send it on the
  camera's transceiver with the screencast encoding. Everywhere it is encoded as video, at the size the app hands over
  (at most 1 Mpx from the in-app capture), and on 13.0.0 without `is_screencast` or keep-resolution (the PeerConnection
  engines' source never reports a screencast). CLI check: `tgcalls_cli --mode p2p --version V --duration 10
  --video --video-screencast` must show frames both ways for every version. An inline-conference private call sends
  the screen as the conference's camera video (`PresentationCallImpl.requestScreencast`).

## Group call captions (the UI only)

Ported on 2026-11-24 from the research branch `worktree-group-call-captions` (231c843cec): its caption UI, none of its
recognisers (Apple, Soniox, Nemotron, Whisper, T-one) or its WebRTC audio tap. Captions on tinyasr would follow the
speech guide's §7.3 (`docs/superpowers/specs/2026-11-17-speech-on-device-guide.md`).

- **What shows:** `VideoChatCaptionsComponent`, a glass block above the call's buttons and below the in-call
  messages, which float above it: one stream of caption text (no speaker names), the settled text at full strength
  and the volatile tail dimmed, at most 3 lines (older ones leave through the top under a fade), a paragraph per line;
  or one status line (downloading, a failed download, choose a language, unavailable). The More menu adds "Captions"
  (on/off) and "Captions language" (a pushed list with a check mark; "(download)" on what isn't installed).
- **What decides it:** `GroupCallCaptionsController` (`TelegramCallsUITests`, `Tests/GroupCallCaptionsControllerTests.swift`):
  runs a session only while captions are on, the call screen is visible, the app is active, the call is available and
  the language installed; downloads a picked language first and keeps the previous one when that fails. Everything
  about the recogniser comes through its `Environment` (sessions, languages, downloads, availability, persistence).
- **What drives it today:** nothing real, and there is no switch for it. A debug build launched with
  `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1` gives each group call screen a controller on
  `GroupCallCaptionsController.scripted`:
  - sentences are typed in a word at a time (English, Russian);
  - English is installed;
  - Russian "downloads" for 2 s;
  - German's download fails.

  On the simulator: `SIMCTL_CHILD_TG_GROUP_CALL_CAPTIONS_SCRIPTED=1 xcrun simctl launch <udid> ph.telegra.Telegraph`.
  On a phone: `xcrun devicectl device process launch --device <udid> -e '{"TG_GROUP_CALL_CAPTIONS_SCRIPTED":"1"}'
  ph.telegra.Telegraph`. Without it, or in a release build, no group call screen has captions.

  A real recogniser replaces that environment. The on/off and the language are stored (`groupCallCaptionsEnabled`,
  `groupCallCaptionsLocale`). Seeing it needs a group call.

## Opus DRED (group calls)

Every connection `PresentationGroupCall` runs on a group engine (voice chats, conference calls, RTC live streams; not
the screen share's) sends 1 s of Opus DRED in each audio packet at a fixed 40 kbit/s without in-band FEC, and rebuilds
lost audio from incoming DRED. `GroupCallDredSettings` reads it when the call creates its engine
(`Tests/GroupCallDredSettingsTests.swift`):

- `group_call_dred_loss`: **on by default** (absent or `true`: libopus told a fixed 25% loss); `false` or 0 turns
  senders off (and back to `voice_chat_send_bitrate`); another number is that loss figure; another type counts as
  absent.
- `ios_killswitch_disable_group_call_dred_receive` (non-zero or `true`): listeners ignore DRED and keep NetEq's own
  concealment.
- **The neural weights are downloaded** (`OpusDredWeightsLoader`, `Tests/OpusDredWeightsLoaderTests.swift`):
  libopus is built without them, and the server lists them in `messages.getVoipModels`, asked with version 1
  (`OpusDredWeightsLoader.voipModelsVersion`): the blob `//third-party/opus:opus_dnn_weights` (1,998,208 bytes). Each
  download asks for the list again and takes the first record whose document has the pinned size (`weightsDocument`),
  fetched as a standalone file (the list's file reference is fresh). They are kept in Application
  Support/OpusDredWeights (outside the media cache, as the speech-to-text models) and used only when their size and
  sha256 match the pin (`Expected.opus161`: a new Opus release means a new pin).
  - A call that needs them (DRED on either way, not an RTMP stream) settles them when it is created: cached, at once;
    otherwise the download starts and the call's engine waits for it at most 4 s (`dredWeightsJoinPending` in
    `PresentationGroupCall.updateSessionState`). After 4 s, or at once when the download fails, the call starts
    without DRED and the download goes on; the next call has them. One download at a time, shared by every call; a
    failed or refused one is started again by the next call.
  - **Only one call per session waits in vain**: once a call has waited the whole 4 s (the download hangs), later
    calls start at once without DRED, starting a new download when none runs, until one lands.
  - The call log: `Opus DRED weights: not cached, downloading (the call waits at most 4 s)`; what the server listed,
    `Opus DRED weights: messages.getVoipModels(1) lists N: [v<version> <file name> <mime type> <size> bytes, …]` (or
    `… failed: <code> <text>`, or `no record of 1998208 bytes`); the loader's outcome,
    `downloaded and kept, 1998208 bytes`, `downloaded N bytes that are not the pinned weights, refused` or `the
    download failed`; then `the call starts with them` or `not here (failed, refused or over 4 s), the call starts
    without DRED`. The `Opus DRED: …` line ends with `weights: 1998208 bytes` or `none`.
- Testing: Debug Settings ▸ "Group calls: DRED loss" (Server, Off, 5/10/15/20/25%; every build) replaces the server's
  figure for the next call. With FEC off, DRED's share of the 40 kbit/s grows with the figure up to 25% and not beyond
  (libopus `compute_dred_bitrate`; above 25% only the main codec's loss hardening changes); in a debug build `TG_GROUP_CALL_DRED_LOSS=<percent>` in the launch environment wins over
  both (0: off). The call log's `Opus DRED: send …` line names the server value and the override.

The engine side, the WebRTC patch and the quality report: tgcalls `group/GroupOpusDred.h`, the design
`docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`.

## Opus DRED (1:1 calls)

Call versions 10.0.0 and 11.0.0 (`InstanceV2ReferenceImpl`) send and receive DRED in libopus's adaptive mode: the
encoder gets 1 s of DRED and the weights, and libopus plans DRED from the loss WebRTC hears from the peer (none at 0%;
with 20% reported it starts after ~4 s and reaches ~300 ms after 20 s). Audio then floats between 48 and 64 kbit/s with
the bandwidth estimate instead of a fixed 32 × 1024; random loss holds the estimate at its floor, so lossy calls run at
48. Other versions ignore all of it. Design: `docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md`.

- **Switch:** `audio_dred` in the call's JSON parameters (`phoneCall.custom_parameters`): absent or `true` on, `false`
  off; only a JSON boolean counts. `CallDredSettings` (`Tests/CallDredSettingsTests.swift`).
- **Debug Settings ▸ "Calls: DRED"** (Server, On, Off; `ExperimentalUISettings.callDredOverride`, every build): written
  into the parameters the engine gets (`CallDredSettings.customParameters`), for the next call. Each side decides for
  itself; DRED on one side only is fine (the other ignores the extension).
- **Weights, no wait:** when the call goes active, `PresentationCall` takes `OpusDredWeightsLoader.shared.cachedWeights()`;
  without them the call starts without DRED and `prefetch` downloads them for the next call (the same pinned blob and
  cache as group calls).
- **Logs:** the app log `Opus DRED (1:1): server audio_dred true|false|absent, override on|off|none, weights N
  bytes|none`; the call log `InstanceV2ReferenceImpl: Opus DRED on, weights 1998208 bytes, audio 48000-64000 bps (caller)`
  (or `off (audio_dred false)`, `off, no weights`), the encoder's `Opus encoder with DRED: …` and the decoder's
  `Opus DRED receive …` lines.
- The engine runs on its own field trials and no longer sets the process-wide string (tgcalls `CLAUDE.md`), so a 1:1
  call no longer changes a running custom-engine group call's trials, nor such a call the 1:1 call's.
