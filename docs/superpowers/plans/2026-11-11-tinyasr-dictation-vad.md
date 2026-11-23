# Dictation speech detection with Silero VAD, Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The dictation's language clock counts only speech that Silero VAD hears. Noise doesn't start it, and pauses
don't advance it. A pause after a short phrase picks the language, and the language becomes final at 30 s of speech
or 60 s after the first speech.

**Architecture:**
- **The VAD:** a small Rust shim of our own over tinyasr's public `Vad` / `VadState` exposes Silero VAD through a C
  API, compiled into the one tinyasr archive. The engine wraps it as `SileroVADModel` / `SileroVADStream`.
- **Stretches of speech:** `DictationSpeechActivity`, pure values that apply silero's own `get_speech_timestamps`
  rules, turns per-chunk probabilities into stretches of speech held as recording positions.
- **The coordinator:** `DictationCoordinator` gets a detector seam (`DictationVoiceActivityDetecting`) and runs
  everything on seconds of speech:
  - checks come due on speech time;
  - tinylid hears only the speech;
  - the pause pick and the 60 s ceiling;
  - Stop waits for the detector.
- **The old onset:** `DictationSpeechOnset`, the −40 dBFS onset, is deleted.

**Tech Stack:**
- rules_rust (`rust_library` and `rust_static_library`);
- Swift, Foundation only in the engine;
- XCTest: the host `swift_test` with the real models, and `ios_unit_test` on the app side.

**Spec:** `docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md`, its 2026-11-11 amendment. That covers
decisions 12–14, the section "Speech detection (Silero VAD)", and the lines marked amended. Stage 1 is built on this
branch; its state is `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`.

## Deviations from the spec (decided while planning; reviewers should not flag these)

- **Speech starts at a probability of 0.5 or more**, as silero's code compares (`speech_prob >= threshold`). The spec
  says "above 0.5".
- **An open stretch whose silence has begun counts only up to where the silence began, plus the margin.** Silero's
  offline function decides only once a stretch closes. Counting this way keeps seconds of speech from ever going down
  when a stretch closes.
- **A pause check from 3 s of speech on can stop for an unsupported language**, as any check can. The spec's sentence
  was corrected to say so.
- **One detector per dictation, which holds the stream state.** Whether there is a VAD model is decided at the
  detector's first chunk, for the whole dictation.
- **The last part-chunk at Stop (under 32 ms) is not processed.**
- **What "the VAD's time for the replayed part" logs:** the latency from the first append until the detector has
  covered the replayed audio, once. That is what delays the first check; the compute time per chunk is not logged.
- **The coordinator tests use a fake detector:**
  - by default it is level-based: a chunk at −40 dBFS RMS or louder is speech. The existing tests' "loud = speech,
    quiet = not" keeps its meaning;
  - a test can also state the speech times outright.
- **"New speech" at the 60 s ceiling means at least 0.25 s more speech than the previous check had** (the shortest
  stretch that counts). Otherwise a stretch closing would add its 0.03 s margin and count as new speech, and the
  ceiling would re-check what is nearly the same window. That re-check is the risk the spec's rule exists for.
- **The detector reports in 32 ms chunks, and the tests feed 100 ms appends.** So a check now fires one append later
  than it did on the level onset:
  - windows read up to ~0.1 s longer, so the coordinator tests compare them with a helper at ±0.11 s;
  - sample counts handed over at a switch move by whole appends. Updating those numbers is not a behavior change; each
    one gets a ledger ruling.

## Global Constraints

- **Branch rules:** the work happens in the worktree `.claude/worktrees/tinyasr-dictation`, on branch
  `feature/tinyasr-dictation`.
  - Never merge to master and never push.
  - Commit with the attribution line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Stage files by explicit path only, never `git add -A`.
- **Worktree guard:** `git` and `source` can't appear in compound shell commands. Run each git command on its own, and
  run Make.py through the scratchpad's `make.sh` (`make.sh build|test <log> <args…>`), which sources `~/.zshrc` for the
  codesigning password.
- **The tinyasr submodule** (`third-party/tinyasr/tinyasr`, pinned `d9acbd3958`) is not modified. If Bazel can't build
  the shim the way Task 1 says, stop and ask the user (spec, "Build integration").
- **Rust flags:** `rustc_flags = ["-Copt-level=3", "-Ccodegen-units=1", "-Cpanic=abort"]`, no `-Clto`,
  `edition = "2024"`. tinyasr keeps `crate_features = ["std", "c-api"]`.
- **Swift:** every target keeps `copts = ["-warnings-as-errors"]`. A local `let` closure with `[weak x]` that also
  captures a mutable local must capture strongly instead (the Swift 6.4 miscompile in the root `CLAUDE.md`).
- **Apple's recognizers are never used for en/ru/uk/es/it/pt.** The VAD only drives the language choice, and the
  recognizers still get the whole recording.
- **Tunables:**

  | What | Value |
  |---|---|
  | Speech starts at | probability ≥ 0.5 |
  | Speech continues while | probability ≥ 0.35 |
  | Shortest stretch that counts | longer than 0.25 s |
  | Silence that ends a stretch | 0.1 s |
  | Margin on each side of a stretch | 0.03 s |
  | Lead-in before the first stretch | 0.2 s |
  | First pick | 2 s of speech at share 0.75, fallback to the leader at 4 s |
  | Re-checks | every 1 s of speech |
  | Switch | share 0.9 on 2 checks in a row (1 when collapsed) |
  | Final | at 30 s of speech, or 60 s of recording after the first speech |
  | Pause pick | 1 s without speech, after at least 1 s of speech |
  | Unsupported-language stop | score 0.8 and candidates under 0.1, from 3 s of speech |
  | Kept-audio cap while waiting | 150 s |
  | No-answer timeout | 2.5 s |

