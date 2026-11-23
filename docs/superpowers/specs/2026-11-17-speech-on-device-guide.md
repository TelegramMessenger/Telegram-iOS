# On-device speech: tinyasr + tinylid integration guide

How to run speech recognition on the device in a Telegram client. One setup covers three features:

- **Dictation**: the microphone turns into text in the input field, live.
- **Voice message transcription**: a received or sent voice message becomes text with word timings.
- **Live captions in calls**: every participant's speech is captioned, sentence by sentence.

The numbers below (thresholds, timings, limits) are the ones Telegram Android ships with, and are good defaults.

---

## 1. Components

| Piece | What | Size (gzip) | Server list key (`languages`) |
|---|---|---|---|
| **tinyasr** recognizer | Zipformer2 transducers (RNN-T or TDT, stateless or LSTM decoder), int4, `.tzf`. One file per language group: `en-ru-uk`, `en-es-it-pt`, `en-ru-uz`, `en-fa`, `en-km`. Handles punctuation, capitalization, word timestamps and the end-of-turn head | ~30 MB each | Its languages, e.g. `["en","ru","uk"]` |
| **Silero VAD** | `silero_vad.onnx`, needed by every tinyasr model | ~2 MB | `["silero-vad"]` |
| **tinylid** | Spoken language ID, a 4-bit Whisper-tiny encoder. Its language list comes from the model file (currently 15 languages plus `other`) | ~4.4 MB | `["tinylid"]` |

Both libraries are Rust with a plain C API, have no dependencies, and start no threads of their own. They use SIMD:
NEON (`dotprod`) on arm64, SSE on x86_64, and SIMD128 on WASM.

- tinyasr: https://github.com/dkaraush/tinyasr. The header is `include/tinyasr.h`. A WASM build and a demo are at
  https://dkaraush.github.io/tinyasr/web/.
- tinylid: https://github.com/dkaraush/tinylid. The header is `include/tinylid.h`.

```bash
# tinyasr → target/release/libtinyasr.a
cargo build --release --features c-api
# tinylid → target/release/libtinylid.a  (or --crate-type cdylib)
cargo rustc --release --no-default-features --features c-api --lib --crate-type staticlib
```

Cross-compile them for each target you ship (e.g. `aarch64-apple-ios`, `aarch64-linux-android`, `x86_64-pc-windows-msvc`)
and link them statically.

**No model files ship inside the app.** They all come from the server.

---

## 2. Getting the models from the server

```
transcriptionModel#00c16f15 document:Document languages:Vector<string> version:int = TranscriptionModel;
messages.getTranscriptionModels#081f6321 version:int = Vector<TranscriptionModel>;
```

**The request.** `version` is the version of the speech library compiled into your client, as returned by
`tinyasr_version()` (currently `1`). The server returns only models your library can read. Don't hardcode it: a
library update that changes the model format raises it, and the server then offers the matching files.

**The response.** Each entry is identified by its `languages` set (compare it sorted):

- `["tinylid"]` is the language ID model.
- `["silero-vad"]` is the VAD.
- Anything else is a tinyasr model for those languages. The set of all its languages is what your speech settings
  offer.

**Each `document` is gzipped.** Check for the gzip magic bytes `1f 8b` and fall back to raw bytes if they're missing.
Download it through your normal file loader. Unzip it to a temporary file, then rename it into place. Remember the
`document.id` next to the file.

**An empty list, or an error, means no on-device speech at all.** Hide dictation, captions, local transcription and
the speech settings.

**Rules:**

- **Ask with a production account.** A test-DC account gets an empty list. Prefer the current account when it is on
  production. The list is the same for every account.
- **Cache the list** for offline use. Ask again:
  - once a day;
  - every hour while the list is empty, since models may be enabled for your app at any time;
  - after an app update or a change of `tinyasr_version()`;
  - when the speech settings open.

  The method's flood limit is 20 a minute, so don't ask more than once a minute.
- **Updates.** A newer `document.id` for a file you already have replaces it. This is how retrained models (including
  a tinylid with more languages) reach users. Do it in the background, only on Wi-Fi with auto-download on; the old
  file keeps serving until then. Load the new file and swap it in. Free the old handle once nothing runs on it,
  which means reference-counting the handles.
