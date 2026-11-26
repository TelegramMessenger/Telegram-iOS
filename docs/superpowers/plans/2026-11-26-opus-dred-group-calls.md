# Opus DRED in Group Calls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** iOS group-call senders put 1 s of Opus DRED in every audio packet at a fixed 40000 bps and a fixed loss
figure; iOS group-call listeners rebuild lost audio from it (played late) and conceal the rest with Opus's neural
concealment, capped at 1 s per gap.

**Architecture:** libopus 1.6.1 built with `--enable-dred` (DRED format version 12). One `TGCALLS PATCH` in the
WebRTC fork (`third-party/webrtc/webrtc`, branch `telegram-m159`): two encoder config fields, a decoder-side DRED parse
behind the field trial `WebRTC-Audio-OpusDred`, and NetEq handing the decoder the length of a sequence-number gap.
tgcalls turns it on for both group engines from two descriptor fields; the app reads two app-config values.

**Tech Stack:** C/C++20 (WebRTC M159, libopus 1.6.1), Objective-C++, Swift, Bazel (`Make.py`; host `cc_test`s via
`./build-input/bazel-9.2.0-darwin-arm64`).

**Spec:** `docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`

## Global Constraints

- libopus **1.6.1**, tarball sha256 `6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1`, configured with
  `--enable-dred`, weights compiled in, no OSCE.
- DRED duration `100` (×10 ms = 1 s); fixed loss figure from the server, intended `25`; group bitrate with DRED exactly
  `40000` bps in both engines (not ×1024), fixed under congestion.
- Field trials: `WebRTC-Audio-OpusDred/Enabled/` (DRED receive + decoder complexity 5),
  `WebRTC-Audio-OpusGeneratePlc/Enabled/` (existing upstream trial), `WebRTC-Audio-Allocation/min:40kbps,max:40kbps/`
  when sending DRED.
- App-config keys: `group_call_dred_loss` (number, percent; absent/0 = no DRED sent),
  `ios_killswitch_disable_group_call_dred_receive` (non-zero = receive side off).
- Opus concealment stops after **1 s** (48000 samples per channel at 48 kHz) of one gap; a decoded packet resets it.
- Recovery is keyed on missing **sequence numbers**: a timestamp jump with contiguous sequence numbers (a mute) is never
  a gap.