- **Logging:** through the coordinator's `log` closure. There are no new user-visible strings.
- **Commands** (`MAKE_BUILD` and `HOST_TEST` below):
  - `MAKE_BUILD`: `make.sh build <log> --buildNumber=1 --configuration=debug_sim_arm64`.
  - `HOST_TEST`: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`.
  - One test class: add `--test_filter=<Class>`; comma lists are not supported.
  - **Read the build's own exit status.** For test runs, confirm the tests started ("Executed N tests").
- **Simulator K3** (`4483DD69-685A-4FE1-89BE-65F992C271F2`) is granted for this feature's checks. Debug Settings ▸
  "Input V3" has to be off for dictation. Turn it off for the check and back on afterwards, confirmed by screenshot.

## Review Focus

1. **Stop right after a long recording is turned into dictation, while the detector is still behind.** The last check
   must see all the speech, not an undercount. Test: Task 5 `testStopWaitsForTheDetector`.
2. **The VAD model is missing or won't load.** The dictation must still work, with all audio counting as speech. Test:
   Task 5 `testWithoutADetectorEverythingCountsAsSpeech`.
3. **A replayed recording holding a short phrase, a pause and more speech.** The pause must not pick early: the speech
   after it is already recorded. Test: Task 5 `testAPauseInsideReplayedAudioDoesNotPick`.
4. **Speech over steady background noise.** It must still count as speech. Test: Task 1 `testSpeechOverNoiseIsSpeech`.
5. **Speech dropped by the waiting cap (a model download, stage 2).** The window must be cut from what is still kept,
   without a crash or an index out of range. Test: Task 5 `testTheWindowSkipsDroppedAudio`.

---

### Task 1: Silero VAD's C entry point, the Bazel archive, and the Swift wrapper

**Files:**
- Create: `third-party/tinyasr/vad/src/lib.rs`, `third-party/tinyasr/vad/include/tgvad.h`
- Modify: `third-party/tinyasr/BUILD`, `third-party/tinyasr/CLAUDE.md`
- Create: `…/ChatInputDictationEngine/Sources/SileroVAD.swift`, `…/Tests/SileroVADTests.swift`
- Modify: `…/ChatInputDictationEngine/Tests/TestResources.swift` (noise and level helpers)

(`…` = `submodules/TelegramUI/Components/Chat`.)

**Interfaces:**
- Produces C (`tgvad.h`, prefix `tgvad_` so it can never collide with names tinyasr may add upstream):
  ```c
  typedef struct tgvad_model tgvad_model;
  typedef struct tgvad_stream tgvad_stream;
  /* silero_vad.onnx; the bytes are read during the call. NULL on failure, the reason in err (NUL-terminated). */
  tgvad_model *tgvad_load(const uint8_t *onnx, size_t onnx_len, char *err, size_t err_len);
  void tgvad_free(tgvad_model *model);
  /* Samples per probability: 512 (32 ms at 16 kHz). */
  size_t tgvad_chunk_samples(void);
  /* One recording's running state; the model must outlive it. Not thread-safe. NULL for a NULL model. */
  tgvad_stream *tgvad_stream_new(const tgvad_model *model);
  void tgvad_stream_free(tgvad_stream *stream);
  /* n samples, 16 kHz mono in -1...1. Writes the speech probability of each 512-sample chunk completed, in order, at
     most probs_cap of them, and returns how many it wrote; samples short of a chunk (or beyond probs_cap's chunks)
     wait for the next push. */
  size_t tgvad_stream_push(tgvad_stream *stream, const float *samples, size_t n, float *probs, size_t probs_cap);
  ```
- Produces Bazel: `:tinyasr_archive` becomes the shim's `rust_static_library` over a new
  `rust_library(name = "tinyasr_crate", crate_name = "tinyasr")`. `:TinyASR` exposes both headers. No other target
  changes.
- Produces Swift:
  ```swift
  public enum SileroVADError: Error, Equatable { case load(String) }
  public final class SileroVADModel {          // immutable; any thread; shared
      public static let chunkSamples: Int      // 512, from tgvad_chunk_samples()
      public init(data: Data) throws           // throws .load(reason)
  }
  public final class SileroVADStream {         // NOT thread-safe; keeps its model alive
      public init(model: SileroVADModel)
      public func push(_ samples: [Float]) -> [Float]  // one probability per completed 512-sample chunk
  }
  ```
- Produces test helpers in `TestResources`: `whiteNoise(count:seed:)`, `pinkNoise(count:seed:)`, `hum(count:)` (50 Hz
  and its harmonics 2–5 at amplitude 1/k), `scaled(_:toDecibels:) -> [Float]` (to that RMS in dBFS), and
  `rmsDecibels(_:) -> Float`. The pink noise is Paul Kellet's refined filter over the white noise:
  ```
  b0 = 0.99886 b0 + w·0.0555179;  b1 = 0.99332 b1 + w·0.0750759;  b2 = 0.96900 b2 + w·0.1538520
  b3 = 0.86650 b3 + w·0.3104856;  b4 = 0.55000 b4 + w·0.5329522;  b5 = −0.7616 b5 − w·0.0168980
  out = b0+b1+b2+b3+b4+b5+b6 + w·0.5362;  b6 = w·0.115926
  ```

- [ ] **Step 1: Write the failing tests** in `Tests/SileroVADTests.swift`.

  Each test pushes the audio in 1600-sample pieces, as the app does.

  ```swift
  func testAProbabilityPerFiveHundredTwelveSamples() throws {
      let stream = SileroVADStream(model: try Self.model())
      XCTAssertEqual(stream.push([Float](repeating: 0, count: 1000)).count, 1)
      XCTAssertEqual(stream.push([Float](repeating: 0, count: 24)).count, 1)   // 1024 = 2 chunks
      XCTAssertEqual(stream.push([]).count, 0)
  }
  func testRussianClipIsSpeech()                // share of chunks >= 0.5 is >= 0.8 (measured 91.9%)
  func testNoiseLouderThanTheOldOnsetIsNotSpeech()
      // white, pink, hum, 5 s each, at -30 and at -20 dBFS: rmsDecibels > -40, and the max probability < 0.5
      // (measured: max 0.09)
  func testQuietSpeechIsSpeech()                // ru.wav scaled to -50 dBFS: share >= 0.8 (measured 91.9%)
  func testSpeechOverNoiseIsSpeech()            // ru.wav + pink noise at -30 dBFS, summed: share >= 0.8 (measured 91.9%)
  func testTruncatedModelIsRejected()           // the first 1000 bytes of silero_vad.onnx: throws SileroVADError.load
  ```

  The measured values come from this exact model on the M5 Max host, measured 2026-11-11 while planning.

- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=SileroVADTests`.
  Expected: the build fails because `SileroVADModel` isn't defined.