- **Missing files** download by themselves only when the user's auto-download preset for the current network is on.
  Otherwise they download only on an explicit action, such as picking a language in the settings or pressing
  Download.
- **A failed download** (for example a stale file reference) means the list is fetched again next time.
- **A model the compiled library can't read** makes `tinyasr_load` or `tinylid_load` fail. Treat it as missing.

---

## 3. Audio

Both libraries take **mono float PCM in [-1, 1]**:

- **tinyasr** needs **16 kHz**.
- **tinylid** accepts any sample rate (it resamples internally); 16 kHz is simplest.

Capture the microphone as 16 kHz mono. Voice messages are Ogg/Opus at 48 kHz. Decode them with `opusfile`
(`op_read_float_stereo`), downmix to mono, then decimate 48 kHz → 16 kHz by averaging every 3 samples. That is a box
filter, which is enough because speech is far below 8 kHz.

**Performance:**

- **Beam width.** Lower the beam on weak devices (§4).
- **big.LITTLE CPUs.** Pin inference threads to the fast cores. On Linux/Android, read
  `/sys/devices/system/cpu/cpuN/cpu_capacity` and keep the CPUs at ≥ 60% of the maximum capacity
  (`sched_setaffinity`). On the fast cores inference runs ~4× faster.
- **Run inference off the UI thread.** Each live session or file transcription runs on a thread of its own.

---

## 4. tinyasr API

```c
uint32_t tinyasr_version(void);                      // the library's API and model-file version: send it to the server
tinyasr_models *tinyasr_load(asr_bytes, asr_len, vad_bytes, vad_len, err, err_len); // bytes are copied
void tinyasr_free(models);
// live
tinyasr_session *tinyasr_session_new(models, langs, start_lang, clock /* or NULL */, beam);
const char *tinyasr_session_push(session, pcm, n);   // JSON array of events
const char *tinyasr_session_finish(session);         // flushes the rest
const char *tinyasr_session_lang(session);
void tinyasr_session_free(session);
// recorded file: only the full-context pass
tinyasr_file *tinyasr_file_new(models, pcm, n, langs, beam);
const char *tinyasr_file_next(file);                 // the next piece's words, NULL at the end
float tinyasr_file_progress(file);
const char *tinyasr_file_lang(file);
void tinyasr_file_free(file);
```

- **Threading.** A `tinyasr_models` can serve several sessions at once. Each session or file object is
  single-threaded. Returned strings belong to the object and stay valid until its next call.
- **`langs`** is a comma-separated list such as `"uk"` or `"ru,uk,en"`; NULL or `""` means all of the model's
  languages.
  - **One language** fixes it.
  - **Several languages** make every full-context pass decode in each of them and keep the surest result. That costs
    N times as much, so pass as few as you can. In practice the language usually comes from tinylid (§6).
