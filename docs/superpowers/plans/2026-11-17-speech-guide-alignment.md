# Speech guide alignment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring the branch's dictation, voice-message transcription, model list and settings in line with the
on-device speech guide.

**Architecture:**
- **The engine** (`ChatInputDictationEngine`, Foundation only) gets pure types for the guide's rules:
  - `SpeechTrim`, the energy trim;
  - `SpeechVerdict`, the bars and the 0.80 switch;
  - `SpeechRoute` and `SpeechRouting`: the starting route, `routeFor`, `routeAmong` and the sibling rule.

  `DictationCoordinator` and `MessageTranscriber` are rebuilt on them, and tinyasr moves to `d5765bd` for
  `tinyasr_version()` and `beam`.
- **TelegramCore** takes the library version from the app and asks for the list on the guide's schedule.
- **The app:**
  - binds a production account's list;
  - gates updates on Wi-Fi with auto-download on;
  - adds Settings ▸ Language ▸ Speech Recognition;
  - wires dictation and messages to the new rules.

**Tech Stack:** Swift 6.4, Bazel via `Make.py`, tinyasr and tinylid (Rust, C API), SwiftSignalKit, ItemListUI.

**Spec:** `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md`, with the authority beside it:
`docs/superpowers/specs/2026-11-17-speech-on-device-guide.md`.

## Global Constraints

**The spec's values, verbatim:**
- **Energy trim:** 30 ms frames (480 samples at 16 kHz); energy `10·log10(mean(x²) + 1e-12)` dB; the threshold is the
  10th-percentile frame energy + 12 dB, at least −55 dB; 200 ms margin (7 frames) each side; kept frames joined.
- **Bars:** under 1 s never; 1–2 s 0.85; 2–5 s 0.75; 5–10 s 0.60; ≥ 10 s 0.50. `other` and `nospeech` are never sure.
  Once a language was sure, another needs 0.80.
- **Dictation:**
  - verdicts at 1, 2, 5 and 10 s of speech, and after each pause (1 s with no kept frame) that follows new speech;
  - replays push at most 320 ms at a time;
  - at stop, an unconfirmed language takes a final verdict: 0.60 or more → `routeFor`, otherwise `routeAmong`.
- **Messages:**
  - the first 90 s are trimmed and tinylid reads the first 30 s of what's left;
  - a verdict needs at least 500 ms of speech, and is sure at 0.60;
  - the first time, the transcription waits up to 30 s for tinylid;
  - `routeAmong` takes languages at 0.10 or more;
  - the 5-minute cap stays.
- **Beam:** 4 with `dotprod`, 2 without.
- **List:**
  - asked daily; hourly while empty; at once after an app update or a version change; on settings open; after a failed
    model download;
  - at most once a minute;
  - a failed request retries in an hour.
- **Updates** download only on Wi-Fi with Wi-Fi auto-download enabled. Missing files download on use, on any network.

**Repo rules (root `CLAUDE.md`, the engine and tinyasr guides):**
- TelegramCore never imports UIKit or Display.
- Only TelegramCore imports TelegramApi.
- No `UILabel` (use `MultilineTextComponent`).
- Swift 6.4: no `[weak x]` in a local non-escaping closure that also captures a `var`.
- Warnings are errors.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Never push.
- The dictation logs stay `#if DEBUG` (`dictationLog`, `transcriptionLog`); TelegramCore logs with `Logger.shared.log`.
- In this worktree: one plain git command per Bash call, and scripts run by path.

**Commands** (from the worktree root; `MAKE` is `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py
--overrideXcodeVersion --cacheDir ~/telegram-bazel-cache`, and `SIGN` is `--configurationPath
build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git
--gitCodesigningType development --gitCodesigningUseCurrent`):
- **ENGINE:** `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`.
  Add `--test_filter=<Class>` for one class; comma lists are not supported.
- **APP:** `MAKE test SIGN --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`.
- **CORE:** `MAKE test SIGN --target //submodules/TelegramCore:TelegramCoreTests`.
- **SYNC:** `MAKE test SIGN --suite sync`. Required after any change under `TelegramCore/Sources/State/`.
- **BUILD:** `MAKE build SIGN --buildNumber=1 --configuration=debug_sim_arm64`.
- **Reading results:** read each run's own `PASSED`/`FAILED` and `exit` lines. A stale `test.log` looks green.

## Review Focus

Each line names an input and what a reasonable person would expect. The test pinning it is in the owning task.
1. **ru/uk flip-flop:** tinylid is sure of `uk` at 2 s (0.78) on Russian speech, then `ru` at 0.70 and 0.79. Expect no
   switch back below 0.80, then a switch at 0.82, and Russian text at the end. Task 4,
   `testSwitchingBackNeedsEightyPercent`.
2. **A switch while the first pack is still downloading:** the first download is cancelled only when the new route
   doesn't need it, the line never flickers, and the new route gets the whole capture. Task 4,
   `testSwitchDuringDownloadReplaysTheWholeCapture`.
3. **An updated pack arriving while a dictation runs on the old file:** the dictation keeps its handle; the next load
   uses the new file; the old file is deleted once the new one is in. Task 6, `testUpdatedPackLoadsTheNewFile`.
4. **A test-DC primary account beside a production one:** the production account's list and fetcher are used. Task 8,
   `testProductionAccountIsChosen`.
5. **Speech only in the last seconds after a long silence:** the 10th percentile is the silence, so the speech is kept
   and the clock counts only it. Task 2, `testQuietRoomThenSpeechKeepsTheSpeech`.

---

### Task 1: tinyasr d5765bd and the wrapper's version, beam and several languages

