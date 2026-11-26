# Speech models from the server (`messages.getTranscriptionModels`)

2026-11-16. Status: for the user's approval. Replaces stage 2 of
`docs/superpowers/specs/2026-11-10-tinyasr-dictation-design.md` (the `@languageid` channel download) and the bundled
models of both that spec and `docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`. Same branch,
`feature/tinyasr-dictation`. Where this document is silent, those two still hold.

## Intent

The dictation and the on-device message transcription run on tinylid, Silero VAD and tinyasr's packs. Until now the
files were embedded in debug builds and release builds had none, which is why the branch couldn't land. Layer 234 adds
`messages.getTranscriptionModels`: the server lists the model files as ordinary documents. With this work every build
gets its models from there, downloads only what the person's first use needs, and shows that it is downloading. The
languages are whatever the server's packs list, so Uzbek, Persian and Khmer start working without an app update.

## The API (as the server describes it)

```
transcriptionModel document:Document languages:Vector<string> version:int = TranscriptionModel;
messages.getTranscriptionModels version:int = Vector<TranscriptionModel>;
```

- `version` is the version of the speech library built into the client (≥ 1, raised with library updates). The server
  never returns a record above it. Each set of languages (a "line") has exactly one record, the newest the client can
  take. A line that started above the client's version is missing, with no fallback. tinylid and Silero VAD are
  ordinary records in the same list.
- When to call: after an app update, before the first on-device transcription, from settings. There is no cache
  protocol (no hash): re-request. Flood limits: 20 a minute, 200 an hour.
- An empty vector means no models. That is also the normal outcome when the method is unavailable.
- TelegramCore already has it: `TelegramEngine.Messages.getTranscriptionModels(version:)` →
  `[TranscriptionModel(document:languages:version:)]` (commit `19062839cb`). Nothing calls it yet.

### What the server returns today (probed from K3's account, 2026-11-16)

The same 7 records for client versions 1, 2, 3, 10 and 1000, all `version = 1`, all `application/gzip`:

| `languages` | file name | size (gzip) |
|---|---|---|
| `["tinylid"]` | `tinylid.bin.gz` | 3,859,718 |
| `["silero-vad"]` | `silero_vad.onnx.gz` | 1,945,092 |
| `["en", "ru", "uk"]` | `en-ru-uk.tzf.gz` | 31,227,550 |
| `["es", "it", "pt"]` | `en-es-it-pt.tzf.gz` | 32,201,827 |
| `["uz"]` | `en-ru-uz.tzf.gz` | 31,070,412 |
| `["fa"]` | `en-fa.tzf.gz` | 30,123,498 |
| `["km"]` | `en-km.tzf.gz` | 30,127,681 |

- **`languages` names a line's own languages, not everything the file writes.** English is listed only by `en-ru-uk`,
  Russian only by `en-ru-uk`, though other packs write them too.
- **These are upstream's files.** Every size equals upstream tinyasr `3a60772`'s `models/*.gz`. Unzipped, the VAD and
  both existing packs are byte-identical to the ones we bundle. tinylid is not: the server's is upstream tinylid's
  **v12** model (`68b7c9d`), ours is v7.

### What that means for the libraries (checked 2026-11-16)

- **Our pinned tinyasr (`d9acbd3`) can't read the new packs.** It tells a pack's languages by their count (3 → en/ru/uk,
  4 → en/es/it/pt), so `en-ru-uz` would load *as en-ru-uk* and the two-language packs would fail. Upstream `3a60772`
  reads codes stored in the file (`lang.K`, older files by count) and adds `uz`, `fa`, `km`. Loaded there, every server
  pack reports the right languages, and English comes out verbatim through all five (Russian through both Russian
  packs, Ukrainian and Portuguese through theirs).
- **Upstream tinyasr's words gain `join`** (`"join": true` in the JSON): written without a space before it. Khmer is cut
  into syllables, each with its own times.
