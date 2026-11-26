# Story Captions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A "Captions" sticker in the story editor that transcribes the video's audio on-device and shows the spoken
words in sync with playback, styled and correctable by the author, baked into the exported video.

**Architecture:** A pure, host-testable module (`StoryCaptionsModel`) maps (words, style, time) to a frame state and
draws it with CoreText. The canvas view (display link) and a new composer entity (per exported frame) both call it, so
preview and export match by construction. Transcription goes straight to `MessageTranscriber` with the shared speech
models.

**Tech Stack:** Swift, CoreText/CoreGraphics, AVFoundation (`AVAssetReader`), ComponentFlow (editor UI), Bazel
(`swift_library`, host `swift_test`), tinyasr via `ChatInputDictationEngine`.

**Spec:** `docs/superpowers/specs/2026-11-23-story-captions-design.md`

## Global Constraints

- Word timings are seconds in **main-asset time**; nothing re-bases them.
- Languages: en, ru, uk, es, it, pt, uz, fa, km. No server fallback: `.server(_)` means "unsupported".
- Gates: `ChatInputDictationModels.isOfferedOnDevice(context:)`; transcription cap 300 s.
- Phrase rule: ends after `.`, `?`, `!`, `…`; at a pause ≥ 0.7 s; or when the next word would exceed 3 wrapped lines.
  A phrase is visible from its first word's start until `min(nextPhrase.start, lastWord.end + 1.5)`.
- Fades 0.15 s. Highlight's dimmed alpha 0.45. Entity width = 80% of the canvas width, not user-resizable.
- Animations: `words`, `typewriter`, `phrases`, `highlight`. Default on insert: `phrases`, white, `regular`.
- `StoryCaptionsModel` imports only Foundation, CoreGraphics, CoreText (it runs on macOS in tests). No UIKit there.
- MediaEditor builds with `-warnings-as-errors`.
- New `CodableDrawingEntity.EntityType` raw value goes **last**.
- New strings: English only, in `Telegram/Telegram-iOS/en.lproj/Localizable.strings` (the file has unrelated
  uncommitted edits: add lines, do not reformat).
- A view never writes its own `frame` (root `CLAUDE.md`, "View frame ownership").
- Swift 6.4: no `[weak x]` capture list on a non-escaping local closure that also captures a `var`.
- Commits go directly to `master`. The working tree has unrelated modified files: `git add` only the paths a task
  names, never `git add -A`.
- Simulator work only on iPhone 17 Pro `EA95FB21…` (resolve the full UDID with `xcrun simctl list devices | grep EA95FB21`).
- Build: the `Make.py build` command in root `CLAUDE.md`, prefixed with `source ~/.zshrc 2>/dev/null;`. Debug only.

## Review Focus

1. **A word with `start == end`, or an empty/whitespace `text`, from the engine** → typewriter must not divide by
   zero; the word shows fully at `start`; an empty word is dropped at load. (Task 2 tests.)
2. **Right-to-left and multi-scalar text (Persian is supported; emoji in corrections)** → typewriter reveals by
   grapheme cluster, never splitting one; lines lay out in the paragraph's natural direction. (Task 2 and 3 tests.)
3. **One word wider than the box** (a long URL-like token, large font size) → its line's font shrinks to fit; it is
   never clipped or pushed outside the box. (Task 1 test.)
4. **A trim range that excludes every word, or time before the first / after the last phrase** → empty state: export
   draws nothing, the editor still shows the nearest phrase dimmed while selected. (Task 2 test, Task 6 step.)
5. **Leaving the editor, or cancelling, while models download or audio is decoded** → the job stops, nothing is
   inserted, the models' hold is released, playback state is restored. (Task 7 test for cancellation, Task 8 step.)

---

## File Structure

| Path | Responsibility |
|---|---|
| `submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel/{BUILD,Sources/*.swift,Tests/*.swift}` | New module. `CaptionTypes.swift` (word, style enums), `CaptionsPhrasing.swift`, `CaptionsLayout.swift` (state at time), `CaptionsRenderer.swift` (CoreText). Host `swift_test` `StoryCaptionsModelTests`. |
| `MediaEditor/Sources/Drawing/DrawingCaptionsEntity.swift` | The entity (model + Codable). |
| `MediaEditor/Sources/Drawing/CodableDrawingEntity.swift` | New case. |
| `MediaEditor/Sources/MediaEditorComposerCaptionsEntity.swift` | Per-frame export. |
| `MediaEditor/Sources/MediaEditorComposerEntity.swift` | Branch in `composerEntitiesForDrawingEntity`. |
| `submodules/DrawingUI/Sources/DrawingCaptionsEntityView.swift` | Canvas view. |
| `submodules/DrawingUI/Sources/{DrawingEntitiesView,DrawingScreen,TextSettingsComponent}.swift` | Factory, time provider, style panel host. |
| `MediaEditorScreen/Sources/StoryCaptionsAudioReader.swift` | Asset audio → 16 kHz mono floats. |
| `MediaEditorScreen/Sources/StoryCaptionsTranscriber.swift` | Routing, model download, transcription. |
| `MediaEditorScreen/Sources/CaptionsEditScreen.swift` | Correction screen. |
| `MediaEditorScreen/Sources/MediaEditorScreen.swift`, `StickerPickerScreen/Sources/StickerPickerScreen.swift` | Tile, flow, overlay, toasts. |

