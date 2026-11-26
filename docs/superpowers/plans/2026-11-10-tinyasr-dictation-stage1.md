# tinyasr + tinylid dictation, stage 1, Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The composer's dictation recognizes en/ru/uk/es/it/pt with tinyasr and picks (and corrects) the language
with tinylid, with the models embedded in debug builds only.

**Architecture:** A new Foundation-only Swift module, `ChatInputDictationEngine`, holds the Swift wrappers over the
two Rust C APIs and all of the policy: the language choice, the audio keeping, and a `DictationCoordinator` that runs
tinylid, starts one recognizer, and on a switch re-feeds the whole recording to a new one. It is host-testable with
the real models in seconds. `ChatInputDictation` keeps its public `ChatInputDictationSession` API and becomes an
adapter: audio source → coordinator, Apple recognizers as the coordinator's recognizers for the other languages. The
old ECAPA model and the recognizer race are deleted.

**Tech Stack:** Swift (rules_swift), Rust via rules_rust `rust_static_library`, C headers as Clang modules
(`objc_library`), XCTest (host `swift_test` and `ios_unit_test`).

**Spec:** `docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md`. Stage 2 (channel download, progress UI)
is out of scope; it gets its own plan once the files are in `@languageid`.

## Deviations from the spec (decided while planning; reviewers should not flag these)

- **The slow-device gate is unconditional for now.** On a device without `dotprod`, the six languages are not offered.
  The spec made this depend on a measurement, but no pre-A13 phone is at hand, so the gate stays on until one is
  measured. Task 1 records the host's slow-path numbers, and the engine's `CLAUDE.md` says to re-measure.
- **`isOffered` loses its "app language is English" shortcut.** Otherwise a device that can't run tinyasr would get
  Apple's recognizer for English.
- **A new module, `ChatInputDictationEngine`**, holds the wrappers and all the policy, so it runs as a host test with
  the real models.
- **The host smoke test is that module's `swift_test`, not a separate `cc_test`.** It links both archives into one
  binary all the same.
- **Overdue language checks collapse into one.** A dictation starts from a recording that already holds seconds of
  audio, and running each 1-second check in turn would delay the pick and Stop. So when several checks are due, one runs
  on the longest window available. After Stop, at most one more check runs.

## Global Constraints

- Full `Make.py` builds and the simulator steps are run by the controlling session, not by a task subagent (the
  memory note on subagent build execution). Subagents run the host `bazel test` commands.