- **tinylid v12 has 15 languages and `other`:** de, en, es, fa, fr, it, ja, km, ko, pt, ru, uk, uz, yue, zh. v7 had
  125 and `nospeech`. Our tinylid code loads v12 unchanged (the upstream diff is comments). On our clips it is sharper
  (en 0.96 against 0.70; `en-short` right where v7 said Slovak), Arabic comes out as `other` 0.92, and 3 s of silence
  as `uz` 0.53: there is no silence class.
- **The libraries load uncompressed bytes**, so the app unzips every file.

## Decisions (the user's)

1. **The bundled models go**, debug builds included. Every build gets them from `getTranscriptionModels`.
2. **First use** (dictation): the dictation starts and records at once, shows **"Downloading… N%"** where the words will
   appear, fetches tinylid (and the VAD), detects the language, then fetches only the pack that writes it. The text
   comes once that pack is in, transcribed from the first word.
3. **A voice or video message** goes the same way: tinylid and the VAD, the language, the pack, the text, with
   "Downloading… N%" in the bubble where the transcription will show. A language no pack writes goes to the server.
   (This replaces the message spec's stage-2 call that a missing pack goes to the server.)
4. **Downloaded models stay** for next time. Clearing the cache doesn't remove them. A newer version replaces them when
   the server offers one.
5. **Stop before the pack arrives:** the dictation waits for it, then writes the text. Nothing is thrown away.
6. **A later switch to a language in another pack** downloads that pack then.
7. **No models from the server, or the call fails:** message transcription goes to the server; dictation in the pack
   languages isn't offered.
8. **The languages are whatever the server's packs list** (Uzbek, Persian and Khmer included), not today's fixed six.
9. **`other` counts for the candidates tinylid can't name** (Arabic, for someone whose candidates are en, ru, ar). With
   one such candidate, `other` is its probability. With several, `other` goes to the one ranked first among them.
10. **The list is synced and stored the way available reactions and message effects are.**
11. **Managing the downloads lives in Debug Settings**, for now.
12. **A neighbour tinylid v12 has no class for is accepted as a miss, for now** (after the builder check): if Tajik is
    heard as `fa`, or Kazakh or Kyrgyz as `uz`, too often for the 5% bar, those messages are written on the device in
    the pack's language, and a dictation may switch to it. The rates are recorded; there is no per-language route.

## The rest, as decided in conversation (*my calls*, each approved in the walkthrough)

- **Version 1** is sent. It is a constant next to the tinyasr pin. It is raised with every library update that newer
  model files may need, such as a new language code or a format change: the server serves a line only to clients at or
  above the version it started at. (Corrected after the builder check: the walkthrough said "only on a format change".)
- **Which record is what:** `["tinylid"]` is tinylid, `["silero-vad"]` the VAD, every other record a pack writing the
  languages it lists.
- **A language's pack is the record that lists it.** English → `en-ru-uk`, even for a dictation that already holds
  `en-es-it-pt`. No meaning is read from file names. This replaces the dictation spec's "English never forces a
  download".
- **Downloads happen only when a dictation or a transcription needs them.** Recording a voice message (the existing
  `prepare` hook) only loads what is already on disk.
- **"Downloading… N%" counts each step on its own:** tinylid and the VAD together (5.8 MB), then the pack (about
  31 MB).
- **A download that fails:** message transcription goes to the server. The dictation ends the way a failed dictation
  ends today (the dictation spec's stall rule, below), and the person can try again.
- **Where things live:**
  - The list is stored per account, as an item cache entry like reactions'.
  - The files are stored once for the whole app, in a folder outside the media cache and excluded from iCloud backup,
    keyed by document (id), so a second account reuses them.
- **The mic is offered** once the stored list has tinylid and the VAD (killswitch and device capability as today).
  The files needn't be on the phone yet. On a fresh install the list arrives shortly after launch.
- **Debug Settings:** a "Speech Models" row opening a list of the server's records (languages, version, size, whether
  downloaded), with "Delete Downloaded" and "Refresh List".
- **Libraries:** tinyasr to upstream `3a60772`, tinylid to `68b7c9d`.
- **Tests keep their models on disk:** the engine's host tests load the files from the submodules (gzipped now:
  `tinyasr/models/*.gz`), unzipped by the app's own unzip code, so that code is tested too and no test needs the
  network.