(Paths without a prefix are under `submodules/TelegramUI/Components/`.)

---

### Task 1: `StoryCaptionsModel` — types and phrasing

**Files:**
- Create: `MediaEditor/StoryCaptionsModel/BUILD` (copy the shape of
  `ChatList/ChatListV2Model/BUILD`: one `swift_library` `StoryCaptionsModel`, one host `swift_test`
  `StoryCaptionsModelTests`; public visibility)
- Create: `MediaEditor/StoryCaptionsModel/Sources/CaptionTypes.swift`, `Sources/CaptionsPhrasing.swift`
- Test: `MediaEditor/StoryCaptionsModel/Tests/CaptionsPhrasingTests.swift`
- Modify: root `CLAUDE.md`, the host `swift_test` list in "Running tests": add
  `//submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests`

**Interfaces — Produces:**

```swift
public struct CaptionWord: Codable, Equatable { public var text: String; public var start: Double; public var end: Double }
public enum CaptionsAnimation: Int32, Codable, CaseIterable { case words, typewriter, phrases, highlight }
public enum CaptionsAlignment: Int32, Codable { case left, center, right }
public enum CaptionsBackground: Int32, Codable { case regular, filled, semi, stroke }
public struct CaptionsColor: Codable, Equatable { public var red, green, blue, alpha: CGFloat }
public struct CaptionsStyle: Equatable {
    public var animation: CaptionsAnimation; public var alignment: CaptionsAlignment
    public var background: CaptionsBackground; public var fontName: String?   // nil = system
    public var fontSize: CGFloat; public var color: CaptionsColor
}
public protocol CaptionsTextMeasurer {
    func width(of text: String, face: CaptionsFace, fontSize: CGFloat) -> CGFloat
    func lineHeight(face: CaptionsFace, fontSize: CGFloat) -> CGFloat
}
public enum CaptionsFace: Equatable { case system(bold: Bool), heavy, monospaced, named(String) }
public struct CaptionsPhrase: Equatable { public let words: Range<Int>; public let start: Double; public let end: Double }
public func captionsSanitizedWords(_ words: [CaptionWord]) -> [CaptionWord]   // drops empty/whitespace, clamps end >= start, sorts by start
public func captionsPhrases(words: [CaptionWord], fits: (Range<Int>) -> Bool) -> [CaptionsPhrase]
// `fits(range)` answers "do these words wrap into <= 3 lines"; phrase.end = min(next.start, lastWord.end + 1.5)
public func captionsWrap(words: [String], face: CaptionsFace, fontSize: CGFloat, width: CGFloat, measurer: CaptionsTextMeasurer) -> [[Int]]
// greedy line breaking; returns word indices per line; a single word wider than `width` gets its own line
```

- [ ] **Step 1: Write failing tests** with a fake measurer (`width = Double(text.count) * fontSize * 0.5`,
  `lineHeight = fontSize * 1.2`):

```swift
func testPunctuationEndsPhrase()      // ["Раз,", "два.", "Три"] → phrases 0..<2, 2..<3
func testPauseEndsPhrase()            // gap 0.69 s → one phrase; gap 0.70 s → two
func testLineCapEndsPhrase()          // fits returns false at 5 words → 0..<4, 4..<…
func testPhraseEndLinger()            // last word ends 2.0, next phrase starts 9.0 → end == 3.5; next starts 2.4 → end == 2.4
func testEllipsisAndQuestionEnd()     // "что…", "да?" each end a phrase
func testSanitizeDropsEmptyAndClamps()// [" ", "a"(start 1,end 0.5)] → ["a"] with end == 1
func testWrapGreedy()                 // width 100, fontSize 20 (10/char): ["aaaa","bbbb","cc"] → [[0,1],[2]]  (space counts 1 char)
func testWrapOversizedWordOwnLine()   // a 30-char word at width 100 → its own line
```

