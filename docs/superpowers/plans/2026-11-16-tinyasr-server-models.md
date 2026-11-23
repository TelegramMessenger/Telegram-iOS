# Speech Models from the Server Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The dictation and on-device message transcription get tinylid, Silero VAD and tinyasr's packs from
`messages.getTranscriptionModels` instead of files embedded in debug builds, downloading only what a first use needs
and showing "Downloading… N%" while they do.

**Architecture:** TelegramCore syncs and stores the server's list per account, like message effects. The Foundation-only
engine (`ChatInputDictationEngine`) gains the pieces that can be host-tested: a gzip reader, a catalog that reads the
records, and a library that downloads (through an injected fetcher), unzips and keeps the files. The app side
(`ChatInputDictation`, `ChatMessageLocalTranscription`, the composer and the two message nodes) binds the library to the
current account, waits for downloads where the spec says, and shows the progress. The libraries move to upstream
tinyasr `3a60772` and tinylid `68b7c9d` (model v12), whose `other` class replaces `nospeech` and gets the spec's rule.

**Tech Stack:** Swift 6.4, Bazel (`Make.py`), SwiftSignalKit, Postbox item cache, zlib (`import zlib`), Rust (tinyasr,
tinylid, built from source by `third-party/*/BUILD`).

**Spec:** `docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md` (decisions 1–12 and the calls). Read
with it: `docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md` ("Waiting for a model") and
`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md` (the flow), which hold where it is silent.

## Global Constraints

- Branch `feature/tinyasr-dictation`, worktree `.claude/worktrees/tinyasr-dictation`. **Commit only, never push, never
  merge.** Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- The worktree's git guard: one plain `git` command per Bash call, no `&&` chains with git, no `git -c`, scripts run by
  path; never name a zsh variable `path` or `status`.
- Client speech library version sent: **1**.
- Record markers: `languages == ["tinylid"]` is tinylid, `languages == ["silero-vad"]` is the VAD; every other record
  is a pack writing the languages it lists.
- Our tinyasr's languages after the bump: `en, ru, uk, es, it, pt, uz, fa, km`.
- Download stall: **no progress for 20 s** fails it. Waiting cap for audio: the tap's **150 s** (unchanged).
- Progress text: **"Downloading… N%"**, counted per step (tinylid + VAD together, then the pack).
- The list sync polls **every hour** (`suspendAwareDelay(1.0 * 60.0 * 60.0, …)`), stored as an item cache entry under a
  new `Namespaces.CachedItemCollection` id (**64**, the next free one after `cachedAgent = 63`).
- Files: one app-wide folder in Application Support, excluded from iCloud backup, outside the media cache.
- Debug Settings row **"Speech Models"**; its screen has **"Delete Downloaded"** and **"Refresh List"**.
- tinyasr → `3a60772` (2026-11-14), tinylid → `68b7c9d` (2026-11-12, model v12).
- Message rule: pack languages together ≥ **0.5** of tinylid's probability. Bars: each pack language local on
  **≥ 90%**, each neighbour on **≤ 5%** (a neighbour no floor can hold is a recorded miss, decision 12).
- TelegramCore never imports UIKit/Display. A change under `TelegramCore/Sources/State/` runs `Make.py test --suite
  sync`. Warnings are errors. New strings go to `Telegram/Telegram-iOS/en.lproj/Localizable.strings`.
- Builds: `make.sh` in the scratchpad wraps `Make.py` (it needs `--buildNumber=1 --configuration=debug_sim_arm64` for a
  build). Engine host tests: `./build-input/bazel-9.2.0-darwin-arm64 test
  //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`
  (counts in `bazel-testlogs/submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/ChatInputDictationEngineTests/test.log`).
  App tests: `Make.py test --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`.
- Install only on K3 (`4483DD69-685A-4FE1-89BE-65F992C271F2`), whole-`.app` copy with an md5 check (root `CLAUDE.md`).
  On K3 an instant `axe tap` does nothing: use `axe touch -x X -y Y --down --up --delay 0.08`.

## Review Focus

1. **The app killed mid-download or mid-unzip:** no file under its final name unless complete. Expect the partial file
   gone or ignored at the next launch and the record downloaded again. Test in Task 5.
2. **The same record requested twice at once** (a dictation and a message, or two messages): one download, both see its
   progress, and one request's `cancel()` doesn't stop the other's. Test in Task 5.
3. **Unzip failing for lack of disk space or a bad file:** counts as a failed download, its temporary file removed, no
   manifest entry. Test in Task 5.
4. **The list changing while a dictation runs** (a poll lands, or "Delete Downloaded" is tapped): the running dictation
   keeps the catalog it started with. A deleted file it already loaded stays loaded; one it still needs downloads
   again. Ruling in Task 10: the session takes the catalog once at `start()`. It has no unit test (the session needs
   the audio stack), so the reviewer checks that no later read of `ChatInputDictationModels.catalog` happens inside a
   session.
5. **The account switching while a download runs:** the download finishes under the account that started it, its
   file is shared, and the new account's list decides what is offered next. Task 8.

---

### Task 1: Gzip reading in the engine

**Files:**
- Create: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Sources/Gunzip.swift`
- Create: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Tests/GunzipTests.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/BUILD` (link zlib if `import zlib` doesn't
  autolink: `linkopts = ["-lz"]` on the library)

**Interfaces:**
- Produces:
  ```swift
  public enum GunzipError: Error, Equatable {
      case notGzip, truncated, checksumMismatch, lengthMismatch, zlib(Int32), io(String)
  }
  public enum Gunzip {
      /// Streams `source` (a single-member gzip file) to `destination` in 1 MiB pieces, checking the trailer's CRC-32
      /// and length. On any error `destination` doesn't exist afterwards.
      public static func decompress(_ source: URL, to destination: URL) throws
      public static func decompress(_ data: Data) throws -> Data
  }
  ```

