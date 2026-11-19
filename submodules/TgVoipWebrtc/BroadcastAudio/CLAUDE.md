# Broadcast audio core

`broadcast_audio::Core` plays listener-format broadcast audio through a call's audio device: per-ssrc PCM in, gain,
mix, resample, levels and voice detection, aligned to the playback controller's host clock. It is the app-side
broadcast player's audio, outside tgcalls. The controller is `submodules/BroadcastPlayback`.

It lives here, outside the tgcalls submodule, in namespace `broadcast_audio`. **Nothing under `../tgcalls/` may include
it**: tgcalls stays pure WebRTC. It is compiled into the `TgVoipWebrtc` objc_library and into the public host
`cc_library` `//submodules/TgVoipWebrtc:broadcast_audio_core` (tests, and the Mac testbench runner
`Tests/BroadcastRunner`). It is the only broadcast audio player: the engine's own (`StreamingAudioRenderer`,
`StreamingMediaContext`) left tgcalls with broadcast playback.

## Threads and the position rule

- **The control thread** (one at a time) calls `enqueueSegment` (1-second segments: up to 8 channels of 48 kHz mono
  int16, ≤ 48 000 samples each; copied), `play(timestampMs, startUs, offsetMs)`, `setActive`, `setVolume`, `reset` and
  `takeLevels`. Commands cross to the device in lock-free SPSC queues (`BroadcastSpscQueue.h`: commands 256, retired
  segments 128, levels 4096). A segment is freed only on the control thread, from the retired queue (`collect()`).
- **The device thread** calls `render(samples, frames, channels, rate)` for each 10 ms block.
- **Position:** a cursor moves on the host clock in 48 kHz samples (`now · 48 / 1000`), one block per render, and
  resyncs to `now` only when it drifts more than `kResyncToleranceUs` (40 ms, 1920 samples) from it, because devices
  pull in bursts. Each sample position plays from the latest `play` whose start it has reached, at
  `offsetMs · 48 + (position − start)` into that play's segment, so **a block straddles plays**: segments the
  controller plays back to back (each `play` starting where the previous segment ends) are heard without a gap,
  whatever the device's pull phase. (The first version read a block from one segment only and snapped the cursor at
  each new play, which dropped 0–30 ms at every segment boundary; `TestPullsOutOfPhaseStayContiguousAcrossSegments`,
  `TestABurstStraddlingTheBoundaryStaysContiguous` and `TestALaggingDeviceStaysContiguousAcrossSegments` pin it.)
  Zeros where nothing is due: a segment whose PCM lands after its `play` time plays silence until it lands, then from
  the host-time position; a device that did not pull for seconds starts at the current position with no backlog.
- **Volumes:** the control thread keeps every ssrc's volume (no limit, as the engine's map) and stamps it into each
  segment at enqueue; a change also rewrites the queued segments, so it is heard from the next block. An unchanged
  volume queues nothing (the app sets every participant's on every update). Commands are drained even while the core
  is inactive, so they never fill the queue while the call's own playout is heard.
- **No lead.** Audio follows the host clock exactly. Today's engine writes up to 400 ms ahead into a ring; this core
  computes each block as it is played.

## Real-time rules

`render` never allocates and never blocks. The one exception, as in the old engine's renderer: `webrtc::PushResampler`
re-initialises when the device's rate or channel count changes. Fixed capacities: 64 segments in flight
(`enqueueSegment` fails beyond that and recovers once the device drains), 32 entries per segment, 16 plays, 24 ssrcs
per block (two straddled segments) and 32 level slots (least recently used reused, without resetting its voice
detector). An entry (`ChannelSamples`) is one ssrc's samples from its `startSample`: the listener decoder
(`../BroadcastMedia/`) emits each ssrc from its first mapped 10 ms frame to its last, and a part's 8 channels can name
more ssrcs than that in one second when speakers change channels. `Tests/BroadcastAudioAllocationTest.cpp` overrides
`operator new`/`delete` and fails on any allocation inside `render` (48 kHz mono with 3 ssrcs; 44.1 kHz stereo with 8;
blocks straddling segments of 8 and of 12 different ssrcs each), with a control run that proves the counter counts.

Mixing: `ScaleWithSat` only outside gain [0.99, 1.01], `FrameCombiner` without a limiter to mono, mono to every device
channel, `PushResampler` 48 kHz → the device's rate (44.1, 16 and 8 kHz, 1 or 2 channels).

## Levels

`BroadcastAudioLevels.{h,cpp}` ports the old engine's `VadHistory` / `CombinedVad` / `SparseVad` (its
`StreamingMediaContext.cpp`, kept verbatim in `Tests/BroadcastAudioLevelsTest.cpp`), per ssrc, per 10 ms, on pre-gain
PCM: the level is the
peak over ≥ 4400 samples / 8000, held between updates; voice is `VoiceActivityDetectorWrapper(500, cpu features,
48000)`, speech when the mean of the last 8 results is > 0.8, none for a block with peak ≤ 0.01. Levels are computed at
playback time; `takeLevels` reports, per ssrc, the maximum × 2 and voice if any update had voice.
`Tests/BroadcastAudioLevelsTest.cpp` holds a verbatim copy of the engine's classes and compares every update (1600
updates, 399 voiced, 0 mismatches). Change the port only with that copy beside it.