- [ ] **Step 2:** Run `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests --test_output=errors` from the repo root. Expected: build failure (symbols missing).
- [ ] **Step 3:** Implement the types and the three functions.
- [ ] **Step 4:** Re-run. Expected: PASS.
- [ ] **Step 5:** Commit `Story captions: model types and phrasing` (the module directory + `CLAUDE.md`).

### Task 2: `CaptionsLayout` — the state at a time

**Files:**
- Create: `MediaEditor/StoryCaptionsModel/Sources/CaptionsLayout.swift`
- Test: `MediaEditor/StoryCaptionsModel/Tests/CaptionsLayoutTests.swift`

**Interfaces — Consumes:** Task 1. **Produces:**

```swift
public struct CaptionsFrameState: Equatable {
    public struct Run: Equatable { public let text: String; public let frame: CGRect; public let face: CaptionsFace
                                   public let fontSize: CGFloat; public let alpha: CGFloat }
    public var runs: [Run]          // one per visible word (typewriter: the revealed grapheme prefix)
    public var cursor: CGRect?      // typewriter only
    public var backgroundRects: [CGRect]   // one per line, for filled/semi
    public var isEmpty: Bool { runs.isEmpty }
}
public final class CaptionsLayout {
    public init(words: [CaptionWord], style: CaptionsStyle, width: CGFloat, measurer: CaptionsTextMeasurer)
    public let words: [CaptionWord]         // sanitized
    public let phrases: [CaptionsPhrase]
    public let boxSize: CGSize              // width × tallest phrase
    public func state(at time: Double, trimRange: Range<Double>?) -> CaptionsFrameState
    public func placeholderState(near time: Double) -> CaptionsFrameState   // nearest phrase, fully revealed, all alphas × 0.5
}
```

Rules the tests do not fully determine:
- A word is hidden by trim when `start >= trim.upperBound || end <= trim.lowerBound`.
- Faces: `words` → `.heavy`, text uppercased; `typewriter` → `.monospaced`; `phrases`/`highlight` → `.named(fontName)`
  or `.system(bold: true)`.
- `words` per-line fitting: wrap at `style.fontSize`, then scale each line's font so the line fills the box width,
  clamped to `[0.6, 2.5] × style.fontSize`. Any other animation: a line wider than the box (one oversized word) scales
  down to fit.
- Alpha ramps are linear over 0.15 s and quantized to 1/16 so equal-looking frames compare equal.
- `highlight`: phrases `2k` and `2k+1` are stacked (gap = half a line height); the pair is visible from the first's
  start to the second's end (per the phrase-end rule); the phrase containing `time` has alpha 1, the other 0.45. An odd
  last phrase shows alone.
- `typewriter`: characters of a word appear evenly over `[start, end]` by grapheme cluster; `start == end` reveals the
  word at once; the cursor sits after the last revealed grapheme.
- Runs are positioned inside `boxSize` by `style.alignment`, vertically centred.

- [ ] **Step 1: Write failing tests** (fake measurer from Task 1; words `a`(0–0.5) `b`(0.5–1.0) `c.`(1.0–1.5), then
  `d`(3.0–3.4)):

```swift
func testPhrasesWholePhraseVisible()     // phrases @0.2: 3 runs; @0.0 alpha 0, @0.075 alpha 0.5, @0.15+ alpha 1
func testPhraseReplacedByNext()          // phrases @3.1: one run "d"
func testNothingBetweenPhrases()         // phrases @3.0-ε after linger end 3.0 → state at 2.99 is… phrase 1 ends min(3.0, 1.5+1.5)=3.0 → @2.99 visible, and with d at 4.0 → @3.5 isEmpty
func testWordsAccumulate()               // words @0.6: runs "A","B" (uppercased), "B" alpha < 1; @1.6: three runs alpha 1
func testWordsLineFitting()              // one-word line fontSize == 2.5×base (clamped); a line filling the width keeps base
func testTypewriterGraphemePrefix()      // word "ab" 0–1.0 @0.5 → run text "a"; cursor.minX == run.frame.maxX
func testTypewriterZeroDurationWord()    // start == end → full text at start, no NaN in frames
func testTypewriterDoesNotSplitGrapheme()// "👨‍👩‍👧é" → every state's text is a prefix on Character boundaries
func testHighlightPairAlphas()           // two phrases: @t in first → alphas 1 / 0.45; @t in second → 0.45 / 1
func testTrimHidesWords()                // trim 0.6..<10 → "a" absent from state @0.7; trim 5..<6 → isEmpty everywhere
func testPlaceholderNearestPhrase()      // near 2.0 → phrase 0 runs, alpha 0.5; never empty when words exist
func testEqualStatesWhenNothingChanges() // phrases @0.3 == @0.4
func testBoxHeightIsTallestPhrase()
func testOversizedWordShrinks()          // run.frame.maxX <= boxSize.width
func testRightAlignment()                // run.frame.maxX == boxSize.width for a short line
```

