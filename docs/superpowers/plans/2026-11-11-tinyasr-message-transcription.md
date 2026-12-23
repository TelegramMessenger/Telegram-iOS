# On-device voice and video message transcription with tinyasr, Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When enabled by a debug setting or an app-config flag, Transcribe on a voice or video message runs on the
device:
- Silero VAD finds the speech, and tinylid decides the language;
- tinyasr writes it if the language is one of its six;
- everything else goes to the server as today.

**Architecture:** the testable parts go into the Foundation-only engine module `ChatInputDictationEngine`, so host tests
with the real models cover them without linking `AccountContext`, which app unit tests can't link:
- the whole-file tinyasr wrapper;
- the local/server rule;
- an AVFoundation decoder;
- the transcriber;
- the one-at-a-time scheduler;
- the enable decision.

A thin app module, `ChatMessageLocalTranscription`, wires them to `AccountContext`: it fetches the file, converts Opus,
stores the text and falls back to the server. The voice and video message nodes call it.

**Tech Stack:** Swift; AVFoundation (`AVAssetReader`); tinyasr's whole-file C API (`tinyasr_file_*`); XCTest host
`swift_test`.

**Spec:** `docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md` (approved). It builds on the
dictation engine: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`.

## Deviations from the spec (decided while planning; reviewers should not flag these)

- **The queue's logic is a generic scheduler in the engine** (`MessageTranscriptionScheduler<Key>`), and the app module
  instantiates it with message ids. App-side unit tests can't link `AccountContext` (the memory note
  `project_ios_unit_test_dep_link_ceiling`), so the logic must not depend on it.
- **The decoder lives in the engine.** It reads anything AVFoundation reads (`.m4a`, `.mp4`, `.wav`), so host tests run
  it. Voice messages are first converted from Opus with the existing `convertOpusToAAC` in the app module.
- **The requester learns the outcome when the job ends** (`.local`, `.server` or `.cancelled`), not when the route is
  decided. The node needs it only for the non-Premium tooltip after a server transcription.
- **A memory warning cancels the running job and the queue goes on with the next one.** The spec says only that the
  running job is cancelled.

## Global Constraints

- **Branch rules:** worktree `.claude/worktrees/tinyasr-dictation`, branch `feature/tinyasr-dictation`.
  - Never merge and never push.
  - Commit with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Stage files by path only.
  - No `git` or `source` in compound shell commands. Run Make.py through the scratchpad's `make.sh`.
- **Postbox refactor rules** (root `CLAUDE.md`): no new `import Postbox`, and no `.postbox` access in a new file;
  `PostboxImportCheck` fails the build otherwise. Use `context.engine.*` (`engine.resources.fetch`, `.data(id:)`,
  `engine.messages.storeLocallyTranscribedAudio`, `.transcribeAudio(messageId:)`).
- **Swift:** `-warnings-as-errors`. A local `let` closure with `[weak x]` that captures a mutable local uses a strong
  capture instead (the Swift 6.4 miscompile).
- **Never on the main thread:** decoding, VAD, tinylid and tinyasr. The scheduler's callbacks arrive on the queue it is
  given; the app's is the main queue.
- **Values:**

  | What | Value |
  |---|---|
  | Language window | the first 30 s of joined speech (`DictationSpeechActivity` rules) |
  | Local when | the six together have ≥ 0.5 of tinylid's probability (start value; Task 3 may change it) |
  | Longest message on the device | 300 s; longer goes to the server |
  | App-config flag | `ios_tinyasr_transcription` (Bool true, a non-zero number, or "1"/"true") |
  | The six | en, ru, uk, es, it, pt |
- **Commands:**
  - `HOST_TEST`: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`, with `--test_filter=<Class>` for one class. Counts are in `bazel-testlogs/.../test.log`.
  - `MAKE_BUILD`: `make.sh build <log> --buildNumber=1 --configuration=debug_sim_arm64`.
  - `APP_TESTS`: `make.sh test <log> --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`.

## Review Focus

1. **A video message's bubble holds two nodes, each with a Transcribe button.** Both tapping must run one job. Test:
   Task 4 `testASecondRequestJoinsTheRunningJob`.
2. **A dictation starting while a message transcribes.** The job must be cancelled and restarted after the dictation,
   and nothing may run during it. Test: Task 4 `testADictationCancelsAndLaterRestartsTheRunningJob`.
