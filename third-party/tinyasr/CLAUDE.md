# tinyasr

Our on-device speech recognizer (Rust, Zipformer2; `https://github.com/dkaraush/tinyasr`, in-house), vendored as the
submodule `tinyasr/` and built from source by `BUILD` (no cargo). The composer's dictation and on-device message
transcription use it, instead of Apple's recognizers, for every language a server pack lists:
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine` (`TinyASR.swift` is the Swift side of
`tinyasr/include/tinyasr.h`).

- **Pinned:** `054bd19` (2026-11-19, "multi-threading: 1.5-2x faster", after `c46d0d5` "1.5x faster, 40% less ram
  usage"). Its languages: en, ru, uk, es, it, pt, uz, fa, km (`TinyASRLibrary.languages` mirrors them; a server pack in
  any other language is ignored). Still version 2, same model files: the server's list and downloaded packs are as
  they were.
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
- **Version 2** (`tinyasr_version()`, `TinyASRLibrary.version`, what the app sends for the model list, so the app
  asks for the version-2 list by itself; `TinyLibrariesTests.testVersionIsTwo`). Model files are checked when loaded:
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
- **Several languages per session or file** (`"ru,en"`): every full-context pass decodes in each and keeps the surest,
  that many times the cost.
- **A pack's languages** are read from the file (`lang.K` codes, from `en-ru-uz` on); older files by their count. The
  version before this one (`d9acbd3`) knew only the count, so it would load `en-ru-uz` as en-ru-uk.
- **A session in languages its pack lacks** silently runs in the pack's own languages: `TinyASRStream` and
  `TinyASRFile` check `tinyasr_session_lang` / `tinyasr_file_lang` and refuse it.
- **Words may carry `"join": true`:** written without a space before them (Khmer syllables, each with its own times;
  `TinyASRWord.joinsPrevious`).
- **Build flags** (`BUILD` explains each): `-Copt-level=3 -Ccodegen-units=1 -Cpanic=abort`, no LTO, features
  `std` + `c-api`, edition 2024. `std` is required: without it the crate brings its own allocator and panic runtime,
  which collide with tinylid's. With `std`, `i8mm` and `dotprod` are detected at runtime
  (`is_aarch64_feature_detected!`); `TINYASR_KERNEL=f32|scalar|neon|dot|i8mm` forces a kernel (one the CPU lacks is
  ignored), and `INT8_DOT=0` now means `f32`, not the path of a phone without `dotprod` (that is `neon`).
- **A panic aborts the app.** Model files that aren't valid are rejected with an error (`tinyasr_load` returns NULL;
  `TinyLibrariesTests.testTruncatedModelIsRejectedNotFatal`), but a bug inside the library is a crash.
- **Models** (`tinyasr/models/`, exposed as `:models`, gzipped): `en-ru-uk`, `en-es-it-pt`, `en-ru-uz`, `en-fa`,
  `en-km` (`.tzf.gz`, 30–33 MB each, 35–39 MB unzipped), `silero_vad.onnx.gz` (every pack needs it) and
  `tinylid.bin.gz`. They are the same files the server lists (`messages.getTranscriptionModels`,
  `docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`). **No build embeds them**: the app downloads
  them, and only the engine's host tests read them here (unzipped with the engine's `Gunzip`).

## The archive

- **One archive:** `:tinyasr_archive` is tinyasr itself as a `rust_static_library` (`libtinyasr.a`), with the C API
  (`tinyasr/include/tinyasr.h`) exposed as the `TinyASR` module.
- **No Silero shim any more** (2026-11-17). The dictation finds speech by energy (`SpeechTrim`, the integration guide's
  §5), so our `vad/` crate (`tgvad_*`) is gone. `silero_vad.onnx` is still downloaded: tinyasr runs it inside its own
  sessions.
- **Check after any BUILD change:** `./build-input/bazel-9.2.0-darwin-arm64 build //third-party/tinyasr:tinyasr_archive`,
  then `nm --no-llvm-bc -gU bazel-bin/third-party/tinyasr/libtinyasr.a | grep ' T _tinyasr_' | sort -u | wc -l`.
  Expect all 16 functions of `tinyasr.h` (14 before `054bd19`'s two thread setters). Apple's `nm` needs `--no-llvm-bc`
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
(it loads the real models and transcribes the clips), and update the commit above. The version the app sends is
tinyasr's own (`tinyasr_version()` → `ChatInputDictationModels.registerClient` → TelegramCore's
`setTranscriptionModelsClient`): a bump whose library reads newer model files raises it by itself, and the server
serves a line only to clients at or above the version it started at, so released apps keep getting files they can read.