**Files:**
- Modify: the gitlink `third-party/tinyasr/tinyasr` (→ `d5765bd`).
- Modify: `third-party/tinyasr/BUILD`, if new source files need listing (`git diff --stat 3a60772 d5765bd` shows only
  modified files).
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Sources/TinyASR.swift`.
- Modify: `.../ChatInputDictationEngine/Sources/DictationDeviceCapability.swift`.
- Modify: the callers of `TinyASRStream` / `TinyASRFile`: `TinyASRRecognizer.swift`, `MessageTranscriber.swift`, the
  tests.
- Modify: `third-party/tinyasr/CLAUDE.md` (the pin, 14 functions).
- Test: `.../ChatInputDictationEngine/Tests/TinyLibrariesTests.swift`.

**Interfaces:**
- Produces:
  - `TinyASRLibrary.version: UInt32` (`tinyasr_version()`);
  - `DictationDeviceCapability.beamWidth: UInt32` (4 with `dotprod`, else 2);
  - `TinyASRStream.init?(models: TinyASRModels, languages: [String], startLanguage: String, beam: UInt32)`, with
    `var currentLanguage: String` (`tinyasr_session_lang`);
  - `TinyASRFile.init?(models: TinyASRModels, samples: [Float], languages: [String], beam: UInt32)`, with
    `var language: String`.

  Both inits return nil when tinyasr's language isn't in `languages`. That keeps today's refusal of a pack falling
  back to its own languages.

- [ ] **Step 1: Move the submodule.** `git -C third-party/tinyasr/tinyasr checkout d5765bd`, then stage the gitlink.
  The upstream models under `tinyasr/models/` change with it: en-ru-uk is 33,400,924 bytes, and en-fa is new.
- [ ] **Step 2: Write the failing tests** in `TinyLibrariesTests`:
  - `testVersionIsOne`: `XCTAssertEqual(TinyASRLibrary.version, 1)`.
  - `testStreamWithTwoLanguagesStartsInTheFirst`: en-ru-uk with `["ru", "en"]` and start `"ru"`; `currentLanguage ==
    "ru"`; `ru.wav` pushed and finished, the text equal to today's expected Russian text.
  - `testStreamRefusesALanguageItsPackLacks`: en-es-it-pt with `["ru"]` gives nil.
  - `testFileWithBeamOneMatchesBeamFour`: `ru.wav` through `TinyASRFile` at beam 1 and at 4; both non-empty, and beam 4
    equal to today's text.
- [ ] **Step 3: Run them.** Command: ENGINE `--test_filter=TinyLibrariesTests`.
  Expected: a compile FAIL (no `version`, `beam` or `languages:`).
- [ ] **Step 4: Implement the wrapper.**
  - Pass `languages.joined(separator: ",")`, `startLanguage` and `beam` to `tinyasr_session_new` and `tinyasr_file_new`.
  - `beamWidth` reads `supportsTinyASR`.
  - Update every caller to one-language arrays and `DictationDeviceCapability.beamWidth`, so behaviour is unchanged
    until Tasks 3–5.
- [ ] **Step 5: Run the whole engine suite.** Command: ENGINE. Expected: PASS.
  - **A replay test may fail on the new en-ru-uk model.** Compare its new text with the clip's words. Update the
    expectation only where the new text is right as well, as a ledgered ruling quoting both texts.
  - **A model that fails to load is a blocker:** stop and report.
- [ ] **Step 6: Check the archive.**
  `./build-input/bazel-9.2.0-darwin-arm64 build //third-party/tinyasr:tinyasr_archive`, then
  `nm --no-llvm-bc -gU bazel-bin/third-party/tinyasr/libtgvad.a | grep -c ' T _tinyasr_'`. Expected: `14`.
- [ ] **Step 7: Update the guide.** In `third-party/tinyasr/CLAUDE.md`: the pin `d5765bd…` with the date, "all 14
  functions", the new en-ru-uk (TDT, LSTM) and the beam.
- [ ] **Step 8: Commit** the gitlink, BUILD (if changed), the Swift files, the tests and the guide: "tinyasr d5765bd:
  the library version, beam, several languages per session".

### Task 2: Speech trim, verdicts and routes (pure engine types)

**Files:**
- Create: `.../ChatInputDictationEngine/Sources/SpeechTrim.swift`.
- Create: `.../ChatInputDictationEngine/Sources/SpeechVerdict.swift`.
- Create: `.../ChatInputDictationEngine/Sources/SpeechRouting.swift`.
- Test: `.../Tests/SpeechTrimTests.swift`, `.../Tests/SpeechVerdictTests.swift`, `.../Tests/SpeechRoutingTests.swift`.

**Interfaces:**
- Produces:
  - **`struct SpeechTrim`**, incremental over one recording:
    - `init()`;
    - `mutating func append(_ samples: [Float])`;
    - `func keptRanges(limitSamples: Int? = nil) -> [Range<Int>]` (sample indices, joined order, cut at `limitSamples`
      of kept audio);
    - `var speechSeconds: Double`;
    - `var silenceAfterSpeechSeconds: Double?` (time since the last kept frame ended; nil before any speech);
    - `static func keptRanges(of samples: [Float], limitSamples: Int? = nil) -> [Range<Int>]`.

    The threshold is recomputed over all frames so far at every query. A partial trailing frame waits for its rest.
  - **`struct SpeechVerdict: Equatable`**, with `language: String`, `probability: Double` and `isSure: Bool`:
    - `static func bar(speechSeconds: Double) -> Double?` (nil under 1 s);
    - `static let switchBar = 0.80`;
    - `static let catchAll: Set<String> = ["other", "nospeech"]`;
    - `static func judge(_ scores: [String: Double], speechSeconds: Double, confirmed: String?) -> SpeechVerdict?`.
      It returns nil without scores. The top class is never sure when it's a catch-all. When it differs from
      `confirmed`, it needs `max(bar, switchBar)`.
    - `static func mappingOther(_ scores: [String: Double], candidates: [String], modelLabels: Set<String>?) -> [String: Double]`.
      This is today's `DictationLanguageChoice.effectiveScores`, moved as is: `other` goes to the first candidate
      outside `modelLabels`.
  - **`enum SpeechRoute: Equatable`**:
    - cases `pack(TinyASRPack, languages: [String])` and `system(String)`;
    - `var firstLanguage: String`;
    - `func differs(from current: SpeechRoute) -> Bool`, per the spec's "another route": a different case, a different
      pack, or `firstLanguage` not in the current languages.
  - **`struct SpeechRouting`**:
    - `init(packs: [TinyASRPack], downloaded: Set<TinyASRPack>, candidates: [String], systemLanguages: Set<String>, siblingRule: Bool)`;
    - `func startingRoute() -> SpeechRoute?`;
    - `func route(for language: String, current: SpeechRoute?, isSure: Bool) -> SpeechRoute?` (nil: stay);
    - `func routeAmong(_ scores: [String: Double], current: SpeechRoute?) -> SpeechRoute?` (nil: nothing at 0.10 or
      more that a pack has).

    With `siblingRule` false (messages), `startingRoute` keeps only the first candidate's language.

