# Word highlighting while an on-device transcription plays, Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** While a voice or video message plays with its on-device transcription expanded, the word at the playback
position shows in the accent color, earlier words in full color, later words dimmed. Not playing: plain text.

**Architecture:**
- **The timings:** tinyasr's per-word timings already come out of the whole-file mode. `MessageTranscriber` returns
  them, and the app stores them with the final text in the message's local derived data (a merged key). They're a
  value type in the engine, which maps a time to a word and words to ranges, host-tested.
- **The display:** `ChatMessageInteractiveFileNode` draws the transcription for voice and video messages. While
  playing, it recolors only its text node when the word changes, never the bubble's layout.

**Spec:** a small change, approved in chat on 2026-11-11, extending
`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`:
- the look as described: the current word in `mediaActiveControlColor`, earlier words full color, later words at
  about half alpha;
- nothing when not playing;
- only on-device transcriptions, which are the only ones with timings;
- seeking and speed follow, being in media time.

## Global Constraints

- Branch, commit and Postbox rules as in `docs/superpowers/plans/2026-11-11-tinyasr-message-transcription.md`.
- `HOST_TEST` and `MAKE_BUILD` as there.
- **No change to the bubble's size or layout:** the recolored text has the same font and constraints.
- **The derived data is merged,** never replaced: `storeLocallyDerivedData` replaces the whole attribute, so a one-key
  variant is added to TelegramCore beside it.
- **Visual verification from recorded frames,** per the root `CLAUDE.md`.

---

### Task 1: The timings in the engine

**Files:**
- Create: `…/ChatInputDictationEngine/Sources/TranscriptionWordTimings.swift`,
  `…/Tests/TranscriptionWordTimingsTests.swift`
- Modify: `MessageTranscriber.swift` (`.transcribed` carries the words), `MessageTranscriptionScheduler.swift`
  (`store` carries them), and their tests

**Interfaces — produces:**
```swift
public struct TranscriptionWordTimings: Codable, Equatable {
    public var words: [String]
    public var startMilliseconds: [Int32]
    public var endMilliseconds: [Int32]
    public init(words: [TinyASRWord])
    /// Words [0, spoken) are spoken; `current` is the one being said. Before the first word: (nil, 0); past the last
    /// word's end + 0.3 s: (nil, count).
    public func position(at seconds: Double) -> (current: Int?, spoken: Int)
    /// Each word's UTF-16 range in `text`, found in order; nil when a word isn't found (the shown text isn't this one,
    /// e.g. a translation).
    public func ranges(in text: String) -> [NSRange]?
}
// MessageTranscriber.Outcome: case transcribed(language: String, text: String, words: [TinyASRWord])
// MessageTranscriptionScheduler: store: (Key, String, [TinyASRWord], Bool) -> Void (empty words for partial text)
```

- [ ] **Step 1: The failing tests.**
  - **Position:** words a, b, c at 0.0–0.4, 0.5–0.9 and 1.0–1.3 s.
    - `position(at: -0.1)` is (nil, 0); `at: 0.2` is (0, 0); `at: 0.45` is (0, 0), the gap keeping the last word;
      `at: 0.6` is (1, 1); `at: 1.25` is (2, 2); `at: 1.7` is (nil, 3).
  - **Ranges:** `ranges(in: "a, b c")` for the words "a," "b" "c" gives [0..<2, 3..<4, 5..<6]. A text that lacks a word
    gives nil.
  - **Codable:** a round trip through `JSONEncoder` / `JSONDecoder` gives the same value.
  - **The transcriber:** the existing `testRussianIsTranscribedLocally` also checks the outcome's words: their count
    equals the text's space-separated count, and the starts never decrease.
- [ ] **Step 2: Run them to see them fail.**
- [ ] **Step 3: Implement.** Find the current word with a binary search on the starts.
- [ ] **Step 4: Run the whole suite to see it pass.**
- [ ] **Step 5: Commit:** `Message transcription: per-word timings in the engine`.

### Task 2: Store them, and highlight while playing

**Files:**
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Messages/TelegramEngineMessages.swift`: add
  `storeLocallyDerivedData(messageId:key:value: CodableEntry?)`, which merges one key and removes it when the value is
  nil.
- Modify: `…/ChatMessageLocalTranscription/Sources/LocalMessageTranscription.swift`:
  - store the timings under `"tinyasr.wordTimings"` with the final text;
  - expose `public static func wordTimings(_ message: EngineMessage) -> TranscriptionWordTimings?`, which reads them back.
- Modify: `…/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift`.

**The node:**
- **Keep the latest text arguments:** when the transcription text is applied, keep the font, the shown string and the
  constrained width, plus the timings and ranges (`ranges(in:)` on the shown string). Keep nothing when there are no
  timings, the text is pending, or the ranges are nil.
- **A highlight tick (1/30 s)** runs only while there's highlighting to do: the player status is `.playing`, the
  transcription is expanded, and the ranges exist. Each tick:
  - the position is `status.timestamp + (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate`;
  - when `position(at:)` changes, rebuild the attributed string: earlier words `primaryTextColor`, the current word
    `mediaActiveControlColor`, later words `primaryTextColor` at 0.5 alpha;
  - lay out and apply only `textNode`, with `TextNode.asyncLayout(self.textNode)` and the kept arguments.
- **When it stops** (not playing, collapsed, the message changes): put the plain string back once, and stop the tick.

- [ ] **Step 1: TelegramCore merge function and the service store/read** (no unit test: a TelegramCore transaction
  helper. It's exercised by the K3 check).
- [ ] **Step 2: The node's highlight state and tick.**
- [ ] **Step 3:** `MAKE_BUILD`, then `HOST_TEST`. Expected: build exit 0; all tests pass.
- [ ] **Step 4: Commit:** `Message transcription: highlight the word being played`.

### Task 3: K3 check, guides, final review (also closes the transcription plan's Task 6)

- [ ] **Step 1: Install and transcribe.** Install on K3 (md5 check), and ask the user to transcribe a Russian or
  English voice message again (the old result has no timings) and play it. Record the simulator meanwhile
  (`simctl io recordVideo`).
- [ ] **Step 2: Check the frames** (`tools/animation_sheet.py`): the highlighted word moves forward with playback;
  pausing shows plain text; a server-transcribed message never highlights.
- [ ] **Step 3: Guides:**
  - the engine's `CLAUDE.md`: message transcription's flow, its tunables, the word highlighting and the in-app runs;
  - the root `CLAUDE.md` engine line;
  - the transcription spec's status;
  - the memory file.
- [ ] **Step 4: The final review,** one fresh reviewer over the transcription plan and this one (`review-package` from
  f4a60c7e11), then fixes, then finishing.
