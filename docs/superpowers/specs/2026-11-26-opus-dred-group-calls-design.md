# Opus DRED in group calls — design

2026-11-26. Status: draft for the owner's approval.

## Intent

Group calls lose speech when a **listener** is on bad Wi-Fi: the SFU → listener leg drops packets, often in bursts,
and NetEq conceals the gaps. Opus DRED (Deep REDundancy, libopus 1.5+) puts up to ~1 s of compact neural redundancy in
every packet; a receiver that loses packets rebuilds the missing audio from the next packet that arrives.

The sender never learns about loss on the listener legs (RTCP from the SFU, if any, covers only the sender's uplink), so
DRED must be **forced on** at the sender rather than switched on by measured loss. The owner chose that, and the bitrate
that goes with it.

Prior art: [xiph/webrtc-opus-ng](https://github.com/xiph/webrtc-opus-ng) (branch `opus-ng`), an early-2024 proof of
concept on late-2023 WebRTC and a pre-1.5 Opus. Its WebRTC side (encoder knob, decoder DRED parse, NetEq insertion of
recovered audio) is the model for this port. We tried it in 2024 (Opus 1.5.1 with DRED in `79b44fc37c`, local unpushed
WebRTC branch `M123-opus`) and turned it off in June 2024 (`9094bb23b8`) because of **maintenance costs**. That is the
main constraint on this design.

## Goals, non-goals, anti-goals

Goals
- iOS group-call senders put DRED in every audio packet, switched by the server.
- iOS group-call listeners rebuild lost audio from DRED, and conceal what DRED cannot cover with Opus's neural
  concealment instead of NetEq's own.
- A small WebRTC fork diff that survives WebRTC upgrades with little work.

Non-goals
- 1:1 calls (neither sending nor receiving DRED for now; the decoder code is shared, so enabling it later is a field
  trial plus a sender setting).
- Android, desktop, web. They ignore the DRED bytes; their listeners gain nothing until they ship the same Opus version.
- Adaptive DRED driven by measured loss, SFU changes, OSCE (LACE/NoLACE), loading model weights at runtime.
- `voice_chat_send_bitrate`: not used for this (owner's decision).

Anti-goals (a failure even if it works)
- A large or scattered WebRTC patch that is expensive to carry across the next WebRTC bump.
- Main audio worse than today for listeners without DRED.
- A failure (crash, garbled audio) on the receive side with no way to switch it off from the server.

## Decided by the owner

1. **DRED format version 12** = libopus **1.6.1** (Opus 1.5.x writes version 10; a decoder ignores a version it does
   not know, so the two never interoperate).
2. **Force DRED in group calls** (option 1 below): a fixed loss figure given to the sender's Opus encoder.
3. **40 kbit/s by default when DRED is on**, set by the client itself, not through `voice_chat_send_bitrate`.
4. **Group calls run a fixed bitrate and a fixed DRED rate**, whatever the network reports. (The SFU is
   jitsi-videobridge; it probably sends senders no loss reports, but that no longer matters.)
5. **Rebuilt speech is played late** when the listener has already concealed that stretch (see Decoder and NetEq).
6. **Scope includes conference calls and RTC live streams** (see App).
7. **FEC off when sending DRED** (2026-11-26, after the quality report): almost the same recovery, less delay, main
   audio as today's; listeners without DRED stay as today (no FEC). Supersedes "FEC stays on" below.
8. **The late-playback delay is accepted** (57–178 ms mean at 5–27% burst loss in the report); no cap on how far back a
   gap is rebuilt.
9. **Senders on by default** (2026-11-26): `group_call_dred_loss` absent means DRED at 25%; the server turns senders off
   with `false` or 0. Supersedes rollout step 1's "ship with it absent".
10. **The neural weights are outside the library** (2026-11-26): tgcalls takes them as a parameter, and a call without
    them has no DRED (section 6). Supersedes "weights compiled in" under "Calls made in this document".

## Facts this design rests on

Measured in a throwaway spike (2026-11-26; tools and raw numbers were in `/tmp/dred-spike`, summary in the owner's
memory notes). Input: the dictation test clips (9 languages, 56 s) at 48 kHz; encoder settings as WebRTC M159 on iOS
(VOIP, mono, complexity 5, VBR, fullband, DTX off).

- **Opus sends DRED only when told about loss**, through `OPUS_SET_PACKET_LOSS_PERC`. At 0% it sends none. WebRTC
  feeds that figure from RTCP report blocks (`ChannelSend::OnReportBlockDataUpdated`), smoothed and capped at 20%
  (`kMaxPacketLossFraction`). At today's group settings (FEC on, ~32 kbit) DRED starts only at ~15% reported loss.
- **iOS group senders send 60 ms packets.** `GroupInstanceReferenceImpl` (the iOS default engine,
  `GroupCallEngineSelection.swift`) negotiates `ptime=60`; `GroupInstanceCustomImpl` asks for 120 but gets 60 because
  `WEBRTC_OPUS_SUPPORT_120MS_PTIME` is not defined. Android/desktop send 120 ms.
- **What reaches the encoder's bitrate** (CLI group call + lldb on `WebRtcOpus_SetBitRate`):
  - reference engine: `params.encodings[0].max_bitrate_bps = _outgoingAudioBitrateKbit * 1024`
    (`GroupInstanceReferenceImpl.cpp:939`); with 40 the encoder runs at 40960.
  - custom engine: the field trial `WebRTC-Audio-Allocation/min:32kbps,max:32kbps/` set in `start()`
    (`GroupInstanceCustomImpl.cpp:1151`) pins the encoder at 32000; `outgoingAudioBitrateKbit` (its `x-google-*`
    codec params) does not change it. (So `voice_chat_send_bitrate` has no effect on the custom engine today.)
- **DRED at 60 ms, FEC on, forced loss ≥ 25%:**

  | encoder bitrate | DRED | reach back, average (max) | total | main audio + FEC |
  |---|---|---|---|---|
  | 32768 | 4.2 kbit/s | 0.58 s (1.0 s) | 28.7 kbit/s | ~24.5 kbit/s |
  | **40960** | **6.7 kbit/s** | **0.72 s (1.0 s)** | 35.5 kbit/s | ~28.8 kbit/s (today's whole stream: 28.8, no FEC) |
  | 49152 | 6.8 kbit/s | 0.74 s (1.0 s) | 42.2 kbit/s | ~35.4 kbit/s |

  The design uses exactly 40000 bps, a little under the measured 40960. Forcing more than ~25% adds nothing with FEC
  on (libopus caps DRED's share at 0.7). DRED cannot reach further than ~1.04 s (26 latents). At 40 kbit/s, half the packets can rebuild ≥ 0.8 s and 85% ≥ 0.4 s (measured at 120 ms;
  60 ms has the same average reach).
- **Binary size** (iOS arm64, dead-stripped, stripped; libopus links only into `TelegramUIFramework`, so it is paid
  once): Opus 1.6.1 +16 KB over today's 1.5.1; `--enable-dred` +1.72 MB (the encoder's and decoder's models come with
  the flag); calling the DRED decoder +0.33 MB; **+2.05 MB total** (+1.74 MB compressed). Memory per instance: encoder
  31 → 109 KB, decoder 18 → 88 KB, plus an `OpusDRED` (11 KB) per parse.
- **CPU** (Apple M5 Max, one core; no iPhone number yet): encoder +0.12–0.15 points of a core with DRED on, sending or
  not; clean decoding unchanged at decoder complexity 5; per 10 ms of lost audio: NetEq-style classic concealment
  0.007 ms, Opus neural concealment ~0.1 ms, DRED synthesis ~0.1 ms; DRED parse 0.03–0.09 ms.
- **Neural concealment and DRED decoding both need decoder complexity ≥ 5** (`opus_decoder.c`:
  `enable_deep_plc = complexity >= 5`). NetEq uses the codec's concealment only with the field trial
  `WebRTC-Audio-OpusGeneratePlc` (`AudioDecoderOpusImpl::GeneratePlc`, M159); otherwise it runs its own expand and Opus's
  neural concealment never runs.
- **The extra bytes are safe on the path:** DRED rides in Opus padding (standard since RFC 6716, skipped by every
  decoder); `GroupFrameTransformer` encrypts Opus frames whole with no parsing or size limit; a 60 ms packet grows from
  ~215 to ~265 B.
- The `-DWEBRTC_OPUS_USE_CODEC_PLC` / `-DWEBRTC_OPUS_SUPPORT_DRED` defines in `third-party/webrtc/BUILD` are dead:
  nothing in M159 reads them.

## Approaches considered

1. **Fixed loss figure, FEC stays on** — chosen. Every packet carries DRED, and in-band FEC (LBRR) for listeners
   without DRED, which today's packets probably lack (Opus codes no FEC at a loss figure of 0). Smallest change.
2. Fixed loss figure, FEC off. A little more DRED per bit and more bits for the main audio, but listeners without DRED
   (all other platforms) get no protection at all. Not chosen; the clean-channel check shows what option 1's FEC costs.
3. Option 1 plus a higher bitrate through `voice_chat_send_bitrate`. Superseded by the owner's decision to make 40
   kbit/s the client's own default with DRED.
4. The SFU reports listener-leg loss to senders, DRED by measured loss. Needs server work, reacts after the loss, and
   WebRTC caps the figure at 20%. Dropped.

Model weights: compiled in (+2.05 MB) rather than a 2 MB runtime blob (`USE_WEIGHTS_FILE` + `OPUS_SET_DNN_BLOB`), whose
download, storage and versioning would be new maintenance. (Recommended to the owner; listed again under "Calls made
in this document".)

## Design

### 1. libopus 1.6.1 with DRED

- Replace `third-party/opus/opus-1.5.1.tar.gz` with the 1.6.1 release tarball (sha256
  `6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1`, as published in xiph's `SHA256SUMS.txt`), and
  `build-opus-bazel.sh` gets `--enable-dred` on every platform path (iOS, simulator, macOS host, Linux). Weights compiled
  in. No OSCE.
- Every `//third-party/opus` client gets 1.6.1: `OpusBinding` (voice messages), `ffmpeg`, `opusfile`, WebRTC/tgcalls,
  the tgcalls CLI, the Go SFU (cgo), `Tests/BroadcastRunner`. With DRED off and decoder complexity left at its default,
  their behaviour is Opus 1.6.1's; only state sizes grow. The watch app's own `OpusKit` is untouched.
- The WebRTC header copy (`copy_opus_headers` in `third-party/webrtc/BUILD`) keeps its list unless 1.6.1 needs another
  public header.

### 2. WebRTC fork: one `TGCALLS PATCH: Opus DRED` commit on `telegram-m159`

Kept to `api/audio_codecs/opus/`, `modules/audio_coding/codecs/opus/` and NetEq's insert path. No `#if`s (we always
build with DRED); the dead defines leave `third-party/webrtc/BUILD`.

Encoder
- `AudioEncoderOpusConfig` gets `dred_duration_10ms` (0 = off; 100 = 1 s) and `fixed_packet_loss_percent`
  (0 = WebRTC's measured figure, as today).
- `AudioEncoderOpusImpl`: sets `OPUS_SET_DRED_DURATION` on (re)creation; with `fixed_packet_loss_percent` set, the loss
  figure given to Opus is that value from the first packet on, and RTCP-measured loss is ignored (no 20% cap applies).
  With the bitrate fixed too, DRED's rate is fixed. `SufficientOutputBufferSize` gets headroom for the DRED bytes.

Decoder and NetEq (runtime switch: field trial `WebRTC-Audio-OpusDred`, read like `WebRTC-Audio-OpusGeneratePlc`)
- With the trial on, `AudioDecoderOpusImpl` sets decoder complexity 5 and creates an `OpusDREDDecoder` (lazily is fine).
- When NetEq inserts a packet that follows a gap (packets missing between what it holds or has played and this packet),
  the Opus decoder parses the packet's DRED and returns 10 ms recovery frames covering as much of the gap as DRED
  reaches, at a priority below in-band FEC (FEC wins where both exist), never overlapping audio already buffered.
  Recovered frames decode through `opus_decoder_dred_decode` on the stream's own decoder state.
- **A gap NetEq has already concealed is still recovered, and played late (owner's decision).** While concealing, NetEq
  does not advance the timestamp it expects next (`sync_buffer_->end_timestamp()` moves only on decoded audio;
  concealment is counted as `generated_noise_samples`), and it plays a packet carrying that timestamp when it arrives
  (`DecisionLogic`, expected packet available). So the gap is measured from `end_timestamp()`, as in the xiph patch and
  our 2024 `M123-opus` port: the listener hears the concealment, then the lost words, with their delay grown by up to
  the gap (at most DRED's ~1 s reach), which NetEq's accelerate then removes. Recovering only what has not been played
  would leave about one jitter-buffer depth, mostly covered by in-band FEC already.
- DRED is parsed only after a gap, never on every packet.
- Concealment of what DRED does not cover goes through the existing `GeneratePlc` path when `WebRTC-Audio-OpusGeneratePlc`
  is on, **limited to the first 1 s of a gap**: after that `GeneratePlc` returns nothing, NetEq falls back to its own
  expand, fades and reaches its muted state; a decoded packet resets the count. Without the limit, a participant who
  spoke and then muted costs every listener Opus concealment for the rest of the call: complexity-5 concealment never
  stops on its own (measured 0.055 ms per 10 ms indefinitely, against 0.007 for classic; M5 Max), NetEq's codec path
  never sets `expand_->Muted()`, muting stops RTP, and the reference engine never removes incoming audio streams.
- The xiph patch's own `GeneratePlc`, debug logging and test tools are not ported.
- Added after the final review (2026-11-26): a gap is measured only after a newer sequence number, so a sender that
  restarts its numbers (older number, newer timestamp) is followed without a rebuild; nothing is rebuilt when the packet
  arrives over 1 s later after the newest one than their timestamps are apart (a loss just before a stall would play
  stale; a mute is in the timestamps too, so a loss right after an unmute is rebuilt); the rebuilt frames take at most half of the packet buffer's free room, so they never cause a flush; and they
  carry their own priority (`AudioDecoder::kDredPriority`, 2), kept out of NetEq's FEC counters.

### 3. tgcalls

- `GroupInstanceDescriptor` gains two inputs: the forced loss figure for DRED (0 = no DRED sent) and whether DRED
  receiving is enabled.
- Sending (both engines), when the loss figure for DRED > 0:
  - the outgoing Opus encoder gets `dred_duration_10ms = 100`, `fixed_packet_loss_percent = <value>` and
    `fec_enabled = false` (decision 7);
  - bitrate fixed at exactly 40000 bps regardless of `outgoingAudioBitrateKbit` and of congestion: `min = max = 40 kbps`
    in both engines' `WebRTC-Audio-Allocation` trial (custom engine: its trial string; reference engine:
    `GroupReferenceFieldTrials`), and the reference engine's audio `max_bitrate_bps = 40000` (not its usual ×1024).
  - How the config reaches the encoder is the builder's choice; the calls made here prefer an `AudioEncoderFactory` in
    tgcalls that wraps the Opus one and edits `AudioEncoderOpusConfig` (so nothing goes through SDP).
- Receiving (both engines), when enabled: the group field trials include `WebRTC-Audio-OpusDred/Enabled/` and
  `WebRTC-Audio-OpusGeneratePlc/Enabled/` (custom engine: its `DeprecatedGlobalFieldTrials::Set` string; reference
  engine: `GroupReferenceFieldTrials`).
- Only builds against our WebRTC fork have DRED: Bazel defines `TGCALLS_ENABLE_OPUS_DRED`, and a tgcalls built without
  it (Telegram-Mac's `Package.swift`, tdesktop) treats both inputs as off (`groupOpusDredAvailable()`).

### 4. App

- `PresentationGroupCall` reads two app-config values and passes them through `GroupCallContext` →
  `OngoingCallThreadLocalContext` (ObjC bridge) → the descriptor:
  - `group_call_dred_loss` (decision 9): absent or `true` = DRED at 25%; `false` or 0 = senders send no DRED (and
    today's bitrate); another number = that loss figure (percent, clamped to 100); a value of another type counts as
    absent.
  - `ios_killswitch_disable_group_call_dred_receive` (non-zero = listeners keep today's NetEq concealment and ignore
    DRED), following `ios_killswitch_disable_concurrent_audio_session`.
- Scope (owner's decision): every connection `PresentationGroupCall` runs on a group engine — voice chats, conference
  calls (E2E, including a 1:1 call upgraded to one), RTC live streams (a viewer only receives). Screen-share connections
  (`GroupCallScreencast.swift`) stay as they are.

### 5. Rollout

1. ~~Ship with `group_call_dred_loss` absent: listeners decode and use Opus concealment; senders send nothing extra.~~
   Superseded by decision 9: the build ships with senders on (25%). Clients without DRED (older builds, Android,
   desktop) decode the main audio as before: an Opus decoder skips the extension.
2. ~~Turn senders on from the server once enough iOS clients decode.~~ The server keeps them on, or turns them off.
3. The killswitch turns the receive side off without a client release; `group_call_dred_loss = false` (or 0) turns
   senders off.

### 6. The neural weights outside the library (decision 10)

- libopus is built with `USE_WEIGHTS_FILE` (`third-party/opus/build-opus-bazel.sh`, the Catalyst script too): no
  weights in the library. Its DRED encoder, DRED decoder and neural concealment load them at run time from a blob
  (`OPUS_SET_DNN_BLOB`) and stay unloaded without one.
- The blob is `//third-party/opus:opus_dnn_weights`, written at build time by libopus's own
  `dnn/write_lpcnet_weights.c` from the same release's tables: 1,998,208 bytes for 1.6.1 (DRED encoder and decoder,
  PLC, FARGAN, PitchDNN; no OSCE). `opus_dred_smoke_test` pins its size, so an Opus bump cannot pair a library with
  another release's blob unnoticed.
- The fork: `AudioEncoderOpusConfig::dnn_weights` and `AudioDecoderOpusConfig::dnn_weights` (a
  `shared_ptr<const vector<uint8_t>>` each instance keeps, since libopus reads the models in place). An encoder asked
  for DRED without usable weights sends exactly what an encoder without DRED sends; a decoder without them has no DRED.
  `WebRtcOpus_DnnWeightsAreWellFormed` walks the blob's records first: libopus does not check that a blob parses and
  dereferences a null model list when it does not.
- tgcalls: `GroupInstanceDescriptor::opusDnnWeights`. Without usable weights the call is as before DRED, sending
  (loss figure 0, the app's bitrate, no 40 kbit/s pin) and receiving (no receive trials). The group engines'
  encoder and decoder factories (`CreateGroupAudioEncoderFactory`, `CreateGroupAudioDecoderFactory`) hand the
  weights to every Opus encoder and decoder. Their log line names them (`weights 1998208 bytes`, `no weights`,
  `not usable`).
- The iOS app downloads the blob (owner, 2026-11-26): it is the document of a public channel post, kept in Application
  Support/OpusDredWeights and used only when its size and sha256 match the pin (`GroupCallDredWeightsLoader`). A
  group call that needs it and starts without it cached waits at most 4 s for the download before creating its engine;
  then (or at once when the download fails) it starts without DRED, and the download goes on for the next call. Once
  a call has waited the whole 4 s (a download that hangs), later calls of the session do not wait: they start at once
  without DRED until a download lands (final review, 2026-11-26).
  The call's `Opus DRED:` log line says `weights: 1998208 bytes` or `none`. (For a few hours on 2026-11-26 it was a
  bundle resource instead.) A tgcalls built elsewhere (Android, desktop) gets DRED only once its app
  passes the blob.
- Checked equivalent: the same NetEq tests and quality report with the weights from the blob give the same numbers and
  byte-identical decoded audio (31 WAVs) as with the weights compiled in.

## Verification

Gates that need no device run on the Mac.

- **Quality, before senders go live (host test):** speech encoded at the group settings with and without DRED, Wi-Fi
  like burst loss (e.g. Gilbert–Elliott patterns at several rates), decoded through M159's NetEq; compare NetEq's own
  concealment, Opus concealment, and DRED. Report NetEq's concealment statistics and an objective distance from the
  clean decode (time-aligned if DRED audio is played late). The owner sees these numbers before step 2 of the rollout.
- **Main audio on a clean channel (host):** a decoder without DRED, no loss: today's sender (32768 bps, loss figure 0,
  hence no in-band FEC) against the DRED sender (40000 bps, fixed 25%, FEC on). Reports what the main audio gives up
  for FEC and DRED, against the anti-goal "main audio worse than today".
- **NetEq insertion unit tests (host):** gap detection with sequence/timestamp wraparound, reordering, duplicates, DTX,
  gaps longer than DRED's reach, DRED overlapping in-band FEC, a packet whose DRED is absent or malformed. Pattern:
  `//third-party/webrtc:neteq_normal_test`, with ASan on the touched sources.
- **tgcalls CLI group mode:** both engines, SFU egress loss to one listener (`GoSfu_SetNetworkParams`), DRED on vs off;
  lldb (or a log) confirms the encoder at 40000 bps and the fixed loss figure, both unchanged under an uplink bandwidth
  cap and SFU-side loss; DRED frames inserted and played late on the listener; a speaker who mutes stops costing the
  listener concealment after 1 s.
- **App:** `Make.py build`; `TelegramUIFramework` size delta (expect ~+2.1 MB); voice messages record and play (Opus
  upgrade); a real group call on a device with the server values set; encoder and concealment CPU on an iPhone.

## Constraints

- Fork process: the fork commit reaches GitHub (`ali-fareed/webrtc`, `telegram-m159`) before the gitlink bump reaches
  GitLab; nothing is pushed without the owner's word.
- `third-party/webrtc/BUILD` source lists follow any file the patch adds.
- tgcalls changes go to the tgcalls submodule with its own commit.

## Calls made in this document (owner to check)

- ~~Weights compiled in (+2.05 MB), not downloaded.~~ Superseded by decision 10: a blob outside the library, which the
  iOS app downloads from a public channel post on first need (owner, 2026-11-26), like the speech-to-text models.
- Forced loss figure 25% as the intended server value (beyond ~25% gains nothing with FEC on).
- 40 kbit/s is exactly 40000 bps in both engines (the reference engine's ×1024 is not applied).
- ~~FEC stays on with DRED (option 1).~~ Superseded by the owner's decision 7 (FEC off), from the quality report.
- Receive side for group calls only, behind one killswitch that covers both DRED decoding and Opus concealment.
- Server keys `group_call_dred_loss` and `ios_killswitch_disable_group_call_dred_receive` (names to be agreed with the
  server side).
- Config to the encoder through a tgcalls encoder factory, not SDP parameters.
- Opus concealment limited to the first 1 s of a gap (a small change in `AudioDecoderOpusImpl::GeneratePlc`), kept even
  once the reference engine recycles streams (below), since it is what lets NetEq reach its muted state at all.

## Left to the builder

- The NetEq integration details (where the gap is computed, packet-buffer helpers), adapted from the xiph patch to
  M159.
- The exact loss patterns and the objective metric of the quality test.
- The encoder-factory shape and the descriptor field names.

## Risks and open items

- The table's "main audio + FEC" column includes in-band FEC, which today's packets probably lack; main audio alone is
  lower. The clean-channel check measures it.
- **Related bug, separate work (owner: "we should recycle"):** the reference engine never removes an incoming audio
  stream (`removeSsrcs` is a no-op, `GroupInstanceReferenceImpl.cpp:1756`); the custom engine drops a channel after
  silence and caps their number. Every participant who has spoken keeps a receive stream (NetEq, decoder) for the rest
  of the call. To be investigated on its own; this design does not depend on it.
- Audio quality gain at our loss patterns is unmeasured until the host quality test.
- No iPhone CPU number; older chips without FEAT_DotProd take Opus's slower path.
- The DRED format is still experimental in libopus (extension 126, version 12); a later Opus may move to a final
  format that 1.6.1 cannot read, which would mean another Opus upgrade on every platform.
- Group calls with many unmuted speakers: +6.7 kbit/s per speaker on each listener's downlink.

## Results (2026-11-26, host quality report, plan Task 5)

`//third-party/webrtc:opus_dred_quality --input <56 s of the dictation clips, 48 kHz> --seed 1`; WAVs per row were
written to `/tmp/dred-quality/out/` (not kept in the repo). Senders: **A** today's iOS group sender (60 ms, 32768 bps,
FEC configured, loss figure 0, so libopus codes no FEC); **B** this design (60 ms, 40000 bps, FEC, DRED 1 s, loss figure
fixed at 25%); **B′** B with FEC off; **C** Android/desktop today (120 ms, 32768 bps, FEC, loss figure 0). Receivers:
**1** NetEq's own concealment; **2** `WebRTC-Audio-OpusDred` + `WebRTC-Audio-OpusGeneratePlc`. Packets arrive at their
send times; losses Gilbert–Elliott with mean burst 3 packets, or a Wi-Fi stall (one 300–800 ms burst every 5 s).
Recovered = lost audio decoded from FEC or DRED; concealed = concealment samples / lost samples (rebuilt audio plays
late, so concealment during the outage remains); delay = mean jitter-buffer delay; target = NetEq's mean target delay.

Re-measured on the final code (same input and seed, 2026-11-26). The rows with DRED moved once, at the final review's
fix of the DRED window (frames are no longer decoded from offsets the packet's DRED does not cover, which had counted as
recovered): B′·2 recovered 100/93/97/81% before (ge5/ge10/ge20/stall), 98/86/90/75% now, with 0–7 ms less delay. The
NetEq rules added after it (sequence restart, stall, packet-buffer room) change no figure here: the same run with the
stall and room rules disabled gives the same table.

| loss | row | lost | recovered | concealed | delay ms | target ms |
|---|---|---|---|---|---|---|
| ge5 | A·1 | 6.0% | 0% | 128% | 20 | 21 |
| ge5 | A·2 | 6.0% | 0% | 129% | 30 | 21 |
| ge5 | B·1 | 6.0% | 12% | 115% | 37 | 39 |
| ge5 | B·2 | 6.0% | 98% | 90% | 88 | 39 |
| ge5 | B′·2 | 6.0% | 98% | 107% | 57 | 21 |
| ge5 | C·1 | 7.9% | 0% | 121% | 21 | 21 |
| ge5 | C·2 | 7.9% | 0% | 122% | 29 | 21 |
| ge10 | A·1 | 12.2% | 0% | 113% | 19 | 21 |
| ge10 | A·2 | 12.2% | 0% | 114% | 30 | 21 |
| ge10 | B·1 | 12.2% | 9% | 104% | 37 | 39 |
| ge10 | B·2 | 12.2% | 91% | 73% | 115 | 39 |
| ge10 | B′·2 | 12.2% | 86% | 90% | 75 | 21 |
| ge10 | C·1 | 15.2% | 0% | 111% | 17 | 21 |
| ge10 | C·2 | 15.2% | 0% | 112% | 21 | 21 |
| ge20 | A·1 | 26.6% | 0% | 106% | 18 | 21 |
| ge20 | A·2 | 26.6% | 0% | 107% | 30 | 21 |
| ge20 | B·1 | 26.6% | 9% | 95% | 37 | 40 |
| ge20 | B·2 | 26.6% | 90% | 49% | 165 | 40 |
| ge20 | B′·2 | 26.6% | 90% | 66% | 109 | 21 |
| ge20 | C·1 | 30.9% | 0% | 105% | 17 | 21 |
| ge20 | C·2 | 30.9% | 0% | 106% | 21 | 21 |
| stall | A·1 | 11.8% | 0% | 114% | 15 | 21 |
| stall | A·2 | 11.8% | 0% | 115% | 30 | 21 |
| stall | B·1 | 11.8% | 2% | 112% | 33 | 36 |
| stall | B·2 | 11.8% | 75% | 107% | 122 | 36 |
| stall | B′·2 | 11.8% | 75% | 112% | 90 | 21 |
| stall | C·1 | 12.7% | 0% | 113% | 16 | 21 |
| stall | C·2 | 12.7% | 0% | 114% | 30 | 21 |

Clean channel, receiver 1, log-spectral distance to the input (lower is closer):

| sender | total kbit/s | LSD dB |
|---|---|---|
| A | 29.4 | 10.66 |
| B | 34.9 | 11.19 |
| B′ | 34.2 | 10.72 |

Findings:
- DRED recovers 86–98% of lost speech under burst loss and 75% under Wi-Fi stalls (the shipped B′), against 0% today:
  today's senders code no FEC at all (their loss figure stays 0).
- Played late, the rebuilt speech costs delay: 57–109 ms of mean jitter-buffer delay for B′ (88–165 ms for B) against
  ~20 ms, growing with the loss rate, removed by accelerate between bursts. (The owner accepted decision 8 on the first
  measurement, 57–178 ms.)
- A first run showed 220–437 ms: the rebuilt pieces, reported to NetEq's delay estimator as arrivals, looked up to 1 s
  late and raised its target delay for good. Fixed in the fork (DRED frames no longer update arrival statistics;
  `neteq_dred_test`'s `testDredDoesNotRaiseTargetDelay`, 40 → 177 ms before, 40 → 40 after).
- FEC with DRED (B) against FEC off (B′): almost the same recovery, more delay (FEC frames raise NetEq's target from 21
  to ~39 ms), and a worse main audio on a clean channel (LSD 11.19 against 10.72; today's 10.66). B′ leaves listeners
  without DRED where they are today (no FEC), B gives them 2–12% recovered at that cost.
- Neural concealment alone (A·2, C·2) recovers nothing by definition; its value is in how the concealment sounds (WAVs).

## Size in the app (2026-11-26, plan Task 8)

`TelegramUIFramework` from the `debug_sim_arm64` `.ipa`, the same tree built with Opus 1.6.1 + `--enable-dred` against
Opus 1.5.1 without it: 552,120,336 against 549,990,640 bytes, **+2.13 MB** (+2.09 MB after `strip -x`; `__TEXT` +2.06
MB, `__DATA_CONST` +16 KB), in line with the spike's +2.05 MB. A release device build was not measured.

With the weights outside the library (decision 10, same configuration): `TelegramUIFramework` 552,193,520 →
550,233,424 bytes (**−1.96 MB**). The blob (1,998,208 bytes, the same bytes as libopus's own `write_lpcnet_weights`,
sha256 `f4aed08a…`) is downloaded on first need, so the app is 1.96 MB smaller.