- **Khmer:** a word tinyasr marks `join` is written without a space, and the playback highlight works per syllable.

## Flow details

### The list

- **The sync** (decision 10) runs from the account's task manager as `managedSynchronizeAvailableMessageEffects` does:
  a request at start, then every hour, the answer stored as an item cache entry in its own `CachedItemCollection`
  namespace. Without a hash, every poll is a full request: 24 an hour across a day is far under the limits.
- **After an app update** the first poll is the "after an update" call, since the task manager starts on every launch.
  "Refresh List" in Debug Settings is the "from settings" call.
- **A failed poll keeps the stored list.** Only an answer replaces it. An empty answer replaces it with nothing, and
  the mic goes (decision 7) until a non-empty list comes back.
- **The app reads the current account's stored list**, kept in memory where the composer's synchronous `canDictate`
  and the language lists can read it, and updated as the entry changes.

### Downloading and storing a file

- Through the normal media path for a document (the account that needs it fetches it), with its progress.
- **Then unzipped into the models folder**, checking the gzip trailer (CRC-32 and length), and only then made visible
  under its final name. A file that fails the check is deleted and counts as a failed download. The gzipped copy then
  leaves the media cache (*my call*: otherwise each pack takes its space twice).
- **No SHA-256 table in the app** (*my call*, replacing the dictation spec's versioned-names table): the server may
  replace a line's file within a version, and a table built from the submodules would refuse it. The gzip check
  catches truncation and corruption, and both libraries reject an invalid file with an error rather than crashing
  (`TinyLibrariesTests.testTruncatedModelIsRejectedNotFatal`).
- **A newer record for a line** (another document for the same `languages`): the old file keeps serving until the new
  one is in. The new one downloads the next time that line is used, in the background, without making that use wait
  (*my call*). The old file is deleted once the new one is unzipped.
- **Bin, cancel, or a dictation ending** doesn't cancel a download: it finishes for next time (as the dictation spec's
  "Bin while waiting"). The one exception is a switch, below.
- **Records the app can't use** (*my calls*, from the builder check):
  - a pack listing a language our tinyasr doesn't know is ignored, as if absent;
  - a file that unzips but won't load is remembered as refused, by document. Its line's languages aren't offered (not
    by Apple either: decision 2 of the dictation spec), it isn't fetched again until the record names another
    document, and the log says so.
- **Files no record names any more** (a line retired, its `languages` changed): deleted when a **non-empty** list
  arrives that doesn't name them, counting every logged-in account's stored list (*my call*). An empty answer never
  deletes anything, and one account's list never deletes a file another's still names.

### Dictation

- **Candidates and served languages** come from the stored list: a language is written by tinyasr when some pack
  lists it, by Apple when Apple has it and no pack does, otherwise not at all. `ChatInputDictationLanguages`'s fixed
  six and its launch-time `transcribedLanguages` become functions of the list.
- **Waiting**, from the dictation spec's "Waiting for a model", stays as it is, now for downloads:
  - the dictation keeps recording, up to the tap's 150 s cap;
  - Stop waits for the model, then transcribes everything and finishes;
  - Send sends once the text is final;
  - Bin discards the dictation, the download continues;
  - **a stall** (no progress for 20 s) ends the dictation with the existing `.unavailable` toast;
  - a switch to a language whose pack isn't on the phone: the switch happens, the pack downloads with its progress
    shown, the old text stays until the new recognizer has caught up.
- **tinylid and the VAD come first, before any check runs.** The audio recorded meanwhile is kept. The checks then
  run over it by the usual rules, and the language picked decides the pack.