- [ ] **Step 2:** Run the Task 1 test command. Expected: build failure.
- [ ] **Step 3:** Implement `CaptionsLayout`. Lay out each phrase once in `init` (per-phrase line boxes); `state(at:)`
  only picks the phrase(s) and computes alphas/prefixes. No stored mutable state: it must be a pure function of time.
- [ ] **Step 4:** Re-run. Expected: PASS.
- [ ] **Step 5:** Commit `Story captions: layout and per-animation frame state`.

### Task 3: `CaptionsRenderer` — CoreText drawing

**Files:**
- Create: `MediaEditor/StoryCaptionsModel/Sources/CaptionsRenderer.swift`
- Test: `MediaEditor/StoryCaptionsModel/Tests/CaptionsRendererTests.swift`

**Interfaces — Produces:**

```swift
public struct CoreTextCaptionsMeasurer: CaptionsTextMeasurer { public init() }
public func captionsCTFont(face: CaptionsFace, fontSize: CGFloat) -> CTFont
public enum CaptionsRenderer {
    /// Top-left origin; `scale` = pixels per layout point.
    public static func draw(_ state: CaptionsFrameState, style: CaptionsStyle, in context: CGContext, size: CGSize, scale: CGFloat)
    public static func image(_ state: CaptionsFrameState, style: CaptionsStyle, size: CGSize, scale: CGFloat) -> CGImage?   // premultiplied BGRA, nil when state.isEmpty
}
```

Background styles follow `DrawingTextEntityView`'s look (read its drawing of `.filled` / `.semi` / `.stroke` and
mirror colours and corner radius): `filled` = rounded rects in `color` with text in black or white by luminance;
`semi` = black 50% rounded rects; `stroke` = text outline; `regular` = text with a soft shadow.

- [ ] **Step 1: Write failing tests:**

```swift
func testImageNilForEmptyState()
func testDrawsOpaquePixelsInsideRunFrame()   // render "Hello" white regular; alpha > 0 somewhere inside run.frame×scale, alpha == 0 in a far corner
func testAlphaScalesInk()                    // run alpha 0.5 → max pixel alpha ≈ half of alpha-1 render (±10%)
func testFilledBackgroundCoversLineRect()
func testMeasurerMatchesDrawnWidth()         // CoreText measurer width within 1 pt of the drawn ink's bounding width
func testRTLLineDrawsInsideBox()             // Persian phrase through CaptionsLayout + renderer: ink bbox ⊆ box
```

- [ ] **Step 2:** Run. Expected: build failure. **Step 3:** Implement. **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `Story captions: CoreText renderer`.

### Task 4: `DrawingCaptionsEntity` and persistence

**Files:**
- Create: `MediaEditor/Sources/Drawing/DrawingCaptionsEntity.swift`
- Modify: `MediaEditor/Sources/Drawing/CodableDrawingEntity.swift` (case `.captions`, `init?(entity:)`, `entity`,
  `EntityType.captions` **last**, decode/encode; `coordinates`/`mediaArea` switches return nothing for it)
- Modify: `MediaEditor/BUILD` (dep `//submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel`)
- Test: `MediaEditor/StoryCaptionsModel/Tests/CaptionsPayloadTests.swift`

**Interfaces — Produces:**

```swift
// StoryCaptionsModel — the persisted payload, so the round-trip is host-tested
public struct CaptionsPayload: Codable, Equatable {
    public var words: [CaptionWord]; public var language: String
    public var animation: CaptionsAnimation; public var alignment: CaptionsAlignment; public var background: CaptionsBackground
    public var fontName: String?; public var fontSize: CGFloat
}
// MediaEditor
public final class DrawingCaptionsEntity: DrawingEntity, Codable {
    public var payload: CaptionsPayload
    public var color: DrawingColor
    public var referenceDrawingSize: CGSize; public var position: CGPoint; public var width: CGFloat
    public var scale: CGFloat; public var rotation: CGFloat
    public init(words: [CaptionWord], language: String)      // defaults: .phrases, .center, .regular, nil font, fontSize 1.0, white
    public var captionsStyle: CaptionsStyle { get }          // payload + color → CaptionsStyle (absolute font size from referenceDrawingSize like DrawingTextEntity's)
    // isAnimated == true, isMedia == false, renderImage/renderSubEntities stored but unused, lineWidth 0
}
```