- [ ] **Step 1: Write the failing tests.** The test makes its gzip input with zlib itself (`deflateInit2_` with
  `windowBits = 31`), so no fixture is committed.
  ```swift
  func testRoundTrip() throws              // 3 MiB of TestResources.whiteNoise bytes → gzip → Gunzip.decompress(Data) == input
  func testFileRoundTripLeavesOnlyTheResult() throws  // file to file; destination equals input
  func testTruncatedIsRejected()           // drop the last 100 bytes → throws .truncated; destination absent
  func testCorruptChecksumIsRejected()     // flip a byte of the CRC-32 trailer → throws .checksumMismatch; destination absent
  func testNotGzipIsRejected()             // Data("hello".utf8) → throws .notGzip
  ```
- [ ] **Step 2: Run them.** Engine host tests. Expected: FAIL to compile (`Gunzip` not defined).
- [ ] **Step 3: Implement `Gunzip`** in `Gunzip.swift` with `inflateInit2_(…, 31, …)`, `crc32` over the output and the
  trailer's ISIZE. Write to `destination` + `.partial`, rename on success, remove on failure.
- [ ] **Step 4: Run them.** Expected: the five pass, the rest of the suite unchanged.
- [ ] **Step 5: Commit** `Gunzip.swift`, `GunzipTests.swift`, `BUILD`: "Dictation engine: read gzip files".

### Task 2: tinyasr to upstream `3a60772` (Uzbek, Persian, Khmer; gzipped models; `join`)

**Files:**
- Modify: the submodule `third-party/tinyasr/tinyasr` (check out `3a60772`, stage the gitlink)
- Modify: `third-party/tinyasr/BUILD` (`:models` → `tinyasr/models/{en-ru-uk,en-es-it-pt,en-ru-uz,en-fa,en-km}.tzf.gz`,
  `silero_vad.onnx.gz`, `tinylid.bin.gz`; the comment no longer says "embedded")
- Modify: `Sources/TinyASR.swift`, `Sources/TinyASREvents.swift`, `Sources/TinyASRTranscriptBuilder.swift`,
  `Sources/MessageTranscriber.swift` (word joining), `Sources/TranscriptionWordTimings.swift` if it joins words
- Modify: `Tests/TestResources.swift` (models unzipped once per test run into a temp folder with `Gunzip`),
  `Tests/TinyLibrariesTests.swift`, and every test that names `TinyASRPack.enRuUk` / `.enEsItPt`
- Modify: `third-party/tinyasr/CLAUDE.md` (pin, models, no embedding)
- Modify (app side, to keep the build green): `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationSession.swift`
  (the new `make`), `ChatInputDictationModels.swift` and `ChatInputDictation/BUILD`. **The debug embedding goes here**
  (`ChatInputDictationModelsBundle`, its `select`, the model data deps): the bumped submodule ships gzipped files,
  which the bundle can't load. Ruling: from this commit until Task 10 the debug app has no models and doesn't offer
  dictation or local transcription. The cost is a branch that can't dictate for a few commits.

