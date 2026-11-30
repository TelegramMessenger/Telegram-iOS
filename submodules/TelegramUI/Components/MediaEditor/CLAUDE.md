# MediaEditor

## Story and chat video writer (`MediaEditorVideoStreamingWriter`)

A story's or a chat video's export on the modern pipeline (`FetchVideoMediaResource`, `MediaEditorVideoExport`
subject `.video`) writes through `MediaEditorVideoStreamingWriter` instead of `AVAssetWriter`: VideoToolbox encodes,
`AVAudioConverter` makes AAC, and FFmpeg's mp4 muxer (`FFMpegMP4StreamWriter` in `FFMpegBinding`) writes the file with
space for `moov` reserved after `ftyp`. Finishing the file writes only its head (`moov` into the reserved space, the
`mdat` size), so everything after the head is final the moment it is written; that is what a later parallel upload
relies on. Chat videos still on the legacy converter (`TGMediaVideoConverter`), avatars, stickers and the other
`MediaEditorVideoExport` callers are unchanged.

**Stories and chat videos upload while they are exported** whenever this writer is used:
`FetchVideoMediaResource` hands the growing file to `MediaBox` in 512 KB `dataPart`s (a chat video once it is past
10 MB, a story from the start), through
`MediaEditorVideoExport.streamingFileGrowth`, then the rest, the final head (`replaceHeader` over `0 ..< headerEnd`)
and completion. The uploader (`MultipartUploadManager`) holds back every part the head touches until the file is
complete, reading the head's length from the resource's `headerSize` when the first data arrives; the fetch registers the
real `headerEnd` for the resource (`setStreamingVideoHeaderSize` in `LocalMediaResources`) before handing over any data,
so a long video's head (several parts) is never sent with the placeholder in it. Small parts (`saveFilePart`) cannot
carry a file over 10 MB, and an uploader that already sent a part cannot change its part size, so nothing is handed over
below 10 MB, and `MultipartUploadManager` switches an incomplete source that grows past 10 MB before its first part to
512 KB big parts (`MultipartUploadTests` covers both). Stories upload with `forceNoBigParts` (`uploadedStoryContent`),
so they keep 128 KB small parts whatever their size, also when streamed, and need no threshold.

Turning it off, separately for stories and chats:
- app config `ios_killswitch_disable_story_streaming_video_writer` / `ios_killswitch_disable_chat_streaming_video_writer`
  (read in `TelegramAccountAuxiliaryMethods`, passed to the fetch);
- Debug Settings ▸ "Stories: legacy video writer" / "Chat videos: legacy video writer", mirrored into
  `MediaEditorVideoExport.forceLegacyStoryWriter` / `forceLegacyChatWriter` by `SharedAccountContext` and read when an
  export starts.

Measured against `AVAssetWriter` (the experiment in `~/Projects/_Experiments/ParallelUpload`, iPhone 17 Pro Max):
identical decoded frames and audio packets, 2–3% faster, less peak memory.

None of these shows up as a build error; each one was a bug:

- **No frame duration to `VTCompressionSessionEncodeFrame`** (`.invalid`), as `AVAssetWriter` does: a duration
  changes the encoder's decisions. `MaxKeyFrameInterval = 30` matches `AVAssetWriter`'s default keyframes.
- **The encoder queue is capped, adaptively.** Without a cap the composer outruns the encoder and memory grows until
  jetsam. A fixed cap below the encoder's frame delay deadlocks (the encoder holds frames for B-frame reordering and
  returns nothing): the cap starts at 8 and grows by one whenever the queue stays full for 20 ms with nothing encoded.
- **Every data callback runs in an `autoreleasepool`**, as `AVAssetWriterInput.requestMediaDataWhenReady` does;
  without it the composer's autoreleased images keep every source frame alive until the export ends.
