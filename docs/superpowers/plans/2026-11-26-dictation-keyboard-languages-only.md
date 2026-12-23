# Dictation hears only the person's languages — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Under Auto-Detect, tinylid's list is the keyboards' languages, the system language and the languages of
models on the device (each only if a model writes it), then the close-language fold; a remembered language outside it
doesn't start a dictation.

**Architecture:** `SpeechRouting` builds the list from what the session gives it (keyboard languages, system language)
and what it knows (downloaded packs); `closeFolds` works on that list; the session wires both.

**Tech Stack:** Swift; XCTest (engine host tests, ChatInputDictation iOS tests).

**Spec:** `docs/superpowers/specs/2026-11-26-dictation-keyboard-languages-only-design.md`

## Global Constraints

- Only `identification == .any`; Auto-Detect off, a picked language, `otherFallback`, messages, Story captions unchanged.
- No private API; keyboards from `UITextInputMode` as today (`ChatInputDictationLanguages.keyboardLanguages`).
- Warnings are errors.

## Review Focus

1. No keyboard language a model writes and a system language none writes: the list is just the downloaded models'
   languages (or empty: tinylid then answers only `other`) — Task 1 test.
2. A downloaded pack's other languages are listed (en-ru-uk downloaded: en, ru, uk) and the close fold still drops uk
   for a Russian keyboard — Task 1 test.
3. A remembered language outside the list is dropped, inside it kept (folded first) — Task 2, by review.
4. The system language that is also a keyboard language is listed once — Task 1 test.

---

### Task 1: Engine — the list and the fold over it

**Files:** `ChatInputDictationEngine/Sources/SpeechRouting.swift`; tests `Tests/SpeechRoutingTests.swift`,
`Tests/DictationReplayTests.swift`; docs `CLAUDE.md` (Dictation step 2), comments in `TinyLIDIdentifier.swift` and
`TinyLibrariesTests.swift` that name the old property.

**Interfaces (Produces):**
- `SpeechRouting.identifiableLanguages(keyboardLanguages: [String], systemLanguage: String?) -> [String]`: keyboard
  languages in order, then `systemLanguage`, then the languages each downloaded pack writes (`written(by:)`, packs'
  order); once each; only those `packWrites`. Replaces the property `identifiableLanguages`.
- `SpeechRouting.closeFolds(among languages: [String], keyboardLanguages: [String], closeLanguage:) -> [String: String]`:
  as today but over `languages`. `identifiableLanguages(folding:)` goes (callers filter).

- [ ] **Step 1: failing tests** (SpeechRoutingTests; packs en-ru-uk, en-es-it-pt, uz-v3 as the file's `routing(...)`):
```swift
func testTinylidHearsTheKeyboardsTheSystemAndTheDownloadedModels()
// routing(candidates: ["ru"], downloaded: [esitpt]).identifiableLanguages(keyboardLanguages: ["ru", "be"], systemLanguage: "en")
//   == ["ru", "en", "es", "it", "pt"]          // be: no model; en once (system, and en-es-it-pt writes it)
func testNothingDownloadedAndNoKeyboardAModelWritesLeavesTheSystemLanguage()
// routing(candidates: []).identifiableLanguages(keyboardLanguages: ["be"], systemLanguage: "en") == ["en"]
// routing(candidates: []).identifiableLanguages(keyboardLanguages: [], systemLanguage: "be") == []
func testADownloadedModelsCloseLanguageStillFolds()
// routing(candidates: ["ru"], downloaded: [enru]): list = identifiableLanguages(keyboardLanguages: ["ru"], systemLanguage: nil) == ["ru", "en", "uk"]
// closeFolds(among: list, keyboardLanguages: ["ru"], closeLanguage: close) == ["uk": "ru"]
```
Rewrite the four existing fold tests and `testTinylidIsRestrictedToTheCandidatesAndEveryLanguageAPackWrites` (drop it:
the rule it pinned is gone) onto the new signatures; the replay test builds its list with the new function
(keyboards en, ru; system nil; downloaded = every pack, as the replay runs them) and still writes uk.wav in Russian.
- [ ] **Step 2: run, see them fail** — `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors --test_timeout=2400 --test_filter=SpeechRoutingTests`. Expected: build fails on the new names.
- [ ] **Step 3: implement**, then **Step 4:** SpeechRoutingTests, DictationReplayTests (the uk test), then the suite.
  Expected: all pass (319 less the dropped test plus the new ones; one skipped).
- [ ] **Step 5: commit** with the docs.

### Task 2: The session

**Files:** `ChatInputDictation/Sources/ChatInputDictationSession.swift` (begin's `.any` case), comment in
`ChatInputDictationLanguages.swift` (`Identification.any`).

- [ ] **Step 1:** in `.any`: `keyboardLanguages` as today; `systemLanguage = Locale.preferredLanguages.first` as a label
  (`DictationLanguageLabel.label(forIdentifier:)`); `listed = routing.identifiableLanguages(keyboardLanguages:systemLanguage:)`;
  folds over `listed`; tinylid restricted to `listed` less the folds; `configuration.remembered` = the remembered label
  folded, kept only if in that list; the log line names the list and folds.
- [ ] **Step 2:** ChatInputDictationTests, ChatTextInputPanelNodeTests, app build. Expected: pass, `exit 0`.
- [ ] **Step 3:** on K2 with ru.wav in the Telegram chat: a dictation writes Russian (keyboards en, ru). Commit.
