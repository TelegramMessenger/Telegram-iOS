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
- Capture timing in the log, every 5 s: `CaptureKit: capture timing: …` (`ScreencastFrameTimingStats`). The images
  ScreenCaptureKit delivered and why the scheduler held some back (in flight, too soon); their display-time intervals
  (`SCStreamFrameInfo.displayTime`, mach time) in 1/60 s units, for all images and for the frames sent; per two sent
  frames, |send interval − display interval|, which a viewer sees as the frame's misplacement, since the capturer
  stamps a frame when it takes it (`CACurrentMediaTime` in `CustomExternalCapturer`), not when it was displayed; the
  delay from display to arrival; the capturer's conversion time. The first frame's line has its display time,
  presentation time and arrival on one clock. Tests: `Tests/ScreencastFrameTimingStatsTests.swift`.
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
- **Pacing** (reference engine). M159 paces video at 1.1 times the target with a 2 s queue limit, and VideoToolbox
  overshoots its rate when a scroll starts: on the Duo (2026-12-14) the top layer's frames waited 75–455 ms in the
  pacer while the screen moved (11–12 ms while it was still) and reached viewers bunched, with the encoder at 60 fps
  and no adaptation. The share connection's field trials answer `WebRTC-Video-Pacing` with
  `factor:2.5,max_delay:150ms` (`iosScreencastFieldTrial`): bursts go out at 2.5 times the target, and the pacer
  raises its rate further to empty its queue within 150 ms. The share is `kRealtimeVideo`, so WebRTC's screenshare
  ALR settings (1.0 times, 2875 ms) do not replace it. Read the sender's `avg_delay` / `max_delay` per layer in its
  stats; `group_reference_field_trials_test` checks WebRTC's `PacingConfig` reads the key. The custom engine keeps
  WebRTC's pacing.
- **Congestion window** (reference engine). M159 drops frames while its congestion window (350 ms over the RTT) is
  over-full (`DropFrame:true`, up to every second frame): 19 and 28 in the Duo's AV1 shares of 2026-12-14, 0 in its
  H264 share before the pacing change (`DroppedFrames.CongestionWindow` in the sender's teardown stats). The share
  connection's field trials answer `WebRTC-CongestionWindow` with `QueueSize:350,MinBitrate:30000,DropFrame:false`
  (`iosScreencastFieldTrial`): goog_cc lowers the target bitrate instead (its pushback), never below 30 kbit/s.
  `group_reference_field_trials_test` checks WebRTC's `RateControlSettings` reads it. The custom engine keeps
  WebRTC's default.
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
  only). The share then sends split (`GroupCallEngineSelection.av1ScreencastLayers`, tgcalls' Top, since 2026-12-09;
  both layers in AV1, Every, before): its 240p layer in H264, its top layer in software AV1 (WebRTC's mixed-codec
  simulcast, at the share's 60 fps like the H264 layer, 30 until 2026-12-14), if the SFU lists AV1 in its join
  response, and both in H264 if
  not; never AV1 on a chip before A18/M4 or in an encrypted call. A viewer without AV1 still sees the 240p layer. The
  production bridge forwards only the first layer of a source it parses no AV1 for (the H264 one here) and, by the
  tgcalls guide, keeps one codec parser per sender, so the AV1 top layer reaching viewers is a bridge change: the switch
  stays off by default. A debug build launched with `TG_GROUP_CALL_AV1_SCREEN_SHARING=1` (or `0`) turns it on (or off)
  whatever the setting holds (`GroupCallEngineSelection.debugAv1ScreenSharingOverride`; a phone: `devicectl … -e
  '{"TG_GROUP_CALL_AV1_SCREEN_SHARING":"1"}'`). The decision and its reason are logged as `GroupAv1: …` (`screen share
  layers: H264, AV1` when it sends AV1). Every client of this build receives AV1 (both engines). The rules: tgcalls
  `CLAUDE.md`, "AV1 in group calls".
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

### Watching a share: the smooth screen share (debug)

Debug Settings ▸ "Group calls: smooth screen share (300 ms)" (`ExperimentalUISettings.groupCallSmoothScreenShare`, off,
every build) makes every screen share this user watches wait at least 300 ms between arriving and being shown, so the
jitter buffer absorbs uneven arrival (smoother motion) at the cost of latency; cameras keep WebRTC's own delay, and so
does the share's audio (no lip sync ties them). Read when the call is created (`GroupCallScreenSharePlayout`, kept by
`PresentationGroupCallImpl`, `smooth screen share: …` in the log when on); a debug build launched with
`TG_GROUP_CALL_SMOOTH_SCREEN_SHARE=1` (or `0`) turns it on (or off) whatever the setting holds. Every video request,
the screen's list and the Picture in Picture window's, maps through it: a share's channel
(`PresentationGroupCallRequestedVideo.isPresentation`, set by `requestedPresentationVideoChannel`) carries
`minPlayoutDelayMs` 300 down to tgcalls' `VideoChannelDescription` (`OngoingGroupCallRequestedVideoChannel`), where both
group engines apply it to that endpoint's receive stream (`submodules/TgVoipWebrtc/CLAUDE.md`, "A video channel's
minimum playout delay"). It changes what this phone plays only, not what anyone sends. Tests:
`Tests/GroupCallScreenSharePlayoutTests.swift`; the engines' check is the CLI's `--video-min-playout-delay`.

