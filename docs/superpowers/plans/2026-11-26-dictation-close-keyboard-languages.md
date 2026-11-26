# Dictation: close language folded onto the keyboard's — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Under Auto-Detect, a language without a keyboard that tinylid counts as close to a keyboard language on the
same tinyasr model is left out of tinylid's list, so its speech is identified (and written) as the keyboard's language.

**Architecture:** The engine gains closeness from the loaded tinylid model (`tinylid_restrict` of a one-hot vector) and a
pure rule on `SpeechRouting` that names the folds; the dictation session computes the keyboard languages, takes the
folds out of tinylid's restriction list, and folds a remembered language the same way.

**Tech Stack:** Swift, the vendored tinylid C API, XCTest (engine host tests on macOS, ChatInputDictation iOS tests).

**Spec:** `docs/superpowers/specs/2026-11-26-dictation-close-keyboard-languages-design.md`

## Global Constraints

- Close languages only: tinylid's own groups, never a list of ours; no change to the tinylid submodule.
- A fold needs a keyboard language K close to L **and a model writing both L and K**.
- Keyboard languages: the keyboard up and all enabled keyboards (not only the first 4 candidates), as tinylid labels,
  only those a pack writes.
- Only under Auto-Detect (`ChatInputDictationLanguages.identification == .any`); Auto-Detect off, a picked language,
  messages and Story captions unchanged.
- Warnings are errors; Swift 6.4: no `[weak x]` in a local non-escaping closure that also captures a `var`.

## Review Focus

