# Story captions (transcribed, word-timed) — design

Date: 2026-11-23. Status: awaiting approval.

## Intent

A story video with speech should be understandable without sound, and look good doing it. The story editor gets a
**Captions** sticker: it transcribes the video's audio on the device and inserts an object that shows the spoken words
in sync with playback, word by word. The author can restyle it, choose how the text appears, and fix recognition
mistakes. The captions are baked into the exported video, so every viewer on every platform sees them.

Prior art: Instagram's captions sticker (four appearance styles, a per-word correction screen).

## Goals

- A Captions tile in the story editor's sticker picker.
- "Transcribing audio…" overlay while the audio is transcribed (and, the first time, while models download);
  cancellable.
- A captions object on the canvas whose text follows playback, in preview and in the exported video, identically.
- A style panel when the object is selected: colour, background style ("A"), alignment, font, size slider, and an
  appearance-animation button. No emoji button, no keyboard.
- Four appearance animations (below).
- A correction screen (second tap on the selected object): one word per line in a scroll; tapping a word hides the
  others, centres it and opens the keyboard.
- Drafts keep the captions (words, timings, style).

## Non-goals

- Server transcription. The server path takes a message id; stories have none. Languages without an on-device pack get
  no captions.
- Captions for photos, for music tracks (`audioTrack`), or for the dual-camera additional video's audio.
- Adding words, re-timing words, splitting or merging phrases by hand.
- A tappable media area for viewers; translation; captions as separate metadata (they are pixels in the video).
- Exporting the existing text-entity animations (typing, wiggle, zoom in), which stay preview-only as today.

## Anti-goals

- Preview and export that differ (timing, wrapping, which words are visible).
- An empty or garbage object inserted when there is no speech or the language is unsupported.
- Transcription that fights dictation or voice-message transcription for the models.

## Constraints (found in the code)

- **Speech engine.** `MessageTranscriber.transcribe(samples:…)` in `ChatInputDictationEngine` returns
  `.transcribed(language:text:words:[TinyASRWord])` with per-word start/end in seconds from the first sample, or
  `.server(reason)` / `.cancelled`. `MessageAudioDecoder.decode(url:)` turns an mp4 into 16 kHz mono floats.
  Languages: en, ru, uk, es, it, pt, uz, fa, km. Needs an A13+ device (`DictationDeviceCapability.supportsTinyASR`),
  the `ios_killswitch_disable_dictation` killswitch off, and a non-empty model list (`ChatInputDictationModels`).
  Models download on use (`SpeechModelLibrary.ensure`, progress 0…1). App-side cap: 300 s. Speed: a 30 s file in about
  0.5 s. The message-bound wrapper (`LocalMessageTranscription.work()`) is private; its routing/prepare block
  (`:249-305`) is the template to follow. Dictation pre-empts other jobs via `ChatInputDictationModels.dictationActivity`
  and `MessageTranscriptionScheduler`; a story job honours the same signal.
- **Sticker picker.** Tiles are built in `StoryStickersContentView.update()` (`StickerPickerScreen.swift:2633-2898`),
  each with a callback bound in `StickerPickerScreen.Node` and set by `MediaEditorScreen` (`:5919-6027`).
- **Entities.** `DrawingEntity` classes in `MediaEditor/Sources/Drawing/`, persisted through `CodableDrawingEntity`
  (new `EntityType` raw values go at the end), views in `DrawingUI/Sources/*EntityView.swift` via `makeEntityView`.
  A second tap on a selected entity calls `selectedTapAction()`.
- **Export.** `MediaEditorComposerEntity.frame(for: CMTime, …)` is called per frame with the source sample's PTS (asset
  time inside the trim range). Text-like entities are baked to one static image today.
- **Preview time.** `MediaEditor.position` ticks at 10 Hz; `mediaEditor.currentPosition` reads the player. Entity views
  get `play/pause/seek(to:)`.
- **Style toolbar.** `TextSettingsComponent` (internal to DrawingUI) is installed as the text view's
  `inputAccessoryView` by `DrawingToolsInteraction` and its closures cast the selection to `DrawingTextEntity(View)`.
  `TextSizeSliderComponent` is hosted by `MediaEditorScreen` itself.
- **Overlay.** `SaveProgressScreen` (`.progress(text, progress)`, `cancelled`), as in `updateSourceLoadState`.

## Approaches

