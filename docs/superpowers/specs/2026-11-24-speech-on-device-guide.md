# On-device speech: tinyasr + tinylid integration guide

How to run speech recognition on the device in a Telegram client. One setup covers every speech feature:

- **Dictation**: the microphone turns into text in the input field, live.
- **Live text while recording a voice message**: the recording is recognized as it is made, and can be sent as text.
- **Voice message transcription**: a received or sent voice message becomes text with word timings.
- **Live captions in calls**: every participant's speech is captioned, sentence by sentence.
- **Captions for video**: stories, the video editor and the video player caption a video's own audio track.

The numbers below (thresholds, timings, limits) are the ones Telegram Android ships with, and are good defaults.
The Android sources that implement all of this are next to this file in `android/`; §11 says which file does what.

---

## 0. What changed since the 16 November revision

If you integrated from the previous version of this guide, this is the list to go through.

**Libraries**

- **`tinyasr_version()` is now `6`** (was `1`). The model format went TZF1/2 → TZF3 (the file names its own
  languages) → TZF4 (a per-language decoder vector, so a dialect or script code shapes the output) → TZF5 (models
  without English, such as `fr-de`) → TZF6 (each language carries its writing rules: which marks end a sentence,
  and whether timings are per word or per character). Version 6 still reads every older file. Never hardcode
  the number (§2).
- **Timed units can be characters.** A language written without spaces (Chinese, in TZF6 models) comes out one
  character per timed unit, each with `join`, the same way Khmer comes out in syllables. A client that honours
  `join` needs no change (§5).
- **New: language variants.** A model's languages are no longer plain ISO codes only. They are BCP 47-like codes
  the file itself names: `uz-Latn`, `uz-Latin-Russian`, `uz-Cyrl`. New functions `tinyasr_lang_count` /
  `tinyasr_lang` list them. `langs` and `start_lang` take these codes; matching is case-insensitive (§3, §5).
- **New: threads.** `tinyasr_set_threads` and `tinyasr_set_parallel_for` split the big steps of a pass over
  several cores (1.5–2× faster). Requires the `std` feature (§4).
- **New: NULL-safe API.** Every tinyasr function accepts NULL for its object and does nothing, and `tinyasr_load`
  validates the file and never crashes on a corrupt or foreign one. A failed load needs no special code path.
- **Changed events.** In a pause where the end-of-turn head says the speaker goes on, the last word of the
  `partial` ends with `...`. `finish` now also emits an `eou` when the last sentence is open; with `p ≤ 0.5` its
  last word ends with `...` (§5).
- **Speed.** Full-context passes are about 1.5–2× faster and use 40% less RAM; the streaming delay from a word
  spoken to a word shown went from 0.57 s to 0.14 s. x86_64 has AVX-512 VNNI / AVX-VNNI / AVX2 kernels now.
- **License.** tinyasr and its model files are GPL-3.0-or-later (§1).
- **New in tinylid: `tinylid_restrict`.** It folds the probabilities onto the languages the host can use:
  Ukrainian heard with only `ru` allowed counts as Russian (§6).
- **tinylid knows 58 languages** plus `other` (was 15). The file is 3.9 MB gzipped.

**Models**

- New models: **`ar`**, **`id-ms`**, **`fr-de`**, and **`uz`** with three variants (Latin, Latin with Russian
  words in Cyrillic, Cyrillic). **`en-ru-uz` is gone**; the plain `id` model was replaced by `id-ms`.
- Not every model has English any more. Don't assume `en` is in the route.
- The server may list an older and a newer model for the same language at once. Skip the superseded one (§3.3).

**Server**

- **`speech_to_text` app config key** gates everything: `enabled`, `premium` or `disabled` (§2.1).
- **`messages.getTranscriptionLangs`** gives the languages to detect between in a chat. Android implements it
  but has the call switched off for now, so it runs on the keyboard's languages alone (§7.1).
- **Expired file references** of a model document are refreshed by calling `messages.getTranscriptionModels`
  again (§2.3).

**Client behaviour**

- **Candidates are narrower.** Without the server's languages for the chat, only the keyboard's languages count.
  The app language, the device locales and the phone number's country are no longer used (§7.1).
- **tinylid is restricted in dictation** to the candidates and the languages that have a route (§7.2).
- **A voice message in an unknown language is not transcribed** on the device, instead of producing nonsense in
  the nearest model's language (§8.3).
- **A voice message longer than about 82 minutes** is not transcribed on the device (§8.3).
- **Call captions keep a per-speaker language rating**, so one misheard phrase doesn't move a long Russian
  speaker to Ukrainian (§8.4).
- **tinylid updates on any network** and is checked once an hour when used; recognizer models still update on
  Wi-Fi only, and the settings show an **Update** button for the ones that were skipped (§2.3, §9).
- **The "fall back to the system's network recognizer" option was removed.** With 14 languages on the device it
  no longer earns its place. No speech ever leaves the device.
- **New features:** live text while recording a voice message (§8.2), hold-to-dictate where voice messages are
  forbidden (§8.1), captions in stories, in the video editor and in the video player (§8.5).
- **New settings:** "Live text while recording" as a switch of its own, a language's variant, and an Update
  button for a model with a newer file (§9).

---

## 1. Components

| Piece | What | Size (gzip) | Server list key (`languages`) |
|---|---|---|---|
| **tinyasr** recognizer | Zipformer2 transducers (RNN-T or TDT, stateless or LSTM decoder), int4, `.tzf`. One file per language group (below). Handles punctuation, capitalization, word timestamps and the end-of-turn head | 29–33 MB each | Its language codes, e.g. `["en","ru","uk"]` or `["uz-Latn","uz-Latin-Russian","uz-Cyrl"]` |
| **Silero VAD** | `silero_vad.onnx`, needed by every tinyasr model | ~1.9 MB | `["silero-vad"]` |
| **tinylid** | Spoken language ID, a 4-bit Whisper-tiny encoder. Its language list comes from the model file (currently 58 languages plus `other`) | ~3.9 MB | `["tinylid"]` |