- No `#if`s for DRED in the fork; remove the dead `-DWEBRTC_OPUS_USE_CODEC_PLC` / `-DWEBRTC_OPUS_SUPPORT_DRED` defines.
- Fork work on a local branch `telegram-m159-opus-dred` off `afccbf9b1b`; tgcalls work on its current `development`
  checkout. **Never push** (owner's rule); the fork commit must reach GitHub before the gitlink bump reaches GitLab.
- Host tests use the `CHECK_TRUE` + `main()` pattern of `third-party/webrtc/tests/NetEqNormalTest.cpp`; every new
  tgcalls test with a `main()` is added to the `exclude:` list in `submodules/TgVoipWebrtc/tgcalls/Package.swift`.
- Run host tests as `./build-input/bazel-9.2.0-darwin-arm64 test <label> --test_output=errors` from the repo root.

## Review Focus

1. **A speaker who unmutes** after seconds of silence (timestamp jump, contiguous sequence numbers) must not get their
   pre-mute speech replayed as "recovered" audio. → Task 4, `testMuteIsNotAGap`.
2. **DRED from a different Opus version or garbage padding** (another client's 1.5.x DRED v10, a truncated packet) must
   be ignored without a crash. → Task 3, `testMalformedOrForeignDredIgnored`.
3. **Stereo receive decoders** (`channels == 2`): a DRED piece must decode to 480 × 2 samples. → Task 3,
   `testStereoDecoderDredPiece`.
4. **A codec change or buffer flush mid-call** must forget the previous packet, so the first packet after it is not
   treated as following a gap. → Task 4, `testFlushForgetsNewestPacket`.
5. **A non-48 kHz Opus decoder** (`AudioDecoderOpusImpl` accepts 16000) gets no DRED frames, since DRED's 10 ms pieces
   and RTP timestamps are 48 kHz here. → Task 3, `testNo48kNoDred`.

---

### Task 1: libopus 1.6.1 with DRED

**Files:**
- Create: `third-party/opus/opus-1.6.1.tar.gz` (from `https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz`,
  verify the sha256 above before adding)
- Delete: `third-party/opus/opus-1.5.1.tar.gz`
- Modify: `third-party/opus/BUILD` (tarball name ×3), `third-party/opus/build-opus-bazel.sh` (add `--enable-dred` to
  both `./configure` lines: the Linux one and the Apple one)
- Modify: `catalyst-build/native-scripts/opus.sh`, `catalyst-build/tools/native-libs.json` (1.5.1 → 1.6.1, add
  `--enable-dred` to the recipe)
- Create: `third-party/opus/tests/OpusDredSmokeTest.c`; add `cc_test(name = "opus_dred_smoke_test", srcs = [...],
  deps = [":opus"])` to `third-party/opus/BUILD`

**Interfaces:**
- Produces: `//third-party/opus:opus` is libopus 1.6.1 with DRED; the public headers are unchanged (same five files),
  so `third-party/webrtc/BUILD`'s `copy_opus_headers` stays as is.

- [ ] **Step 1: Write the failing test** `OpusDredSmokeTest.c`: `opus_get_version_string()` contains `"1.6.1"`; an
  encoder (48000, mono, `OPUS_APPLICATION_VOIP`, bitrate 40000, `OPUS_SET_INBAND_FEC(1)`, `OPUS_SET_PACKET_LOSS_PERC(25)`,
  complexity 5) returns `OPUS_OK` for `OPUS_SET_DRED_DURATION(100)`; after encoding 2 s of a voiced test signal in 60 ms
  frames (a 120 Hz pulse train through a 2-pole resonator at 700 Hz, r = 0.97, scaled by 900, amplitude-modulated
  0.55 + 0.45·sin(2π·4t); measured with libopus 1.6.1 at these settings: DRED in 99% of 60 ms packets, average reach
  0.89 s, minimum 55 ms. A pure tone is no substitute: a 440 Hz sine gets DRED in 18% of packets), `opus_dred_parse`
  on the last packet (max 48000 samples, `defer_processing` 0) returns > 9600 (more than 200 ms of reach).
- [ ] **Step 2: Run it to see it fail**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/opus:opus_dred_smoke_test --test_output=errors`
  Expected: FAIL (version 1.5.1, `OPUS_SET_DRED_DURATION` returns `OPUS_UNIMPLEMENTED`).
- [ ] **Step 3: Swap the tarball and add `--enable-dred`** (files above).
- [ ] **Step 4: Run the test** — same command. Expected: PASS.
- [ ] **Step 5: Commit**
  ```bash
  git add third-party/opus/opus-1.6.1.tar.gz third-party/opus/opus-1.5.1.tar.gz third-party/opus/BUILD \
    third-party/opus/build-opus-bazel.sh third-party/opus/tests/OpusDredSmokeTest.c \
    catalyst-build/native-scripts/opus.sh catalyst-build/tools/native-libs.json
  git commit -m "Opus 1.6.1 with DRED (format version 12)"
  ```

---

### Task 2: WebRTC fork — DRED and a fixed loss figure in the Opus encoder

**Files:**
- Fork setup (once): `git -C third-party/webrtc/webrtc switch -c telegram-m159-opus-dred afccbf9b1b`
- Modify (fork): `api/audio_codecs/opus/audio_encoder_opus_config.{h,cc}`,
  `modules/audio_coding/codecs/opus/opus_interface.{h,cc}`,
  `modules/audio_coding/codecs/opus/audio_encoder_opus.cc` (`RecreateEncoderInstance`, `SetProjectedPacketLossRate`,
  `SufficientOutputBufferSize`)
- Modify: `third-party/webrtc/BUILD` (delete the two dead defines from `platform_shared_flags`; add the test target)
- Create: `third-party/webrtc/tests/OpusDredTestSignal.h` (header-only test helper),
  `third-party/webrtc/tests/OpusDredEncoderTest.cpp`; `cc_test(name = "opus_dred_encoder_test")` shaped like
  `neteq_normal_test`

**Interfaces:**
- Produces (fork):
  - `AudioEncoderOpusConfig::dred_duration_10ms` (`int`, default 0, valid 0..104) and
    `AudioEncoderOpusConfig::fixed_packet_loss_percent` (`int`, default 0 = WebRTC's measured figure, valid 0..100);
    `IsOk()` rejects values outside.
  - `int16_t WebRtcOpus_SetDredDuration(OpusEncInst* inst, int32_t duration_10ms);` (0 ok, -1 error)
- Produces (tests): `std::vector<int16_t> MakeVoicedTestSignal(int sample_rate_hz, int milliseconds);` (the signal of
  Task 1, deterministic) and `std::vector<Buffer> EncodeWithDred(const Environment&, AudioEncoderOpusConfig, const
  std::vector<int16_t>& pcm)` returning one payload per packet, in `OpusDredTestSignal.h`.

- [ ] **Step 1: Write the failing tests** in `OpusDredEncoderTest.cpp` (encoder built with
  `AudioEncoderOpus::MakeAudioEncoder`, config: 60 ms frames, 40000 bps, `fec_enabled`, mono 48 kHz):
  - `testDredInEveryPacket`: `dred_duration_10ms = 100`, `fixed_packet_loss_percent = 25`: over 4 s, ≥ 90% of packets
    after the first 500 ms give `opus_dred_parse(...) > 0` (a standalone `OpusDREDDecoder`).
  - `testFixedLossIgnoresReports`: same config; mean packet size over 2 s after
    `OnReceivedUplinkPacketLossFraction(0.0f)` equals (±5%) the mean after `OnReceivedUplinkPacketLossFraction(0.5f)`,
    and both still carry DRED.
  - `testDefaultsUnchanged`: both fields 0: no packet carries DRED.
  - `testConfigBounds`: `IsOk()` is false for `dred_duration_10ms` 105 or -1 and `fixed_packet_loss_percent` 101 or -1.
- [ ] **Step 2: Run to see them fail**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:opus_dred_encoder_test --test_output=errors`
  Expected: build failure (no such config fields).
- [ ] **Step 3: Implement.** `RecreateEncoderInstance` calls `WebRtcOpus_SetDredDuration(inst_, dred_duration_10ms)`
  and, when `fixed_packet_loss_percent > 0`, passes it to `WebRtcOpus_SetPacketLossRate` instead of
  `packet_loss_rate_`; `SetProjectedPacketLossRate` keeps tracking `packet_loss_rate_` but does not call Opus while the
  fixed figure is set. `SufficientOutputBufferSize` adds 200 bytes when `dred_duration_10ms > 0`.
- [ ] **Step 4: Run the tests** — same command. Expected: PASS.
- [ ] **Step 5: Commit** (fork, then main repo)
  ```bash
  git -C third-party/webrtc/webrtc add api/audio_codecs/opus/audio_encoder_opus_config.h \
    api/audio_codecs/opus/audio_encoder_opus_config.cc modules/audio_coding/codecs/opus/opus_interface.h \
    modules/audio_coding/codecs/opus/opus_interface.cc modules/audio_coding/codecs/opus/audio_encoder_opus.cc
  git -C third-party/webrtc/webrtc commit -m "TGCALLS PATCH: Opus DRED (encoder)"
  git add third-party/webrtc/BUILD third-party/webrtc/tests/OpusDredTestSignal.h third-party/webrtc/tests/OpusDredEncoderTest.cpp
  git commit -m "webrtc: Opus DRED encoder test"
  ```

---

### Task 3: WebRTC fork — DRED recovery frames and capped concealment in the Opus decoder

**Files:**
- Modify (fork): `api/audio_codecs/audio_decoder.{h,cc}` (one new virtual),
  `modules/audio_coding/codecs/opus/opus_inst.h` (`OpusDREDDecoder* dred_decoder;` in `WebRtcOpusDecInst`),
  `modules/audio_coding/codecs/opus/opus_interface.{h,cc}`, `modules/audio_coding/codecs/opus/audio_decoder_opus.{h,cc}`,
  `experiments/field_trials.py` (register `WebRTC-Audio-OpusDred` beside `WebRTC-Audio-OpusGeneratePlc`)
- Create: `third-party/webrtc/tests/OpusDredDecoderTest.cpp`; `cc_test(name = "opus_dred_decoder_test")`

**Interfaces:**
- Consumes: Task 2's config fields and `EncodeWithDred`.
- Produces (fork):
  - `AudioDecoder::ParsePayloadWithGap(Buffer&& payload, uint32_t timestamp, uint32_t missing_samples)` returning
    `std::vector<ParseResult>`; base implementation returns `ParsePayload(std::move(payload), timestamp)`.
    `missing_samples` is per channel, RTP clock, the lost audio ending at `timestamp`.
  - `int16_t WebRtcOpus_DecoderEnableDred(OpusDecInst* inst);` — decoder complexity 5 and a DRED decoder (0 ok).
  - `int WebRtcOpus_DredParse(OpusDecInst* inst, OpusDRED* dred, const uint8_t* encoded, size_t encoded_len, int
    max_samples, int* dred_end);` — samples of reach (>0), 0 for none, <0 error; non-deferred.
  - `int WebRtcOpus_DredDecode(OpusDecInst* inst, const OpusDRED* dred, int offset_samples, int16_t* decoded, int
    samples_per_channel);` — samples per channel decoded, <0 error.
  - DRED recovery frames have `ParseResult::priority == 2` (in-band FEC stays 1, primary 0), are 10 ms each
    (`Duration()` = 480), and decode through `opus_decoder_dred_decode` on the stream's own decoder.

- [ ] **Step 1: Write the failing tests** in `OpusDredDecoderTest.cpp` (decoder via
  `AudioDecoderOpus::MakeAudioDecoder` with an `Environment` from `CreateEnvironment(std::make_unique<FieldTrials>(…))`;
  a packet `p` from the Task 2 encoder after ≥ 2 s of signal, timestamp `T`):
  - `testTrialOffIsParsePayload`: no trial: `ParsePayloadWithGap(p, T, 14400)` returns the same priorities/timestamps
    as `ParsePayload(p, T)`.
  - `testGapFilledEndingAtFec`: `WebRTC-Audio-OpusDred/Enabled/`, gap 14400 (300 ms); `F` = `p`'s in-band FEC
    duration (0 if none), `U` = `reach - dred_end` from `opus_dred_parse` on `p` (pick a `p` with `U ≥ 14400`):
    results are the primary at `T` (priority 0), FEC at `T - F` if any (priority 1), and DRED frames (priority 2) at
    `T - 14400, T - 13920, …, T - F - 480`; each DRED frame decodes to exactly 480 samples.
  - `testGapLongerThanReach`: gap 240000 (5 s): no DRED frame earlier than `T - reach` where `reach` is
    `WebRtcOpus_DredParse`'s return; reach ≤ 49920 (1.04 s).
  - `testGapShorterThanFec`: gap ≤ `F`: no priority-2 frames.
  - `testMalformedOrForeignDredIgnored`: `p` truncated to half; `p` with its padding bytes overwritten by 0xA5; a packet
    from an encoder without DRED: no crash, no priority-2 frames, primary still decodes or reports an error code.
  - `testStereoDecoderDredPiece`: a 2-channel decoder: each DRED frame decodes to 960 samples.
  - `testNo48kNoDred`: a 16000 Hz decoder with the trial: no priority-2 frames.
  - `testConcealmentStopsAfterOneSecond`: trials `WebRTC-Audio-OpusDred/Enabled/WebRTC-Audio-OpusGeneratePlc/Enabled/`:
    after one `Decode`, repeated `GeneratePlc(480, &buf)` calls append audio until 48000 samples in total, then append
    nothing; after another `Decode`, `GeneratePlc` appends again.
- [ ] **Step 2: Run to see them fail**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:opus_dred_decoder_test --test_output=errors`
  Expected: build failure (`ParsePayloadWithGap` undeclared).
- [ ] **Step 3: Implement.** `AudioDecoderOpusImpl` reads `WebRTC-Audio-OpusDred` like `generate_plc_` and calls
  `WebRtcOpus_DecoderEnableDred` when on (and the rate is 48000). `ParsePayloadWithGap`: build `ParsePayload`'s results;
  if enabled and `missing_samples > 0`, parse DRED into an `OpusDRED` held by a `std::shared_ptr` that the frames share,
  and add one frame per 10 ms over `[T - min(missing, reach - dred_end) rounded down to 480, T - fec_duration)`.
  `GeneratePlc` counts appended samples per channel since the last decode (normal, FEC or DRED) and appends nothing
  once the count reaches `sample_rate_hz_`. `WebRtcOpus_DecoderFree` destroys the DRED decoder.
- [ ] **Step 4: Run the tests** — same command, plus `//third-party/webrtc:neteq_normal_test`. Expected: PASS.
- [ ] **Step 5: Commit**
  ```bash
  git -C third-party/webrtc/webrtc add api/audio_codecs/audio_decoder.h api/audio_codecs/audio_decoder.cc \
    modules/audio_coding/codecs/opus/opus_inst.h modules/audio_coding/codecs/opus/opus_interface.h \
    modules/audio_coding/codecs/opus/opus_interface.cc modules/audio_coding/codecs/opus/audio_decoder_opus.h \
    modules/audio_coding/codecs/opus/audio_decoder_opus.cc experiments/field_trials.py
  git -C third-party/webrtc/webrtc commit -m "TGCALLS PATCH: Opus DRED (decoder)"
  git add third-party/webrtc/BUILD third-party/webrtc/tests/OpusDredDecoderTest.cpp
  git commit -m "webrtc: Opus DRED decoder test"
  ```

---

### Task 4: WebRTC fork — NetEq passes sequence-number gaps to the decoder

**Files:**
- Modify (fork): `modules/audio_coding/neteq/neteq_impl.{h,cc}` (insert path; reset where `packet_buffer_->Flush()` is
  called and in `FlushBuffers`)
- Create: `third-party/webrtc/tests/NetEqDredTest.cpp`; `cc_test(name = "neteq_dred_test")`

**Interfaces:**
- Consumes: `AudioDecoder::ParsePayloadWithGap` (Task 3), `EncodeWithDred` (Task 2).
- Produces: `NetEqImpl` keeps `std::optional<NewestPrimaryPacket> newest_primary_` (`uint16_t sequence_number;
  uint32_t timestamp; uint32_t duration;`) and calls `ParsePayloadWithGap` instead of `ParsePayload` for non-CNG
  packets.

The gap rule (the one thing the signature does not determine):
```cpp
uint32_t missing = 0;
if (newest_primary_ && IsNewerSequenceNumber(seq, newest_primary_->sequence_number)) {
  const uint16_t lost = seq - newest_primary_->sequence_number - 1;
  const uint32_t known_end = newest_primary_->timestamp + newest_primary_->duration;
  if (lost > 0 && IsNewerTimestamp(timestamp, known_end))
    missing = std::min<uint32_t>(timestamp - known_end, lost * this_packet_duration);
}
// then newest_primary_ = {seq, timestamp, this_packet_duration} when seq is newer (or unset)
```
Measured from the newest packet's end, not from what NetEq has played: a concealed stretch is recovered and played
late (owner's decision; `sync_buffer_->end_timestamp()` does not move during concealment).

- [ ] **Step 1: Write the failing tests** in `NetEqDredTest.cpp`: a NetEq from `DefaultNetEqFactory` with
  `enable_muted_state = true`, Opus registered at payload type 111 (`SdpAudioFormat("opus", 48000, 2)`), fed packets
  from `EncodeWithDred` (60 ms, 40000 bps, FEC, DRED 100, fixed 25) at their send times, `GetAudio` every 10 ms:
  - `testBurstRecovered`: 8 s of signal, packets 50–54 lost (300 ms). Rebuilt audio is played late, so NetEq still
    conceals while it waits: the measure is audio decoded from FEC or DRED, `NetworkStatistics().secondary_decoded_rate`
    (Q14, read once at the end) × output samples. With `WebRTC-Audio-OpusDred/Enabled/` it is at least 9600 samples
    (200 ms) more than without the trial, and `concealed_samples` is not larger than without it.
  - `testMuteIsNotAGap`: packets stop for 3 s with contiguous sequence numbers and timestamps advanced by 3 s: with
    the trial, `fec_packets_received` (lifetime) equals the run without the trial.
  - `testSequenceWrap`: sequence numbers start at 65530, two packets lost across the wrap: audio decoded from FEC or
    DRED exceeds the run without the trial by at least 2400 samples.
  - `testReorderAndDuplicates`: packet n+1 delivered before n, packet n+2 delivered twice: every `GetAudio` returns
    `kOK` with 480 samples per channel.
  - `testFlushForgetsNewestPacket`: a payload-type change (register Opus also at 112 and switch) after a loss: no
    priority-2 frames from the first 112 packet (`fec_packets_received` unchanged by it).
  - `testMutedAfterConcealment`: trials `OpusDred` + `OpusGeneratePlc`, packets stop: `GetAudio` reports `muted` within
    1.5 s.
- [ ] **Step 2: Run to see them fail**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:neteq_dred_test --test_output=errors`
  Expected: FAIL on `testBurstRecovered` and `testSequenceWrap` (no DRED frames inserted yet).
- [ ] **Step 3: Implement the gap rule** in `InsertPacketInternal` (duration from `PacketDuration` on the payload).
- [ ] **Step 4: Run the tests** — same command, plus the Task 3 test and `neteq_normal_test`, each also under ASan:
  `--per_file_copt=third-party/webrtc/webrtc/modules/audio_coding/.*@-fsanitize=address --linkopt=-fsanitize=address`.
  Expected: PASS, no ASan reports.
- [ ] **Step 5: Commit**
  ```bash
  git -C third-party/webrtc/webrtc add modules/audio_coding/neteq/neteq_impl.h modules/audio_coding/neteq/neteq_impl.cc
  git -C third-party/webrtc/webrtc commit -m "TGCALLS PATCH: Opus DRED (NetEq)"
  git add third-party/webrtc/BUILD third-party/webrtc/tests/NetEqDredTest.cpp && git commit -m "webrtc: NetEq DRED test"
  ```

---

### Task 5: Quality report before senders go live (host)

**Files:**
- Create: `third-party/webrtc/tests/OpusDredQualityTool.cpp`; `cc_binary(name = "opus_dred_quality")` in
  `third-party/webrtc/BUILD` (same copts/deps as the tests)
- Modify: `docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md` (append "Results")

**Interfaces:**
- Consumes: Tasks 2–4 (encoder config, NetEq with the trials).
- Produces: `opus_dred_quality --input <raw s16le mono 48 kHz> --out-dir <dir> --seed <n>` printing one markdown table
  and writing one WAV per row.

Decisions the spec left to the builder (every encoder at complexity 5 explicitly: the host build is not `WEBRTC_IOS`
and would default to 9): senders **A** (today's iOS: 60 ms, 32768 bps, FEC, loss figure 0, no DRED), **B** (60 ms,
40000 bps, FEC, DRED 100, fixed 25), **B′** (B with FEC off, to judge the FEC call) and **C** (Android/desktop today:
120 ms, 32768 bps, FEC, loss figure 0, no DRED); receivers **1** (NetEq's own concealment) and **2** (`OpusDred` +
`OpusGeneratePlc`). Rows: A·1, A·2, B·1, B·2, B′·2, C·1, C·2 (C·2 is what rollout step 1 changes for every iOS listener
of an Android or desktop speaker); losses Gilbert–Elliott with
mean burst 3 packets at 5%, 10%, 20% average, and a "Wi-Fi stall" pattern (one 300–800 ms burst every 5 s), seeded;
packets arrive at their send times. Metrics per row: **recovered share** = audio decoded from FEC or DRED
(`NetworkStatistics().secondary_decoded_rate`, Q14, read once at the end, × output samples) / lost audio; concealed share
(`concealed_samples` / lost samples; rebuilt audio plays late, so this falls less than the recovered share rises); mean
jitter-buffer delay (`jitter_buffer_delay_ms / jitter_buffer_emitted_count`); and a WAV for listening.
Clean channel: A, B and B′ through receiver 1 with no loss, log-spectral distance (dB, 1024-point Hann frames, hop 512,
50 Hz–20 kHz, via `pffft`) against the input after cross-correlation alignment.

- [ ] **Step 1: Prepare the input** (the dictation clips, 9 languages):
  ```bash
  mkdir -p /tmp/dred-quality && cd /tmp/dred-quality && CL=$OLDPWD/submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Tests/Clips
  for f in en ru ar de pt uk ru-long en-short en-phrase; do afconvert -f WAVE -d LEI16@48000 -c 1 "$CL/$f.wav" "$f.wav"; done
  ```
  then concatenate the WAV payloads into `speech48k.pcm` (~56 s).
- [ ] **Step 2: Build and run**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 run //third-party/webrtc:opus_dred_quality -- --input /tmp/dred-quality/speech48k.pcm --out-dir /tmp/dred-quality/out --seed 1`
  Expected: a table where, for every loss pattern, row B·2's recovered share is above row A·1's; the clean-channel
  LSD of B and B′ is printed beside A's.
- [ ] **Step 3: Append the table** to the design doc under "Results (date)", with the WAV directory named.
- [ ] **Step 4: Commit**
  ```bash
  git add third-party/webrtc/BUILD third-party/webrtc/tests/OpusDredQualityTool.cpp docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md
  git commit -m "webrtc: Opus DRED quality report"
  ```
- [ ] **Step 5: STOP — checkpoint with the owner.** Show the table and the WAVs (the listener still hears concealment
  during an outage; success is lost speech recovered, played late). Continue to Task 6 only on the owner's word.

---

### Task 6: tgcalls — DRED in both group engines, and CLI switches

**Files:**
- Create (tgcalls): `tgcalls/group/GroupOpusDred.{h,cpp}`, `tgcalls/group/GroupOpusDredTest.cpp`
- Modify (tgcalls): `tgcalls/group/GroupInstanceImpl.h` (descriptor), `tgcalls/group/GroupInstanceCustomImpl.cpp`
  (encoder factory at `CreateAudioEncoderFactory<…>` ~line 1271; trial string in `start()` ~line 1151; with DRED,
  `_outgoingAudioBitrateKbit = 40`), `tgcalls/group/GroupInstanceReferenceImpl.cpp` (encoder factory ~line 699;
  `max_bitrate_bps` ~line 939 = 40000 with DRED; field trials construction),
  `tgcalls/group/GroupReferenceFieldTrials.{h,cpp}` + `GroupReferenceFieldTrialsTest.cpp`, `Package.swift` (exclude
  the new test), `tools/cli/main.cpp` + `tools/cli/group_participant.{h,cpp}` + `tools/cli/group_mode.cpp` +
  `tools/cli/CLAUDE.md`
- Modify (main repo): `submodules/TgVoipWebrtc/BUILD` (source list beside `GroupReferenceFieldTrials.cpp`;
  `cc_test(name = "group_opus_dred_test")` like `group_reference_field_trials_test`)

**Interfaces:**
- Consumes: Task 2's config fields.
- Produces:
  - `GroupInstanceDescriptor::dredFixedPacketLossPercent` (`int`, default 0 = no DRED sent) and
    `GroupInstanceDescriptor::dredReceiveEnabled` (`bool`, default false).
  - `GroupOpusDred.h` (namespace `tgcalls`): `constexpr int kGroupDredBitrateBps = 40000;`,
    `constexpr int kGroupDredDuration10ms = 100;`,
    `webrtc::scoped_refptr<webrtc::AudioEncoderFactory> CreateGroupAudioEncoderFactory(int dredFixedPacketLossPercent,
    bool includeL16);` (Opus — and L16 when asked — like the template factory; with loss > 0 the Opus config gets
    duration 100, the fixed figure, bitrate 40000),
    `std::string groupOpusDredFieldTrial(absl::string_view key, bool receive, bool send);` (the value for
    `WebRTC-Audio-OpusDred`, `WebRTC-Audio-OpusGeneratePlc`, `WebRTC-Audio-Allocation`, else ""), and
    `std::string groupCustomEngineFieldTrials(bool receive, bool send);` (the custom engine's whole trial string:
    today's with the allocation at `min:40kbps,max:40kbps` when sending, plus the two receive trials).
  - `GroupReferenceFieldTrials(bool iosInAppScreencast, bool dredReceive, bool dredSend)` answering through
    `groupOpusDredFieldTrial`.
  - CLI: `--dred-loss N` (every participant's `dredFixedPacketLossPercent`), `--dred-receive`, `--egress-loss RATE`
    (`sfuSetNetworkParams(handle, id, 1, 0, 0, RATE, 0)` for every participant: SFU → client loss), and
    `--ingress-loss RATE` / `--ingress-bandwidth BPS` (direction 0, client → SFU, every participant).

- [ ] **Step 1: Write the failing tests.** `GroupOpusDredTest.cpp`: `CreateGroupAudioEncoderFactory(25, false)`'s
  Opus encoder (format `opus/48000/2`, `ptime=60`, `useinbandfec=1`) puts DRED in ≥ 90% of packets after 500 ms;
  `CreateGroupAudioEncoderFactory(0, true)` lists L16 and its Opus packets carry none;
  `groupCustomEngineFieldTrials(false, false)` equals today's string exactly;
  `groupCustomEngineFieldTrials(true, true)` contains `WebRTC-Audio-Allocation/min:40kbps,max:40kbps/`,
  `WebRTC-Audio-OpusDred/Enabled/` and `WebRTC-Audio-OpusGeneratePlc/Enabled/` and not `min:32kbps`.
  `GroupReferenceFieldTrialsTest.cpp`: with `(false, true, true)` the three keys answer as above; with
  `(false, false, false)` they answer "".
- [ ] **Step 2: Run to see them fail**
  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:group_opus_dred_test //submodules/TgVoipWebrtc:group_reference_field_trials_test --test_output=errors`
  Expected: build failure.
- [ ] **Step 3: Implement** `GroupOpusDred`, the descriptor fields, both engines' wiring and the CLI flags.
- [ ] **Step 4: Run the tests** — same command. Expected: PASS.
- [ ] **Step 5: End-to-end check in the CLI** (both engines; a clean uplink, then an impaired one):
  ```bash
  ./build-input/bazel-9.2.0-darwin-arm64 build //submodules/TgVoipWebrtc/tgcalls/tools/cli:tgcalls_cli
  for engines in "--participants 2" "--participants 0 --reference-participants 2"; do
    for uplink in "" "--ingress-loss 0.2 --ingress-bandwidth 30000"; do
      lldb --batch -o 'br set -n WebRtcOpus_SetBitRate -C "register read w1" -G true' \
        -o 'br set -n WebRtcOpus_SetPacketLossRate -C "register read w1" -G true' \
        -o 'br set -n WebRtcOpus_DredDecode -G true' -o run -o 'br list' -- \
        ./bazel-bin/submodules/TgVoipWebrtc/tgcalls/tools/cli/tgcalls_cli --mode group ${=engines} --duration 15 \
        --dred-loss 25 --dred-receive --egress-loss 0.2 ${=uplink} | grep -E 'w1 = |hit count'
    done
  done
  ```
  Expected, in all four runs: after the first second every `WebRtcOpus_SetBitRate` `w1` is `0x00009c40` (40000), every
  `WebRtcOpus_SetPacketLossRate` `w1` is `0x00000019` (25), and `WebRtcOpus_DredDecode` has hits (few: the CLI's
  440 Hz sine carries DRED in only ~18% of packets, so no audio-level comparison is made).
- [ ] **Step 6: Commit** (tgcalls on `development`, then main repo)
  ```bash
  git -C submodules/TgVoipWebrtc/tgcalls add tgcalls/group/GroupOpusDred.h tgcalls/group/GroupOpusDred.cpp \
    tgcalls/group/GroupOpusDredTest.cpp tgcalls/group/GroupInstanceImpl.h tgcalls/group/GroupInstanceCustomImpl.cpp \
    tgcalls/group/GroupInstanceReferenceImpl.cpp tgcalls/group/GroupReferenceFieldTrials.h \
    tgcalls/group/GroupReferenceFieldTrials.cpp tgcalls/group/GroupReferenceFieldTrialsTest.cpp Package.swift \
    tools/cli/main.cpp tools/cli/group_participant.h tools/cli/group_participant.cpp tools/cli/group_mode.cpp \
    tools/cli/CLAUDE.md
  git -C submodules/TgVoipWebrtc/tgcalls commit -m "Group calls: Opus DRED at a fixed 40 kbit/s and loss figure; DRED receive"
  git add submodules/TgVoipWebrtc/BUILD && git commit -m "tgcalls: group Opus DRED sources and test"
  ```

---

### Task 7: App — the two server values, through to the descriptor

**Files:**
- Create: `submodules/TelegramCallsUI/Sources/GroupCallDredSettings.swift`,
  `submodules/TelegramCallsUI/Tests/GroupCallDredSettingsTests.swift`
- Modify: `submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift` (~line 1831, beside
  `voice_chat_send_bitrate`), `submodules/TelegramVoip/Sources/GroupCallContext.swift` (public init, `Impl.init`, both
  `GroupCallThreadLocalContext` calls ~lines 807/881), `submodules/TelegramVoip/Sources/macOS/GroupCallContext.swift`
  (same calls, passing `0` / `false`),
  `submodules/TgVoipWebrtc/PublicHeaders/TgVoipWebrtc/OngoingCallThreadLocalContext.h` + `Sources/OngoingCallThreadLocalContext.mm`
  (~lines 2542/2703)

**Interfaces:**
- Consumes: Task 6's descriptor fields.
- Produces:
  - `struct GroupCallDredSettings: Equatable { var fixedPacketLossPercent: Int32; var receiveEnabled: Bool }` with
    `static let lossAppConfigurationKey = "group_call_dred_loss"`,
    `static let receiveKillswitchAppConfigurationKey = "ios_killswitch_disable_group_call_dred_receive"` and
    `static func resolve(appConfigurationData: [String: Any]?, debugLossOverride: Int32?) -> GroupCallDredSettings`
    (loss: a number clamped to 0…100, anything else 0; the override wins when non-nil; receive: not
    `GroupCallEngineSelection.appConfigSwitchIsOn(killswitch value)`).
  - `OngoingGroupCallContext.init(…, dredFixedPacketLossPercent: Int32 = 0, dredReceiveEnabled: Bool = false)` (defaults
    keep `GroupCallScreencast.swift` unchanged).
  - ObjC `GroupCallThreadLocalContext` init: `dredFixedPacketLossPercent:(int32_t)… dredReceiveEnabled:(bool)…` right
    after `outgoingAudioBitrateKbit:`.
  - Debug builds read the launch environment `TG_GROUP_CALL_DRED_LOSS` as `debugLossOverride` (device checks before
    the server sends the key), as `TG_GROUP_CALL_CAPTIONS_SCRIPTED` does.

- [ ] **Step 1: Write the failing tests** `GroupCallDredSettingsTests`: `nil` data → `(0, true)`;
  `["group_call_dred_loss": 25.0]` → 25; `150.0` → 100; `-3.0` → 0; `"25"` → 0; override 30 with data 25 → 30;
  killswitch `1.0` or `true` → `receiveEnabled == false`; killswitch `0.0` → true.
- [ ] **Step 2: Run to see them fail**
  Run: `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache test --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCallsUI:TelegramCallsUITests`
  Expected: build failure (no `GroupCallDredSettings`).
- [ ] **Step 3: Implement** the settings type and the plumbing.
- [ ] **Step 4: Run the tests** — same command. Expected: PASS. Then the full app build (`Make.py build
  --continueOnError`, CLAUDE.md's command). Expected: success.
- [ ] **Step 5: Commit**
  ```bash
  git add submodules/TelegramCallsUI/Sources/GroupCallDredSettings.swift \
    submodules/TelegramCallsUI/Tests/GroupCallDredSettingsTests.swift \
    submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift \
    submodules/TelegramVoip/Sources/GroupCallContext.swift submodules/TelegramVoip/Sources/macOS/GroupCallContext.swift \
    submodules/TgVoipWebrtc/PublicHeaders/TgVoipWebrtc/OngoingCallThreadLocalContext.h \
    submodules/TgVoipWebrtc/Sources/OngoingCallThreadLocalContext.mm
  git commit -m "Group calls: Opus DRED switched by group_call_dred_loss, receive killswitch"
  ```

---

### Task 8: Integration — one fork commit, gitlinks, app build, size, docs

**Files:**
- Fork: squash the three `TGCALLS PATCH: Opus DRED (…)` commits into one `TGCALLS PATCH: Opus DRED` on
  `telegram-m159-opus-dred`
- Main repo: gitlinks `third-party/webrtc/webrtc`, `submodules/TgVoipWebrtc/tgcalls`;
  `submodules/TgVoipWebrtc/CLAUDE.md` (the fork-patch list: the new patch, its trial, the encoder fields);
  `CLAUDE.md` (host test list: `opus_dred_smoke_test`, `opus_dred_encoder_test`, `opus_dred_decoder_test`,
  `neteq_dred_test`, `group_opus_dred_test`)

- [ ] **Step 1: Squash** onto a fresh branch, after `git -C third-party/webrtc/webrtc log --oneline afccbf9b1b..HEAD`
  shows exactly the three DRED commits and `git -C third-party/webrtc/webrtc status --short` is empty:
  ```bash
  git -C third-party/webrtc/webrtc switch -c telegram-m159-opus-dred-squashed afccbf9b1b
  git -C third-party/webrtc/webrtc merge --squash telegram-m159-opus-dred
  git -C third-party/webrtc/webrtc commit -m "TGCALLS PATCH: Opus DRED"
  git -C third-party/webrtc/webrtc diff telegram-m159-opus-dred --stat   # expected: empty
  ```
- [ ] **Step 2: Run every new host test** (Tasks 1–4 and 6) once more. Expected: PASS.
- [ ] **Step 3: Full app build** (`Make.py build --continueOnError`). Expected: success.
- [ ] **Step 4: Size.** Compare `Frameworks/TelegramUIFramework.framework/TelegramUIFramework` from the `.ipa` against a
  build of the commit before Task 1 (`stat -f %z`). Expected: about +2.1 MB; record the number in the design doc.
- [ ] **Step 5: Docs** (files above).
- [ ] **Step 6: Commit**
  ```bash
  git add third-party/webrtc/webrtc submodules/TgVoipWebrtc/tgcalls submodules/TgVoipWebrtc/CLAUDE.md CLAUDE.md \
    docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md
  git commit -m "Group calls: Opus DRED (fork + tgcalls)"
  ```
- [ ] **Step 7: Hand the device checks to the owner** (needs a phone and a real group call; nothing here is pushed):
  voice messages record and play (Opus upgrade); a group call with `TG_GROUP_CALL_DRED_LOSS=25` on one phone and a
  second phone on throttled Wi-Fi; CPU of a call with and without DRED on an iPhone (Instruments, Time Profiler);
  list what must be pushed, in order: the fork branch to `ali-fareed/webrtc` (`telegram-m159`), tgcalls `development`,
  then telegram-ios.