1. **One renderer for preview and export (chosen).** A pure function maps (words, style, animation, time) to what is
   visible; one CoreText drawing routine draws that state. The canvas view calls it from a display link; a new composer
   entity calls it per exported frame. Identical output by construction, and the state function is unit-testable
   without UI. Cost: text is redrawn on frames where something is mid-transition; frames with an unchanged state reuse
   the cached image.
2. **Word sprites.** Each word rendered once; Core Animation layers in preview, manual alpha compositing in export.
   Cheaper per frame, but two animation implementations to keep in agreement, and the typewriter style needs
   per-character sprites anyway.
3. **Extend `DrawingTextEntity`.** Rejected: its animations are tied to keyboard editing and never reach export, and
   word timings would leak into the plain text model.

Ilya picked 1.

## Design

### Model — `DrawingCaptionsEntity` (MediaEditor/Sources/Drawing)

```
words: [Word]            // Word { text: String, start: Double, end: Double }  seconds, main-asset time
language: String
style: Style             // regular | filled | semi | stroke   (same set the text entity's "A" button cycles)
animation: Animation     // words | typewriter | phrases | highlight
font: DrawingTextEntity.Font, alignment, color, fontSize
position, scale, rotation, referenceDrawingSize, width
```

`Codable`; a new `CodableDrawingEntity` case and `EntityType` raw value appended at the end. `isAnimated == true`.
`renderImage` is unused (the content depends on time). No media area.

Timings are in **main-asset time**, so trimming only hides words outside `videoTrimRange`; nothing is re-transcribed.

### Layout and state — `CaptionsLayout` (pure, MediaEditor)

- **Phrases.** Words are grouped into phrases: a phrase ends after a word ending in `.`, `?`, `!` or `…`, at a pause
  of ≥ 0.7 s to the next word, or when adding the next word would exceed 3 wrapped lines at the entity's width.
  Phrasing is computed from the words, not stored, so corrections and resizes re-flow.
- **State.** `state(at time) -> CaptionsFrameState`: the visible lines, and for each word its alpha (and, for
  typewriter, the number of characters shown and whether the cursor is drawn). A phrase is on screen from its first
  word's start until the next phrase's first word starts, or 1.5 s after its last word ends, whichever is first.
  `CaptionsFrameState` is `Equatable`; equal states share a rendered image.
- **Animations.**
  - *Words*: uppercase, heavy weight; each word fades in over 0.15 s at its start; the phrase accumulates. Lines are
    fitted to the width with per-line font size (short lines large, long lines small), as in the reference video.
  - *Typewriter*: monospaced; characters appear evenly across each word's start…end; a block cursor follows the last
    character; the text accumulates across the phrase.
  - *Phrases*: the whole phrase appears at once (0.15 s fade) and is replaced by the next.
  - *Highlight*: the current and the adjacent phrase are both visible; the current one at full alpha, the other at
    0.45; the pair advances when the second one becomes current.
  The user's font applies to Phrases and Highlight; Words and Typewriter define their own face (the font button is
  disabled for them). Colour, background style, alignment and size apply to all four.
  Reference for the looks: the Instagram recording Ilya attached (not in the repo). *Words* there stacks the
  accumulating phrase in left-aligned lines of one to three words, each line at its own size (a one-word first line is
  the largest, a three-word line the smallest), new words fading in from grey. *Highlight* stacks two consecutive
  phrases vertically (phrases 2k and 2k+1 form a pair); both are visible for the whole pair, the one being spoken at
  full alpha and the other dimmed. It is phrase-level, not a per-word karaoke highlight.
- **Width and size.** `width` is fixed at 80% of the canvas width in reference coordinates and is not user-resizable
  (no side handles). Pinch and rotate change only `scale`/`rotation` and never re-flow. The size slider changes
  `fontSize` at that fixed width, which re-wraps and may re-phrase.
- **Bounds.** The entity's box is fixed: the entity's width × the height of the tallest phrase in the current style.
  Text is laid out inside it by the alignment, so the selection frame does not jump between phrases.

### Drawing — `CaptionsRenderer` (MediaEditor)

`draw(state, in: CGContext, size:, scale:)` with CoreText, including the background styles. Used by both hosts. It
lives in MediaEditor so the composer can reach it; DrawingUI already depends on MediaEditor.

### Canvas view — `DrawingCaptionsEntityView` (DrawingUI)