**Interfaces:**
- Consumes: `Gunzip.decompress(_:to:)` (Task 1).
- Produces:
  ```swift
  public enum TinyASRLibrary {
      /// The languages this build's tinyasr knows (its `Lang`); a pack listing any other is ignored.
      public static let languages: Set<String>   // ["en","ru","uk","es","it","pt","uz","fa","km"]
  }
  /// A tinyasr pack: what the server lists for it (`languages`, its own languages only) and its name for logs.
  public struct TinyASRPack: Hashable {
      public let name: String          // "en-ru-uk": the file name without ".tzf(.gz)"
      public let languages: [String]
      public init(name: String, languages: [String])
  }
  public struct TinyASRWord: Equatable { …; public var joinsPrevious: Bool }   // default false
  ```
  `TinyASRPack.pack(for:candidates:available:)` and `CaseIterable` go; the caller picks the pack:
  ```swift
  public static func TinyASRRecognizer.make(language: String, pack: TinyASRPack, store: DictationModelStore, callbacks: DictationRecognizerCallbacks, completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void)
  ```
  Until Task 6 injects it, `MessageTranscriber` and the app's session take the pack from `store.locations.packs`: the
  first key whose `languages` contain the language.
  `TinyASRStream.init?(models:language:)` returns nil when `tinyasr_session_lang` isn't `language` after creation, as
  `TinyASRFile` already checks (a session in a language its pack lacks silently uses the pack's own).
- Test helpers produced: `TestResources.modelURL(_ fileName: String) -> URL` (the unzipped copy, e.g.
  `"en-ru-uk.tzf"`, `"silero_vad.onnx"`) and `TestResources.pack(_ name: String) -> TinyASRPack`, with these server
  languages: `en-ru-uk` → en, ru, uk; `en-es-it-pt` → es, it, pt; `en-ru-uz` → uz; `en-fa` → fa; `en-km` → km.

- [ ] **Step 1: Bump the submodule.** `git -C third-party/tinyasr/tinyasr checkout --detach 3a60772` (already fetched),
  then point `:models` at the `.gz` files. Check `third-party/tinyasr/vad` still builds and the symbol check passes:
  `./build-input/bazel-9.2.0-darwin-arm64 build //third-party/tinyasr:tinyasr_archive`, then
  `nm --no-llvm-bc -gU bazel-bin/third-party/tinyasr/libtgvad.a | grep ' T _tinyasr_\| T _tgvad_'`.
  Expected: all 13 `tinyasr_*` and the 6 `tgvad_*`.
- [ ] **Step 2: Write the failing tests.**
  ```swift
  // TinyLibrariesTests
  func testEveryServerPackLoads()            // each of the five packs + silero_vad.onnx → TinyASRModels(asr:vad:) succeeds
  func testAStreamRefusesALanguageItsPackLacks()   // en-ru-uk: TinyASRStream(language: "km") == nil, "ru" != nil;
                                                   // en-km: "km" != nil; en-fa: "fa" != nil; en-ru-uz: "uz" != nil
  func testEnglishThroughEveryPack()         // en.wav, language "en", through each pack: the text contains "weather in London"
  // A JSON-only test (no Khmer clip):
  func testJoinedWordsHaveNoSpace()          // TinyASREvent.parse(#"[{"type":"commit","words":[{"text":"ក","start":0,"end":0.1},{"text":"ខ","start":0.1,"end":0.2,"join":true}]}]"#)
                                             // → TinyASRTranscriptBuilder gives finalized "កខ"; words[1].joinsPrevious == true
  // TranscriptionWordTimingsTests
  func testJoinedSyllablesGetTheirOwnRanges()   // words "ក", "ខ" (the second joined) in "កខ" → ranges (0,1) and (1,1)
  ```
  The existing tests move to `TestResources.modelURL` and `TestResources.pack`.
- [ ] **Step 3: Run them.** Expected: FAIL (`joinsPrevious`, `TinyASRLibrary`, `TestResources.modelURL` undefined).
- [ ] **Step 4: Implement.**
  - `join` is parsed into `joinsPrevious`, and the file mode's `TinyASRFileWord` decodes it too.
  - Text assembly (the builder, `MessageTranscriber`, word timings) puts no space before a `joinsPrevious` word.
  - `TinyASRPack` is the struct above.
  - `TestResources` unzips each model once (a `static let` temp folder), and `TestResources.tinylidModelPath` stays the
    tinylid submodule's raw `tinylid.bin`.
- [ ] **Step 5: Run the engine host tests, and build the app** (the debug build is the gate for the app-side edits).
  Expected: the new tests pass. Russian, Ukrainian, Portuguese and English
  replays pass as before; the clips' text came out identical through upstream on 2026-11-16. Any test that fails on
  tinyasr's end-of-turn changes (upstream `3a60772` "end of turn fixes") is fixed in the test only when the new
  output is equally right, with a `Ruling:` line in the ledger.
- [ ] **Step 6: Commit** the gitlink, `third-party/tinyasr/BUILD`, the engine sources and tests, and
  `third-party/tinyasr/CLAUDE.md`: "tinyasr 3a60772: Uzbek, Persian and Khmer packs, gzipped models, joined words".

### Task 3: tinylid v12 and the `other` rule

**Files:**
- Modify: the submodule `third-party/tinylid/tinylid` (check out `68b7c9d`)
- Modify: `Sources/DictationLanguageChoice.swift`, `Sources/DictationLanguageLabel.swift`, `Sources/MessageLanguageRule.swift`,
  `Sources/MessageTranscriber.swift` (`describe`), `Sources/DictationCoordinator.swift` (`logCheck`), `Sources/TinyLIDModel.swift` (doc)
- Create: `Tests/Clips/ar.wav` (the Mac's Majed voice: add its line to `Tests/Clips/make-clips.sh`, 16 kHz mono PCM16
  via `afconvert -f WAVE -d LEI16@16000 -c 1`)
- Modify: `Tests/DictationLanguageChoiceTests.swift`, `Tests/EngineValuesTests.swift`, `Tests/DictationReplayTests.swift`,
  `Tests/MessageLanguageRuleTests.swift`, `Tests/MessageTranscriberTests.swift`
- Modify: `third-party/tinylid/CLAUDE.md` (pin, v12's 15 labels and `other`, no `nospeech`)

**Interfaces:**
- Consumes: `TestResources` (Task 2).
- Produces:
  ```swift
  public struct DictationLanguageChoice {
      public static let otherLabel = "other"           // replaces noSpeechLabel
      /// `modelLabels`: tinylid's classes; a candidate not among them is unnamed, and the first unnamed candidate's
      /// probability is `other`'s (decision 9). Nil: every candidate counts as named (tests without a model).
      public init(candidates: [String], servedLanguages: Set<String>, modelLabels: Set<String>?, parameters: Parameters = .default)
  }
  public struct DictationCoordinator.Configuration { …; public var modelLabels: Set<String>? }
  public struct MessageLanguageRule {
      public var localFloor: Double
      public var requireTopAmongPackLanguages: Bool   // renamed from requireTopAmongSix
      public func route(_ scores: [String: Double]?, packLanguages: Set<String>) -> MessageTranscriptionRoute
  }
  ```
  The model's labels are `TinyLIDModel.languages` (already public).
  `MessageLanguageRule.tinyASRLanguages` goes: the pack languages come from the catalog (Task 4); tests pass
  `["en","ru","uk","es","it","pt","uz","fa","km"]`. `other` never counts as a pack language.

- [ ] **Step 1: Bump the submodule.** Run `git -C third-party/tinylid/tinylid checkout --detach 68b7c9d`. Then
  `TestResources.tinylidModelPath` loads v12.
- [ ] **Step 2: Write the failing tests** (values, `DictationLanguageChoiceTests`; labels from v12):
  ```swift
  let v12: Set<String> = ["de","en","es","fa","fr","it","ja","km","ko","pt","ru","uk","uz","yue","zh","other"]
  func testOtherPicksTheOnlyUnnamedCandidate()   // candidates en, ru, ar; scores other 0.92, en 0.03, ru 0.02 at 2 s → .pick("ar")
  func testOtherSwitchesToTheUnnamedCandidate()  // picked en; then two checks of other 0.95 → .switchTo("ar")
  func testOtherGoesToTheFirstUnnamedCandidate() // candidates en, ar, he; other 0.9 → .pick("ar"); "he" gets 0
  func testOtherWithoutAnUnnamedCandidateStops() // candidates en, ru (both named); other 0.92, en+ru 0.05 at 3 s → .unsupported("other")
  func testANamedOutsiderIsStillFound()          // candidates en, ru, ar; pt 0.9 at 3 s, pt served → .pick("pt")
  ```
  Engine with real models:
  ```swift
  func testLabelsAreTheModels()             // EngineValuesTests: every DictationLanguageLabel rename maps into TinyLIDModel.labels
  func testArabicAmongEnRuArIsArabic()      // DictationReplayTests: ar.wav, candidates en, ru, ar, served incl. "ar" → picked "ar"
  func testArabicMessageGoesToTheServer()   // MessageTranscriberTests: ar.wav → .server(.otherLanguage("other"))
  ```
- [ ] **Step 3: Run them.** Expected: the value tests fail to compile (`modelLabels`, `otherLabel`). Then they fail:
  `other` isn't remapped yet.
- [ ] **Step 4: Implement.**
  - The choice remaps a check's scores once, at the top of `update` and `audioEnded`. When there is an unnamed
    candidate, `other`'s probability moves to the first one and `other` leaves the scores. Every rule then runs
    unchanged.
  - The `nospeech` handling goes from `sureCandidate`, `sureOutsider` and the message rule.
  - `DictationLanguageLabel.renames` keeps only renames into v12's labels (`nb`/`nn` → `no` go, since v12 has no `no`).
    A Cantonese locale (`yue`, `zh-HK`) maps to `yue`.
  - The coordinator passes `configuration.modelLabels` to the choice; the app fills it from the loaded model's labels
    (Task 10).
- [ ] **Step 5: Run the engine host tests.** Expected: all pass. Tests that asserted v7 specifics (`nospeech` on
  silence, the `nb` rename, a v7 probability) are rewritten for v12 and each listed in the ledger as a `Ruling:`.
  Those that used a single candidate or tinyasr only are unchanged.
- [ ] **Step 6: Commit** the gitlink, sources, tests, `ar.wav`, `make-clips.sh`, `third-party/tinylid/CLAUDE.md`:
  "tinylid v12: its `other` class stands for the candidates it can't name".

### Task 4: The catalog: what each server record is

**Files:**
- Create: `Sources/SpeechModelCatalog.swift`, `Tests/SpeechModelCatalogTests.swift`

**Interfaces:**
- Consumes: `TinyASRLibrary.languages`, `TinyASRPack` (Task 2).
- Produces:
  ```swift
  public struct SpeechModelRecord: Codable, Hashable {
      public let documentId: Int64
      public let languages: [String]
      public let version: Int32
      public let size: Int64            // the gzipped size
      public let fileName: String       // "en-ru-uk.tzf.gz"
      public init(documentId: Int64, languages: [String], version: Int32, size: Int64, fileName: String)
      public var line: String            // languages joined with ","
      public var unzippedFileName: String   // fileName without a trailing ".gz"
      public var pack: TinyASRPack?      // nil for the two markers
  }
  public struct SpeechModelCatalog: Equatable {
      public static let languageIdentifierMarker = "tinylid"
      public static let voiceActivityMarker = "silero-vad"
      public init(records: [SpeechModelRecord], knownPackLanguages: Set<String> = TinyASRLibrary.languages, refused: Set<Int64> = [])
      public let records: [SpeechModelRecord]
      public var languageIdentifier: SpeechModelRecord? { get }
      public var voiceActivity: SpeechModelRecord? { get }
      public var packs: [SpeechModelRecord] { get }        // known languages only, not refused
      public var packLanguages: Set<String> { get }
      public func pack(for language: String) -> SpeechModelRecord?
      /// tinylid and the VAD are listed and neither is refused: what offering dictation and the local path need.
      public var offersLanguageChoice: Bool { get }
  }
  ```
- [ ] **Step 1: Write the failing tests**, with the seven records probed on 2026-11-16 (the spec's table) as fixtures:
  ```swift
  func testTheServersRecords()            // languageIdentifier.fileName == "tinylid.bin.gz"; voiceActivity "silero_vad.onnx.gz";
                                          // packs.count == 5; packLanguages == the nine
  func testALanguagesPackIsTheRecordListingIt()   // pack(for: "en") is en-ru-uk.tzf.gz; "pt" → en-es-it-pt; "uz" → en-ru-uz; "de" → nil
  func testAPackWithAnUnknownLanguageIsIgnored()  // + ["kk"] record → not in packs, "kk" not in packLanguages
  func testARefusedPackIsNotOffered()             // refused: [fa's id] → pack(for: "fa") == nil, "fa" not in packLanguages
  func testNoLanguageIdentifierNoOffer()          // without the tinylid record → offersLanguageChoice false; refused tinylid → false
  func testAnEmptyListOffersNothing()
  ```
- [ ] **Step 2: Run them.** Expected: FAIL to compile.
- [ ] **Step 3: Implement** `SpeechModelCatalog.swift`.
- [ ] **Step 4: Run them.** Expected: pass.
- [ ] **Step 5: Commit**: "Dictation engine: the speech model catalog".

### Task 5: The library: downloads, unzipping, the files

**Files:**
- Create: `Sources/SpeechModelLibrary.swift`, `Tests/SpeechModelLibraryTests.swift`

**Interfaces:**
- Consumes: `Gunzip`, `SpeechModelRecord`, `SpeechModelCatalog`.
- Produces:
  ```swift
  /// How the app fetches a record's document (TelegramCore's media path). Calls may come on any queue.
  public protocol SpeechModelFetching: AnyObject {
      /// `progress` 0...1; `completion` with the complete gzipped file's path, or nil when it failed. Returns its cancel.
      func fetch(_ record: SpeechModelRecord, progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) -> () -> Void
      /// Its fetched copy has been unzipped: the media cache may drop it.
      func discardFetched(_ record: SpeechModelRecord)
  }
  public final class SpeechModelRequest {
      /// Stops the downloads no other request is waiting for (a dictation's switch to another pack).
      public func cancel()
      /// Stops this request's callbacks; its downloads finish for next time (Bin, a cancelled dictation).
      public func release()
  }
  public final class SpeechModelLibrary {
      /// `folder`: created if missing, excluded from backup by the caller. Callbacks on `callbackQueue`.
      public init(folder: URL, stallTimeout: Double = 20.0, callbackQueue: DispatchQueue, log: ((String) -> Void)?)
      public var fetcher: SpeechModelFetching?                // set by the app when an account is bound
      /// The current account's list; the catalog applies the refused ids.
      public func update(records: [SpeechModelRecord])
      public var catalog: SpeechModelCatalog { get }
      /// The file serving `record`'s line now: its own, else an older downloaded file of the same line; nil if none.
      public func localURL(for record: SpeechModelRecord) -> URL?
      /// Downloads what `records` lack. A record whose line an older file serves counts as present: its own file
      /// downloads in the background, unawaited. `progress` over the awaited bytes; `completion(true)` when all are
      /// present, `false` on a failed fetch, a failed unzip or a stall.
      public func ensure(_ records: [SpeechModelRecord], progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) -> SpeechModelRequest
      public func markRefused(_ record: SpeechModelRecord)   // the file is deleted; catalog drops it until another document
      public func prune(keeping documentIds: Set<Int64>)     // no-op when empty (an empty list never deletes)
      public func deleteAll()
      public func isDownloaded(_ record: SpeechModelRecord) -> Bool
  }
  ```
  The folder holds `manifest.json` (downloaded records, refused ids) and files named `<documentId>-<unzippedFileName>`.
  A newer file of a line deletes the older one once it is unzipped.

- [ ] **Step 1: Write the failing tests** with a fake fetcher that serves gzip data made by Task 1's test helper,
  reports progress in steps, and can fail, stall or be cancelled. Each test uses a temp folder and `stallTimeout: 0.3`.
  ```swift
  func testEnsureDownloadsUnzipsAndReportsProgress()   // two records 1 MiB + 3 MiB: progress rises to 1.0 by bytes; files present; discardFetched called for both
  func testAPresentRecordIsNotFetched()
  func testTwoRequestsShareOneDownload()               // Review Focus 2: one fetch call; both completions true; cancel of one doesn't cancel the fetch
  func testCancelStopsAnUnsharedDownload()             // fetch's cancel called; completion false not delivered after cancel
  func testReleaseLetsTheDownloadFinish()              // after release(): no callbacks, the file still lands
  func testAStallFails()                               // no progress for 0.3 s → completion(false)
  func testABadGzipFailsAndLeavesNothing()             // Review Focus 3: corrupt CRC → false; no file, no manifest entry, no .partial
  func testAPartialFileIsIgnoredAfterRelaunch()        // Review Focus 1: a leftover .partial in the folder → a new library ignores and removes it; isDownloaded false
  func testAnOlderFileServesItsLineWhileTheNewOneDownloads()   // v1 file of "en,ru,uk" present, record now another documentId:
                                                       // localURL is the old file; ensure completes at once; the new one downloads; then the old is deleted
  func testRefusedRecordIsDroppedFromTheCatalog()
  func testPruneKeepsWhatAnyListNamesAndNeverRunsOnEmpty()
  func testTheManifestSurvivesANewLibrary()
  ```
- [ ] **Step 2: Run them.** Expected: FAIL to compile.
- [ ] **Step 3: Implement** `SpeechModelLibrary.swift`.
  - It has one serial queue of its own, and calls back on `callbackQueue`.
  - Unzipping happens off that queue, into `<final>.partial`, which is renamed when complete.
  - The manifest is written after the rename.
  - Downloads are deduplicated by `documentId`, with a set of waiting requests each.
  - The stall timer restarts on every progress step.
  - It logs, through `log`: each download's start, its progress at 25% steps, finish, unzip (sizes, ms) or failure
    and why; which file serves a line (own or older) and why; refusals and prunes.
- [ ] **Step 4: Run them.** Expected: pass; the whole engine suite green.
- [ ] **Step 5: Commit**: "Dictation engine: the speech model library (downloads, unzipping, the files)".

### Task 6: The model store, recognizers and transcriber on server records

**Files:**
- Modify: `Sources/DictationModelStore.swift`, `Sources/TinyASRRecognizer.swift`, `Sources/MessageTranscriber.swift`,
  `Sources/DictationRecognizing.swift`, `Sources/DictationCoordinator.swift`
- Modify: `Tests/DictationModelStoreTests.swift`, `Tests/DictationCoordinatorTests.swift`, `Tests/DictationReplayTests.swift`,
  `Tests/MessageTranscriberTests.swift`, `Tests/MessageTranscriptionSchedulerTests.swift` (fakes' new signatures)
- Modify (app side, to keep the build green): `ChatInputDictationSession.swift` (its maker returns a cancel, a no-op
  until Task 10) and `LocalMessageTranscription.swift`. The transcriber's `prepare` returns whether the files are
  present until Task 11, and its `pack` is the interim lookup from Task 2.

**Interfaces:**
- Consumes: `TinyASRPack`, `TinyASRRecognizer.make(language:pack:…)` (Task 2), `SpeechModelCatalog` (Task 4).
- Produces:
  ```swift
  public final class DictationModelStore {
      public struct Locations { public var languageIdentifier: URL?; public var voiceActivity: URL?; public var packs: [TinyASRPack: URL] }
      /// Read on every load, so files that arrive later are found.
      public init(locations: @escaping () -> Locations, log: ((String) -> Void)? = nil)
      public convenience init(locations: Locations, log: ((String) -> Void)? = nil)    // tests
      // unchanged: languageIdentifier(completion:), voiceActivityModel(), recognizerModels(_:completion:), releaseLoadedModels(), loadedPacks
      /// A file that exists but won't load (the library marks it refused).
      public var refused: ((URL) -> Void)?
  }
  // TinyASRRecognizer.make(language:pack:…) is Task 2's; its caller has made sure the pack's file is there.
  /// Now returns its cancel, called only when a switch replaces the recognizer being made (never on cancel or finish).
  public typealias DictationRecognizerMaker = (_ language: String, _ callbacks: DictationRecognizerCallbacks, _ completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) -> () -> Void
  public final class MessageTranscriber {
      /// What a message needs before each step, blocking its queue: `.languageChoice` (tinylid and the VAD), then
      /// `.pack(language)`. `progress` 0...1 per step. False: the step's models can't be had (→ `.server(.noModel)`).
      public enum Need: Equatable { case languageChoice, pack(String) }
      public init(store: DictationModelStore, packLanguages: @escaping () -> Set<String>, pack: @escaping (String) -> TinyASRPack?, prepare: @escaping (Need, @escaping (Double) -> Void) -> Bool, configuration: Configuration = Configuration(), log: ((String) -> Void)? = nil)
      /// `downloadProgress`: nil while nothing downloads; on `callbackQueue`.
      public func transcribe(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, update: @escaping (String) -> Void, completion: @escaping (Outcome) -> Void)
  }
  ```
- [ ] **Step 1: Write the failing tests.**
  ```swift
  // DictationCoordinatorTests (fake maker that never completes until told)
  func testASwitchCancelsTheRecognizerBeingMade()   // pick en (maker held), switch to ru → en's cancel called once, ru's maker called
  func testCancelDoesNotCancelTheMake()             // coordinator.cancel() while making → maker's cancel not called
  func testStopWhileMakingWaitsAndWrites()          // finish() while the maker is held; release it → finished with the text
  // DictationModelStoreTests
  func testLocationsAreReadAtLoad()                 // provider returns no pack, then a pack URL → second recognizerModels loads it
  func testAFileThatWontLoadIsReported()            // truncated tzf → refused(url) called, completion nil
  // MessageTranscriberTests
  func testPrepareIsAskedForEachStepInOrder()       // ru.wav: prepare(.languageChoice) then prepare(.pack("ru")); progress forwarded, then nil
  func testPrepareFailingGoesToTheServer()          // prepare(.pack) false → .server(.noModel)
  ```
- [ ] **Step 2: Run them.** Expected: FAIL to compile on the new signatures.
- [ ] **Step 3: Implement.**
  - The coordinator keeps the current make's cancel and calls it in `startRecognizer` when a make is in flight;
    `cancel()` and `fail` leave it alone.
  - `MessageTranscriber.run` calls `prepare` before the VAD/tinylid step and before the pack. It reports progress
    through `downloadProgress` while a `prepare` runs, then `nil`.
- [ ] **Step 4: Run the engine host tests, and build the app.** Expected: all green, the existing replay and
  transcription tests unchanged in substance.
- [ ] **Step 5: Commit**: "Dictation engine: models from server records; a switch cancels the recognizer being made".

### Task 7: TelegramCore: sync and store the list

**Files:**
- Create: `submodules/TelegramCore/Sources/State/TranscriptionModels.swift`
- Modify: `submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift` (`transcriptionModels: Int8 = 64`)
- Modify: `submodules/TelegramCore/Sources/State/AccountTaskManager.swift` (start the sync beside message effects)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Messages/TelegramEngineMessages.swift` (accessors)
- Test: `submodules/TelegramCore/Tests/StateSync/TranscriptionModelsTests.swift` (in `//submodules/TelegramCore:TelegramCoreTests`)
- Modify: `third-party/tinyasr/CLAUDE.md` ("Bumping the submodule": raise `transcriptionModelsClientVersion` when the
  bump is one newer model files may need). Ruling: the constant lives in TelegramCore, which sends it and can't import
  the engine; the tinyasr guide points to it.

**Interfaces:**
- Produces:
  ```swift
  public final class CachedTranscriptionModels: Codable, Equatable {
      public struct Model: Codable, Equatable { public let file: TelegramMediaFile.Accessor; public let languages: [String]; public let version: Int32 }
      public let clientVersion: Int32      // the version the list was asked with
      public let models: [Model]
  }
  /// The speech library version this build sends (spec: raised with any tinyasr/tinylid bump newer files may need;
  /// `third-party/tinyasr/CLAUDE.md` says so).
  public let transcriptionModelsClientVersion: Int32 = 1
  func managedSynchronizeTranscriptionModels(postbox: Postbox, network: Network) -> Signal<Never, NoError>   // hourly
  /// What is stored after a request: the answer (an empty one included), or the stored list when it failed (nil).
  func nextStoredTranscriptionModels(stored: CachedTranscriptionModels?, answer: [TelegramEngine.Messages.TranscriptionModel]?, clientVersion: Int32) -> CachedTranscriptionModels?
  public extension TelegramEngine.Messages {
      func cachedTranscriptionModels() -> Signal<CachedTranscriptionModels?, NoError>   // updates as the entry changes
      func refreshTranscriptionModels() -> Signal<Never, NoError>                       // Debug Settings ▸ Refresh List
  }
  ```
  Files are stored as FlatBuffers data, as `AvailableMessageEffects.MessageEffect` does (`encodeFileItem`).
  `getTranscriptionModels` (existing) stays. An empty answer is stored as an empty list.
- [ ] **Step 1: Write the failing tests**:
  - `testTheListRoundTrips`: encode then decode gives an equal list, files included;
  - `testAFailedRequestKeepsTheStoredList`: `nextStoredTranscriptionModels(stored: x, answer: nil, …) == x`;
  - `testAnEmptyAnswerReplacesIt`: an empty answer is stored as an empty list.
- [ ] **Step 2: Run them.** `Make.py test --target //submodules/TelegramCore:TelegramCoreTests`. Expected: FAIL to compile.
- [ ] **Step 3: Implement**: the poll as `managedSynchronizeAvailableMessageEffects` (request → transaction →
  `putItemCacheEntry` → `suspendAwareDelay` hour → `restart`), without a hash.
- [ ] **Step 4: Run them, then `Make.py test --suite sync`** (this touches `Sources/State/`). Expected: green.
- [ ] **Step 5: Commit**: "TelegramCore: sync and store the speech model list".

### Task 8: App side: bind the library to the account; the languages from the list; no embedding

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationModels.swift`,
  `ChatInputDictationLanguages.swift` (the embedding already went in Task 2)
- Create: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationModelFetcher.swift`
- Modify: `submodules/TelegramUI/Sources/AppDelegate.swift` (bind once the shared context exists; not `#if DEBUG`)
- Modify: `Tests/ChatInputDictationLanguagesTests.swift`, `Tests/ChatInputDictationModelsTests.swift`

**Interfaces:**
- Consumes: `SpeechModelLibrary`, `SpeechModelCatalog`, `CachedTranscriptionModels`.
- Produces:
  ```swift
  public enum ChatInputDictationModels {
      public static let library: SpeechModelLibrary          // folder Application Support/SpeechModels, isExcludedFromBackup
      public static let store: DictationModelStore           // locations read from library.catalog + localURL(for:)
      /// Follows the primary account's list (catalog, fetcher) and prunes by every logged-in account's (Review Focus 5).
      public static func bind(sharedContext: SharedAccountContext)
      public static var catalog: SpeechModelCatalog { get }  // main queue
      public static var isAvailable: Bool { get }             // catalog.offersLanguageChoice
  }
  public struct ChatInputDictationLanguages {
      public static func transcribedLanguages(system: [String], packLanguages: Set<String>, supportsTinyASR: Bool) -> [String]
      public static var transcribedLanguages: [String] { get }   // computed from the current catalog (no longer a launch-time let)
      public static var tinyASRLanguages: Set<String> { get }    // catalog.packLanguages when the device supports tinyasr, else []
  }
  final class ChatInputDictationModelFetcher: SpeechModelFetching   // TelegramMediaFile via context.engine (standalone FileMediaReference), progress from the resource status
  ```
- [ ] **Step 1: Write the failing tests.**
  - `testTranscribedLanguagesFollowThePacks`: system `["en-US","de-DE","ar-SA"]` with packs `["en","ru","uz"]` gives
    Apple's de and ar plus en, ru and uz. Without tinyasr support: de and ar only.
  - `testUzbekIsACandidateWhenAPackListsIt`, with `candidates(…, transcribedLanguages:)`.
- [ ] **Step 2: Run them.** `Make.py test --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`.
  Expected: FAIL to compile.
- [ ] **Step 3: Implement.**
  - `bind` subscribes to `sharedContext.activeAccountContexts`. The primary account's `cachedTranscriptionModels()`
    becomes `library.update(records:)` and its fetcher. The union of all accounts' document ids feeds
    `library.prune(keeping:)`, run only when every account's list is non-empty or known.
  - `store.refused` → `library.markRefused`.
  - Each list received is logged (`[Dictation] models list: …`, one line per record: languages, version, size).
  - `prepare(leadingLanguage:)` only loads files already present.
- [ ] **Step 4: Run them, and build the app** (`make.sh build … --buildNumber=1 --configuration=debug_sim_arm64`).
  Expected: green; `unzip -l bazel-bin/Telegram/Telegram.ipa | grep -E '\.tzf|tinylid|silero'` prints nothing.
- [ ] **Step 5: Commit**: "Dictation: models from the server's list; the bundled models go".

### Task 9: Debug Settings ▸ Speech Models

**Files:**
- Create: `submodules/DebugSettingsUI/Sources/SpeechModelsDebugController.swift`
- Modify: `submodules/DebugSettingsUI/Sources/DebugController.swift`: a row `speechModels`, stable id **90**, in the
  experiments section after `tinyASRTranscription` (89). `DebugController` already imports `ChatInputDictation`.

**Interfaces:**
- Consumes: `ChatInputDictationModels.library`, `context.engine.messages.cachedTranscriptionModels()` /
  `refreshTranscriptionModels()`.
- Produces: an `ItemListController` and two actions.
  - **Each row is a record:** `languages`, `v<version>`, size in MB, and "downloaded", "not downloaded" or "refused".
  - **The actions:** "Delete Downloaded" (`library.deleteAll()`) and "Refresh List".
- [ ] **Step 1: Build, install on K3, and open the screen.** Expect the seven records. "Delete Downloaded" empties the
  "downloaded" marks; "Refresh List" logs a request. (UI only; no unit test, as for the other Debug Settings screens.)
- [ ] **Step 2: Commit**: "Debug Settings: Speech Models".

### Task 10: The dictation downloads, with "Downloading… N%"

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationSession.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift`
  (`placeholderOverride`), `ChatTextInputPanelNode.swift` if the placeholder needs a relayout on progress
- Modify: `Telegram/Telegram-iOS/en.lproj/Localizable.strings` (`"Chat.Dictation.Downloading" = "Downloading… %@%";`)
- Create: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationDownloadText.swift`
  (pure, testable)
- Test: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Tests/ChatInputDictationDownloadTextTests.swift`

**Interfaces:**
- Consumes: `ChatInputDictationModels.library/catalog/store`, `TinyASRRecognizer.make(language:pack:…)`, the
  cancellable maker (Task 6).
- Produces:
  ```swift
  public final class ChatInputDictationSession {
      /// 0...1 while a model downloads for this dictation, nil otherwise; main queue.
      public var downloadProgressUpdated: ((Double?) -> Void)?
  }
  public enum ChatInputDictationDownloadText {
      /// "Downloading… 40%" from the format string; whole percent, floored, 0...100. Public: the message nodes use it.
      public static func text(format: String, progress: Double) -> String
  }
  ```
- [ ] **Step 1: Write the failing test** `testPercentIsFlooredAndClamped`: `0.399` gives "Downloading… 39%", `1.2`
  gives 100%, and `-0.1` gives 0%.
- [ ] **Step 2: Run it.** Expected: FAIL to compile.
- [ ] **Step 3: Implement the session.**
  - **The catalog snapshot.** The session takes `ChatInputDictationModels.catalog` at `start()` and uses it for the
    whole dictation (Review Focus 4).
  - **Before `begin()`:** `library.ensure([languageIdentifier, voiceActivity])`, with progress reported. The audio
    stays in the recording tap meanwhile, as during the permission prompt.
  - **Stop and Bin while that runs:** Stop calls `audio.stopListening()` and `begin` finishes it. Bin calls
    `request.release()`.
  - **A failed ensure:** `.unavailable`.
  - **`modelLabels`** come from the loaded tinylid's labels.
  - **`makeRecognizer` for a pack language:** `catalog.pack(for:)`, then `library.ensure([pack])` with progress, then
    `TinyASRRecognizer.make`. It returns `request.cancel` as the maker's cancel.
  - **Apple languages:** unchanged.
- [ ] **Step 4: Implement the panel.** `placeholderOverride` returns the download text while progress isn't nil, else
  "Listening…". Progress changes refresh the placeholder. Ruling (ledger): during a switch the old text stays, and the
  progress isn't drawn over it. The dictation spec's "progress shown" is met by the placeholder before any text.
- [ ] **Step 5: Run the app tests, build, install on K3, and check by hand.**
  1. Debug Settings ▸ Speech Models ▸ Delete Downloaded (Task 9).
  2. Dictate in English. Expect "Downloading… N%", then the text.
  3. Record the screen (`simctl io recordVideo`) and read the frames for the progress line.
  4. Read `log show` for the `[Dictation]` download lines.
- [ ] **Step 6: Commit**: "Dictation: download tinylid, the VAD and the pack on first use, with the progress".

### Task 11: Message transcription downloads, with the progress in the bubble

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription/Sources/LocalMessageTranscription.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift`,
  `submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift`
- Modify: `Sources/LocalMessageTranscriptionGate.swift` (doc: models = the list's tinylid and VAD)

**Interfaces:**
- Consumes: `MessageTranscriber(…prepare:…)` (Task 6), `ChatInputDictationModels.library/catalog` (Task 8),
  `ChatInputDictationDownloadText` (Task 10; the nodes reach it through `ChatMessageLocalTranscription`, which imports
  `ChatInputDictation`).
- Produces:
  ```swift
  public extension LocalMessageTranscription {
      /// 0...1 while the message's job downloads a model, nil otherwise.
      func downloadProgress(messageId: EngineMessage.Id) -> Signal<Double?, NoError>
  }
  ```
- [ ] **Step 1: No new unit test.** `ChatMessageLocalTranscription` has no test target. The progress and the
  server fallback it relays are pinned by Task 6's `testPrepareIsAskedForEachStepInOrder` and
  `testPrepareFailingGoesToTheServer`. This task is verified on K3 (Step 4).
- [ ] **Step 2: Implement.**
  - `isEnabled` uses `ChatInputDictationModels.isAvailable`.
  - `prepare` maps `.languageChoice` / `.pack(language)` to `library.ensure` with a semaphore on the transcriber's
    queue.
  - A failed ensure gives `.server(.noModel)`, so the job goes to the server.
  - A dictation cancelling the job releases its request, so the download continues.
- [ ] **Step 3: Implement the nodes.** While `downloadProgress` isn't nil and no text is stored, the transcription
  area shows the download text in the secondary text colour, where the text will appear. The node relayouts on each
  change.
- [ ] **Step 4: Build, install on K3, Delete Downloaded (Task 9), transcribe a voice message, and record frames.**
  Expected: "Downloading… N%" in the bubble, then the text; `[Transcription]` download lines in `log show`.
- [ ] **Step 5: Commit**: "Message transcription: download the models on first use, with the progress in the bubble".

### Task 12: Measurements on v12, guides, the release check

**Files:**
- Modify: `Tests/CandidateAccuracyMeasurement.swift`: add pairs en/es, ru/uz, en/fa and en/km.
- Modify: `Tests/MessageRouteMeasurement.swift`: the pack languages and the neighbours be, ca, gl, de, tg, ps, ar,
  kk, ky, th, lo.
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`: model delivery, `other`, and
  the "Measurements" tables, dated 2026-11-xx, the v7 ones kept as history.
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation*/` guides that mention embedding, and the root
  `CLAUDE.md`'s "Composer dictation engine" line (drop "models embedded in debug builds only").

- [ ] **Step 1: Fetch FLEURS dev** for the new codes with the stage-1 fetch script (the engine guide names it). Run
  both measurements with `TINYLID_MEASURE_DIR` (their doc comments have the commands).
- [ ] **Step 2: Apply the spec's bars.**
  - The dictation's 0.1 floor and shares stay unless a bar in the engine guide fails.
  - The message floor stays 0.5 unless a pack language drops under 90% or a neighbour goes over 5%.
  - A neighbour that no floor holds is recorded as a miss (decision 12).
  - Any change of a tunable is its own commit, with its table.
- [ ] **Step 3: One release build** (`--configuration=release_sim_arm64`). Run `unzip -l` on its `.ipa`. Expected: no
  `.tzf`, `tinylid`, `silero` entries.
- [ ] **Step 4: Commit** the measurement code, the tables and the guides: "Dictation guide: tinylid v12 measured; the
  models come from the server".
