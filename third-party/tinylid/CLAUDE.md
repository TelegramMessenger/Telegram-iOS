# tinylid

Our spoken language identification (Rust, a 4-bit Whisper-tiny encoder; `https://github.com/dkaraush/tinylid`,
in-house), vendored as the submodule `tinylid/` and built from source by `BUILD` (no cargo). The composer's dictation
and on-device message transcription use it to pick the language, and to correct the pick, for every language:
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine` (`TinyLIDModel.swift` is the Swift side of
`tinylid/include/tinylid.h`).

- **Pinned:** `dc720ee` (2026-11-23, the guide of 2026-11-24): **59 languages and `other`** (60 classes; the guide
  says 58), and **`tinylid_restrict`** (`TinyLIDModel.restricted(_:to:)`: a language outside the list given gives
  its probability to its closest listed one, Ukrainian with only `ru` counting as Russian, else to `other`; for the
  user's own speech only; `TinyLibrariesTests.testRestrictingFoldsUkrainianOntoRussian`). The model ships gzipped
  (`tinylid/tinylid.bin.gz`, 3.87 MB; the tests unzip it, `TestResources.tinylidModelURL`). The classes now include
  Polish and Arabic, which v12 heard as `other` (tests that assumed so were updated). Before: `68b7c9d` (2026-11-12),
  v12, 15 languages and `other`; the history below is v12's.
- **Build flags:** as `third-party/tinyasr` (its `CLAUDE.md` and `BUILD` explain them); features `std` + `c-api`.
- **Model (v12, until 2026-11-24):** `tinylid/tinylid.bin` (4.43 MB; now `tinylid.bin.gz`, exposed as `:model` for
  the engine's host tests; no build embeds it, the app downloads the server's copy). v12 has **15 languages and `other`**: de, en, es, fa, fr, it, ja, km, ko, pt, ru,
  uk, uz, yue, zh. v7 (the pin before) had 125 and `nospeech`.
  - **`other`** is any language outside the 15. The dictation counts it as the first candidate tinylid has no class
    for (Arabic for en/ru/ar, `DictationLanguageChoice.effectiveScores`), and message transcription sends it to the
    server.
  - **No silence class:** 3 s of silence came out `uz` 0.53. Only Silero VAD decides what is speech; tinylid hears
    only what it passes.
  - **Neighbours it can't tell apart** (Tajik from Persian, Kazakh or Kyrgyz from Uzbek) come out as the pack
    language; accepted for now (spec 2026-11-16, decision 12).
- It reads only the first 30 s of the audio it is given. `exact = 1` pads to 30 s as in training, which is a fixed
  cost; the dictation uses `exact = 0`.

## Timings (host, Apple M5 Max, single thread, `TinyLibrariesTests.testTimings`)

| audio | `exact = 0` | `exact = 1` |
|---|---|---|
| 2 s | 19 ms | 372 ms |
| 10 s | 123 ms | 468 ms |
| 30 s | 456 ms | 468 ms |

A check costs about 15 ms per second of audio on the host. The dictation re-checks a growing window for its first 30 s,
which is why overdue checks collapse into one (the engine's `CLAUDE.md`).

## Bumping the submodule

Re-run the engine's host tests (see `third-party/tinyasr/CLAUDE.md`) and the candidate measurement in the engine's
`CLAUDE.md`, and update the commit above.