Draws the renderer's output into its layer's contents. A `CADisplayLink` runs while the editor plays and reads the
current asset time through a closure the editor provides; `seek(to:)` and pause redraw once. It redraws only when the
state changes. While selected and paused it still shows the phrase at the current time; if no phrase is active at that
time it shows the nearest one at reduced alpha so the object stays visible and grabbable. (In export nothing is drawn
outside phrases.)

`selectedTapAction()` opens the correction screen.

### Export — `MediaEditorComposerCaptionsEntity` (MediaEditor)

A `MediaEditorComposerEntity` built in `composerEntitiesForDrawingEntity`. `frame(for:)` computes the state at
`time.seconds`, returns the cached `CIImage` when the state equals the previous one, otherwise renders into a bitmap
at the export resolution and wraps it. Position, scale and rotation are applied like the static entities'. The export
must be treated as a video export even if nothing else is animated (the subject is a video already).

### Transcription — `StoryCaptionsTranscriber` (MediaEditorScreen)

- Source: the main video's `AVAsset`, whatever its kind (file URL, draft, `PHAsset` including slow-motion
  `AVComposition`s). Its first audio track is read with an `AVAssetReader` whose output settings ask for 16 kHz mono
  Float32 PCM, off the main thread, so no URL is needed and `MessageAudioDecoder` is not touched. An iCloud asset is
  already downloaded by the time the editor shows it (`updateSourceLoadState`).
- Models download on first use on any network without a prompt, exactly as voice-message transcription does.
- Follows `LocalMessageTranscription.work()`'s routing: default route from app/keyboard/device languages, candidates,
  `SpeechModelLibrary.ensure` with progress, then `MessageTranscriber.transcribe`. Holds the shared models for the
  duration (`holdModels` / `releaseModelsWhenIdle`) and yields to dictation.
- Result: `.captions(language, words)`, `.noSpeech` (no words), `.unsupported` (`.server(_)`), `.failed`, `.cancelled`.
- The whole asset is transcribed, not just the trim range, so later re-trimming needs no second run. Videos longer
  than 300 s: transcribe the first 300 s.

### Editor flow (MediaEditorScreen, StickerPickerScreen)

- **Tile.** "Captions" in `StoryStickersContentView`, shown when: the subject is a single video with an audio track
  (not a collage), `hasInteractiveStickers` holds, the story is new (not `isEditingStory`: a posted story may already
  have captions baked into its pixels), the on-device speech gates pass (`ChatInputDictationModels.isOfferedOnDevice`),
  and the canvas has no captions entity yet.
- **Long videos split into several stories** (`storyMaxCombinedVideoCount` segments of 60 s,
  `MediaEditorScreen.swift:7086`): the entity goes to every segment unchanged, with timings still in main-asset time.
  The builder must check what timestamp each segment's export passes to `frame(for:)`; if a segment's time is rebased
  to zero, the composer entity gets that segment's start as an offset. A test or a recorded export of segment 2 covers
  this. Speech past the 300 s cap simply has no captions; nothing is shown about it.
- **Cover.** The story cover and the cover picker do not draw captions in v1 (a frame caught mid-phrase is noise on a
  cover, and it would be a third host for the renderer).
- **On tap.** Dismiss the picker; present `SaveProgressScreen` with "Transcribing audio…" (progress shown only while
  models download, as "Downloading…"); cancel aborts the job. Playback pauses during the job.
- **Outcomes.** Captions → insert the entity (centred horizontally, in the lower third, default style: Phrases,
  white, filled background off), select it, resume playback. No speech → toast "No speech detected". Unsupported
  language → toast "Captions aren't available for this language". Failure → generic error toast.
- **Mute.** If the video is muted (`videoIsMuted`) the captions still work; the audio is read from the asset.
- **Deleting** the entity brings the tile back; tapping it again transcribes again (no cache in v1).

### Style panel

