# VideoCaptions

Live captions in the full-screen video player (the speech guide of 2026-11-24, §8.5): off by default, remembered
(`SpeechRecognitionSettings.videoCaptions`), turned on in the player's settings menu (the gear: speed and quality), where
"Captions Settings" opens Transcription. One line, as Android's player shows it (the user, 2026-12-01; the guide says up to
3), with the plate of story captions' word highlight. Not in picture-in-picture, embedded players, GIFs, live photos or ads.

- **Audio apart from the player** (`VideoCaptionsAudioSource`): the needed byte ranges come from MediaBox through
  `TelegramEngine.resources` (its files may be encrypted: never read a path) and are fetched when missing, always, ahead of
  playback (the user). A file whole on the device is read itself; otherwise an adaptive video's **lightest** quality, its
  init plus one segment at a time; otherwise the file being streamed. `ffmpegReadAudioSamples` (MediaPlayer) demuxes only
  the audio stream, so FFmpeg skips the video's bytes; the reading thread blocks in `bytes` and `Cancellation` frees it.
- **Language once per file**: the first 30 s, 90 s with no verdict; no verdict means no captions (`MessageTranscriber
  .identify`, unlike a message, which takes the starting route).
- **Chunks** (`VideoCaptionsChunks`, host-tested in `StoryCaptionsModel`): 30 s, cut at the quietest 100 ms within 2 s of
  the boundary, 1.5 s of overlap, words kept by their middle. A cut is found once and kept (`VideoCaptionsState.cuts`), so
  both its chunks agree. Only the chunk under the position and the next one are recognized; a seek stops another's.
- **Lines** (`captionsLinePhrases`, `CaptionsPhrasing.line`): the guide's splitting; a captions object's phrasing
  (`.object`) is unchanged. The layout is built off the main queue (a long video has thousands of words).
- **Downloads**: turned on just now (`allowsDownload`), missing models download on any network with a toast that has Undo,
  and what stands in the way is said. On by itself for the next video, captions run only with the models here, silently.
- **Models**: held while the controller lives (`holdModelsForStory`); a dictation or a message transcription stops the run,
  which starts over after it, as story captions do.
- **The view sits in the footer node** (`ChatItemGalleryFooterContentNode.captionsView`): above the message's text or the
  scrubber, at the screen's bottom with the controls hidden (`verticalOffset`), above a video ad
  (`captionsObstructionHeight`); it fades with the footer in a swipe to dismiss. Its display link also feeds the controller
  the position.
- What was recognized is kept for the last 8 videos of a launch. Debug log: `[VideoCaptions]`.
