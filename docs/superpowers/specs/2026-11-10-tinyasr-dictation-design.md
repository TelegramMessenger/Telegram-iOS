# On-device dictation with tinyasr and tinylid

2026-11-10. Status: approved; stage 1 built on branch `feature/tinyasr-dictation`.
**Amended 2026-11-11, approved and built on the same branch:** speech is detected with Silero VAD and only speech time
counts (decisions 12–14; "Speech detection (Silero VAD)" below; plan
`docs/superpowers/plans/2026-11-11-tinyasr-dictation-vad.md`). What stage 1 built is described in
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`; the amendment changes that engine.

## Intent

The composer's custom dictation (`submodules/TelegramUI/Components/Chat/ChatInputDictation`, the UI in
`ChatTextInputPanelNode/Sources/ChatTextInputPanelDictation.swift`) recognizes speech with Apple's recognizers and picks
the language with a downloaded ECAPA Core ML model plus a race of up to four Apple recognizers. We have our own speech
stack and want dictation to run on it:

- **tinyasr** (`https://github.com/dkaraush/tinyasr`, public, Rust, C API in `include/tinyasr.h`): streaming Zipformer2
  recognition with punctuation and capitalization. Two model packs, int4, ~36 MB each uncompressed: `en-ru-uk` and
  `en-es-it-pt`, plus `silero_vad.onnx` (2.3 MB) that every pack needs. tinyasr carries its own pure-Rust port of
  Silero VAD (`src/vad.rs`, public `Vad` / `VadState`), and its `silero_vad.onnx` is byte-identical to the one on
  `https://github.com/snakers4/silero-vad` master (git blob `80c5592e`, MIT).
- **tinylid** (`https://github.com/dkaraush/tinylid`, public, Rust, C API in `include/tinylid.h`): spoken language
  identification, 125 languages plus a `nospeech` class, one 4.25 MB model (`tinylid.bin`).

Both are in-house. Using them is the point; "it works on our own engine" is the success, not an accuracy race against
Apple.

## Decisions (the user's)

1. Both libraries are added as git submodules and built from source.
2. For the six languages tinyasr covers (en, ru, uk, es, it, pt), tinyasr **replaces** Apple's recognition. Apple's
   recognizers are never used for them, not even as a fallback while a model is missing: the dictation waits for the
   model. Apple's recognizers stay for every other language.
3. tinylid replaces the ECAPA language-ID model and the recognizer race. tinylid spends a short time picking the
   language; after that **only one recognizer runs**.
4. tinylid keeps analyzing while the person speaks. If it decides the language is a different one, the recognizer is
   switched and **the entire recording is re-transcribed** in the new language. This is limited to the first N seconds,
   because the audio can't be kept forever.
5. Model delivery: the shipped app downloads models **per language from a Telegram channel**. **Development builds embed
   the models in the app.** The shipped app never embeds them.
6. While a model downloads, the dictation **keeps recording and shows the download progress**; the words come once the
   model is ready.
7. The acceptance test: on a development build on a phone, dictate in Russian and in English, and check the logs.
8. tinylid is the **only** language detection. The old ECAPA model and its path are not kept for any build.
9. "Development builds" means our local development builds here (debug), and embedding is **temporary, until the
   channels are ready**. CI's internal, enterprise and TestFlight builds are release builds and get no models.
10. The shipped app downloads from the existing **`@languageid`** channel.
11. A **remote killswitch** turns dictation off entirely; Apple's recognizers are not used for the six languages even
    then.
12. (2026-11-11) Speech is detected with **Silero VAD**, and **only actual speech time counts**: noise doesn't start
    the language clock, and pauses and noise between words don't advance it. Every time in the language choice (the
    first pick, the fallback, the unsupported-language stop, the re-checks, N) is seconds of speech.
13. (2026-11-11, proposed by Claude, approved with the walkthrough) The language is final at N seconds of speech **or
    60 s of recording after the first speech, whichever comes first**. The reason, not a cap (*my call*): a switch
    re-transcribes the whole kept recording, which is then at most what was recorded before the first speech plus
    60 s; the part before the first speech is bounded only by the tap's 150 s, as in stage 1.
14. (2026-11-11) **A pause after a short phrase triggers the pick**, so "ok, on my way" gets its words without Stop:
    before the first pick, once at least 1 s of speech is followed by 1 s without speech, a check runs at once on the
    speech heard so far. The language is the one tinylid is sure of (the first-pick share), otherwise the leader. The
    pause is a trigger only; it still doesn't count as speech.
