# tgcalls Library

The tgcalls VoIP library source. See the root `CLAUDE.md` for build instructions and the project overview.

## macOS Build Support

This repo has been patched to support native macOS arm64 builds (`darwin_arm64` CPU) in addition to the original iOS targets. Changes made:
- `third-party/webrtc/BUILD` — added `@platforms//os:linux` to `arch_specific_cflags` select (fixes macOS getting Linux flags via `//conditions:default`); moved `cocoa_threading.mm` from `cc_library` to `webrtc_platform_helpers` `objc_library` (Bazel 8 rejects `.mm` in `cc_library`); replaced UIKit with AppKit for macOS
- `third-party/openh264/BUILD` — added `//conditions:default` to `select()` statements
- **Host builds define `NDEBUG` in every compilation mode** (`debug_build` in `third-party/webrtc/BUILD` and here
  matches the iOS debug app only): the host tests, the tgcalls CLI and `Tests/BroadcastRunner` set `-DNDEBUG` in their
  own copts, and a binary whose parts disagree on `RTC_DCHECK_IS_ON` sees two layouts of one class (a stack smash, or an
  unresolved `UnreachableCodeReached`, under the `-c dbg` that `Make.py test` forces). absl follows the same select:
  its swiss tables change layout with `NDEBUG`, and a mismatch corrupts every `flat_hash_set`.
- **The macOS host builds WebRTC without `WEBRTC_IOS`** (`macos_specific_flags`, the `@platforms//os:macos` branch of
  `arch_specific_cflags` in `third-party/webrtc/BUILD`), as tgcalls' host targets are built (`WEBRTC_MAC`; in tgcalls
  `WEBRTC_IOS` means the iOS app: its audio device and its options). The define changes the layout of WebRTC API types
  (`AudioOptions` has `ios_force_software_aec_HACK` under it, `AudioDeviceModule` two more virtuals), so a library and
  a caller built on different sides of it read every option one field off; `channel_manager_test`'s
  `TestAudioOptionsHaveTheLibrarysLayout` fails then. The iOS app (both defined) and Linux (neither) agree too. Without
  `WEBRTC_IOS` the host voice engine turns on software echo cancellation, AGC and noise suppression, and Opus encodes
  at complexity 9 (5 on iOS): the CLI's fake audio device reports the three built in (`cliAudioDeviceOptions()`), as
  the app's shared call device does, or noise suppression removes its test tones.
- **WebRTC's DCHECKs on the host**: build the CLI with `--copt=-DDCHECK_ALWAYS_ON --platform_suffix=dcheck` (every
  file then agrees on `RTC_DCHECK_IS_ON`; the suffix keeps the normal outputs cached) and run the p2p versions, the
  group runs, `--mode group-churn` and the suites with it. It is the check for thread and lifecycle contracts that
  release builds and the host tests never assert (its send frame rates are lower: `run-av1-tests.sh`'s fps floors fail
  there).

### The WebRTC fork

`third-party/webrtc/webrtc` is branch `telegram-m159`: `google/branch-heads/8154` (M159) plus nine commits, each
marked `TGCALLS SEAM` or `TGCALLS PATCH` in the source. `git log --oneline google/branch-heads/8154..telegram-m159` lists
them; when bumping WebRTC, carry each forward and drop one the moment upstream grows an equivalent.

