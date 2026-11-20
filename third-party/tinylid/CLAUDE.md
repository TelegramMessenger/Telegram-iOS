# tinylid

Our spoken language identification (Rust, a 4-bit Whisper-tiny encoder; `https://github.com/dkaraush/tinylid`,
in-house), vendored as the submodule `tinylid/` and built from source by `BUILD` (no cargo). The composer's dictation
and on-device message transcription use it to pick the language, and to correct the pick, for every language:
`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine` (`TinyLIDModel.swift` is the Swift side of
`tinylid/include/tinylid.h`).

- **Pinned:** `68b7c9df54c457ace0e001d5edc4e6729984affa` (2026-11-12): the **v12** model, byte for byte the
  `tinylid.bin.gz` the server lists (`messages.getTranscriptionModels`). The library code didn't change from v7.
- **Build flags:** as `third-party/tinyasr` (its `CLAUDE.md` and `BUILD` explain them); features `std` + `c-api`.
- **Model:** `tinylid/tinylid.bin` (4.43 MB, exposed as `:model` for the engine's host tests; no build embeds it, the
  app downloads the server's copy). v12 has **15 languages and `other`**: de, en, es, fa, fr, it, ja, km, ko, pt, ru,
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
