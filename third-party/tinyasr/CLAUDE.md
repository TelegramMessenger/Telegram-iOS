# tinyasr

Our on-device speech recognizer (Rust, Zipformer2, and Zapformer since version 9; `https://github.com/dkaraush/tinyasr`,
in-house), vendored as the
submodule `tinyasr/` and built from source by `BUILD` (no cargo). The composer's dictation and on-device message
transcription use it, instead of Apple's recognizers, for every language a server pack lists:
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine` (`TinyASR.swift` is the Swift side of
`tinyasr/include/tinyasr.h`).

- **Pinned:** `529f4b1` (2026-12-09), **version 9** (below). Before: `58acbfd` (2026-11-24, version 6), `5a2c076`
  (2026-11-21, version 3). **Built with our patches** (`patches/`, "The archive" below; rebased onto `529f4b1` on
  2026-12-09), until they are upstream:
  - `0001-host-encoder`: a host encoder per file (`tinyasr_file_set_encoder`, `src/host.rs`): a file's full-context
    passes ask it first, on whichever of the file's threads they run (0: tinyasr encodes); `tinyasr_encode_own`
    (tinyasr's own encoder, for tests). A live session never has one. The app's is the GPU encoder
    (`ChatInputDictationGPU`; the engine guide's "The GPU encoder"). **A Zapformer model (version 9's `arch` 1) never
    asks it**: the host's encoder is a Zipformer2's, so `encode_full` goes to tinyasr's own for it.
  - `0002-file-speed`: faster whole-file passes, the same words to the byte: a sentence-ended piece decoded on a
    second thread (user-initiated QoS; alone, off the models' threads, so a file keeps the app's cap on tasks at
    once) while the next is scanned, the last piece and its closing check beside the
    rest (one language; std off wasm), the VAD in one batch (bit-identical), the TDT beam search sharing decoder
    states (the same decisions, live sessions too). `TINYASR_FILE_SERIAL=1`: one piece at a time (tests).
  - `0003-file-output`: what a whole file writes changes: pieces up to 25 s (live: 20), 6 s of overlap after a cut at
    the cap with a seam (`seam`: the earlier piece's last sentence end in [b - 5 s, b - 1 s], else its largest pause
    in [b - 2 s, b - 1 s], else b - 1 s), the TDT search's bonus 0.2 per written token (a parameter; live: 0).
    `TINYASR_FILE_LEGACY=1` restores 20 s, no overlap, no bonus (tests).
  - `0004-profile` (temporary, for measuring on a phone where a whole-file pass's time goes; `src/prof.rs`): stage
    timers, **off unless the process environment has `TINYASR_PROFILE`** (any value), read once at tinyasr's first
    use (a `setenv` after that changes nothing; off, a hook is one relaxed atomic load: no clock, lock or allocation).
    `tinyasr_prof_reset()` zeroes them, `tinyasr_prof_report(buf, len)` writes each stage's total ms, calls and an extra
    count (`TinyASRProfile.reset()` / `.report()` in Swift): a file's VAD, `next()` total, scan, end-of-turn checks
    (on a shared encode, on a fresh one), final search on the shared encode, `full()`, closing check, the waits for
    the decode thread and the closing check's (0002), finish (the seam), cuts at the cap with the overlap decoded
    again (0003), words out; fbank, the host encoder (answered, declined), the conv front end, the encoder stacks,
    the search, `head_on`; the TDT search's encoder projection, decoder advance, joint, output and duration rows,
    softmax and choice, forced advances. They nest, add up over threads and are process-wide (a live session's
    passes count too). `TINYASR_TIMELINE` as well: a timeline (ms, thread) of the VAD, each scan and end-of-turn
    check, each decode and its thread, the closing check, cuts and words out. The words are the same either way
    (the goldens and `TinyLibrariesTests` pass with both set). `TinyLibrariesTests.testTheProfileReportsStagesWhenAsked`
    runs only with `--test_env=TINYASR_PROFILE=1` (`TINYASR_TIMELINE=1`, `--test_output=all` prints the report on
    `ru-talk.wav`).
  - `0005-speech-ahead`: a recording's speech (the VAD's probabilities) before its pack and language are known:
    `SpeechVad` (silero_vad.onnx alone, its own parallel-for), `Speech`, `Transcription::with_speech`, which makes the
    speech flags with its pack's thresholds (TZF7's `vad_on` / `vad_off`, below; the crate's
    `speech_flags_follow_the_packs_thresholds`); C: `tinyasr_speech_new`, `tinyasr_speech_free`,
    `tinyasr_file_new_speech`. Until version 9 it kept the flags, which the thresholds made pack-dependent. Swift: `TinyASRSpeech`,
    `TinyASRFile(models:speech:…)`. A voice message's VAD runs beside tinylid (`MessageTranscriber.Configuration
    .speechAhead`), not at the pass's start: 37–46 ms off a 90 s message's first and whole text on the MacBook Neo
    (2026-12-04). The same flags and words as a file's own VAD, on any threads (the crate's
    `speech_from_the_vad_alone_is_the_packs`, `TinyLibrariesTests.testAFileFromItsSpeechWritesAsOneFromTheSamples`).
  - `0006-head-state`: the end-of-turn head (`head_on`) reads the LSTM state its greedy search left when the search
    wrote no `<eou>` (id 12): `Decoding::new` stepped it on blank and `advance` on each token, the same steps the head
    ran over the text again. The same tokens and P to the bit (the crate's
    `head_reuses_the_greedy_searchs_state_to_the_bit`, which fails when the state read is the cell's). A 90 s
    message's checks 116 → 101 ms on the MacBook Neo (2026-12-04); dictation's checks too.
  - `0007-capped-search-beside`: a piece cut at the 25 s cap is encoded on the scan thread (the GPU's calls stay in
    order) and searched on the decode thread beside the scan after it, as a sentence-ended piece (with 0003's overlap
    the piece after it starts 6 s before its end, whatever its words); it was searched on the scan thread, before that
    scan and before the words before it went out (the iPhone Duo's profile of a 95 s message with three capped pieces,
    2026-12-04). With one language a decode is `full`'s encode and search, so the same words
    (`TinyLibrariesTests.testAPipelinedFileWritesAsASerialOne`: two talks with capped pieces, pipelined against serial;
    the goldens). The MacBook Neo: `ru-talk` 560 → 457 ms, `en-talk` 501 → 411; notes without capped pieces as before.
    (Its whole decode on the decode thread was 17–19 ms slower there: the encode then waited on the scan's GPU calls.)
- **`529f4b1` (version 9, the 2026-12-09 bump; its header's comment still says 8):**
  - **Eleven new packs, none with English** (`TinyLibrariesTests.testEveryPackNamesItsLanguages` has their codes):
    Zipformer as before, `hi-mr-ur`, `pl-cs-sk`, `tr-az`, `zh` (`zh-Hans`, `zh-Hant`); and **Zapformer** (`arch` 1,
    `src/zapformer.rs`, another encoder, with a `dec_conv2_k` decoder), `bg-sr-hr-bs-sl-mk` (`sr_latn` is Serbian in
    Latin), `he`, `ja` (`ja`, `ja-Hira`, `ja-Kana`), `kk-ky`, `ko`, `nl-sv-no-da-is-af` (Norwegian as `no-Bokmål` and
    `no-Nynorsk`, whose label is "no", as tinylid's), `vi`. **The GPU's encoder is a Zipformer2's**: a Zapformer pack
    is always encoded on tinyasr's CPU path (0001 above; `ChatInputDictationGPU` refuses to build for one,
    `TZFTensors.isZapformer`, `TinyASRGPUEncoderTests.testAZapformerPackIsEncodedByTinyASR`).
  - **TZF7: a pack's own VAD thresholds** (`vad_on` / `vad_off` text settings; 0.5 / 0.35 without; Arabic's 0.10 /
    0.06), and **Silero VAD v6** (`models/silero_vad.onnx`; v5 still loads). TZF1–6 still load. **A phone's files
    from before serve on it** (checked 2026-12-10 with unpatched `529f4b1`, whose loading our patches don't touch): of
    `58acbfd`'s files only `ar` and the VAD changed, and the old and new `ar` with VAD v5 or v6, en-ru-uk and
    en-es-it-pt with VAD v5, load and write the same words (file passes and streams), times within 0.08 s. So the
    server's version-9 list adds packs; nothing waits for it.
  - **`tinyasr_session_new` takes `low_cpu`**: a live session's mid-sentence re-decodes greedy (beam 1), fewer
    end-of-turn checks, re-decodes every 0.64 s. Android sets it below its high-performance class, where its beam is 2.
    **The app passes 0** (`TinyASR.swift`): every phone tinyasr runs on here has the beam of 4
    (`DictationDeviceCapability.beamWidth`), Android's high-performance class.
  - **A live session drops its streaming pass when it falls behind** (`skip_stream`, `session.rs`): a re-decode over
    0.45 of real time, or the streaming pass over 0.55, by the session's clock; from then on its partials are the
    full-context re-decodes' only. On the frozen clock (`TinyASRStream`'s `.frozen`) nothing is dropped; a
    wall-clock replay on a loaded Mac may write other partials than before.
  - **tinypar** (`tinyasr_set_para`, `models/tinypar.tpar.gz`, 700 KB): a text over 300 characters cut into
    paragraphs, sent as a `replace` event. **Not used here** (the bump's call): Android cuts voice messages' and
    dictation's text with it (Settings: "Divide into paragraphs", on by default), on a second copy of the model, not
    captions'. `TinyASREvents` ignores `replace`, which never comes without it. A follow-up.
  - Upstream fixes: words of the stream hanging after the second pass (`5144cc9`), frozen words not repeated by a
    late stream tail (`last_frozen`), arm32 kernels.
  - **Korean and Chinese are timed per character** (their packs' `lang.K.units` = `char`, `4171b3a` for Korean;
    Japanese's sets none), each a `join` unit, which `TinyASRWord.append` joins into the previous word's segment: a
    run of characters is one word for the voice message's highlight, the trim and story captions. A follow-up
    (per-unit segments with no space between them).
- **`58acbfd` (version 6, the 2026-11-24 bump, the guide of 2026-11-24):**
  - TZF4–6 files: a per-language decoder vector (a dialect or script code shapes the output), models without English
    (`fr-de`), each language's writing rules (Chinese timed per character, its own sentence ends `。？！`). TZF1–3 still
    load. New packs: `ar` (`ar` and eleven dialects: `ar-EG`, `ar-Levantine`, `ar-Gulf`, `ar-IQ`, `ar-MA`, `ar-DZ`,
    `ar-TN`, `ar-LY`, `ar-SD`, `ar-YE`, `ar-MR`), `id-ms` (`id`, `ms`), `fr-de` (`fr`, `de`); `TinyLibrariesTests
    .testEveryPackNamesItsLanguages`. Full-context passes 1.5–2x faster; a new `src/pool.rs` (the glob takes it).
  - **No fixed list of languages any more** (`TinyASRLibrary.languages` is gone): the server lists only files this
    version reads, and a pack names its languages, so `SpeechModelCatalog` offers a pack in any language.
  - **A two-language stream can lose one language's text** (seen on the bump, 2026-11-24; **in version 3 as well**):
    English then Russian in one `en,ru` session on the wall clock came back without the Russian half (72 of 217
    characters) or without an English sentence (176), about 1 run in 5 at load, never on the frozen clock. The engine's
    `DictationReplayTests.testAFallbackChangesNothingForEnglishThenRussian` catches it under load (it compares two
    dictations); the target is `exclusive` for that reason. Not fixed in tinyasr (report upstream); the app no longer
    runs a session in several languages (the user: "It is important that we pass only one language to tinyasr").
  - A joined unit extends the previous word's segment (`TinyASRWord.append`): right for Khmer syllables, but a Chinese
    sentence (every unit joined) would be one word for the highlight and the trim. Version 9 lists one (above).
- **`5807974` and `5a2c076` (version 3, 2026-11-21 bump):**
  - **A pack names its languages** (TZF3 files; the library knows none of its own): `tinyasr_lang_count` /
    `tinyasr_lang`, `TinyASRModels.languages`. en-ru-uk is `en, ru, uk`, en-es-it-pt `en, es, it, pt`, en-fa `en, fa`,
    en-km `en, km`; **the Uzbek pack `uz` (replacing `en-ru-uz`, no Russian) is `en, uz-Latn, uz-Latin-Russian,
    uz-Cyrl`**: Latin, its "Mixed" (Latin with Russian words), Cyrillic. There is no plain `uz`, and tinyasr ignores
    codes a pack lacks (falling back to all of its own), so tinylid's "uz" must become one of them:
    `TinyASRLanguageCodes` maps a label to the pack's code (the label itself where the pack has it; else the person's
    preference; else the Latin one) and a code back to its label ("uz-Cyrl" → "uz": language events, the current
    language). Since 2026-11-24 the picked variant, else the model's default (Latin for Uzbek; the engine guide's
    "Labels and a pack's codes"); until then Uzbek by keyboard, else Latin. A server record
    listing the scripts reads as "uz" (`SpeechModelRecord.labels`). Tests: `TinyLibrariesTests
    .testEveryPackNamesItsLanguages`, `testUzbekRunsInTheScriptAsked`, `EngineValuesTests.testALabelIsThePacksCode`.
  - **A last word cut off mid-thought ends "..."**: in a pause where the end-of-turn head says the speaker goes on
    (partials), and at the end of a recording whose last sentence it takes as unfinished (a stream's finish, a file),
    which a recording stopped right after the last word often is: the English test clip, one whole sentence, now ends
    "…read a book...". Kept as tinyasr writes it, in dictation and messages (the user, 2026-11-21: "Keep tinyasr's
    '...'").
  - The version-2 files (TZF1, TZF2) still load. The app now asks the server for the version-3 list (`registerClient`
    sends `tinyasr_version()`); a server without a version-3 line serves version 2's, which this library reads.
  - Two C functions more (18, from `5807974`). The threads' spin between steps changed, and live sessions run their
    re-decodes' beam search on the calling thread.
  - **A live stream works harder for its lower latency** (`5a2c076`, `session.rs`; the review of the update, I2): the
    open sentence is re-decoded every 0.32 s of new speech (was 2.5 s), capped by the gap rule at about a third of the
    audio's time, and a sentence's words are final only after 1.5 s more audio and two re-decodes that agree (so they
    stay dimmed longer); a stream's finish and a file's end run one more end-of-turn pass. More CPU and heat while
    dictating, and a switch's replay or a stand-in's catch-up of a long capture takes longer. The host's and the Duo's
    numbers in these guides were measured on `054bd19`; the benchmark (`-tinyasr-benchmark`) measures the new cost.
  - A record's line is its labels' (`SpeechModelRecord.line`), so a version-3 record listing the Uzbek scripts is the
    line of version 2's en-ru-uz: a downloaded en-ru-uz serves until the new file is in, as any update of a line does.
- **`054bd19` (2026-11-19):** multi-threading, below; `c46d0d5` "1.5x faster, 40% less ram usage".
- **`c46d0d5`:** the integer kernel is picked at runtime, `i8mm` (`smmla`), else `dotprod`, else plain NEON (before:
  `dotprod`, else floats); int4 weights stay int4 in memory (~46 MB loaded for a 38 MB model). Nothing to call.
- **`054bd19`, threads (opt-in):** `tinyasr_set_threads(m, n)` (the library's own n - 1 extra threads) or
  `tinyasr_set_parallel_for(m, f, user, n)` (the host's pool), set on the models while nothing runs on them (right
  after `tinyasr_load`); a file's results are the same to the bit for any n. Without either, every call runs on the
  caller's thread. n sets how finely tinyasr splits a step (about four tasks a thread, `par.rs`'s `block_rows`), **not
  how many run at once**: that is the parallel-for's. **The app uses `tinyasr_set_parallel_for` on GCD**
  (`TinyASRModels(threads:)`), with n = the performance cores (`DictationDeviceCapability.tinyASRThreads`,
  `hw.perflevel0.physicalcpu`: 2 on an iPhone, 6 on the M5 Max), set in the models' init, as the header advises for
  Apple, and **runs at most n of a step's tasks at once** (per step: two sessions stepping at once each run theirs;
  `TinyASRParallelism.capped`: `concurrentPerform` over n workers, the
  caller among them, each taking the step's tasks one at a time; the review of the threads change, I1). The header's
  own GCD sample (`dispatch_apply_f` over all the tasks) ran up to 11 at once at n = 2 on the host, on any free core,
  which on a phone means efficiency cores too (`testAtMostThreadsTasksRunAtOnce`). GCD still picks the cores. Why not
  the library's own threads:
  - **QoS:** a pthread doesn't inherit its creator's QoS on Darwin: created from a user-initiated queue it runs at
    `default` (probe, 2026-11-19), and a step waits for its slowest part. `dispatch_apply`'s workers run at the caller's
    QoS (user-initiated → user-initiated, utility → utility). Every caller of tinyasr is user-initiated.
  - **Speed:** the same on the host, uncapped. Alternating in one process, best of 3, at load average 50–64: file mode
    1.8–2.3x with either; streaming 1.0–1.5x with either (its steps are small). Capped at 6: file about 1.45–1.5x,
    streaming about 1.2x. On the iPhone Duo at n = 2 (the engine guide's benchmark): a 30 s file 0.54 s on one
    thread, 0.34 s capped at the same CPU, 0.31 s uncapped at 60% more CPU, which also once held a live push for
    978 ms.
  - A dictation cancels a message transcription when it starts (`LocalMessageTranscription`), so the two rarely run
    together; GCD would let each split its steps, where the library's own threads run one parallel step at a time.
- **A stream's partials depend on the wall clock:** a session re-decodes the open sentence again after twice the audio
  its last re-decode took (`session.rs`), timed by the clock `tinyasr_session_new` is given (NULL: `Instant`). So how
  fast the device is, threads or not, changes the partials a stream writes, though not a file. `TinyASRStream`'s
  `clock: .frozen` (a clock that returns 0) paces re-decodes by the audio alone, for tests that compare streams.
- **Version 9** (`tinyasr_version()`, `TinyASRLibrary.version`, what the app sends for the model list, so the app
  asks for the version-9 list by itself; `TinyLibrariesTests.testVersionIsNine`; 6 from `58acbfd`, 3 from `5807974`,
  2 from `1e71924` to `054bd19`). Model files are checked when loaded:
  a corrupt one, or one made for another version, makes `tinyasr_load` return NULL with the reason (the library's
  `fileDidNotLoad` then removes it and downloads it again, `maxBadCopies`). Every function accepts NULL and does
  nothing. The API is otherwise unchanged.
- **License:** from `1e71924` the crate and its model files carry GPL-3.0-or-later (`tinyasr/LICENSE`; before, no
  license). It is our own code, so the GPL does not bind the app (the user, 2026-11-21: "It's our own code. GPL does
  not apply."); nothing to settle.
- **`d5765bd` (the previous pin) added three things:**
  - `tinyasr_version()` (then 1);
  - a `beam` for the full-context passes: 4 by default, 1 greedy. The app passes `DictationDeviceCapability.beamWidth`:
    4 with `dotprod`, else 2;
  - an en-ru-uk retrained as TDT with an LSTM decoder (33.4 MB gzipped), which the earlier pin likely can't read.
- **The app passes one language per session or file** (the user, 2026-11-24/25; the engine guide's "Routes"). The
  library takes several (`"ru,en"`): every full-context pass decodes in each and keeps the surest,
  that many times the cost.
- **A pack's languages** are read from the file: TZF3's named codes (version 3, above); before, `lang.K` codes (from
  `en-ru-uz` on), and older files by their count (`d9acbd3` knew only the count, so it would load `en-ru-uz` as
  en-ru-uk).
- **A session in languages its pack lacks** silently runs in the pack's own languages (codes it lacks are ignored):
  `TinyASRStream` and `TinyASRFile` map the labels to the pack's codes first (none: refused) and check
  `tinyasr_session_lang` / `tinyasr_file_lang` against those codes.
- **Words may carry `"join": true`:** written without a space before them (Khmer syllables, each with its own times;
  `TinyASRWord.joinsPrevious`).
- **Build flags** (`BUILD` explains each): `-Copt-level=3 -Ccodegen-units=1 -Cpanic=abort`, no LTO, features
  `std` + `c-api`, edition 2024. `std` is required: without it the crate brings its own allocator and panic runtime,
  which collide with tinylid's. With `std`, `i8mm` and `dotprod` are detected at runtime
  (`is_aarch64_feature_detected!`); `TINYASR_KERNEL=f32|scalar|neon|dot|i8mm` forces a kernel (one the CPU lacks is
  ignored), and `INT8_DOT=0` now means `f32`, not the path of a phone without `dotprod` (that is `neon`).
- **A panic aborts the app.** Model files that aren't valid are rejected with an error (`tinyasr_load` returns NULL;
  `TinyLibrariesTests.testTruncatedModelIsRejectedNotFatal`), but a bug inside the library is a crash.
- **Models** (`tinyasr/models/`, exposed as `:models`, gzipped, listed by name in `BUILD`): `en-ru-uk`,
  `en-es-it-pt`, `uz` (since `5807974`; `en-ru-uz` before), `en-fa`, `en-km`, `ar`, `id-ms`, `fr-de` (version 6),
  `hi-mr-ur`, `pl-cs-sk`, `tr-az`, `zh`, `bg-sr-hr-bs-sl-mk`, `he`, `ja`, `kk-ky`, `ko`, `nl-sv-no-da-is-af`, `vi`
  (version 9) (`.tzf.gz`, 30–39 MB each), `silero_vad.onnx.gz` (every pack needs it; v6 since version 9) and
  `tinylid.bin.gz`; `tinypar.tpar.gz` (unused, not listed). They are the same files the server lists (`messages.getTranscriptionModels`,
  `docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`). **No build embeds them**: the app downloads
  them, and only the engine's host tests read them here (unzipped with the engine's `Gunzip`).

## The archive

- **One archive:** `:tinyasr_archive` is tinyasr itself as a `rust_static_library` (`libtinyasr.a`), with the C API
  (`tinyasr/include/tinyasr.h`) exposed as the `TinyASR` module.
- **Built from a patched copy** (since 2026-12-02): `:tinyasr_patched` copies the submodule's `src/` and `include/`
  under `patched/` and applies `patches/` in order (`_PATCHES`, `patch -p1 -F0`; files a patch adds go into
  `_PATCH_NEW_FILES`); the archive, `TinyASR` and `:tinyasr_unit_tests` (the crate's own `#[cfg(test)]` tests, on the
  host, with the VAD and en-ru-uk unzipped as `TINYASR_TEST_VAD` / `TINYASR_TEST_ASR`, and the dictation engine's
  `en-talk.wav` as `TINYASR_TEST_SPEECH`: Silero hears no speech in synthetic audio) build from it. The submodule
  stays at its pin; the patches go upstream once stable (the user, 2026-12-02). How to change a patch:
  `patches/README.md`, `patches/patched-copy.sh`.