**Where a share's hitches come from** (every build, either setting): two log lines every 5 s, the same measure at two
points (rdev's: a frame's time against its RTP timestamp, the sender's stamp).

- The call log's `GroupRef: video timing for <endpoint>: …` (`VideoSinkImpl: …` on the custom engine), at the
  engine's sink, for every incoming video: the media intervals as multiples of their median (`x2`, `x3+`: frames
  missing at the sink, which the sender skipped, WebRTC's render queue dropped, or a still screen never produced),
  their spread (`x1 |dev|`: the sender's stamp jitter, which a viewer playing frames at their stamps reproduces, the
  more faithfully the larger its playout delay) and the arrival offset jitter (how unevenly WebRTC handed the frames
  over). tgcalls `group/VideoFrameTimingStats.h`. The sink sits after WebRTC's render queue, which drops a frame
  whose render time is earlier than the last one's (`Frame scheduled out of order` in the call log, counted as
  `WebRTC.Video.DroppedFrames.RenderQueue` when the stream ends): a run of those is a gap here that the sender never
  made.
- Reading one share (2026-12-11, the Duo sharing, the iPhone 18 Pro simulator watching at 300 ms on a Mac at load
  200+): the sender was clean (`x1 |dev|` p95 2–4 ms; `x1` 299–301 of 300 with motion on screen); the long gaps
  (550, 134, 116 ms) were render-queue drops (32, 7, 6 frames); WebRTC also held back a perfectly regular stream
  (offset jitter p95 825 ms with no gap, no loss and no NACK); and the app drew 275–293 of 300–302 frames in windows
  where the sink had none missing. No receiver-side change can be judged on a simulator that loaded.
- The app log's `[CallVideoSR] screen share timing (main|tile, WxH): received N, drawn M; …`, at the
  `PrivateCallVideoLayer` drawing a share (`CallVideoFrameTimingStats`, `CallVideoFilterTests`): `drawn` below
  `received` and `x2` where the sink has none are frames replaced before they were drawn; the drawn offset jitter
  above the sink's is the app's (the two hops to the main queue in `AdaptedCallVideoSource`, drawing at the next
  commit). The frame's RTP timestamp reaches the layer as `CallVideoFrameData.rtpTimestamp` →
  `VideoFrameData.rtpTimestamp` → `VideoSourceOutput.rtpTimestamp`.
- **A share's frames are not replaced before they reach the screen** (every build, 2026-12-14). The layer draws
  `displayedVideo`, not the `video` its host sets: for a screen share (with an RTP timestamp) a frame shows at once
  only when the one before it was drawn in an earlier display refresh; otherwise it waits for the first refresh after
  that draw, ticked by `SharedDisplayLinkDriver` at 60 fps while a share is shown. Up to two wait and go on screen in
  order, one per refresh (a third drops the oldest), and the oldest goes on screen after 3 refreshes (50 ms) even when
  nothing draws (a hidden tile). Two, not one: a 60 fps share on the simulator's 60 Hz display puts two frames between
  two refreshes wherever their phases cross (about 1.5 times a second at 58.5 fps), and with one waiting the second
  replaced the first, 1–9 frames per 5 s (2026-12-14, the AV1 layer at 60 fps). The driver stops while the app is not
  active (from entering the foreground until it becomes active, and in the background), so the rule also goes by time:
  the next arrival treats a frame drawn 1/60 s ago as on screen, and frames then move on at most two behind instead of
  freezing.
  `CallVideoFramePresentationQueue` (`CallVideoFilterTests`); cameras and the 1:1 call draw `video` as before. The
  timing line adds `waited for a refresh N, replaced while waiting M`: frames this rule held back, and frames still
  lost (a burst more than two frames can wait out, or a stream faster than the display).