## Attaching to a device

- **C++:** `PlayoutObserver` (a `webrtc::AudioDeviceDataObserver`) overwrites each playout block while the core is
  active; `wrapWithBroadcastAudio(module, core)` wraps a device with it through
  `webrtc::CreateAudioDeviceWithDataObserver`, the engine's own trick one layer up. Each block is either fully the
  core's or fully WebRTC's (`Tests/BroadcastPlayoutObserverTest.cpp`, toggled from another thread). A host binary that
  links `audio_device_data_observer.cc` must define the `webrtc::AudioDeviceModule::Create` stub (the tests and
  `tgcalls_cli` do).
- **iOS:** `GroupCallThreadLocalContext` (`../Sources/OngoingCallThreadLocalContext.mm`) owns one core and exposes it as
  `broadcastAudioCore` (borrowed, valid for the context's lifetime). On the shared device it wraps the call's child
  module (`../Sources/BroadcastAudioChildModule.h`); with a device of its own it wraps that device, while
  `_currentAudioDeviceModule` stays the raw device for tones; never the shared root, which would overwrite every call
  on it. The screencast context has no hooks and no broadcast audio. The reference engine uses the same hooks, so it
  gets broadcast audio too. The engine adds no observer of its own: the device it is handed is used as is.
- **webrtc's wrapper never unregisters itself** from the module it wraps: its `RegisterAudioCallback(nullptr)` only
  clears its own pointer, unsynchronized with the device thread, and `~ADMWrapper` does nothing to the module. The
  shared device keeps pulling after a call's engine is gone, so `BroadcastAudioChildModule` takes the wrapper out of
  the child's transport list on `RegisterAudioCallback(nullptr)` (what `~WebRtcVoiceEngine` calls before its transport
  dies; the reference engine hands this module to WebRTC directly) and again in its destructor; the mixer's removal
  waits for a pull in progress (`TestUnregisteringTheBroadcastModuleLeavesTheMix`,
  `TestRemovalWaitsForAPullInProgress`). A device of the call's own is stopped before its wrappers are released by
  the custom engine (its destructor's `Stop()`); the reference engine never stops it, which predates this core.
- **Swift / C:** `PublicHeaders/TgVoipWebrtc/BroadcastAudioCoreC.h`. `BroadcastAudioCorePlay` takes host times in
  seconds on `BroadcastAudioCoreNow`'s base: `CLOCK_UPTIME_RAW`, which is `CACurrentMediaTime`'s (pinned by a test).
  The controller's `now` must come from the same base. Devices hold the core by `shared_ptr`, so releasing
  the handle while a device still renders is safe (`BroadcastAudioCoreBridge.h` hands C++ adapters that pointer).

## Tests

`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:<target> --test_output=errors`, for
`broadcast_audio_core_test`, `broadcast_audio_levels_test`, `broadcast_audio_allocation_test`,
`broadcast_playout_observer_test` (through tgcalls' `FakeAudioDeviceModule`, as the testbench runner will use it), and
`shared_audio_device_mixer_test` (the shared device's mixer, with one child carrying a core).