- **No Silero shim any more** (2026-11-17). The dictation finds speech by energy (`SpeechTrim`, the integration guide's
  §5), so our `vad/` crate (`tgvad_*`) is gone. `silero_vad.onnx` is still downloaded: tinyasr runs it inside its own
  sessions.
- **Check after any BUILD change:** `./build-input/bazel-9.2.0-darwin-arm64 build //third-party/tinyasr:tinyasr_archive`,
  then `nm --no-llvm-bc -gU bazel-bin/third-party/tinyasr/libtinyasr.a | grep ' T _tinyasr_' | sort -u | wc -l`.
  Expect all 26 functions of `tinyasr.h` (25 before version 9's `tinyasr_set_para`; 22 before our patch
  `0005-speech-ahead` added `tinyasr_speech_new`,
  `tinyasr_speech_free` and `tinyasr_file_new_speech`; 20 before `0004-profile` added `tinyasr_prof_reset` and
  `tinyasr_prof_report`, 18 before `0001-host-encoder` added `tinyasr_file_set_encoder` and
  `tinyasr_encode_own`, 16 before `5807974`'s `tinyasr_lang_count` / `tinyasr_lang`, 14 before `054bd19`'s thread
  setters). Apple's `nm` needs `--no-llvm-bc`
  for Rust 1.98's objects.