- VideoToolbox reports `dts > pts` for reordered frames, which libavformat rejects (`write_packet: Invalid argument`).
  A video's DTS is the smallest PTS not yet used, once as many frames as the reorder depth (in frames, measured on the
  first 16 packets) have arrived. **A shift in time does not work**: screen recordings and other variable-frame-rate
  sources space frames unevenly, and a shift measured on the first frames is too small later. The export harness
  scenarios `story-` / `chat-video-variable-frame-rate-trimmed-streaming` cover it
  (`Harness/run-export-harness.sh export <out> <ids>`; the export scenarios do not compose frames under the
  `MediaEditorExportTests` ios_unit_test).
- **A writer failure while a frame is being composed must still end the export**: `encodeVideo` returns `false` when
  the append failed, since `markVideoAsFinished` has already stopped the writer from calling it again; returning `true`
  left the export, and the chat message, in processing forever.
- AAC priming goes into the edit list (negative first PTS), the encoder's tail padding is trimmed through the last
  packet's duration.
- **Packets are written in 0.5 s runs per track** (`FFMpegMP4StreamWriter`, `av_write_frame`), as `AVAssetWriter`
  does, not FFmpeg's packet-by-packet interleaving: each run is one chunk, so `stco`/`stsc` stay small; packet-by-packet
  they took half of `moov`. A stream that stops early is waited for at most 10 s of buffered packets.
- **The reservation and the upper bound must agree.** `reservedMoovSize` assumes per video sample 5 bytes (`stsz`,
  `sdtp`), one `stts` and one `ctts` entry each (variable frame rate, B-frames) and a keyframe every eighth frame, and
  20 bytes per chunk; the muxer's bound counts the real runs and chunks. A bound above the reservation moves `moov` to
  the end (below), so loosening the bound or tightening the reservation silently loses faststart.
- **A reservation that turns out too small is not an error**: `FFMpegMP4StreamWriter` compares an upper bound of the
  `moov` size from the written sample counts with the reservation before the trailer and, if it may not fit, writes
  `moov` at the end and turns the reserved space into a `free` box (a valid file, just not head-first).

## Story captions

Captions are word-timed subtitles from on-device speech recognition, stored as one `DrawingCaptionsEntity`
(`.captions` in `CodableDrawingEntity`) holding a `CaptionsPayload`, and drawn into the video as pixels on export.
Design: `docs/superpowers/specs/2026-11-23-story-captions-design.md`.

- **Word timings are main-asset time**, never trimmed or segment-relative time. A trim and a long video's 60 s
  segments only change the `videoTrimRange` passed to `CaptionsLayout.state(at:trimRange:)`, which hides words outside
  it; the export reader hands the composer the asset's own timestamps, so a later segment needs no offset and the same
  entity serves every segment. The editor's playback time is asset time for the same reason (`MediaEditor.mainVideoAsset`
  is the asset it plays, which the transcriber reads).
- **One layout, one renderer, for preview and export.** `CaptionsLayout` (phrasing, wrapping, a fixed box sized to the
  tallest phrase) and `CaptionsRenderer`, both reached through `CaptionsCanvas` (`size(boxSize:style:)`,
  `image(_:style:boxSize:scale:)`), which adds the margin around the box for pills, stroke and shadow.
  `DrawingCaptionsEntityView` (editor) and `MediaEditorComposerCaptionsEntity` (export) must pass the same entity,
  the same `style`, the same box size and the same `time` convention; a second margin or a second drawing path breaks
  the match that holds by construction. The export entity sets `baseSize` (canvas size), not `baseDrawingSize`, which
  would force `baseScale = 1` in `MediaEditorCompositionLayout`.
- **No captions on covers or draft thumbnails**: `mediaEditorComposePhoto` skips captions entities, and the cover
  picker hides the captions views while it is up (`openCoverSelection`), so it shows what the cover will be.
- **The model is a module of its own**, `MediaEditor/StoryCaptionsModel` (Foundation, CoreGraphics, CoreText only), so
  it runs on the Mac: `./build-input/bazel-9.2.0-darwin-arm64 test
  //submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests`. Keep UIKit out of it.
- **Touch delivery**: the canvas view's layer always has `contents` (`transparentContents` when nothing is drawn), and
  so does the style panel's container (`captionsSettingsContainer`); a layer that renders nothing gets no real touches
  (root `CLAUDE.md`, "iOS 26/27 windows and touch delivery"). The canvas view's display link runs only while the video
  plays (it asks `isPlaybackActive`).