- [ ] **Step 1: Write the failing tests.**
  - **`SpeechTrimTests`:**
    - `testFrameEnergyAndThreshold`: 20 frames of silence (0.0) and 10 of a 0.1-amplitude sine. The threshold is
      −55 dB, since the 10th percentile is −120 dB + 12; the sine frames are kept, plus 7 frames before them (none
      after, at the end).
    - `testQuietRoomThenSpeechKeepsTheSpeech` (Review Focus 5): 8 s of −50 dBFS noise, then 1.5 s of the sine. Kept:
      the sine plus its margins; `speechSeconds` ≈ 1.5 + 0.21 (±0.03).
    - `testIncrementalMatchesWhole`: the same audio appended in 7 uneven pieces gives the same ranges as the static
      function.
    - `testSilenceAfterSpeech`: 1 s of sine, then 1.2 s of silence: `silenceAfterSpeechSeconds` ≈ 1.2 − 0.21; nil on
      silence alone.
  - **`SpeechVerdictTests`:**
    - `testBars`: 0.99 s nil; 1.0 → 0.85; 1.99 → 0.85; 2.0 → 0.75; 5.0 → 0.60; 10.0 → 0.50.
    - `testOtherIsNeverSure`: `["other": 0.95]` at 12 s is not sure.
    - `testSwitchBar`: confirmed `ru`; `uk` 0.79 at 12 s is not sure; 0.80 is; `ru` 0.55 at 12 s is sure.
    - `testMappingOther`: candidates `["en", "ar"]`, labels without `ar`: `other` 0.7 → `ar` 0.7.
  - **`SpeechRoutingTests`** (packs: `enru` = en-ru-uk listing en,ru,uk; `esitpt` listing es,it,pt; `uz` listing uz):
    - `testStartingRouteSiblingRule`: candidates `["en", "ru"]` → `.pack(enru, ["en", "ru"])`, no `uk`.
    - `testStartingRoutePrefersMostCandidatesThenDownloaded`: two packs listing `en`; the one with more candidates wins;
      on a tie, the downloaded one.
    - `testStartingRouteSystemWhenNoPack`: candidates `["de"]`, `systemLanguages` `["de"]` → `.system("de")`; with
      `systemLanguages` empty → nil.
    - `testRouteForOrder`: current `enru`, `uk` sure → `.pack(enru, ["uk"])`. `es`, not a candidate and not sure → nil.
      `es` sure → `.pack(esitpt, ["es"])`. `de` sure, `de` in `systemLanguages` → `.system("de")`; not in it → nil.
    - `testRouteAmong`: `{ru: 0.5, uk: 0.3, de: 0.15, other: 0.05}`, current `.pack(enru, ["en"])` →
      `.pack(enru, ["ru", "uk", "en"])`. `{de: 0.9, other: 0.1}` → nil.
    - `testDiffers`: `.pack(enru, ["ru", "en"])` against `.pack(enru, ["en"])` is the same route; against
      `.pack(enru, ["uk"])` it differs; `.system` against `.pack` differs.
