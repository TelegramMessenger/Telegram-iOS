# Opus DRED in 1:1 Calls (adaptive) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** DRED in 1:1 calls on InstanceV2ReferenceImpl, in libopus's adaptive mode, switched by the call's JSON
parameters (default on) and a Debug Settings row, at 64 kbit/s, with the weights from the existing downloader (no wait).

**Architecture:** tgcalls' `GroupOpusDred` gains 1:1 helpers (adaptive encoder factory, the call's own field trials,
the on/off rule, the log text); `InstanceV2ReferenceImpl` reads `audio_dred` and `Descriptor::opusDnnWeights` and
wires them. The app passes the cached weights through `OngoingCallContext`, starts a download when they are missing,
and writes the Debug override into the call's JSON.

**Tech Stack:** C++ (tgcalls, WebRTC M159 fork, libopus 1.6.1), ObjC++ wrapper, Swift (TelegramCallsUI,
TelegramVoip, DebugSettingsUI, TelegramUIPreferences), Bazel host tests and `Make.py test`.

**Spec:** `docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md` (builds on
`docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`).

## Global Constraints

- InstanceV2ReferenceImpl only (10.0.0, 11.0.0); no other engine changes behaviour, except that tgcalls' iOS audio
  device (shared by every call) now always restarts its audio unit after an interruption (spec decision 6, option A).
- JSON key `audio_dred`: absent or `true` = on, `false` = off (`getCustomParameterBoolDefaultTrue`).
- No loss preset: `fixed_packet_loss_percent` stays 0; FEC stays as negotiated.
- With DRED on: audio `max_bitrate_bps` = 64000 (a cap); off: 32 × 1024 as today.
- DRED needs usable weights (`groupOpusDnnWeightsUsable`); none or malformed = off both ways.
- No wait for the weights in 1:1 calls: cached or nothing, a background download otherwise.
- Only Bazel builds have DRED (`TGCALLS_ENABLE_OPUS_DRED`); fork-only fields stay inside that define.
- 11.0.0 runs on its own field trials: every `Environment` it creates (PeerConnection factory, network manager, port
  allocator, signaling SCTP) gets `webrtc::FieldTrials(p2pFieldTrials(_dred))`; it never calls
  `DeprecatedGlobalFieldTrials::Set` and never reads the process-wide string.
- Never push. tgcalls stays one commit (amend `ad637fa`); the fork is not changed by this plan.

## Review Focus

1. A 1:1 call on another engine (13.0.0, 14.0.0, 18/19) with `audio_dred` true: must be unchanged (no weights read, no 64 kbit/s).
2. DRED on at one end only (an old client, or `false` overridden on one side): audio must flow both ways; the DRED end just sends extension bytes the other ignores.
3. A group call and a 1:1 call at once (a held 1:1 call beside a custom-engine group call): neither's trials reach the other.
4. The JSON missing, empty or not an object, with the Debug override set: the override must still apply.
5. Weights arriving mid-call: the running call must stay as it started (no mid-call switch); the next call gets them.

---

### Task 1: The encoder's adaptive DRED, pinned at the fork level

**Files:**
- Test: `third-party/webrtc/tests/OpusDredEncoderTest.cpp`

**Interfaces:**
- Consumes: `opus_dred_test::GroupDredConfig()`, `MakeOpusEncoder`, `EncodePcm`, `DredReach` (`OpusDredTestSignal.h`).

- [ ] **Step 1: Write `testAdaptiveDredFollowsReportedLoss`** — config = `GroupDredConfig()` with `frame_size_ms = 20`,
  `bitrate_bps = 64000`, `fec_enabled = true`, `fixed_packet_loss_percent = 0`. Warm up 1 s, report 0.0: share of
  packets with DRED == 0. Report 0.2 (`OnReceivedUplinkPacketLossFraction`), encode 2 s: share ≥ 0.9 after the first
  500 ms. Print both shares.
- [ ] **Step 2: Run** `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:opus_dred_encoder_test --test_output=all`.
  Expected: PASS (characterisation: the fork already passes the measured loss when no figure is fixed). If it fails,
  stop and report: the adaptive premise of the spec does not hold.

### Task 2: tgcalls 1:1 helpers in GroupOpusDred

**Files:**
- Modify: `submodules/TgVoipWebrtc/tgcalls/tgcalls/group/GroupOpusDred.{h,cpp}`
- Test: `submodules/TgVoipWebrtc/tgcalls/tgcalls/group/GroupOpusDredTest.cpp`