WebRTC derives RTP timestamps from millisecond capture times, so up to 1 ms of `|dev|` is the clock's own.

**Steady video timing** (Debug Settings ▸ "Group calls: steady video timing (with smooth share, every video)",
`ExperimentalUISettings.groupCallSteadyVideoTiming`, off, every build; a debug build's
`TG_GROUP_CALL_STEADY_VIDEO_TIMING=1` or `0` wins over it). With the smooth share on, the reference engine schedules
every incoming video, cameras included, with tgcalls' steady model, which holds the render schedule still instead of
moving it with every lasting change in delay. WebRTC's moves are what its render queue drops as `Frame scheduled out
of order` (`submodules/TgVoipWebrtc/CLAUDE.md`, "Steady video timing"). With the smooth share on and this switch off,
the engine keeps WebRTC's timing and logs what the steady model would have done (`SteadyVideoTiming #N (measuring,
300 ms): …`), so one call's log says how far WebRTC's mapping moved. `GroupCallScreenSharePlayout.videoJitterTiming`
is decided with the smooth share and handed to the call's context when it is created (the share's own context
receives no video); the custom engine ignores it. Delays beyond 300 + 250 ms still show, as skipped frames instead of
holds and drops. Tests: `GroupCallScreenSharePlayoutTests`.

## Group call captions (Live Captions)

Every participant's speech captioned on the device, per speaker, by tinyasr in the language tinylid finds for them (the
speech guide's §8.4, `docs/superpowers/specs/2026-11-24-speech-on-device-guide.md`; the design
`docs/superpowers/specs/2026-12-07-group-call-captions-tinyasr-design.md`). No audio or text leaves the phone and no
caption text is logged. The pipeline:

1. **The tap** (`submodules/TgVoipWebrtc`, "Live captions: the audio tap"): each speaker's decoded audio under their
   audio SSRC and the user's microphone under key 0, as 16 kHz rings the app drains. Off, a speaker's frame costs the
   tap one atomic load; the microphone's capture frame also tries the shared device's mutex first
   (`writeCaptionMicrophone`, a try-lock that never waits), which is held only while a group context sets or clears its
   tap there (as the context is made and freed).
2. **The engine** (`CallCaptionsEngine`, the engine guide's "Call captions"): a tinyasr stream per speaker (at most 4),
   sentences, tinylid's verdicts and a language rating per speaker, its own store of two packs.
3. **The call screen** (this module): when captions run, who a key is, the bubbles.

- **Where it is offered** (`ChatInputDictationCallCaptions.isOffered`, read at every update of the call screen,
  `updateCaptionsController`): the speech gate offers on-device speech (`speech_to_text`, a tinyasr model in the
  server's list, a device that runs tinyasr), the app-config killswitch `ios_killswitch_disable_call_captions` is
  absent (any value hides the item and stops captions, in a running call too, at the screen's next update), the
  listener is not in broadcast mode (`isCaptionsBroadcastMode`: no per-speaker audio reaches the tap) and the call is
  not an RTMP stream. Not offered, the screen has no captions controller and the menu no item; a call that stops being
  offered drops its controller, whose session stops with it, and one that becomes offered (the model list arriving)
  gets one. 1:1 calls have no captions (a 1:1 call that becomes a conference does).
- **The menu** (`VideoChatScreenMoreMenu`): "Live Captions" with On/Off on its second line, off by default, remembered
  across calls (`ExperimentalUISettings.groupCallCaptionsEnabled`); "Speech Settings" pushes
  `SpeechToTextSettingsScreen` over the call (the models, on-device or cloud). There is no language picker: tinylid
  chooses per speaker.
- **When a session runs** (`GroupCallCaptionsController`, `Tests/GroupCallCaptionsControllerTests.swift`): only while
  captions are on, the call screen is visible and the app is active; leaving any of them stops the engine and turns
  the tap off. A session is `GroupCallCaptionsEngineSession`: the tap on (`PresentationGroupCallImpl
  .setCaptionAudioEnabled`), the user's last dictation language and each person's language from before read once
  (below), the user's languages (where someone captions know nothing of starts: the engine guide's "Languages"), the
  engine made by `ChatInputDictationCallCaptions.makeEngine`, draining `captionAudioSource()` and logging the tap's counts from
  `captionAudioStatisticsSource()`. Its `stop` runs the engine's stop off the main queue (it waits for the worker's
  tick).
- **The call's tap as the captions see it** (`GroupCallCaptionAudio`, `Tests/GroupCallCaptionAudioTests.swift`; the
  review of 2026-12-08, I5): captions may start while the call still joins, before `PresentationGroupCallImpl` makes its
  engine (`genericCallContext`), and a session reads its drain once. So the call keeps one `captionAudio` for its
  life: `setCaptionAudioEnabled` is remembered and applied to the engine when it is attached (as it is made), and the
  drain reads whichever engine is attached (none yet: nothing). Before, a session started during the join drained
  nothing for the whole call. **A screen share's audio is dropped from the drain** (M12): its SSRC, from the join's
  participant list (`setIgnoredKeys`) and later participant updates (`ignoreKey`), never reaches the engine, where it
  took one of the 4 sessions and, with sound playing, never let it close.
- **Each person's language, across sessions and calls** (`GroupCallCaptionLanguageMemory`,
  `Tests/GroupCallCaptionLanguageMemoryTests.swift`; the user, 2026-12-10: "not remembered per user"): a session ends
  whenever the call screen hides, so the engine (and what tinylid found) went with it. The engine asks the memory for a
  key's language on its queue; who the key is (`captionSpeaker`) is looked up on the main queue, kept for the session,
  and asked again no sooner than 1 s later while the call doesn't know it. What tinylid finds is kept by peer and,
  when it changed, written to the account's preferences (`CallCaptionLanguages`,
  `ApplicationSpecificPreferencesKeys.callCaptionLanguages`, the newest 500 people), read when a session starts. A key
  nobody is (a screen share, an SSRC the call doesn't know) keeps nothing.
- **Who a key is** (`captionSpeaker(ssrc:)`): 0 is the peer the user joined as; a participant's audio SSRC is their
  peer through the call's `ssrcMapping`; a screen share's audio is nobody (dropped before the engine, and not shown
  should one get through); an SSRC the call doesn't know yet is asked for (`ensureHaveParticipants`) and shown once it
  is known. A caption whose speaker is not among the call's members is not shown.
- **What shows**: up to 3 bubbles, one per sentence, newest at the bottom, above the call's buttons and below the
  in-call messages; a finished caption leaves 5 s after its last update (`lingerSeconds`). Before the first caption
  the area shows at most one status line (`VideoChatCaptionsComponent`): the starting pack downloading, or captions
  unavailable. Strings: `VoiceChat.LiveCaptions*`.
- **A bubble** is the in-call message row (`MessageItemComponent`: glass, the speaker's avatar, their name in bold,
  the text) with the words tinyasr may still revise dimmed (`dimmedSuffixLength`, 0.55 alpha;
  `VideoChatCaptionBubblesComponent.bubbleText`). `VideoChatCaptionBubblesComponent`, `Tests/VideoChatCaptionBubblesTests.swift`.
  Its layout was settled from recorded frames on Simulator C (2026-12-07); keep these:
  - The rows sit in a zero-height container pinned at the view's bottom, each placed by its bottom edge
    (`stack(heights:)`). The screen sets the view's frame at once and animates only a move of its bottom-left
    (additive). Animating the frame let a new bubble rise from over the buttons.
  - Each row is anchored at its bottom-left corner (the avatar's side): a bubble widened by a word or grown by a line
    keeps that corner still. Centred, its left edge jumped for a frame on every word.
  - Bubbles arrive and leave as the in-call message rows do (`MessageListComponent`: scale from 0.01 and fade, about
    that corner); one that leaves shrinks where it is.
  - Rows slide only when a bubble arrives or leaves. A bubble that gains a line takes its height at once, and so do the
    rows it pushes up: a slide let it cover the one above for ~100 ms. Text never animates its size.
  - `MessageItemComponent`'s container is flipped (the message list's scroll view is), so each row has a flipper
    view that turns it upright again.
- **The scripted driver** (debug builds; UI checks without people talking): launched with
  `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1`, every group call screen gets captions on `GroupCallCaptionsScriptedSession`
  instead of the engine, even where they aren't offered: scripted sentences (English, Russian) typed a word at a time
  as keys 1, 2, 3, which are the call's first participants (with only you in the call, only key 1's show). Tests call
  its `step()`.
  - Simulator: `SIMCTL_CHILD_TG_GROUP_CALL_CAPTIONS_SCRIPTED=1 xcrun simctl launch <udid> ph.telegra.Telegraph`.
  - Phone: `xcrun devicectl device process launch --device <udid> -e '{"TG_GROUP_CALL_CAPTIONS_SCRIPTED":"1"}'
    ph.telegra.Telegraph`.
  - On Simulator C a group call's media drops about 18 s after joining (ICE), so record within that window.
- **Not captioned**: listeners in broadcast mode and RTMP streams (the app-side broadcast player mixes inside its core
  and exposes no per-speaker audio; a follow-up), screen-share audio, and the user's own speech when the shared audio
  device is off (`ios_killswitch_group_shared_audio`: key 0 comes from that device).
- **Open**: captions have not run in a real call with people talking (the phone check: names per speaker, the user's
  own speech and mute, the CPU and the session limit of 4 on the iPhone Duo, each session's real-time factor in the
  log). The review of 2026-12-08 adds: a call that has seen more than 16 speakers, mute then unmute, the custom engine,
  a Bluetooth headset's microphone, captions turned on while the call joins, and the speakerphone (another speaker's
  echo captioned as the user's).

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

## Picture in Picture

One window for every call, owned by the call, not by a screen: `CallPictureInPictureCoordinator`
(`Sources/PictureInPicture/`), which `SharedAccountContext` creates with the call (beside the `CallController`, or
the group call screen for a group call joined as one; not for streams, whose player has its own) and invalidates when
the call ends or is replaced. iOS owns the window itself; the coordinator owns the
`AVPictureInPictureController` (iOS 16+, `ContentSource(activeVideoCallSourceView:contentViewController:)`) and the
content, and the window stays open for as long as the controller lives. Design:
`docs/superpowers/specs/2026-12-07-call-picture-in-picture-design.md`.

- **What it shows** (`CallPictureInPictureContentView`): the other person's video on an `AVSampleBufferDisplayLayer`
  (it renders in the background, where Metal does not run; frames are enqueued only while the window is open), their
  photo while there is no frame, the last frame dimmed under "Video paused", and their name (after a screen icon for
  a screen share; no microphone state). The window asks for the video's aspect (turned by its resolved rotation) and
  changes it only when it moves by more than 15% (`CallPictureInPictureAspect`).
- **The 1:1 video is the call screen's own source** (`CallControllerNodeV2.remoteVideo`, handed over through
  `updatePrivateCallRemoteVideo`), never a second `video(isIncoming: true)` subscription: tgcalls' `InstanceV2Impl`
  keeps one sink (`_currentSink`) for incoming channels created later, so a second subscriber could leave the call
  screen without video.
- **Group calls follow the speaker.** `CallPictureInPictureSubjectRule` picks the subject on every members update
  and pin change: the pinned video (never your own screen share), else someone else's screen share, else the speaker,
  camera on or off, switching at most once per 2 s (a switch held back schedules one re-evaluation for when it is due),
  else, before anyone else spoke, your own camera. The window shows the subject's camera or screen share through
  `VideoChatCall.video(endpointId:)` in an `AdaptedCallVideoSource` (the group engine serves several sinks per
  endpoint), recreated only when the endpoint changes; paused is the description's `isPaused`. A conference source
  (a 1:1 call becoming a conference) is shown as the 1:1 call it still is: the other person and the 1:1 screen's video,
  never a second subscription.
- **The window's own video request** (spec "Keeping one group video coming"): while the window is open the
  coordinator asks the group call for the subject's channel (`setPictureInPictureVideoRequest`: a camera up to
  `.medium`, a screen share at `.full`, `CallPictureInPictureSubject.videoRequest`). The call sends it beside the
  screen's list, also while the screen suspends its list or never mounted
  (`PresentationGroupCallImpl.effectiveRequestedVideoChannels`); it is withdrawn when the window closes and on
  `invalidate`.
- **A 1:1 call upgraded to a conference keeps its window** (`CallPictureInPictureCallIdentity`, tested in
  `CallPictureInPictureContinuityTests`): `SharedAccountContext.updateCurrentCall` asks `isContinuation(to:)` and
  calls `updateCall` for the 1:1 call becoming its conference source and for the conference group call that names it
  as its source; any other change of call invalidates the coordinator. The window, its content and its source view
  stay (until the members come, it keeps showing the 1:1 call), the coordinator follows the new call, and the new group
  screen gets it and the `restoreScreen` that pushes it. With the killswitch on, the upgrade closes the window.
  - **No group screen over an open window**: when the call becomes a conference while the window is open and the 1:1
    screen is not in the navigation stack (closed in the app), the group screen is not pushed, the keyboard is left
    alone and the status bar shows the call (`allowsGroupScreenPushOnUpgrade`); the window's return button, the status
    bar and `navigateToCurrentCall` (which pushes a group screen that was never loaded) open it.
    A 1:1 screen still in the stack (the user left the app from it) is swapped for the group screen in place, which
    appears in the background without closing the window.
  - The 1:1 screen leaving is detached from the coordinator first, so its `viewDidDisappear` cannot report on the
    group screen's behalf. A conference source's 1:1 session ending on the way is not the call ending; the call manager
    dropping the call is.
- **The group screen** (`VideoChatScreenV2Impl`) reports to it like the 1:1 screen: `screenDidAppear(sourceView:
  view)` and `screenDidDisappear`; the close button and the swipe down call `screenWillClose`, leaving the call does
  not; every change of `expandedParticipantsVideoState` reports the pin (`setPinnedSubject`, the main participant when
  `isMainParticipantPinned`). `restoreScreen` pushes the group screen when it is not in the navigation stack.
- **When it can start** (`CallPictureInPictureSubjectRule.isWindowAvailable`; a 1:1 call is mapped onto two
  participants, a group call's members by `CallPictureInPictureParticipant.participants(members:myPeerId:)`): anyone's camera or screen share, your own camera only while it is sending
  (`ownCameraSendsInBackground`). Availability gates starting only; an open window stays when it drops.
- **How it starts**: by itself when the app goes to the background from a visible call screen
  (`canStartPictureInPictureAutomaticallyFromInline`, on only while the screen is visible and there is something to
  show), or when the user closes the call screen in the app (back, swipe down: `screenWillClose`, after the dismiss
  has begun so the screen is still in its window to animate from).
- **How it stops**: the user closes it or taps its return button (`restoreScreen` presents the `CallController` if it
  has no window); the call screen appears while the app is active (`screenDidAppear`); the call reaches
  `.terminating` (the call manager drops the call 2 s later, too late to close the window); or the app becomes active
  and the window was opened by leaving the app (`CallPictureInPictureSession.restoresScreenWhenAppBecomesActive`). A
  window opened by closing the screen stays when the app comes back.
  - **Every stop asks to restore the user interface**, the coordinator's own included
    (`restoreUserInterfaceForPictureInPictureStop`). A window closed because the call ended, or by `invalidate`,
    restores nothing (`CallPictureInPictureSession.restoresScreenOnStop`): the ended call's screen would open over what
    the user is doing.
  - **The controller is never freed under an open window.** `invalidate` with the window open keeps the controller,
    and the coordinator itself as its delegate, until the window reports that it stopped (at most 3 s), then lets go
    of both a turn later, outside the controller's own delegate call. The session goes idle at once, so the caller can read it (an upgrade the killswitch ends pushes the group screen).
- **The source view** (the view the window animates from and back to) is held strongly (the system holds it
  weakly). A call screen that appears while the window is open becomes the source only after the window closes: a
  source is never replaced under an open window.
- **Off for group and conference calls for now** (the user, 2026-12-09: "Disable group chat pip for now"):
  `CallPictureInPictureSwitch.isOnForGroupCalls` is `false`, so they behave as under the killswitch whatever the
  server says; 1:1 calls keep their window. Setting it back to `true` restores the behaviour below. A livestream's own
  Picture in Picture (`MediaStreamComponent`, outside this coordinator) stays on: the user's call of the same day.
- **Killswitch**: `ios_killswitch_disable_group_call_pip` (any value) turns the window off for group and conference
  calls; read once, when the coordinator is created. A group or conference coordinator with it on stays inert: no
  controller, no subscriptions, no video request.
- **Log**: `[CallPiP]` lines for the coordinator's creation, the controller, every start (with its trigger) and stop
  (with its reason), restore requests, source changes, the group subject and the video request.
- **Tests** (`TelegramCallsUITests`): `CallPictureInPictureSubjectRuleTests`, `CallPictureInPictureSessionTests`,
  `CallPictureInPictureAspectTests`, `CallPictureInPicturePrivateCallTests`, `CallPictureInPictureContinuityTests`,
  `GroupCallPictureInPictureVideoRequestTests`.

## Call video sharpening and upscaling

`PrivateCallVideoLayer` (CallScreen) draws every call video but Picture in Picture: the 1:1 remote and local video,
group tiles, the expanded participant and the thumbnail strip. How it filters them is a `CallVideoFilterSettings`
(`submodules/TelegramUI/Components/Calls/CallVideoFilter`), live: the call screens follow Debug Settings during a call.
Design: `docs/superpowers/specs/2026-12-08-call-video-adaptive-sharpening-design.md`.

- **Modes** (`CallVideoSharpening.Mode`): Off, the default (nothing sharpened: bilinear at the video's own size, as
  always, except a main video the upscaler may enlarge, below), Fixed (the old 3×3 `MPSImageConvolution` at 1.4 above
  800×480, kept for comparison, never upscaled; thumbnails are never sharpened) and Adaptive.
- **Off with the upscaler** (`CallVideoFilterSettings.drawsAtScreenResolution`): the main video, not a screen share, on
  a device with the upscaler and without energy saving, is drawn at screen resolution like Adaptive, through the same
  pass at strength 0 (the shader's bilinear resample), so that an upscaled frame is not drawn back down to the video's
  size. It stays there while the upscaler is off for a passing reason. Every other video, and every device without the
  upscaler (the simulator, iOS before 26), keeps the legacy path. The overlay says which: `off e 1.1 at 1206×2622` at
  screen resolution, `off` at the legacy size.
- **Adaptive** renders the layer at its on-screen pixels (capped at 2048×2048 worth, kept while the layout stays within
  10%, a dedicated surface from 1024 px) and enlarges and sharpens in one pass (`Metal/CallVideoFilter.metal`, AMD
  FidelityFX CAS with a noise floor). `CallVideoSharpening.parameters` picks the numbers: strength from the
  enlargement (0 at or below 1×, full at 2×), CAS's knob from the transmitted resolution (180p 0, 360p 0.4, 720p 0.8;
  a group screen share 0), the Debug multiplier on the sharpening lobe. Video drawn smaller than it is gets an
  anti-aliased resample and no sharpening. The blurred background keeps the old size.
- **The upscaler** (Apple's `VTLowLatencySuperResolutionScaler`, iOS 26, devices only): in Off and Adaptive, the main video
  (the 1:1 remote video full screen, the group call's expanded participant) is upscaled first when
  `CallVideoSuperResolutionRule` allows it: enabled, supported, never a group screen share, the 1:1 screen not closed to
  its Picture in Picture window in the app, the app active, not Low Power Mode, a serious thermal state or energy
  saving, drawn at 1.4× its size or more, and the device has a factor for the frame size within 15% of the enlargement.
  Fixed and the upscaler's key off ask VideoToolbox nothing (`CallVideoFilterSettings.mayUseSuperResolution`), and
  the device's factors are asked last, once a frame size, so the server's keys keep the upscaler's APIs out of a call. One session per process (`CallVideoSuperResolutionClaims`: the video
  that last started wanting it). `CallVideoSuperResolutionController` starts a session off the main thread once the
  frame size has held 0.5 s, ends it on a size or factor change, an off decision, the app resigning active or an error
  (then off for 10 s), and never holds a frame back: until a session is ready, or when its pool is dry, the frame is
  drawn without it. Frames are copied into its 420v input (`callVideoNV12ToVideoRange`) and its output converted with
  `callVideoBiPlanarVideoRangeToRGBA` (`Metal/CallVideoSuperResolution.metal`); after it, Off resamples the
  enlargement left bilinearly, and Adaptive sharpens by it, with the knob still from the transmitted resolution.
- **Keys** (app configuration, read when a call screen is created): `ios_call_video_sharpening` non-zero → Adaptive,
  absent or 0 → Off, the default since 2026-12-08 (absent meant Adaptive earlier that day, non-zero Fixed before);
  `ios_call_video_super_resolution` absent or non-zero → the upscaler on, the default since 2026-12-08 (absent meant
  off before), 0 → off, its killswitch. So by default nothing is sharpened and the upscaler runs where it can: a
  call's main video on iOS 26+ asks VideoToolbox for the device's factors (once a frame size) as soon as every other
  reason allows the upscaler, and starts a session wherever the rule does. With the upscaler's key at 0 and no
  sharpening key, every video is drawn as before any of this.
- **Debug Settings** (every build): "Calls: video sharpening" (Server, Sharpen, Super-resolution: the upscaler alone,
  Super-resolution + sharpen: Adaptive after it; one switch over the two overrides below, `CallVideoFilterPreset`;
  "Custom" when they hold something else), "Calls: sharpening mode"
  (Server, Off, Fixed, Adaptive), "Calls: sharpening strength" (×0.5 to ×2), "Calls: video upscaler" (Server, On, Off)
  and "Calls: video upscaler report" (support, factors, formats and timings on this device, shown and logged). The 1:1
  call's debug sheet has the mode, the strength and the upscaler, and its overlay line shows `adaptive e 1.8 s 1.00 k 0.40 · SR 2× 320×180`. The strength is stored as a `Double`:
  Postbox's adapted encoder has no `Float` and traps on one, so a `Float` field in `ExperimentalUISettings` crashes every
  later Debug Settings switch.
- **The upscaler button** (Debug Settings ▸ "Call video debug controls"; a 1:1 call reads it when its screen opens):
  1:1 and group call screens show what the main video gets now ("SR 2× 640×360", "SR off (notEnlarged)") and a tap
  bypasses the upscaler or brings it back, each in one frame: the session stays alive while bypassed
  (`CallVideoSuperResolutionDebug`, in memory, `bypassed`/`resumed` in the log). A bypassed session keeps its memory, so
  memory and heat are compared with "Calls: video sharpening" instead. When the settings keep the upscaler off, a tap
  applies the Super-resolution preset, the upscaler unsharpened (then 0.5 s plus the session's start, 1.3–2.9 s on the
  Duo). In Off, a bypassed frame is the plain bilinear picture at screen resolution, so a tap that changes nothing on
  screen means the upscaler is not reaching it.
- **Feeding it small video**: a phone's camera sends 720p, which a phone drawing the video full screen rarely enlarges
  1.4× (`notEnlarged`). On the *sending* phone, the 1:1 debug panel's "Max resolution" (360p, 540p, …) limits what it
  sends, at once, on call versions 10.0.0 and 11.0.0 (`submodules/TgVoipWebrtc/CLAUDE.md`, "The call screen's video
  debug controls").
- **Device only.** Everything about the upscaler is inside `#if !targetEnvironment(simulator)` and iOS 26 availability:
  `debug_sim_arm64` compiles none of it, the compile check is a device build (`--configuration=debug_arm64`).
- **Log** (`[CallVideoSR]`): `session start WxH ×k`, `session ready in N ms`, `ended: <reason>`, `upscaled N, drawn
  without M` every 5 s, `processing error: …`, and the report.
- **Tests:** the host test `//submodules/TelegramUI/Components/Calls/CallVideoFilter:CallVideoFilterTests` (the rules,
  both shaders compiled from source on the Mac's GPU, and the upscaler's session and controller on the Mac's
  VideoToolbox; a comparison sheet of Off against Adaptive lands in the test's outputs) and
  `CallVideoFilterSettingsGlueTests` in `TelegramCallsUITests` (the keys, the overrides and their round trip through
  the stored settings).