| Commit | Where | Why |
|---|---|---|
| reflector candidates (`.reflector` hostnames) | `p2p/` | Telegram's reflectors as ICE candidates |
| reflector candidates on ports below 1024 | `p2p/` | reflectors listen on 598 |
| `RtpTransport::ProcessRtpPacket` hook | `pc/rtp_transport.{h,cc}` | `GroupNetworkManager` (custom group engine): every received RTP packet; its `isUnresolved` is always true, and tgcalls ignores it |
| the frame decryptor whenever one is set | `video/rtp_video_stream_receiver2.cc` | e2e group calls (8154 still requires `require_frame_encryption`) |
| H.265 without aggregation packets | `modules/rtp_rtcp/source/rtp_packetizer_h265.cc` | our M123 builds (Intel's H.265 RTP code) drop an AP and with it every keyframe's VPS/SPS/PPS; drop the patch once no such build calls (`h265_round_trip_test` pins it, and runs H.265 from VideoToolbox through WebRTC's RTP path and `H26xPacketBuffer` back to VideoToolbox) |
| SEAMS `Options::external_transport_security`, `PeerConnectionObserver::OnUnDemuxableRtpPacket` | `api/peer_connection_interface.h`, `pc/peer_connection.cc` | mtproto on the PeerConnection engines (`InstanceV2ReferenceImpl`, `CallCoreHost`); `GroupInstanceReferenceImpl`'s late-speaker SSRC discovery |
| SEAM: rollback releases an unnegotiated `sctp_mid` | `pc/peer_connection.{h,cc}`, `pc/peer_connection_internal.h`, `pc/sdp_offer_answer.cc` | every PeerConnection engine, no opt-in (below) |
| SEAM `RTCConfiguration::disable_payload_type_demuxing` | `api/peer_connection_interface.{h,cc}`, `pc/sdp_offer_answer.cc` | `GroupInstanceReferenceImpl`: it signals every SSRC and discovers new ones from the dropped packets, so stock payload-type routing to the only receiving audio m-line must not create unsignaled streams |
| Opus DRED (`TGCALLS PATCH: Opus DRED`) | `api/audio_codecs/audio_decoder.{h,cc}`, `api/audio_codecs/opus/{audio_encoder_opus_config,audio_decoder_opus_config}.h`, `api/audio_codecs/opus/audio_{encoder_opus_config,decoder_opus}.cc`, `modules/audio_coding/codecs/opus/`, `modules/audio_coding/neteq/{neteq_impl,packet_buffer}.{h,cc}` | group calls' DRED (telegram-ios `docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`): the encoder's `dred_duration_10ms` and `fixed_packet_loss_percent` (a loss figure RTCP cannot move); libopus is built without its neural weights, so both configs carry `dnn_weights` (the blob `//third-party/opus:opus_dnn_weights`, kept by each instance since libopus reads it in place): no weights, or a blob `WebRtcOpus_DnnWeightsAreWellFormed` refuses (libopus crashes on one that does not parse), means no DRED; behind the field trial `WebRTC-Audio-OpusDred` the decoder runs at complexity 5 and `ParsePayloadWithGap` adds 10 ms frames rebuilt from a packet's DRED over the gap NetEq measured from missing sequence numbers (played late), at priority `AudioDecoder::kDredPriority` (2), kept out of NetEq's arrival statistics and of its FEC counters (`secondary_*`, the packet buffer's discards). The gap is measured only after a newer sequence number: a sequence restart (older number, newer timestamp) is followed without a rebuild, nothing is rebuilt when the packet arrives over 1 s later after the newest one than their timestamps are apart (a stale tail after a stall; a mute shows in the timestamps, so a loss right after an unmute is rebuilt), and the rebuilt 10 ms frames take at most half of the packet buffer's free room, so DRED causes no flush. Opus concealment (`WebRTC-Audio-OpusGeneratePlc`) stops after 1 s of a gap. The trial is not in `experiments/field_trials.py` (its generator wants an upstream bug). Tests: `opus_dred_encoder_test`, `opus_dred_decoder_test`, `neteq_dred_test` (`third-party/webrtc/tests/`); tgcalls' side is `group/GroupOpusDred.h`, built with `TGCALLS_ENABLE_OPUS_DRED` (Bazel only: a tgcalls built against another WebRTC sends and receives no DRED), with the weights from `GroupInstanceDescriptor::opusDnnWeights` (none: no DRED). 1:1 calls (`InstanceV2ReferenceImpl`) use the same patch without a fixed loss figure (libopus's adaptive mode) and `Descriptor::opusDnnWeights`: "Field trials: the process-wide string, and who reads it" below |

Upstream already has what the M123 fork patched for: H.265 (packetizer, depacketizer, bitstream parser; tgcalls keeps
its own VideoToolbox H.265 coders, which have no upstream ObjC counterpart), `PeerConnectionDependencies::
dtls_transport_factory` (`tgcalls::MtProtoDtlsTransportFactory` uses it), setParameters matching a pinned codec ignoring
the H.264/H.265 level (`IsSameRtpCodecIgnoringLevel`), and simulcast streams of different codecs (group AV1's Top mode,
`WebRTC-MixedCodecSimulcast`).

The rollback seam closes a wedge that stock WebRTC cannot leave:
when the description that first set up the data-channel transport is rolled
back by a colliding remote offer, `sctp_mid` keeps naming an m-section no
stable description has (and which the remote offer may reuse for media).
`CheckIfNegotiationIsNeeded` then returns true forever for the missing data
section while `GetOptionsForUnifiedPlanOffer` never adds one because the mid is
set — an offer/answer loop for the rest of the call, one round per signaling
RTT, stopping the video send stream twice and flapping the audio channel each
round. The seam releases the mid (signaling- and network-side, without closing
the channels, so `HasDataChannels()` stays true) and the next offer renegotiates
data under a fresh mid. The engine-side cause is fixed too (see `tgcalls/v2wasm/CLAUDE.md`); this seam is the backstop
for any future start glare. Verify with the CLI: `tgcalls_cli --mode p2p --version 19.0.0 --version2 19.0.0 --video`
must show 4 description sets per call and one `Creating data channel`.

mtproto on the PeerConnection engines needs no behaviour patch: it rides the `dtls_transport_factory` slot and
`external_transport_security` (engine-side detail in `tgcalls/CLAUDE.md`, "mtproto transport on the PeerConnection
engines"). Do not reintroduce "Allow SCTP without DTLS"-style patches for it.

**Living on WebRTC's internals (the custom engines).** M159 replaced sigslot with callback lists keyed by the
listener's address, and nothing removes a listener when it is destroyed. Whoever destroys an object that subscribed to
a transport that outlives it must unsubscribe it first: WebRTC's `DcSctpTransport` never does
(`SctpDataChannelProviderInterfaceImpl`'s destructor removes its four registrations, under `DcSctpTransport`'s tag, and
clears its data channel sink first). Two host tests pin it without a fork patch: `sctp_data_channel_provider_test`
poisons the memory freed by the provider's destruction and fires all four signals, so a leftover registration fails it
at once, and `dcsctp_registrations_test` fails when `dcsctp_transport.cc`'s registrations on its transport and the
provider's removals differ (after a WebRTC bump: add the removal). A packet transport's close callback is a single slot that it clears
after running it, so nothing may install one from inside it (the group engine restarts its data channel from a task).
A signed STUN message takes no more attributes: since M159 `StunMessage::AddAttribute` `RTC_CHECK`s it (release
builds abort), and `TurnPort` signs every authenticated request (allocate after the server's challenge, refresh,
permission, channel bind) before it calls the `TurnCustomizer`. tgcalls' `TurnCustomizerImpl` (the custom 1:1 engine's
STUN marking, on with the server's `voip_enable_stun_marking`) takes the signature off, adds `SOFTWARE` and signs again
with the same key (`turn_customizer_test`). The CLI never runs TURN with credentials, so no CLI suite shows this.
`WebRtcVoiceEngine` no longer stops the audio device when destroyed: `ChannelManager` calls `Terminate()` first.
A voice channel no longer applies its `AudioOptions` to the engine's audio processing (M123's did when created and when
it started sending; M159's never does, only `Init` and `ApplyGlobalOptions`), so `ChannelManager::CreateVoiceChannel`
applies them through `ApplyGlobalOptions`, as M123 did (`channel_manager_test`). In the app that rarely shows: the shared
call audio device (`WrappedAudioDeviceModuleIOS`) reports echo cancellation, AGC and noise suppression built in, so the
custom engines' requests go to it, and `WebRTC-Audio-MinimizeResamplingOnMobile` keeps the high-pass filter off; a custom
engine on a plain `AudioDeviceModuleIOS` (`ios_killswitch_disable_call_device`) gets its software noise suppression back.
A custom-engine screen share has no audio processing module at all.

**Re-syncing `third-party/webrtc/BUILD`** at the next bump: its C++ source lists mirror the fork's tree (diff the file
lists between the old and the new fork branch, the fork's own files included, and apply the additions and removals);
the ObjC list (`objc/…`) holds only the classes tgcalls uses and what they need — a link error naming an
`_OBJC_CLASS_$_RTC…` symbol means one more. WebRTC builds as C++20; `WEBRTC_WITHOUT_RUST` keeps corruption detection off
Rust; `third-party/webrtc/sframe` vendors cisco/sframe, which `pc/` uses unconditionally.

- 8 third-party BUILD files + 8 build shell scripts — added `darwin_arm64 -> macos_arm64` architecture support (opus, libvpx, ffmpeg, dav1d, mozjpeg, webp, libjxl, td)

## Linux Build Support

The repo supports native Linux arm64 builds (x86_64 lacks a wasi-sdk pin in `MODULE.bazel`, which the CLI's embedded wasm
core needs). Key changes from the iOS/macOS-only baseline:
- `.bazelrc` — Apple toolchain settings under `build:macos`, Linux uses default CC toolchain via `build:linux` (auto-selected by `--enable_platform_specific_config`)
- `build-system/BUILD` — `linux_arm64` and `linux_x86_64` config_settings
- `objc_library` → `cc_library` conversions for pure C/C++ targets (ogg, opusfile, rnnoise, opus, libvpx, dav1d, ffmpeg wrappers, WebRTC main target)
- WebRTC BUILD — platform flags via `select()` (`-DWEBRTC_LINUX` vs `-DWEBRTC_MAC`), stdlib task queue instead of GCD on Linux, macOS-only sources excluded
- Third-party genrule build scripts — Linux architecture cases added (libvpx, dav1d, ffmpeg), system cmake/meson/ninja used instead of downloaded macOS binaries
- BoringSSL — `_Generic` C11 guarded for C++ mode (GCC compatibility)
- tgcalls headers — `#include <cstdint>` added for GCC 15 strictness
- **Host `cc_test`s on Linux need `--dynamic_mode=off`**: by default Bazel links tests against `libwebrtc.so`, which
  must resolve every reference of every WebRTC object (`BitWriter`, `VideoCaptureImpl`, … are not built on Linux) and
  fails to link; the static link the CLI gets only pulls the objects it uses.
- **The C++ toolchain is clang with libc++** (`tgcalls/CLAUDE.md`, "Linux Build"; the Dockerfile sets it). M159 does not
  compile against libstdc++, and upstream builds with libc++ only. Don't patch the fork for libstdc++.

## AV1: the build pieces

What AV1 in `InstanceV2ReferenceImpl` needs at build time. Its behaviour is in `tgcalls/CLAUDE.md`, "AV1 in
InstanceV2ReferenceImpl".

- **SVT-AV1** is vendored at v4.2.0 (upstream commit `9292ec8e32bce26f781f277ec8739b53426c4300`) in
  `third-party/svt-av1/SVT-AV1/`. The tree holds the CMake files, `Source/API`, `Source/Lib`, the `fastfeat` and
  `safestringlib` third-party directories it builds, and the licences.
  - The genrule `svt_av1_build` runs `build-svt-av1-bazel.sh` (CMake with Unix Makefiles, webp's pattern) and produces
    `libSvtAv1Enc.a`. `cc_library svt_av1` exports the header as `svt-av1/EbSvtAv1Enc.h`.
  - It always builds `CMAKE_BUILD_TYPE=Release` with `RTC_BUILD=ON`, in debug configurations too: an unoptimised
    encoder cannot keep up in real time.
  - The script gives the deployment target to the assembler as well (`ASMFLAGS`). CMake builds the NEON `.S` files as
    its ASM language, which does not read `CFLAGS`; without it they carry the SDK's own minimum OS and the app's link
    warns.
  - `sysctl` is called as `/usr/sbin/sysctl`, which is not on the genrule's PATH. Linux uses the system cmake.
- **dav1d for WebRTC.** WebRTC's `modules/video_coding/codecs/av1/dav1d_decoder.cc`, built in `third-party/webrtc/BUILD`,
  includes `third_party/dav1d/libdav1d/include/dav1d/dav1d.h`. `//third-party/dav1d:dav1d_webrtc` publishes the headers
  at that path (the genrule `dav1d_webrtc_headers`) over the same `dav1d_lib` that FFmpeg links. There is no second
  dav1d.
- **`TGCALLS_ENABLE_AV1`** is defined by the Bazel targets only: the `TgVoipWebrtc` objc_library and `tgcalls_core`.
  They compile `av1_sources` and the Darwin AV1 decoder and depend on `//third-party/svt-av1:svt_av1`.
  - Telegram-Mac's `tgcalls/Package.swift` does not define it, and excludes `tgcalls/av1`,
    `Av1VideoToolboxDecoder.{cpp,h}` and `TGRTCVideoDecoderAV1.{mm,h}`.
  - AV1 code in shared files sits under the define: the Darwin interface and decoder factory, `InstanceV2ReferenceImpl`
    and the fake platform.
  - A new AV1 source file joins both BUILD lists and that `exclude:` list.
- **Group calls** (tgcalls `CLAUDE.md`, "AV1 in group calls"): both group engines build their decoder factory with
  `makeVideoDecoderFactoryWithAv1()` under the define. The in-app screen share sends AV1 on both of its layers
  (Every, the descriptor's default), on its top layer beside an H264 one (Top, what the app asks for:
  `av1ScreencastLayers:` on `GroupCallThreadLocalContext`), or as one AV1 layer; two layers go through tgcalls'
  `CustomSimulcastEncoderAdapter`, which
  `tgcalls_core` lists explicitly (the glob excludes `platform/darwin/**`; the adapter is plain C++) so the CLI runs the
  same adapter and stream hook as iOS.
  `group/GroupVideoPayloadTypes.cpp` and `group/GroupAv1Decision.cpp` are in both source lists and compile without the
  define (Telegram-Mac); `av1/Av1TopLayerFactory.cpp` and `av1/Av1TopStreamEncoder.cpp` are in `av1_sources`.
- **The host tests** compile with `av1_test_copts` / `av1_test_linkopts`. `av1_videotoolbox_decoder_test`, and the
  `av1_videotoolbox_decoder` cc_library it uses, are macOS-only. That test lives in `tgcalls/av1/`, not
  `platform/darwin/`, because the objc_library compiles every source under `platform/darwin` and a test `main()` would
  land in the app.

## The call screen's video debug controls

Debug Settings ▸ "Call video debug controls" (`ExperimentalUISettings.callVideoDebugControls`) puts a panel on the 1:1
call screen (`CallVideoDebugOverlayView`, laid out by `CallControllerNodeV2`): the camera sender's codec, bitrate and
resolution overrides and the engine's latest `video stats` line, polled every second. A tap opens action sheets that
set the codec (auto, AV1, H265, H264, VP9, VP8), the bitrate cap (default 1200, 150–5000 kbps) or the resolution limit
(the camera's own, 1080p to 180p: scaled down to fit in 1280×720 for 720p, either orientation, never up) through
`PresentationCallImpl.setVideoSendOverrides` → `OngoingCallContext.setVideoSendOverrides` (kept and replayed when the
native context is created, as the AV1 power value is) → `Instance::setVideoSendCodecOverride` /
`setVideoSendMaxBitrateKbps` / `setVideoSendMaxResolution`. They act on this phone's camera only, at once and without
a renegotiation, and only on call versions 10.0.0 and 11.0.0; the engine side is in `tgcalls/CLAUDE.md`, "AV1 in
InstanceV2ReferenceImpl". The resolution limit is how the receiving phone's upscaler is tried at 360p or 540p from a
camera that sends 720p (`submodules/TelegramCallsUI/CLAUDE.md`, "Call video sharpening and upscaling"). The setting is
read when the call screen is created, and works in release builds.

## SCTP Signaling

### Writable Gate (role-based handshake ordering)

tgcalls uses a custom SCTP association (via dc-sctp) over the signaling channel for reliable message delivery. `SignalingSctpConnection` wraps `DcSctpTransport` with a `SignalingPacketTransport` shim.

The SCTP handshake is ordered using DcSctpTransport's writable gate (`MaybeConnectSocket()`), mirroring how WebRTC PeerConnection uses DTLS writable state to control SCTP connection timing:

- **Caller** (`isOutgoing=true`): `SignalingPacketTransport` starts writable → `Connect()` fires immediately → sends INIT
- **Callee** (`isOutgoing=false`): starts not-writable → `Connect()` deferred → on first `receiveExternal()`, `setWritable(true)` fires `SignalWritableState` → `MaybeConnectSocket()` → `Connect()`

The callee's `Connect()` and processing of the caller's INIT happen synchronously within the same `BlockingCall` on the network thread (RFC 4960 §5.2.1 simultaneous-open).

Key files:
- `SignalingSctpConnection.cpp` — `SignalingPacketTransport` writable state, `setWritable()`, constructor takes `isInitiator`
- `InstanceV2Impl.cpp` / `InstanceV2ReferenceImpl.cpp` / `InstanceV2CompatImpl.cpp` — pass `_encryptionKey.isOutgoing` as `isInitiator`
- `third-party/webrtc/webrtc/media/sctp/dcsctp_transport.cc:662-667` — `MaybeConnectSocket()` gate (unmodified)

### Timer Tuning (CustomDcSctpSocket)

WebRTC's stock `DcSctpSocket` has a bug: `max_timer_backoff_duration` is wired to the T3-rtx (data retransmission) timer but **not** to the t1_init and t1_cookie (handshake) timers. The handshake timers use unlimited exponential backoff (1000, 2000, 4000, 8000ms...), causing the SCTP handshake to stall for 20+ seconds under packet loss with simultaneous-open (both sides call `Connect()`).

Fix: `CustomDcSctpSocket` (in `tgcalls/v2/`) is a copy of `DcSctpSocket` with the 6-line fix that passes `max_timer_backoff_duration` to the t1_init and t1_cookie timer constructors, and one more change, in `OnCookieTimerExpiry` (see "The first message travels with the COOKIE ECHO" below). A `CustomDcSctpSocketFactory` in `SignalingSctpConnection.cpp` creates it instead of the stock socket, with configurable timer overrides. WebRTC source is **untouched**.

Default signaling SCTP timer values (set in `SignalingSctpConnection::Options`):

| Setting | WebRTC Default | Signaling Override |
|---|---|---|
| `t1_init_timeout` | 1000ms | 400ms |
| `t1_cookie_timeout` | 1000ms | 400ms |
| `max_timer_backoff_duration` | 3000ms | 750ms |
| `max_init_retransmits` | 8 | unlimited (from `DcSctpTransport::Start`) |

Retry pattern: 400ms, 750ms, 750ms, 750ms... (~18 attempts in 15s). At 30% loss, 100% success rate over 5000 runs.

These values are configurable via JSON custom parameters (`config.customParameters`), read through
`SignalingSctpConnection::Options::fromCustomParameters` by every call version whose signaling
runs over SCTP:

| version | engine | SCTP signaling |
|---|---|---|
| 7.0.0, 8.0.0, 9.0.0 | `InstanceV2Impl` | no (`network_kcp_experiment` moves them onto it) |
| 10.0.0 | `InstanceV2ReferenceImpl` | no |
| **11.0.0** | `InstanceV2ReferenceImpl` | yes |
| **12.0.0, 13.0.0** | `InstanceV2Impl` | yes, unless `network_signaling_nosctp` |
| 14.0.0 | `InstanceV2CompatImpl` | no: 8.0.0's framing (`network_kcp_experiment` moves it onto SCTP); `dev/android`'s CompatImpl still runs 13.0.0's framing without SCTP |
| **18.0.0, 19.0.0** | `CallCoreHost` | yes |

Mind the names: `InstanceV2ReferenceImpl`'s "V2" signaling is the SCTP one, `InstanceV2Impl`'s
"V2" (8.0.0/9.0.0) is not, and its SCTP mode is "V3". Until 2026-10-27 only `InstanceV2Impl` read
the keys; `InstanceV2CompatImpl` gained them that day, and 11.0.0 and 18/19 later the same day
(tgcalls `8d5e7e0`). Before that those engines ran the defaults whatever the server sent.
- `network_sctp_t1_init_ms` — T1-init timeout (default 400ms)
- `network_sctp_t1_cookie_ms` — T1-cookie timeout (default 400ms)
- `network_sctp_max_backoff_ms` — max timer backoff cap (default 750ms)
- `network_sctp_send_before_connected` — hand messages to SCTP before the association is up (off
  unless the server sends `true`, for an A/B arm; see "The first message travels with the COOKIE
  ECHO")
- `network_sctp_fast_path` — send the first messages beside SCTP too (off unless the server sends
  `true`, for an A/B arm; see "The fast path")

An absent key, a non-number or a timer value outside 1–60000 ms (RFC 4960's RTO.Max) keeps the default;
a fraction is truncated. Before the range check a negative value silently ran dcsctp's own
1000/1000/3000 ms, and a seconds-for-milliseconds slip held the first INIT retransmission for
minutes. `//submodules/TgVoipWebrtc:signaling_sctp_options_test` pins this. The constructor takes
`Options` with no default, so a new engine cannot silently skip the overrides.

Every connection logs the values it runs with, e.g. `SignalingSctpConnection: initiator, t1_init
400 ms, t1_cookie 400 ms, max backoff 750 ms, send before connected 0, fast path 0`, so a call log shows whether
an override arrived.
Check an engine with `tgcalls_cli --mode p2p --version V --delay 5000-5000 --custom-params
'{"network_sctp_t1_init_ms":1500,"network_sctp_max_backoff_ms":3000}'` (same for
`--custom-params2`), V being one of the SCTP versions above. The callee's `adding data of 44 bytes`
lines, the caller's INIT retries, must arrive 1.5 s and then 3.0 s apart. With the defaults they
arrive 0.4 s, then every 0.75 s.

### The first message travels with the COOKIE ECHO

The handshake is four one-way signaling legs (INIT, INIT-ACK, COOKIE ECHO, COOKIE ACK). With
`network_sctp_send_before_connected: true` from the server (off by default, for an A/B test;
`Options::sendBeforeConnected`), `SignalingSctpConnection::send` hands messages to
`DcSctpTransport` before the association is up, and dcsctp queues them and sends the first packet's worth with
the COOKIE ECHO (RFC 9260 §5.1). The caller's first messages (11.0.0's offer; 13.0.0's
NegotiateChannels offer, 340 bytes, and InitialSetup, 248) therefore reach the callee after three
legs instead of five, and 11.0.0 connects after four legs instead of six. Only the sender changes:
every receiver must accept DATA after a COOKIE ECHO, and dcsctp's receive path (`HandleCookieEcho`,
then `HandleData` in the same packet) is the one iOS 13.2 and Android 13.2.1 ship.

**Unchanged peers.**
- 11.0.0 has signaled over SCTP since it appeared (tgcalls `9a0b378`, 2022-05).
- Every receiver traced uses dcsctp:
  - iOS: WebRTC's factory defaults to it, tgcalls only ever sets `WebRTC-DataChannel-Dcsctp/Enabled/`, and the build
    has had no usrsctp since 2022-11.
  - Android: its factory creates only dcsctp, and 13.2+ uses it directly.
  - Desktop: tg_owt's factory creates only dcsctp.
- The 2022 fork's dcsctp already dispatched the DATA after a COOKIE ECHO.
- Not run end to end against a real older build: the CLI is one binary.

- **The queued data lives in the TCB until acknowledged.** A COOKIE ECHO that makes the socket drop
  its TCB (RFC 9260 §5.2.4 cases A and B: a restarted peer, or a peer whose INIT and INIT-ACK carry
  different tags) would discard it with nothing left to resend it. tgcalls peers do not produce B:
  the callee's `Connect()` runs synchronously when its transport turns writable, before it handles
  the caller's INIT, so it answers every INIT with its connect tag and the simultaneous open lands in
  case D (TCB kept).

- **One packet before the COOKIE ACK.** dcsctp sends nothing else until the COOKIE ACK (MTU 1191,
  COOKIE ECHO chunk 52 bytes). 11.0.0's first offers are 708–723 bytes (366 production callers),
  so the offer and up to two candidates fit. Whatever does not fit waits for the COOKIE ACK, as all
  of it used to.
- **A lost first packet is resent whole.** `CustomDcSctpSocket::OnCookieTimerExpiry` marks
  outstanding data for retransmission (`HandleT3RtxTimerExpiry`) before resending the COOKIE ECHO.
  Stock dcsctp leaves that data to T3-rtx, which `TransmissionControlBlock` skips while T1-cookie
  runs: the offer then went out only after the COOKIE ACK and a backed-off T3, ~1.25 s after its
  first send. A connection that sent nothing before the association has nothing outstanding there
  and behaves as before.

Check a build with `tgcalls_cli --mode p2p --version 11.0.0 --delay 400-400 --custom-params
'{"network_sctp_send_before_connected":true}' --log-file …` (only the caller's value matters): the
caller logs `sent data of N bytes before the association is up`, and the callee's
`processSignalingData` for the offer comes 1.2 s after start, not 2.0 s.

### The fast path: the first messages beside SCTP

Even with the offer in the COOKIE ECHO, 11.0.0 needs four legs (INIT, INIT-ACK, COOKIE ECHO + offer,
answer); 8.0.0 needs two. With `network_sctp_fast_path: true` (off by default, for an A/B test;
`Options::fastPath`), `SignalingSctpConnection` also sends every message at once in an envelope
straight on the signaling channel until its own association is up, so the offer and the answer
cross in one leg each and 11.0.0 connects as fast as 8.0.0. SCTP still carries every message and
stays the reliable, ordered copy; both options can be on together. The code is
`signaling_fast_path` in `SignalingSctpConnection.{h,cpp}`.

- **Who sends envelopes.** The caller, whenever the option is on. The callee only once it has
  received one: then it also sends envelopes for what it sent before (13.0.0's callee sends its ICE
  candidates at start; without them 13.0.0 took four legs). A peer without the fast path, or with
  it off, never gets one from a
  callee, and the presence of the caller's envelope is the whole negotiation: no server or version
  change.
- **What an older peer does with one.** The envelope looks like an SCTP packet that dcsctp rejects
  whatever its checksum options: ports 0/0, magic `TGFP` where the verification tag goes, a fixed
  non-zero checksum and a chunk header of length 0. The receiver treats it as the peer's first packet
  (the callee's handshake starts) and logs one `DcSctpTransport…OnError(error=PARSE_FAILED,
  message=Failed to parse received SCTP packet)` per envelope, a handful at call start (5 for an
  11.0.0 audio call); the call then runs over SCTP as before. PARSE_FAILED on *every* packet is
  something else: two peers speaking different framings (see "InstanceV2CompatImpl").
- **Delivery: once each, in the sender's order.** The envelope carries the message's position in the
  sender's `send()` order, and SCTP delivers every message in that order, so the receiver's j-th SCTP
  message is position j. `signaling_fast_path::Receiver` delivers each position once from whichever
  copy comes first, holds an envelope that arrives ahead of a gap until the gap fills (from an
  envelope or from SCTP), and drops the other copy after comparing it byte for byte. A copy that
  differs means the positions no longer line up: SCTP's is delivered, the mismatch is logged
  (`does not match the fast-path message at its position`) and SCTP passes straight through for
  the rest of the call. Envelopes go to positions below 64 only.
- **The invariant it rests on: every `send()` enters the SCTP stream, in order.**
  `OnReadyToSend` keeps a failed message and every one after it queued, in order; a message missing
  from the stream would shift every later position.
- **Android:** the caller's first envelope is the callee's first incoming message, the one Android
  13.2.1 drops when it arrives before the call's native instance exists (`VoIPService.onSignalingData`);
  then the call falls back to SCTP. iOS queues it (`CallSessionManager`) and delivers it after the
  native context, and the engine's `start()`, exist.

### What the options measure

CLI, p2p, time to Established, all calls connected unless noted; "both" is both options on:

| fixed one-way delay | off (today) | send before connected | fast path | both |
|---|---|---|---|---|
| 11.0.0, 150 ms | 0.93 s | 0.62 s | 0.32 s | 0.32 s |
| 11.0.0, 400 ms | 2.43 s | 1.63 s | 0.82 s | 0.82 s |
| 13.0.0, 150 / 400 ms | 0.93 / 2.45 s | | 0.32 / 0.82 s | |
| 18.0.0, 150 / 400 ms | 1.00 / 2.51 s | | 0.37 / 0.90 s | |
| 8.0.0, for reference (no SCTP) | 0.31 / 0.83 s | | | |

- Mixed pairings at 150 ms: a fast-path caller against a callee without it 0.93 s (as today), 0.62 s
  if the caller also sends before connected; a callee with it against a caller without it 0.93 s.
- 30% signaling loss, 150 ms, 60 calls each, 11.0.0: off p50 1.84 s / p90 3.10 s; send before
  connected 1.16 / 2.29 s; fast path 0.33 / 1.84 s; both 0.62 / 1.43 s (8.0.0: 0.32 / 5.17 s, 53/60
  connected within 10 s). At 30% loss the offer's and answer's envelopes both arrive in ~49% of calls,
  so the median sits at the edge of the two-leg bucket (31/60 and 28/60 calls there); above it "both"
  is faster, its SCTP copies arriving two legs earlier.
- Reordering (random 0–600 ms delay): 30 calls each with cameras at start, off and both, all with
  video both ways and no mismatch; 13.0.0 with cameras at start and mid-call, 20 each, the same.
  `android-late-cam`'s shape, 30 each: the callee received video in 23 calls off, 30 with both on
  (the offers no longer reach the callee together behind the handshake).
- The CLI's signaling bridge looks the target side up when a packet arrives and holds packets for a
  side main() has not wired yet; a packet emitted while the callee was being created used to vanish
  and cost an INIT retransmission (0.4 s).

`network_signaling_nosctp` drops the SCTP layer altogether (`ExternalSignalingConnection`, same
gzip + `encryptRawPacket` framing). It changes the wire, so every engine that speaks 13.0.0's
signaling must honour it: `InstanceV2CompatImpl` does wherever it runs that framing (13.0.0, or any
version under `network_kcp_experiment`); a side that ignored it sent SCTP INITs its peer could not
parse.

Key files:
- `tgcalls/v2/CustomDcSctpSocket.h/.cpp` — patched `DcSctpSocket` copy (timer backoff, `OnCookieTimerExpiry`)
- `tgcalls/v2/SignalingSctpConnection.h/.cpp` — `CustomDcSctpSocketFactory`, option plumbing, `Options::fromCustomParameters`, sending before the association, `signaling_fast_path`
- `tgcalls/v2/SignalingFastPathTest.cpp` (`//submodules/TgVoipWebrtc:signaling_fast_path_test`) — the envelope (dcsctp must reject it under every checksum option) and the receiver's ordering and duplicates

## InstanceV2CompatImpl (version 14.0.0)

A 13.0.0-protocol endpoint whose media engine is a WebRTC PeerConnection. It speaks `InstanceV2Impl`'s
signaling (`InitialSetupMessage`, `NegotiateChannelsMessage`, `CandidatesMessage`, `MediaStateMessage`)
and interoperates with itself and with `InstanceV2Impl`. Under **its own version, 14.0.0, it speaks
8.0.0's wire**: the server serves 14.0.0 to one end of a call and 8.0.0 (`InstanceV2Impl`) to the
other, an A/B of this engine against unchanged 8.0.0 clients. Constructed as 7.0.0, 8.0.0, 9.0.0,
12.0.0 or 13.0.0 (the CLI's `compat:` versions) it talks to an unchanged client of that version.
Design record: telegram-ios `docs/superpowers/specs/2026-10-11-tgcalls-compatimpl-v2-protocol-design.md`.

### The framing is chosen by `descriptor.version`

Only the signaling framing differs between `InstanceV2Impl`'s versions (`_signalingProtocolVersion`
is its one version-dependent branch); messages, channel protocol and glare rules are the same since
2022-03, before 8.0.0 existed, and the message parser is unchanged since 8.0.0 shipped (2022-05)
apart from the rotation-field fix and the empty-ssrc-group check. CompatImpl mirrors the map, and
gives its own version the framing of the peer it is served against
(`tgcalls/v2/CompatSignalingFraming.h`, pinned by `//submodules/TgVoipWebrtc:compat_signaling_framing_test`):

| version | framing | transport |
|---|---|---|
| 7.0.0 | `encryptRawPacket`, no gzip | `ExternalSignalingConnection` |
| 8.0.0, 9.0.0, **14.0.0** | EncryptedConnection's reliable messages (`prepareForSendingRawMessage(msg, true)` / `handleIncomingRawPacket`, seq + acks + resends after 3–5 s), no gzip | `ExternalSignalingConnection` |
| anything else (12.0.0, 13.0.0) | gzip + `encryptRawPacket` | SCTP, or bare under `network_signaling_nosctp` |

`network_kcp_experiment` moves any version to the last row, as in `InstanceV2Impl`; both ends get
the same custom parameters, so it is how a 14.0.0 end talks to a 13.0.0 one. An unknown version is
V3 here and V2 in `InstanceV2Impl`. 9.0.0 was SCTP-framed from 2022-05 to 2023-04, so a 9.0.0
client built in that window speaks V3 and will not interoperate (with `InstanceV2Impl` either).

**Each end frames by its own version, and nothing in-band names the peer's.** Each end builds
`library_versions[0]` of the `phoneCall` the server sends *it* (`CallSessionManager.swift`), and
the server may send the two ends different versions, as its v8 + v14 A/B does. So a version's
framing must be the framing of the peer it is served against. `Meta::Create` builds whatever the
client registered for the version, and `Meta::RegisterOne` keeps the *first* registration: the app
registers `InstanceV2Impl` first and CompatImpl's `GetVersions` lists only 14.0.0, so 8.0.0 always
gets `InstanceV2Impl`. The CLI runs CompatImpl under another version with `--version compat:8.0.0`.

**A 14.0.0 build without `CompatSignalingFraming.h` speaks 13.0.0's framing** (gzip over SCTP).
Against an 8.0.0 end no message crosses either way: its side logs `DcSctpTransport…OnError(error=PARSE_FAILED`
for every peer packet, the 8.0.0 side `ERROR! Bad incoming data hash.`, and the call ends
not_inited whatever the network (every call of the 2026-11-06 production sample,
`getlogstgcalls/analysis/FINDINGS-v14-v8.md`). It fails the same way against a 14.0.0 build that
has the map. Serve 14.0.0 only to builds that have it: tgcalls `d96e244` or a cherry-pick of it.

**The target is "compat + 8.0.0 no worse than 8.0.0 + 8.0.0"**, against clients that cannot change.
`tools/cli/run-parity-tests.sh` measures exactly that (CompatImpl as caller and as callee against
8 ↔ 8, per scenario: failures with a Fisher p, first audio and first video per side); `-c 14.0.0`
runs the served pairing, 14.0.0 against 8.0.0. Two CompatImpl defects stood between the framing
alone and parity; both are fixed, and both are V2-only, so they apply to 14.0.0 and not to 12.0.0
or 13.0.0:

- **A message sent with nothing queued had no resend timer.** `EncryptedConnection` arms its 5 s
  resend timer only from a packet sent while an earlier message still waits for its ack
  (`prepareForSendingMessageInternal` calls `appendAdditionalMessages` before queueing the new
  message, and that returns early on an empty queue). `InstanceV2Impl` never meets it for answers:
  it answers synchronously, ahead of the ack packet for the offer, and that packet arms the timer.
  CompatImpl answers from the PeerConnection's callbacks, after the ack, so a lost answer was resent
  only when something else went out — never, in a quiet call: the callee then never sent the video
  it had just offered (4/48 vs 0/48 as callee) and every later exchange was skewed. CompatImpl now
  sends one service packet (`prepareForSendingService(0)`, ~21 bytes) after each V2 message, which
  arms the timer. 8.0.0's *own* offers keep the quirk (resent only inside its next ack); that is
  part of the baseline.
- **An offer sent right behind an answer crossed the callee's.** A 13.0.0-protocol callee keeps its
  changes while its offer awaits our answer and offers them the moment the answer lands; an offer
  sent straight after the answer crossed it, and the callee drops its offer for good (see "Known
  limitation"). With V2's 3–5 s resends changes pile up behind a lost answer, so this was common.
  As caller, under V2, CompatImpl holds its own offers for 1 s after sending an answer
  (`kPostAnswerOfferHoldMs`; the callee's offer arrived 0.2–0.3 s after the answer in the CLI, so it
  is sized for that plus margin — real signaling RTT may be larger). CompatImpl also cannot apply a
  NegotiateChannels before the peer's InitialSetup, which 8.0.0 sends after its offer and resends
  3–5 s after a loss; that wait is what most often put our answer and our camera offer back to back.

Measured 2026-10-27, against today's `InstanceV2Impl` under 8.0.0 (not a 2022 binary), on a shared
host under heavy load:

- `run-parity-tests.sh`, all eight scenarios (528 calls, `-j 16`): no failure in any scenario
  without signaling loss (delay, cameras at start and mid-call, mute), in either role; at 30% loss
  audio-only and with cameras at start, at most one failure per pairing (0–1 vs 0–1). As **caller**
  CompatImpl connects and gets first audio and video 0.06–0.16 s later at p50 in the no-loss
  scenarios: applying the callee's answer and offer and answering it are three PeerConnection
  operations where `InstanceV2Impl` answers synchronously (measured under heavy host load, which
  inflates them). As callee it is level or faster on every timing.
- The stress case (30% loss, cameras at 3 s / 5 s), 64 calls per arm at `-j 6`: the callee's video
  is lost in 33/64 with CompatImpl as caller vs 32/64 for 8 ↔ 8 (p = 0.50), 44/64 (p = 0.02) without
  the post-answer hold; the caller's video in 1/64 vs 2/64; callee first video within 6.5 s 26/64 vs
  25/64. CompatImpl as callee: 1/64 and 0/64 against 32/64 and 2/64, since it re-offers after
  yielding.
- Earlier batches (32–64 calls in parallel, before the CLI read its counts before teardown) are not
  comparable: an overloaded host stalled teardowns for minutes while media kept flowing, which
  counted late media as received.
- 7.0.0 has no ordering at all: at 100–300 ms random delay a callee's offer overtakes its own answer
  and the caller ignores it as glare. 7 ↔ 7 loses the callee's video in 4/6 runs, CompatImpl in either
  role 2/4 (before the two fixes above, which do not apply to V1). 9.0.0 connected with video both
  ways in 4/4 per role.

```
PeerConnection <-> SignalingTranslator <-> EncryptedConnection <-> SignalingSctpConnection
```

### The protocol it implements (ContentNegotiation.cpp, InstanceV2Impl.cpp)

- Media is a set of **one-way channels**. An offer lists the sender's **own outgoing channels, the
  complete set** (the receiver replaces what it had). An answer **echoes the offer's exchangeId** and
  lists the offerer's channels it accepted (offerer's ssrc). **Each side offers its own channels**:
  the callee answers the caller's first offer and then offers its own.
- A NegotiateChannels is an answer iff a local offer is pending and its exchangeId matches;
  everything else is an offer. Never decide by role. On glare the caller ignores the remote offer
  and the callee drops its own and answers.
- The data channel is **never negotiated**: SCTP on port 5000 over the same DTLS (or mtproto)
  transport, max message 262144, stream 0, caller opens with DCEP. 13.0.0 sends MediaState **only**
  on it and parses every data-channel text message as signaling.
- DTLS: caller client, callee server, for the whole call. 13.0.0 applies `setup` from every
  InitialSetup it receives, so a mid-call `actpass` from a callee would flip a 13.0.0 caller's role.
- 13.0.0 sends its InitialSetup **asynchronously, after** the answer and offer that need it.

### How CompatImpl maps it onto JSEP

The local PeerConnection negotiates against a remote description `SignalingTranslator` synthesises;
two 14.0.0 PeerConnections never see each other's SDP, only the wire.

- Outgoing audio and video are `kSendOnly` transceivers; remote channels get the `kRecvOnly`
  transceivers PeerConnection creates when it applies a remote offer. One video transceiver per call:
  camera off is `kInactive` with no track (the channel drops out of the next offer), camera on reuses it.
- Remote channel m-lines get mids of our choosing (`r<ssrc>`); the remote description's m-line order
  follows our local one, new remote channels appended. The caller's data channel section is accepted
  in every remote description (a callee's first remote offer adds one, mid `d`).
- **Invariants nothing enforces at compile time:**
  - **The MID / RID / repaired-RID header extensions are stripped everywhere.** Mids are local to each
    side and `RtpDemuxer` drops RTP carrying a MID it does not know (`rtp_demuxer.cc:297`).
  - **A section the peer only receives carries no ssrc.** `convertSignalingContentToContentInfo` adds
    `content.ssrc` unconditionally; two ssrc-0 streams in one BUNDLE group fail demuxing
    (`Failed to set up audio demuxing for mid='1'`).
  - **Rejected m-lines stay out of the BUNDLE group.**
  - **The remote `setup` is pinned by role** (remote `passive` for our caller, `active` for our
    callee) and our InitialSetup's `setup` is `actpass`/`passive` by role, never from our SDP.
  - **InitialSetup is applied on receipt**, not in order with NegotiateChannels: it is the peer's
    current ICE agent, and 13.0.0's arrives after its answer (a queued setup deadlocked 14→13).
  - **Remote NegotiateChannels are classified on receipt** (the pending exchangeId is cleared there,
    so the offer that trails an answer is not mistaken for glare) **and applied one at a time**,
    only while no SetLocal/RemoteDescription is in flight and no answer is owed.
  - Candidates are parsed with an empty mid and m-line 0: our mids are not the peer's.
  - A remote offer that fails SetRemoteDescription is not rolled back and needs no repair: the
    translator has already recorded its channels, but every remote offer resets `isOffered` and
    rebuilds the m-line list from the local description, and `makeAnswer` (which reads the
    remembered exchangeId) runs only after a successful SetRemoteDescription(offer) and
    SetLocalDescription(answer).
- Offers: either side, from `requestRenegotiation` (renegotiation-needed, capture change, ICE
  restart, an unassociated transceiver after a rollback), only from a quiet `kStable`. The callee
  waits for the caller's first offer; the caller waits (up to 10 s) for the callee's first offer, or
  under loss a crossing camera offer makes a 13.0.0 callee drop its audio offer for good.
- A failed remote answer rolls our offer back (a caller in have-local-offer would ignore every remote
  offer), a failed local answer rolls the remote offer back; automatic re-offers stop after 3
  consecutive failures.

### Known limitation (13.0.0's, not ours)

When both sides turn a camera on within one signaling round trip and the peer is a 13.0.0 callee,
the caller-wins rule makes that callee drop its offer, and 13.0.0 never re-offers (its
`_needNegotiation` was cleared when the offer was made): its camera stays unnegotiated until its next
camera change. 13 ↔ 13 does the same (5/8 at 30% signaling loss with both cameras toggled 2 s apart;
14 → 13 measured identically). 14 ↔ 14 is not affected: a CompatImpl callee re-offers after yielding.
Under 8.0.0's framing a CompatImpl caller holds its offers for 1 s after each answer, which removes
the crossings it would otherwise add (see "Legacy call versions"); the ones 8 ↔ 8 has remain.

### Testing

`tgcalls_cli` p2p prints `Remote media state` and, with `--video`/`--video-late`, `Video frames`
per side; "exit 0" alone never proved two-way media here. A healthy run: two audio send SSRCs (three
after a callee glare rollback), two signalled audio receive streams, no `Description failed`, one
`OPEN_ACK`, media state and frames both ways.

```bash
# the served pairing, both roles, join-time and mid-call cameras (callee at 3 s, caller at 5 s)
tgcalls_cli --mode p2p --version 14.0.0 --version2 8.0.0 --duration 10 --video-late --log-file …
tgcalls_cli --mode p2p --version 8.0.0 --version2 14.0.0 --duration 10 --video --log-file …
# against 13.0.0 (13.0.0's framing: compat:13.0.0, or 14.0.0 with network_kcp_experiment on both ends)
tgcalls_cli --mode p2p --version compat:13.0.0 --version2 13.0.0 --duration 10 --video-late --log-file …
# lossy signaling
tgcalls_cli --mode p2p --version 14.0.0 --duration 25 --drop-rate 0.3 --delay 50-200 --video-late
```

Measured 2026-10-11, when 14.0.0 ran 13.0.0's framing (the 14.0.0 ↔ 13.0.0 pairings are
`compat:13.0.0` today; 8 runs each): field-like delay (`--delay 100-300`) 8/8 in all six
pairing/video combinations; 30% loss with `--video`, audio-only, and 14 ↔ 14 `--video-late` 8/8;
`network_use_mtproto` on both ends works in all three pairings (data channel included, zero DTLS
handshakes). **Not exercised: the caller's ICE restart**, and with it every path that only a
credential change reaches: a second InitialSetup on the wire (each run above sends exactly one per
side), 13.0.0's `setRemoteParams` with a new ufrag mid-call, and PeerConnection detecting the
restart in a synthesised description. The CLI cannot fail ICE in p2p.

**A 14.0.0 build from before 2026-10-11 does not interoperate with one after it**, and the mixed
pairing is worse than old ↔ old. An old callee answers with its own counter (`exchangeId` 0), which
a new caller classifies as an offer and ignores as glare while its own offer is pending; the new
caller never leaves have-local-offer and **no media flows either way**. An old caller never applies a
new callee's offer (it needs an InitialSetup with every NegotiateChannels). Both are 14.0.0 on the
wire, so before serving 14.0.0 either bump the version string or wait until no pre-2026-10-11 build
can be selected for it.

Also ported 2026-10-11 from `InstanceV2ReferenceImpl`'s June–September fixes: ICE `failed` is not
terminal (caller-only `RestartIce`, 5 s throttle), Failed comes from a 20 s watchdog armed at start,
Reconnecting is debounced 2 s, a baseline network record is emitted at start, `onTransceiverRemoved`
finds the transceiver by receiver, and it reads `network_reflector_resolve_remote_candidate_ip` and
`network_use_mtproto`. Deliberately not ported: 11.0.0's `AddTrack` transceivers (`network_reference_use_addtrack`,
default on there since 2026-10-12; tgcalls `CLAUDE.md` "Do not implement" for CompatImpl) and `network_reference_allow_hostname_ice_servers` (`SocketAddress::IsComplete()`
is already true for a hostname with a port, so the gate it lifts never dropped a hostname).

Ported 2026-10-27, from the other engines:

- **13.0.0's signaling options**: `network_sctp_t1_init_ms` / `_t1_cookie_ms` / `_max_backoff_ms`
  and `network_signaling_nosctp` (see "SCTP Signaling" above), read wherever CompatImpl runs 13.0.0's
  framing (`compat:13.0.0`, or 14.0.0 under `network_kcp_experiment`; 14.0.0 alone has no SCTP).
  With `--drop-rate 1.0` and the timers set to 1500/3000 the caller's INITs go out at 0, 1.5, 4.5,
  7.5 s, as 13.0.0's do (the defaults: 0, 0.4, 1.17, 1.91 s).
- **Mute stops the audio send stream** (`applyOutgoingAudioMuteState`, the sender's
  `encodings[0].active`), as 13.0.0's `OutgoingAudioChannel::setIsMuted` does and as
  `GroupInstanceReferenceImpl` was fixed to on 2026-09-15. A disabled track alone kept encoding and
  sending a zeroed Opus stream for the whole time the user was muted. No renegotiation; the ADM
  microphone mute is not applied (13.0.0's 1:1 path does not either). Check: `--mute-participants 0
  --unmute-after 4 --log-file …` must show the muted side's `AudioSendStream::Start` and `First audio
  RTP packet sent to pacer` only after the `tgcalls_cli: unmuting` marker. 11.0.0 still mutes by
  disabling the track.

  **`active` does not survive a rollback by itself, so `onNegotiationStepCompleted` re-applies it.**
  `RtpSenderBase::SetSsrc` applies the sender's init encodings once; a rollback
  (`sdp_offer_answer.cc`, `set_init_send_encodings`) restores the ones saved at the transceiver's
  first `SetLocalDescription`, and the re-sent offer applies them to a new SSRC, whatever the mute
  state is by then. A callee that unmuted between its first offer and a glare stayed **silent for the
  rest of the call** (a callee muted in that window would send again). Reproduce:
  13.0.0 → compat:13.0.0, `--delay 0-1200 --mute-participants 1 --unmute-after 3`, caller camera swept with
  `--video-late-caller-ms 1000…4000` (the 13.0.0 caller's camera offer crosses the callee's first
  audio offer in ~27 of 31 runs): without the re-apply the callee's last audio SSRC never logs
  `AudioSendStream::Start` in 1, 17 and 11 of 31 runs for an unmute at 2, 3 and 4 s; with it, 0.

  **The video encoding is re-applied the same way** (`reapplyOutgoingVideoEncodingIfReset`): a camera switched
  to a screen share while its first offer was pending went out with the camera's encoding (1228800 bps, no
  frame-rate cap) for the rest of the call once a glare rolled that offer back. Each step reads the sender's
  encoding back and logs `a negotiation step reset the outgoing video encoding … applying it again` when it
  differs. Reproduce: 13.0.0 → compat:13.0.0, `--delay 300-300 --video-late-caller-ms 4000 --video-late-callee-ms
  4000 --video-screen-callee-ms 4100` (the two camera offers cross): without the re-apply every later step
  reads 1228800 back, 5 of 5 runs (switch at 4050…4250 ms); with it, one reset right after the rollback and
  2000000 (the screen capture's cap) from then on. Camera-only and screen-only calls never log it.

Checked and not needed here: 11.0.0's DTLS-role backstop (2026-10-12) — `SignalingTranslator` pins
`setup` by role in both directions, so a rejected answer cannot leave this engine without a role or
make both sides clients; its `OnRenegotiationNeeded` → `requestRenegotiation` (2026-10-22) and the
initial camera folded into the first offer (2026-09-17) were already in the 2026-10-11 rewrite.
From the Android branch (`github/dev/android`, `45fc400`): its `InstanceV2Impl::setVideoCapture`
reorder concerns 13.0.0's separate screencast channel, which this engine does not have, and its
`audioLevelsUpdated(float, float)` is an Android-only API change. Neither PeerConnection engine
fires `audioLevelUpdated` (13.0.0 does, from a raw audio sink): an older gap, not a recent fix.

Key files:
- `tgcalls/v2/InstanceV2CompatImpl.h/.cpp` — engine, negotiation queue, glare rules
- `tgcalls/v2/SignalingTranslator.h/.cpp` — the 13.0.0 protocol ↔ JSEP mapping
- `tgcalls/v2/Signaling.h/.cpp` — shared conversion functions (`convertContentInfoToSignalingContent`, `convertSignalingContentToContentInfo`)

## GroupInstanceCustomImpl (Group Calls)

The other group call implementation, in `tgcalls/group/GroupInstanceCustomImpl.cpp` (~4700 lines): the app's fallback, and the engine of stream calls and ReplayKit shares (see "Selection in the app" below). Uses a client-server model with an SFU, unlike 1:1 calls which are peer-to-peer.

### Protocol Stack
- **Join signaling**: JSON over application layer (`emitJoinPayload` → app sends to SFU → `setJoinResponsePayload`)
- **Transport**: ICE + DTLS-SRTP over UDP (standard WebRTC transport, NOT PeerConnection)
- **Media**: RTP/RTCP with Opus audio (48kHz, 2ch, 32kbps), optional VP8/H264/VP9 video
- **Control**: SCTP data channel over DTLS for Colibri protocol (video constraints, debug messages)

### Join Flow
1. Client calls `emitJoinPayload()` → generates JSON with audio SSRC, ICE ufrag/pwd, DTLS fingerprint
2. Application sends JSON to SFU server
3. Server responds with its ICE candidates, DTLS fingerprint, video codec info
4. Client calls `setJoinResponsePayload(json)` → ICE/DTLS negotiation begins
5. On connection: `networkStateUpdated` callback fires

### Participant Discovery
- Unknown SSRC arrives in RTP → `receiveUnknownSsrcPacket()` → `maybeRequestUnknownSsrc(ssrc)`
- App's `requestMediaChannelDescriptions` callback queries server for SSRC→participant mapping
- `addIncomingAudioChannel(ssrc, userId)` creates decoder channel

### Colibri Data Channel Messages
```json
// SFU → Client
{"colibriClass": "SenderVideoConstraints", "videoConstraints": {"idealHeight": 360}}

// Client → SFU
{"colibriClass": "ReceiverVideoConstraints", "defaultConstraints": {"maxHeight": 0},
 "onStageEndpoints": ["endpoint1"],
 "constraints": {"endpoint1": {"minHeight": 180, "maxHeight": 720}}}
```

Heights are on the layer scale 180/360/720 (thumbnail/medium/full): `minHeight` from the channel's
`minQuality`, `maxHeight` from its `maxQuality`, and every `maxQuality == Full` endpoint is listed in
`onStageEndpoints` (`maybeUpdateRemoteVideoConstraints`). Both engines must send exactly this shape;
see "Receiver video constraints" under ReferenceImpl for what happened when one did not.

### Key Files
- `tgcalls/group/GroupInstanceCustomImpl.h/.cpp` — main implementation
- `tgcalls/group/GroupNetworkManager.h/.cpp` — ICE/DTLS/SRTP transport
- `tgcalls/group/GroupJoinPayloadInternal.h/.cpp` — join JSON serialization

## GroupInstanceReferenceImpl (PeerConnection-based Group Calls)

The app's default group call implementation, which uses standard WebRTC PeerConnection instead of the manual ICE/DTLS/SRTP management in `GroupInstanceCustomImpl`. Supports both audio and video (H264 simulcast). Implements the same `GroupInstanceInterface`.

**Selection in the app:** the default, decided by `GroupCallEngineSelection` when `PresentationGroupCall.swift` creates the call context (a running call keeps its engine). The `ios_calls_group_custom_impl` app-config killswitch (non-zero) and Debug Settings ▸ "Group calls: custom engine" (`ExperimentalUISettings.groupCallCustomEngine`) go back to `GroupInstanceCustomImpl`; "screen share as camera" keeps the reference engine whatever they say. A share fed by the ReplayKit extension alone stays on the custom engine. Stream-audio calls (an RTC live story's viewer; RTMP streams have no engine) always use the custom engine: the reference engine has no connection modes (its `setConnectionMode` does nothing), and a stream's viewer is always a broadcast listener. A large voice chat's listener on the reference engine plays broadcast through the app's listener session all the same; that pairing has not been run on a real call.

**Reference-engine calls wrote EMPTY log files until 2026-09-08.** The constructor built its
`LogSinkImpl` and the destructor called `RemoveLogToStream` on it, but nothing ever called
`AddLogToStream` — so every `log-<date>.log` produced by a call on this engine was zero bytes,
and no reference-engine call could be diagnosed from a log at all. If you are looking at a bug
report with empty call logs interleaved with populated ones, the empty ones are this engine.

### Architecture

```
GroupInstanceReferenceImpl
  └── PeerConnection (single, to SFU)
        ├── sendrecv audio transceiver (outgoing audio)
        ├── sendonly video transceiver (outgoing H264 simulcast, SDP-munged SSRCs)
        ├── recvonly audio transceivers (one per remote SSRC, added dynamically)
        ├── recvonly video transceivers (one per remote endpoint, added dynamically)
        └── data channel ("data", for ActiveVideoSsrcs and Colibri video constraints)
```

### How It Differs from CustomImpl

| Aspect | CustomImpl | ReferenceImpl |
|--------|-----------|---------------|
| Transport | Manual ICE/DTLS/SRTP via GroupNetworkManager | WebRTC PeerConnection |
| SDP | None (custom JSON protocol) | Local SDP construction, translates to/from JSON |
| SSRC discovery | `unknownSsrcPacketReceived` on raw RTP | Audio: the packets `RtpDemuxer` drops, via the `OnUnDemuxableRtpPacket` seam — the only path; mid=0 is sendonly and payload-type demuxing is off (see below). Video: `ActiveVideoSsrcs` data channel message from SFU |
| Audio channels | Manual `IncomingAudioChannel` per SSRC | PeerConnection recvonly transceivers |
| Audio levels | RTP header extension parsing | Per-receiver `GRAudioLevelSink` reading real PCM levels |
| Video outgoing | Manual `cricket::VideoChannel` with direct SSRC control | PeerConnection sendonly transceiver + SDP munging for simulcast SSRCs |
| Video incoming | Manual `IncomingVideoChannel` per endpoint | PeerConnection recvonly transceivers with SSRCs in answer |
| Video decode | Manual decoder lifecycle | PeerConnection handles internally |
| Code size | ~4700 lines | ~1500 lines |

### Join Flow (SDP Translation)

1. Create PeerConnection with a **sendonly** Opus audio transceiver (mid=0 never receives), sendonly video transceiver (no track), and data channel; `RTCConfiguration::disable_payload_type_demuxing = true`
2. `createOffer` → munge video SSRCs (replace PeerConnection's auto-generated SSRCs with pre-allocated simulcast SSRCs) → `SetLocalDescription` → extract ICE/DTLS params from local SDP
3. Serialize as JSON (same format as CustomImpl): `{ssrc, ufrag, pwd, fingerprints, ssrc-groups}`
4. Parse SFU response JSON → construct `JsepSessionDescription("answer")` programmatically via `cricket::SessionDescription` API (no SDP string parsing)
5. `SetRemoteDescription` → ICE/DTLS connects via PeerConnection internals
6. Add remote ICE candidates via `AddIceCandidate` after `SetRemoteDescription`
7. Activate outgoing video: attach `FakeVideoTrackSource` track to the existing sendonly transceiver via `sender()->SetTrack()` — no renegotiation needed

### Dynamic Participant Handling

**Audio (one recvonly m-line per SSRC, discovered from dropped packets):**
1. The first packet for an unknown SSRC X matches no m-line: mid=0 is sendonly, every recvonly audio m-line signals its own SSRC, the answer carries no MID extension and payload-type demuxing is disabled for the PeerConnection (`RTCConfiguration::disable_payload_type_demuxing`, a seam). `RtpDemuxer` drops it and `RtpTransport` reports the drop through `PeerConnectionObserver::OnUnDemuxableRtpPacket` (another seam), parsed and SRTP-unprotected, on the network thread.
2. `GRPeerConnectionObserver::onUnDemuxableRtpPacket` matches payload type 111 (Opus is pinned in group calls, so audio is identifiable without parsing the payload), reads `packet.Ssrc()`, de-dupes under `AudioSsrcTap`, and posts `handleDiscoveredAudioSsrc(X)` to the media thread. Nothing is buffered; CustomImpl does not buffer either (`MissingSsrcPacketBuffer` is vestigial), so X is inaudible until step 4, as it is there.
3. `handleDiscoveredAudioSsrc(X)` inserts X into `_remoteSsrcs` with a fresh mid, fires `_requestMediaChannelDescriptions({X}, ...)` (matches CustomImpl's contract), and calls `scheduleDiscoveryRenegotiation()` (250 ms debounce).
4. After the debounce, `renegotiate()` adds a recvonly audio transceiver bound to mid=`_nextMid++` for every entry in `_remoteSsrcs` that doesn't have one. `buildRemoteAnswer` includes X on the new m-line; each recvonly transceiver gets its **own** `SetDepacketizerToDecoderFrameTransformer` instance (pass-through, or the e2e decryptor), installed right after `AddTransceiver` and before the SDP cycle assigns the signaled SSRC.
5. `onRenegotiationComplete` runs `wireRemoteAudioLevelSinks()`, attaching a `GRAudioLevelSink` per receiver; that sink is the only source of the participant's level, so a receiver that never gets packets is a participant who is never shown speaking.

Measured with the CLI (3 reference participants): first level data ~280 ms after the first dropped packet (the debounce plus one offer/answer), versus immediate playback when mid=0 still received. CustomImpl pays the same delay.

The `colibriClass=ActiveAudioSsrcs` data-channel mechanism (test-SFU only) was removed. Removed-SSRC handling is the same as CustomImpl: stale recvonly transceivers stay in the SDP indefinitely; participant departures are tracked at the application layer (MTProto).

**Why mid=0 must not receive (history).** Until 2026-09-19 mid=0 was sendrecv and acted as WebRTC's
catch-all: unknown SSRCs were routed to it by payload type, the voice channel created an unsignaled
`WebRtcAudioReceiveStream` per SSRC, and a `GRAudioFrameTransformer` registered as mid=0's
`unsignaled_frame_transformer_` reported each SSRC on first sight while the frame played through.
That design failed twice:

1. *It died at the first renegotiation* (fixed 2026-09-08 with the un-demuxable tap).
   `SdpOfferAnswerHandler::UpdatePayloadTypeDemuxingState` disables payload-type demuxing for a
   BUNDLE group as soon as two receiving m-lines of one kind advertise the same payload type, and
   every audio m-line here advertises Opus 111, so the first discovery renegotiation tripped it
   permanently; a participant who started sending afterwards was dropped by `RtpDemuxer` before any
   stream existed and was inaudible for the rest of the call.
2. *The reset raced the packets in flight* (found 2026-09-19 in the CLI, fixed by this design). The
   same renegotiation calls `ResetUnsignaledRecvStream()` on mid=0 — but a packet the network thread
   had already handed to the worker recreated an unsignaled stream right after the reset, mid=0 was
   never reset again, and that stream kept the SSRC's binding in the Call's `RtpDemuxer`. The
   dedicated m-line added for the SSRC then logged `Sink could not be added for SSRC=...`: the
   participant stayed audible through the stray stream but their `GRAudioLevelSink`, on the dead
   receiver, never fired, so peers never saw them as speaking. In a 3-participant run 2 of 6 level
   sinks were dead. With mid=0 sendonly there is no channel for WebRTC to create such a stream on,
   and with payload-type demuxing off the lone recvonly m-line cannot become the catch-all either
   (it did, for a late unmuter, in the first attempt at this change — `unmute-after` scored 0/2).

An app-side roster (`addSsrcs` from the participant list) was implemented first and rejected: this
engine adds one recvonly m-line per SSRC and a voice chat's roster runs to thousands.

CLI regression: `--mute-participants N --unmute-after S`, with **nothing signalled to the peers** at
the unmute — they must notice the SSRC from the media alone. Before the fix a mixed group scored
`Late unmute heard: 1/2` and the reference receiver never logged `queued discovered audio SSRC` for
the late SSRC at all; the same late unmute with no prior renegotiation passed, which is what proved
the trigger was the renegotiation rather than the lateness.

**Mute must stop the stream, not silence it (2026-09-15).** `setIsMuted` used to call only
`_outgoingAudioTrack->set_enabled(false)`. In WebRTC that reaches `ChannelSend::SetInputMute`, which
zeroes the samples but keeps encoding and sending, so a muted reference participant still emitted a
full Opus stream (~50 packets/s at level 0) — invisible to every level-based check and to the peers,
but paid for by the SFU and every receiver. What actually starts and stops the `AudioSendStream` is
the sender's `encodings[0].active` (`WebRtcAudioSendStream::UpdateSendState`; note this vendored
WebRTC starts the stream even with no source, so `SetTrack(nullptr)` would NOT stop it).
`applyOutgoingAudioMuteState()` toggles it through `GetParameters`/`SetParameters` with no
renegotiation — the PeerConnection counterpart of CustomImpl's `Enable(!_isMuted)` — keeps the
track disabled, and applies the ADM microphone mute as CustomImpl's `onUpdatedIsMuted` does (on iOS
that is the system mute, which is also what drives the muted-speech hint; the reference engine never
engaged it before). It also runs from `start()` so the stream is stopped from the first negotiation,
via the sender's init parameters. Stopping the only send stream makes `AudioState` stop ADM
recording, exactly as CustomImpl's muted state does; the muted-speech detector lives in the audio
unit, not in the recording path, so it is unaffected. CLI regression: `--mute-participants` now
fails on `Muted audio leaks` (audio RTP counted at the SFU per SSRC) — 456 packets before, 0 after.

**Outgoing Opus frame duration is decided in `buildRemoteAnswer` (2026-09-15).** WebRTC derives the
send codec from the *remote* answer (`VoiceChannel::SetRemoteContent_w`), and this engine fabricates
that answer itself, so the Opus `ptime` written there is the frame duration we send. Without it the
encoder used WebRTC's 20 ms default: ~50 packets/s, three times the iOS CustomImpl (which requests
120 but is clamped to 60 because this build no longer defines `WEBRTC_OPUS_SUPPORT_120MS_PTIME` —
active from 2021-06 until the 2024-03-15 Opus 1.5.1 upgrade commented it out, for no stated reason
and in exchange for `WEBRTC_OPUS_SUPPORT_DRED`/`WEBRTC_OPUS_USE_CODEC_PLC`, which no source consumed;
the Opus DRED patch removed both on 2026-11-26 and builds libopus 1.6.1 with `--enable-dred`) and six times Android and desktop, whose builds
keep the define and really send 120 ms frames. The answer now carries `ptime=60; maxptime=120`,
standard RFC 7587 SDP that a server-produced answer can take over verbatim. 60 rather than 120: it
is what iOS custom participants have shipped since 2024, needs no build flag, and keeps small
conference calls responsive; the extra step to 120 saves only ~4 kbit/s more of per-packet overhead
for another 60 ms of delay and a 120 ms hole per lost packet. The CLI's per-SSRC counts show it:
a reference participant fell from 476 to 170 packets in a 10 s run, against 142 for a custom one,
and the encoder log line reads `ptime: 60`. Note WebRTC's Audio Network Adaptor is not a substitute
here: it adapts frame length to the sender's uplink estimate, which cannot see the SFU fan-out.

The **discovery tap** is installed once on mid=0's receiver only. Each recvonly receiver gets its own separate transformer instance — sharing ONE instance across receivers triggers `Register{Sink,}TransformedFrameCallback` re-runs that overwrite valid registrations and misroute frames.

**Video:**
1. SFU sends `ActiveVideoSsrcs` over data channel → forwarded to app via `dataChannelMessageReceived` (test SFU only; the real app learns endpoints + SSRC groups from the MTProto participant list, usually BEFORE joining)
2. App calls `setRequestedVideoChannels()` → the full set is stored in `_requestedVideoChannels`; if the join response has not been applied yet (`!_isJoined`) it is only recorded and `onJoined()` applies it later. Otherwise `applyRequestedVideoChannels()` adds recvonly video transceivers (and re-flags any existing endpoint whose transceiver still has no mid, so a failed cycle is retried) and sends `ReceiverVideoConstraints` over the data channel
3. Renegotiate: new offer → munge outgoing video SSRCs → `SetLocalDescription` → build answer with incoming video SSRCs → `SetRemoteDescription`
4. `wirePendingVideoSinks()`: attach `FakeVideoSink` to the recvonly transceiver's receiver track after `SetRemoteDescription` completes
5. Renegotiations are serialized (`_isRenegotiating` / `_pendingRenegotiation` flags) to prevent overlapping offer/answer cycles, and `renegotiate()` refuses to run before `_isJoined`
6. `onDataChannelStateChanged()` re-sends `ReceiverVideoConstraints` for `_requestedVideoChannels` when the channel opens — `sendReceiverVideoConstraints` silently drops the message while the channel is still connecting, and the SFU forwards no video until it has received constraints

**Why the join gate exists (2026-09-04, from a real-call log):** the app calls `setRequestedVideoChannels` right after the context issues `emitJoinPayload`, so the request lands on the media thread behind the initial `CreateOffer` and before its `SetLocalDescription`. Renegotiating there is unrecoverable: a transceiver with no mid gets a FRESH mid from PeerConnection's monotonic `UniqueNumberGenerator` on every `CreateOffer` (`pc/sdp_offer_answer.cc` `GetOptionsForUnifiedPlanOffer`), so the initial offer took mids 0/1/2 and the renegotiation offer got 3/4/5/6; `SetLocalDescription` rejected it with "The order of m-lines in subsequent offer doesn't match order from previous offer/answer", nothing retried (later identical requests hit the "endpoint already known" early-continue), the constraints had been dropped on the closed data channel, and incoming video never arrived. Even with a matching offer, `buildRemoteAnswer()` before the join response runs on an empty `_remoteTransport`. The CLI reproduces it with `--early-video-request` (fails 1/2 video pairs on the old code, 2/2 after the fix).

### A failed audio-unit start used to be permanent for the call (fixed 2026-09-05)

Before the fix, `AudioDeviceIOS::StartPlayout` returned -1 *before* `playing_.store(1)` when
`audio_unit_->Start()` failed, and nothing above it retried: the app's shared device
(`WrappedAudioDeviceModuleIOS::Start()` in `Sources/OngoingCallThreadLocalContext.mm`) latched
`_isStarted` before knowing the outcome and ignored the StartPlayout/StartRecording results,
`AudioDeviceModuleIOS::StartPlayout` reported `Playing() == true` after the failure so every later
attempt skipped the device, and `UpdateAudioUnit` (route changes, interruption recovery) only
restarts a unit whose `playing_`/`recording_` is already set. One failed start silently disabled
playout for the rest of the call while capture kept working.

Observed 2026-09-04 on the simulator, on a fast leave→rejoin. The second join's `StartPlayout`
raced the `AVAudioSession` activation against a HAL still disposing the previous device
(`AudioObjectGetPropertyData: no object with given ID`, `AQMEIO … (maybe stale)`) and got
`AUIOClient_StartIO failed (-66637)`; `StartRecording` then started the *same*
Voice-Processing I/O unit successfully 7 ms later. Result: mic worked, video worked, incoming
audio was silent for the whole call. The symptom reads exactly like a decryption failure in an
encrypted conference — the frame transformers drop silently — so check the device start before
suspecting crypto.

What changed (2026-09-05, runtime unverified at the time of writing):

- `AudioDeviceModuleIOS::StartPlayout`/`StartRecording` unwind the audio device buffer on
  failure and leave `Playing()` false; `StopPlayout` resets it; `Terminate` unwinds the module
  state and, in `AudioDeviceIOS::Terminate`, releases a unit that was initialized but never
  started (`ShutdownPlayOrRecord`). `Init()` after `Terminate()` creates a fresh device and
  re-applies the last tone (`lastTone_`), so a retry starts clean.
- The shared device's `Start()` checks every step, rolls back with `Terminate()` on failure,
  returns a bool, and `SharedAudioDeviceModuleImpl` retries on the worker thread
  (`PostDelayedTask`, 6 attempts 500 ms apart, re-armed by the next activation). The outcome
  reaches the app log as `CallAudioDevice: audio device started …` /
  `… start attempt N failed: <step> failed with <code>`. The old `sleep(1)` retry loop is gone.
- `SharedCallAudioDevice` forwards only activation *transitions* to `RTCAudioSession`, and a
  `stop` retires a device for good. `SharedCallAudioContext` retires the previous call's context
  when the next one is created (if that call had terminated), so a redial no longer restarts the
  old Voice-Processing unit next to the new one — the overlap that produced the -66637 above.
- The vendored `RTCAudioSession` can no longer deactivate the real `AVAudioSession`.
  `updateAudioSessionAfterEvent` (reached from interruption-ended, media-services-lost/reset
  and app-became-active-while-interrupted) was the last real `setActive:` call in the file
  (`-setActive:error:` is `shouldSetActive && false`), and with the pre-fix negative activation
  count it resolved to `setActive:NO` on the CallKit session mid-call. It now only activates
  (count > 0) or updates the `isActive` flag (count == 0); activation and deactivation are owned
  by CallKit and `ManagedAudioSession`.

All of the above is on by default and reverts as a unit under the server killswitch
`ios_killswitch_disable_call_audio_device_fixes` (presence of the key, like the other
`ios_killswitch_` keys). It is read where the other call killswitches are read
(`PresentationCallImpl.init`, `PresentationGroupCallImpl.init`) and applied process-wide through
`OngoingCallContext.AudioDevice.setLegacyBehaviorEnabled` → `+[SharedCallAudioDevice
setLegacyBehaviorEnabled:]` → `+[RTCAudioSession setLegacyDeactivationEnabled:]`, because one
device creator (`GroupCallContext`, used when group shared audio is itself killswitched) has no
app-config access. Under the switch a new device runs the old `StartLegacy()` verbatim (latched
`_isStarted`, `sleep(1)` retries, unchecked results), forwards every session-state value to
`RTCAudioSession` unconditionally, is never retired by the next call, and
`updateAudioSessionAfterEvent` may deactivate the session again, and `SharedCallAudioContext.get`
reuses an existing context for a group call unconditionally. Without the switch, reuse requires
the same (absent) CallKit integration on both sides: a context created for a CallKit 1:1 call
follows that call's activation through `CallKitIntegration.audioSessionActive`, so a non-CallKit
group call that reused it inherited a device nothing would re-activate once CallKit deactivated
the finished call (silent group call; invisible on the simulator, where no call has CallKit). Such
a context is now retired and the group call gets its own. The `AudioDeviceModuleIOS` /
`AudioDeviceIOS` bookkeeping fixes are not gated: on the paths the legacy flow exercises they are
behaviour-preserving (they only change failure-path state and teardown of a never-started unit).

A raw `AudioDeviceModuleIOS` driven by WebRTC's own `AudioState` (no shared device) also
benefits: `AudioState` re-issues `InitPlayout`/`StartPlayout` whenever `!adm->Playing()` on a
receive-stream change, which the honest `Playing()` now lets through.

### End-to-end encryption (conference)

`GroupInstanceDescriptor::e2eEncryptDecrypt` is honoured since 2026-09-04. Before that the
reference engine ignored it, so a conference routed here sent plaintext and could not decrypt
anything — `PresentationGroupCall` always builds an encryption context for a conference, so the
callback is always set there.

**The frame layout is shared, not reimplemented.** `group/GroupFrameTransformer.{h,cpp}` holds
the `FrameTransformer` class, the H264/VP8 plaintext-prefix helpers, `ValidateEncryptedFrame`
and four free functions (`encryptGroupAudioFrame` / `encryptGroupVideoFrame` /
`decryptGroupAudioFrame` / `decryptGroupVideoFrame`), all moved out of
`GroupInstanceCustomImpl.cpp`. A conference can mix engines, so the bytes must match
CustomImpl's exactly — including the two-byte Opus trailer and the 3→4 byte NAL start-code
widening. `//submodules/TgVoipWebrtc:group_frame_transformer_test` pins that layout.

**Four attachment points**, every one gated on `_e2eEncryptDecrypt` alone:

| Direction | Site | userId |
|---|---|---|
| Outgoing audio | `_outgoingAudioTransceiver->sender()->SetEncoderToPacketizerFrameTransformer`, `start()` | 0 |
| Outgoing video | `_outgoingVideoTransceiver->sender()->…`, `start()` | 0 |
| Incoming audio | the per-receiver transformer in `renegotiate()` | resolver |
| Incoming video | `receiver()->SetDepacketizerToDecoderFrameTransformer` in `applyRequestedVideoChannels()` | resolver |

One instance covers all outgoing simulcast layers: `WebRtcVideoSendChannel`'s `send_streams_` is
keyed by `StreamParams::first_ssrc()` only, so CustomImpl's per-SSRC install loop already
collapses to one. Installing on a sender before negotiation is safe — `RtpSenderBase` stores it
and re-applies from `SetSsrc`.

**`isConference` is NOT read by this engine, and must not be.** It is unrelated to encryption
(CustomImpl gates every transformer install on the callback too; `_isConference` there controls
only the simulcast layer count). Setting it drops outgoing video to one layer, without the `SIM`
ssrc-group.

**`ssrc → userId` comes from a shared registry, not a constructor argument.** CustomImpl creates
an incoming channel *from* the `requestMediaChannelDescriptions` response, so it knows the id up
front. This engine adds its recvonly transceiver on a 250 ms debounce after SSRC discovery, which
can precede the response — and it used to discard the response entirely. `GRUserIdRegistry` is
filled from that response (audio) and from `VideoChannelDescription::userId` × its `ssrcGroups`
(video), and each decryptor resolves per frame.

**Membership decides, not the value.** An unresolved SSRC and a genuine `userId` of 0 are
indistinguishable by value (CustomImpl passes `int64_t()` for its own encryptors), so the drop
decision uses `GRUserIdRegistry::isKnown`.

**The discovery tap decrypts too.** Forwarding ciphertext to Opus renders a noise burst, and
dropping unconditionally would have been wrong under the routing claim this file used to make.
Decrypting is correct either way and keeps the discovery window audible.

**Unresolved SSRCs are re-asked.** `handleDiscoveredAudioSsrc` used to early-return on
`_remoteSsrcs.count(ssrc) > 0`, i.e. it asked exactly once ever; a response omitting the SSRC left
that participant permanently undecryptable. It now re-asks while the sender is unknown, de-duped
on the in-flight request exactly as CustomImpl's `maybeRequestUnknownSsrc` does. Transceiver
creation stays one-shot.

**The local audio level is real now.** Every outgoing Opus frame carries a level/speech trailer
before encryption, and with encryption on that trailer is the only way a CustomImpl peer learns
we are speaking (it sets `takeAudioLevelFromNetwork = false`). CustomImpl's RNNoise
`AudioCapturePostProcessor` — extracted to `group/GroupAudioCapturePostProcessor.{h,cpp}` — is
installed on this engine's APM. Two side effects reach non-conference calls: `pollAudioLevels`
now emits the **ssrc-0 self level** this engine never reported, and `setIsNoiseSuppressionEnabled`
does something (both it and its outer forwarder were no-ops). A screen share connection has no such
processor (its audio is the app's): in both engines its own level is its app audio's, measured where
`ExternalAudioRecorder` records it (the microphone's measure, peak / 4000 over ~100 ms; voice never
set), or an encrypted call's CustomImpl peers never see the screen audio at all
(`group_external_audio_test`; the CLI's `av1-e2e`, `av1-ref-e2e`).

**Levels from the start, connected or not.** `pollAudioLevels` runs every 100 ms from the end of `start()`, as
CustomImpl's levels timer does (its own level at least): the app's group call state waits for the engine's first levels
report (`PresentationGroupCall`'s speaking participants feed the handler that applies the participant list and the own
entry), and a voice chat's stream listener never connects (its join answers with a stream, so no join response reaches
the engine). Polling only once ICE connected left such a call's member list, speaking indicators and Raise Hand never
updated (`group_reference_levels_test`).

**Testing.** `--e2e` on the CLI installs a reversible per-participant keyed transform. Note the
CLI's pass counters do **not** discriminate decrypted media from garbage: the tap used to forward
ciphertext to Opus and the level sink scored the noise, and the error-resilient H264 decoder emits
corrupt frames rather than refusing. Judge by the level *value* — a real 440 Hz sine reads a
steady ~0.126–0.133, garbage swings 0.157–1.000 — and by the wrong-key negative control, which
must drive the run to 0/2.

### Per-participant volume (fixed 2026-12-09)

`setVolume(ssrc, volume)` (the app's per-participant volume slider, `Double(volume) / 10000`, about 0–2) did nothing
on this engine until 2026-12-09: every participant played at full volume whatever the user set. It now keeps the
value per SSRC (`_volumeBySsrc`, de-duplicated as CustomImpl's) and applies it through the SSRC's receiver:
`AudioTrackInterface::GetSource()->SetVolume`, which `AudioRtpReceiver` caches and hands to its receive stream as
output gain, also when the stream is created later from the answer's SSRC (`cached_volume_`). The app sets volumes
from the participant list, usually before this engine has discovered the SSRC from its packets, so a stored volume is
applied in `renegotiate()` right after the SSRC's recvonly transceiver is added, before the SDP cycle that gives it a
stream; the SSRC plays nothing before that, so no audio is ever played at the wrong volume. It runs on the media
thread, the PeerConnection's signaling thread, where the source and its receiver live. WebRTC applies the gain after
the raw sink, so `GRAudioLevelSink`'s levels and the captions' audio are as received (as in CustomImpl). CLI:
`--peer-volume` (tgcalls `CLAUDE.md`), whose playout check read ratio 1.00 for every volume before the fix. The volume
survives later renegotiations: `--participants 0 --reference-participants 2 --video --video-rerequest --peer-volume
1:0.5 --duration 8` sets it before discovery, renegotiates about a dozen times (video requests, five drop/re-request
rounds) and still reads 0.50 after them.

### A video channel's minimum playout delay (2026-12-09)

`VideoChannelDescription::minPlayoutDelayMs` (0 by default) is the least time a requested channel's frames wait
between arriving and being shown: WebRTC's base minimum playout delay, under which its jitter buffer's target never
drops (`VCMTiming::TargetDelay`), clamped by WebRTC to 0–10 s. The app asks 300 for a screen share's channel with its
debug smooth screen share (telegram-ios `submodules/TelegramCallsUI/CLAUDE.md`); cameras keep 0. Both group engines
apply it when a channel is added and whenever a later request changes it, and only then (0 on a new channel does
nothing), so a call without the setting runs exactly as before:

- **Custom**: `IncomingVideoChannel::setMinPlayoutDelayMs`, `SetBaseMinimumPlayoutDelayMs` on the receive stream of the
  channel's main SSRC (every layer arrives on it: the SFU rewrites them), on the worker thread. M159 creates a receive
  stream once and reconfigures codecs on it in place, so the value holds for the channel's life. Logs
  `IncomingVideoChannel: minimum playout delay N ms for endpoint E` (`, not applied (no receive stream)` should never
  follow).
- **Reference**: `applyVideoMinPlayoutDelay`, `RtpReceiverInterface::SetJitterBufferMinimumDelay` on the endpoint's
  recvonly receiver right after `AddTransceiver`, before the SDP cycle: `VideoRtpReceiver` keeps the value and applies
  it to the stream the answer's SSRCs give it (`SetupMediaChannel`); the proxy marshals the call to its thread. Logs
  `GroupRef: minimum playout delay N ms for endpoint E`.

Neither engine ties a participant's video to its audio for lip sync (each receive stream has its own stream id, or
none), so the delay holds back that video alone: no audio and no other video waits with it. A dropped and re-requested
endpoint gets a new channel, and the delay with it. CLI: `--video-min-playout-delay` (tgcalls `CLAUDE.md`); a share at
300 reads 271–301 ms from capture to sink on the host (5–47 without), cameras 3–55.

### Each incoming video's frame timing (2026-12-11)

Both engines' per-endpoint sinks (`GRVideoSinkProxy`, `VideoSinkImpl`) log every 5 s where a hitch in that video comes
from: `GroupRef: video timing for <endpoint>: …` / `VideoSinkImpl: video timing for <endpoint>: …`, the frames' RTP
intervals as multiples of their median (gaps: the sender's skips, a still screen, and the frames WebRTC's render queue
drops as `Frame scheduled out of order`, since the sink sits after it), their spread (the sender's stamp jitter) and
the arrival offset jitter (WebRTC's delivery). `group/VideoFrameTimingStats.h`, header-only because the custom engine is built from explicit
source lists on other platforms; host test `:video_frame_timing_stats_test`. The app's counterpart at the drawn frame
and how to read the two: telegram-ios `submodules/TelegramCallsUI/CLAUDE.md`, "Where a share's hitches come from". In
the CLI's group mode the lines go to stdout (it has no `--log-file` there).

### Steady video timing (2026-12-11)

`GroupInstanceDescriptor::videoJitterTiming` (`GroupVideoJitterTiming`, `WebRtc` by default) replaces WebRTC's frame
timing model for every incoming video of a `GroupInstanceReferenceImpl` call, through
`PeerConnectionFactoryDependencies::video_jitter_timing_factory`: M159's `Call` asks it for one model per video
receive stream (`MaybeCreateVideoJitterTiming`; without a factory it makes `DefaultVideoJitterTiming`). The factory
cannot tell a share from a camera (`Create(env)` is given neither the stream nor its playout delay), so the switch
covers cameras too. Only builds that define `TGCALLS_ENABLE_STEADY_VIDEO_TIMING` have it (the Bazel targets, on M159's
factory); the custom engine logs that it does nothing there.

- **Why.** WebRTC maps a frame's RTP timestamp to local time by extrapolating arrivals (`TimestampExtrapolator`), and
  a frame's render time is that plus the delay. A lasting change in delay (a queue, a stall, a receiver starved of
  CPU) moves the mapping and every render time with it: forward is a hold, and backward makes a frame's render time
  earlier than the last one's, which `VideoRenderFrames` drops (`Frame scheduled out of order`, never reset). A minimum
  playout delay cannot absorb it, being added after the mapping, and neither can the extrapolator's field trials
  (`WebRTC-TimestampExtrapolatorConfig`, the test's control).
- **The steady model** (`group/SteadyVideoJitterTiming.h`, header-only for the custom engine's source lists): the
  mapping follows the fastest arrival path (the least arrival minus media time over the last 3 s of arrivals) and holds
  still while frames arrive within its slack (300 − 40 ms). A frame later than that raises it at once, by at most
  250 ms a second and to at most 250 ms above the fastest path; it ramps down at 5% of media time (50% in the first
  second) when the path gets faster. The mapping therefore never moves a render time backward, and frames delayed
  past 300 + 250 ms are skipped as WebRTC skips late frames (fast-forwarded, silently; too old). The 250 ms is counted
  from the fastest path at the time of the raise: when a faster frame comes later, the mapping sits above the new path
  and comes down at 5%, so after a spike it can stay 400–850 ms above it for several seconds (seen in both modes'
  reports at load ~1000). It re-anchors on a jump of more than 5 s, unwraps RTP, ignores retransmitted frames and
  leaves the jitter delay to WebRTC, whose own delay term can still step back a few ms (a late frame resets
  `current_delay` to a lower target: 3 drops of 1–5 ms in a run). Calls into it come on the receive stream's worker
  sequence only (`VCMTiming`'s `RTC_DCHECK_RUN_ON`), so it holds no lock. It assumes the app's 300 ms minimum playout
  delay (`Config::minPlayoutDelayMs`).
- **Measure** keeps WebRTC's model (the wrapper returns its mapping) and runs the steady one beside it. Both modes log
  every incoming video every 5 s: `SteadyVideoTiming #N (steady|measuring, 300 ms): 5.0 s, 299 frames; excess over the
  fastest path p50 …, p95 …, max …, N beyond the buffer; steady mapping N jumps (… ms), … ms above the fastest path, N
  re-anchors; WebRTC's mapping moved … ms`. "Beyond the buffer" counts frames later than the slack; "WebRTC's mapping
  moved" is how far WebRTC's mapping wandered in the window, which becomes holds and out-of-order drops. The engine
  logs its mode once: `GroupRef: video timing steady|WebRTC's, measured for every incoming video …`.
- **Tests**: host `:steady_video_jitter_timing_test` replays arrival patterns (clean, stalls of 80–2000 ms, queues of
  150–600 ms, steps, clock drift of ±300 ppm, RTP wrap and jumps, a still screen then motion) through both models
  against a copy of WebRTC's release rules (fast-forward, too old, out of order). WebRTC's model drops up to 155 frames
  with up to 750 ms of render offset spread. The steady model drops none up to 500 ms of delay, keeps the latency
  within 300 + 250 ms after stalls (637 ms for a 600 ms queue built over 3 s: the fastest path of those 3 s rises
  with it), and its mapping never schedules out of order. CLI: `--video-jitter-timing` (tgcalls `CLAUDE.md`, with the
  2026-12-11 runs on a host at load ~1000). There, run side by side, the steady model delivered as many share frames
  as WebRTC's timing with fewer gaps and no render-queue drops, but frames arrived 300–980 ms beyond the fastest path,
  more than the buffer holds: the smoothness verdict needs a receiver that is not starved (a phone).

### Outgoing Video: SDP Munging for Simulcast

PeerConnection's API doesn't support SSRC-based simulcast directly (only RID-based, which doesn't put SSRCs in the SDP). The workaround:

1. Pre-allocate 6 random video SSRCs at construction: 3 layers × (primary + RTX)
2. Add a sendonly video transceiver in `start()` with no track
3. Before `SetLocalDescription`, `mungeVideoSsrcsInOffer()` replaces the video m-line's auto-generated `StreamParams` with our pre-allocated SSRCs + SIM + FID groups
4. `UpdateLocalStreams_w()` in WebRTC's `channel.cc` sees SSRCs already present and skips generation
5. Later, `setVideoSource()` just calls `sender()->SetTrack()` — no renegotiation

### Video payload types are pinned, not negotiated

Group calls never negotiate payload types per pair: every client sends with the table `GroupInstanceCustomImpl::assignPayloadTypes` produces — VP8 100, VP9 102, H264 104, each followed by its RTX at +1 — and the SFU forwards RTP unchanged. PeerConnection's **receive** table comes from the LOCAL description (`VideoChannel::SetLocalContent_w`; the remote answer only syncs codec parameters by name), and `CreateOffer` numbers it by walking the platform factory's format list (96, 98, 100, ... with RTX at +1). On iOS that list is H264, H264, VP8, VP9, H265, so PT 104 was **H265**: a remote participant's H264 packets went to the H265 depacketizer, nothing decoded, and `VideoReceiveStream2` sat "active" (RTP timestamps advancing) logging `No decodable frame in 200ms requesting keyframe` forever. The host testbench never saw it because the builtin macOS factory lists five H264 profiles and lands one on PT 104 by luck.

`mungeVideoCodecsInOffer()` therefore rewrites the codec list of EVERY video m-line in every local offer (initial and renegotiation, outgoing and recvonly) to that table, copying each entry from the engine's own codec list (so feedback params stay what the engine supports; H264 = the constrained-baseline packetization-mode 1 entry, VP9 = profile 0) and dropping red/ulpfec/flexfec. The synthesized answer (`buildRemoteAnswer`) already speaks 104/105. Do not "clean this up" by removing the munge or by trusting `SetCodecPreferences` — preferences reorder but never renumber. The CLI reproduces the failure because `FakeInterface` now advertises formats in the iOS order (`--builtin-codec-order` restores the raw one): with the munge removed, `--participants 1 --reference-participants 1 --video` fails 1/2 pairs.

### The in-app screen share (`iosInAppScreencast`)

The iOS in-app capture's share connection runs on this engine when the call's main connection does (app side:
`submodules/TelegramCallsUI/CLAUDE.md`, "Engines"), and it encodes it as CustomImpl does:

- **Encoder**: `makeVideoEncoderFactory(_iosInAppScreencast, …)`, i.e. VideoToolbox H264 offered as constrained high
  5.2 (`640c34`) only, with screen-content rate control. The synthesized answer must name **the profile the local
  offer has** on our outgoing m-line (`offeredH264ProfileLevelId`): an answer with another H264 profile negotiates no
  H264, and the old hard-coded `42e01f` would also have held the hardware encoder near 27 fps at screen size. Incoming
  m-lines keep `42e01f`. With the AV1 switch a `Screencast` connection uses the AV1 screen-share factory instead and may
  send AV1 (tgcalls `CLAUDE.md`, "AV1 in group calls", its `GroupInstanceReferenceImpl` bullet: the answer's codec
  order, L1T3, and the descriptor's ID).
- **Layers**: two for a `Screencast` connection (as CustomImpl; one for an AV1 share in Single), three otherwise. `applyScreencastEncodingIfNeeded`
  sets `iosScreencastLayerParameters` for the outgoing track's frame size through `sender()->SetParameters`, after the
  first local description (the sender has its SIM encodings only then), after every renegotiation, when a track is
  attached and once a second (folding and rotation change the frame size); it writes only when the sender's
  encodings differ and logs `GroupRef: Screencast send parameters for WxH, applied: …`. Transport caps:
  `PeerConnection::SetBitrate` with CustomImpl's min, 400 kbit/s start and `iosScreencastTotalMaxBitrateBps()`.
- **Audio**: a `Screencast` connection starts unmuted, takes `addExternalAudioSamples` into a `FakeAudioDeviceModule`
  with `ExternalAudioRecorder` (`group/GroupExternalAudio.{h,cpp}`, shared with CustomImpl, pinned by
  `//submodules/TgVoipWebrtc:group_external_audio_test`) when no audio device hook is set, and turns voice processing
  off (echo cancellation, noise suppression, AGC, high-pass; no RNNoise post-processor), since it carries app audio.
- **A `Generic` connection with the flag** (CustomImpl ignores it there) is the app's debug "screen share as camera":
  its camera transceiver carries the screen capture with the same encoder, three layers and caps.
- **Probing**: `RTCConfiguration::media_config.video.periodic_alr_bandwidth_probing` (CustomImpl: the outgoing
  video channel's `cricket::MediaConfig`), and `GroupReferenceFieldTrials` answers `iosScreencastFieldTrial`'s
  `WebRTC-Bwe-ProbingConfiguration` (`skip_if_est_larger_than_fraction_of_max:0.9`) for this factory only. Those
  field trials answer nothing else: never the process-wide trial string, which the custom group engine of a ReplayKit
  share started mid-call and the 1:1 engines other than `InstanceV2ReferenceImpl` rewrite
  (`group_reference_field_trials_test`). Logged as
  `GroupRef: in-app screen capture, periodic bandwidth probing on …`. Why, and what it costs:
  `submodules/TelegramCallsUI/CLAUDE.md`, "Periodic bandwidth probes"; pinned against WebRTC's `ProbeController` by
  `//submodules/TgVoipWebrtc:screencast_probing_test` (a misspelled trial is otherwise ignored silently).
- **Pacing**: the same field trials answer `WebRTC-Video-Pacing` with `factor:2.5,max_delay:150ms`, which
  `VideoSendStreamImpl` reads through `PacingConfig` (M159's default is 1.1 times with a 2 s queue limit; the share is
  `kRealtimeVideo`, so the screenshare ALR settings, 1.0 times and 2875 ms, do not apply). Why:
  `submodules/TelegramCallsUI/CLAUDE.md`, "Pacing"; pinned by `group_reference_field_trials_test`.
- **Congestion window**: they answer `WebRTC-CongestionWindow` with `QueueSize:350,MinBitrate:30000,DropFrame:false`,
  which goog_cc reads through `RateControlSettings`: an over-full window lowers the target bitrate instead of
  dropping frames (M159's default, `DropFrame:true`). Why: `submodules/TelegramCallsUI/CLAUDE.md`, "Congestion
  window"; pinned by `group_reference_field_trials_test`.

### Receiver video constraints must be CustomImpl's, byte for byte in shape (2026-09-22)

`sendReceiverVideoConstraints` used to send `minHeight = maxHeight` = 90/180/360, derived from
`maxQuality` alone, and no `onStageEndpoints`. The app requests `minQuality: .thumbnail` always and a
`.thumbnail` max for most grid tiles, so this engine routinely asked the SFU for `maxHeight 90`, below
the lowest simulcast layer (180). In a device log (2026-09-22) two endpoints re-requested this way
received **zero RTP** for 9 s and 48 s while every client-side step (transceiver, receive stream,
demuxer entries, sink proxy, constraints resent 3–4 times over a healthy data channel) was identical
to the earlier requests that worked — a frozen tile with nothing wrong on the client. The message is
now CustomImpl's (see "Colibri Data Channel Messages"), and it is logged whole
(`GroupRef: Sent ReceiverVideoConstraints {...}`) so the next such log shows exactly what was asked.
Causation on the production SFU is inferred, not measured: the log carried no requested qualities.
The CLI could not catch it: the Go SFU mapped heights on ReferenceImpl's own scale and the harness
always requested Full/Full. Regression: `--video-quality thumbnail` (the SFU now refuses a height
below 180) fails reference receivers on the old mapping and passes on the new.

### Incoming Video: SSRC-Based Demux

The answer for incoming video m-lines includes remote SSRCs from `VideoChannelDescription.ssrcGroups`. This is required because ReferenceImpl's own field trials enable `WebRTC-Video-DiscardPacketsWithUnknownSsrc` (`GroupReferenceFieldTrials`), which disables unsignaled stream creation. Without explicit SSRCs, PeerConnection drops incoming video packets.

### Key Implementation Details

- **ICE roles**: PeerConnection uses standard ICE (full agent, controlling when remote is ICE-lite). The SFU uses `Accept` for PeerConnection clients vs `Dial` for CustomImpl clients.
- **Loopback**: `PeerConnectionFactory::Options::network_ignore_mask = 0` enables loopback interface gathering for localhost SFU
- **MID exclusion**: The `buildRemoteAnswer()` excludes the `urn:ietf:params:rtp-hdrext:sdes:mid` RTP header extension from ALL m-lines (audio and video). The SFU forwards raw RTP with the sender's MID value, which would cause the BUNDLE demuxer to route packets to the wrong channel. Without MID, PeerConnection falls back to SSRC/PT-based routing.
- **RTP header extensions**: Copied from the local offer per m-line (minus MID), ensuring BUNDLE-safe IDs. Hardcoding IDs risks collisions across the BUNDLE group.
- **SDP mid matching**: During renegotiation, the constructed remote answer mirrors the local offer's m-line structure and mids exactly. Mismatched mids cause `SetRemoteDescription` to fail.
- **Audio level reporting**: Uses synthetic levels (0.1) for all known remote SSRCs, since the SFU forwards RTP with extension IDs that may not match PeerConnection's negotiated mapping
- **Video sink wiring — never the app's sink, always the proxy**: the app hands `addIncomingVideoOutput` a `weak_ptr` because the tile's view owns the sink and is recreated on every quality switch. `AddOrUpdateSink` takes a raw pointer the track's `rtc::VideoBroadcaster` keeps until `RemoveSink`, so registering the app's sink directly was a use-after-free on the next decoded frame (crash in `rtc::VideoBroadcaster::OnFrame`, reproduced 2026-09-04 by "request full quality, switch back to medium"). Each endpoint therefore owns one `GRVideoSinkProxy` (`_videoSinkProxies`) — the only object ever registered on the receiver track — which locks each weak sink per frame and prunes dead ones, exactly CustomImpl's `VideoSinkImpl`. `attachVideoSinkProxy` registers it once the endpoint's track exists (`wirePendingVideoSinks()` after `SetRemoteDescription`, `onTrackAdded`, or immediately from `addIncomingVideoOutput`); `detachVideoSinkProxy` removes it on endpoint removal and `stop()`/destruction detach all before `Close()`. Several sinks per endpoint are normal (main view, clone, extra outputs). CLI regression: `--video-sink-churn`.
- **H264 codec in answer**: PT 104 (primary) + PT 105 (RTX, apt=104), matching CustomImpl's `assignPayloadTypes` table — and, since 2026-09-04, the LOCAL offer's video m-lines are munged to the same table (see "Video payload types are pinned, not negotiated"). RTCP feedback: nack, nack pli, ccm fir, goog-remb, transport-cc.
- **Renegotiation serialization**: Only one offer/answer cycle runs at a time, and none before the join response has been applied (`_isJoined`). Deferred renegotiations only fire if there are unnegotiated transceivers (no mid assigned yet), avoiding redundant cycles.
- **`setRequestedVideoChannels` is the full set, at any time**: it may arrive before the join response (the app's normal order) or before the data channel opens; the engine stores it, applies it in `onJoined()`, and replays the constraints on data-channel open. Never add a transceiver or renegotiate from it while `!_isJoined`.
- **Outgoing video arrives as a `VideoCaptureInterface`, not a source getter** (fixed 2026-09-06): the iOS wrapper only ever calls `setVideoCapture` (`requestVideo:` / `disableVideo:`) or sets `descriptor.videoCapture` at join; `descriptor.getVideoSource` is a CLI-only shortcut. Both paths now go through the shared `videoCaptureToGetVideoSource` (`VideoCaptureInterfaceImpl.h`) into `setVideoSource`, which also stores/clears `_getVideoSource` so a camera switched off before the join handshake completes is not re-attached by `addRemoteIceCandidates`. Before the fix `setVideoCapture` was an empty stub: the camera ran, the server marked the participant video-on, and no frame was ever encoded. CLI: `--video-via-capture` / `--video-via-capture-late`.
- **The engine owns "which endpoint is me"** (fixed 2026-09-06): the app hands over its full roster, itself included, both in `setRequestedVideoChannels` and in `addIncomingVideoOutput` for the local tile, and relies on the engine — which learns its own endpoint from the join response's `video.endpoint` — to (a) drop that entry before anything reaches the SFU (`remoteRequestedVideoChannels()`, used by `applyRequestedVideoChannels` and the data-channel replay) and (b) feed own-endpoint sinks from the camera preview (`_videoCapture->setOutput(proxy)`, `updateOwnPreviewOutput()`), exactly as CustomImpl does. Filter in `applyRequestedVideoChannels`, not at `setRequestedVideoChannels` entry: the app's first request precedes the join response. Before the fix the engine added a recvonly transceiver whose remote SSRCs were its OWN outgoing ones, renegotiated, and asked the SFU to loop its video back. CLI: `--request-own-video` (the SFU is asked afterwards, via `GoSfu_QueryRequestedLayer`, whether anyone requested itself).

### Known issue: host reference SENDER throttles

In the CLI, a ReferenceImpl participant's outgoing video reaches everyone (CustomImpl and ReferenceImpl receivers alike) at only ~1–3 fps after the first seconds — 41–65 frames in 30 s at 640x360 versus ~750 from CustomImpl senders — so group validation passes only because it requires ≥1 frame. Unrelated to the receive-side fixes above (a 30 s stock mixed run shows it with no sink churn); the likely cause is loopback BWE drift (the same ~80 kbps drift `group_participant.cpp` documents for CustomImpl) combined with `_minOutgoingVideoBitrateKbit` being stored but never applied in ReferenceImpl. Unverified on device. Measured 2026-09-04.

### Key Files
- `tgcalls/group/GroupInstanceReferenceImpl.h/.cpp` — implementation
- `tgcalls/group/GroupInstanceImpl.h` — shared `GroupInstanceInterface`

## Video Support Pitfalls

Critical findings from implementing video in the test SFU — relevant for anyone working on group video:

### H264 Decoder Requires Two Build Flags
The WebRTC BUILD needs BOTH `-DWEBRTC_USE_H264` (encoder, OpenH264) AND `-DWEBRTC_USE_H264_DECODER` (decoder, FFmpeg). Without the decoder flag, `H264Decoder::Create()` returns nullptr and WebRTC silently falls back to `NullVideoDecoder` which accepts frames but never decodes them — no error logged. The encoder works fine without the decoder flag, making this easy to miss.

### FFmpeg 7+ Removed `reordered_opaque`
`h264_decoder_impl.cc` uses `AVCodecContext::reordered_opaque` and `AVFrame::reordered_opaque` for passing timestamps through the decode pipeline. FFmpeg 7+ removed this field. The fix uses `AVPacket::pts` instead. IMPORTANT: `AVCodecContext::opaque` is already used to store the `H264DecoderImpl*` pointer (line 74 of `AVGetBuffer2`) — do NOT use it for timestamps.

### Outgoing Video Channel Steals Incoming RTP
`GroupInstanceCustomImpl` creates separate `cricket::VideoChannel` objects for outgoing and incoming video, all sharing the same `RtpTransport`. The outgoing channel's `WebRtcVideoReceiveChannel` has an "unsignalled SSRC" handler that creates default receive streams for unknown SSRCs. When video RTP from other participants arrives before `IncomingVideoChannel` registers its SSRCs, the outgoing channel intercepts the packets permanently. Fix: enable the `WebRTC-Video-DiscardPacketsWithUnknownSsrc` field trial in the field trial string.

### Video Channel Setup Is Reactive, Not Pre-Registered
Video channels are set up reactively when `ActiveVideoSsrcs` arrives via the data channel — same as the real Telegram app. The `dataChannelMessageReceived` callback in `GroupInstanceDescriptor` forwards Colibri messages to the app, which calls `setRequestedVideoChannels`. The `DiscardPacketsWithUnknownSsrc` field trial prevents the outgoing channel from stealing RTP packets for SSRCs not yet registered. The SFU sends proactive PLI after constraints arrive, ensuring keyframes are produced after the incoming channel is ready.

### SFU Must Send Proactive PLI
WebRTC's `VideoReceiveStream2` doesn't immediately request a keyframe when a new receive stream is created — it waits until it detects missing packets or a timeout. The SFU must proactively send PLI to the sender when a receiver first requests video via `ReceiverVideoConstraints`. Without this, the decoder waits indefinitely for a keyframe.

### RTP/RTCP Demux: Marker Bit False Positives
RFC 5761 demux by second byte: RTCP types are 200-211. But RTP with Marker=1 and dynamic PT ≥ 96 gives byte[1] ≥ 224. Using `byte[1] >= 200` falsely classifies H264 RTP (PT=104, M=1 → byte[1]=232) as RTCP. Correct range: `byte[1] >= 200 && byte[1] < 224`.

### SRTCP Requires Separate Contexts from SRTP
Pion's `SessionSRTP` and `SessionSRTCP` can't share the same `net.Conn` (both start read loops that fight for packets). The solution: demux RTCP at the transport level (in `PacketDemux`), create separate `srtp.Context` instances for SRTCP decrypt/encrypt using the same DTLS-extracted keys, and handle RTCP manually without `SessionSRTCP`.

### PeerConnection Simulcast SSRCs Require SDP Munging
PeerConnection's API doesn't support SSRC-based simulcast (only RID-based). With RID-based simulcast, SSRCs are NOT in the `createOffer` SDP — they're generated internally during `SetLocalDescription` and not accessible via `sender->GetParameters()` (only primary SSRCs, not RTX). The workaround: add a single-encoding transceiver (no RIDs), then replace the auto-generated `StreamParams` in the offer with pre-allocated SSRCs + SIM + FID groups before calling `SetLocalDescription`. `UpdateLocalStreams_w()` skips generation when SSRCs already exist. IMPORTANT: `transceiver->mid()` is `nullopt` before `SetLocalDescription` — match by content direction, not mid.

### MID RTP Header Extension Causes Wrong Channel Routing in SFU
The SFU forwards raw RTP packets including all header extensions. If the sender's video RTP includes a MID extension (e.g., MID="1"), the receiver's PeerConnection BUNDLE demuxer routes the packet to its own mid=1 channel — which is the outgoing video, not the incoming video transceiver. Fix: exclude `urn:ietf:params:rtp-hdrext:sdes:mid` from ALL m-lines in `buildRemoteAnswer()`. Without MID negotiated, PeerConnection falls back to SSRC/PT-based routing. This must be done for ALL m-lines (including audio) because the BUNDLE transport shares the extension map across all channels.

### `DiscardPacketsWithUnknownSsrc` in Both Engines
CustomImpl sets `WebRTC-Video-DiscardPacketsWithUnknownSsrc/Enabled/` in the process-wide trial string
(`webrtc::DeprecatedGlobalFieldTrials::Set` in its `start()`); ReferenceImpl's PeerConnection factory enables it in
its own field trials (`GroupReferenceFieldTrials`), which never read the process-wide string. Either way no unsignaled
receive stream is created for incoming video, so `buildRemoteAnswer()` includes explicit remote video SSRCs in the
incoming video m-lines and PeerConnection registers SSRC-based demux entries.

### `OnTrack` Doesn't Fire for Locally-Created Recvonly Transceivers
When you call `AddTransceiver(MEDIA_TYPE_VIDEO, {direction=recvonly})`, PeerConnection creates the transceiver and its receiver track immediately. `OnTrack` only fires when a REMOTE-initiated track is added. For locally-created recvonly transceivers, you must wire sinks explicitly after `SetRemoteDescription` completes — don't wait for `OnTrack`.

### SSRC Parsing: json11 int_value() Overflows for uint32 > INT_MAX
`GoSfu_QueryVideoSsrcs` returns SSRCs as `uint32` in JSON. For values > 2^31, json11's `int_value()` (which returns `int`) overflows to `INT_MAX` (2147483647). Fix: use `number_value()` (returns `double`) and cast via `int64_t` to `uint32_t`.

### Join Payload JSON Field Name: `"sources"` Not `"ssrcs"`
tgcalls serializes video SSRC groups in `GroupJoinInternalPayload::serialize()` using the key `"sources"` (not `"ssrcs"`). The Go SFU's JSON struct tags must match: `Sources []int32 \`json:"sources"\``.

### Simulcast Max Layers Depends on Source Resolution, Not Bitrate
WebRTC's `kSimulcastFormats` table in `video/config/simulcast.cc` hardcodes `max_layers` per resolution: 640x360 → 2 layers, 960x540 → 3 layers, 1280x720 → 3 layers. The `SimulcastEncoderAdapter` uses this to cap the number of encoders regardless of available bitrate. If you need 3 simulcast layers, the source must be at least 960x540. The `FakeVideoTrackSource` uses 1280x720 for this reason. With 1280x720 and scale factors /4, /2, /1, the layers are 320x180, 640x360, 1280x720.

### SFU Must Rewrite SSRCs When Switching Simulcast Layers
CustomImpl's `IncomingVideoChannel` calls `SetSink(_mainVideoSsrc, ...)` where `_mainVideoSsrc` is the first SSRC in the SIM group (layer 0). The video sink only receives decoded frames from that specific SSRC's receive stream. When the SFU forwards a higher layer's packets, it must rewrite bytes 8-11 of the RTP header to the primary (layer 0) SSRC. RTX packets must similarly be rewritten to the layer 0 FID SSRC. Without this, higher-layer packets are delivered to the wrong receive stream and produce zero decoded frames. This is standard SFU behavior for simulcast — Jitsi and mediasoup do the same.

### Sender BWE Start Bitrate Determines Initial Layer Count
`adjustBitratePreferences` sets `start_bitrate_bps = max(min_bitrate_bps, 400k)`. At 400kbps start, the `BitrateAllocator` gives L0 (60k) + L1 (110k) = 170k, leaving only 230k for L2 which needs min 300k. Layer 2 is disabled until the GCC ramps up. The SFU's transport-cc feedback enables this ramp-up. The `UpdateAllocationLimits` log shows `total_requested_max_bitrate` — if this is below the sum of all layers' min bitrates, some layers are excluded.

### `assignPayloadTypes` Codec Ordering
WebRTC's `assignPayloadTypes` assigns dynamic PTs starting at 100 in order: VP8 (100/101), VP9 (102/103), H264 (104/105). Both sender and receiver call this independently with the same codec list, so PTs match. The SFU's join response codec PTs (100 for H264 in our case) are used by `configureVideoParams` to SELECT which codec to use, but the actual PT assignment comes from `assignPayloadTypes`.

## The shared call audio device's mixer, and where broadcast audio attaches

Calls that share one audio device (`WrappedAudioDeviceModuleIOS` in `Sources/OngoingCallThreadLocalContext.mm`: a 1:1
call on hold beside a group call) each register their transport through a child module
(`WrappedChildAudioDeviceModule`). The list and the playout mix are `tgcalls_ios::SharedAudioDeviceMixer`
(`Sources/SharedAudioDeviceMixer.{h,cpp}`), pinned by `//submodules/TgVoipWebrtc:shared_audio_device_mixer_test`.
Its rules, fixed 2026-11-02 (before that the mix was inline in `NeedMorePlayData`):

- `nBytesPerSample` is the size of a **frame** (`AudioDeviceBuffer` passes `channels × 2`): the block is
  `nSamples × nBytesPerSample` bytes and `nSamples × nChannels` samples. The old mix summed only `nSamples` samples
  (half of a stereo block) and cleared `nSamples × nBytesPerSample × nChannels` bytes, twice the block in stereo.
- One active transport fills the block directly; none gives zeros with `nSamplesOut = nSamples` (a lone inactive
  transport used to play anyway); two or more are summed with saturation, the last active one supplying the
  timestamps. An empty list returns `nSamplesOut = 0`, as before.
- A child registers its transport **whether active or not** and joins the mix when activated (an inactive child never
  entered the list). Registering a transport replaces the child's previous one; the same transport is never listed
  twice. `isActiveByDefault || true` at the group context's call site stays as it was.
- Recording goes to every registered transport, active or not, as it always did; `PullRenderData` to the most recently
  registered one.

**Broadcast audio attaches per call, below this mixer**: the group context wraps its own child
(`BroadcastAudioChildModule`) or, with a device of its own, that device, with `broadcast_audio::wrapWithBroadcastAudio`,
so a core overwrites only that call's share of the mix. Never wrap the shared root: that would overwrite every call on
the device. A wrapper around a child must leave the child's transport list on `RegisterAudioCallback(nullptr)` and
before it is destroyed (webrtc's `ADMWrapper` never unregisters itself, and the shared device keeps pulling);
`BroadcastAudioChildModule` (`Sources/BroadcastAudioChildModule.h`) does. The core and its rules:
`BroadcastAudio/CLAUDE.md`.

## Live captions: the audio tap

Group calls' live captions (telegram-ios `docs/superpowers/specs/2026-12-07-group-call-captions-tinyasr-design.md`; the
engine and the app: the guides of `ChatInputDictationEngine` and `TelegramCallsUI`) read every speaker's audio from
`tgcalls_captions::CaptionAudioTap` (`CallCaptions/CaptionAudioTap.{h,cpp}`, compiled into the app and the host library
`:caption_audio_tap`; tgcalls never includes it). Its rules, because it runs on WebRTC's real-time threads:

- **Off, one atomic load** per frame. Enabling it (the app, when a captions session starts) allocates a ring of the
  latest 8 s of 16 kHz mono floats for each of 16 slots, slot 0 kept for key 0. Disabling frees them and forgets every
  key.
- **Only sound takes a ring** (the review of 2026-12-08, C1). The reference engine never removes a receiver, and
  WebRTC calls its sink every 10 ms even for muted (zero) frames, so every SSRC heard in the call writes for the rest
  of it; when any frame took a ring, a call that had seen 16 speakers recycled the rings round-robin and nobody's
  audio stayed long enough to caption. Now a frame whose loudest sample is under `kAudiblePeak` (64, about −54 dBFS)
  takes no ring; a key that has one writes its silence too (the captions hear their speakers' pauses). A ring is taken
  back only from a key silent for `kReclaimMilliseconds` (8 s, by then its session has closed), the quietest first;
  with none free, a new speaker's frames are dropped and counted (`framesDroppedForWantOfARing`).
- **`write` never blocks, allocates or logs**: it only tries the lock and drops the frame when it is taken
  (`droppedFrames`, with frames that carry no rate). Frames are mixed to mono. A multiple of 16 kHz is box-filtered by
  its factor (48 kHz: means of 3), the partial sum kept across writes; any other rate (a Bluetooth headset's 24 or
  8 kHz microphone, 44.1 kHz) is interpolated linearly, through a one-pole low-pass near 7 kHz when it is higher
  (until 2026-12-08 those frames were dropped, so the user's own speech on such a headset was never captioned).
- **`statistics()`**: the rings claimed and both drop counts, which the captions log every 10 s and at their stop
  (`captionAudioStatistics`).
- **`drain`** (the captions worker, every 60 ms) copies each key's samples since the last drain out under the lock and
  hands them over after releasing it, so a slow consumer never holds up an audio thread.
- **Key 0 is the user's microphone**, skipped while muted (`setMicrophoneMuted`, from the context's `setIsMuted`: the
  shared device keeps recording while muted). Skipped frames are not counted as dropped.

Where frames come from (`GroupCallThreadLocalContext`, `Sources/OngoingCallThreadLocalContext.mm`):

- **Remote speakers, both engines**: the context sets `GroupInstanceDescriptor::onAudioFrame` (16-bit frames only;
  never for a screen share context, which has no tap). The custom engine already handed it every incoming audio
  channel's frames. The reference engine's per-receiver `GRAudioLevelSink` (tgcalls `group/GroupReferenceAudioSink.h`)
  now knows its SSRC from `wireRemoteAudioLevelSinks()` and passes each frame to `onAudioFrame` before measuring its
  level, on the playout thread; the level is unchanged. `SetRawAudioSink` is still set once per receiver.
- **The microphone**: the shared audio device's `WrappedAudioDeviceModuleIOS::RecordedDataIsAvailable`, the raw
  capture before any engine (`writeCaptionMicrophone`, under a mutex of the device's own that it only tries). The
  group context sets its tap there when it is made (`setCaptionAudioTap`; a later group context's replaces it) and
  clears it at dealloc only if it is still its own (`clearCaptionAudioTap`). Without the shared device
  (`ios_killswitch_group_shared_audio`) the user's own speech is not captioned.
- **API**: `setCaptionAudioEnabled:`, `takeCaptionAudio` (SSRC → `NSData` of floats) and `captionAudioStatistics`;
  Swift `OngoingGroupCallContext.setCaptionAudioEnabled(_:)` / `takeCaptionAudio() -> [UInt32: [Float]]` /
  `captionAudioStatistics()` (`submodules/TelegramVoip/Sources/GroupCallContext.swift`, under `#if os(iOS)`:
  Telegram-Mac builds that file with its own context, which has a caption sink instead).
- **Tests** (host, no iOS): `//submodules/TgVoipWebrtc:caption_audio_tap_test` (the rates, any rate's pitch, the 8 s
  bound, drain order, a muted key 0, nothing written while off, silent receivers leaving the rings to speakers, a ring
  taken back after 8 s of silence, a writer that never waits for a held lock or a blocked consumer) and
  `:group_reference_audio_sink_test` (frames reach `onAudioFrame` with their SSRC, the level unchanged, frames that
  are not 16-bit not forwarded). The tgcalls change is commit `e9aecc1` on its local branch
  `tinyasr-call-captions-tap`.

## Field trials: the process-wide string, and who reads it

M159's WebRTC reads field trials only through each object's `Environment`; the process-wide string
(`webrtc::DeprecatedGlobalFieldTrials`) is the fallback of an `Environment` created without trials of its own, and it is
looked up at every read, not copied when an object is made. So an engine that sets it changes every running call whose
objects read it, from then on.

- **`InstanceV2ReferenceImpl` (10.0.0, 11.0.0) runs on its own trials** (`CreateP2PFieldTrials`, tgcalls
  `group/GroupOpusDred.h`: Opus DRED's two receive trials when the call has DRED, nothing else) in every `Environment`
  it creates: the PeerConnection factory, the network manager, the port allocator and the signaling SCTP
  (`SignalingSctpConnection::Options::fieldTrials`; null for the other engines, the process-wide string). It never
  sets the process-wide string; until 2026-11-26 it set `WebRTC-Audio-iOS-Holding/Enabled/` there, replacing a running
  custom-engine group call's trials (its 32/40 kbit/s audio allocation, DRED, `DiscardPacketsWithUnknownSsrc`).
- `GroupInstanceReferenceImpl` runs on its own (`GroupReferenceFieldTrials`). `GroupInstanceCustomImpl`, `InstanceV2Impl`,
  `InstanceV2CompatImpl` and `CallCoreHost` still set and read the process-wide string.
- **The iOS audio device always restarts its audio unit when an interruption ends** (`tgcalls_audio_device_ios.mm`,
  `HandleInterruptionEnd`), what `WebRTC-Audio-iOS-Holding` turned on. The device is shared by the calls and outlives
  them, so it reads no call's trials; it read the process-wide string, which every 1:1 engine set and the custom group
  engine's string lacks, so before 2026-11-26 whether it restarted depended on which call had started last.
- **Opus DRED in 1:1 calls** (`InstanceV2ReferenceImpl` only; design telegram-ios
  `docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md`): `audio_dred` in the call's custom parameters
  (default on) and usable `Descriptor::opusDnnWeights`. The encoders get 1 s of DRED and the weights only (libopus's
  adaptive mode: DRED follows the loss WebRTC hears from the peer; FEC as negotiated), the audio sender's max bitrate
  is 64000 and the call's trials add `WebRTC-Audio-Allocation/min:48kbps,max:64kbps/`, so the audio floats between 48
  and 64 kbit/s with the bandwidth estimate (without DRED: 32 × 1024, which WebRTC's voice engine runs as a fixed
  allocation, min = max). The decoders get the weights. Under random loss the loss-based estimator holds the estimate
  at its floor, so the audio sits at 48 then (a device call at 17–24% loss: `Switch to HOLD. Bounded BWE: …`). Log:
  `InstanceV2ReferenceImpl: Opus DRED on, weights 1998208 bytes, audio 48000-64000 bps (caller)`. CLI:
  `tgcalls/tools/cli/CLAUDE.md`, "Opus DRED in 1:1 calls".

## Recording what a call plays (debug builds)

A debug build launched with `TG_CALL_PLAYOUT_WAV=1` writes everything `AudioDeviceIOS` plays, from each `StartPlayout`
to its `StopPlayout`, to `Documents/call-playout-<yyyyMMdd-HHmmss>.wav` in the app's data container: 16-bit PCM at
the playout rate, the final buffer of `OnGetPlayoutData` (after the shared device's mix, every call and participant
after NetEq, tones included). On a simulator the container is a Mac directory (`xcrun simctl get_app_container <udid>
ph.telegra.Telegraph data`); on a phone, `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer
--domain-identifier ph.telegra.Telegraph --source Documents/<file> --destination <file>`. Launch: `SIMCTL_CHILD_TG_CALL_PLAYOUT_WAV=1 xcrun
simctl launch …` or `devicectl device process launch -e '{"TG_CALL_PLAYOUT_WAV":"1"}' …`. The call log says
`CallPlayoutRecorder: recording playout (…) to <path>` and, at the end, the seconds written and samples dropped.

The audio thread only copies into a 10 s ring (`platform/darwin/iOS/CallPlayoutRecorder.{h,cpp}`: no lock, allocation
or I/O there; what does not fit is dropped and counted); a writer thread drains it every 200 ms and rewrites the
header, so a file stays playable if the app is killed. Release builds compile the switch out. Test:
`//submodules/TgVoipWebrtc:call_playout_recorder_test` (host; the test file is excluded from the app's glob).

## Known Issues
- `ThreadLocalObject::~ThreadLocalObject()` posts fire-and-forget cleanup tasks to the tgcalls media thread. If the process does orderly static destruction, the static thread pool may be torn down while these tasks are still executing, causing "pure virtual function called". The CLI tool uses `_exit()` to avoid this. This is not a problem in the real Telegram app.
- `SignalingSctpConnection::OnReadyToSend()` had a missing `break` after the first send failure in its pending-data flush loop. This could cause application-level message reordering (though the application handles it gracefully via `_pendingIceCandidates` buffering). Fixed in our fork.
- `InstanceV2ReferenceImpl::writeStateLogRecords()` had a use-after-free: it captured a raw `Call*` pointer on the media thread and posted it to the worker thread. If `stop()` called `_peerConnection->Close()` (which destroys `Call`) between the post and worker thread execution, the worker thread would dereference a dangling pointer. The `call_ptr_` field in WebRTC's `PeerConnection` is `Call* const` and is never nulled, so the existing null check didn't catch this. Fixed with an `_isStopped` atomic flag checked in the worker thread lambda before accessing `call`. Manifested as ~2% segfault rate under 250-process parallel load; 100% pass rate after fix (5000/5000).
- WebRTC's `RTC_LOG` writes to stdout, not stderr. There is no way to separate it from application output within a single process. The local mass test harness (`run-local-test.sh`) works around this by using separate processes and checking exit codes rather than parsing output.