3. **A message in a language outside the six (German, Belarusian).** It must go to the server, never become local
   gibberish. Tests: Task 1 `testRouteSendsOtherLanguagesToTheServer`, Task 2 `testGermanGoesToTheServer`, the Task 3
   bars.
4. **A message with no speech (silence, noise).** It must end at the server, not spin forever. Test: Task 2
   `testNoSpeechGoesToTheServer`.
5. **The rating menu on a local result.** It must not offer to rate, since a local result has `id: 0` and no server
   record. Checked in Task 5 Step 4 by reading `ChatInterfaceStateContextMenus.swift` after the change, plus the
   simulator check.

---

### Task 1: tinyasr's whole-file mode in Swift, and the local/server rule

**Files:**
- Modify: `…/ChatInputDictationEngine/Sources/TinyASR.swift` (`TinyASRWord`, `TinyASRFile`)
- Create: `…/ChatInputDictationEngine/Sources/MessageLanguageRule.swift`
- Create: `…/ChatInputDictationEngine/Tests/MessageLanguageRuleTests.swift`
- Modify: `…/ChatInputDictationEngine/Tests/TinyLibrariesTests.swift` (one file-mode test)

(`…` = `submodules/TelegramUI/Components/Chat`.)

**Interfaces — produces:**
```swift
public struct TinyASRWord: Equatable { public let text: String; public let start: Double; public let end: Double }
public final class TinyASRFile {                       // NOT thread-safe; keeps its models alive
    public init?(models: TinyASRModels, samples: [Float], language: String)   // nil when tinyasr refuses
    public func next() -> [TinyASRWord]?               // the next piece's final words; nil at the end
    public var progress: Float { get }                 // 0...1
}
public enum MessageServerReason: Equatable { case noSpeech, otherLanguage(String), tooLong, noModel, failed }
public enum MessageTranscriptionRoute: Equatable { case local(String), server(MessageServerReason) }
public struct MessageLanguageRule: Equatable {
    public static let tinyASRLanguages: Set<String>    // en ru uk es it pt
    public var localFloor: Double                      // 0.5
    public var requireTopAmongSix: Bool                // false
    public static let `default`: MessageLanguageRule
    /// tinylid's probabilities over all its classes for the message's speech; nil or empty: no speech.
    public func route(_ scores: [String: Double]?) -> MessageTranscriptionRoute
}
```
`route` works like this:
- empty or nil scores → `.server(.noSpeech)`;
- the six's combined probability < `localFloor` → `.server(.otherLanguage(top class overall, nospeech excluded))`;
- with `requireTopAmongSix`, a top class outside the six → the same;
- otherwise `.local(the most likely of the six)`.

- [ ] **Step 1: Write the failing tests.**
  ```swift
  func testRouteKeepsTheSixLocal()                // ["ru": 0.7, "be": 0.2, "uk": 0.05] → .local("ru")
  func testRouteSendsOtherLanguagesToTheServer()  // ["de": 0.85, "en": 0.1] → .server(.otherLanguage("de"))
  func testRouteSumsTheSix()                      // ["ru": 0.3, "uk": 0.25, "be": 0.4] → .local("ru") (0.55 ≥ 0.5)
  func testRouteWithoutScoresIsNoSpeech()         // nil and [:] → .server(.noSpeech)
  func testRequireTopAmongSix()                   // that rule on ["ru": 0.3, "uk": 0.25, "be": 0.4] → .server(.otherLanguage("be"))
  // TinyLibrariesTests:
  func testFileModeTranscribesAClip()             // TinyASRFile(en-ru-uk, ru.wav, "ru"): pieces until nil; ≥ 5 words, ≥ 80% Cyrillic letters; progress ends at 1
  func testFileModeRefusesAForeignLanguage()      // TinyASRFile(en-ru-uk, …, "es") == nil
  ```
- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=MessageLanguageRuleTests`.
  Expected: the build fails because the types don't exist.
- [ ] **Step 3: Implement.**
  - `TinyASRFile` wraps `tinyasr_file_new` / `_next` / `_progress` / `_free`.
  - `next()` copies the JSON (`[{"text","start","end"}]`) before the next call and decodes it with `JSONDecoder`.
  - Pass the language as `langs`, as `TinyASRStream` does.
- [ ] **Step 4: Run them to see them pass.**
  Run: `HOST_TEST`.
  Expected: everything passes, 92 + 7 tests, 1 skipped.
- [ ] **Step 5: Commit:** `Message transcription: tinyasr's whole-file mode, and the local/server rule`.

