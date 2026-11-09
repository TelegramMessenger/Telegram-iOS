# Broadcast decoders

Parsing and decoding of group-call broadcast parts for the app-side player that replaced broadcast playback inside
tgcalls. The controller that decides what to fetch is `submodules/BroadcastPlayback`; decoded audio goes to the audio
core (`../BroadcastAudio/`).

Portable C++ in namespace `broadcast_media`, outside tgcalls: **nothing under `../tgcalls/` includes it**. It is
compiled into the `TgVoipWebrtc` objc_library and into the public host `cc_library`
`//submodules/TgVoipWebrtc:broadcast_media` (tests and the Mac testbench runner `Tests/BroadcastRunner`). It uses the
vendored FFmpeg (`//submodules/ffmpeg:ffmpeg`, the library and decoders the engine uses) and CoreVideo; it builds for
the Mac host and iOS, not Linux.

## What each piece is

- **`BroadcastPartHeader`**: the header in front of a video or unified part (signature `0xa12e810d`, the container as
  a TL string, the first event's offset, endpoint and rotation). Only the first event is read and the header ends after
  it, as the engine's `consumeVideoStreamInfo`. The C API's form returns offsets into the bytes.
- **`BroadcastListenerAudio`**: listener-audio parts (Ogg Opus, one channel per speaker).
  - `readListenerAudioInfo` reads what the controller needs without decoding: the duration, and endpoint → video
    channel id (bit i of `ACTIVE_MASK` → id i + 1, only when the counts match).
  - `decodeListenerAudio` decodes into per-ssrc spans for the core; `enqueueListenerAudio` hands them over.
- **`BroadcastVideoDecoder`**: video parts. One `VideoDecoder` per endpoint; a `VideoPart` per part, decoded lazily
  with the engine's frame choice (`frameAt`).
- **`BroadcastMediaC`** (`PublicHeaders/TgVoipWebrtc/BroadcastMediaC.h`): the C API for Swift.

## Rules that do not show up as build errors

- **Output matches the engine's.** The tests decode the same bytes through the engine's own decoders and require
  identical audio per ssrc and identical software frames. Those decoders left tgcalls with broadcast; a test-only copy
  is kept in `Tests/EngineReference/` (`:broadcast_engine_reference`, namespace `engine_reference`), verbatim apart
  from the namespace, the include guards and `VideoStreamingPart`'s two platform hooks (the tests compare software
  frames, so the hooks never ran on the host). **Never change its behaviour**: it is the specification the tests hold
  the decoders to, as `../BroadcastAudio/Tests/BroadcastAudioLevelsTest.cpp` keeps the engine's VAD. Flipping one
  sample of its audio or one luma byte of its frames fails both tests. The testbench's part-format test
  (`//Tests/BroadcastRunner:broadcast_part_format_test`) reads the emulated server's parts with it too.
- **Each audio part decodes on its own, with a fresh Opus decoder.** The engine gives every segment its own decoder
  (the old engine's `StreamingMediaContext`, `MediaSegment::audioDecoder`); its persistent decoder serves only
  unified AAC. So
  decoding is stateless: any thread, any order, again if a part is delivered again. One decoder kept
  across parts carries each part's tail into the next; `TestMatchesTheEngineAcrossConsecutiveParts` gives the reference
  a fresh decoder per part to catch it.
- **The channel map.** An update for frame f applies before frame f is read and evicts entries with its ssrc or its
  channel. A part without TG_META, or with an empty one (nobody speaking), has no audio and a duration of 0, as the
  engine reports it, so the controller moves on as soon as the next segment is ready. A part with more than 8 channels
  has no audio.
- **Threads.** Decoding audio may run anywhere. Handing a part to the core (`enqueueListenerAudio`,
  `BroadcastListenerAudioPartEnqueue`) runs on the core's control thread, the one that makes every other core control
  call: the core takes them through a single-producer queue.
- **Spans.** Each ssrc comes out from its first mapped 10 ms frame to its last, with zeros between. The core takes 32
  entries a segment, since a part's 8 channels can name more ssrcs in one second when speakers change channels. An ssrc
  that leaves the map mid-part is not level-reported for the rest of it, where the engine reported it at 0.
- **Hardware with a fallback.** With `allowHardware`, H.264 and HEVC decode through FFmpeg's VideoToolbox hwaccel (the
  app's media player's path) to pixel buffers. The `get_format` callback picks VideoToolbox only when FFmpeg offers it;
  a setup that fails makes FFmpeg fall back to software. VP9 (libvpx) and AV1 (dav1d) are software I420. Software
  frames that are not YUV420P / YUVJ420P are skipped and counted (`skippedFrames`); the engine copied them as I420.
- **Decoders per endpoint.** A `VideoDecoder` keeps its codec while parts keep the same codec parameters and time base
  (the engine's `areCodecParametersEqual`), and is flushed between parts.
  - A decoder and all its parts (open, `frameAt`, release) belong to one serial queue, and the parts play one after
    another in segment order.
  - `frameAt` decodes lazily, so it runs on that queue, not on a display link.
  - A part whose codec cannot be set up gives no frames and leaves the next call of the playing part to set the codec
    up again (`TestAFailedPartLeavesThePlayingOneWorking`). Before the final review it crashed that part.
- **Borrowing in the C API.** A `BroadcastVideoFrame` is valid until the next call on its part or the part's release;
  retain the pixel buffer to keep it. A part keeps its decoder alive.

## Tests and fixtures

`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:<target> --test_output=errors`:
- `broadcast_part_header_test`;
- `broadcast_listener_audio_test`. Its parts are written by `Tests/OggOpusTestWriter.h`, a C++ port of the testbench
  server's part builder (`tgcalls/tools/go_sfu/broadcast_ogg.go`) that can also place channel-map updates mid-part;
- `broadcast_video_decoder_test`. Its fixtures (`Tests/fixtures/*.mp4`: one-second, one-GOP slices of H.264, HEVC,
  VP9 and AV1) are generated by `Tests/fixtures/make-video-fixtures.sh` with Homebrew ffmpeg and committed.

## Real parts

The codecs real servers send are not pinned by any code, and the fixtures are generated. To capture real parts, run a
DEBUG build with `TG_BROADCAST_PART_CAPTURE=1` in the process environment (on the simulator:
`SIMCTL_CHILD_TG_BROADCAST_PART_CAPTURE=1 xcrun simctl launch …`). `NetworkBroadcastPartSource` then writes every part
it loads to `<caches>/broadcast-parts/`. Add captured parts as fixtures, with their codecs recorded here.
