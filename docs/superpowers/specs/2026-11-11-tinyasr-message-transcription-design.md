# On-device voice and video message transcription with tinyasr

2026-11-11. Status: for the user's approval. Builds on the dictation's tinyasr / tinylid / Silero VAD work
(`docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md`, engine
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine`), on the same branch `feature/tinyasr-dictation`.

## Intent

Tapping Transcribe on a voice message or a video message (round video) sends it to the server today. With this work,
when it is enabled, the message is transcribed on the device by tinyasr, after tinylid has decided which language it
is in. Messages tinyasr can't write still go to the server.

## Decisions (the user's)

1. tinyasr transcribes **voice messages and video messages** on the device.
2. **Two flags**, either one enables it:
   - a **debug setting**, for testing;
   - a **server-side app-config flag**, for rollout.

   With both off, transcription is exactly as today.
3. **tinylid detects the message's language first.**
4. If the language **isn't one of tinyasr's six** (en, ru, uk, es, it, pt), or **the models aren't on the phone**, the
   **server transcribes it as today**.
5. **Who gets the Transcribe button doesn't change** (Premium, the trial, group boosts).
6. The text **appears as it is written**, as the existing local path does.

## How it works today

- **Voice messages:** `ChatMessageInteractiveFileNode` (`Transcribe` → `transcribeAudio(messageId:)`, the server). A
  debug-only local path sits behind `ExperimentalUISettings.localTranscription`, which has no Debug Settings row:
  - it downloads nothing (the file must be complete), converts Opus to AAC (`ConvertOpusToAAC`);
  - it runs Apple's `SFSpeechRecognizer` in `Locale.current` (`submodules/Media/LocalAudioTranscription`);
  - it stores partial and final text with `engine.messages.storeLocallyTranscribedAudio(messageId:text:isFinal:error:)`,
    an `AudioTranscriptionMessageAttribute` with `id: 0`, kept on the device only.
- **Video messages:** `ChatMessageInteractiveInstantVideoNode` always uses the server.
- **tinyasr:** besides the streaming session the dictation uses, it has a **whole-file mode** (`tinyasr_file_new` /
  `_next` / `_progress` / `_lang`, "a recorded file: VAD runs here"), which suits a recorded message.

## The flow, one message

1. **Tap Transcribe** (whatever makes the button available today, unchanged). The local path is taken when all of:
   - the debug flag is on, or the app-config flag is;
   - tinylid and the VAD model are on the device (`isLanguageChoiceAvailable`);
   - the device can run tinyasr (`DictationDeviceCapability.supportsTinyASR`);
   - the dictation killswitch (`ios_killswitch_disable_dictation`) is off: both libraries abort the app on a bug, so
     one switch turns all of it off (*my call*).

   Otherwise: today's behavior (Apple's local path if its own flag is on, else the server).
2. **The audio.** The message's file is needed whole. If it isn't downloaded yet, it is fetched first, with the
   transcription in its in-progress state (*my call*: the person asked for it). It is decoded to 16 kHz mono:
   - voice messages: Opus;
   - video messages: the audio track of the MP4.

   The decoder is the builder's call. A failed download or decode goes to the server.
3. **The language.**
   - **Input:** Silero VAD with the dictation's rules (`DictationSpeechActivity`) finds the speech, and tinylid hears
     the first 30 s of it, joined.
   - **The rule** (*my call*, start value measured, see Testing): the message is **local** when tinyasr's six languages
     together have at least **0.5** of tinylid's probability over all its classes. Its language is then the most
     likely of the six.
   - **Otherwise it goes to the server**, as it does when Silero hears **no speech** at all.

   No candidate list as in dictation: the message is someone else's speech, so the person's own languages are no
   prior.

   **When unsure, the server** (*my call*): a wrong local result is permanent on this device (a stored final text is
   only expanded or collapsed afterwards), while an unneeded server call costs nothing visible. Measured on FLEURS dev,
   300 clips per language, the rule must meet both bars:
   - **at least 95% of clips in a language outside the six go to the server:** Belarusian next to ru/uk, Catalan and
     Galician next to es/pt, and German;
   - **at least 90% of clips in each of the six stay local.**

   If no floor meets both, the rule may change shape within tinylid's probabilities, for example by also requiring
   tinylid's overall top class to be one of the six, or a margin over the best language outside them. The builder
   picks the simplest rule that meets both bars. If none does, the server side's bar wins, and the miss is recorded.
4. **Transcription.** tinyasr, with the language fixed to the one picked, on the pack that writes it (`TinyASRPack`),
   in whole-file mode or a session fed the whole file (the builder measures both).
   - **Text as it goes:** stored with `storeLocallyTranscribedAudio(isFinal: false)` as sentences are committed, at
     most a few times a second, then once with `isFinal: true`.
   - **Failures:** a failure before any text goes to the server. After some text, what was written is stored as final
     (*my call*).
5. **One app-wide queue, keyed by message id** (*my call*), not the node's disposable. A list node is torn down a
   screen or so outside the visible area, and a video message's bubble holds two nodes that each have a Transcribe
   button.
   - **The job survives scrolling and leaving the chat,** as a server transcription does from the person's view: they
     tapped, and the text is there when they come back.
   - **Nodes don't own the job.** They show its state from the stored attribute, and a second tap on a message already
     queued or running joins that job.
   - **At most one message is transcribed at a time** (the models' memory). Others wait in tap order.
   - **A memory warning cancels the running job.** Its partial text stays stored as pending, so the next tap starts
     again.
   - **Messages longer than 5 minutes go to the server** (*my call*, a start value). This bounds the decoded audio
     (5 min of 16 kHz floats is about 19 MB) and the CPU time. The server has its own too-long limit.
   - **A dictation comes first** (*my call*). It is live, and two packs plus tinylid at once is too much memory for
     older phones. When a dictation starts, a running message job is cancelled; its pending text stays, and it starts
     over from the beginning once the dictation ends. Queued jobs wait.
6. **The model store and the pack loading are shared with the dictation** (`ChatInputDictationModels.store`): at most
   one pack loaded, released after the idle time. Where the shared pieces live, so the message nodes can reach them
   without depending on the whole dictation UI module, is the builder's call.

## Flags

- **Debug setting:** a new `ExperimentalUISettings` flag with a Debug Settings row (name the builder's, e.g. "tinyasr
  Transcription"). The old `localTranscription` (Apple's) stays as it is. When both are on, tinyasr is tried first.
- **App config:** a positive flag in the style of `ios_lean_sync_core`, e.g. `ios_tinyasr_transcription` (any value
  that reads as true). Absent means off.

## Consequences to know

- **A local transcription never reaches the server**, so it doesn't count against a non-Premium person's trial. The
  button's availability is unchanged, but the trial stops limiting how much is transcribed this way.
- **Local text stays on this device.** Another device asking the server transcribes again.
- **The rating prompt:** a local result is stored with `id: 0`, so any server call keyed by that id (rating a
  transcription) must not run for it. The builder checks the existing local path, and hides rating for local results.
- **Release builds of stage 1 have no models,** so they fall back to the server whatever the flags say.
  - **In stage 2,** a missing pack goes to the server rather than starting a 36 MB download (*my call*). tinylid and
    the VAD come with the dictation's download. **Replaced 2026-11-16** (`2026-11-16-tinyasr-server-models-design.md`,
    the user's decision 3): the message downloads tinylid, the VAD and its pack, with the progress in the bubble.

## Non-goals

- No change to which messages show the Transcribe button, or to the server path.
- No change to Apple's local path (`localTranscription`), beyond tinyasr going first when both are on.
- No transcription of other audio (music, files), and no translation or summary of the text.
- No language choice across the six by the person (the message's language is detected, not asked).

## Anti-goals (it fails even if it technically works)

- A German message written out as Russian-looking nonsense: a language outside the six must reach the server.
- A spinner that never ends: every path ends in text, the server, or today's collapsed state.
- The chat stalling: decoding, tinylid and tinyasr all run off the main thread.
- Running on a device without `dotprod`, or with the killswitch on.

## Logging

`[Transcription]` lines (debug builds), like the dictation's:
- the path taken and why (flags, models, device, killswitch);
- the decoded duration;
- the VAD's seconds of speech;
- tinylid's top classes and the six's combined probability;
- the decision;
- the pack, the time to the first text and the real-time factor;
- the reason for any fallback.

## Testing

- **Engine host tests (real models):** a message transcriber over decoded samples.
  - `ru.wav` → local, Russian text; `en.wav` → local, English.
  - `de.wav` → server; silence or noise → server (no speech).
  - Seven `ru-long.wav` back to back → partial updates, then the whole text.
- **The local/server rule, measured** on FLEURS dev, 300 clips each, against the bars in flow step 3:
  - tinyasr's six: en, ru, uk, es, it, pt;
  - their neighbours and German: be, ca, gl, de.

  Use the stage-1 fetch script with more codes. The rates and the rule chosen go in the engine's `CLAUDE.md`.
- **The queue (unit tests with fakes):**
  - a job survives its node going away;
  - a second request joins the running job;
  - jobs run one at a time;
  - a dictation cancels and later restarts a running job;
  - a message over 5 minutes goes to the server;
  - a memory warning cancels.
- **Unit tests:** the enable decision as a pure function of the two flags, the models, the device and the killswitch.
- **Simulator check (K3):** a voice message and a video message with speech, transcribed with the debug flag on, the
  logs read. If K3 has no such messages, the builder finds a way to put one there (the person's real voice is the
  device test).
- **Builds:** the debug build is the gate.

## Left to the builder

- The audio decoders.
- File mode versus a session fed the whole file.
- Where the transcriber and the shared model access live.
- The debug flag's name and its row.
- How often partial text is stored.
- The queue for one-at-a-time.
- How the in-progress state shows a download.
- How the queue learns that a dictation started and ended (the dictation already reports both to
  `ChatInputDictationModels`).