- [ ] **Step 1:** Failing test `testPayloadRoundTrip` (encode → decode → equal, with a Persian word and all enum
  cases) and `testPayloadDecodesWithoutOptionalFont`. **Step 2:** Run host tests: fail. **Step 3:** Implement payload,
  entity (`duplicate`, `isEqual` field-wise incl. payload), Codable case. **Step 4:** Host tests PASS.
- [ ] **Step 5:** `Make.py build --continueOnError` (root `CLAUDE.md` command). Expected: success; every `switch` over
  `CodableDrawingEntity` is exhaustive again.
- [ ] **Step 6:** Commit `Story captions: entity and draft persistence`.

### Task 5: Export — `MediaEditorComposerCaptionsEntity`

**Files:**
- Create: `MediaEditor/Sources/MediaEditorComposerCaptionsEntity.swift`
- Modify: `MediaEditor/Sources/MediaEditorComposerEntity.swift` — in `composerEntitiesForDrawingEntity` add, before the
  `renderImage` branch, `else if let entity = entity as? DrawingCaptionsEntity { return [MediaEditorComposerCaptionsEntity(entity: entity, trimRange: …)] }`;
  thread `videoTrimRange` from `MediaEditorComposer.init`'s `values` into this function (new parameter
  `trimRange: Range<Double>? = nil`).
- Test: `MediaEditor/Tests/MediaEditorComposerEntityFrameTests.swift` (add cases; this file runs in the export harness,
  see `MediaEditor/Harness/README.md` for the command)

**Interfaces — Consumes:** `CaptionsLayout`, `CaptionsRenderer.image`, `DrawingCaptionsEntity`. **Produces:**

```swift
final class MediaEditorComposerCaptionsEntity: MediaEditorComposerEntity {
    init(entity: DrawingCaptionsEntity, trimRange: Range<Double>?)
    // position/scale/rotation from the entity; baseSize = layout.boxSize; baseDrawingSize = entity.referenceDrawingSize; mirrored false
    func frame(for time: CMTime, frameRate: Float, completion: @escaping (MediaEditorComposerEntityFrame?) -> Void)
}
```

`frame(for:)`: `state = layout.state(at: time.seconds, trimRange:)`; empty → `completion(nil)`; equal to the cached
state → the cached frame; else render with `CaptionsRenderer.image` at the pixel scale the static text entity uses
(`prerenderTextTransformations` shows the factor) and cache the last (state, frame) pair. Called on the composer's
queue; guard the cache with a lock.

- [ ] **Step 1: Failing tests:**

```swift
func testCaptionsFrameNilOutsidePhrases()
func testCaptionsFrameReusedForEqualState()     // two times inside one settled phrase → same CGImage instance (===)
func testCaptionsFrameChangesAcrossWords()      // words animation, two different words' times → different images
func testCaptionsUsesAssetTimeForLaterSegment() // words at 70–75 s, trimRange 60..<120, time 72 → non-nil; time 12 → nil
func testCaptionsRespectTrim()                  // word at 5 s, trimRange 10..<20 → nil at 5
```

- [ ] **Step 2:** Run via the harness. Fail. **Step 3:** Implement. **Step 4:** Pass.
- [ ] **Step 5:** Read `MediaEditorScreen/Sources/MediaEditorStoryCompletion.swift:92-111` and
  `MediaEditor/Sources/MediaEditorVideoExport.swift:1088-1106` and confirm in the commit message that a later 60 s
  segment exports with `videoTrimRange = start ..< start+60` and passes the source sample's PTS (asset time) as
  `timestamp`, so no offset is needed. If that is not what the code does, add `timeOffset: Double` to the entity's init
  and set it where the segment values are built.
- [ ] **Step 6:** Commit `Story captions: per-frame export entity`.

### Task 6: Canvas view — `DrawingCaptionsEntityView`

**Files:**
- Create: `submodules/DrawingUI/Sources/DrawingCaptionsEntityView.swift`
- Modify: `submodules/DrawingUI/Sources/DrawingEntitiesView.swift` — `makeEntityView` branch;
  `public var currentPlaybackTime: (() -> Double?)?` and `public var videoTrimRange: (() -> Range<Double>?)?` on
  `DrawingEntitiesView`, handed to captions views when created; `prepareForRendering` skips captions views.
- Modify: `submodules/DrawingUI/BUILD` (dep on `StoryCaptionsModel`)
- Modify: `MediaEditorScreen/Sources/MediaEditorScreen.swift` — set the two closures from `mediaEditor.currentPosition`
  and `mediaEditor.values.videoTrimRange` where `entitiesView` is configured.

**Interfaces — Produces:**