**Interfaces:**
- Produces (namespace `tgcalls`):
  - `constexpr int kP2PDredMaxBitrateBps = 64000;`
  - `bool p2pOpusDredEnabled(bool requested, const GroupOpusDnnWeights &weights);` — available && usable && requested.
  - `webrtc::scoped_refptr<webrtc::AudioEncoderFactory> CreateP2PAudioEncoderFactory(bool dred, GroupOpusDnnWeights weights);`
    Opus only; with `dred` and usable weights each Opus config gets `dred_duration_10ms = kGroupDredDuration10ms` and the
    weights, nothing else (inside `TGCALLS_ENABLE_OPUS_DRED`).
  - `std::string p2pFieldTrials(bool dredReceive);` — the 1:1 call's whole trial string: `""`, or
    `WebRTC-Audio-OpusDred/Enabled/WebRTC-Audio-OpusGeneratePlc/Enabled/` when `dredReceive` (and available).
    Callers build `webrtc::FieldTrials` from it (a standalone registry in M159; nothing global).
  - `std::string p2pOpusDredDescription(bool requested, const GroupOpusDnnWeights &weights);` — `on, weights N bytes`,
    `off (audio_dred false)`, `off, no weights`, `off, weights N bytes, not usable`, `off (not in this build)`.
  - Decoders: the existing `CreateGroupAudioDecoderFactory(weights, false)`.

- [ ] **Step 1: Write tests** in `GroupOpusDredTest.cpp` (both builds run them; branch on `groupOpusDredAvailable()` as
  the existing tests do): `TestP2PEnabledRule` (requested × usable × available truth table);
  `TestP2PEncoderIsAdaptive` (factory with weights: an encoder from `GroupOpusFormat()` reports 0.0 → no DRED in 2 s,
  0.2 → DRED in ≥ 90% after 500 ms; no fixed figure: the packets at 0.0 equal those of `CreateP2PAudioEncoderFactory(false, …)`);
  `TestP2PWithoutWeightsIsTodays` (factory(true, nullptr) packets == factory(false, nullptr) packets);
  `TestP2PFieldTrials` (an `Environment` from `webrtc::FieldTrials(p2pFieldTrials(true))` reads both keys enabled,
  from `p2pFieldTrials(false)` both empty); `TestP2PTrialsIgnoreTheProcessWideString` (Review Focus 3: with the
  process-wide string set to `groupCustomEngineFieldTrials(true, true)`, an `Environment` from `p2pFieldTrials(false)`
  reads `WebRTC-Audio-Allocation` and `WebRTC-Audio-OpusDred` empty; restore the string after);
  `TestP2PDescription` (the five strings).
- [ ] **Step 2: Run** `… test //submodules/TgVoipWebrtc:group_opus_dred_test //submodules/TgVoipWebrtc:group_opus_dred_unavailable_test`. Expected: FAIL to compile (functions missing).
- [ ] **Step 3: Implement** the five items above; generalise the existing `GroupAudioEncoderFactory` with a mode
  (fixed: loss, no FEC, 40000 bps; adaptive: duration and weights only) rather than duplicating it.
- [ ] **Step 4: Run** the same two tests. Expected: PASS in both builds.

### Task 3: InstanceV2ReferenceImpl wiring, CLI

**Files:**
- Modify: `submodules/TgVoipWebrtc/tgcalls/tgcalls/Instance.h` (`Descriptor::opusDnnWeights`),
  `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2/InstanceV2ReferenceImpl.cpp`,
  `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2/SignalingSctpConnection.{h,cpp}` (`Options::fieldTrials`),
  `submodules/TgVoipWebrtc/tgcalls/tgcalls/platform/darwin/iOS/tgcalls_audio_device_ios.mm`,
  `submodules/TgVoipWebrtc/tgcalls/tools/cli/main.cpp` (1:1 descriptors get `gGroupDred.opusDnnWeights`),
  `submodules/TgVoipWebrtc/tgcalls/tools/cli/CLAUDE.md`