- [ ] **Step 3: Write the shim.**
  - **The crate:** `vad/src/lib.rs` is `extern crate tinyasr;` plus the six `#[unsafe(no_mangle)] pub extern "C"`
    functions, over `tinyasr::{Vad, VadState}`.
    - The model is a `Box<Vad>`.
    - The stream is a struct `{ vad: *const Vad, state: VadState, pending: Vec<f32> }`.
    - `push` appends to `pending`, runs `Vad::chunk` on each full 512, and drains what it ran.
    - NULL pointers return 0 or NULL.
  - **The header:** `vad/include/tgvad.h` uses the declarations above, with an `extern "C"` guard.
  - **`BUILD`:** replace the `rust_static_library` with:
    ```python
    rust_library(
        name = "tinyasr_crate",
        crate_name = "tinyasr",
        crate_root = "tinyasr/src/lib.rs",
        srcs = glob(["tinyasr/src/**/*.rs"]),
        crate_features = ["std", "c-api"],
        edition = "2024",
        rustc_flags = _TINYASR_FLAGS,
        version = "0.1.0",
    )

    # Silero VAD on its own (the dictation's speech detection, before any recognizer runs), over tinyasr's public Vad.
    # The archive the app links: the shim's functions and, from the dependency, all of tinyasr_*. One archive, so one
    # copy of tinyasr and of std.
    rust_static_library(
        name = "tinyasr_archive",
        crate_name = "tgvad",
        crate_root = "vad/src/lib.rs",
        srcs = ["vad/src/lib.rs"],
        deps = [":tinyasr_crate"],
        edition = "2024",
        rustc_flags = _TINYASR_FLAGS,
    )
    ```
    `:TinyASR`'s `hdrs` become `["tinyasr/include/tinyasr.h", "vad/include/tgvad.h"]`. Keep the BUILD's existing
    comment block, and add one line about the shim.

- [ ] **Step 4: Check that the archive exports both sets of symbols.**
  - Run: `./build-input/bazel-9.2.0-darwin-arm64 build //third-party/tinyasr:tinyasr_archive`.
  - Then run `nm --no-llvm-bc -gU <the .a under bazel-bin/third-party/tinyasr/> | grep -c ' T _tinyasr_'`, and the same
    with `' T _tgvad_'`. Apple's `nm` needs `--no-llvm-bc` for Rust 1.98's objects.
  - Expected: the stage-1 count of `_tinyasr_` symbols (≥ 15), and 6 `_tgvad_` symbols.
  - If the `_tinyasr_` count is 0, **stop and ask the user.** That is the spec's fallback point.

- [ ] **Step 5: Write `Sources/SileroVAD.swift`** (`import TinyASR`), the interface above.
  - `push` sizes its output to `(pendingCount + samples.count) / 512`, so it tracks the stream's pending count.
  - The stream holds a strong reference to its model.

- [ ] **Step 6: Run the engine tests.**
  - Run: `HOST_TEST`.
  - Expected: all pass, including stage 1's `TinyLibrariesTests` and `DictationReplayTests`. Those prove tinyasr still
    links through the new archive. Count: 55 + 6 new, 1 skipped.

- [ ] **Step 7: Run the app debug build.**
  - Run: `MAKE_BUILD`.
  - Expected: `Make.py build exit 0`. The app links the new archive shape.

- [ ] **Step 8: Update `third-party/tinyasr/CLAUDE.md`:**
  - the shim, and why it is ours and not in the submodule;
  - the `nm` check;
  - the host VAD timing: 32 µs per 32 ms chunk;
  - a bump note: `Vad` / `VadState` must stay public, or the shim breaks.

- [ ] **Step 9: Commit.**
  - Add by path: `third-party/tinyasr/BUILD`, `third-party/tinyasr/CLAUDE.md`, `third-party/tinyasr/vad/`, and the
    three engine files.
  - Commit: `Dictation engine: Silero VAD on its own (a shim over tinyasr's Vad)`.

---