---

### Task 2: The decoder and the transcriber (real models)

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/MessageAudioDecoder.swift`, `…/Sources/MessageTranscriber.swift`
- Modify: `…/ChatInputDictationEngine/BUILD`, only if AVFoundation needs declaring (Swift imports system frameworks
  itself; add nothing unless the link fails)
- Create: `…/ChatInputDictationEngine/Tests/MessageTranscriberTests.swift`

**Interfaces:**
- Consumes: `TinyASRFile`, `MessageLanguageRule` (Task 1); `DictationModelStore` (`voiceActivityModel()`,
  `languageIdentifier`, `recognizerModels`); `SileroVADStream`; `DictationSpeechActivity`; `TinyASRPack.pack(for:candidates:available:)`.
- Produces:
  ```swift
  public enum MessageAudioDecoder {
      /// 16 kHz mono floats of the first audio track of an AVFoundation-readable file (m4a, mp4, wav); nil on failure.
      public static func decode(url: URL) -> [Float]?
  }
  public final class MessageTranscriber {
      public struct Configuration { public var rule: MessageLanguageRule = .default; public var speech: DictationSpeechActivity.Parameters = .default; public var languageWindow: Double = 30.0; public var updateInterval: Double = 0.5; public init() }
      public enum Outcome: Equatable { case transcribed(language: String, text: String), server(MessageServerReason), cancelled }
      public init(store: DictationModelStore, configuration: Configuration = Configuration(), log: ((String) -> Void)? = nil)
      /// On a queue of its own. `update`: the text so far, at most every `updateInterval` s; `completion` once. Both on `callbackQueue`.
      public func transcribe(_ samples: [Float], callbackQueue: DispatchQueue, update: @escaping (String) -> Void, completion: @escaping (Outcome) -> Void)
      public func cancel()   // stops between pieces; completion(.cancelled)
  }
  ```
- **What the transcriber does:**
  1. **VAD:** run it over all the samples. No speech → `.server(.noSpeech)`.
  2. **Language:** tinylid on `ranges(limit: 30 s)`, joined, `exact: false`, then the rule. Missing models →
     `.server(.noModel)`.
  3. **Recognizer:** pick the pack for the language with `candidates: [language]` and load it. Failure, or
     `TinyASRFile` returning nil → `.server(.failed)`.
  4. **Text:** loop over `next()`, appending the words joined with spaces; call `update` at most every `updateInterval`.
  5. **Cancel:** checked between pieces.
  6. **The end:** `.transcribed(language, text)`. An empty text means there was no speech → `.server(.noSpeech)`.
- **Log lines,** through `log`:
  - `[Transcription] … s of audio, … s of speech`;
  - `language: top … (…), six …, → local ru | server …`;
  - `pack …, first text in … ms, real-time factor …`.

- [ ] **Step 1: Write the failing tests** (real models via `DictationModelStoreTests.embeddedLocations()`).
  ```swift
  func testDecoderResamplesToSixteenKilohertzMono() // write 1 s of 440 Hz at 48 kHz stereo to an .m4a (AVAudioFile, AAC) in a temp dir; decode → count within 1% of 16000; RMS within 3 dB of the source
  func testRussianIsTranscribedLocally()            // ru.wav → .transcribed(language: "ru", text) with ≥ 5 words, ≥ 80% Cyrillic; ≥ 1 update
  func testEnglishIsTranscribedLocally()            // en.wav → .transcribed(language: "en", …), ≥ 80% Latin
  func testGermanGoesToTheServer()                  // de.wav → .server(.otherLanguage("de"))
  func testNoSpeechGoesToTheServer()                // 5 s of pink noise at -30 dBFS → .server(.noSpeech)
  func testALongMessageUpdatesAsItGoes()            // ru-long.wav ×7 → ≥ 3 updates, each a prefix-ish growth (word count never shrinks), final ≥ 6 "Москв"
  func testCancelStopsBetweenPieces()               // ru-long.wav ×7, cancel after the first update → .cancelled
  func testWithoutModelsItGoesToTheServer()         // DictationModelStore(locations: .init()) → .server(.noModel)
  ```
- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=MessageTranscriberTests`.
  Expected: the build fails because the types don't exist.