- **Transcription** (`StoryCaptionsTranscriber`, MediaEditorScreen): uses
  `ChatInputDictationModels.makeMessageTranscriber(context:log:)`, the factory voice-message transcription uses too, so
  route, packs and downloads are the same. The job holds the models itself (`holdModelsForStory`, released when idle)
  and waits while a dictation or a message transcription runs, restarting after it; it never competes for them. There is
  no server fallback (the server path needs a message id): a language without an on-device pack gets no captions and a
  message saying why. Languages come from the packs the server lists. One 300 s window is transcribed, starting at the
  trim's start moved back so the window fits the video (`storyCaptionsWindowStart`); the window start is added to every
  word time (an audio track that starts late is padded with silence up to its first sample). Words that all lie
  outside the current trim give the "no speech" message instead of an object.
- **No progress overlay: a pending object** (`MediaEditorCaptionsCoordinator.add`, in MediaEditorScreen's module, shared by both editors). The Captions tile inserts a
  `DrawingCaptionsEntity` at once, selected, with `isPending` set (a runtime flag, not in `CaptionsPayload`, never
  encoded), and starts the transcription; download and transcription progress show nothing else. While pending the
  canvas view draws "..." in the system bold face at the entity's size, colour and background at every time
  (`captionsPendingPlaceholderState`, through `CaptionsCanvas` like every state; the view's bounds are that box). It
  can be moved, scaled, rotated, restyled and deleted; the second tap and the menu's Edit do nothing
  (`MediaEditorCaptionsCoordinator.edit` refuses it too). Words inside the trim fill the same object (`transcriptionFinished`:
  payload words and language, `isPending = false`, `updateContent()`), keeping its place, size, style and selection;
  no speech, an unsupported language, a failure or words only outside the trim remove it through the menu's Delete
  gate (`removeEntityIfAllowed`) with the toast. A result is matched to the object by uuid and ignored once the object
  is gone. **A pending object is never persisted or exported**: `CodableDrawingEntity.init?(entity:)` returns nil for
  it (drafts, `updateMediaEditorEntities` before posting, the drawing tool's result all encode through it) and
  `composerEntitiesForDrawingEntity` returns no entity. The job stops when the object is deleted in the editor
  (`externalEntityRemoved`), when the drawing tool closes without it (inside the tool an undo can bring it back), and
  when the editor animates out or deinits; the tile stays hidden while any captions object, pending included, is on the
  canvas (`canAddCaptions`).
- **Right-to-left lines** (by the line's first strong character, `captionsIsRightToLeft`) mirror the word offsets
  in `CaptionsLayout`, and the typewriter types them from the word's right edge with the cursor on the left.
- **Animations**: `words`, `typewriter`, `phrases`, `highlight` and `wordHighlight` (raw value 4, appended last). The
  last shows the whole phrase like `phrases`, with a rounded plate behind the word being spoken
  (`CaptionsFrameState.highlight`: the last word of the phrase whose start has passed, so the plate stays on it through
  a gap and the linger; never a word hidden by the trim, never in `placeholderState`). The plate slides: from each
  word's start it moves over 0.15 s (cubic ease-out, quantized to 1/16) from where it was then, computed the same way
  one word back, scale included, so a word shorter than the slide is passed through without a stop, to the word's
  core, origin and size interpolated. **The core is the run frame without the word's leading and trailing punctuation
  and symbols** (Unicode P* and S*, `captionsWordCore`; inner ones such as "по-русски" stay, an all-punctuation word
  keeps its whole frame), measured with the layout's measurer and mirrored on a right-to-left line, so "upload," is
  highlighted without its comma; every plate rule below works on core rects. Meanwhile it is scaled around its
  centre: down to 0.82 by 0.06 s, up to 1.06 by 0.20 s, back to 1 by 0.32 s (`captionsPlateScale`, constants beside it; the overshoot grows each side by at most
  0.2 × font size, so the canvas margin holds it). It is still a pure function of time; a phrase's first visible word
  has no slide and no scale. **In this animation a phrase is one line**: the phrase rule's line cap is 1 instead of 3
  (`CaptionsLayout`), so the canvas, the export and the phrase editor all get one-line phrases; a single word wider than
  the box still shrinks to fit. `CaptionsRenderer` draws it under
  the text and above the pills: the core rect outset by 0.18 × font size sideways and 0.06 × vertically, radius
  0.22 × its height, the text's effective colour at 0.3 × the run's alpha. The plate is part of the frame state, so it
  is in the export by construction and an unchanged word reuses the cached image.
- **Editing is by phrase** (`CaptionsEditScreen`, a second tap on the selected object, `MediaEditorCaptionsCoordinator.edit`): the
  current phrase, as the canvas splits it (a `CaptionsLayout` from the entity's `captionsStyle` and `width`), is free
  text, with the previous and next phrases as small lines above and below; tapping one, or Return,
  commits and moves there, and the paused video seeks to that phrase. Clear empties the field, Done commits. A commit
  goes through `captionsReplacingWords` (`CaptionsRetiming.swift`): the edited text is split on whitespace and aligned
  with the old words by longest common subsequence; matched words keep their times, each changed run divides the span
  of the words it replaced in proportion to grapheme counts, a pure insertion shares the span of the matched word before
  it (at the start: after it), and unmatched old words are removed. Phrases stay computed from the words, never stored,
  so the layout is rebuilt after every commit and an edit that adds sentence punctuation re-splits its phrase. No words
  left removes the object. Only phrases with a word inside the trim are listed (words outside it are never touched);
  Next/previous are the phrases starting after/before the edited phrase's start after the commit, so a split-off
  continuation is next and a merge does not land on itself. Closing the editor seeks back to the position it opened at
  before playback resumes. The style panel and size slider are not hosted inside the phrase editor.
- **Drafts from newer builds**: `CaptionsPayload` decodes `animation`, `alignment` and `background` from their raw
  values with a fallback (`.phrases`, `.center`, `.regular`), so an unknown future case still opens; the encoding is
  unchanged.
- **Image size cap**: `CaptionsCanvas.image` lowers the pixel scale so one image stays within 8 MP
  (`CaptionsCanvas.maxPixelCount`), in the editor and in the export alike.
- **DEBUG fixture**: the simulator's test account gets no speech models, so the Captions tile never appears. Launch with
  `SIMCTL_CHILD_TG_CAPTIONS_FIXTURE=1 xcrun simctl launch <udid> ph.telegra.Telegraph`: it shows the tile and delivers
  fixed Russian words about 1 s after the tap through the normal path (`fixtureEnabled`, `MediaEditorCaptionsCoordinator`), so
  the pending "..." object shows for that second.
- **The chat media editor has captions too** (`ChatMediaEditorScreenSubtitles.swift`; "subtitles" there, since its
  "caption" is the message text). The same coordinator; the tile is alone in the paint tool's sticker picker
  (`StoryStickersContentView.isCaptionsOnly`, offered through `DrawingScreen.canAddCaptions` / `addCaptions`), and
  `DrawingScreen`'s node puts the style panel on its colour row for `sourceHint == .chatMediaEditor`, hiding the
  colours and pens while captions are selected. That editor had no playback hooks for objects: it sets
  `currentPlaybackTime` / `videoTrimRange` / `isPlaybackActive` and forwards `MediaEditor.onPlaybackAction` to the
  captions views only (`setupSubtitlesPlayback`, per page). A transcription that ends after the paint tool's Done
  commits the canvas itself (`captureCurrentValues`); switching the page cancels it and the pending object is not
  saved. The video goes out through the animated-objects path (`isAnimated`), like an animated sticker.
- **Out of scope in v1**: captions on covers, on a posted story being edited, on collages, on photos, music tracks or the
  dual-camera video's audio; setting word times by hand (they come only from recognition and the re-timing rule),
  splitting or merging phrases other than through the words' punctuation and timing; captions when several
  items are selected (the Captions tile is offered for a single item only, `canAddCaptions`).