- Test: `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2/SignalingSctpOptionsTest.cpp` (the options test's file)

**Interfaces:**
- Produces: `std::shared_ptr<const std::vector<uint8_t>> Descriptor::opusDnnWeights;` (Instance.h, after
  `customParameters`-carrying `config` members, declaration order respected by any designated initializers).
- Produces: `std::optional<std::string> SignalingSctpConnection::Options::fieldTrials;` — `nullopt` (the other
  engines, unchanged): the process-wide string; a string: the connection's `Environment` gets its own
  `webrtc::FieldTrials` from it. `fromCustomParameters` leaves it `nullopt`.
- Consumes: Task 2's helpers.

- [ ] **Step 0: Test** in the signaling options test: `fromCustomParameters` of any JSON gives `fieldTrials == nullopt`.
  Run `… test //submodules/TgVoipWebrtc:signaling_sctp_options_test`: FAIL to compile; add the field; PASS.
- [ ] **Step 1: Wire it:** `_dredRequested = getCustomParameterBoolDefaultTrue(_customParameters, "audio_dred")`;
  `_dred = p2pOpusDredEnabled(_dredRequested, descriptor.opusDnnWeights)`; remove the constructor's
  `DeprecatedGlobalFieldTrials::Set`; every `CreateEnvironment` in the engine (factory, network manager, port
  allocator) gets `std::make_unique<webrtc::FieldTrials>(p2pFieldTrials(_dred))` (one copy each, owned by its
  environment), and the signaling connection's options `fieldTrials = p2pFieldTrials(_dred)`. In
  `tgcalls_audio_device_ios.mm`, `HandleInterruptionEnd` restarts the unit unconditionally (drop the
  `WebRTC-Audio-iOS-Holding` read and its include if unused; comment: every call wants it, the device is shared). No
  host test reaches the iOS device: checked by the app build (Task 5) and the final review. Encoder
  `CreateP2PAudioEncoderFactory(_dred, weights)`; decoder `CreateGroupAudioDecoderFactory(weights, false)`; audio
  `max_bitrate_bps = _dred ? kP2PDredMaxBitrateBps : 32 * 1024`; log once
  `InstanceV2ReferenceImpl: Opus DRED <p2pOpusDredDescription>, max bitrate <N>`.
- [ ] **Step 2: Build the CLI and run** `tgcalls_cli --mode p2p --version 11.0.0 --duration 8 --opus-dnn-weights
  bazel-bin/third-party/opus/opus_dnn_weights.bin --log-file /tmp/p2p-dred.log`.
  Expected: exit 0, audio heard both sides as in a run without the option, two
  `Opus DRED on, weights 1998208 bytes` lines (the log line also names the max bitrate, 64000), each side's Opus
  encoder created with DRED and weights (the fork's encoder log line), the decoder with DRED.
  The CLI's p2p media goes host to host over ICE, with no way to drop packets, so WebRTC measures 0% and no packet
  carries DRED here: the loss → DRED behaviour is pinned by Tasks 1–2, end to end by Task 6's device call.
- [ ] **Step 3: Controls:** the same with `--custom-params '{"audio_dred":false}' --custom-params2 '{"audio_dred":false}'`
  → `off (audio_dred false)`, no DRED encoder line, 32768 bps; without `--opus-dnn-weights` → `off, no weights`;
  `--version 13.0.0` with weights → no DRED line at all; mixed `--custom-params2 '{"audio_dred":false}'` → audio both
  ways (Review Focus 2).
- [ ] **Step 4: Commit** (amend tgcalls `ad637fa`, message "Opus DRED: group and 1:1 calls; debug playout recording").

### Task 4: App — loader rename and no-wait start

**Files:**
- Rename: `submodules/TelegramCallsUI/Sources/GroupCallDredWeightsLoader.swift` → `OpusDredWeightsLoader.swift`
  (class `OpusDredWeightsLoader`), test → `Tests/OpusDredWeightsLoaderTests.swift`; update `PresentationGroupCall.swift`.

**Interfaces:**
- Produces: `func prefetch(fetch: @escaping () -> Signal<Data?, NoError>)` — starts a download when not cached and none
  runs; returns at once.

- [ ] **Step 1: Test** `testPrefetchStartsOneDownloadAndCaches` (prefetch twice → `fetch.calls == 1`; after it lands,
  `cachedWeights() == blob`), `testPrefetchWithCachedWeightsDoesNothing` (`calls == 0`).
- [ ] **Step 2: Run** `Make.py test --target //submodules/TelegramCallsUI:TelegramCallsUITests`. Expected: FAIL to compile.
- [ ] **Step 3: Rename and implement** `prefetch` (calls `startDownloadIfNeeded`, ignores the outcome).
- [ ] **Step 4: Run** the tests. Expected: PASS.

### Task 5: App — 1:1 settings, Debug row, wiring

**Files:**
- Create: `submodules/TelegramCallsUI/Sources/CallDredSettings.swift`, `submodules/TelegramCallsUI/Tests/CallDredSettingsTests.swift`
- Modify: `submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift` (`callDredOverride: Bool?`, coded
  with `decodeIfPresent`/`encodeIfPresent`), `submodules/DebugSettingsUI/Sources/DebugController.swift` (row
  `callDred(Bool?)`, id 123, title "Calls: DRED", options Server/On/Off, after `groupCallDredLoss`),
  `submodules/TelegramVoip/Sources/OngoingCallContext.swift` (`opusDnnWeights: Data?` after `customParameters:`),
  `submodules/TgVoipWebrtc/PublicHeaders/TgVoipWebrtc/OngoingCallThreadLocalContext.h` and
  `Sources/OngoingCallThreadLocalContext.mm` (1:1 init: `opusDnnWeights:(NSData * _Nullable)` after
  `customParameters:`, copied into `Descriptor::opusDnnWeights` as in the group init),
  `submodules/TelegramCallsUI/Sources/PresentationCall.swift`.

**Interfaces:**
- Produces: `struct CallDredSettings { static let customParametersKey = "audio_dred"; static func serverValue(customParameters: String?) -> Bool?; static func requested(customParameters: String?, debugOverride: Bool?) -> Bool; static func customParameters(_ customParameters: String?, debugOverride: Bool?) -> String? }`.

- [ ] **Step 1: Tests** `CallDredSettingsTests`: `serverValue`: nil/`"{}"`/garbage/`{"audio_dred":1}`/
  `{"audio_dred":0}` → nil, `true`/`false` → that (only a JSON boolean counts, as tgcalls' `is_bool()`:
  `JSONSerialization` gives numbers as `NSNumber`, which `as? Bool` would accept, so check for `CFBoolean`); `requested`: nil/`"{}"`/garbage → true; `{"audio_dred":false}` → false;
  `{"audio_dred":true}` → true; override false/true wins over each. `customParameters`: nil override → input
  unchanged (also nil); override on garbage/nil → `{"audio_dred":…}`; on an object → the object with the key set, other
  keys kept (parse back and compare).
- [ ] **Step 2: Run** the TelegramCallsUI tests. Expected: FAIL to compile.
- [ ] **Step 3: Implement** `CallDredSettings`, the setting, the Debug row, the ObjC/Swift parameter and in
  `PresentationCall` at `.active`: `customParameters = CallDredSettings.customParameters(customParameters, debugOverride:
  …callDredOverride)`; if `requested`: weights = `OpusDredWeightsLoader.shared.cachedWeights()`, and when nil
  `prefetch(fetch: OpusDredWeightsLoader.channelPostFetch(engine: self.context.engine))`; pass `opusDnnWeights`;
  log `Opus DRED (1:1): server audio_dred <true|false|absent>, override <on|off|none>, weights <N bytes|none>`.
  The weights are read once, when the context is created (Review Focus 5: a download that lands mid-call serves the
  next call).
- [ ] **Step 4: Run** the TelegramCallsUI tests. Expected: PASS. Then `Make.py build --configuration=debug_sim_arm64`: green.

### Task 6: Docs, device check, commit

- [ ] **Step 1: Docs**: the spec's "Results" section (CLI numbers); `submodules/TelegramCallsUI/CLAUDE.md` (1:1 DRED:
  key, Debug row, weights, log lines); `submodules/TgVoipWebrtc/CLAUDE.md` (InstanceV2ReferenceImpl: `audio_dred`,
  64 kbit/s, its own field trials and no process-wide string; the iOS device's unconditional restart after an
  interruption; the `GroupReferenceFieldTrials` paragraph, which says the 1:1 engines rewrite the process-wide string:
  11.0.0 no longer does); root `CLAUDE.md` unchanged unless a new test target is added.
- [ ] **Step 2: Live check** with the owner: a 1:1 call K1 ↔ Duo (Duo on the link conditioner's loss) on 11.0.0;
  K1's console log shows `Opus DRED on`, the encoder line, and receive lines with gaps rebuilt.
- [ ] **Step 3: Commit** the main repo (spec, plan, app, docs, tgcalls gitlink). No push.

### Final review

- Fresh whole-branch review of this plan's commits (tgcalls amend diff vs `ad637fa`, main repo vs `c63ee06e7f`),
  with the Review Focus above.