### Task 2: Stretches of speech, as values

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/DictationSpeechActivity.swift`
- Create: `…/ChatInputDictationEngine/Tests/DictationSpeechActivityTests.swift`

**Interfaces:**
- Consumes: nothing from Task 1. Values only: probabilities in, ranges out.
- Produces:
  ```swift
  public struct DictationSpeechActivity {
      public struct Parameters: Equatable {
          public var startThreshold: Float      // 0.5: a chunk at or above starts speech, and ends a silence
          public var continueThreshold: Float   // 0.35: below this is silence
          public var minimumSpeech: Double      // 0.25: a stretch counts when longer
          public var minimumSilence: Double     // 0.1
          public var margin: Double             // 0.03
          public var leadIn: Double             // 0.2, before the first counted stretch instead of the margin
          public static let `default`: Parameters
      }
      public static let chunkSamples = 512
      public init(parameters: Parameters = .default)
      /// Probabilities of the next chunks, in order from the recording's first sample.
      public mutating func feed(_ probabilities: [Float])
      /// No detector: the next `sampleCount` samples are speech (one stretch from the recording's start, no rules).
      public mutating func feedWithoutDetector(sampleCount: Int)
      public private(set) var processedEndIndex: Int     // absolute sample index fed up to
      public var firstSpeechIndex: Int? { get }          // unpadded start of the first counted stretch
      public var ranges: [Range<Int>] { get }            // counted stretches with margins, merged; recording positions
      public var speechSampleCount: Int { get }          // total length of `ranges`
      public var speechSeconds: Double { get }
      /// Samples since speech last stopped (from where the silence began); nil before any counted speech, or while a
      /// stretch is open and not in silence.
      public var silenceSampleCount: Int? { get }
      /// The first `limit` samples of `ranges` (the window a check identifies).
      public func ranges(limit: Int) -> [Range<Int>]
  }
  ```
- The rules, chunk `i` at `p = 512·i` with probability `x`, as silero's `get_speech_timestamps`:
  - **Speech starts or resumes:** if `x ≥ start`, clear `silenceStart`. If no stretch is open, open one at `p`.
  - **Silence:** else if `x < continue` and a stretch is open:
    - if `silenceStart` is nil, set it to `p`;
    - if `p − silenceStart ≥ minimumSilence`, close the stretch at `silenceStart`. It counts if
      `silenceStart − start > minimumSpeech`.
  - **In between:** a chunk at or above `continue` but below `start` changes nothing. In particular it does not end a
    silence that has begun.
  - **An open stretch:** counts once its length is `> minimumSpeech`, where the length runs to `silenceStart` when set,
    else to `processedEndIndex`.
  - **Its range:** `[start − pad, min(silenceStart + margin, processedEndIndex))`, or to `processedEndIndex` while
    there is no silence.
  - **Margins:** `pad` is the lead-in for the first counted stretch and the margin for the others. A closed stretch gets
    `+ margin` at its end. Clamp at 0, and merge ranges that touch or overlap.
  - **Silence since speech:** while an uncounted stretch is open, `silenceSampleCount` counts from the last counted
    stretch's end, unless that stretch has no silence yet (then nil).

- [ ] **Step 1: Write the failing tests** (512-sample chunks; `f(n, x)` feeds `n` chunks at probability `x`).
  ```swift
  func testSpeechCountsOnceLongerThanAQuarterSecond() {
      var a = DictationSpeechActivity(); a.feed(f(10, 0.1) + f(7, 0.9))
      XCTAssertEqual(a.speechSampleCount, 0); XCTAssertNil(a.firstSpeechIndex)        // 3584 samples ≤ 4000
      a.feed(f(1, 0.9))                                                                 // 4096 > 4000
      XCTAssertEqual(a.firstSpeechIndex, 5120); XCTAssertEqual(a.ranges, [1920 ..< 9216])
      XCTAssertEqual(a.speechSampleCount, 7296)
  }
  func testABurstShorterThanAQuarterSecondNeverCounts() {     // f(5, 0.9) + f(10, 0.1)
      // speechSampleCount 0, firstSpeechIndex nil, silenceSampleCount nil
  }
  func testAStretchEndsAfterATenthOfASecondOfSilence() {
      // feed f(20, 0.9) then f(5, 0.1) ONE CHUNK AT A TIME, recording speechSampleCount after each:
      // [.., 10240 (after 20), 10720, 10720, 10720, 10720, 10720]: never decreasing;
      // ranges == [0 ..< 10720]; it closes at the 5th silent chunk (512·24 − 10240 ≥ 1600);
      // silenceSampleCount == 12800 − 10240 == 2560
  }
  func testAMiddleProbabilityKeepsAStretchGoing() {           // f(10, 0.9) + f(20, 0.4) + f(5, 0.9)
      // ranges == [0 ..< 17920], silenceSampleCount nil
  }
  func testOnlyAStartProbabilityEndsASilence() {              // f(10, 0.9) + f(1, 0.1) + f(10, 0.4) + f(1, 0.1)
      // the 0.4 chunks don't end the silence begun at 5120: closed at chunk 21; ranges == [0 ..< 5600]
  }
  func testASecondStretchGetsMarginsAndSilenceCountsFromSpeech() {
      // f(20, 0.9) + f(40, 0.1): silenceSampleCount == 30720 − 10240 == 20480
      // + f(20, 0.9) + f(3, 0.1): ranges == [0 ..< 10720, 30240 ..< 41440],
      //   speechSampleCount == 21920, silenceSampleCount == 42496 − 40960 == 1536
      // ranges(limit: 16000) == [0 ..< 10720, 30240 ..< 35520]
  }
  func testTouchingStretchesMerge() {   // margin 0.1: f(20, 0.9) + f(6, 0.1) + f(20, 0.9) → ranges == [0 ..< 23552]
  }
  func testWithoutADetectorEverythingIsSpeech() {
      // feedWithoutDetector(16000) twice: ranges == [0 ..< 32000], firstSpeechIndex 0, processedEndIndex 32000,
      // silenceSampleCount nil
  }
  ```

- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=DictationSpeechActivityTests`.
  Expected: the build fails because `DictationSpeechActivity` isn't defined.

- [ ] **Step 3: Implement `DictationSpeechActivity`** by the rules above. Keep closed stretches as `(start, end)`, and
  compute `ranges` from them plus the open one.

- [ ] **Step 4: Run them to see them pass.**
  Run: `HOST_TEST --test_filter=DictationSpeechActivityTests`.
  Expected: 8 pass.