- **The pack download starts at the pick, by today's rules**, the leader's fallback picks included (the leader is the
  last dictation's language). **A switch to a language in another pack before the first pack is in cancels the first
  download** (*my call*, from the builder check: it would be a pack for a language the person didn't speak) and starts
  the new one. A switch after a pack is in keeps that pack on the phone.
- **The `other` rule** (decision 9) applies to the shares, the first pick, the switches and the unsupported-language
  stop alike: wherever a candidate's probability is read, the first-ranked unnamed candidate's is `other`'s, and any
  further unnamed candidates' is 0. With no unnamed candidate, `other` is just one of the classes outside the
  candidates, so Belarusian speech from someone with en/ru still stops as unsupported.
- **`nospeech` is gone.** The VAD already decides what counts as speech; the rule "a check whose top class is
  `nospeech` is unsure" goes with the class.
- **Labels:** `DictationLanguageLabel`'s locale-to-label mapping follows v12's labels (`yue`, `zh`, …). A candidate whose
  label isn't in the model is an unnamed candidate.

### Message transcription

- **The local path** now needs the stored list to have tinylid and the VAD (rather than the files on the phone), with
  the flags, the device and the killswitch as before.
- **Languages:** "tinyasr's six" becomes "the languages some pack lists", in the rule (`MessageLanguageRule`: those
  languages together ≥ 0.5 of tinylid's probability, the top one picked) and in the route. `other` never counts as a
  pack language here: a message in a language outside the 15 goes to the server.
- **Downloads in the queue:** the running job downloads what it needs, with its progress in the bubble. Jobs still run
  one at a time. A dictation that cancels a running job leaves its download running.
- **A failed download goes to the server**, as a failed decode does.

## Goals

- Release builds dictate and transcribe on the device with no model in the app.
- The first use downloads at most tinylid, the VAD and one pack, and says so while it does.
- Every language the server's packs list works, now and when the server adds one in a language our tinyasr knows,
  without an app update. A language it doesn't know comes with a library update and a raised version.
- After the first download, nothing waits on the network: a stored list and stored files work offline.

## Non-goals

- No download ahead of a request (no prefetch at launch, on Wi-Fi, or when a voice message starts recording).
- No user-facing Settings screen for models (decision 11): Debug Settings only.
- No change to Apple's recognizers, the dictation UI beyond the progress line, the Transcribe button's availability,
  or the server transcription path.
- No tinyasr multi-language mode, and no use of upstream's own tinylid auto-detection (`ccd8491`): our coordinator keeps
  choosing the language.

## Anti-goals (it fails even if it technically works)

- A truncated or corrupt download crashing the app (both libraries are `panic=abort`).
- A pack loaded as the wrong languages (the old library's `en-ru-uz` as en-ru-uk).
- The mic offered and a dictation that can never start (no list with tinylid and the VAD behind it).
- A spinner or "Downloading…" that never ends: every path ends in text, the server, or a failure toast.
- A model downloaded the person didn't need (a second pack for a language they didn't speak).
- Apple's recognizer writing a language some pack lists.

## Consequences to know

- **An empty list turns dictation off entirely**, Apple's languages included: every dictation needs tinylid and the VAD
  (the dictation spec, amended 2026-11-11). Message transcription goes to the server meanwhile.
- **Anything outside tinylid's 15 is `other`.** With one unnamed candidate, any speech outside the 15 (Hindi, say) is
  taken as that candidate's language. And decision 15's languages found outside the candidates are now only v12's 15.
- **Languages v12 can't tell from a pack language** (decision 12): Tajik written as Persian, Kazakh or Kyrgyz as
  Uzbek, wherever the measurement shows it. Until a tinylid with those classes, nothing on the device catches it.
- **The measured rules were measured on v7** (the engine guide's "Measurements"): the dictation's 0.1 unsupported floor
  and pick shares, and the messages' 0.5 floor. They are measured again on v12 (Testing).
- **The branch's merge blocker is gone with this work:** release builds now get models. Merging is still the user's
  call.

## Constraints (the repo's)

- TelegramCore never imports UIKit or Display. A change under `TelegramCore/Sources/State/` (where the task manager and
  reactions' sync live) runs `Make.py test --suite sync` (`submodules/TelegramCore/Sources/State/CLAUDE.md`).
- New strings go to `Telegram/Telegram-iOS/en.lproj/Localizable.strings`.
- Warnings are errors in almost every package.
- The tinyasr shim (`third-party/tinyasr/vad`) needs `Vad`, `VadState`, `Vad::from_onnx` and `Vad::chunk` public after
  the bump, and `third-party/tinyasr/CLAUDE.md`'s symbol check passes.

## Logging

`[Dictation]` and `[Transcription]` lines (debug builds) also tell:
- the list: records received (languages, version, size), or why it wasn't;
- each download: started, progress at coarse steps, finished, unzipped (sizes), or failed and why;
- which file served a line (new or old) and why.

## Testing

- **Unit tests, values only:**
  - reading the records: markers, packs, a language's pack, a newer record for a line;
  - the `other` rule in `DictationLanguageChoice`: one unnamed candidate picked, switched to and kept; two unnamed
    candidates, the higher-ranked wins; no unnamed candidate, an unsupported stop on `other`;
  - the unzip: a good file, a truncated one, a bad CRC;
  - the offer decision from the stored list;
  - which file serves a line while its newer record downloads.
- **Engine host tests (real models, from the submodules):** the replay and transcription tests pass on tinylid v12 and
  upstream tinyasr. Every pack loads with the right languages. A Khmer `join` word comes out without a space (from a
  JSON event, since there's no Khmer clip). An Arabic clip among en/ru/ar picks Arabic.
- **Measurements on v12** (FLEURS dev, 300 clips per language, the existing `CandidateAccuracyMeasurement` and
  `MessageRouteMeasurement`):
  - the dictation's tables again, plus pairs that span two packs (en/es, ru/uz, en/fa, en/km), where a wrong pick now
    costs a download; the 0.1 floor and the shares stay unless a bar in the engine guide fails;
  - the message route with the pack languages and their neighbours: en/ru/uk/es/it/pt/uz/fa/km local on ≥ 90% each;
    be, ca, gl, de, tg, ps, ar, kk, ky, th, lo local on ≤ 5% each; the 0.5 floor stays unless one fails. A neighbour
    that no floor keeps under 5% without pushing a pack language under 90% is a recorded miss (decision 12), and the
    floor is chosen for the rest.

  The results go in the engine's `CLAUDE.md`.
- **Downloads (unit tests with a fake fetcher):** progress per step; Stop while downloading waits and writes; Bin lets
  the download finish; a 20 s stall ends the dictation; a failed download sends a message to the server.
- **Simulator check (K3), from a state with no models:**
  - a dictation in English or Russian: "Downloading…", then the words; the logs read;
  - a voice message transcribed;
  - Debug Settings ▸ Speech Models: the records shown; "Delete Downloaded" then a dictation downloads again.

  Recorded and read from frames for the progress line.
- **Builds:** the debug build is the gate. One release build checks that no model file is in the `.ipa`.

## Left to the builder

- Where the sync, the stored list and the download manager live (TelegramCore for the sync and the entry, as for
  reactions; the files and downloads app-side), and their names.
- The unzip implementation (zlib or Compression), as long as it checks CRC-32 and length.
- The progress line's string and how the message bubble shows it.
- The Debug Settings screen's layout.
- How `TinyASRPack` becomes a server record.
- Where the old embedding goes (the `ChatInputDictationModelsBundle`, its `select`, the BUILD data deps of the app
  side), and the guides' updates (the engine's, `third-party/tinyasr/CLAUDE.md`, `third-party/tinylid/`).