- **`start_lang`** is the language the session starts in.
- **`clock`** returns monotonic seconds. With NULL, the library estimates re-decode timing itself.
- **`beam`** is the beam-search width of the full-context passes: the final text of a session and the whole of a file.
  The streaming partial text is always greedy.
  - `0` means the library default (4) and `1` means greedy, the fastest.
  - Wider beams are more accurate (the README's WER table is measured with beam 4) and cost more CPU.
  - **Use 2 on low-end devices and 4 on average and high-end ones**, by your platform's device tiering.

**Session events** (from `push` and `finish`):

```json
{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.9}]}  // final words: append them
{"type":"partial","open":[...],"tail":[...]}  // not final yet: replaces the previous partial
{"type":"language","lang":"uk"}               // with several langs: the recognizer switched to this one
{"type":"eou","at":3.1,"p":0.93}              // end-of-turn head at a pause; p > 0.5 means the sentence ended
```

- **`partial`** has two parts. `open` comes from the second, full-context pass and is more reliable. `tail` comes from
  the streaming pass. Showing them in different styles is optional.
- **The `join` flag on a word** means no space before it (a Khmer syllable inside a word). Join words with a space
  otherwise.
- **Word times** are seconds from the start of the audio you pushed. Keep them if you need timings for highlighting or
  trimming.
- **`tinyasr_file_next`** returns a JSON array of `{text,start,end}` (with `join`) for each piece, until NULL. Show the
  text as it grows; `progress` is between 0 and 1.

---

## 5. tinylid API

```c
TinylidModel *tinylid_load(bytes, len);              // immutable once loaded: share it across threads
void tinylid_free(m);
uint32_t tinylid_num_languages(m);
const char *tinylid_language(m, i);                  // "en", "uk", ..., "other" (older models: "nospeech")
int32_t tinylid_predict(m, audio, n, sample_rate, exact, probs_out);  // only the first 30 s count
```

**Read the language list from the model** after every load. Don't hardcode it: a newer model from the server may know
more languages. Codes are ISO 639-1, the same as tinyasr's. `other` and `nospeech` are catch-all classes, never a
language.

**Use `exact = 0` (fast).** It processes only the real audio and doesn't pad it to 30 s.

**Feed tinylid speech only.** Cut out pauses and room noise before predicting:

1. Split the 16 kHz audio into 30 ms frames (480 samples).
2. Compute each frame's energy in dB: `10·log10(mean(x²) + 1e-12)`.
3. Set the threshold to the 10th-percentile frame energy + 12 dB, but no lower than −55 dB.
4. Keep the frames above the threshold, plus 200 ms (about 7 frames) on each side, and concatenate them.

The kept length is the "speech ms" used everywhere below.

**Verdict.** Take the top language. It is **sure** when its probability is at least the threshold for the amount of
speech heard, and it isn't `other` or `nospeech`:

| Speech heard | Sure at |
|---|---|
| < 1 s | never |
| 1–2 s | 85% |
| 2–5 s | 75% |
| 5–10 s | 60% |
| ≥ 10 s | 50% |

**No flip-flop.** Once one language was sure, switching to another needs **80%**. Without this, ru/uk keeps flipping.

---

## 6. Routing: which model and which languages

A **route** is a tinyasr model plus the `langs` string passed to it, most likely language first. Three procedures pick
it.

### 6.1 The starting route (live speech)

- **Auto-Detect on (the default).** The candidates are the user's languages in priority order: the chat's language
  from the server, then the app language, keyboard languages, device locales, and the phone number's country.
  - The route's model is the model of the first candidate tinyasr knows.
  - If that language is in several models (English is in all of them), pick the one that has the most other
    candidates, with a downloaded one first.
  - `langs` is that language plus the other candidates the model has.
- **Auto-Detect off.** Use the languages the user enabled in the settings, the same way.
- **Remembering.** Save the last language tinylid was sure of in the user's own speech, and start the next dictation
  in it.

### 6.2 `routeFor(lang)`: tinylid is sure

Look for a model with `lang` in this order:

1. the current model, if it has `lang`;
2. a downloaded model with `lang`;
3. the model to download, but only if `lang` is a candidate or tinylid is sure of it.

The route is that model with `langs = lang`. If no model knows `lang`, stay on the current route. Optionally, hand
the speech to the system's network recognizer if you offer that fallback.

### 6.3 `routeAmong(probs)`: tinylid isn't sure (a short phrase)

1. Take every language tinylid gives ≥ 10% that some model can take.
2. Choose the model holding most of their probability.
3. Pass those languages as `langs`, sorted by probability, plus the current language if that model has it.

tinyasr then decodes in each one and keeps the surest.

### 6.4 Sibling rule (live speech only)

Don't recognize a language just because it shares a model with a candidate. For example, with an `en, ru` keyboard
and the `en-ru-uk` model, leave `uk` out. A language the user picked by hand is always allowed. The rule doesn't apply
to voice messages.

---

## 7. Feature recipes

### 7.1 Dictation (the user's microphone)

- **Keep the whole capture.** Store all of it (16 kHz) in a growing buffer. A language switch replays it.
- **Run the session on its own thread.** Read new audio from the buffer and push it in chunks of ≤ 320 ms, so a replay
  produces text progressively. When there is no new audio, sleep about 40 ms.
- **Show `committed + partial`.** Commits append to the committed text; each partial replaces the previous one.
- **Missing model.** If the route's model isn't downloaded, keep capturing while it downloads, then recognize from the
  start of the capture.
- **Language with Auto-Detect.** Run tinylid on the whole capture at 1, 2, 5 and 10 s of speech, and after each pause
  that follows new speech.
  - **A sure language on another route:** drop the session and start a new one on the new route from the start of
    the capture (the replay). Save the language for next time.
  - **A sure language on the same route:** confirmed. Save it.
- **Stop.** Call `tinyasr_session_finish` and let the session flush. If the language was never confirmed, give
  tinylid one more verdict on all the speech:
  - sure (≥ 60%) → `routeFor`;
  - unsure → `routeAmong`.

  If the result is a different route, run the capture again through `tinyasr_file_*`, a single full-context pass.

### 7.2 Voice message transcription

- **Decode.** Decode the `.ogg` file to 16 kHz floats (§3).
- **Language.** Language ID always runs here, **whatever languages are picked in the settings**: the message may be in
  someone else's language. Make sure tinylid is downloaded for this even when Auto-Detect is off, waiting up to 30 s
  for it the first time.
  1. Take the first 90 s and cut it down to speech only (§5). tinylid uses the first 30 s of what's left.
  2. Require at least 500 ms of speech.
  3. Pick the route:
     - sure at ≥ 60% → `routeFor(lang)`;
     - unsure → `routeAmong`;
     - no verdict → the user's default route.
- **Download the model** if the route needs one, then transcribe with `tinyasr_file_new` and loop on
  `tinyasr_file_next`. Show the text as each piece arrives.
- **Timings.** Keep the word timings for highlighting the current word during playback.
- **Persist the result** locally with the message, apart from the server's transcription.
- **Settings.** It is off by default for Premium users (who have server transcription) and on for everyone else.

### 7.3 Live captions in calls

Get each participant's decoded incoming audio from the call engine as 16 kHz chunks, keyed by the participant's
audio SSRC. Add the user's own microphone under a separate key, and skip it while they are muted.

- **One tinyasr session per speaker.** A session opens when the speaker's chunk RMS reaches about −38 dBFS (400 in
  PCM16), and closes after 6 s of silence. At most **4 sessions** run at once, so a call with many quiet participants
  costs nothing.