- [ ] **Step 5: Commit** both files: `Dictation engine: stretches of speech by silero's rules`.

---

### Task 3: tinylid re-measured on joined speech (decides the window)

**Files:**
- Modify: `…/ChatInputDictationEngine/Tests/CandidateAccuracyMeasurement.swift`
- Modify: `…/ChatInputDictationEngine/CLAUDE.md` ("Measurements")
- Modify: the spec's "tinylid ▸ Input" line, only if the continuous window wins

**Interfaces:**
- Consumes: `SileroVADModel` / `SileroVADStream` (Task 1), `DictationSpeechActivity` (Task 2),
  `TestResources.pinkNoise`.
- Produces: the window decision, ledgered as `Task 3: Ruling: window = joined|continuous — <numbers>`. Task 5 reads it.

- [ ] **Step 1: Fetch FLEURS dev** (300 clips each of en/ru/uk/be).
  - Run: `bash <scratchpad>/fetch-fleurs.sh <scratchpad>/fleurs`.
  - Expected: four lines `<lang>: 300 clips`.

- [ ] **Step 2: Rework the measurement.**
  - **Variants of each clip:**
    - `plain`;
    - `silence`: pauses of zeros inserted after every 1.5 s of the clip, lasting 1, 2, 3, 1, 2, 3… s;
    - `noise`: the same pauses filled with pink noise at −35 dBFS.
  - **Detection:** run the real VAD stream and `DictationSpeechActivity` over each variant.
  - **The two windows** at a target of `T` seconds of speech:
    - **joined:** `ranges(limit:)` concatenated;
    - **continuous:** from `ranges.first.lowerBound` to `ranges(limit:).last.upperBound`, at most 30 s of recording.
  - **What it measures:**
    - pair accuracy at 1, 2 and 3 s, with coverage and errors at share ≥ 0.75, as before;
    - unsupported stops at floor 0.1, for every variant and window: ru as en/ru, ru as ru/uk, uk as ru/uk, en as
      en/ru, be as en/ru.
  - **Output:** print `MEASURE` rows with the variant and window in each row. Keep `TINYLID_MEASURE_DIR`, and keep the
    skip when it's unset.

- [ ] **Step 3: Run it.**
  - Run: `HOST_TEST --test_filter=CandidateAccuracyMeasurement --test_env=TINYLID_MEASURE_DIR=<scratchpad>/fleurs --test_output=all --test_timeout=3600`.
  - Redirect the output to a file in the workspace and read its `MEASURE` lines.
  - Expected: every row is printed, with 300 clips per language.

- [ ] **Step 4: Decide by the spec's rule.**
  - **Joined stays unless, on the `silence` or `noise` variant,** it is more than 2 points worse than continuous in
    2 s pair accuracy for any pair row, or it stops more than 1% of Russian clips as unsupported.
  - **Ledger the ruling with the numbers.** If continuous wins:
    - update the spec's "tinylid ▸ Input" line to the continuous window;
    - Task 5 Step 3 builds the window as one range, from `ranges.first.lowerBound` to `ranges(limit:).last.upperBound`.

- [ ] **Step 5: Record the tables** in the engine's `CLAUDE.md`, under a new "tinylid on joined speech (2026-11-11)"
  heading.
  - Keep stage 1's table as history, and say the onset it used is gone.
  - Delete the FLEURS folder afterwards. It is hundreds of MB.

- [ ] **Step 6: Commit** the measurement file and `CLAUDE.md` (and the spec, if changed):
  `Dictation engine: tinylid measured on joined speech`.

---

### Task 4: The language choice: the pause pick, and a last check before 30 s

**Files:**
- Modify: `…/ChatInputDictationEngine/Sources/DictationLanguageChoice.swift`
- Modify: `…/ChatInputDictationEngine/Tests/DictationLanguageChoiceTests.swift`

**Interfaces:**
- Produces: `update(speechSeconds:scores:collapsed: Bool = false, pause: Bool = false, last: Bool = false)`.
  - **`pause`:** without a language yet, the sure candidate (first-pick share) is picked, else the leader. The
    unsupported-language stop applies as at any check.
  - **`last`:** the check is final like the one at `finalAfter`, and may still switch by the usual rules.
  - **The 60 s ceiling with no new speech:** the coordinator uses the existing `audioEnded(speechSeconds:scores: nil)`,
    which makes the language final and picks the leader if there is none yet.
- Update the type's doc comment: times are seconds of speech, from the first stretch.