- [ ] **Step 2: Run them.** Command: ENGINE, each class filtered. Expected: compile FAIL (the types don't exist).
- [ ] **Step 3: Implement the three files.**
  - **The 10th percentile** is the frame at index `Int(Double(count - 1) * 0.10)` of the sorted energies.
  - **The margin** is 7 frames each side, and overlapping kept spans merge.
  - **`routeAmong`'s pack** is the one with the largest summed probability of the chosen languages it lists. Ties go
    to the current pack, then the server's order.
- [ ] **Step 4: Run them.** Command: ENGINE. Expected: PASS, the whole suite.
- [ ] **Step 5: Commit**: "Speech: the guide's energy trim, verdict bars and routes".

### Task 3: Recognizers on routes: several languages, 320 ms pieces, and a file pass

**Files:**
- Modify: `.../Sources/TinyASRRecognizer.swift`, `.../Sources/DictationRecognizing.swift`.
- Create: `.../Sources/DictationFilePass.swift`.
- Test: `.../Tests/TinyASRRecognizerTests.swift` (new), and the existing tests that call `TinyASRRecognizer.make`.

**Interfaces:**
- Consumes: Task 1's `TinyASRStream` and `TinyASRFile` with `languages` and `beam`; Task 2's `SpeechRoute`.
- Produces:
  - `TinyASRRecognizer.make(languages: [String], pack: TinyASRPack, store: DictationModelStore, beam: UInt32, callbacks: DictationRecognizerCallbacks, completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void)`.
    It starts in `languages[0]`; its `language` reads the session's current language.
  - `DictationRecognizerCallbacks` gets `languageChanged: ((String) -> Void)?`, an init parameter defaulting to nil,
    called on tinyasr's `language` event.
  - `TinyASRRecognizer` pushes at most 5,120 samples (320 ms) at a time and reports an update after each piece, so a
    replay's text grows.
  - `typealias DictationFileTranscriber = (_ route: SpeechRoute, _ samples: [Float], _ completion: @escaping (DictationTranscript?) -> Void) -> () -> Void`
    (returns its cancel).
  - `enum DictationFilePass`:
    `static func run(pack: TinyASRPack, languages: [String], samples: [Float], store: DictationModelStore, beam: UInt32, isCancelled: () -> Bool) -> DictationTranscript?`.
    It runs `TinyASRFile` to the end and gives the joined words as `finalized`.
- **Ruling, recorded in the code comment:** the old "one update after the whole append" is replaced. The guide wants a
  replay's text to grow (§7.1), so the first update after a switch now covers only the first 320 ms.

- [ ] **Step 1: Write the failing tests.**
  - `testReplayUpdatesGrow`: `ru.wav` appended in one call; the update count ≥ 5, and each update's text is at least
    as long as the previous one.
  - `testTwoLanguagesReportLanguage`: `["en", "ru"]` on `ru.wav`; `languageChanged` reports `ru` or never fires, and
    the final text is Russian.
  - `testFilePassMatchesTheFileText`: `DictationFilePass.run` on `ru.wav` with `["ru"]` equals `TinyASRFile`'s joined
    text.
- [ ] **Step 2: Run them.** Command: ENGINE `--test_filter=TinyASRRecognizerTests`. Expected: compile FAIL.
- [ ] **Step 3: Implement**, and update the existing callers to `make(languages: [label], …, beam:)`.
- [ ] **Step 4: Run them.** Command: ENGINE. Expected: PASS. A coordinator test that relied on "one update after the
  whole append" is rewritten in Task 4; until then, mark it with `XCTSkip("Task 4")` and a ledger line.
- [ ] **Step 5: Commit**: "Dictation recognizers: routes with several languages, 320 ms pieces, a file pass".

### Task 4: DictationCoordinator on the guide's flow

**Files:**
- Rewrite: `.../Sources/DictationCoordinator.swift`.
- Delete: `.../Sources/DictationLanguageChoice.swift`, `.../Sources/DictationSpeechActivity.swift`,
  `.../Sources/SileroVoiceActivityDetector.swift`, `.../Sources/SileroVAD.swift`, and the `tgvad` shim
  (`third-party/tinyasr/vad/`, its BUILD targets; the archive becomes tinyasr's own `rust_static_library`).
- Delete with them: `DictationLanguageChoiceTests`, `DictationSpeechActivityTests`, `SileroVADTests`, and
  `CandidateAccuracyMeasurement` (it measured the deleted rules).
- Modify: `.../Sources/DictationRecognizing.swift` (the maker takes a route; `DictationFailure.unsupportedLanguage`
  goes) and `.../Sources/DictationAudioStore.swift` (no cap while dictating).
- Test: rewrite `.../Tests/DictationCoordinatorTests.swift` and `.../Tests/DictationReplayTests.swift`.

**Interfaces:**
- Consumes: Task 2's `SpeechTrim`, `SpeechVerdict` and `SpeechRouting`; Task 3's recognizers and
  `DictationFileTranscriber`.
- Produces:
  - `typealias DictationRecognizerMaker = (_ route: SpeechRoute, _ callbacks: DictationRecognizerCallbacks, _ completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) -> () -> Void`.
  - `DictationCoordinator.Configuration(candidates: [String], routing: SpeechRouting, modelLabels: Set<String>?)`,
    with:
    - `verdictPoints = [1.0, 2.0, 5.0, 10.0]`;
    - `pauseSeconds = 1.0`;
    - `noAnswerTimeout = 2.5`.
  - `DictationCoordinator.init(configuration:identifier: DictationLanguageIdentifying?, makeRecognizer:transcribeFile: DictationFileTranscriber, queue:)`.
    A nil identifier means Auto-Detect is off: no verdicts at all, and none at stop.
  - Callbacks: `transcriptUpdated`, `routeChanged: ((SpeechRoute) -> Void)?`, `languageConfirmed: ((String) -> Void)?`
    (a sure language: the app remembers it), `recognizerStarted`, `finished`, `failed`, `log`.
  - `var route: SpeechRoute?`, `var confirmedLanguage: String?`.
- **The flow** (spec §6):
  1. **First append:** make the starting route's recognizer at once. With no starting route, fail `.unavailable`.
  2. **Every append:** to the trim and to the recognizer (or the kept capture while it is being made).
  3. **A verdict** is due when `speechSeconds` crosses the next verdict point, or when `silenceAfterSpeechSeconds ≥ 1`
     after speech that came since the last verdict. One at a time; due ones collapse.
     - The window is the kept ranges, cut at 30 s of speech.
     - `mappingOther` applies, then `judge(…, confirmed:)`.
  4. **A sure language:**
     - `route(for:current:isSure: true)`;
     - when it `differs` → cancel the recognizer (and a make in flight, after the new one is asked for), make the new
       one and feed it the whole capture in 320 ms pieces; `routeChanged`;
     - either way `languageConfirmed`.
  5. **`finish()`:** after the last verdict in flight, finish the recognizer and wait for `completed`. Then, if nothing
     was ever confirmed and an identifier exists, one verdict on all the speech:
     - at 0.60 or more → `route(for:…, isSure: true)`; else `routeAmong`;
     - a route that `differs` → `transcribeFile(route, capture)`, and its text replaces the result.
  6. **The no-answer timer** stays for system recognizers only (`answersFinish` false).
- **Rulings:**
  - the capture is kept whole (no cap) for the dictation's length, as the guide says;
  - the speech clock is the trim's.

- [ ] **Step 1: Write the failing tests** with fakes: a scripted identifier, a recording maker, a recording file
  transcriber.
  - `testRecognizerStartsBeforeAnyVerdict`: candidates `["en", "ru"]`; the maker is called with
    `.pack(enru, ["en", "ru"])` on the first append, and the identifier hasn't been called yet.
  - `testVerdictsAtThePointsAndAfterPauses`: 12 s of sine speech in 1 s appends, with a 1.2 s silence after 3 s. The
    identifier is called at 1, 2, after the pause, at 5 and at 10 s of speech; the windows' speech lengths match ±0.05.
  - `testSureLanguageOnAnotherRouteReplaysTheCapture`: `es` sure at 2 s on an `en,ru` route. The new maker call is
    `.pack(esitpt, ["es"])`; the recognizer receives every sample so far in pieces of at most 5,120; `routeChanged` and
    `languageConfirmed("es")` fire once each.
  - `testSureLanguageOnTheSameRouteOnlyConfirms`: `ru` sure on `["en", "ru"]`; no new maker call;
    `languageConfirmed("ru")`.
  - `testSwitchingBackNeedsEightyPercent` (Review Focus 1): the scripted `uk` 0.78 at 2 s, `ru` 0.70 at 5 s, `ru` 0.79
    after a pause, `ru` 0.82 at 10 s. The maker calls are the start, `.pack(enru, ["uk"])` and `.pack(enru, ["ru"])`,
    the last only at 10 s.
  - `testSwitchDuringDownloadReplaysTheWholeCapture` (Review Focus 2): the first make completes only after the switch.
    The first make's cancel runs after the second make was asked; the second recognizer gets the whole capture.
  - `testStopWithoutConfirmationRunsTheFilePass`: no sure verdict during; at stop the identifier gives `es` 0.65 at
    3 s. `transcribeFile` is called with `.pack(esitpt, ["es"])` and the full capture, and `finished` carries its text.
  - `testStopOnTheSameRouteSkipsTheFilePass`.
  - `testAutoDetectOffNeverIdentifies`: a nil identifier; no verdicts and no file pass.
  - `testOtherMapsToTheUnnamedCandidate`: candidates `["en", "ar"]`, `ar` not in `modelLabels`, `systemLanguages`
    `["ar"]`; `other` 0.9 at 3 s → `.system("ar")`.
  - `testNoStartingRouteFails`: candidates `["de"]`, `systemLanguages` empty → `failed(.unavailable)`.
  - **`DictationReplayTests`** on the real models: `en.wav` and `ru.wav` end in their verbatim texts; `en-then-ru`
    switches to `ru` and ends Russian; `pt.wav` among en/ru switches to `.pack(esitpt, ["pt"])`.
- [ ] **Step 2: Run them.** Command: ENGINE `--test_filter=DictationCoordinatorTests`. Expected: FAIL (old coordinator).
- [ ] **Step 3: Rewrite the coordinator and delete the listed files.** Update `third-party/tinyasr/BUILD` and the
  engine's BUILD, then re-run the Task 1 `nm` check, now on tinyasr's archive.
- [ ] **Step 4: Run them.** Command: ENGINE. Expected: PASS, the whole suite, with Task 3's skip removed.
- [ ] **Step 5: Commit**: "Dictation coordinator: the guide's flow — start at once, verdicts at 1/2/5/10 s and pauses,
  replay on a switch, a file pass at stop".

### Task 5: MessageTranscriber on the guide's route

**Files:**
- Modify: `.../Sources/MessageTranscriber.swift`, `.../Sources/MessageAudioDecoder.swift` (only if a 90 s cut helper
  belongs there).
- Delete: `.../Sources/MessageLanguageRule.swift`, `.../Tests/MessageLanguageRuleTests.swift`,
  `.../Tests/MessageRouteMeasurement.swift`.
- Test: `.../Tests/MessageTranscriberTests.swift`.

**Interfaces:**
- Consumes: Task 2's trim, verdict and routing; Task 1's `TinyASRFile` with `languages` and `beam`.
- Produces:
  - **`MessageTranscriber.Need`:** `.languageIdentifier` (tinylid alone) and `.recognizer(TinyASRPack)` (the pack and
    the VAD file).
  - **`init(store:routing: @escaping () -> SpeechRouting, prepare:configuration:log:)`.** `routing` has the default
    candidates, `siblingRule` false and `systemLanguages` empty.
  - **`Configuration`:** `head = 90.0`, `languageWindow = 30.0`, `minimumSpeech = 0.5`, `sureBar = 0.60`,
    `identifierWait = 30.0`, `beam`.
  - **Outcomes:** `.server(.otherLanguage)` when no pack writes it; `.server(.noModel)` / `.server(.failed)` as today.
- **The flow:**
  1. Prepare `.languageIdentifier` for at most `identifierWait`. On a timeout, continue with no verdict; the download
     goes on.
  2. Trim the first 90 s and take the first 30 s of the kept speech.
  3. Under 0.5 s of speech, or no tinylid: the default route (`startingRoute()`).
  4. Otherwise the verdict: at 0.60 or more → `route(for:current: nil, isSure: true)`; else `routeAmong`.
  5. No route → `.server(.otherLanguage)`.
  6. Prepare `.recognizer(pack)`, then `TinyASRFile(languages:beam:)` and the pieces as today.

- [ ] **Step 1: Write the failing tests.**
  - `testSureLanguageRoutesLocal`: `ru.wav` → `.transcribed(language: "ru", …)`.
  - `testUnsureUsesRouteAmong`: a scripted identifier `{ru: 0.45, uk: 0.40}` → `TinyASRFile` languages
    `["ru", "uk"]`.
  - `testNoPackGoesToTheServer`: scripted `{de: 0.9}` → `.server(.otherLanguage)`; scripted `{other: 0.8}` → the same.
  - `testShortSpeechUsesTheDefaultRoute`: 0.3 s of speech → the default route's language.
  - `testIdentifierWaitTimesOut`: `prepare(.languageIdentifier)` never answers; with `identifierWait = 0.2`, the
    default route is used.

  An injection point for scripted scores, `identify: (([Float]) -> [String: Double]?)?` in `Configuration` (tests
  only), is allowed.
- [ ] **Step 2: Run them.** Command: ENGINE `--test_filter=MessageTranscriberTests`. Expected: FAIL.
- [ ] **Step 3: Implement**, and delete the listed files.
- [ ] **Step 4: Run them.** Command: ENGINE. Expected: PASS.
- [ ] **Step 5: Commit**: "Message transcription: the guide's route; the server only where no pack writes the
  language".

### Task 6: The files: raw or gzip, unloadable files counted missing, updates gated, the store keyed by file

**Files:**
- Modify: `.../Sources/SpeechModelLibrary.swift`, `.../Sources/Gunzip.swift`, `.../Sources/DictationModelStore.swift`,
  `.../Sources/SpeechModelCatalog.swift` (`refused` goes).
- Test: `.../Tests/SpeechModelLibraryTests.swift`, `.../Tests/DictationModelStoreTests.swift`, `.../Tests/GunzipTests.swift`.

**Interfaces:**
- Produces:
  - **`Gunzip.isGzip(_ url: URL) -> Bool`:** the first two bytes are `1f 8b`.
  - **The library:**
    - a non-gzip download is stored as it came, through the same `.partial` rename;
    - `markRefused(fileAt:)` is replaced by `fileDidNotLoad(at url: URL)`, which removes the file and its manifest
      entry, counts a bad copy (`maxBadCopies` stays 2) and has the fetcher discard its cached copy;
    - `var allowsUpdates: (() -> Bool)?`. `ensure` starts an older line's replacement only when it returns true, and
      the older file serves meanwhile;
    - `func downloadUpdates()` starts every allowed replacement with no request waiting;
    - `var downloadedSize: Int64`, the bytes of the files on disk, for the settings.
  - **The store:** `DictationModelStore` caches packs by file URL, so a replaced file loads anew. Streams keep their
    `TinyASRModels`, and ARC frees the old handle once unused.
  - **The catalog:** `SpeechModelCatalog` loses `refused`.

- [ ] **Step 1: Write the failing tests.**
  - `testARawFileIsStoredAsItCame`: the fetcher yields non-gzip bytes; `ensure` succeeds and the file equals them.
  - `testAFileThatDoesNotLoadIsMissing`: after `fileDidNotLoad`, `isDownloaded` is false and the manifest omits it.
    Two such → the third `ensure` fails without a fetch.
  - `testUpdatesWaitForPermission`: an older line file is present; a new record arrives. With `allowsUpdates` false,
    `ensure` succeeds on the older file and the fetcher's `callCount` is 0. Turn it true and call
    `downloadUpdates()`: one fetch, then the old file is gone.
  - `testUpdatedPackLoadsTheNewFile` (Review Focus 3, `DictationModelStoreTests`): load a pack from file A and keep its
    `TinyASRModels`. Point locations at file B; `recognizerModels` returns a different instance, and the kept one is
    still usable (push a stream).
  - `GunzipTests.testIsGzip`.
- [ ] **Step 2: Run them.** Command: ENGINE with each class filtered. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them.** Command: ENGINE. Expected: PASS.
- [ ] **Step 5: Commit**: "Speech model files: raw or gzip, unloadable counted missing, updates gated, packs keyed by
  file".

### Task 7: TelegramCore: the library version from the app, the guide's schedule, no test-DC requests

**Files:**
- Modify: `submodules/TelegramCore/Sources/State/TranscriptionModels.swift`.
- Modify: `submodules/TelegramCore/Sources/State/AccountTaskManager.swift`, to skip the task when
  `testingEnvironment`. Find how the manager knows the environment, or pass it in.
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Messages/TelegramEngineMessages.swift`.
- Test: `submodules/TelegramCore/Tests/StateSync/TranscriptionModelsTests.swift`.

**Interfaces:**
- Produces:
  - **The client:**
    - `public func setTranscriptionModelsClient(version: Int32, appBuild: String)`, called once at launch by the app;
    - an internal `transcriptionModelsClient() -> (version: Int32, appBuild: String)`, with the version 0 until set;
    - **no request runs while the version is 0.**
  - **`CachedTranscriptionModels`** gains `fetchedAt: Int32` and `appBuild: String`, decoded with defaults 0 and `""`.
    `nextStoredTranscriptionModels` takes `now:` and `appBuild:`.
  - **The schedule:** `func transcriptionModelsNextRequest(stored: CachedTranscriptionModels?, version: Int32, appBuild: String, lastAttempt: Int32?, lastAttemptFailed: Bool, refreshRequested: Bool) -> Int32`,
    an absolute time.
  - **`TelegramEngine.Messages.requestTranscriptionModelsRefresh()`:** sets the account's "requested" flag and wakes
    the loop.
  - **`managedSynchronizeTranscriptionModels(postbox:network:)`:** a loop that computes the next time, waits (woken by
    the request), asks, and records the attempt.
- **The rule, in order:**
  1. `earliest` = `lastAttempt + 60`, or 0.
  2. Due now: nothing stored, or `stored.clientVersion != version`, or `stored.appBuild != appBuild`, or
     `refreshRequested`.
  3. A failed last attempt: `lastAttempt + 3600`.
  4. An empty stored list: `fetchedAt + 3600`.
  5. Otherwise `fetchedAt + 86400`.

  The result is `max(earliest, that)`.

- [ ] **Step 1: Write the failing tests:**
  - `testNothingStoredIsDueAtOnce`;
  - `testDailyWithModels` (fetchedAt 1000 → 87400);
  - `testHourlyWhenEmpty`;
  - `testAppUpdateIsDueAtOnce`;
  - `testVersionChangeIsDueAtOnce`;
  - `testFailedAttemptRetriesInAnHour`;
  - `testNeverTwiceInAMinute` (`refreshRequested` with lastAttempt 59 s ago → lastAttempt + 60);
  - `testOldStoredListDecodes` (JSON without `fetchedAt` and `appBuild` decodes, with 0 and `""`).
- [ ] **Step 2: Run them.** Command: CORE, filtered to `TranscriptionModelsTests` (the scratchpad's `core-test.sh` form
  works after one Make.py run). Expected: compile FAIL.
- [ ] **Step 3: Implement.** `Logger.shared.log("TranscriptionModels", …)` on each request and on its delay.
- [ ] **Step 4: Run them.** Commands: CORE `TranscriptionModelsTests`, then SYNC. Expected: PASS, the sync suite all
  green, read from its own summary.
- [ ] **Step 5: Commit**: "Speech model list: the library's version, the guide's schedule, none for test DCs".

### Task 8: The app binds a production account, refreshes on failure, and gates updates

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationModels.swift`.
- Modify: `submodules/TelegramUI/Sources/AppDelegate.swift`, for `setTranscriptionModelsClient` before any account
  starts (with `TinyASRLibrary.version` and the build number the app already reads).
- Test: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Tests/ChatInputDictationModelsTests.swift`.

**Interfaces:**
- Consumes: Task 6's `allowsUpdates` and `downloadUpdates()`; Task 7's `requestTranscriptionModelsRefresh()`.
- Produces:
  - `static func productionAccountIndex(primaryIsTest: Bool?, accountsAreTest: [Bool]) -> Int?`. It returns -1 for
    the primary, the first non-test other's index, or nil.
  - `static func updatesAllowed(isWifi: Bool, settings: MediaAutoDownloadSettings) -> Bool`, true when `isWifi &&
    settings.wifi.enabled`.
  - `bind` uses them:
    - the list and the fetcher come from the chosen account;
    - `library.downloadFailed` calls that account's `requestTranscriptionModelsRefresh()`;
    - `allowsUpdates` reads the latest network type (`account.networkType`) and the auto-download settings
      (`ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings`);
    - `downloadUpdates()` is called on every list change and every switch to Wi-Fi.

- [ ] **Step 1: Write the failing tests:**
  - `testProductionAccountIsChosen` (Review Focus 4): `(true, [true, false])` → 1; `(false, [true])` → -1;
    `(true, [true])` → nil.
  - `testUpdatesNeedWifiAndAutoDownload`.
- [ ] **Step 2: Run them.** Command: APP. Expected: compile FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them.** Command: APP, then BUILD. Expected: PASS, then the build's own `exit 0`.
- [ ] **Step 5: Commit**: "Speech models in the app: a production account's list, a refresh after a failed download,
  updates on Wi-Fi".

### Task 9: Speech settings: the value, its storage, and Settings ▸ Language ▸ Speech Recognition

**Files:**
- Create: `submodules/TelegramUIPreferences/Sources/SpeechRecognitionSettings.swift`.
- Modify: `submodules/TelegramUIPreferences/Sources/PostboxKeys.swift` (`speechRecognitionSettings = 25`).
- Create: the module `submodules/TelegramUI/Components/Settings/SpeechRecognitionSettingsScreen/` (BUILD,
  `Sources/SpeechRecognitionSettingsScreen.swift`), an `ItemListController` screen.
- Modify: `submodules/SettingsUI/Sources/Language Selection/LocalizationListControllerNode.swift` and
  `LocalizationListController.swift`, for the row after "Do Not Translate". If depending on the new module from
  SettingsUI makes a cycle, open it through a `SharedAccountContext` `make…` method instead.
- Modify: `Telegram/Telegram-iOS/en.lproj/Localizable.strings` (`Settings.SpeechRecognition.*`).
- Test: `.../ChatInputDictation/Tests/SpeechRecognitionSettingsTests.swift` (the target can import
  TelegramUIPreferences).

**Interfaces:**
- Produces:
  - **`struct SpeechRecognitionSettings: Codable, Equatable`**:
    - `autoDetect: Bool = true`;
    - `enabledLanguages: [String] = []`;
    - `localTranscription: Bool?`, where nil is the default;
    - `systemFallback: Bool = true`;
    - `func transcribesLocally(isPremium: Bool) -> Bool`, which is `localTranscription ?? !isPremium`;
    - `func disablingAutoDetect(candidates: [String], packLanguages: [String]) -> SpeechRecognitionSettings`, which
      enables the candidates a pack has, in the screen's order, or the first pack language when none is;
    - `func togglingLanguage(_ language: String, packLanguages: [String]) -> SpeechRecognitionSettings`. It keeps the
      screen's order, and never empties the set.
  - **`ApplicationSpecificSharedDataKeys.speechRecognitionSettings`.**
  - **`ChatInputDictationModels.speechSettings`:** the current value, kept by `bind` from the account manager's shared
    data, readable synchronously on main.
  - **`speechRecognitionSettingsController(context: AccountContext) -> ViewController`**, with the rows from spec §8:
    - Languages, the Auto-Detect switch;
    - with it off, every pack language with "Downloaded" or its size, and a progress line while it downloads;
    - Transcribe Voice Messages Locally;
    - Use the System Recognizer;
    - Delete All Models (with `downloadedSize`, behind a confirmation alert).

    Opening it calls `requestTranscriptionModelsRefresh()`. Enabling a language calls `library.ensure` for its pack.
  - **The Language screen** hides the row when there is no on-device speech: an empty catalog, no `dotprod`, or the
    killswitch.

- [ ] **Step 1: Write the failing tests:**
  - `testDefaultsByPremium`: `transcribesLocally(isPremium: true)` false; false → true; an explicit true with Premium →
    true.
  - `testDisablingAutoDetectEnablesTheCandidatesPacksHave`: candidates `["de", "ru", "en"]`, packs `[en, ru, uk, es,
    it, pt]` → `["en", "ru"]`, in the screen's order.
  - `testTheLastLanguageStays`.
  - `testDecodesWithoutNewFields`: `{}` decodes to the defaults.
- [ ] **Step 2: Run them.** Command: APP. Expected: compile FAIL.
- [ ] **Step 3: Implement** the value, the key, the screen, the row and the strings.
- [ ] **Step 4: Run them.** Command: APP, then BUILD. Expected: PASS, then `exit 0`.
- [ ] **Step 5: Commit**: "Speech settings: Settings ▸ Language ▸ Speech Recognition".

### Task 10: Dictation in the app: candidates, Auto-Detect, the fallback, routes

**Files:**
- Modify: `.../ChatInputDictation/Sources/ChatInputDictationLanguages.swift`,
  `.../ChatInputDictation/Sources/ChatInputDictationSession.swift`, `.../ChatInputDictation/Sources/ChatInputDictationLanguageUsage.swift`.
- Create: `.../ChatInputDictation/Sources/ChatInputDictationRegionLanguages.swift`.
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift`,
  and the send path that records usage (find it by `ChatInputDictationLanguageUsage.recording`).
- Test: `.../ChatInputDictation/Tests/ChatInputDictationLanguagesTests.swift`,
  `.../ChatInputDictation/Tests/ChatInputDictationLanguageUsageTests.swift`.

**Interfaces:**
- Consumes: Tasks 2–4 (`SpeechRouting`, the coordinator's new init and callbacks), Task 9's `speechSettings`.
- Produces:
  - **`ChatInputDictationLanguages.candidates(remembered:appLanguage:keyboards:deviceLanguages:phoneRegion:transcribedLanguages:)`:**
    - the order is the remembered language, the app's, the keyboards (the one up first), `Locale.preferredLanguages`,
      then the phone country's language;
    - `frequent` goes;
    - `maximumCount` stays 4 (a cap on the N-times cost; a ledgered ruling).
  - **`ChatInputDictationRegionLanguages.language(forRegion: String) -> String?`:** a table for the pack languages'
    countries (RU→ru, BY→ru, KZ→ru, UA→uk, UZ→uz, IR→fa, AF→fa, TJ→fa, KH→km, ES/MX/AR/CO/CL/PE/VE→es, IT→it,
    PT/BR/AO/MZ→pt, US/GB/CA/AU/NZ/IE→en). Anything else is nil.
  - **Phone region:** `lookupCountryIdByNumber` on the account's phone (PhoneNumberFormat).
  - **The fallback switch:** `transcribedLanguages` and `isOffered` take `systemFallback: Bool`, and with it off Apple's
    languages are out.
  - **The session** builds `SpeechRouting`:
    - the packs from the catalog;
    - the downloaded ones from the library;
    - the candidate labels;
    - `systemLanguages`: Apple's labels when the fallback is on, never pack languages;
    - `siblingRule` true.

    With Auto-Detect off, the candidates are `enabledLanguages` and the identifier is nil. `makeRecognizer(route)`:
    a `.pack` route downloads its record and builds `TinyASRRecognizer.make(languages:…)`; a `.system` route builds
    Apple's, as today. `transcribeFile` runs `DictationFilePass` on a background queue.
  - **Remembering:** `languageConfirmed` stores the remembered language (`lastDictationLanguage`). A dictation that
    never confirms leaves it alone. `ChatInputDictationLanguageUsage`'s weighting (`recording`, `frequentLanguage`) and
    its tests go; `lastDictationLanguage` stays.
  - **The debug toast** stays `#if DEBUG` and shows "First" as the starting route's languages.

- [ ] **Step 1: Write the failing tests:**
  - `testCandidateOrder`: remembered `uk`, app `en`, keyboards `["ru", "en"]`, device `["de"]`, region `UZ` →
    `["uk", "en", "ru", "de"]` (capped at 4).
  - `testRegionLanguages`: RU→ru, BR→pt, FR→nil.
  - `testFallbackOffDropsAppleLanguages`.
  - `testDictationIsNotOfferedWithoutPackOrFallback`.
- [ ] **Step 2: Run them.** Command: APP. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them.** Command: APP, then BUILD. Expected: PASS, then `exit 0`.
- [ ] **Step 5: Commit**: "Dictation in the app: the guide's candidates, Auto-Detect, the system fallback, routes".

### Task 11: Voice messages in the app: the setting, Premium defaults, the default route

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription/Sources/LocalMessageTranscription.swift`.
- Modify: `.../ChatInputDictationEngine/Sources/LocalMessageTranscriptionGate.swift` (the app-config key goes).
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift`
  and `.../ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift`, for the
  Transcribe button and its Premium gate.
- Delete the debug flag: `submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift` (`tinyASRTranscription`,
  its coding key) and `submodules/DebugSettingsUI/Sources/DebugController.swift` (its row; keep the stable ids of the
  others).
- Test: `.../ChatInputDictationEngine/Tests/EngineValuesTests.swift` (the gate).

**Interfaces:**
- Consumes: Task 5's transcriber; Task 9's `speechSettings.transcribesLocally(isPremium:)`; Task 10's candidates for
  the default route.
- Produces:
  - **`LocalMessageTranscriptionGate.isEnabled(setting: Bool, killswitchValue: Any?, modelsAvailable: Bool, deviceSupported: Bool) -> Bool`.**
  - **`LocalMessageTranscription.isEnabled(context:)`** reads `speechSettings.transcribesLocally(isPremium: context.isPremium)`.
  - **The bubbles:**
    - when `isEnabled` is true, Transcribe is shown for users without Premium;
    - its tap skips the trial and Premium checks and goes local;
    - server outcomes from a local job (no pack, a failure) still take the trial path, as today.
  - **The transcriber's `routing`:**
    - the default candidates: remembered, app, keyboards, device, phone;
    - `systemLanguages` empty;
    - `siblingRule` false.
  - **Stored debug settings** with the old flag still decode: the unknown key is ignored.

- [ ] **Step 1: Write the failing tests:**
  - `testGateFollowsTheSetting`;
  - `testKillswitchWins`.
- [ ] **Step 2: Run them.** Command: ENGINE `--test_filter=EngineValuesTests`. Expected: compile FAIL.
- [ ] **Step 3: Implement.** Find the bubble's "show Transcribe" condition (the asyncLayout's `displayTranscribe`) and
  the tap gate (`ChatMessageInteractiveFileNode.swift` ~l.420), and the instant-video equivalents.
- [ ] **Step 4: Run them.** Commands: ENGINE, then APP, then BUILD. Expected: PASS, PASS, `exit 0`.
- [ ] **Step 5: Commit**: "Voice messages: transcribed locally by the setting, on by default without Premium".

### Task 12: Guides, and the check on K3

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`. Rewrite "The models", "The flow",
  "Rules" and "Tunables" to the new behaviour. Move the old measurements under a "History (before the guide)" heading.
  Open items: captions, the remaining deferred minors, the 5-minute cap.
- Modify: the subsystem line in the root `CLAUDE.md`.
- Modify: the spec's status line.
- Memory: `project_tinyasr_dictation.md`.

- [ ] **Step 1: Write the guides.**
- [ ] **Step 2: Build and install.**
  - BUILD, then the whole-`.app` copy to K3 (root `CLAUDE.md`), checking the md5.
  - K3 needs Input V3 off for dictation.
- [ ] **Step 3: Dictation on K3.**
  - `TG_DICTATION_REPLAY_CLIP` with `en-then-ru` and candidates `en-US,ru-RU`: `log show` has the starting route at the
    first append, verdicts at 1/2/5/10 s, the switch with a replay, and the final text.
  - Record the composer while the replay runs, read the frames, and check that the text grows after the switch.
- [ ] **Step 4: A voice message on K3** in Saved Messages (`tg://resolve?domain=ali_11123`), Transcribe: local text,
  and the log's route line.
- [ ] **Step 5: The settings screen on K3.**
  - Open Settings ▸ Language ▸ Speech Recognition and record it.
  - Turn Auto-Detect off: the languages appear with their sizes.
  - Enable `es`: a download line, then "Downloaded".
  - Delete All Models: the size goes to zero.
- [ ] **Step 6: Commit** the guides: "Speech: guides for the guide-aligned flow".