- **Pre-roll.** Keep the last 0.5 s before speech and push it first, so the first word isn't cut.
- **Sentences:**
  - `eou` with `p > 0.5` ends the sentence. If words are still open, wait until the partial is empty, then start a new
    caption. The committed text starts over.
  - A pause of 1.6 s that the end-of-turn head let through also starts a new caption.
  - A monologue longer than ~180 chars continues in a new caption.
- **Language.** A speaker's session starts in the last language tinylid was sure of for them in this call. For the
  user it is their last dictation language; otherwise it is the call's starting route.
  - tinylid listens as the speech grows, at 1, 2, 5, 10 and 20 s of speech, with the thresholds from §5, re-checking
    after each extra 0.5 s of audio.
  - **A sure language on another route:** open a session on the new route, **replay the current sentence's audio**
    into it, and free the old one.
  - **The new route's model isn't loaded yet:** start loading it and switch at the next verdict instead of waiting.
  - **Limit:** stop running tinylid on a speech after 60 s of audio without reaching 20 s of speech.
- **Threads.** Captions run on one worker thread that polls about every 60 ms. tinylid predictions run on their own
  thread and post results back to the worker.

---

## 8. Settings worth offering

- **Languages.** Auto-Detect (the default) or a fixed set. Each language shows its model's download state and size.
  Note that one model download covers several languages.
- **Transcribe voice messages locally** on/off.
- **Fallback** to the system's network recognizer for languages that no model knows. Optional.
- **Delete all models** (the files, plus the remembered `document.id`s). Free loaded handles once nothing uses them.
- **Auto-download.** Missing models follow the user's media auto-download preset for the current network. Updates to
  existing files download on Wi-Fi only.