## Timings (host, Apple M5 Max, `TinyLibrariesTests.testTimings`, single thread)

An earlier pin, on a quiet Mac:

| | real-time factor | load |
|---|---|---|
| `ru.wav` (5.15 s), `dotprod` path | 0.066 | en-ru-uk 27 ms |
| same, `INT8_DOT=0` (then the path of a device without `dotprod`) | 0.163 | |

The `054bd19` bump (2026-11-19), old and new pins side by side, `testTimings` alone, 3 runs each one at a time, but on a
Mac at load average 50–70 (runs of one setting spread up to 4x, so only the order holds; re-measure on a quiet one),
best of 3: `054bd19` i8mm (the M5's pick) 0.068, `dotprod` 0.095, plain NEON 0.133; `1e71924` `dotprod` 0.089, floats
0.257.

Run it alone with `--test_filter=TinyLibrariesTests/testTimings --test_output=all --nocache_test_results`, and with
`--runs_per_test=N` add `--local_test_jobs=1`: bazel otherwise runs the N at once and they share the cores.

## Bumping the submodule

Re-run `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`
(it loads the real models and transcribes the clips), and update the commit above. Its real-time replays are
sensitive to load: on a busy Mac add `--test_timeout=1500`, and rerun a failing replay alone
(`--test_filter=DictationReplayTests/<name> --runs_per_test=6 --local_test_jobs=1`) before calling it the bump's.
A new model file goes into `BUILD`'s `:models` list by name. The version the app sends is
tinyasr's own (`tinyasr_version()` → `ChatInputDictationModels.registerClient` → TelegramCore's
`setTranscriptionModelsClient`): a bump whose library reads newer model files raises it by itself, and the server
serves a line only to clients at or above the version it started at, so released apps keep getting files they can read.