**Recognizer models today** (14 languages; the server's list is the source of truth, not this table):

| Model | Languages |
|---|---|
| `en-ru-uk` | English, Russian, Ukrainian |
| `en-es-it-pt` | English, Spanish, Italian, Portuguese |
| `uz` | Uzbek in three variants: `uz-Latn`, `uz-Latin-Russian`, `uz-Cyrl` |
| `en-fa` | English, Persian |
| `en-km` | English, Khmer |
| `ar` | Arabic |
| `id-ms` | Indonesian, Malay |
| `fr-de` | French, German |

Both libraries are Rust with a plain C API and no dependencies. They use SIMD: NEON (`i8mm`, `dotprod`) on arm64,
AVX-512 VNNI / AVX-VNNI / AVX2 on x86_64, and SIMD128 on WASM. tinylid starts no threads. tinyasr starts none unless
you ask it to (§4).

- tinyasr: https://github.com/dkaraush/tinyasr. The header is `include/tinyasr.h`. A WASM build and a demo are at
  https://dkaraush.github.io/tinyasr/web/.
- tinylid: https://github.com/dkaraush/tinylid. The header is `include/tinylid.h`.

```bash
# tinyasr → target/release/libtinyasr.a
cargo build --release --features c-api
# tinylid → target/release/libtinylid.a  (or --crate-type cdylib)
cargo rustc --release --no-default-features --features c-api --lib --crate-type staticlib
```

Cross-compile them for each target you ship (e.g. `aarch64-apple-ios`, `aarch64-linux-android`,
`x86_64-pc-windows-msvc`) and link them statically.

- **Keep tinyasr's default `std` feature if you want threads.** A `--no-default-features` build is `no_std`: it
  works, but `tinyasr_set_threads` and `tinyasr_set_parallel_for` do nothing and every pass runs on one thread.
- **Linking both archives into one binary.** Each Rust static library carries its own copy of `core` and `alloc`,
  and two archives from the same compiler name those symbols alike, which gives duplicate-symbol errors. Android
  pre-links each archive into one object and keeps only the C API global
  (`ld.lld -r --whole-archive`, then `llvm-objcopy --keep-global-symbol='tinyasr_*'`). See
  `android/native/build_tinyasr.sh`.
- **License.** tinyasr and the model files are GPL-3.0-or-later: an app that ships them has to publish its source.
  The models were trained mostly on YODAS v3 (CC BY 3.0); Silero VAD is MIT.

**No model files ship inside the app.** They all come from the server.

---

## 2. Availability and getting the models

### 2.1 The gate

Two things must hold before any speech UI is shown:

1. **The `speech_to_text` app config key allows it.** Its values are `enabled` (everyone), `premium` (Premium
   users only) and `disabled`. Android defaults to `enabled` when the key is absent; any unknown value counts as
   `disabled`.
2. **The server's model list has at least one tinyasr model** (§2.2).

Android then tells two levels apart:

- **Supported** = both of the above. The speech settings and local transcription of voice messages are shown.
- **Usable** = supported, and either a model is already downloaded or the auto-download preset for the current
  network is on. Dictation, live text while recording and captions are offered only then. Otherwise the user
  first has to download a language in the settings.

### 2.2 The model list

```
transcriptionModel#00c16f15 document:Document languages:Vector<string> version:int = TranscriptionModel;
messages.getTranscriptionModels#081f6321 version:int = Vector<TranscriptionModel>;
```

**The request.** `version` is the version of the speech library compiled into your client, as returned by
`tinyasr_version()` (currently `6`). The server returns only models your library can read. Don't hardcode it: a
library update that changes the model format raises it, and the server then offers the matching files.

**The response.** Each entry is identified by its `languages` set (compare it sorted, ignoring case):

- `["tinylid"]` is the language ID model.
- `["silero-vad"]` is the VAD.
- Anything else is a tinyasr model, and `languages` holds its codes. A code may carry subtags (`uz-Cyrl`); the
  part before the first `-` is the base language (§3).

**Each `document` is gzipped.** Check for the gzip magic bytes `1f 8b` and fall back to raw bytes if they're
missing. Download it through your normal file loader. Unzip it to a temporary file, then rename it into place.
Remember the `document.id` next to the file.

**An empty list, or an error, means no on-device speech at all.** Hide dictation, captions, local transcription
and the speech settings.

### 2.3 Rules

- **Ask with a production account.** A test-DC account gets an empty list. Prefer the current account when it is
  on production. The list is the same for every account.
- **Cache the list** for offline use. Ask again:
  - once a day;
  - every hour while the list is empty, since models may be enabled for your app at any time;
  - after an app update or a change of `tinyasr_version()`;
  - when the speech settings open.

  The method's flood limit is 20 a minute, so don't ask more than once a minute.
- **Recognizer and VAD updates.** A newer `document.id` for a file you already have replaces it. This is how
  retrained models reach users. Do it in the background, only on Wi-Fi with auto-download on; the old file keeps
  serving until then. If the update was skipped, show an **Update** button for that language in the settings,
  which downloads on any network. Check a model for an update at most once a day, when it is used.
- **tinylid updates differently.** tinylid picks the language of everything, and an old file doesn't know the
  newer languages, so a newer tinylid replaces the old one **on any network**. When it is about to be used, ask
  the list again (at most once an hour) and download a newer document at once.
- **Swapping.** Load the new file and swap it in. Free the old handle once nothing runs on it, which means
  reference-counting the handles.
- **Missing files** download by themselves only when the user's auto-download preset for the current network is
  on. Otherwise they download only on an explicit action: picking a language in the settings, pressing Download,
  or asking for captions on a video.
- **Download the VAD beside the model**, not after it. One after the other, the 2 MB VAD alone adds about 2 s,
  mostly the server's first-reply wait.
- **A failed download** (for example a stale file reference) means the list is fetched again next time.
- **Expired file references.** A model's `document.file_reference` expires like any other. Refresh it by calling
  `messages.getTranscriptionModels` again with the same `version`, and take the document with the same `id`.
- **A model the compiled library can't read** makes `tinyasr_load` or `tinylid_load` fail. Delete the file,
  forget its `document.id`, and treat it as missing.
- **Give up on a stalled download** after 2 minutes without progress. The next use tries again.

---

## 3. Models, languages and variants

### 3.1 Codes

A tinyasr model file names its own languages; the library knows none of its own. Read them after every load:

```c
uint32_t n = tinyasr_lang_count(models);
for (uint32_t i = 0; i < n; i++) puts(tinyasr_lang(models, i));   // "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"
```

- A **code** is what you pass to tinyasr in `langs` and `start_lang`.
- Its **base language** is the part before the first `-`, lowercased: `uz-Latin-Russian` → `uz`. The base is what
  tinylid, the candidates, the settings and the routing in §7 work with.
- Several codes with the same base are that language's **variants**. They share the acoustic model and differ in
  what is written: Uzbek in Latin script, in Latin script with Russian words left in Cyrillic, or in Cyrillic.
- Before a model is loaded, the server's `languages` vector gives the same codes. Once it is loaded, the file's
  own list wins.
- Codes are matched case-insensitively (the server may lowercase them). Codes the model lacks are ignored.

### 3.2 Choosing a variant

Routing produces base languages. Right before calling tinyasr, turn each base into one code of the route's model:

1. the variant the user picked for that base language, if the model has it;
2. else the model's default variant: the one in the language's usual script with nothing more
   (`uz` → Latin by CLDR's likely subtags → `uz-Latn`, not `uz-Latin-Russian`);
3. else the model's first code for that base;
4. a model without variants of it: the base code itself.

Store the pick per base language (Android: the preference `asr_variant_<lang>`). It applies to every feature.

**Naming a variant in the UI.** Android shows "Uzbek (Latin)", built from the language's name plus a label for
the subtags:

1. a server langpack string keyed `Language` + each subtag capitalized: `LanguageUzLatinRussian`;
2. else the system's own names when it knows every subtag (a 4-letter subtag is a script, a 2-letter or 3-digit
   one a region): `uz-Cyrl` → "Cyrillic";
3. else the subtags as written, capitalized and joined with ", ".

### 3.3 Several models for one language

The server's list can hold more than one model with the same base language: English is in four of them, and an
older model may stay listed next to its replacement.

- **Quality of a model for a base language** = `2 × (number of variants)`, `+ 1` if any of them has subtags. A
  model with `uz-Latn`, `uz-Latin-Russian`, `uz-Cyrl` scores 7; an old one with a bare `uz` scores 2.
- **The model of a language** (for its settings row, and as the download target) is the one with the highest
  quality for it; the first in the server's order among equals.
- **Skip a superseded model entirely.** Drop a model from the list when every one of its languages is offered at
  least as well by other models and at least one is offered better, or when one other model holds all of its
  languages and more (`id` next to `id-ms`). Repeat until nothing changes. This is how the old `en-ru-uz` stops
  being offered once `uz` and `en-ru-uk` are listed.
- **Keep downloaded models the server no longer lists** usable, after the listed ones, unless they are superseded.
- **The settings' language rows**: each model's base languages that no model before it has. English belongs to the
  first model with it.

**File names.** Android names a model's file after its codes: plain codes joined with `-` (`en-ru-uk.tzf`), and
with `+` when any code has subtags (`uz-Latn+uz-Latin-Russian+uz-Cyrl.tzf`), so a new model never takes an older
model's name.

---

## 4. Audio and performance

Both libraries take **mono float PCM in [-1, 1]**:

- **tinyasr** needs **16 kHz**.
- **tinylid** accepts any sample rate (it resamples internally); 16 kHz is simplest.

Capture the microphone as 16 kHz mono. Voice messages are Ogg/Opus at 48 kHz. Decode them with `opusfile`
(`op_read_float_stereo`), downmix to mono, then decimate 48 kHz → 16 kHz by averaging every 3 samples. That is a
box filter, which is enough because speech is far below 8 kHz.

**Performance:**

- **Beam width.** Lower the beam on weak devices (§5).
- **Run inference off the UI thread.** Each live session or file transcription runs on a thread of its own.
- **big.LITTLE CPUs: pin the calling thread to the fast cores.** Inference in short bursts looks like a light
  load to the scheduler, which leaves it on a little core, about 4× slower. On Linux/Android, read
  `/sys/devices/system/cpu/cpuN/cpu_capacity` and `sched_setaffinity` the thread that calls tinyasr.
- **Threads.** By default every call runs on the calling thread. Two ways to use more, set on the models right
  after `tinyasr_load`, before any session or file of them runs:
  - `tinyasr_set_threads(m, n)`: the library's own `n − 1` extra threads. They start on the first parallel step
    from the thread making that call and inherit its CPU affinity, so pin first.
  - `tinyasr_set_parallel_for(m, fn, user, n)`: your own pool runs the tasks and the library starts no thread.
    On Apple platforms `dispatch_apply_f` has exactly the task signature.

  Results are the same to the bit for any number of threads.
- **How many threads: the cores of the fastest cluster, and no more.** A step waits for its slowest task, so
  mixing big and little cores is often slower than the big ones alone. Measured: 2 threads on the 2 prime cores
  of a Snapdragon 8 Elite give about 1.5×, more give nothing; 4 threads on an Apple M5 Pro give about 2× on files
  and 1.7× on streaming.
- **Android's rule: the big cores only, at most 4 threads** (more is no faster on a phone). Count the cores
  within 90% of the largest capacity. With 2 or more of them, pin to those. With a single prime core (1 + 3 + 4
  designs), pin to the cores within 60% of the largest, which adds the performance cores. Use as many threads
  as cores pinned, capped at 4. Never the little cores. With no capacities (old kernels, emulators), don't pin
  and use one thread. Pin every thread that calls tinyasr, the call-captions worker included, since the
  library's threads inherit the affinity of whichever thread makes the first parallel call.
- **Apple:** run the calls at user-initiated QoS and use `hw.perflevel0.physicalcpu` threads.

---

## 5. tinyasr API

```c
uint32_t tinyasr_version(void);                      // the library's API and model-file version: send it to the server
tinyasr_models *tinyasr_load(asr_bytes, asr_len, vad_bytes, vad_len, err, err_len); // bytes are copied
void tinyasr_free(models);
uint32_t tinyasr_lang_count(models);                 // the model's language codes, in the file's order
const char *tinyasr_lang(models, i);                 // "en", "uz-Cyrl", ...; valid while the models are loaded
void tinyasr_set_threads(models, n);                 // optional, §4
void tinyasr_set_parallel_for(models, parallel_for, user, n);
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
- **NULL is accepted everywhere.** A function given NULL for its object does nothing and returns NULL, `0`
  (`tinyasr_lang_count`) or `-1` (`tinyasr_file_progress`). `tinyasr_load` checks the file and returns NULL with
  the reason in `err` for a corrupt file or one of another version.
- **`langs`** is a comma-separated list of the model's codes, such as `"uk"`, `"ru,uk,en"` or `"uz-Cyrl"`; NULL
  or `""` means all of the model's languages. Pass codes, not base languages (§3.2).
  - **One language** fixes it.
  - **Several languages** make every full-context pass decode in each of them and keep the surest result. That
    costs N times as much, so pass as few as you can. In practice the language usually comes from tinylid (§7).
- **`start_lang`** is the code the session starts in; NULL means the first of `langs`.
- **`clock`** returns monotonic seconds. With NULL, the library estimates re-decode timing itself.
- **`beam`** is the beam-search width of the full-context passes: the final text of a session and the whole of a
  file. The streaming partial text is always greedy.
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

- **`partial`** has two parts. `open` comes from the second, full-context pass and is more reliable. `tail` comes
  from the streaming pass. Android treats `committed + open` as stable text and styles only the `tail` as a draft.
- **A trailing `...`.** In a pause where the end-of-turn head says the speaker goes on, the last word of the
  partial ends with `...`. It is part of the word's text and goes away when the speaker continues.
- **`eou` at `finish`.** When the last sentence is still open, `finish` emits an `eou` too. With `p ≤ 0.5` the
  speaker was cut off mid-thought and the last committed word ends with `...`.
- **`language`** carries one of the model's codes. Take its base language (§3.1) before showing or comparing it.
- **The `join` flag on a word** means no space before it. A "word" is a timed unit: a whole word in most
  languages, a syllable in Khmer, a single character in Chinese (a run of Latin letters or digits stays one
  unit, and punctuation stays with the unit before it). Join units with a space unless `join` is set. Don't
  assume a unit is a whole word when highlighting or trimming.
- **Sentence ends come from the model.** Besides `. ? ! …`, a language's own marks (`。？！` in Chinese, `។` in
  Khmer) end a sentence. If your client splits text into sentences or caption lines itself, as Android does for
  video captions (§8.5), treat those as ends too.
- **Word times** are seconds from the start of the audio you pushed. Keep them if you need timings for
  highlighting or trimming.
- **`tinyasr_file_next`** returns a JSON array of `{text,start,end}` (with `join`) for each piece, until NULL.
  Show the text as it grows; `progress` is between 0 and 1.

---

## 6. tinylid API

```c
TinylidModel *tinylid_load(bytes, len);              // immutable once loaded: share it across threads
void tinylid_free(m);
uint32_t tinylid_num_languages(m);
const char *tinylid_language(m, i);                  // "en", "uk", ..., "other" (older models: "nospeech")
int32_t tinylid_predict(m, audio, n, sample_rate, exact, probs_out);  // only the first 30 s count
int32_t tinylid_restrict(m, probs, langs, out);      // fold probs onto the languages you can use
```

**Read the language list from the model** after every load. Don't hardcode it: a newer model from the server may
know more languages. Codes are ISO 639-1, the same as tinyasr's base languages. `other` and `nospeech` are
catch-all classes, never a language.

**Use `exact = 0` (fast).** It processes only the real audio and doesn't pad it to 30 s.

**Feed tinylid speech only.** Cut out pauses and room noise before predicting:

1. Split the 16 kHz audio into 30 ms frames (480 samples).
2. Compute each frame's energy in dB: `10·log10(mean(x²) + 1e-12)`.
3. Set the threshold to the 10th-percentile frame energy + 12 dB, but no lower than −55 dB.
4. Keep the frames above the threshold, plus 200 ms (about 7 frames) on each side, and concatenate them.

The kept length is the "speech ms" used everywhere below.

**`tinylid_restrict(m, probs, langs, out)`** limits a prediction to the languages the host can use. `langs` is a
comma-separated list of codes (`"ru,en"`; a code with subtags counts as its base). A language outside the list
gives its probability to its most likely listed close language: Ukrainian speech with only `ru` listed counts as
Russian. The groups of close languages are stored in the model file. A language with no close listed one goes to
`other`. `out` may be `probs` itself, and then sums to 1 over the listed languages and `other`. NULL or an empty
list copies `probs`. Use it for the user's own speech (§7.2), not for other people's.

**Verdict.** Take the top language. It is **sure** when its probability is at least the threshold for the amount
of speech heard, and it isn't `other` or `nospeech`:

| Speech heard | Sure at |
|---|---|
| < 1 s | never |
| 1–2 s | 85% |
| 2–5 s | 75% |
| 5–10 s | 60% |
| ≥ 10 s | 50% |

**No flip-flop.** Once one language was sure, switching to another needs **80%**. Without this, ru/uk keeps
flipping.

---

## 7. Routing: which model and which languages

A **route** is a tinyasr model plus the base languages to recognize in, most likely first. It also carries the
candidates it was built from. Right before the tinyasr call, each base language becomes a code (§3.2). Three
procedures pick the route.

### 7.1 Candidates and the starting route (live speech)

**Candidates** are the languages the user is likely to speak in this chat, in order:

1. **The server's languages for the chat**, when it gave any:

   ```
   messages.getTranscriptionLangs#ba6cd9aa flags:# peer:flags.0?InputPeer = Vector<string>;
   ```

   Ask once per chat when a recording starts there, and keep the answer in memory. Codes may come with `_` or a
   region; reduce each to its base language and drop duplicates. **Android has this request switched off for
   now**: the code is there (`DictationLanguages.request`), but nothing calls it, so step 2 always applies.
2. **Otherwise only the keyboard's languages**: the current layout first, then the other enabled layouts of the
   current keyboard. The app language, the device locales and the phone number's country are not candidates:
   they aren't necessarily spoken.

**The starting route:**

- **Auto-Detect on (the default).** Take the first candidate that some model knows.
  - If that language is in several models, score each: `1000 × quality` (§3.3), `+ 10` for every other candidate
    the model has, `+ 1` if it is downloaded. The highest wins.
  - The route's languages are that language plus the other candidates the model has.
  - If no candidate is known to any model: the first downloaded model (else the first listed), with all of its
    languages.
- **Auto-Detect off.** Use the languages the user enabled in the settings the same way: the first candidate that
  is enabled goes first, else the first enabled language.
- **Remembering.** Save the last language tinylid was sure of in the user's own speech, and start the next
  dictation in it (through `routeFor`, §7.2).
- **The list isn't known yet:** there is no route. Ask for the list and report "unavailable".

### 7.2 `routeFor(lang)`: tinylid is sure

Look for a model with `lang` in this order:

1. the current model, if it has `lang`;
2. a downloaded model with `lang`;
3. the model of `lang` (§3.3) to download, but only if `lang` is a candidate or tinylid is sure of it.

Steps 1–3 also have to pass the sibling rule (§7.4) for live speech. The route is that model with `lang` alone.
If no model knows `lang`, stay on the current route.

**Restrict tinylid first, for the user's own speech.** In dictation, pass `tinylid_restrict` the candidates plus
every tinylid language that `routeFor` would find a model for. Speech in a language the user has no use for then
lands on its closest usable one instead of pulling the route away or reading as `other`.

### 7.3 `routeAmong(probs)`: tinylid isn't sure (a short phrase)

1. Take every language tinylid gives ≥ 10% that some model can take. Here a model that isn't downloaded counts
   only for a candidate language.
2. Choose the model holding most of their probability. If none holds any, there is no route.
3. Pass those languages, sorted by probability, plus the current route's first language if that model has it.

tinyasr then decodes in each one and keeps the surest.

### 7.4 Sibling rule (live speech only)

Don't recognize a language just because it shares a model with a candidate. A language is allowed on a model
when any of these holds:

- it is English, or it is a candidate;
- Auto-Detect is off and the user enabled it by hand;
- no other non-English candidate is in that model.

For example, with an `en, ru` keyboard and the `en-ru-uk` model, `uk` is left out: it is only there because `ru`
is. With an `en` keyboard and `en-fa`, `fa` is fine. The rule doesn't apply to voice messages or other people's
speech in a file.

---

## 8. Feature recipes

### 8.1 Dictation (the user's microphone)

**Engine**

- **Keep the whole capture.** Store all of it (16 kHz PCM16) in a growing buffer, up to 10 minutes. A language
  switch replays it.
- **Start capturing before the recognizer is ready.** The recognizer hears the capture from its start, so the
  first words aren't lost while the voice recorder lets go of the microphone or a model loads.
- **Run the session on its own thread.** Read new audio from the buffer and push it in chunks of ≤ 320 ms, so a
  replay produces text progressively. When there is no new audio, sleep about 40 ms.
- **Show `committed + partial`.** Commits append to the committed text; each partial replaces the previous one.
  Report how many leading characters are stable (`committed + open`), so the UI can draw the rest as a draft.
- **Missing model.** If the route's model isn't downloaded, keep capturing while it downloads, then recognize from
  the start of the capture. If it can't be downloaded, end with an error.
- **Language with Auto-Detect.** A timer every 700 ms looks at the whole capture once it has 0.5 s more audio.
  It measures the speech in it (§6) and runs tinylid, restricted as in §7.2, when:
  - the speech reaches the next step of **1, 2, 5, 10 s**; or
  - there is **a pause after new speech**: at least 1 s of speech in all, less than 100 ms more since the last
    tick, and at least 100 ms more than at tinylid's last answer.

  Then, for a sure verdict (§6 thresholds):
  - **on another route:** drop the session and start a new one on the new route from the start of the capture
    (the replay). Save the language for next time. Once a language was confirmed, this needs 80%.
  - **on the same route:** confirmed. Save it.
- **The language shown** (the language button) is the route's first language once words come, then whatever the
  recognizer's own `language` event or tinylid's verdict says.
- **A language picked by hand during dictation** fixes the route to that language alone, stops tinylid, and
  replays the whole capture in it (downloading the model first if needed).
- **Stop.** Call `tinyasr_session_finish` and let the session flush. If the language was never confirmed, stop
  the capture and give tinylid one more verdict on all the speech (at least 500 ms of it), sure at
  `min(60%, the §6 threshold)`:
  - sure → `routeFor`;
  - unsure → `routeAmong`.

  If the result is a different route, run the capture again through `tinyasr_file_*`, a single full-context
  pass: once the capture is over there is nothing to stream.

**Interface (Android)**

- **Starting.** Dictation grows out of the voice-record button. There are two entries:
  - **Slide to "A".** While holding the microphone, sliding up-left at about 45° (25–65°, 64 dp of travel)
    cancels the voice recording and starts dictation; the record circle morphs into the dictation controls.
    This gesture is offered only when live text while recording (§8.2) is off, because that feature covers the
    same need.
  - **Hold to dictate where voice messages are forbidden.** If the chat or the user's privacy forbids voice
    messages but text is allowed, the microphone button becomes a dictation button (its own icon, "Hold to
    dictate"). It requires a model for one of the keyboard's languages; English counts only when it is the
    keyboard's only language, since most keyboards have it next to the language actually spoken. The
    recording UI is reused: lift to stop and keep the text, slide to cancel, lock for hands-free with pause
    and resume, tap the circle to send.
- **Warm up on every voice recording.** When any voice recording starts, compute the route, start downloading
  or loading its model and tinylid. Dictation or live text can then start at once.
- **While listening.** The hint reads "Listening…", or "Downloading model… 12 / 31 MB" while files download.
  A cancel button replaces the emoji button. The send slot shows three level bars driven by the microphone
  level, and a round stop button floats above it. A glow around the field follows the voice.
- **Bars turn into a send button** after 1.2 s of silence with no new text, when the field has text. They come
  back on new speech. Speech is a level above 0.38 for at least 150 ms. Tapping it sends at once.
- **Text.** The recognizer's text replaces a region at the end of the field; only the part after the longest
  common prefix is rewritten. Draft text (the streaming tail) is drawn at 50% alpha and eases to full over
  300 ms when it becomes final. New characters pop in (320 ms each, 22 ms apart) and new words start in the
  accent colour and ease to the text colour over 750 ms.
- **The user may edit while listening.** Their edit is kept and later words are appended after it.
- **Language button.** A pill above the field shows the language heard, or "Detecting…" until it is known. It
  opens a menu: Auto-Detect, then every language; a language with variants opens a second page. Picking one
  saves it as the setting, starts its model's download and re-hears the capture in it. A gear next to it opens
  the speech settings.
- **After the stop.** The text stays in the field with the normal send button. An **Enhance** pill sends the
  text to `messages.composeMessageWithAI` (tone `voice`, or one of the account's AI tones) and swaps the result
  in; a reset arrow restores the original. This is a network request and is optional; recognition itself never
  leaves the device.
- **Errors are silent.** Nothing recognized returns the field to how it was.

### 8.2 Live text while recording a voice message

The user records a voice message as usual and sees it as text while speaking. They can send the text instead of
the voice.

- **No second microphone.** Tap the voice recorder's own PCM. Android's recorder gives 48 kHz mono, resampled to
  16 kHz by a 63-tap windowed-sinc low-pass (cut-off 7.2 kHz) evaluated on every third sample.
- **Buffer from the start, recognize from the lock.** The tap fills a capture buffer as soon as recording
  starts. The recognizer (the same one as dictation, fed from this buffer instead of a microphone) starts when
  the recording is locked, and catches up from the beginning.
- **Showing it.** A glass field above the recording bar grows with the text, up to 6 lines. The language pill,
  the settings gear and a **Send** pill for the text sit above it.
- **Paused recording.** The field stays next to the voice preview. A send button inside it sends the text; the
  normal send button still sends the voice. Tapping the field edits the text in place. Enhance works as in §8.1.
- **Trimming follows the audio.** Each word has a start and end time from the recognizer (§5). While the user
  drags the trim handles of the paused recording, words whose midpoint falls outside the kept range are marked,
  and removed on release. On resume the kept words' times shift and new words are appended.
- **Sending the text** cancels the voice recording and sends a normal text message.
- **Sending the voice** discards the text. Android does **not** attach it to the voice message as its
  transcription.
- **The setting** "Live text while recording" is on by default. Android has no separate switch for dictation;
  turning this off brings back the slide-to-"A" gesture of §8.1.

### 8.3 Voice message transcription

- **When it is local.** Android transcribes on the device when all of these hold:
  - it is a voice message (round videos and music go to the server or nowhere);
  - the chat is a secret chat, **or** "transcribe voice messages on device" is on;
  - the gate of §2.1 passes;
  - it is shorter than the limit below.
- **Secret chats are always local**, and the server is never asked for them. If local isn't possible there, the
  button is hidden.
- **No Premium, trial or cooldown** applies to the local path.
- **Length limit.** The message is decoded whole into 16 kHz floats and the library copies them. Android refuses
  messages whose samples would take 300 MB or more (`seconds × 16000 × 4`), about 82 minutes.
- **Starting route.** The server's languages for the chat if known, never the keyboard's: it is someone else's
  speech. If the starting model isn't on the device and can't download by itself, open the speech settings
  instead.
- **Download the audio file first** if it isn't there, then decode the `.ogg` to 16 kHz floats (§4).
- **Language.** Language ID always runs here, **whatever languages are picked in the settings**: the message may
  be in someone else's language. Make sure tinylid is downloaded for this even when Auto-Detect is off, waiting
  up to 30 s for it (or for a newer one on its way). Don't restrict it (§6), and don't apply the sibling rule.
  1. Take the first 90 s and cut it down to speech only (§6). tinylid uses the first 30 s of what's left.
  2. Require at least 500 ms of speech.
  3. Pick the route:
     - sure at ≥ 60% → `routeFor(lang)`;
     - top class is `other` at ≥ 60% → an unknown language;
     - otherwise unsure → `routeAmong`;
     - no verdict (no tinylid, too little speech), or `nospeech` → the starting route.
- **An unknown language is not transcribed.** When tinylid says `other`, or names a language no model has, or
  `routeAmong` finds no model, show "No words recognized." Recognizing it in the nearest model's language gives
  nonsense. Don't store this result, so a later model can retry.
- **Download the model** if the route needs one, then transcribe with `tinyasr_file_new` and loop on
  `tinyasr_file_next`. Show the text as each piece arrives, with the loading indicator until the end.
- **A model that can't be had** (not on the device, auto-download off for this network): open the speech
  settings, where the user can download it.
- **Timings.** Keep four numbers per word: character start, character end, start ms, end ms. During playback,
  highlight the last word whose start time has passed, so it stays lit through a pause. Use the player's real
  position in ms, not `progress × duration`, which drifts. While the user scrubs, use the scrub position.
  Build the highlight from the text layout's selection path so it is right in right-to-left text.
- **Persist the result** locally with the message: the text, a "made on this device" flag and the word timings.
  Android keeps them in the message's local custom parameters. Store only the final result.
- **Switching the setting** closes open transcriptions made the other way; opening one again makes it the new
  way. A server transcription is never replaced by itself.
- **Cancel** when the transcription is closed or the chat is left.
- **Settings.** It is off by default for Premium users (who have server transcription) and on for everyone else.
  Keep two stored values, one for each state, so buying or losing Premium switches to the other's.

### 8.4 Live captions in group calls

Get each participant's decoded incoming audio from the call engine as 16 kHz chunks, keyed by the participant's
audio SSRC. Add the user's own microphone under a separate key (Android: SSRC 0), and skip it while they are
muted.

- **The tap (Android).** tgcalls hands each participant's decoded PCM to a callback of the group call instance
  (not for screencasts). It is box-filtered to 16 kHz mono into a per-SSRC buffer that keeps at most the latest
  8 s. The own microphone is taken from the audio recorder, before call processing. A reader drains all buffers
  as `[uint32 ssrc][uint32 samples][int16 × samples]…` every 60 ms. Private calls have no such tap yet, so
  Android captions group calls only.
- **One tinyasr session per speaker.** A session opens when the speaker's chunk RMS reaches about −38 dBFS (400
  in PCM16), and closes after 6 s of silence. At most **4 sessions** run at once, so a call with many quiet
  participants costs nothing.
- **Pre-roll.** Keep the last 0.5 s before speech and push it first, so the first word isn't cut.
- **Sentences:**
  - `eou` with `p > 0.5` ends the sentence. If words are still open, wait until the partial is empty, then start
    a new caption. The committed text starts over.
  - A pause of 1.6 s that the end-of-turn head let through also starts a new caption.
  - A monologue longer than ~180 chars continues in a new caption.
- **Language.** A speaker's session starts in the last language tinylid was sure of for them in this call. For
  the user it is their last dictation language; otherwise it is the call's starting route. A language whose
  model isn't loaded falls back to the call's route.
  - tinylid listens as the speech grows, at 1, 2, 5, 10 and 20 s of speech, with the thresholds from §6,
    re-checking after each extra 0.5 s of audio. It is not restricted here.
  - **A sure language on the same route** confirms it.
  - **A sure language on another route:** open a session on the new route, **replay the current sentence's
    audio** into it, and free the old one. Clear the caption's text if the replay has none yet.
  - **The new route's model isn't loaded yet:** start loading it and switch at the next verdict instead of
    waiting.
  - **Limit:** stop running tinylid on a speech after 60 s of audio without reaching 20 s of speech.
- **Language rating.** Each speaker's language has a rating: the milliseconds of their speech tinylid was sure
  are in it, up to 30 s. Another language takes over only after it was heard for **a quarter as long**, with no
  sure verdict for the current language in between (which resets the rival). The new language then starts with
  the rival's rating. A speaker with 30 s of Russian isn't moved to Ukrainian by one phrase.
- **Threads.** Captions run on one worker thread that polls about every 60 ms. tinylid predictions run on their
  own thread and post results back to the worker.
- **Interface.** A "Live Captions" item in the call's menu toggles it (off by default) and has a gear to the
  speech settings. Captions are bubbles above the call's messages, one per sentence with the speaker's avatar
  and name; at most 3 are shown, and a finished one leaves 5 s after its last update. Captions run only while
  the call screen is open.

### 8.5 Captions for a video (stories, the video editor, the video player)

One engine captions any video file from its own audio track.

- **Audio.** Decode the audio track separately from the player, with the platform's demuxer and decoder, to
  16 kHz mono floats. There is no tap on the playing audio. A streamed video is read through a data source that
  downloads only the byte ranges asked for.
- **Language.** Decode the first 30 s (from the trim start); if no verdict, 90 s. Pick the route by tinylid's
  verdict alone, as in §8.3. No verdict, or a language no model has, means captions are not offered for this
  video. Cache the route per file.
- **Recognize in 30 s chunks**, the one under the playhead first, then forward. A chunk is cut at the quietest
  100 ms within ±2 s of its nominal boundary, and recognized with 1.5 s of overlap on both sides through
  `tinyasr_file_*`; only the words whose midpoint lies inside the cuts are kept, with their times shifted to
  video time. The player recognizes only the current chunk and the next one, and a seek re-prioritizes.
- **The user asked for it**, so a missing model downloads on any network, with a "Downloading … Model" toast
  that has Undo. The player turns captions on by itself for the next video only when the model is already there.
- **Lines.** Build caption segments from the word timings:
  1. split at pauses longer than 700 ms and after sentence-ending punctuation;
  2. merge a phrase of one or two words into a neighbour when it fits and no pause separates them;
  3. split a line that is too wide into the fewest lines of about equal width, preferring cuts after clause
     punctuation and at pauses, and avoiding single-word lines.

  Width is measured with the caption's real font; without one, 36 characters. A segment is shown from its first
  word to 300 ms after its last, never overlapping the next.
- **Show** the segment covering the playback position and highlight the word being spoken, each frame.
- **Stories and the video editor.** Captions are a widget next to stickers and text: one text entity the user
  can move, resize and restyle, and whose lines they can edit. Edited text keeps the old word times when the
  word count matches, else spreads them evenly. On export each segment becomes a timed entity (start, end, word
  times) and is burned into the video, highlight included.
- **The video player.** A "Live Captions" item in the viewer's menu toggles it (off by default, remembered);
  captions are drawn above the controls, up to 3 lines.

---

## 9. Settings worth offering

Android's "Speech to Text" screen is in Chat Settings and is also reached from the gear next to the dictation
language button, from the Live Captions menu items, and when a transcription needs a model that isn't there.

- **Live text while recording** on/off (on by default).
- **Transcribe voice messages on device** on/off, with a "Learn more" sheet that explains it is private:
  recognized on the phone, works offline, nothing is sent, about 30 MB per language.
- **Languages.**
  - **Auto-Detect** (the default).
  - One row per base language, grouped by model, in the app's language. The model's size is shown on its first
    language, with a divider only between models.
  - **Not downloaded:** a Download button, which becomes a spinner with the download's progress. One download
    covers every language of the model, and they all show the progress.
  - **Downloaded, with Auto-Detect on:** tapping a language turns Auto-Detect off and selects that language
    alone.
  - **Downloaded, with Auto-Detect off:** tapping toggles the language. Unticking the last one turns Auto-Detect
    back on; there is never no language at all.
  - **A language with variants** shows the one in use in its name, "Uzbek (Latin)", with a small arrow that
    opens the list of variants (§3.2).
  - **Update:** shown instead of the checkmark when the model has a newer file that the background update
    skipped (§2.3).
- **Live captions** on/off in the call's menu and in the video player's menu, each remembered separately.
- **Delete all models** (the files, plus the remembered `document.id`s) and **delete the transcriptions made on
  this device**. Android offers both in beta builds only. Free loaded handles once nothing uses them.
- **Auto-download.** Missing models follow the user's media auto-download preset for the current network.
  Updates to existing recognizer files download on Wi-Fi only; tinylid updates on any network.
- **Accessibility.** A language row is one node: name, size, state ("Not downloaded", "Downloading 40%", "Update
  available"), a checkbox once downloaded, with actions for Update and for the variants.

**Stored preferences (Android, for reference):**

| Key | Meaning | Default |
|---|---|---|
| `asr_auto` | Auto-Detect | on |
| `asr_langs` | comma-separated enabled languages when Auto-Detect is off | the downloaded ones |
| `asr_variant_<lang>` | the picked variant code of a base language | the model's default |
| `asr_local_premium` / `asr_local_free` | transcribe voice messages on device | off / on |
| `asr_live_text` | live text while recording | on |
| `asr_live_captions` | captions in group calls | off |
| `asr_video_captions` | captions in the video player | off |
| `tinylid_lang` | the last language tinylid was sure of in the user's own speech | none |
| `speech_models`, `speech_models_checked`, `speech_models_build` | the cached list, when it was fetched, and the app build and `tinyasr_version()` it was fetched for | |
| `speech_doc_<file>` | the `document.id` a downloaded file came from | |
| `tinyasr_checked_<model>`, `tinylid_checked` | the last update check | |

---

## 10. Checklist for a new client

1. Build and link both libraries (§1); send `tinyasr_version()` in `messages.getTranscriptionModels` (§2.2).
2. Honour `speech_to_text` and an empty list: no speech UI at all (§2.1).
3. Download, unzip, remember `document.id`; reference-count handles; update per §2.3.
4. Read each model's codes with `tinyasr_lang`; work in base languages; turn them into codes at the last moment
   (§3).
5. Drop superseded models (§3.3).
6. Implement `route`, `routeFor`, `routeAmong` and the sibling rule (§7).
7. Speech-only cut and the verdict table for tinylid; `tinylid_restrict` for the user's own speech (§6, §7.2).
8. Features, each on its own thread, pinned to the fast cores, with the beam by device class (§4, §5, §8).
9. Settings (§9).

---

## 11. Android reference sources

The folder `android/` next to this file holds the Telegram Android sources for everything above, copied as they
are. They depend on the rest of the app and don't build alone; read them as a worked example. `README.md` in that
folder lists every file. The main ones:

| File | What to read it for |
|---|---|
| `native/tinyasr.h`, `native/tinylid.h` | the C APIs, with the threading notes |
| `native/tinyasr_jni.c` | loading, pinning to fast cores, thread count, sessions, files, Opus → 16 kHz decoding |
| `native/tinylid_jni.c` | predict and restrict |
| `native/build_tinyasr.sh`, `native/build_tinylid.sh` | cross-compiling and pre-linking the archives |
| `engine/DictationModels.java` | §2: the list, caching, refresh periods, download, unzip, updates |
| `engine/DictationAsr.java` | §3 and §7: models, variants, routes; sessions, streams, file transcription; settings |
| `engine/DictationLid.java` | §6: speech-only cut, verdicts, thresholds, tinylid's own update |
| `engine/DictationLanguages.java` | §7.1: candidates |
| `engine/DictationRecognizer.java`, `engine/DictationAudio.java` | §8.1: the dictation engine and its capture buffer |
| `engine/LiveCaptions.java` | §8.4: speakers, sentences, language rating |
| `dictation-ui/` | §8.1: controller, controls, overlay with the language button, text animation, Enhance |
| `voice-live/` | §8.2: the recorder tap, resampler, the field, trimming by words |
| `transcription/` | §8.3: local or server, persistence, the spoken-word highlight |
| `call-captions/` | §8.4: the caption bubbles and the native audio tap |
| `video-captions/` | §8.5: chunked recognition, line building, the editor entity, the player overlay |
| `settings/` | §9: the settings screen with variants, and the privacy sheet |
| `excerpts/` | the relevant parts of very large files (input bar, message cell, call screen, media viewer) |