```swift
public final class DrawingCaptionsEntityView: DrawingEntityView {
    var captionsEntity: DrawingCaptionsEntity { get }
    var requestEdit: (() -> Void)?                 // set by DrawingToolsInteraction (Task 10)
    func updateContent()                            // rebuild CaptionsLayout after any payload/style/width change, then redraw
    // overrides: update(animated:), play(), pause(), seek(to:), selectedTapAction() -> Bool, makeSelectionView()
}
```

Behaviour: `bounds.size = layout.boxSize`, centre/transform from the entity exactly as `DrawingWeatherEntityView` does
(the parent owns `frame`; set `bounds`, `center`, `transform`). A `CADisplayLink` (weak proxy target) runs between
`play()` and `pause()`; each tick computes `layout.state(at:trimRange:)`, and only when it differs from the last drawn
state sets `layer.contents = CaptionsRenderer.image(...)`. `seek(to:)` and `pause()` draw once. When the state is empty
and the view is selected, draw `layout.placeholderState(near:)` instead; when empty and not selected, draw a
transparent 1×1 `contents` (never `nil`: a layer that renders nothing gets no touches, root `CLAUDE.md`). The selection
view has no side resize handles. `selectedTapAction()` calls `requestEdit` and returns `true`. Invalidate the display
link in `deinit` and when removed from the window.

- [ ] **Step 1:** Implement the view and the wiring.
- [ ] **Step 2:** Add a temporary debug entry (behind `#if DEBUG`, removed in Task 8) that inserts a
  `DrawingCaptionsEntity` with ten hard-coded timed words when the Captions flow is not there yet — a long-press on the
  editor's text tool button is enough.
- [ ] **Step 3:** Build, install on the iPhone 17 Pro simulator (whole-`.app` copy, root `CLAUDE.md`), open the story
  editor with a video, insert the debug entity, record `xcrun simctl io <udid> recordVideo`, and read the frames with
  `tools/animation_sheet.py`. Expected: words follow playback; scrubbing backwards shows the right phrase; drag, pinch,
  rotate work; selected-and-paused between phrases shows the dimmed placeholder.
- [ ] **Step 4:** Export that story and compare three frames of the exported file (`ffmpeg -ss <t>`) against preview
  frames at the same times: same words visible, same wrapping.
- [ ] **Step 5:** Commit `Story captions: canvas view driven by playback time`.

### Task 7: Transcription

**Files:**
- Create: `MediaEditorScreen/Sources/StoryCaptionsAudioReader.swift`, `MediaEditorScreen/Sources/StoryCaptionsTranscriber.swift`
- Modify: `MediaEditorScreen/BUILD` (deps `…/Chat/ChatInputDictation`, `…/Chat/ChatInputDictationEngine`,
  `…/MediaEditor/StoryCaptionsModel`)
- Test: `Chat/ChatInputDictationEngine` is not touched. The reader gets a host-independent unit test only if
  `MediaEditorScreen` gains a test target — it has none, so verify it in Step 3 instead.

**Interfaces — Produces:**

```swift
func storyCaptionsReadAudio(asset: AVAsset, maxDuration: Double) -> Signal<[Float]?, NoError>
// AVAssetReaderTrackOutput on the first audio track, settings: LinearPCM, 16000 Hz, 1 channel, Float32, non-interleaved;
// background queue; nil when there is no audio track or the reader fails; disposal cancels the reader.

enum StoryCaptionsResult { case captions(language: String, words: [CaptionWord]), noSpeech, unsupported, failed }
enum StoryCaptionsStatus { case transcribing, downloading(Float), done(StoryCaptionsResult) }
func storyCaptionsTranscribe(context: AccountContext, asset: AVAsset) -> Signal<StoryCaptionsStatus, NoError>
// disposal cancels: stops the reader, cancels the MessageTranscriber job, releases the model hold.
```

`storyCaptionsTranscribe` follows `ChatMessageLocalTranscription/Sources/LocalMessageTranscription.swift:249-362`
(read it first): build the default route and candidates the same way, `ChatInputDictationModels.holdModels()`, create
`MessageTranscriber`, call `transcribe(samples, callbackQueue: .main, downloadProgress:, update:, completion:)`,
`releaseModelsWhenIdle()` on every exit path. Map `.transcribed(_, _, words)` → `.captions` (`TinyASRWord` →
`CaptionWord`; empty → `.noSpeech`), `.server(_)` → `.unsupported`, `.cancelled` → emit nothing. Honour
`ChatInputDictationModels.dictationActivity` the way that file does. `maxDuration` = 300.