1. A Ukrainian keyboard and no Russian one: Russian speech folds onto Ukrainian (the rule is symmetric) — Task 1 test.
2. Both Russian and Ukrainian keyboards: nothing folds — Task 1 test.
3. A keyboard language no pack writes (Belarusian) is never a fold target — Task 2 test (the keyboard list filter).
4. A pack language tinylid has no class for: no fold, no crash — Task 1 test.
5. A remembered Ukrainian with a Russian keyboard starts in Russian — Task 2, by review (the session isn't host-testable).

---

### Task 1: Engine — closeness and the fold rule

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Sources/TinyLIDModel.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Sources/SpeechRouting.swift`
- Test: `.../ChatInputDictationEngine/Tests/TinyLibrariesTests.swift`, `.../Tests/SpeechRoutingTests.swift`,
  `.../Tests/DictationReplayTests.swift`
- Docs: `.../ChatInputDictationEngine/CLAUDE.md` (Dictation step 2, the §7.2 paragraph)

**Interfaces:**
- Produces: `TinyLIDModel.closeLanguage(of language: String, among languages: [String]) -> String?` — the language of
  `languages` that `restricted` gives all of `language`'s probability to; nil when it goes to `other`, when `language`
  is in `languages`, or when the model has no class for it.
- Produces: `SpeechRouting.closeFolds(keyboardLanguages: [String], closeLanguage: (String, [String]) -> String?) -> [String: String]`
  — for each of `identifiableLanguages` not in `keyboardLanguages`: the keyboard languages (≠ L) that some pack writes
  together with L; when any, `closeLanguage(L, them)`, kept only if it is one of them.
- Produces: `SpeechRouting.identifiableLanguages(folding folds: [String: String]) -> [String]` — `identifiableLanguages`
  without the folds' keys, order kept.

- [ ] **Step 1: Write the failing tests**

TinyLibrariesTests (real model, `TestResources.tinylidModelURL`):
```swift
func testUkrainianIsCloseToRussian()      // closeLanguage(of: "uk", among: ["en", "ru"]) == "ru"
func testSpanishIsCloseToNoneOfEnglish()  // closeLanguage(of: "es", among: ["en"]) == nil
func testMalayIsCloseToIndonesian()       // closeLanguage(of: "ms", among: ["id"]) == "id"
func testAListedLanguageOrAnUnknownOneIsNotFolded() // (of: "ru", among: ["ru"]) == nil; (of: "zz", among: ["ru"]) == nil
```
SpeechRoutingTests (packs en-ru-uk, en-es-it-pt, uz-v3 as the file's `routing(...)`; fake closeness
`{ l, among in ["uk": "ru", "ru": "uk"][l].flatMap { among.contains($0) ? $0 : nil } }`):
```swift
func testUkrainianFoldsOntoARussianKeyboard()        // keyboards ["en","ru"] → ["uk": "ru"]; identifiableLanguages(folding:) has no "uk", keeps "es"
func testRussianFoldsOntoAUkrainianKeyboard()        // keyboards ["uk"] → ["ru": "uk"]
func testBothKeyboardsFoldNothing()                  // keyboards ["ru","uk"] → [:]
func testALanguageNotSharingAPackIsNotAskedAbout()   // keyboards ["en"], a fake recording each asked language → asked == ["ru", "uk", "es", "it", "pt"] (no "uz": uz-v3 doesn't write en here)
```
DictationReplayTests: add a `restrictedTo: [String]? = nil` parameter to `dictate(...)` passed to
`TinyLIDIdentifier(store:restrictedTo:)`, then:
```swift
/// Ukrainian speech, keyboards en and ru, Auto-Detect: written in Russian (the user, 2026-11-26).
func testUkrainianWithARussianKeyboardIsWrittenInRussian()
// routing over TestResources.allPacks with candidates ["en","ru"]; folds from closeFolds(keyboardLanguages: ["en","ru"],
// closeLanguage: the real model's closeLanguage); restrictedTo: routing.identifiableLanguages(folding: folds)
// XCTAssertEqual(folds["uk"], "ru"); XCTAssertEqual(outcome.confirmed, ["ru"]);
// XCTAssertEqual(outcome.routes.last, .pack(TestResources.pack("en-ru-uk"), languages: ["ru"]))
```

- [ ] **Step 2: Run them to see them fail**

Run: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors --test_timeout=2400 --test_filter=TinyLibrariesTests`
Expected: build fails, `closeLanguage` / `closeFolds` not found.

- [ ] **Step 3: Implement the three Produces in `TinyLIDModel.swift` and `SpeechRouting.swift`**

`closeLanguage`: a one-hot scores dictionary for `language`, `restricted(_:to:)`, the listed language holding more than
0.5. `closeFolds` iterates `identifiableLanguages` (packs' order kept); "writes together" uses `written(by:)`.

- [ ] **Step 4: Run them to see them pass, then the whole engine suite**

Run each class with `--test_filter=TinyLibrariesTests`, `SpeechRoutingTests`, `DictationReplayTests`, then the suite without a filter.
Expected: all pass (the suite was 310 with one skipped; `testAFallbackChangesNothingForEnglishThenRussian` is known
timing-flaky under load — rerun it alone before calling it a failure).

- [ ] **Step 5: Docs and commit**

Engine `CLAUDE.md`, Dictation step 2: one sentence on the fold (a close language with no keyboard, on a model that
writes a keyboard language, is left out of the list; `SpeechRouting.closeFolds`). Commit the engine files.

### Task 2: The session folds under Auto-Detect

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationLanguages.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Sources/ChatInputDictationSession.swift`
- Test: `submodules/TelegramUI/Components/Chat/ChatInputDictation/Tests/ChatInputDictationLanguagesTests.swift`

**Interfaces:**
- Consumes: Task 1's `closeLanguage`, `closeFolds`, `identifiableLanguages(folding:)`.
- Produces: `ChatInputDictationLanguages.keyboardLanguages(currentKeyboard: String?, keyboards: [String], written: Set<String>) -> [String]`
  — labels (`DictationLanguageLabel.label(forIdentifier:)`) of the keyboard up then the keyboards, once each, skipping
  `""`, `"emoji"`, `"dictation"`, and any label not in `written`.

- [ ] **Step 1: Write the failing test**

```swift
func testTheKeyboardLanguagesAreAllKeyboardsAPackWrites() {
    let languages = ChatInputDictationLanguages.keyboardLanguages(currentKeyboard: "ru-RU", keyboards: ["en-US", "emoji", "be-BY", "ru-RU", "es-ES", "fr-FR", "de-DE"], written: ["en", "ru", "uk", "es", "fr", "de"])
    XCTAssertEqual(languages, ["ru", "en", "es", "fr", "de"])  // 5: not capped at the candidates' 4; no "be"
}
```

- [ ] **Step 2: Run it to see it fail**

Run: `zsh .superpowers/sdd/designer-port/squash/make.sh test <log> --target //submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`
Expected: build fails, `keyboardLanguages` not found.

- [ ] **Step 3: Implement `keyboardLanguages`, then the session**

- `prepareLanguageChoice` passes the loaded model on: `begin(tinylid: TinyLIDModel?)` (today its completion ignores
  it).
- In `begin`'s `.any` case: `folds = routing.closeFolds(keyboardLanguages: keyboardLanguages(currentKeyboard:keyboards:written: tinyASRLanguages), closeLanguage: tinylid.closeLanguage(of:among:))`
  (no model: no folds); restrict to `routing.identifiableLanguages(folding: folds)`; log
  `"tinylid restricted to \(languages), folded \(folds)"` through `self.log`.
- `configuration.remembered = self.remembered.map { folds[$0] ?? $0 }` (Review Focus 5), set after the folds.

- [ ] **Step 4: Run the tests, then the app build**

Run: the ChatInputDictationTests command above, and `ChatTextInputPanelNodeTests`; then
`zsh .superpowers/sdd/designer-port/squash/make.sh build <log> --continueOnError --buildNumber=1 --configuration=debug_sim_arm64`.
Expected: all pass (ChatInputDictationTests 109), `Build completed successfully`, `exit 0`.

- [ ] **Step 5: Commit**