- [ ] **Step 1: Write the failing tests** (candidates `["en", "ru"]`, served = tinyasr's six).
  ```swift
  func testAPausePicksTheSureCandidate()        // update(1.2, ru 0.9 / en 0.05, pause: true) == .pick("ru")
  func testAnUnsurePausePicksTheLeader()        // update(1.2, en 0.5 / ru 0.5, pause: true) == .pick("en")
  func testAPauseCheckFromThreeSecondsCanStop() // update(3.2, be 0.9 / en 0.02 / ru 0.02, pause: true) == .unsupported("be")
  func testALastCheckIsFinalBeforeThirtySeconds() {
      // pick en at 2.0; update(12.0, en sure, last: true) == .final; isFinal; nextCheck() == nil
  }
  func testALastCheckCanStillSwitch()           // pick en; update(10, ru sure) == .none; update(11, ru sure, last: true) == .switchTo("ru"); isFinal
  func testALastCheckWithoutAPickTakesTheLeader() // update(1.5, en 0.5 / ru 0.5, last: true) == .pick("en"); isFinal
  ```

- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=DictationLanguageChoiceTests`.
  Expected: the build fails on the extra arguments.

- [ ] **Step 3: Implement.**
  - `isLast = last || speechSeconds >= finalAfter`.
  - In the no-language branch, the fallback condition becomes
    `isLast || pause || speechSeconds >= longestWait`.

- [ ] **Step 4: Run them to see them pass.**
  Run: `HOST_TEST --test_filter=DictationLanguageChoiceTests`.
  Expected: all pass, the old ones included.

- [ ] **Step 5: Commit:** `Dictation engine: the pause pick and the last check, in the language choice`.

---

### Task 5: The detector seam, the model store, and the coordinator on speech time

**Files:**
- Modify: `…/ChatInputDictationEngine/Sources/DictationRecognizing.swift` (the protocol)
- Create: `…/ChatInputDictationEngine/Sources/SileroVoiceActivityDetector.swift`
- Modify: `…/ChatInputDictationEngine/Sources/DictationModelStore.swift`, `…/Sources/DictationCoordinator.swift`
- Delete: `…/ChatInputDictationEngine/Sources/DictationSpeechOnset.swift`, and
  `EngineValuesTests.testOnsetIsTheFirstLoudFrameLessTheLeadIn`
- Modify tests: `DictationCoordinatorTests.swift`, `DictationModelStoreTests.swift`, `DictationReplayTests.swift`

**Interfaces:**
- Consumes:
  - `SileroVADModel` / `SileroVADStream` (Task 1);
  - `DictationSpeechActivity` (Task 2);
  - the Task 3 window ruling;
  - `update(…pause:last:)` (Task 4).
- Produces:
  ```swift
  /// Speech probabilities of one recording, 512 samples at a time: one instance per dictation, fed in order from the
  /// first sample. `completion` gets the probabilities of the chunks the samples completed (maybe none), or nil when
  /// there is no model. Completions come in call order, on any queue.
  public protocol DictationVoiceActivityDetecting: AnyObject {
      func process(_ samples: [Float], completion: @escaping ([Float]?) -> Void)
  }
  public final class SileroVoiceActivityDetector: DictationVoiceActivityDetecting {
      public init(store: DictationModelStore)   // its own serial queue "org.telegram.dictation.voiceActivity"
  }
  // DictationModelStore:
  public var isVoiceActivityAvailable: Bool { get }          // the file exists; any queue
  public var isLanguageChoiceAvailable: Bool { get }         // tinylid AND the VAD: what offering dictation needs
  public func voiceActivityModel() -> SileroVADModel?        // loads once; blocks the caller; never on the store's queue
  // releaseLoadedModels() also lets go of the VAD model (streams keep their own reference)
  // DictationCoordinator:
  public init(configuration:identifier:voiceActivity: DictationVoiceActivityDetecting, makeRecognizer:queue:)
  Configuration: remove onsetLevelDecibels, onsetLeadIn; add
      speech: DictationSpeechActivity.Parameters = .default, finalCeiling: Double = 60.0,
      pausePickSpeech: Double = 1.0, pausePickSilence: Double = 1.0
  public private(set) var isDetectingSpeech: Bool   // detector answers outstanding (tests pace on it)
  ```
- **How the coordinator works now:**
  - **`append`:** stores the samples, feeds the recognizer (unchanged), and sends the samples to the detector,
    counting them as outstanding. Results hop to the coordinator's queue.
  - **On a result:**
    - ignore it when `isDone`;
    - feed `activity` (or `feedWithoutDetector`, with the log line
      `speech: no voice activity model, all audio counts`, once);
    - log `speech from X s` at the first counted stretch;
    - log, once, `speech detection caught up with the replayed X s in Y ms`;
    - then `continueFinishing()` when finishing, else `scheduleCheck()`.
  - **`scheduleCheck`:** needs the same guards as today, plus a first counted stretch. In this order:
    1. **The ceiling:** `processedEndIndex − firstSpeechIndex ≥ finalCeiling · 16000`. If the speech has grown by at
       least `speech.minimumSpeech` since the previous check (or there was none), run the check with `last`.
       Otherwise call `handle(choice.audioEnded(speechSeconds:, scores: nil))` and log
       `language final at the ceiling`.
    2. **A due check:** as today, on `activity.speechSeconds`.
    3. **A pause:** all of:
       - no language yet;
       - speech ≥ `pausePickSpeech`;
       - `silenceSampleCount ≥ pausePickSilence · 16000`;
       - `processedEndIndex > replayedEndIndex`;
       - nothing outstanding at the detector.

       Then run the check with `pause`.
  - **`runCheck`:**
    - **The window:** `activity.ranges(limit: finalAfter · 16000)`, each cut from the store and concatenated (or the
      continuous range, by the Task 3 ruling).
    - **Seconds:** `min(speechSeconds, finalAfter)`.
    - **For the collapse test:** `windowEndIndex = ranges.last.upperBound`; the growth is in speech seconds.
    - **The log line:** `check X s of speech over Y s: …`, where Y = `windowEndIndex − ranges.first.lowerBound`.
  - **`continueFinishing`:** returns while anything is outstanding at the detector. The `audio ended …` line is logged
    once that drains.
  - **The rest stays:** `cancel`, the recognizer paths and the no-answer timer don't change.

- [ ] **Step 1: Write the failing tests.**

  **The fake detector.** `DictationCoordinatorTests` gets `FakeDetector(speech: [ClosedRange<Double>]? = nil,
  available: Bool = true)`:
  - it chunks by 512 itself;
  - a chunk is at 0.9 when its start time falls in a `speech` range, else at 0.05;
  - with `speech == nil` it is level-based: RMS ≥ −40 dBFS gives 0.9;
  - it answers on its own serial queue, in order;
  - `hold()` and `release()` queue its answers;
  - with `available: false` it answers nil.

  **The existing tests:**
  - `makeCoordinator` passes a `FakeDetector()` (or one given), and `feed` / `settle` also wait for
    `!isDetectingSpeech`.
  - **Window comparisons** go through a new helper, `assertWindows(_ actual: [Double], _ expected: [Double])`: equal
    counts, each within ±0.11 s.
  - **Sample counts handed over at a switch** (e.g. `testSwitchCancelsAndRefeedsFromStart`'s `appends.first == 64000`)
    move by whole appends. Update the number and ledger the ruling. All else must pass as it is.

  **The new tests.** "≈" means `assertWindows`. The values were worked out from 512-sample chunks behind 1600-sample
  appends.
  ```swift
  func testNoiseBeforeSpeechDoesNotStartTheClock()  // loud 8 s paced, speech 5.0...8.0, sure ru:
      // after the first 6.7 s fed: windows == []; after all: windows.first ≈ 2.0, made == ["ru"],
      // made[0].totalAppended == 128000 (the whole recording), a log line starts "speech from"
  func testPausesDoNotCountTowardThePick()          // loud 6 s paced, speech 0...0.8 and 3.8...6.0:
      // after 4.8 s fed: windows == [] (0.86 s of speech, so no pause pick either); after all: windows.first ≈ 2.0
  func testAShortPhraseThenAPausePicks()            // speech 0...1.2 (loud 1.25 s, then silence() to 3.0 s), sure ru:
      // after 2.1 s fed: windows == []; after 3.0 s: windows ≈ [1.2], chosen == ["ru"], made == ["ru"]
  func testAnUnsurePauseCheckPicksTheLeader()       // same, en 0.5 / ru 0.5: chosen == ["en"]
  func testAPauseBeforeASecondOfSpeechDoesNothing() // speech 0...0.8, 4 s fed: windows == [], made == []
  func testAPauseInsideReplayedAudioDoesNotPick()   // live: false, unpaced, loud 6 s, speech 0...1.2 and 3.0...6.0:
      // after settle: windows non-empty and none below 1.9 (no 1.2 window)
  func testStopWaitsForTheDetector()                // hold(); loud 3.5 s unpaced; finish(); windows == [], finished == [];
      // release(): windows ≈ [3.5], finished.count == 1, made == ["ru"]
  func testDetectorAnswersAfterCancelAreIgnored()   // hold(); loud 3 s; cancel(); release(); settle:
      // windows == [], made == [], no "speech from" log line
  func testWithoutADetectorEverythingCountsAsSpeech() // available: false, silence() 2.1 s paced:
      // windows ≈ [2.0]; exactly one log line contains "no voice activity model"
  func testTheCeilingMakesTheLanguageFinal()        // finalCeiling 10, sure en, loud 12 s paced, speech 0...3.0 and 9.5...12.0:
      // windows ≈ [2.0, 3.6] (the next due check, 3.08 s, is never reached; the ceiling's has 1.5 s of new speech);
      // a log line contains "language final"; keptSampleCount == 0 after settle
  func testTheCeilingWithoutNewSpeechChecksNoMore() // finalCeiling 10, sure en, speech 0...3.2, loud 11 s paced:
      // windows ≈ [2.0, 3.2] (the stretch then closes with only its margin more); "language final at the ceiling"
  func testTheWindowSkipsDroppedAudio()             // waitingCapacitySeconds 3, makerDelay 30, loud 5 s paced (level fake), sure ru:
      // windows.count >= 2, windows[0] ≈ 2.0, every window <= 3.11 (only 3 s are kept); a log line contains "dropped"
  ```

  **The model store** (`DictationModelStoreTests`):
  - `testTheVoiceActivityModelLoadsOnce`: the same instance twice, and `isLanguageChoiceAvailable`.
  - `testStoreWithoutFiles` gains: `voiceActivityModel() == nil`, `!isLanguageChoiceAvailable`.
  - `testLanguageChoiceNeedsTheVoiceActivityModel`: only tinylid's location set, so `isLanguageChoiceAvailable` is
    false.

- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST`.
  Expected: the build fails because `DictationVoiceActivityDetecting` and `voiceActivity:` don't exist.

- [ ] **Step 3: Implement it as described above.**
  - Delete `DictationSpeechOnset.swift` and its test.
  - `SileroVoiceActivityDetector`, on its queue: at its first call, take `store.voiceActivityModel()` and make a
    stream (or remember there is none). Then `stream.push` per call, and call `completion` on that queue.
  - **The replay tests:**
    - `DictationReplayTests.dictate` passes `SileroVoiceActivityDetector(store: store)`;
    - its pacing loop waits for `!isIdentifying && !isDetectingSpeech`;
    - `testCancelStopsWorkingThroughABacklog` is unchanged.

- [ ] **Step 4: Run the engine tests.**
  - Run: `HOST_TEST`.
  - Expected: all pass. That means the 13 new coordinator and store tests, every stage-1 coordinator test, and the
    replay tests with the real VAD: ru, en, en→ru switching, and the long handover.
  - If `testEnglishThenRussianSwitches` changes behavior, systematic-debugging first. Its 0.3 s gap is under the pause
    rule's 1 s.

- [ ] **Step 5: Commit** by path: `Dictation engine: the language clock counts only speech (Silero VAD)`.

---

### Task 6: The app side: the session's detector, the offer gate, the preload

**Files:**
- Modify: `…/ChatInputDictation/Sources/ChatInputDictationSession.swift` (`begin()`)
- Modify: `…/ChatInputDictation/Sources/ChatInputDictationModels.swift`
- Modify: `…/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift:2059`
- Modify: `…/ChatInputDictation/Tests/ChatInputDictationModelsTests.swift`

**Interfaces:**
- Consumes: `SileroVoiceActivityDetector`, `isLanguageChoiceAvailable`, `voiceActivityModel()` (Task 5).
- Produces:
  - `ChatInputDictationModels.isAvailable: Bool` (= `store.isLanguageChoiceAvailable`). It replaces
    `isLanguageIdentificationAvailable`, and the panel's `canDictate` uses it.
  - `prepare(leadingLanguage:)` also loads the VAD model ahead, on a global queue, because `voiceActivityModel()`
    blocks.

- [ ] **Step 1: Write the failing test.** `testIsAvailableNeedsTheModelsBundle`: in the test process,
  `ChatInputDictationModels.isAvailable == ChatInputDictationModels.store.isLanguageChoiceAvailable`. This pins the
  gate's definition, since the test host has no models bundle.

- [ ] **Step 2: Run it to see it fail.**
  Run: `make.sh test <log> --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`.
  Expected: the build fails because `isAvailable` isn't defined.

- [ ] **Step 3: Implement.**
  - The session's `begin()` passes `voiceActivity: SileroVoiceActivityDetector(store: ChatInputDictationModels.store)`.
  - Update `isAvailable`, the preload and the panel line.
  - Update the doc comments that say "tinylid" alone.

- [ ] **Step 4: Run the app tests and the build.**
  - Run: the Step 2 command, then `MAKE_BUILD`.
  - Expected: 29 ChatInputDictationTests executed, 0 failures; `Make.py build exit 0`.

- [ ] **Step 5: Commit** by path: `Dictation: the session detects speech with Silero VAD; offered only with tinylid and the VAD`.

---

### Task 7: The user's ask end to end, the simulator check, the guides

**Files:**
- Modify: `…/ChatInputDictationEngine/Tests/Clips/make-clips.sh` and add the `en-phrase.wav` it writes
- Modify: `…/ChatInputDictationEngine/Tests/DictationReplayTests.swift`
- Modify: `…/ChatInputDictationEngine/CLAUDE.md`, the spec's status line, the root `CLAUDE.md`'s engine line, and the
  memory file `project_tinyasr_dictation.md`

**Interfaces:**
- Consumes: everything above, with the real models.

- [ ] **Step 1: Make the phrase clip.**
  - Add `make Samantha en-phrase.wav "Okay, I'm on my way now."` to `make-clips.sh`, then run only that line.
  - Expected: the real VAD and `DictationSpeechActivity` count between 1.1 and 1.9 s of speech in it. That is enough
    for the pause pick, but not enough for the 2 s check. If not, change the wording, and ledger it.

- [ ] **Step 2: Write the failing replay tests.**

  `dictate` gains `noise:` helpers that build audio from `TestResources.pinkNoise` at −30 dBFS.

  ```swift
  func testNoiseThenRussianStartsAtTheSpeech()    // 4 s pink noise + ru.wav, candidates ["en", "ru"]:
      // chosen == ["ru"]; the "speech from" log line's time >= 3.8; the first "check" line has 2.0 s of speech
  func testNoiseAloneDoesNotPick()                // 6 s pink noise, candidates ["en", "ru"]:
      // no "check" line before "audio ended"; chosen == ["en"] (the leader, at Stop)
  func testAShortPhraseThenSilencePicksAtThePause() // en-phrase.wav + 2.5 s silence, candidates ["en", "ru"]:
      // a "picked" line comes before "audio ended", with under 2.0 s of speech; chosen == ["en"]
  func testPausesDoNotCountWithTheRealVAD()       // ru-long.wav, with 3 s of silence spliced in after its first 0.6 s:
      // the first "check" line has 2.0 s of speech over at least 4.5 s of recording; chosen == ["ru"]
  ```

- [ ] **Step 3: Run them.**
  - Run: `HOST_TEST --test_filter=DictationReplayTests`.
  - Expected: all pass. They test the finished behavior, so there is no separate red step: Tasks 2–5 already watched
    each rule fail and pass. A failure here is a real finding, and gets systematic-debugging, not tuning.

- [ ] **Step 4: The simulator check on K3.**
  - **Install:** `MAKE_BUILD` if anything changed since Task 6, then install with the scratchpad's `install-k3.sh`
    (it checks the md5).
  - **Input V3 off:** Debug Settings ▸ "Input V3" off, confirmed by screenshot.
  - **Run (a):** replay `noise4s+ru.wav` (4 s pink noise at −30 dBFS, then `ru.wav`) with candidates `en-US,ru-RU`,
    via the scratchpad's `launch-k3.sh`.
  - **Run (b):** replay `en-phrase+silence.wav` (2.5 s of silence after it) with candidates `en-US,ru-RU`.
  - **How a run goes:** start the dictation in Saved Messages (`axe drag` from the mic (359,814) to (254,709) over
    3 s), wait, and Stop. Capture the `[Dictation]` lines with
    `xcrun simctl spawn <K3> log stream --predicate 'eventMessage CONTAINS "[Dictation]"'`.
  - **Expected logs:**
    - (a) `speech from` at 3.8 s or later, `picked ru` at about 2.0 s of speech, Russian text in the field;
    - (b) `picked en` before `audio ended`, with the words shown before Stop.
  - **Input V3 back on,** confirmed by screenshot.

- [ ] **Step 5: Guides.**
  - **The engine's `CLAUDE.md`:**
    - the flow (steps 2, 3, 6, 7, 9) on speech time;
    - the tunables, the measurement (Task 3) and the in-app run;
    - "Open items": I3 resolved, with its narrowed rest (a whisper Silero doesn't hear; voices that aren't the
      person's).
  - **The spec:** status "amendment approved; built".
  - **The root `CLAUDE.md`:** the engine line mentions Silero VAD.
  - **The memory file:** stage 1 plus the VAD amendment, with the pending device test.

- [ ] **Step 6: Run everything.**
  - Run: `HOST_TEST`, the ChatInputDictationTests run, and `MAKE_BUILD`.
  - Expected: all green, with counts that match the tasks' additions.

- [ ] **Step 7: Commit** by path: `Dictation: speech detection end to end, guides`.