`TextSettingsComponent` is made hostable outside the keyboard accessory: `DrawingToolsInteraction` gets a second host
(a plain view pinned above the editor's bottom controls) used when the selection is a captions entity, with the emoji
toggle hidden and the animation button listing the four caption animations. The closures that cast the selection to
`DrawingTextEntity` are generalised over a small protocol (`colour, style, alignment, font, fontSize`) that both
entities adopt. The size slider (`TextSizeSliderComponent`) is shown at the left edge for the captions selection the
same way it is for text. Tapping outside deselects and hides the panel. The text entity's keyboard path is unchanged.

### Correction screen — `CaptionsEditScreen` (MediaEditorScreen)

```
        Tap a word to edit      Done
                Раз,
                два,
                три,
              четыре,
                 …
```

Dimmed, paused video behind; the words one per line in a vertical scroll, centred. Tapping a word fades the others
out, moves it to the centre and makes it a text field with the keyboard up; Return or tapping outside commits and
restores the list. Done closes the screen and writes the words back.

- A correction changes only `text`; `start`/`end` stay. A word edited to empty is removed. A word may be edited into
  several words separated by spaces: it stays one timed unit.
- If every word is removed, the entity is deleted.

### Strings

`Story.Editor.Captions.Title` ("Captions"), `.Transcribing` ("Transcribing audio…"), `.Downloading`,
`.NoSpeech`, `.UnsupportedLanguage`, `.EditHint` ("Tap a word to edit"). English only in `Localizable.strings`.

## Testing and verification

- **Unit (host or `ios_unit_test`, strings-free):** `CaptionsLayout` — phrase splitting (punctuation, pause, line cap),
  visibility windows, per-animation state at chosen times, trim range hiding words, corrections (empty word removed,
  timings untouched), state equality across frames with no change. Codable round-trip of the entity.
- **Simulator (iPhone 17 Pro, EA95FB21):** record the preview for each animation and read the frames
  (`tools/animation_sheet.py`); export a story and compare frames of the exported file at the same timestamps with the
  preview frames.
- Debug build + the tests; no local release build.

## Left to the builder

- Exact font faces/weights and per-line fitting constants for Words and Typewriter; fade durations within ±50 ms.
- The tile's icon (a placeholder from existing assets until a design asset arrives).
- Where exactly the plain-view host for the style panel sits relative to the editor's bottom controls.
- Cache shape in the composer entity (last state only vs a small LRU).

## My calls (not decided by Ilya; flag any you disagree with)

- Phrase rule (punctuation / 0.7 s pause / 3 lines) and the 1.5 s linger.
- Font button disabled for Words and Typewriter.
- Fixed bounding box sized to the tallest phrase.
- Whole-asset transcription, no result cache, 300 s cap.
- Selected-and-paused shows the nearest phrase dimmed.
- Dual-camera additional video and music tracks are ignored.
- Default style on insert: Phrases, white.
- Fixed width (80% of the canvas), no side-handle resize; pinch scales without re-flow, the slider re-flows.
- No captions on the story cover in v1.
- No tile when editing a posted story or for collages.
- Split long videos: same entity on every segment; silent 300 s cap.
- Audio read with `AVAssetReader` from the asset rather than through `MessageAudioDecoder`.
- Model download without a prompt on any network (as voice messages do).

## Addendum 2026-11-24: word-highlight animation and phrase editing (approved by Ilya)

Reference: a recording of the Android implementation (not in the repo).

**Fifth animation, `wordHighlight`.** The whole phrase is visible (it appears like `phrases`); the word being spoken
has a rounded, semi-transparent plate behind it that jumps from word to word. Between words and during the phrase's
linger the plate stays on the last spoken word. The user's font, colour, background style, alignment and size apply.
Same layout and renderer as the others, so preview and export match.

**Editing by phrase replaces the word-per-line screen.** A second tap on the selected captions opens an editor of the
current phrase: the phrase is a free-text field in a dashed frame; a small line above shows the previous phrase and a
small line below the next one, and tapping either moves there (the video seeks to that phrase and stays paused).
Clear (left) empties the current phrase; Done is the editor's blue checkmark button. The captions style panel sits
above the keyboard and the size slider at the left, when that can be hosted cleanly.

**Re-timing after a free-text edit.** The edited text is split on whitespace. Words that are unchanged and in place
keep their times. Each changed run takes the time span of the words it replaced and divides it among its new words
in proportion to their lengths; a pure insertion borrows from the neighbouring word's span. A phrase edited to empty
loses its words; no words left removes the entity. Phrases are still computed from the words, never stored, so an
edit that adds sentence punctuation can re-split a phrase.

Approaches considered: keep the word-per-line screen and add phrase editing beside it (two editors for one job);
store phrases explicitly so edits never re-split (changes the persisted payload and the layout's contract). Chosen:
replace the screen, keep phrases computed.