- [ ] **Step 1:** Implement both files.
- [ ] **Step 2:** Build. Expected: success.
- [ ] **Step 3:** Temporary `#if DEBUG` log line printing the result's word count and first three words with times
  when the Task 6 debug entry is used on a real video; run on the simulator with a video that has speech. Expected:
  plausible words with increasing times. **If the simulator cannot run tinyasr or fetch the model list** (it needs a
  production account and `dotprod`), say so in the task report and ask Ilya to check this step on a device; do not fake
  the result.
- [ ] **Step 4:** Dispose the signal mid-run (leave the editor during the job) and confirm from the log that the
  transcriber was cancelled and the hold released.
- [ ] **Step 5:** Commit `Story captions: on-device transcription of the story's audio`.

### Task 8: Picker tile and editor flow

**Files:**
- Modify: `StickerPickerScreen/Sources/StickerPickerScreen.swift` — `StoryStickersContentView`: `captionsAction`, a
  `CameraButton(InteractiveStickerButtonContent(title: strings.Story_Editor_Captions_Title, iconName: …))` tile after
  the audio tile, shown when `hasCaptions`; `StickerPickerScreen`: `public var hasCaptions: Bool = false`,
  `public var addCaptions: () -> Void = {}`, bound in `Node.init` like `addWeather`.
- Modify: `MediaEditorScreen/Sources/MediaEditorScreen.swift` — set `hasCaptions` and `addCaptions` next to
  `controller.addImage` (~`:6014`); `func addCaptions()` on the node; remove the Task 6/7 debug entries.
- Modify: `Telegram/Telegram-iOS/en.lproj/Localizable.strings`

Strings (exact):

```
"Story.Editor.Captions.Title" = "Captions";
"Story.Editor.Captions.Transcribing" = "Transcribing audio…";
"Story.Editor.Captions.Downloading" = "Downloading…";
"Story.Editor.Captions.NoSpeech" = "No speech detected";
"Story.Editor.Captions.UnsupportedLanguage" = "Captions aren't available for this language";
"Story.Editor.Captions.EditHint" = "Tap a word to edit";
```

`hasCaptions` is true when all hold: the subject is a single video (not a collage) whose asset has an audio track; not
`isEditingStory`; `ChatInputDictationModels.isOfferedOnDevice(context:)`; no `DrawingCaptionsEntity` on the canvas.

`addCaptions()`:
1. `mediaEditor.maybePauseVideo()`; present `SaveProgressScreen(context:, content: .progress(Transcribing, 0))` in
   `.window(.root)` (pattern: `updateSourceLoadState`, `:4831`); keep it and the job's disposable in node properties.
2. On `.downloading(p)` → `content = .progress(Downloading, p)`; on `.transcribing` → `.progress(Transcribing, 0)`.
3. `cancelled` → dispose the job, clear the properties, `mediaEditor.maybeUnpauseVideo()`.
4. `.done(.captions)` → dismiss the overlay; `interaction.insertEntity(DrawingCaptionsEntity(words:language:), scale: nil, position: <centre x, 72% of canvas height>)`
   with `width = 0.8 × canvas width`; select it; unpause.
   `.noSpeech` / `.unsupported` / `.failed` → dismiss; `UndoOverlayController` toast (pattern at `:7378`) with the
   matching string (`.failed` uses the existing generic error string); unpause.
5. The node's `deinit`/dismiss path disposes the job and dismisses the overlay.

- [ ] **Step 1:** Implement. **Step 2:** Build.
- [ ] **Step 3:** Simulator: the tile appears for a video with sound, not for a photo; tap → overlay → entity
  inserted and selected; tile gone while the entity exists and back after deleting it; cancel during the overlay leaves
  the editor playing with no entity; a silent video shows "No speech detected". Record and read frames.
- [ ] **Step 4:** Close the editor during the overlay: no crash, overlay gone (Review Focus 5).
- [ ] **Step 5:** Save a draft with captions, reopen it: captions restored and playing.
- [ ] **Step 6:** Commit `Story captions: sticker tile and transcription flow`.

### Task 9: Style panel

**Files:**
- Modify: `submodules/DrawingUI/Sources/TextSettingsComponent.swift` — add `let showsFont: Bool` and
  `let animationIcon: …` inputs as needed so the animation button can show the four caption animations and the font
  button can be disabled; `toggleKeyboard: nil` already hides the emoji button.
