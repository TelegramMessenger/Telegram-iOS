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
  garbles the audio). Tests: `Tests/ScreencastSourceArbiterTests.swift`.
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
  next one back). A frame held back goes out only once the stream has been quiet for 50 ms (the last image of a
  scroll), never between fresh frames, which would stutter; and the latest image goes out again every 0.5 s while
  the screen is still (ScreenCaptureKit sends no image then, and a viewer who joins needs one). One clock: arrival
  time. Only `complete`/`started` frames carry an image (`ScreencastFrameStatus`); rotation from
  `SCStreamFrameInfo.videoOrientation`. Tests: `Tests/ScreencastFramePacerTests.swift`,
  `Tests/ScreencastFrameSchedulerTests.swift`.
- Capture size: the content rect at the display's pixel scale, rounded down to a multiple of 4
  (`ScreencastCaptureSize`). The capturer trims every frame to a multiple of 4 and, when that changes the size, copies
  and rescales the whole frame on the CPU first (`CustomExternalCapturer passPixelBuffer`).
- Audio: `capturesAudio`, 48 kHz, mono, `excludesCurrentProcessAudio` (no echo of the call's own playback), converted
  by `ScreencastAudioConverter` (`submodules/TelegramVoip`, shared with the extension) to 48 kHz mono s16 for any linear
  PCM, keeping the resampler's state across buffers. Private calls carry no app audio: no V2 engine implements external
  audio (`addExternalAudioSamples`).
- Log lines (`[Screencast] CaptureKit: …`): the first frame's pixel format and size, frames delivered per 5 s, every
  stop with its error code.

### Encoding (tgcalls)

- Group and conference screencast instance fed by the in-app capture only (`.screencastInApp` →
  `GroupInstanceDescriptor::iosInAppScreencast`, set by `ScreencastInProcessIPCContext(capturesInApp: true)`): VideoToolbox
  H264 (`DarwinInterface::makeVideoEncoderFactory` with `preferHardwareEncoding` for a screencast) advertised at level
  5.2 only (`TGRTCDefaultVideoEncoderFactory`, `highestH264Level`), up to 60 fps on every layer, the top or only layer at
  3 Mbit/s, the total at 3 Mbit/s + 32 kbit/s for audio (`tgcalls/group/ScreencastSendParameters.{h,cpp}`, host test
  `//submodules/TgVoipWebrtc:screencast_send_parameters_test`).
- **The screen is encoded as video, not as screen content, at sizes picked by pixels.** WebRTC already treats the group
  screencast as realtime video on iOS (`is_screencast` is not set there: frame rate kept, resolution adapted). A phone's
  screen is 2.5 to 5.7 Mpx (an unfolded iPhone Duo delivers 2007x2853), so:
  - the in-app capture hands frames over at **at most 1 Mpx** (`ScreencastCaptureSize.encodedSize`, sides multiples of
    4, scaled on the GPU with `VTPixelTransferSession` in `ScreenCaptureKitScreencastSource`): about the camera's bits
    per pixel at 2 Mbit/s and 60 fps (1.5 times that at the 3 Mbit/s cap). No size is requested from ScreenCaptureKit: the picker filter's content rect does
    not describe the delivered frames (1280x720 at scale 3 for that 2007x2853 screen).
  - the group engine sizes its layers from the source's frame size (`iosScreencastLayerParameters(layerCount, width,
    height)`, rechecked every second for folding and rotation): top at most 1 Mpx, low layer 240p (240 lines on the
    short side), a middle layer 480p; never upscaled.
  - VideoToolbox's rate control is trusted (`CustomObjCVideoEncoderFactory`'s `trustsRateController`, reported as
    `has_trusted_rate_controller`), so WebRTC's frame dropper stays off for the in-app group screencast. A ReplayKit screencast (iOS 15–26, or the killswitch
  off), in-process or in the extension, encodes as before: software H264, the old caps.
  The vendored `UIDevice+H264Profile` table answers High 4.1 for recent iPhones, which caps the encoder near 20 fps at
  screen size; that is why the screencast factory advertises 5.2 itself. H264 is used when the SFU offers it, and the
  chosen codec is logged (`Screencast video codec: …`). Camera video is unchanged.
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