15. (2026-11-11) **A language outside the candidates is found at the unsupported-language bar**, for every language
    some recognizer writes (tinyasr's six and Apple's): someone whose candidates are en/ru/ar and who speaks
    Portuguese gets Portuguese. The bar is the stop's, unchanged: ≥ 0.8 over all of tinylid's classes, the candidates
    together under 0.1, from 3 s of speech. A language no recognizer writes still stops the dictation. *My calls:*
    the found language joins the candidates and is picked (before a pick) or switched to (after one) on that single
    check, since the bar is stricter than two checks at a 0.9 share; it gets the locale of the device's region when a
    recognizer has one, else the language's own country ("de-DE"), else the first that writes it; and an Apple
    language found this way asks for the speech permission then, failing with `.speechDenied` when it's refused.

## Stages

- **Stage 1 (this work):** the submodules, the build, tinylid and tinyasr in the session, models embedded in debug
  builds, logging, tests, the killswitch. Release builds of this stage have no models, so they would not offer
  dictation (the `isDownloaded` gate stays, now for tinylid, and nothing fills it).
- **Stage 1 stays on its own branch** (the user's decision), never merged to master on its own, so master's release
  builds keep today's dictation meanwhile. The branch is rebased onto master as it moves.
- **Stage 2 (when the files are in `@languageid`):** the channel download with its progress UI, the versioned file
  table, and removing the embedding from debug builds, on the same branch. Both stages land on master together.
  **Replaced 2026-11-16** by `2026-11-16-tinyasr-server-models-design.md`: the models come from
  `messages.getTranscriptionModels`, not the channel; its decisions win where the two differ.

The sections below describe both; "Model delivery ▸ Shipped builds" and "Waiting for a model ▸ Downloading" are
stage 2.

## Goals

- Dictation in en/ru/uk/es/it/pt runs entirely on tinyasr, on every iOS version the app supports (tinyasr has no OS
  requirement, unlike `SpeechAnalyzer`), except on device classes too slow to keep up (see "Slow devices"), where it is
  not offered for those languages.
- Language is chosen by tinylid, among the person's candidate languages, and corrected mid-dictation within the first N
  seconds.
- Nothing said is lost: not while tinylid decides, not while a model loads or downloads, not on a language switch.
  The two bounded exceptions: more than 150 s of waiting for a model drops the oldest audio, and a download that stalls
  ends the dictation (both stage-2 cases, both logged).
- The logs tell the whole story of one dictation (see "Logging").

## Non-goals

- No change to the dictation UI beyond the download progress: the drag-to-dictate target, glow, send wave, stop button,
  bin, Enhance and the text effect stay as they are.
- No use of tinyasr's end-of-turn events to stop a dictation by itself (they are logged only).
- No change to which languages Apple's recognizers serve, or to how they run, apart from losing the race.
- No dictation in the native ("Input V3") editor; `canDictate` keeps returning false there.
- The VAD only drives the language choice. The recognizers still get the whole recording, pauses and noise included
  (tinyasr has its own VAD inside; Apple's recognizers handle silence themselves).
- No telling the person's voice from other voices: Silero counts any voice, a TV or people nearby, as speech.

## Anti-goals (it fails even if it technically works)

- Apple's recognizer writing a single word of a dictation in one of the six languages.
- Audio dropped between the tap and the first word, or across a language switch.
- Models shipped inside an App Store or TestFlight build.
- Text flipping back and forth between two languages during one dictation.
- A truncated or corrupt download crashing the app (both crates build with `panic=abort`).

## How it works today (what changes)

- `ChatInputDictationRecordingTap` keeps the voice recording's audio from its first moment as 16 kHz Int16, at most
  150 s before a consumer attaches (the oldest goes). `attach(_:)` replays what was kept **once**, then streams live
  audio to that **single** consumer, and drops its copy. So the session, not the tap, must keep audio for a re-run.
- `ChatInputDictationSession.prepareRecognizer()` builds, on iOS 26+, a `LanguageRaceRecognizer` (several
  `AnalyzerRecognizer`s) or one `AnalyzerRecognizer`; otherwise one `SpeechFrameworkRecognizer` for the first locale.
  The speech-recognition permission is requested up front.
- `ChatInputDictationLanguageIdentification` downloads `LID.zip`/`LID_Legacy.zip` from the `languageid` channel when a
  voice message is first recorded (`ChatTextInputPanelDictation.prepareLanguageModel`), compiles it, keeps it in the
  temporary directory. **Dictation isn't offered until it is downloaded** (`ChatTextInputPanelNode`:
  `canDictate = couldDictate && ChatInputDictationLanguageIdentification.isDownloaded`). Its pure helpers `choose`,
  `unsupportedLanguage` and `modelLabel` are unit-tested.
- `ChatInputDictationSession.finish(recognizer:)` completes 2.5 s after `finish()` if the recognizer never answers.
- Failures surface as toasts from `ChatTextInputPanelDictation.handleFailure` (`speechDenied`, `unavailable`, `generic`,
  `unsupportedLanguage`).
- DebugSettings ▸ "Remove Downloaded Models" calls `ChatInputDictationLanguageIdentification.removeDownloadedModel()`.
- `dictationLog` is `NSLog("[Dictation] …")` under `#if DEBUG`.

Removed by this work: the ECAPA model and its `languageid` download, `LanguageRaceRecognizer`,
`ChatInputDictationLanguageRace`, `ChatInputDictationLanguageEvidence` and the `heard` handler, and their tests. The
CoreML and (if nothing else uses it) ZipArchive dependencies go with them.

## The new flow, one dictation

1. **Tap / drag to dictate.** Candidate languages come from `ChatInputDictationLanguages.candidates(...)` as today
   (last dictation language, most frequent sent language, current keyboard, app language, other keyboards; at most 4),
   with `transcribedLanguages` = Apple's supported locales ∪ tinyasr's six. The session attaches to the tap at once and
   **keeps its own copy** of the audio (see "Audio keeping").
2. **Speech detection.** Silero VAD marks the stretches of the recording where someone speaks (see "Speech detection
   (Silero VAD)"). The language clock is *seconds of speech*: it starts at the first stretch, not at the tap (in the
   earlier ECAPA benchmark, 2 s of Russian scored 92.7% from speech onset and 85.4% from the tap), and pauses and noise
   don't advance it. *Stage 1 used a −40 dBFS level onset and counted all recording time after it; the amendment
   replaces both.*
3. **First pick.** After a short window of speech (start ~2 s of speech, tunable), tinylid's probabilities are restricted to the
   candidates (as `choose(languageScores:candidates:)` does now: the leader needs a share ≥ a threshold of the
   candidates' total). Choosing among all classes is what made the ECAPA model hear Russian as Belarusian (≈40% `be`);
   whether tinylid has the same confusion is unmeasured (see "Testing"). If unsure, it
   listens a little longer; at a cap, the first candidate (the last dictation's language) wins. A dictation stopped
   before the pick decides from whatever audio exists (tinylid's `exact = 0`).
   **A pause picks early** (decision 14): with at least 1 s of speech and then 1 s without, a check runs at once on
   the speech so far, and its sure candidate or else the leader is picked. Only a pause in live audio counts (*my
   call*): the part replayed from before the drag arrives all at once, and a pause inside it is usually followed by
   speech that is already recorded. A pause before 1 s of speech triggers nothing. The unsupported-language stop still
   needs its 3 s of speech: a pause check before that never stops the dictation, and from 3 s it can, as any check.
4. **Unsupported language.** Today's stop lives inside the race and is guarded by "no running recognizer hears words
   clearly", which can't exist when no recognizer runs before the pick. Scoring across all 126 classes would stop
   Russian dictations as Belarusian. *My call:* stop with `.unsupportedLanguage` only when a language no recognizer
   serves has ≥ 0.8 **and** the candidates' combined share is below a floor (start 0.1, tunable), at a check with at
   least 3 s of speech, never at the first pick window alone.
   *Decision 15:* the same bar met by a language some recognizer writes doesn't stop the dictation: that language
   joins the candidates and is picked, or switched to, at once.
   **A single candidate** needs no pick: its recognizer starts at once (no ~2 s delay), and tinylid runs only for this
   stop.
5. **One recognizer starts**: tinyasr if the language is one of the six, Apple's otherwise (`AnalyzerRecognizer` on
   iOS 26+ when its assets are installed, else `SpeechFrameworkRecognizer`, as today for a single locale). It is given
   the kept audio first (faster than real time), then the live audio. No recognizer runs before the pick; the first
   words appear a moment later than today.
6. **Re-checks.** tinylid re-runs on the growing speech at a cadence (tunable, start every 1 s of new speech) until
   the language is final (step 8). Switching needs a higher certainty than the first pick, and is a tunable (e.g.
   share ≥ 0.9 on two consecutive checks), so the text doesn't flip.
   *Added in the review fixes:* a recording turned into dictation is replayed faster than checks run, so its checks
   collapse: a 2 s check, then its whole length. A collapsed check (the previous one's window ended inside replayed
   audio, compared as recording positions, and the window grew by more than 1.5 intervals of speech) switches on one
   sure check; otherwise a wrong 2 s pick could never be corrected. A check that is merely late on live audio is not
   collapsed.
7. **On a switch**, the current recognizer is cancelled and the new language's recognizer re-transcribes the whole
   kept recording from its start, then continues live. The field keeps the old text until the new recognizer has
   caught up with the kept audio, then the new text replaces it in place through the existing text effect.
8. **After N seconds of speech** (start at 30 s; tinylid only reads the first 30 s of any audio anyway), **or 60 s of
   recording after the first speech began, whichever comes first** (decision 13), the language is final: that last
   check runs on the speech heard so far and may still switch by the usual rules, then tinylid stops, and the kept
   copy is released except what a recognizer still has to consume. At the 60 s ceiling with no new speech since the
   previous check, no check runs (*my call*): the same window again would count as a second sure check and could
   switch on no new evidence.
9. **Stop / send / bin** behave as today, with the waiting cases below.

The language that ends the dictation is recorded as today (`panel.recordDictationLanguage`), so it leads the next one.

### tinyasr as a recognizer

A new `DictationRecognizer` implementation over the C API:

- One `tinyasr_session` per recognizer, created with **a single language** (`langs = "ru"`), since tinylid has chosen
  it; tinyasr's own multi-language mode is not used.
- Audio: the session's 16 kHz mono float buffers go straight to `tinyasr_session_push`; `tinyasr_session_finish` on stop.
- Events → `Transcript`: `commit` words append to `finalized`; `partial` (`open` + `tail`) replaces `volatile`. Words
  carry their punctuation and capitalization; they are joined with spaces (all six languages use spaces). `eou` and
  `language` events are logged only.
- A session is not thread-safe: all calls for one session on one serial queue, off the main thread. Loaded models are
  shared and can serve several sessions.
- **The re-transcription after a switch** is a new tinyasr session fed the kept audio as fast as it takes it, then the
  live audio. (An earlier sketch used tinyasr's whole-recording `tinyasr_file` mode for the redo; a fresh session avoids
  a seam where the redo ends and live streaming begins. The builder may measure both.)
- Which pack serves which language: ru/uk → `en-ru-uk`; es/it/pt → `en-es-it-pt`; en → a pack already on the phone
  (or already loaded) first, so English never forces a download; otherwise the pack that covers more of the dictation's
  other candidates, `en-ru-uk` on a tie (its English WER is slightly better). A switch between packs loads the other one.
- **Memory:** a loaded pack holds its int4 weights at ≥ 1 byte each (≥ ~61 MB), tinylid ~31 MB as f32: ~100 MB during a
  dictation, more during a cross-pack switch. Loaded models are released after the dictation (on a memory warning at
  once, otherwise after an idle time the builder picks); the ahead-of-time load at recording start is for the leading
  candidate's pack only.
- **Slow devices** (*my call*): tinyasr's int8 path needs `dotprod` (A13+ class); without it, it widens weights to f32
  and is slower. The builder measures real-time factor on the slow path (`INT8_DOT=0` on the host, and the oldest
  device available). If a device class can't keep up with real time, dictation in the six languages is **not offered**
  there (a capability check in `canDictate` and the candidates), rather than lagging or falling back to Apple — the
  only option consistent with decision 2.

### tinylid

- One loaded model, shared, called on a serial queue off the main thread.
- Input: **only the speech** — the VAD's stretches, each with its margin, joined end to end in recording order (the
  first with the lead-in), at most their first 30 s (*my call*; the re-measurement in "Testing" checks it against the
  continuous window stage 1 used). `exact = 0` for short audio; whether `exact = 1` (padded to 30 s, fixed cost) is
  worth its cost at the re-checks is measured, not assumed.
- Labels are ISO 639-1; map candidates through `modelLabel` (or a successor) the way the ECAPA labels were (`nb` → `no`
  etc. — check tinylid's label list).

### Speech detection (Silero VAD)

Added 2026-11-11 (decisions 12–13).

- **Model and code:** tinyasr's port (`Vad::chunk`: one speech probability per 512 samples, 32 ms, with a running
  state) on `silero_vad.onnx`, the file stage 1 already embeds. Not the silero-vad repo as a submodule: it would only
  bring the same file again.
- **Where it runs:** one VAD stream per dictation over the whole recording from its first sample (the tap's replayed
  part included), on a serial queue of its own (not tinylid's, whose checks take up to ~0.5 s); results go back to the
  coordinator's queue. Measured 2026-11-11 on the M5 Max host (rustc 1.98.1, `-Copt-level=3`): 32 µs per 32 ms chunk,
  a minute of audio in 60 ms; over a minute of white noise the mean speech probability was 0.003.
- **Stretches of speech**, by the rules and defaults of silero's own `get_speech_timestamps` / `VADIterator`
  (`src/silero_vad/utils_vad.py`):
  - speech starts at a chunk whose probability is above 0.5 (`threshold`) and goes on while it stays at or above 0.35
    (`neg_threshold`, threshold − 0.15);
  - a stretch ends once the probability has stayed below 0.35 for 0.1 s (`min_silence_duration_ms`); its end is where
    that silence began;
  - a stretch shorter than 0.25 s (`min_speech_duration_ms`) doesn't count (a click, a cough); an open stretch counts
    once it reaches 0.25 s, from its start;
  - each stretch gets a 0.03 s margin on each side (`speech_pad_ms`), the first one the 0.2 s lead-in instead;
    stretches that touch after that merge.
- **Seconds of speech** = the length of the joined stretches with their margins, which is exactly what tinylid hears.
  An open stretch counts up to the VAD's latest chunk. The 60 s ceiling (decision 13) is recording time from the
  start of the first stretch.
- **Stretches are recording positions** (absolute sample indices), so a check's window is cut out of the kept audio by
  position. Speech that the 150 s waiting cap dropped is missing from the window (logged) but still counts as heard.
- **The VAD runs behind the audio.** A check comes due when the speech the VAD has reported crosses the next threshold,
  not on each append. On Stop, the coordinator waits until the VAD has processed everything recorded, then runs the
  last check; otherwise a recording stopped right after the drag would decide on an undercount. VAD results that
  arrive after a cancel, a failure or the end are ignored.
- **No speech heard at all** (silence, noise, or speech too soft for the VAD): no check runs and no recognizer starts
  while recording. At Stop the leader (the last dictation's language) is picked and its recognizer transcribes the
  whole recording, as stage 1 does when no onset is found.
- **The VAD model missing or failing to load** (*my call*): every chunk counts as speech from the recording's start,
  and the log says so.
  - **Apple's languages:** a dictation still works, with stage 1's timing minus the onset.
  - **tinyasr's six:** tinyasr loads the same `silero_vad.onnx` with its pack, so a file that exists but won't load fails
    them too (`.unavailable`).
  - **Missing file:** in debug builds the file is embedded. Shipped builds don't offer dictation without it, and check
    its SHA-256 before loading it ("Model delivery").
- **Two VADs during a tinyasr dictation:** ours, and tinyasr's own inside its session. At ~32 µs per 32 ms each, that
  is accepted; sharing one would need a tinyasr API change.
- **Known limit:** any voice is speech to Silero (a TV, people nearby), and a whisper it doesn't hear gets no checks
  and no live words until Stop.

### Audio keeping

- The session keeps the whole recording from the start of the dictation's audio (the tap's replayed part included) as
  16 kHz samples until the language is final (step 8) **and** the recognizer has consumed it.
- While a model loads or downloads, everything recorded stays kept, up to 150 s (the tap's existing cap); past that the
  oldest audio is dropped, and the log says so. (150 s of waiting for a download is far outside what we expect; it is a
  memory bound, not a feature.)
- The session fans the audio out to tinylid and the recognizer; the tap keeps its single consumer.

### Waiting for a model

- **Embedded (development builds):** loading from the bundle is the only wait. The pack for the leading candidate (and
  tinylid) may be loaded ahead, when a voice message starts recording, the hook `prepareLanguageModel` already is.
- **Downloading (shipped):** the dictation stays in its listening state, keeps recording, and shows the download's
  progress (placement and wording are the builder's, using the existing UI's means, e.g. the "Listening…" placeholder
  carrying a percentage; new strings go to `en.lproj/Localizable.strings`).
- **Stop while waiting:** the dictation waits for the model, then transcribes everything and finishes. The 2.5 s
  no-answer guard in `finish(recognizer:)` starts only after the recognizer has been given all the audio.
- **Send while waiting:** sends once the text is final (the existing `sendsWhenFinished`).
- **Bin while waiting:** discards the dictation; the download continues for next time.
- **Download fails or stalls:** the existing fetch path never fails on its own (its signal is `NoError` and waits for
  completion; a channel history without the file waits for the next view). *My call:* a stall deadline — no progress
  for 20 s, or the file not found in the channel — ends the dictation with the existing `.unavailable` toast; the kept
  audio is discarded with it.
- **A switch to a language whose pack isn't on the phone** (*my call*, following decision 6): the switch happens, the
  pack downloads with its progress shown, the old text stays until the new recognizer has caught up, and recording
  goes on meanwhile.

### Speech-recognition permission

Requested only when an Apple recognizer is going to be used: at the start of the dictation if any candidate is outside
tinyasr's six, never for a dictation whose candidates are all tinyasr languages.

## Model delivery

Replaced 2026-11-16 by `2026-11-16-tinyasr-server-models-design.md` (no embedding, no channel, no SHA-256 table); kept
for the history.

### Development builds (debug)

`tinylid.bin`, both `.tzf` packs and `silero_vad.onnx` go into the app in debug builds only (`select` on a
`compilation_mode = dbg` setting, as `Telegram/BUILD`'s `:debug`), as a resource bundle of `ChatInputDictation` or the
app. Release builds (TestFlight and the App Store) carry none of them; verify with `unzip -l` on a release `.ipa`
once, since a release build is otherwise not part of verification.

### Shipped builds (channel)

- tinylid (4 MB) and the VAD model (2.3 MB) are downloaded when a voice message is first recorded, like the ECAPA
  model today, and **dictation is offered only once both are on the phone** (the existing `isDownloaded` gate, now for
  tinylid and the VAD). Every dictation needs the VAD, also one that Apple's recognizers write (amended 2026-11-11;
  stage 1's spec had the VAD come with the first pack).
- A tinyasr pack is downloaded the first time a dictation needs it; nothing is prefetched (not requested; 36 MB unasked
  is the user's call).
- Downloads go through the normal media path (`resolvePeerByName` → find the file → `engine.resources.fetch`, as
  `ChatInputDictationLanguageIdentification.download` does), and the files are kept somewhere that survives restarts
  and isn't purged as a temporary file (not `NSTemporaryDirectory`, where the ECAPA model lives).
- A downloaded file is checked (size and SHA-256 recorded in the app for the version it expects) before it is loaded,
  so a truncated or tampered file is re-downloaded rather than handed to a library that aborts on a bug.
- **Versioned names** (*my call*): each file in the channel carries its format version in its name
  (`tinyasr-en-ru-uk-v1.tzf`, `tinylid-v1.bin`, `silero-vad-v1.onnx`); the app holds a table of the names, sizes and
  SHA-256 it expects. A submodule bump that changes a model's format adds new files under a new version; old files stay
  in the channel for released versions.
- DebugSettings ▸ "Remove Downloaded Models" removes the tinylid and tinyasr downloads.
- The channel is `@languageid` (the one the ECAPA model comes from today); the versioned files go there beside it.
- **Released builds read only the channel's newest 10 posts** (`aroundMessageHistoryViewForLocation(..., count: 10)`
  in `ChatInputDictationLanguageIdentification.download`), and when `LID.zip` / `LID_Legacy.zip` isn't among them they
  wait silently and never offer dictation. So: never delete those two files, and after uploading new files keep them
  within the newest 10 posts (repost them last), for as long as builds with the ECAPA model are in use. The new lookup
  must not have the same limit (search the channel by file name, or page through its history).
- The table of expected names, sizes and SHA-256 is generated at build time from the submodules' model files, so it
  can't drift from the pinned revision.

### Killswitch

An app-config key in the style of `ios_killswitch_disable_media_grid_v2` (name the builder's, e.g.
`ios_killswitch_disable_dictation`). When set, `canDictate` is false: no dictation at all, for any language, and
nothing is loaded or downloaded. Stage 1.

## Build integration

- **Layout** (builder's call, following tlottie, whose repo carries no BUILD either): wrapper packages
  `third-party/tinyasr/` and `third-party/tinylid/` each with a `BUILD` and a short `CLAUDE.md`, and the submodule
  nested at `third-party/tinyasr/tinyasr` / `third-party/tinylid/tinylid`, `https://github.com/dkaraush/<name>.git`,
  pinned to a commit.
- **Rust:** `rust_static_library` per crate, `edition = "2024"`, `crate_features = ["std", "c-api"]`, `rustc_flags =
  ["-Copt-level=3", "-Ccodegen-units=1", "-Cpanic=abort"]`, **no `-Clto`** (the repo's rule:
  `third-party/mtproto-engine/BUILD` — every Rust archive shares one std; the crates' own `lto = "thin"` is for cargo).
  With `std` on, neither crate compiles its `no_std_runtime` (`#[global_allocator]`, `#[panic_handler]`,
  `rust_eh_personality`), so the two archives don't collide with each other or with tlottie, wallet-engine and the
  MTProto engine. `dotprod` is detected at runtime with std (`is_aarch64_feature_detected!`), so no target-feature flag
  is needed and older chips fall back. Both crates have no dependencies; no `crate_universe` entry.
- **Silero VAD's C entry point** (amended 2026-11-11, *my call*): a small Rust crate of our own in `third-party/tinyasr/`
  (not in the submodule) over tinyasr's public `Vad` / `VadState`, exporting load, a new stream, push (one speech
  probability per 512 samples) and free, with its own header. tinyasr becomes a `rust_library` that the shim's
  `rust_static_library` depends on, so the app still links **one** tinyasr archive. Checked 2026-11-11 with rustc
  1.98.1 outside Bazel: a static library built that way exports both the shim's functions and all of `tinyasr_*`
  (`third-party/mtproto-engine` already builds a `rust_static_library` over `rust_library` crates). The Bazel build of
  it is the plan's first task. If Bazel's rules don't reproduce it, the work stops there and the user decides; the
  fallback is the same functions added to tinyasr upstream, which moves the submodule pin to a commit the library's
  owner pushes.
- **Swift access:** an `objc_library` (or `cc_library`) per crate exposing the header as a Clang module, as
  `MTProtoEngineFFI` does; `ChatInputDictation` depends on both. Wrapping in a thin Swift type inside
  `ChatInputDictation` is the builder's call.
- Framework export lists (`Telegram/CLAUDE.md`): the archives link into `TelegramUIFramework` through
  `ChatInputDictation`; no new client or framework, so no list change.
- `CLAUDE.md`: a line under "Subsystem guides" pointing at the wrappers' guides, and the new host test in the host-test
  list.

## Logging

`dictationLog` lines (debug builds; read with `devicectl … --console` or Console.app), enough to judge a dictation from
the log alone:

- candidates, and which recognizer each would use;
- model loads (which file, ms) and downloads (start, progress at coarse steps, done/failed, ms);
- speech detection: where the first speech starts, the VAD's time for the replayed part, and (once) the VAD being
  unavailable;
- every tinylid check: seconds of speech and the recording time they span, the candidates' shares (and the top
  non-candidate), ms;
- the first pick, every switch (from → to, at what audio time), and the moment the language goes final;
- recognizer start/cancel, catch-up time after a start or switch, tinyasr `eou` events;
- the final text length and language;
- audio dropped by the 150 s cap, if ever.

## Testing

- **Unit tests** (`//submodules/TelegramUI/Components/Chat/ChatInputDictation:ChatInputDictationTests`), kept free of
  `PresentationStrings`: the pick/switch/finalize decision as a pure function of a series of tinylid outputs (first
  pick, unsure → wait → fallback, switch threshold and hysteresis, final at N, unsupported-language stop); the
  language → pack choice; the candidate list with tinyasr's languages; tinyasr event JSON → `Transcript`. The race's
  tests are removed with it; `choose`/`unsupportedLanguage`/`modelLabel` tests move to the tinylid scores.
- **Host smoke test** (macOS, no codesigning, like the other host `cc_test`s in the root `CLAUDE.md`): links both
  archives into one binary, loads the real models, runs tinylid and tinyasr on short clips, and times `tinylid_predict`
  at 2, 10 and 30 s of audio — the measurement the tunables start from. Also measures tinyasr's real-time factor with
  `INT8_DOT=0` (the slow-device path).
- **tinylid on our candidates** (host, a one-off measurement recorded in the wrappers' `CLAUDE.md`): restricted
  accuracy for en/ru and **ru/uk** (both tinyasr languages; never tested) at 1–3 s from onset, and how much Russian
  leaks to `be` unrestricted — which sets the unsupported-language floor. FLEURS dev clips, as the ECAPA benchmark used.
- **Session replay test:** the session takes its audio through a seam (the tap in the app, a clip in tests), so a
  dictation runs end to end without anyone speaking. A test replays Russian, English, and English-then-Russian clips
  with the real models as test data and checks the language picks, the switch and the final text's language. The same
  seam lets the builder drive a dictation in the simulator and record the in-place text replacement on a switch (the
  repo's rule for animated changes: verify from recorded frames).
- **Speech detection** (amended 2026-11-11; host tests in `ChatInputDictationEngineTests`):
  - the stretch rules as values (probabilities in → stretches out: both thresholds, the 0.25 s and 0.1 s durations,
    margins, merging, an open stretch);
  - the real VAD on generated noise louder than −40 dBFS (white, pink, a 50 Hz hum): no speech, where stage 1's level
    onset would have fired;
  - the real VAD on a Russian clip turned down well below −40 dBFS: speech found;
  - the coordinator behind a detector seam (a protocol, as the identifier has), with fakes that state speech and
    silence directly: noise before speech doesn't start the clock, pauses don't count toward the pick, the window holds
    only speech, the 60 s ceiling, Stop waits for the VAD, late VAD results after a cancel are ignored, a missing VAD
    counts everything; the pause pick (1.2 s of speech then a live 1 s pause → a check at once, the sure candidate or
    else the leader; 0.8 s then a pause → nothing; a pause inside replayed audio → nothing);
  - **the user's ask end to end, with the real models:** seconds of noise, then a Russian clip → the first check and
    the pick come only after 2 s of the speech; noise alone → no pick until Stop, then the leader; a clip whose
    pauses are spliced in before 1 s of speech → the pick waits for 2 s of speech; a short phrase, then silence →
    picked at the pause.
- **tinylid re-measured on joined speech** (host, FLEURS dev, the same 300 clips per language; recorded in the engine's
  `CLAUDE.md`). FLEURS is read speech with few pauses, so joined and continuous windows would score alike on it as is:
  each clip gets 1–3 s pauses of silence and of noise spliced in, and both windows are measured on that — the pair
  tables at 1/2/3 s of speech and the unsupported-language floor. *My calls:*
  - The measurement comes **before** the coordinator rework, so the code carries one window shape, not both.
  - The joined window stays unless, on the spliced clips, it is more than 2 points worse in 2 s pair accuracy for any
    pair, or makes more than 1% of Russian clips stop as unsupported. Then the **continuous window** is used instead:
    the recording from the first stretch (less the lead-in) to the end of the latest one, at most 30 s of recording.
    The clock stays seconds of speech either way, so with the continuous window it no longer equals what tinylid
    hears.
  - The builder makes the call, records the numbers in the engine's `CLAUDE.md`, and updates this spec to the window
    chosen; the user hears the outcome in the hand-over.
- **Builds:** the debug build (`Make.py build`) is the gate. A release build only once, to confirm the models are not in
  the `.ipa`.
- **Acceptance (the user):** a debug build on a phone; dictate in Russian, then English, then switch mid-dictation;
  read the logs.

## Tunables (start values, then measured)

| Tunable | Start | Measured by |
|---|---|---|
| First-pick window | 2 s of speech | logs on device, host timing |
| First-pick threshold (candidates' share) | 0.75 (as today) | logs |
| Longest wait before falling back to the leader | 4 s of speech | logs |
| Pause that picks early | 1 s without speech, after at least 1 s of speech | logs |
| Re-check cadence | 1 s of new speech | tinylid ms per check on device |
| Switch threshold | share ≥ 0.9 on 2 consecutive checks (1 when collapsed by a replay) | logs |
| N (switching ends) | 30 s of speech | — |
| Switching ends anyway | 60 s of recording after the first speech | — |
| VAD: speech starts above / continues at or above | 0.5 / 0.35 | silero's defaults |
| VAD: shortest stretch that counts | 0.25 s | silero's default |
| VAD: silence that ends a stretch | 0.1 s | silero's default |
| VAD: margin on each side of a stretch | 0.03 s | silero's default |
| Lead-in before the first stretch | 0.2 s | stage 1's onset measurement |
| Unsupported-language stop: non-served language score | ≥ 0.8 (as today) | host ru/be measurement |
| Unsupported-language stop: candidates' combined share below | 0.1 | host ru/be measurement |
| Unsupported-language stop: earliest, speech heard | 3 s | logs |
| Download stall deadline (stage 2) | 20 s without progress | — |

## Left to the builder

The Swift structure of the session rework, the progress UI's exact look, the re-check cadence and thresholds within the
table, the thin Swift wrappers, queue layout, when loaded models are released (memory warning, idle time), and test
clip choice. For the amendment: the shim crate's C API names and header, the detector seam's shape, how the VAD model
is loaded beside tinylid, and the noise generator and splice points of the re-measurement.

## Open questions

None.