- Modify: `submodules/DrawingUI/Sources/DrawingScreen.swift` (`DrawingToolsInteraction`) — a second
  `ComponentView<Empty>` (`captionsSettingsHost`) laid out in `containerLayoutUpdated` when
  `entitiesView.selectedEntityView is DrawingCaptionsEntityView`, added to a plain container view the editor supplies
  (`public var captionsSettingsContainer: UIView?`), removed otherwise. Its closures act on the captions entity:
  colour pickers reuse the existing presenters; `toggleStyle` cycles `regular → filled → semi → stroke`;
  `toggleAlignment` cycles `left → center → right`; `toggleAnimation` cycles `CaptionsAnimation.allCases`;
  `presentFontPicker` reuses the existing font picker and writes `payload.fontName`. After each change call
  `captionsView.updateContent()`. `updateEntitySize` (`:3635`) gains a captions branch writing `payload.fontSize`.
- Modify: `MediaEditorScreen/Sources/MediaEditorScreen.swift` — provide `captionsSettingsContainer` pinned above the
  bottom controls; show `TextSizeSliderComponent` (`:2589`, values `:933-948`) also when a captions entity is selected.

Font button disabled (`showsFont == false`) for `words` and `typewriter`. The text entity's keyboard-accessory path
must be byte-for-byte unchanged in behaviour.

- [ ] **Step 1:** Implement. **Step 2:** Build.
- [ ] **Step 3:** Simulator, recorded: select captions → panel and slider appear without a keyboard; each button
  changes the canvas immediately; the animation button walks the four styles and playback shows each; deselect hides
  the panel; then insert a normal text entity and confirm its keyboard toolbar still has all buttons incl. emoji.
- [ ] **Step 4:** Export once per animation and spot-check a frame of each against the preview.
- [ ] **Step 5:** Commit `Story captions: style panel without the keyboard`.

### Task 10: Correction screen

**Files:**
- Create: `MediaEditorScreen/Sources/CaptionsEditScreen.swift`
- Modify: `submodules/DrawingUI/Sources/DrawingScreen.swift` — set `requestEdit` on captions views to call
  `public var editCaptions: ((DrawingCaptionsEntity) -> Void)?` on `DrawingToolsInteraction`
- Modify: `MediaEditorScreen/Sources/MediaEditorScreen.swift` — `editCaptions` presents the screen
- Test: `MediaEditor/StoryCaptionsModel/Tests/CaptionsCorrectionTests.swift`

**Interfaces — Produces:**

```swift
// StoryCaptionsModel
public func captionsApplyingCorrection(_ words: [CaptionWord], at index: Int, text: String) -> [CaptionWord]
// trims whitespace; empty → the word is removed; otherwise only `text` changes

// MediaEditorScreen
final class CaptionsEditScreen: ViewController {
    init(context: AccountContext, words: [CaptionWord], completion: @escaping ([CaptionWord]) -> Void)
}
```

Layout: dimmed background over the paused editor; title `Story_Editor_Captions_EditHint` centred at the top; Done at
the top right; a vertical scroll of the words, one per line, centred, bold 28 pt white. Tapping a word: the others
fade out (0.2 s), the word moves to the vertical centre of the area above the keyboard and becomes a `UITextField`
(first responder, same font). Return or a tap outside commits through `captionsApplyingCorrection` and restores the
list at its previous scroll offset. Done calls `completion(words)` and dismisses. In the editor: write the words to
`entity.payload.words`, `updateContent()`; if the result is empty, remove the entity.

- [ ] **Step 1:** Failing tests: `testCorrectionKeepsTimings`, `testEmptyCorrectionRemovesWord`,
  `testCorrectionTrimsWhitespace`, `testMultiWordCorrectionStaysOneUnit` ("Нью Йорк" keeps one start/end).
  **Step 2:** fail. **Step 3:** implement function, then the screen and wiring. **Step 4:** host tests PASS; build.
- [ ] **Step 5:** Simulator, recorded: second tap on selected captions opens the screen; edit a word, delete a word,
  Done → the canvas shows the corrected text at the same times; delete every word → the entity is gone and the tile is
  back.
- [ ] **Step 6:** Commit `Story captions: word correction screen`.

### Task 11: End-to-end check and notes

**Files:**
- Modify: `MediaEditor/CLAUDE.md` — a short "Story captions" section: asset-time timings, the one renderer for preview
  and export, why the canvas layer always has `contents`, where the transcription wrapper lives, what is out of scope.

- [ ] **Step 1:** Run the host suite (Task 1 command). Expected: PASS.
- [ ] **Step 2:** `Make.py build`. Expected: success (also runs the Postbox/ICU/QuickJS import checks).
- [ ] **Step 3:** One full pass on the simulator, recorded: a ~20 s video with speech → Captions → restyle → correct
  a word → trim the start by 5 s (words before the trim never show) → post or save to gallery → read frames of the
  result. If a >60 s video with speech is available, export it and check captions on the second segment.
- [ ] **Step 4:** Commit `Story captions: subsystem notes`.