- [ ] **Step 3: Implement.**
  - **The decoder:** `AVAssetReader` + `AVAssetReaderTrackOutput`, with LinearPCM settings: Float32, non-interleaved,
    16000 Hz, 1 channel.
  - **The transcriber:** one serial queue `org.telegram.transcription`. The store's blocking `voiceActivityModel()` is
    fine there. The completion-based `languageIdentifier` and `recognizerModels` are bridged with a semaphore on that
    queue, never on the store's queue.
- [ ] **Step 4: Run them to see them pass.**
  Run: `HOST_TEST`.
  Expected: all pass. Read the `[Transcription]` lines for the German and Russian cases.
- [ ] **Step 5: Commit:** `Message transcription: the decoder and the transcriber`.

---

### Task 3: The local/server rule measured on FLEURS (decides the rule)

**Files:**
- Create: `…/ChatInputDictationEngine/Tests/MessageRouteMeasurement.swift`, skipped unless `TINYLID_MEASURE_DIR` is set,
  as `CandidateAccuracyMeasurement` is.
- Modify: `…/ChatInputDictationEngine/CLAUDE.md`: a "Message transcription" section with the table and the rule chosen.
- Modify: `MessageLanguageRule.default`, if the bars need it.

- [ ] **Step 1: Fetch FLEURS dev,** 300 clips each, into `<scratchpad>/fleurs`.
  - Copy the scratchpad's `fetch-fleurs.sh` with the pairs en:en_us, ru:ru_ru, uk:uk_ua, es:es_419, it:it_it, pt:pt_br,
    be:be_by, ca:ca_es, gl:gl_es, de:de_de.
  - Expected: ten `<lang>: 300 clips` lines.
- [ ] **Step 2: Write the measurement.**
  - **Per clip:** run the real VAD and `DictationSpeechActivity`, then tinylid on `ranges(limit: 30 s)`, joined.
  - **Rules tried:** floors 0.3, 0.4, 0.5, 0.6, 0.7, each with and without `requireTopAmongSix`.
  - **Output:** per language, the share of clips routed local (`MEASURE` rows).
  - **The best rule:** the first one, by increasing strictness, where:
    - every one of be, ca, gl, de goes local on ≤ 5% of its clips;
    - every one of the six goes local on ≥ 90% of its clips.

    If none meets both, the one with the most of the six local among rules that meet the server bar, and say so.
- [ ] **Step 3: Run it.**
  Run: `HOST_TEST --test_filter=MessageRouteMeasurement --test_env=TINYLID_MEASURE_DIR=<dir> --test_output=all --test_timeout=3600`.
  Read the `MEASURE` lines.