- Work happens in a git worktree on branch `feature/tinyasr-dictation`. Never merge it to master; never push (the
  user's standing rule). Commit with the attribution line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Stage `git add` by explicit paths only. Never `git add -A` (a broad add re-stages stray submodule gitlinks).
- Apple's recognizers are never used for `en, ru, uk, es, it, pt`: not as a fallback, and not on devices that can't run tinyasr.
- No model file in a release build. They are embedded only under `compilation_mode = dbg`.
- Rust: `rustc_flags = ["-Copt-level=3", "-Ccodegen-units=1", "-Cpanic=abort"]`, no `-Clto`,
  `crate_features = ["std", "c-api"]`, `edition = "2024"`.
- Every Swift BUILD target uses `copts = ["-warnings-as-errors"]` (an unused variable or dead cast fails the build).
- Swift 6.4 miscompile: a local `let` closure with `[weak x]` that also captures a mutable local must use a strong
  capture instead (root `CLAUDE.md`).
- Tunable defaults, from the spec:
  - first-pick window 2 s from onset, first-pick share 0.75, longest wait 4 s;
  - re-check every 1 s; switch at share ≥ 0.9 on 2 consecutive checks; final at 30 s from onset;
  - unsupported-language stop: score ≥ 0.8, candidates' combined probability < 0.1, at ≥ 3 s of speech;
  - onset −40 dBFS on 100 ms frames with 0.2 s lead-in;
  - waiting cap 150 s; no-answer timeout 2.5 s; idle model release 60 s.
- Logging: the engine reports through a `log: ((String) -> Void)?` closure, and the app routes it to `dictationLog`
  (`#if DEBUG` NSLog). There are no new user-visible strings in stage 1.
- The builds:
  - Full app: `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir
    ~/telegram-bazel-cache build --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository
    git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent
    --buildNumber=1 --configuration=debug_sim_arm64`, written `MAKE_BUILD` below.
  - Host tests: `./build-input/bazel-9.2.0-darwin-arm64 test <label> --test_output=errors`.
- Read a build's own exit status, not that of a later command in the pipeline. For a test run, confirm the tests actually
  started: a bundle that fails to load can print green.

## Review Focus

1. **Noise or silence before speech.** A TV in the background or a long pause must neither pick a language from noise
   nor stall. `nospeech`-dominated checks don't pick; at the longest wait the leader wins. Tests: Task 3
   `testNoSpeechDoesNotPickUntilLongestWait`, Task 4 `testSilenceNeverIdentifiesAndFinishPicksLeader`.
2. **A long dictation (minutes).** Memory must stop growing once the language is final. Test: Task 4
   `testFinalReleasesKeptAudio` (the store holds 0 samples after the recognizer has been fed).
3. **The recording cut off (a call, the route lost) while the model is still loading.** The stop must wait for the
   model, then transcribe everything. Test: Task 4 `testStopWhileWaitingForModelTranscribesEverything`.
4. **A cross-pack switch (es → ru).** At most one tinyasr pack may stay loaded. Test: Task 4
   `testStoreKeepsOnePackLoaded`.
5. **A recognizer failing after it wrote words.** The words must be kept, not turned into an error toast. Test: Task 4
   `testRecognizerFailureAfterTextFinishesWithText`.

---

### Task 1: Submodules, Bazel wrappers, and the engine module's library wrappers

**Files:**
- Create: `third-party/tinyasr/BUILD`, `third-party/tinyasr/CLAUDE.md`, submodule `third-party/tinyasr/tinyasr`
- Create: `third-party/tinylid/BUILD`, `third-party/tinylid/CLAUDE.md`, submodule `third-party/tinylid/tinylid`
- Modify: `.gitmodules`
- Create: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/BUILD`
- Create: `…/ChatInputDictationEngine/Sources/TinyLIDModel.swift`, `…/Sources/TinyASR.swift`
- Create: `…/ChatInputDictationEngine/Tests/TestResources.swift`, `…/Tests/TinyLibrariesTests.swift`
- Create: `…/ChatInputDictationEngine/Tests/Clips/make-clips.sh` and the clips it writes

(`…` = `submodules/TelegramUI/Components/Chat`.)

**Interfaces:**
- Produces Bazel targets:
  - `//third-party/tinyasr:TinyASR` (`objc_library`, `module_name = "TinyASR"`, header `tinyasr/include/tinyasr.h`)
    and `//third-party/tinyasr:models` (filegroup: `tinyasr/models/en-ru-uk.tzf`, `en-es-it-pt.tzf`, `silero_vad.onnx`);
  - `//third-party/tinylid:TinyLID` (`module_name = "TinyLID"`) and `//third-party/tinylid:model` (`tinylid/tinylid.bin`);
  - `//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngine` (swift_library) and
    `:ChatInputDictationEngineTests` (host `swift_test`, `data` = both model filegroups + `Tests/Clips/*.wav`).
- Produces Swift:
  - `public final class TinyLIDModel` — `init?(data: Data)`; `let languages: [String]`;
    `func predict(_ samples: [Float], exact: Bool) -> [String: Double]` (16 kHz mono in −1…1; immutable, so any thread).
  - `public enum TinyASRPack: String, CaseIterable { case enRuUk = "en-ru-uk", enEsItPt = "en-es-it-pt" }` with
    `var languages: [String]` (`["en","ru","uk"]`, `["en","es","it","pt"]`) and `var fileName: String`
    (`"\(rawValue).tzf"`).
  - `public final class TinyASRModels` — `init(asr: Data, vad: Data) throws` (throws `TinyASRError.load(String)` carrying
    tinyasr's `err` text); `let chunkMilliseconds: Int`.
  - `public final class TinyASRStream` (NOT thread-safe) — `init?(models: TinyASRModels, language: String)`;
    `func push(_ samples: [Float]) -> String`, `func finish() -> String` (the raw event JSON; parsing is Task 2).
  - `TestResources.url(_ path: String) -> URL`, which resolves a workspace-relative path under `$TEST_SRCDIR/_main/`.
  - `TestResources.clip(_ name: String) -> [Float]`, which reads a 16 kHz Int16 WAV from `Tests/Clips` as floats.

- [ ] **Step 1: Create the worktree and branch**

  Use superpowers:using-git-worktrees to create branch `feature/tinyasr-dictation` from master. Then populate the
  existing submodules from the main checkout's local module repos (the memory note *Worktree submodules*):
  `git clone --no-checkout /Users/isaac/build/telegram/telegram-ios/.git/modules/<name> <path>` for each entry of
  `.gitmodules` (`third-party/wallet-engine`'s path is `third-party/wallet-engine/wallet-engine`), then
  `git submodule foreach 'git reset --hard -q HEAD'`. Link or copy `build-input/` from the main checkout. **Move**
  (not copy) the spec and this plan from the main checkout into the worktree, since copies left behind diverge once
  Task 3 edits the spec. Then commit them:
  `git add docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md docs/superpowers/plans/2026-11-10-tinyasr-dictation-stage1.md`.
  Expected: `git submodule status` shows no `-`/`+`.

- [ ] **Step 2: Add the two submodules**

  ```bash
  git submodule add https://github.com/dkaraush/tinyasr.git third-party/tinyasr/tinyasr
  git submodule add https://github.com/dkaraush/tinylid.git third-party/tinylid/tinylid
  ```
  Expected: `.gitmodules` has both entries; `ls third-party/tinyasr/tinyasr/models` lists the two `.tzf` files and
  `silero_vad.onnx`, and `third-party/tinylid/tinylid/tinylid.bin` exists. Record both pinned commit hashes for the
  wrappers' `CLAUDE.md`.

- [ ] **Step 3: Write `third-party/tinyasr/BUILD` and `third-party/tinylid/BUILD`**

  Model each file on `submodules/tlottie/BUILD`:
  - a `rust_static_library` (`tinyasr_archive` / `tinylid_archive`), with `crate_root` at `<name>/src/lib.rs`, `srcs`
    a glob of `<name>/src/**/*.rs`, and the Rust flags and features from Global Constraints;
  - an `objc_library` named as in Interfaces, with `enable_modules = True`, `hdrs = ["<name>/include/<name>.h"]`,
    `deps = [":<name>_archive"]`, and public visibility, following `third-party/mtproto-engine/BUILD`'s `MTProtoEngineFFI`;
  - the model filegroup(s).

  Copy the flags comment from tlottie (it explains why no LTO and why `panic=abort`).

- [ ] **Step 4: Make the test clips**

  Write `Tests/Clips/make-clips.sh`, which uses `say -v <voice> --file-format=WAVE --data-format=LEI16@16000 -o <file> "<text>"`:
  - `en.wav` (Samantha): "The weather in London is cold and rainy today, so I will stay at home and read a book."
  - `ru.wav` (Milena): "Сегодня в Москве холодно и идёт дождь, поэтому я останусь дома и почитаю книгу."
  - `uk.wav` (Lesya): "Сьогодні в Києві холодно і йде дощ, тому я залишуся вдома і почитаю книжку."
  - `en-short.wav` (Samantha): "Hello, how are you doing today? I hope that everything is fine with you." At least
    3 s, so the first 2 s window is entirely English; check with `afinfo`.
  - `de.wav` (Anna): "Heute ist es in Berlin kalt und es regnet, deshalb bleibe ich zu Hause und lese ein Buch."
    This is for Task 6's Apple-path run.
  - `ru-long.wav` (Milena): the `ru.wav` text, then "Завтра мы поедем на дачу к бабушке и будем собирать яблоки в саду."

  Run it and commit the script with the WAVs.

- [ ] **Step 5: Write the failing smoke test `TinyLibrariesTests`**

  ```swift
  func testBothLibrariesLoadTheirModels() throws {
      let lid = TinyLIDModel(data: try Data(contentsOf: TestResources.url("third-party/tinylid/tinylid/tinylid.bin")))
      XCTAssertNotNil(lid); XCTAssertTrue(lid!.languages.contains("ru")); XCTAssertTrue(lid!.languages.contains("nospeech"))
      let vad = try Data(contentsOf: TestResources.url("third-party/tinyasr/tinyasr/models/silero_vad.onnx"))
      for pack in TinyASRPack.allCases {
          let asr = try Data(contentsOf: TestResources.url("third-party/tinyasr/tinyasr/models/\(pack.fileName)"))
          XCTAssertGreaterThan(try TinyASRModels(asr: asr, vad: vad).chunkMilliseconds, 0)
      }
  }
  func testTruncatedModelIsRejectedNotFatal() throws {
      let bin = try Data(contentsOf: TestResources.url("third-party/tinylid/tinylid/tinylid.bin"))
      XCTAssertNil(TinyLIDModel(data: bin.prefix(1000)))
      let tzf = try Data(contentsOf: TestResources.url("third-party/tinyasr/tinyasr/models/en-ru-uk.tzf"))
      let vad = try Data(contentsOf: TestResources.url("third-party/tinyasr/tinyasr/models/silero_vad.onnx"))
      XCTAssertThrowsError(try TinyASRModels(asr: tzf.prefix(1000), vad: vad))
  }
  func testRussianClipIsHeardAsRussian() throws {
      // tinylid on ru.wav, restricted to ["en","ru"], gives ru the larger probability
      // a TinyASRStream("ru") fed ru.wav in 1 s pushes and then finish() returns JSON containing "commit"
  }
  func testTimings() throws {
      // prints: tinylid predict ms at 2, 10, 30 s of audio (ru.wav repeated), exact: false and exact: true;
      // tinyasr real-time factor on ru.wav (processing s / audio s). Asserts nothing about speed.
  }
  ```

  If `testTruncatedModelIsRejectedNotFatal` crashes the test process (a panic inside the library), stop and report it.
  That is a tinyasr/tinylid bug for the library's author, and stage 2's SHA-256 check exists because of it.

- [ ] **Step 6: Run it to make sure it fails**

  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`
  Expected: build FAIL, `cannot find 'TinyLIDModel' in scope`.

- [ ] **Step 7: Implement `TinyLIDModel` and `TinyASR.swift` over the C APIs**

  - `TinyLIDModel` frees its handle in `deinit`.
  - `TinyASRModels` and `TinyASRStream` copy the returned C string before the next call, since it is valid only until then.
  - `TinyASRStream` keeps its `TinyASRModels` alive.
  - `tinyasr_session_new` gets `langs` = the single language and `start_lang` = the same, with `clock` NULL.

  If `objc_library` won't build for the macOS host test, switch the C module to `cc_library` plus rules_swift's
  `swift_interop_hint` and note it in the wrapper's `CLAUDE.md`. If neither form links into a host `swift_test`, stop
  and report: Tasks 2–4 depend on host tests. For the model and clip paths, prefer the `env` + `$(rootpath …)` form of
  `third-party/widget-sandbox/BUILD`'s `WidgetSandboxIntlTests` over guessing the runfiles layout.

- [ ] **Step 8: Run the tests and make sure they pass; record the timings**

  - Run the Step 6 command with `--test_output=all`. Expected: 4 tests pass.
  - Run it again with `--test_env=INT8_DOT=0`, which forces tinyasr's slow path for devices without `dotprod`.
  - Copy both runs' printed timings into `third-party/tinyasr/CLAUDE.md` and `third-party/tinylid/CLAUDE.md`.
  - Each `CLAUDE.md` gets: what the library is, the pinned commit, the build flags and why, where the models are, the
    timings, and the rule "bump = re-run `ChatInputDictationEngineTests`".

- [ ] **Step 9: Commit**

  ```bash
  git add .gitmodules third-party/tinyasr third-party/tinylid submodules/TelegramUI/Components/Chat/ChatInputDictationEngine
  git commit -m "Dictation engine: add tinyasr and tinylid submodules, Bazel wrappers and Swift bindings"
  ```

---

### Task 2: Engine values: events, transcript, packs, labels, audio store, device capability

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/DictationTranscript.swift`,
  `TinyASREvents.swift`, `TinyASRTranscriptBuilder.swift`, `DictationLanguageLabel.swift`, `DictationAudioStore.swift`,
  `DictationDeviceCapability.swift`; extend `TinyASR.swift` (`TinyASRPack.pack(for:candidates:available:)`)
- Test: `…/ChatInputDictationEngine/Tests/EngineValuesTests.swift`

**Interfaces:**
- Consumes: Task 1's `TinyASRPack`.
- Produces:
  - `public struct DictationTranscript: Equatable { public var finalized: String; public var volatile: String; public init(finalized:volatile:); public var text: String }` (`text` = `finalized + volatile`).
  - `public struct TinyASRWord: Equatable { text: String; start: Double; end: Double }`.
  - `public enum TinyASREvent: Equatable { case commit([TinyASRWord]); case partial(open: [TinyASRWord], tail: [TinyASRWord]); case language(String); case endOfTurn(at: Double, probability: Double) }`, plus `static func parse(_ json: String) -> [TinyASREvent]`, where unknown types are skipped and malformed JSON gives `[]`.
  - `public struct TinyASRTranscriptBuilder { public init(); public mutating func apply(_ events: [TinyASREvent]) -> DictationTranscript }`.
  - `public static func TinyASRPack.pack(for language: String, candidates: [String], available: Set<TinyASRPack>) -> TinyASRPack?`.
  - `public enum DictationLanguageLabel { public static func label(forIdentifier identifier: String) -> String }`
    gives tinylid's label for a locale identifier: the language code, plus the few renames that tinylid's real label
    list requires. It needs no loaded model, so the session can map candidates before tinylid loads.
  - `public struct DictationAudioStore` (16 kHz). It has:
    - `init(capacitySeconds: Double)`;
    - `private(set) var startIndex: Int`, `endIndex: Int`, `droppedSampleCount: Int` (absolute sample indices);
    - `mutating func append(_ samples: [Float])`, `func samples(from: Int, to: Int) -> [Float]` (clamped to the kept range),
      and `mutating func discard(before: Int)`.
  - `public enum DictationDeviceCapability { public static var supportsTinyASR: Bool }` (`sysctlbyname("hw.optional.arm.FEAT_DotProd") == 1`).

- [ ] **Step 1: Write the failing tests**

  ```swift
  func testParsesEveryEventType() {
      let json = #"[{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.9}]},{"type":"partial","open":[{"text":"how","start":1.0,"end":1.2}],"tail":[{"text":"are","start":1.3,"end":1.4}]},{"type":"language","lang":"uk"},{"type":"eou","at":3.1,"p":0.93},{"type":"future"}]"#
      XCTAssertEqual(TinyASREvent.parse(json), [
          .commit([TinyASRWord(text: "Hello,", start: 0.52, end: 0.9)]),
          .partial(open: [TinyASRWord(text: "how", start: 1.0, end: 1.2)], tail: [TinyASRWord(text: "are", start: 1.3, end: 1.4)]),
          .language("uk"), .endOfTurn(at: 3.1, probability: 0.93)])
      XCTAssertEqual(TinyASREvent.parse("not json"), [])
  }
  func testBuilderAppendsCommitsAndReplacesPartials() {
      var b = TinyASRTranscriptBuilder()
      XCTAssertEqual(b.apply([.partial(open: [w("Hello")], tail: [])]), DictationTranscript(finalized: "", volatile: "Hello"))
      XCTAssertEqual(b.apply([.commit([w("Hello,"), w("world.")]), .partial(open: [], tail: [w("How")])]),
                     DictationTranscript(finalized: "Hello, world.", volatile: " How"))
      XCTAssertEqual(b.apply([.commit([w("How"), w("are")]), .partial(open: [], tail: [])]),
                     DictationTranscript(finalized: "Hello, world. How are", volatile: ""))
  }
  func testPackForLanguage() {
      XCTAssertEqual(TinyASRPack.pack(for: "ru", candidates: ["en","ru"], available: Set(TinyASRPack.allCases)), .enRuUk)
      XCTAssertEqual(TinyASRPack.pack(for: "pt", candidates: ["pt"], available: []), .enEsItPt)          // download case: still named
      XCTAssertEqual(TinyASRPack.pack(for: "en", candidates: ["en","es","it"], available: Set(TinyASRPack.allCases)), .enEsItPt)
      XCTAssertEqual(TinyASRPack.pack(for: "en", candidates: ["en","de"], available: Set(TinyASRPack.allCases)), .enRuUk) // tie
      XCTAssertEqual(TinyASRPack.pack(for: "en", candidates: ["en","ru"], available: [.enEsItPt]), .enEsItPt)          // on the phone wins
      XCTAssertNil(TinyASRPack.pack(for: "de", candidates: ["de"], available: Set(TinyASRPack.allCases)))
  }
  func testLabels() throws {
      XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "ru_RU"), "ru")
      XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "zh-Hans-CN"), "zh")
      // every mapped label is one tinylid really has
      let lid = TinyLIDModel(data: try Data(contentsOf: TestResources.url("third-party/tinylid/tinylid/tinylid.bin")))!
      for identifier in ["en-US","ru_RU","uk-UA","es-ES","it-IT","pt-BR","nb-NO","zh-Hans-CN","de-DE","be-BY"] {
          XCTAssertTrue(lid.languages.contains(DictationLanguageLabel.label(forIdentifier: identifier)), identifier)
      }
  }
  func testAudioStoreCapsAndDiscards() {
      var s = DictationAudioStore(capacitySeconds: 1.0)
      s.append([Float](repeating: 0.1, count: 24000))
      XCTAssertEqual(s.startIndex, 8000); XCTAssertEqual(s.endIndex, 24000); XCTAssertEqual(s.droppedSampleCount, 8000)
      XCTAssertEqual(s.samples(from: 0, to: 9000).count, 1000)
      s.discard(before: 20000); XCTAssertEqual(s.startIndex, 20000)
  }
  func testHostSupportsTinyASR() { XCTAssertTrue(DictationDeviceCapability.supportsTinyASR) } // arm64 Mac
  ```

  (`w(_:)` is a test helper that makes a `TinyASRWord` with zero times.) If an identifier's language code isn't one
  of tinylid's labels (Norwegian is the likely one), add a rename to the mapping. Don't drop the identifier from the
  test.

- [ ] **Step 2: Run them to make sure they fail**

  Run the Task 1 Step 6 command. Expected: build FAIL on the missing types.

- [ ] **Step 3: Implement the types**

  - `TinyASREvent.parse` uses `JSONSerialization`.
  - The builder joins words with single spaces and prefixes `volatile` with a space when `finalized` is non-empty.
  - The pack rule, from the spec: ru/uk → `enRuUk`; es/it/pt → `enEsItPt`; en → an available pack first (when both or
    neither is available, the pack covering more of the candidates wins, `enRuUk` on a tie); any other language → nil.
  - The label: the language code (`ChatInputDictationLanguages.languageCode`'s rule, reimplemented here since the
    engine can't depend on the app module), plus the renames `testLabels` shows are needed.
  - The store keeps one `[Float]` with an offset, compacting the way `ChatInputDictationRecordingTap` does.

- [ ] **Step 4: Run the tests and make sure they pass**

  Expected: all `EngineValuesTests` and `TinyLibrariesTests` pass.

- [ ] **Step 5: Commit**

  `git add submodules/TelegramUI/Components/Chat/ChatInputDictationEngine && git commit -m "Dictation engine: tinyasr events, transcript, packs, labels, audio store"`

---

### Task 3: The language choice, and tinylid on our candidates

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/DictationLanguageChoice.swift`
- Test: `…/ChatInputDictationEngine/Tests/DictationLanguageChoiceTests.swift`, `…/Tests/CandidateAccuracyMeasurement.swift`

**Interfaces:**
- Produces:
  - `public struct DictationLanguageChoice`. Its parts:
    - `public struct Parameters`, with fields `firstPickWindow`, `firstPickShare`, `longestWait`, `recheckInterval`,
      `switchShare`, `switchConsecutiveChecks`, `finalAfter`, `unsupportedScore`, `unsupportedCandidatesBelow` and
      `unsupportedEarliest`, and `static let default` set to the Global Constraints values;
    - `init(candidates: [String], servedLanguages: Set<String>, parameters: Parameters = .default)`, where `candidates`
      are tinylid labels in priority order and the first is the leader;
    - `private(set) var language: String?`, already set at init when there is exactly one candidate;
    - `private(set) var isFinal: Bool`;
    - `func nextCheck() -> Double?`, the speech seconds of the next check, nil once final;
    - `mutating func update(speechSeconds: Double, scores: [String: Double]) -> DictationLanguageDecision`;
    - `mutating func audioEnded(speechSeconds: Double, scores: [String: Double]?) -> DictationLanguageDecision`.
  - `public enum DictationLanguageDecision: Equatable { case none, pick(String), switchTo(String), final, unsupported(String) }`.
  - The definitions:
    - *share* = a candidate's score ÷ the sum of the candidates' scores;
    - *candidates' combined probability* = the sum of the candidates' raw scores;
    - `nospeech` as the top raw score makes a check count as unsure.

- [ ] **Step 1: Write the failing tests** (candidates `["en","ru"]`, served `["en","ru","uk","es","it","pt","de"]`
  unless stated)

  ```swift
  func testFirstPickAtWindow()          // update(2.0, ["ru":0.8,"en":0.1]) == .pick("ru"); language == "ru"
  func testUnsureWaitsThenFallsBackToLeader() // 2.0 and 3.0 with ["ru":0.5,"en":0.4] == .none; 4.0 same == .pick("en")
  func testNoSpeechDoesNotPickUntilLongestWait() // ["nospeech":0.9,"ru":0.08] at 2.0, 3.0 == .none; at 4.0 == .pick("en")
  func testSingleCandidateIsChosenAtInit() // candidates ["ru"]: language == "ru"; update(2.0, ["ru":0.9]) == .none
  func testSwitchNeedsTwoConsecutiveSureChecks() // pick en at 2.0; 3.0 ["ru":0.95,"en":0.04] == .none; 4.0 same == .switchTo("ru")
  func testSwitchCounterResets() // after pick en: 3.0 ru .95 → .none; 4.0 ["ru":0.6,"en":0.4] → .none; 5.0 ru .95 → .none; 6.0 ru .95 → .switchTo("ru")
  func testBelowSwitchShareNeverSwitches() // after pick en: ["ru":0.85,"en":0.15] at 3...10 → always .none
  func testFinalAtThirtySeconds() // after a pick: update(30.0, …) == .final; isFinal; nextCheck() == nil; update(31.0, …) == .none
  func testNextCheckCadence() // nextCheck() == 2.0 at start; after update(2.0, unsure) == 3.0; after a pick at 2.0 == 3.0
  func testUnsupportedStopsOnlyWhenCandidatesAreFarOffAfterThreeSeconds() {
      // update(2.0, ["uz":0.9,"ru":0.05,"en":0.03]) != .unsupported (too early; ru share 0.625 < 0.75 → .none)
      // update(3.0, ["uz":0.9,"ru":0.05,"en":0.03]) == .unsupported("uz")   (0.08 < 0.1)
      // fresh choice: update(3.0, ["be":0.7,"ru":0.25,"en":0.02]) != .unsupported   (be < 0.8, and 0.27 ≥ 0.1)
      // fresh choice: update(3.0, ["de":0.9,"ru":0.05]) != .unsupported            (de is served)
  }
  func testAudioEndedBeforePick() // audioEnded(1.2, ["ru":0.8,"en":0.1]) == .pick("ru"); fresh: audioEnded(1.2, nil) == .pick("en")
  ```

- [ ] **Step 2: Run them to make sure they fail**

  Expected: build FAIL, `cannot find 'DictationLanguageChoice'`.

- [ ] **Step 3: Implement `DictationLanguageChoice`**

  The unsupported check runs before the pick logic at every check.

- [ ] **Step 4: Run them to make sure they pass**

- [ ] **Step 5: Measure tinylid on our candidates**

  `CandidateAccuracyMeasurement.testMeasure` runs only when `TINYLID_MEASURE_DIR` is set. Otherwise it returns
  immediately via `XCTSkip`.
  - **Data:** per-language folders `en`, `ru`, `uk`, `be` of 16 kHz WAVs. Fetch the FLEURS dev splits:
    `https://huggingface.co/datasets/google/fleurs/resolve/main/data/{en_us,ru_ru,uk_ua,be_by}/audio/dev.tar.gz`. Put
    them in the session scratchpad, not the repo, and take at most 300 clips per language. If the dataset is gated or
    the URL has moved, report it and stop this step.
  - **Window:** onset is found with the Global Constraints detector.
  - **What it prints:**
    - accuracy restricted to (en, ru) and to (ru, uk) at 1, 2 and 3 s from onset;
    - the same at confidence share ≥ 0.75 (coverage and errors);
    - for ru clips, unrestricted: the share whose top label is `be`, and the distribution of the candidates' combined
      probability when it is.

  Run: `… test :ChatInputDictationEngineTests --test_filter=CandidateAccuracyMeasurement --test_env=TINYLID_MEASURE_DIR=<dir> --test_output=all`.
  Record the table in a new `…/ChatInputDictationEngine/CLAUDE.md` (under "Measurements").

  Then the floor: if more than 1% of ru clips would hit the unsupported stop (top `be` ≥ 0.8 with candidates' combined
  probability < 0.1), lower `unsupportedCandidatesBelow` until fewer than 1% would. Update the default, the
  `testUnsupported…` values and the spec's tunables table to match, and say so in the commit message.

- [ ] **Step 6: Commit**

  `git add …/ChatInputDictationEngine docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md && git commit -m "Dictation engine: language choice; tinylid measured on en/ru, ru/uk, ru→be"`

---

### Task 4: Model store, tinyasr recognizer, tinylid identifier, and the coordinator

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/DictationModelStore.swift`, `DictationRecognizing.swift`,
  `TinyASRRecognizer.swift`, `TinyLIDIdentifier.swift`, `DictationCoordinator.swift`
- Test: `…/ChatInputDictationEngine/Tests/DictationCoordinatorTests.swift` (fakes),
  `…/Tests/DictationModelStoreTests.swift`, `…/Tests/DictationReplayTests.swift` (real models)

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces:
  - `public final class DictationModelStore`. Its parts:
    - `public struct Locations { var languageIdentifier: URL?; var voiceActivity: URL?; var packs: [TinyASRPack: URL] }`;
    - `init(locations: Locations, log: ((String) -> Void)? = nil)`;
    - `var isLanguageIdentifierAvailable: Bool` and `var availablePacks: Set<TinyASRPack>`, from files that exist;
    - `func languageIdentifier(completion: @escaping (TinyLIDModel?) -> Void)` and
      `func recognizerModels(_ pack: TinyASRPack, completion: @escaping (TinyASRModels?) -> Void)`. Both load once, on
      the store's own queue, call `completion` on that queue and log the file and the ms;
    - `func releaseLoadedModels()`;
    - `var loadedPacks: Set<TinyASRPack>`, for tests. **At most one pack stays loaded**: loading another pack releases
      the first one's cached instance (live streams keep their own reference).
  - `public enum DictationFailure: Equatable { case unsupportedLanguage(String), speechDenied, unavailable, generic }`.
  - `public struct DictationRecognizerCallbacks { let queue: DispatchQueue; let update: (DictationTranscript) -> Void; let completed: () -> Void; let failed: () -> Void }`. The recognizer calls them on `queue`.
  - `public protocol DictationRecognizing: AnyObject { var language: String { get }; func append(_ samples: [Float]); func finish(); func cancel() }`. All calls arrive on the coordinator's queue.
  - `public typealias DictationRecognizerMaker = (_ language: String, _ callbacks: DictationRecognizerCallbacks, _ completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) -> Void`.
    The completion may be called on any queue.
  - `public protocol DictationLanguageIdentifying { func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void) }`.
  - `public final class TinyLIDIdentifier: DictationLanguageIdentifying`, with `init(store: DictationModelStore)`. It runs
    on its own serial queue and passes nil when the model is unavailable.
  - `public final class TinyASRRecognizer: DictationRecognizing` — `static func make(language: String, candidates: [String], store: DictationModelStore, callbacks: DictationRecognizerCallbacks, completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void)`.
    It runs its `TinyASRStream` on a private serial queue, pushing samples in ≤ 1 s pieces. `eou` events go only to the log.
  - `public final class DictationCoordinator`. Its parts:
    - `public struct Configuration { var candidates: [String]; var servedLanguages: Set<String>; var choice: DictationLanguageChoice.Parameters = .default; var onsetLevelDecibels: Float = -40; var onsetLeadIn: Double = 0.2; var waitingCapacitySeconds: Double = 150; var noAnswerTimeout: Double = 2.5 }`;
    - `init(configuration: Configuration, identifier: DictationLanguageIdentifying, makeRecognizer: @escaping DictationRecognizerMaker, queue: DispatchQueue)`;
    - callbacks, all on `queue`: `transcriptUpdated: ((DictationTranscript) -> Void)?`, `languageChosen: ((String) -> Void)?`,
      `recognizerStarted: (() -> Void)?`, `finished: ((DictationTranscript) -> Void)?`, `failed: ((DictationFailure) -> Void)?`
      and `log: ((String) -> Void)?`;
    - `private(set) var language: String?`, plus, for tests, `var keptSampleCount: Int` and
      `private(set) var isIdentifying: Bool`;
    - methods, all called on `queue`: `append(_ samples: [Float])`, `finish()`, `cancel()`.

- **Behaviour (the spec's flow), in short:**
  - Everything appended is stored. Onset is the first 100 ms frame at or above `onsetLevelDecibels`, minus the lead-in.
  - At most one check is in flight. When a check comes due (speech heard ≥ `choice.nextCheck()`), it identifies the
    **longest window available**: `[onset, onset + min(speech heard, 30 s)]`. The choice is updated with that length.
    Checks that came due while one was in flight collapse into the next one.
  - On `.pick` / `.switchTo`: cancel the current recognizer, bump a generation counter (completions of older
    generations are ignored), then make the new one and feed it `store.samples(from: store.startIndex, to: end)` and
    the live audio after that.
  - After a switch, the new recognizer's updates are held until it has been given all the kept audio **and** has
    produced an update. Only then does the transcript replace the old text.
  - On `.final`, discard everything the recognizer has already been given.
  - `finish()`: at most one more check runs, on all the speech, if one is due or no pick exists yet. Without a pick,
    `audioEnded` decides (exact false, nil scores when there was no onset). Then the language is final, the recognizer
    gets the rest of the audio and is finished, and the no-answer timer starts.
  - A recognizer that fails with a non-empty transcript finishes with that transcript; one with nothing written fails
    with `.generic`.
  - Log lines (one per event): candidates; onset at s; every check (window s, candidate shares, top non-candidate, ms);
    pick, switch (from → to at s), final; recognizer start, cancel, and catch-up ms; samples dropped by the cap; the
    final language and text length; and, from `TinyASRRecognizer` at finish, its real-time factor (processing s ÷
    audio s) and whether tinyasr is on its `dotprod` path, as `DictationDeviceCapability` sees it.

- [ ] **Step 1: Write the failing fake-driven tests (`DictationCoordinatorTests`)**

  - **Fakes:**
    - `FakeIdentifier` returns scripted scores keyed by window length (rounded to 0.1 s) and records each window's sample count.
    - `FakeRecognizer` records the total appended, `finish`/`cancel` calls, and lets the test emit updates, completion
      or failure.
    - The maker can complete immediately or after a `DispatchQueue.asyncAfter` delay.
  - **Audio:** "loud" is a 440 Hz sine at −20 dBFS; "silence" is −60 dBFS noise. Fed in 100 ms chunks.
  - **Timing:** tests set `noAnswerTimeout = 0.2` and wait with `XCTestExpectation` (timeout 5 s).

  ```swift
  func testNoRecognizerBeforePickThenAllKeptAudioIsFed()      // 3 s loud; ru sure at 2.0 → maker("ru") once; recognizer got 48000 samples
  func testOverdueChecksCollapseIntoOne()                     // 8 s loud appended in one call → exactly one identify, window ≈ 8 s (−lead-in); then the next at 9 s
  func testSwitchCancelsAndRefeedsFromStart()                 // en sure at 2.0; ru sure at 3.0 and 4.0 → maker en, then ru; en cancelled; ru got all samples from 0
  func testOldTextStaysUntilNewRecognizerCaughtUp()            // after the switch, en's last transcript stays until ru emits after catch-up; then ru's replaces it
  func testWaitingForModelKeepsAudio()                         // maker delays 0.5 s while 2 s more arrive → recognizer gets every sample
  func testWaitingCapDropsOldestAndLogs()                       // waitingCapacitySeconds = 1; 3 s during the wait → recognizer gets 16000; log contains "dropped"
  func testStopWhileWaitingForModelTranscribesEverything()      // finish() before the maker completes → recognizer gets all audio, then finish(); finished fires after its completion
  func testFinishBeforePickDecidesFromAvailableAudio()          // 1.2 s loud then finish() → identify(window ≈ 1.2 s, exact false) → pick → finished
  func testSilenceNeverIdentifiesAndFinishPicksLeader()         // 3 s silence → identify never called; finish() → maker("en")
  func testUnsupportedStops()                                   // uz 0.9 at 3.0 → failed(.unsupportedLanguage("uz")); recognizer cancelled
  func testSingleCandidateStartsAtOnce()                        // candidates ["ru"] → maker("ru") on the first append
  func testFinalReleasesKeptAudio()                             // finalAfter = 3 in config; after .final keptSampleCount == 0 and identify not called again
  func testNoAnswerTimeoutStartsAfterAllAudioGiven()            // recognizer never completes → finished fires ~0.2 s after its finish(), not before
  func testRecognizerFailureAfterTextFinishesWithText()         // recognizer emits "привет", then fails → finished(text "привет"), no failed
  func testRecognizerUnavailableFails()                         // maker → .failure(.unavailable) → failed(.unavailable)
  ```

- [ ] **Step 2: Write the failing model-store and replay tests**

  ```swift
  func testStoreKeepsOnePackLoaded()   // recognizerModels(.enRuUk), then (.enEsItPt) → loadedPacks == [.enEsItPt]
  func testStoreWithoutFiles()         // Locations() → isLanguageIdentifierAvailable false, availablePacks empty, completions get nil
  ```

  `DictationReplayTests` uses the real models, with `TinyLIDIdentifier` and a maker that calls `TinyASRRecognizer.make`.
  Each test feeds its clip in 100 ms chunks **paced on the checks**: after each chunk it waits until `isIdentifying`
  is false, as live audio would allow. Then it calls `finish()` and waits up to 60 s for `finished`:

  ```swift
  func testRussianClip()                 // candidates ["en","ru"] → languageChosen ["ru"]; text ≥ 5 words, ≥ 80% Cyrillic letters
  func testEnglishClip()                 // candidates ["ru","en"] → languageChosen ["en"] (a pick, not the leader); ≥ 80% Latin letters
  func testEnglishThenRussianSwitches()  // en-short.wav + 0.3 s silence + ru-long.wav, candidates ["en","ru"] → languageChosen ["en","ru"]; final text ≥ 80% Cyrillic
  ```

  If `testEnglishThenRussianSwitches` fails because tinylid's printed scores never reach the switch threshold, stop and
  report the scores. Don't loosen the thresholds or the clip to make it pass; the thresholds are tunables to be
  decided with the user.

- [ ] **Step 3: Run them to make sure they fail** (Expected: build FAIL on the missing types.)

- [ ] **Step 4: Implement the store, the recognizer, the identifier and the coordinator**

  The coordinator holds the `DictationLanguageChoice` and the `DictationAudioStore`. It is a plain class confined to
  `queue`; it doesn't lock, and any work hops back to `queue`.

- [ ] **Step 5: Run all engine tests and make sure they pass**

  Run: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`.
  Then run the replay tests 5 times (`--runs_per_test=5 --test_filter=DictationReplayTests`). Expected: 5/5.

- [ ] **Step 6: Commit**

  `git add …/ChatInputDictationEngine && git commit -m "Dictation engine: coordinator, tinyasr recognizer, tinylid identifier, model store"`

---

### Task 5: The app session on the coordinator; the race and the ECAPA model go

**Files:**
- Modify: `…/ChatInputDictation/BUILD`. Add deps `//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine`.
  Remove `//third-party/ZipArchive`. Add `config_setting(name = "debug", values = {"compilation_mode": "dbg"})`, an
  `apple_resource_bundle` `ChatInputDictationModelsBundle` (resources = `//third-party/tinyasr:models` +
  `//third-party/tinylid:model`, with an Info.plist like the Metal bundle's), and
  `data = [":ChatInputDictationMetalSourcesBundle"] + select({":debug": [":ChatInputDictationModelsBundle"], "//conditions:default": []})`.
- Create: `…/ChatInputDictation/Sources/ChatInputDictationModels.swift`, `ChatInputDictationAudioSource.swift`,
  `ChatInputDictationAppleRecognizers.swift` (`SpeechFrameworkRecognizer` and `AnalyzerRecognizer` moved out of the
  session file and adapted to `DictationRecognizing`)
- Modify: `…/ChatInputDictation/Sources/ChatInputDictationSession.swift` (rewritten around the coordinator),
  `ChatInputDictationLanguages.swift` (remove `ChatInputDictationLanguageRace` and `ChatInputDictationLanguageEvidence`; add the union),
  `ChatInputDictationRecordingTap.swift` (conform to the protocol)
- Delete: `…/ChatInputDictation/Sources/ChatInputDictationLanguageIdentification.swift`,
  `…/ChatInputDictation/Tests/ChatInputDictationLanguageIdentificationTests.swift`
- Modify: `…/ChatInputDictation/Tests/ChatInputDictationLanguagesTests.swift`
- Modify, only as far as compiling needs:
  - `ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift`: the `debugResult` block goes;
    `prepareLanguageModel` calls `ChatInputDictationModels.prepare(leadingLanguage: panel.dictationLanguageUsage?.lastDictationLanguage)`;
    `.systemTranscribedLanguages` becomes `.transcribedLanguages` at its 2 sites.
  - `ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift:2059`: `isDownloaded` becomes
    `ChatInputDictationModels.isLanguageIdentificationAvailable`.
  - `submodules/DebugSettingsUI/Sources/DebugController.swift:1377`: remove the
    `ChatInputDictationLanguageIdentification.removeDownloadedModel()` line (stage 2 adds its replacement).

**Interfaces:**
- Consumes: Task 4's `DictationCoordinator`, `DictationModelStore`, `TinyASRRecognizer`, `TinyLIDIdentifier`,
  `DictationRecognizing`, and Task 2's `DictationDeviceCapability` and `DictationLanguageLabel`.
- Produces:
  - `public protocol ChatInputDictationAudioSource: AnyObject { func attach(_ consumer: @escaping (AVAudioPCMBuffer, Bool) -> Void); func stopListening(); func detach(completion: (() -> Void)?) }`. `ChatInputDictationRecordingTap` conforms.
  - `ChatInputDictationSession.init(audio: ChatInputDictationAudioSource, languages: ChatInputDictationLanguages)` keeps
    the public callbacks, `start()`, `stop()`, `cancel()` and `language`. `public typealias Transcript = DictationTranscript`.
    `Failure` is unchanged. `language` returns the candidate's **locale identifier** (e.g. `ru-RU`) for the chosen
    label, so `recordDictationLanguage` keeps its region.
  - `public enum ChatInputDictationModels`. Its parts:
    - `static let killswitchKey = "ios_killswitch_disable_dictation"`;
    - `static let store: DictationModelStore`, with locations in `ChatInputDictationModelsBundle` (found through
      `Bundle(for:)` as `ChatInputDictationGlowView` finds its Metal bundle). In release builds every location is nil;
    - `static var isLanguageIdentificationAvailable: Bool`;
    - `static func prepare(leadingLanguage: String?)`, which preloads tinylid and the leading language's pack when
      that is a tinyasr language;
    - `static func dictationEnded()`, which releases the models after 60 s idle. A memory warning releases them at once.
  - `ChatInputDictationLanguages`:
    - `static let tinyASRLanguages = ["en","ru","uk","es","it","pt"]`;
    - `static func transcribedLanguages(system: [String], supportsTinyASR: Bool) -> [String]` returns the system locales
      whose language isn't one of the six, followed by the six when `supportsTinyASR` (the six are never Apple's);
    - `static var transcribedLanguages: [String]`, the live value;
    - `isOffered` loses its "app language is en" shortcut (English is offered only when transcribed);
    - `candidates` falls back to `Locale.current` only when that language is transcribed.

- [ ] **Step 1: Update `ChatInputDictationLanguagesTests` (failing)**

  ```swift
  func testTinyASRLanguagesAreNeverApples() {
      XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU","de-DE","en-US"], supportsTinyASR: false), ["de-DE"])
      XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU","de-DE"], supportsTinyASR: true), ["de-DE","en","ru","uk","es","it","pt"])
  }
  func testEnglishOfferedOnlyWhenTranscribed() {
      XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: ["de-DE"]))
      XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: ["en"]))
  }
  func testNoFallbackToAnUntranscribedCurrentLocale() {
      // nothing the person uses is transcribed: no candidates at all (never Locale.current's language behind the rules' back)
      let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: "uz", keyboards: ["uz-UZ"], transcribedLanguages: ["de-DE"])
      XCTAssertTrue(languages.locales.allSatisfy { ChatInputDictationLanguages.isSameLanguage($0.identifier, "de-DE") })
  }
  ```

  Delete the `ChatInputDictationLanguageRace` tests and fix the existing `isOffered` test lines that relied on the
  shortcut (`isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: [])` now expects false).

- [ ] **Step 2: Run them to make sure they fail**

  Run: `MAKE_BUILD`, with `build` replaced by `test` and `--target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests` added, which is the root `CLAUDE.md` test form.
  Expected: FAIL to compile (`transcribedLanguages(system:supportsTinyASR:)` missing).

- [ ] **Step 3: Implement the session adapter, the models, and the languages changes**

  - **The maker:** a label in `tinyASRLanguages` → `TinyASRRecognizer.make(... store: ChatInputDictationModels.store)`.
    Anything else → Apple, for the candidate's locale: `AnalyzerRecognizer` on iOS 26+ when its assets are installed,
    else `SpeechFrameworkRecognizer`.
  - **Speech permission:** requested in `start()` only if some candidate label isn't a tinyasr language. The Apple maker
    returns `.failure(.speechDenied)` when it wasn't granted.
  - **Audio:** the session attaches one consumer to the audio source. Each buffer becomes `[Float]` and is sent, through
    the main queue, to `coordinator.append` (the coordinator's queue is main). The level meter stays as it is.
  - **Callbacks:** the coordinator's map onto the session's (`recognizerStarted` → `started`).
  - **Teardown:** `stop()` detaches the source and then calls `coordinator.finish()`; `cancel()` and `deinit` cancel.
    Call `ChatInputDictationModels.dictationEnded()` when finished, failed or cancelled.
  - **Logs:** the coordinator's `log` and the store's go to `dictationLog`.
  - **Labels:** the coordinator's `candidates` are `DictationLanguageLabel.label(forIdentifier:)` of the candidate
    locales, de-duplicated in order. Its `servedLanguages` are the labels of `ChatInputDictationLanguages.transcribedLanguages`.
  - **Removed:** delete `LanguageRaceRecognizer`, `DictationRecognizerHandlers.heard` and `unsupportedLanguage`, the old
    file, and its imports of CoreML and ZipArchive.
  - **No candidates** (possible now that `candidates` no longer falls back to an untranscribed `Locale.current`): the
    session fails `.unavailable` in `start()`.

- [ ] **Step 4: Run the tests and the full build**

  - Run the Step 2 test command. Expected: `ChatInputDictationTests` passes, and its log shows tests started.
  - Run `MAKE_BUILD --continueOnError`. Expected: exit 0, and
    `git grep -n "ChatInputDictationLanguageIdentification\|LanguageRaceRecognizer\|systemTranscribedLanguages" -- submodules`
    finds nothing outside `ChatInputDictationLanguages.swift`.

- [ ] **Step 5: Commit**

  ```bash
  git add submodules/TelegramUI/Components/Chat/ChatInputDictation submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift submodules/DebugSettingsUI/Sources/DebugController.swift
  git commit -m "Dictation: run on the engine coordinator; tinyasr for en/ru/uk/es/it/pt; remove the race and the ECAPA model"
  ```

---

### Task 6: Killswitch, the replay hook, and the simulator check

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift`:
  `canDictate` checks the killswitch, and `dictateRequested` gets the replay hook.
- Modify: `…/ChatInputDictation/Sources/ChatInputDictationAudioSource.swift` (add `ChatInputDictationClipAudioSource`)

**Interfaces:**
- Consumes: Task 5's `ChatInputDictationModels`, `ChatInputDictationAudioSource` and `ChatInputDictationLanguages.transcribedLanguages`.
- Produces:
  - `final class ChatInputDictationClipAudioSource: ChatInputDictationAudioSource` (`#if DEBUG`), with `init?(url: URL)`
    for a 16 kHz mono WAV. Once attached, it delivers 100 ms Float32 buffers in real time (`isLive` true) until the end
    of the file.
  - In `dictateRequested`, under `#if DEBUG`: when `ProcessInfo.processInfo.environment["TG_DICTATION_REPLAY_CLIP"]` is
    a readable path, the session uses the clip source instead of the tap. The recording still runs as before.
    `TG_DICTATION_CANDIDATES` (comma-separated locale identifiers, e.g. `de-DE,ru-RU`), when set, replaces the candidate
    list.

- [ ] **Step 1: Add the killswitch check and the replay hook**

  `canDictate` returns false when
  `panel.context?.getAppConfigValue(ChatInputDictationModels.killswitchKey) != nil`. That follows
  `AccountContext.usesMediaPickerGridV2`.

- [ ] **Step 2: Full debug build**

  Run: `MAKE_BUILD`. Expected: exit 0.

- [ ] **Step 3: Check the models are in the debug app**

  Run: `unzip -l bazel-bin/Telegram/Telegram.ipa | grep -E "en-ru-uk.tzf|en-es-it-pt.tzf|silero_vad.onnx|tinylid.bin"`.
  Expected: 4 lines, all inside `ChatInputDictationModelsBundle.bundle`.

- [ ] **Step 4: Simulator check, recorded**

  - **Simulator:** ask the user which simulator you may install on (the memory note *No sim install*). Install by the
    whole-`.app` copy in the root `CLAUDE.md`, and check the md5 of `TelegramUIFramework` against the `.ipa`'s.
  - **Clip:** copy `Tests/Clips/en-short.wav` + `ru-long.wav`, concatenated as in Task 4, into the app's data container
    `tmp/`. Launch with `SIMCTL_CHILD_TG_DICTATION_REPLAY_CLIP=<that path> xcrun simctl launch …`.
  - **Recording:** in a private chat, start a voice recording, lock it, and tap its round button to dictate. Drive this
    with the XcodeBuildMCP tools, or hand it to the user if they are absent. While it runs, record with
    `xcrun simctl io <udid> recordVideo`.
  - **What to check:** follow `AGENTS.md` "Visual features and animations" (`tools/animation_sheet.py`). The frames
    must show English words, then Russian words replacing them in place, with no empty field in between. The
    `[Dictation]` log must show the pick en, the switch to ru and the catch-up ms.
  - **Done:** attach the frame sheet path and the log excerpt to the task's report.
  - **Apple's path:** replay `de.wav` with `TG_DICTATION_CANDIDATES=de-DE,ru-RU`. Expected in the log: the pick de,
    Apple's recognizer started (`SpeechAnalyzer` or `SFSpeechRecognizer`) and given the kept audio, and German text in
    the field. If the simulator can't run Apple's recognizer (no assets, no permission), record that in the report.
    Task 7's hand-over then adds this run to the user's device check.

- [ ] **Step 5: Commit**

  ```bash
  git add submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationAudioSource.swift
  git commit -m "Dictation: remote killswitch; debug replay of a clip"
  ```

---

### Task 7: Guides, and proof that release builds carry no models

**Files:**
- Modify: `CLAUDE.md`:
  - add the `ChatInputDictationEngineTests` label to the host `swift_test` list;
  - add a "Dictation engine" line under "Subsystem guides" pointing at the engine's `CLAUDE.md` and the two wrappers.
- Modify: `…/ChatInputDictationEngine/CLAUDE.md`:
  - the flow in ten lines;
  - the tunables with their measured basis;
  - "models are embedded only under `compilation_mode = dbg`, temporary until stage 2";
  - the `@languageid` 10-post constraint from the spec;
  - "Apple is never used for the six";
  - the provisional `dotprod` gate, and the Task 1 slow-path timing it rests on (to re-measure on a real pre-A13 phone).

- [ ] **Step 1: Write the guides**

- [ ] **Step 2: Release build, once**

  Run `MAKE_BUILD` with `--configuration=release_sim_arm64`, which takes 15–25 min. Then
  `unzip -l bazel-bin/Telegram/Telegram.ipa | grep -cE "\.tzf|tinylid\.bin|silero_vad"`.
  Expected: build exit 0 and count `0`. This also exercises the release link of the two Rust archives.

- [ ] **Step 3: Device debug build**

  Run `MAKE_BUILD` with `--configuration=debug_arm64`. Expected: exit 0, and the `.ipa` holds the 4 model files (the
  Task 6 Step 3 check). This is the build the user installs. Nothing before it compiles the Rust archives for the
  device target.

- [ ] **Step 4: Commit, then hand over for the user's device check**

  `git add CLAUDE.md submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md && git commit -m "Dictation engine: guides"`.

  The user's acceptance step:
  - install the Step 3 build on their phone (installs need their approval) and launch it with
    `xcrun devicectl device process launch --console …`;
  - dictate in Russian, in English, and switching mid-dictation (plus the German run, if Task 6 couldn't do it in the
    simulator);
  - read the `[Dictation]` lines. Compare tinyasr's logged real-time factor and `dotprod` path with Task 1's host
    numbers, fast and slow.