- [ ] **Step 4: Apply and record.**
  - Set `MessageLanguageRule.default` to the chosen rule (update Task 1's tests if the default changes, with a ruling).
  - Record the table and the choice in the engine's `CLAUDE.md`, then delete the FLEURS folder.
  - Ledger: `Task 3: Ruling: rule = … — <numbers>`.
- [ ] **Step 5: Commit:** `Message transcription: the local/server rule, measured on FLEURS`.

---

### Task 4: The scheduler and the enable decision

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/MessageTranscriptionScheduler.swift`, `…/Sources/LocalMessageTranscriptionGate.swift`
- Create: `…/ChatInputDictationEngine/Tests/MessageTranscriptionSchedulerTests.swift`

**Interfaces — produces:**
```swift
public final class MessageTranscriptionScheduler<Key: Hashable> {
    public enum Outcome: Equatable { case local, server, cancelled }
    /// Starts the work for `key` and returns its cancel. `update` and `completion` may come on any queue.
    public typealias Work = (_ key: Key, _ update: @escaping (String) -> Void, _ completion: @escaping (MessageTranscriber.Outcome) -> Void) -> () -> Void
    /// Everything happens on `queue`. `store(key, text, isFinal)`; `server(key)` hands the message to the server path.
    public init(queue: DispatchQueue, work: @escaping Work, store: @escaping (Key, String, Bool) -> Void, server: @escaping (Key) -> Void)
    /// Starts or joins the transcription of `key`; `outcome` once, when it ends.
    public func request(_ key: Key, outcome: @escaping (Outcome) -> Void)
    public func setDictationActive(_ active: Bool)
    public func memoryWarning()
    public private(set) var runningKey: Key?
    public var queuedKeys: [Key] { get }
}
public enum LocalMessageTranscriptionGate {
    public static let appConfigKey = "ios_tinyasr_transcription"
    public static let maximumDuration: Double = 300.0
    /// The local path is taken only when all of: (debug flag || app-config flag reads true) && models && device && no killswitch.
    public static func isEnabled(debugFlag: Bool, appConfigValue: Any?, killswitchValue: Any?, modelsAvailable: Bool, deviceSupported: Bool) -> Bool
    public static func readsTrue(_ value: Any?) -> Bool   // Bool true, NSNumber ≠ 0, "1"/"true" (case-insensitive)
}
```
**What the scheduler does:**
- **One job at a time,** in request order.
- **While running:**
  - an `update` stores `(key, text, false)`;
  - `.transcribed` stores `(key, text, true)` and gives the outcome `.local`;
  - `.server` calls `server(key)` and gives `.server`;
  - `.cancelled` gives `.cancelled`, except for a job cancelled for a dictation, which is put back at the front.
- **`setDictationActive(true)`:** cancels the running job, marks it to restart, and starts nothing until
  `setDictationActive(false)`.
- **`memoryWarning()`:** cancels the running job (its requesters get `.cancelled`); the queue goes on.
- **Callbacks after a cancel** belong to the old run and are ignored (a generation counter).

- [ ] **Step 1: Write the failing tests** (fake work, controllable completions, all on a test queue).
  ```swift
  func testJobsRunOneAtATimeInOrder()                   // request a, b → runningKey a, queued [b]; complete a → running b
  func testASecondRequestJoinsTheRunningJob()           // request a twice → work called once; both outcomes .local
  func testUpdatesAreStoredThenTheFinalText()           // update "x" → store(a, "x", false); .transcribed → store(a, "x y", true)
  func testServerRouteHandsOver()                       // .server(.otherLanguage("de")) → server(a) once, outcome .server, nothing stored final
  func testADictationCancelsAndLaterRestartsTheRunningJob() // running a; setDictationActive(true) → cancel called, nothing runs; false → work(a) again
  func testNothingStartsDuringADictation()              // active; request a → not started; inactive → started
  func testAMemoryWarningCancelsAndMovesOn()            // running a, queued b; memoryWarning → a's outcome .cancelled, b starts
  func testLateCallbacksOfACancelledRunAreIgnored()     // cancel a (dictation), then the old run's update/completion → no store
  func testGate()                                       // the truth table: each input off → false; debug or app flag with the rest on → true; readsTrue cases
  ```
- [ ] **Step 2: Run them to see them fail.**
  Run: `HOST_TEST --test_filter=MessageTranscriptionSchedulerTests`.
  Expected: the build fails because the types don't exist.
- [ ] **Step 3: Implement** by the semantics above.
- [ ] **Step 4: Run them to see them pass.**
  - Run: `HOST_TEST`, then the scheduler tests with `--runs_per_test=10`.
  - Expected: all pass, 10 of 10.
- [ ] **Step 5: Commit:** `Message transcription: one at a time, dictation first; the enable decision`.

---

### Task 5: The app: the flag, the service, the nodes, the rating

**Files:**
- Modify: `submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift` (`tinyASRTranscription: Bool`,
  mirrored in every place `enableLocalTranslation` appears)
- Modify: `submodules/DebugSettingsUI/Sources/DebugController.swift` (a row "tinyasr Transcription", mirroring
  `enableLocalTranslation`'s entry, case, section, id and `entries.append`)
- Modify: `…/ChatInputDictation/Sources/ChatInputDictationModels.swift`:
  - `public static let dictationActivity: ValuePromise<Bool>`, set in `dictationStarted()` / `dictationEnded()`;
  - the idle release made public as `holdModels()` (cancels a scheduled release) and `releaseModelsWhenIdle()` (schedules
    it). The message service holds the models while a job runs and releases them when its queue empties, as a dictation
    does.
- Create: `…/ChatMessageLocalTranscription/BUILD`, `…/ChatMessageLocalTranscription/Sources/LocalMessageTranscription.swift`
- Modify: `…/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift` and its `BUILD`
- Modify: `…/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift` and its `BUILD`
- Modify: `submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift:1088` (no rating when
  `audioTranscription.id == 0`)

**Interfaces:**
- Consumes: Tasks 1–4; `convertOpusToAAC`; `context.engine.resources.fetch` / `.data(id:)`;
  `context.engine.messages.storeLocallyTranscribedAudio` / `.transcribeAudio(messageId:)`;
  `context.getAppConfigValue(_:)`; `ChatInputDictationModels.store` / `.killswitchKey` / `.dictationActivity`.
- Produces:
  ```swift
  public final class LocalMessageTranscription {     // main queue
      public static let shared: LocalMessageTranscription
      public static func isEnabled(context: AccountContext) -> Bool  // the gate with the real inputs
      /// Starts or joins the on-device transcription of `message` (a voice or video message). The text is stored on it.
      public func transcribe(context: AccountContext, message: EngineMessage) -> Signal<MessageTranscriptionScheduler<EngineMessage.Id>.Outcome, NoError>
  }
  ```
  - **The scheduler** is a `MessageTranscriptionScheduler<EngineMessage.Id>` on the main queue.
  - **Its work, per message:**
    - over 300 s (the file's duration attribute) → `.server(.tooLong)`;
    - otherwise fetch the file fully: `engine.resources.fetch` with `FileMediaReference.message(…).resourceReference(…)`,
      user location `.peer(peerId)`, then wait for `data(id:)` to be complete;
    - Opus is converted to AAC first;
    - decode with `MessageAudioDecoder`, then run `MessageTranscriber.transcribe`;
    - a failed fetch or decode → `.server(.failed)`.
  - **Storing:** through `storeLocallyTranscribedAudio`.
  - **The server path:** `engine.messages.transcribeAudio(messageId:)`, started and kept by the service.
  - **Dictation:** `dictationActivity` drives `setDictationActive`.
  - **Memory:** `UIApplication.didReceiveMemoryWarningNotification` → `memoryWarning()`.
  - **Logs** go to `dictationLog` as `[Transcription] …`.
- **The nodes:** where each node starts a transcription today, the first branch is
  `if LocalMessageTranscription.isEnabled(context:)`:
  - `transcribeDisposable = LocalMessageTranscription.shared.transcribe(...)`;
  - on `.server` with the existing non-Premium / no-boost condition, the same tooltip as the server path;
  - on any outcome, `transcribeDisposable = nil`.

  The existing Apple path and the server path stay as `else` branches, in that order.

- [ ] **Step 1: Add the debug flag, its row and `dictationActivity`.** No test: settings plumbing, checked in Step 5.
- [ ] **Step 2: Create the module** (`swift_library`, `-warnings-as-errors`). Its deps: `ChatInputDictationEngine`,
  `ChatInputDictation`, `AccountContext`, `TelegramCore`, `SwiftSignalKit`, `ConvertOpusToAAC`, `TelegramUIPreferences`.
  Then write `LocalMessageTranscription` as above.
- [ ] **Step 3: Wire the two nodes,** adding the module to their `BUILD` deps.
- [ ] **Step 4: The rating menu:** add `&& audioTranscription.id != 0` to the condition at
  `ChatInterfaceStateContextMenus.swift:1088`. Read the result back.
- [ ] **Step 5: Build and run the tests.**
  - Run: `MAKE_BUILD`, then `APP_TESTS`, then `HOST_TEST`.
  - Expected: `Make.py build exit 0` (the Postbox import check passes too); 29 app tests; the engine suite all green.
- [ ] **Step 6: Commit:** `Message transcription: on-device for voice and video messages behind the flags`.

---

### Task 6: The simulator check and the guides

**Files:**
- Modify: `…/ChatInputDictationEngine/CLAUDE.md` (the message flow, its tunables, the in-app run)
- Modify: the root `CLAUDE.md` (the engine's subsystem line: + message transcription)
- Modify: the spec's status line, and the memory file `project_tinyasr_dictation.md`

- [ ] **Step 1: Install** with `install-k3.sh` after `MAKE_BUILD` (the md5 must match). Turn "tinyasr Transcription" on in
  Debug Settings. If AXe can't open Debug Settings (10 quick taps on Settings), ask the user to turn it on.
- [ ] **Step 2: Transcribe real messages** while streaming `[Transcription]` lines (`log show` if the stream drops any):
  - a voice message and a video message with speech in one of the six. Look in K3's busy chats ("Telegram Beta Chat",
    "Двач");
  - one in another language if there is one.
  - Expected:
    - for the six: `→ local <lang>`, text appearing as it goes, final text, no rating item in the long-press menu;
    - for another language: `→ server`, and the server's text.
  - Screenshots of each.
- [ ] **Step 3: Leave the chat mid-transcription** of a longer message, come back: the text is complete.
- [ ] **Step 4: Update the guides,** the spec status and the memory.
- [ ] **Step 5: Run the suites again** (`HOST_TEST`, `APP_TESTS`). Commit:
  `Message transcription: simulator check, guides`.
