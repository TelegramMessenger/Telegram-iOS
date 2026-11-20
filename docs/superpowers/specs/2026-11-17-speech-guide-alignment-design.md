# On-device speech: aligning with the integration guide

**Status:** implemented on `feature/tinyasr-dictation` (plan `docs/superpowers/plans/2026-11-17-speech-guide-alignment.md`,
2026-11-17); the engine guide (`submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`) describes the
result.

**The authority:** `2026-11-17-speech-on-device-guide.md`, beside this file. It is the integration guide for tinyasr and
tinylid, with the numbers Telegram Android ships. This document lists what our branch (`feature/tinyasr-dictation`) does
differently, and how each difference changes. Where the two disagree, the guide wins, except for the calls marked
**(my call)**. Earlier specs stay as history; the decisions this one reverses are listed in "Reversed".

## Intent

Dictation and voice-message transcription should behave as the guide describes on both clients:
- the same model list protocol and refresh rules;
- the same language verdicts, routes and thresholds;
- the same user-facing settings.

Android's mechanics (opusfile, a 40 ms sleep loop, CPU affinity) are not ported. Accordance means the behaviour and the
protocol.

## Scope

**In:**
- the tinyasr bump;
- the model list and files;
- speech trimming and verdicts;
- routing;
- dictation;
- voice and video message transcription;
- a user-facing speech settings screen with auto-download rules.

**Out:**
- **Live captions in calls (§7.3):** a separate project with its own spec and branch, by the user's call (2026-11-17).
- **Porting Android's mechanics** (above).

## 1. Libraries

- **tinyasr** moves from `3a60772` to upstream `d5765bd`, for two additions:
  - `tinyasr_version()`;
  - a `beam` parameter on `tinyasr_session_new` and `tinyasr_file_new`.

  The same commit brings a retrained en-ru-uk (TDT, LSTM decoder) that the old library likely can't read. The server
  still lists the old file (31,227,550 bytes on K3, 2026-11-17), so the bump must land before the server switches.
  - `nm` expects 14 `tinyasr_*` functions (`third-party/tinyasr/CLAUDE.md`).
  - The engine's host tests run on the new upstream models.
- **tinylid** stays at `68b7c9d` (upstream has nothing newer).
- **Beam (my call):** 4 where the CPU has `dotprod`, 2 where it doesn't. iOS has no device tiering (`DeviceMetrics.Performance`
  counts cores only). Every device that runs tinyasr today has `dotprod`, so the 2 applies only if the provisional
  `dotprod` gate is dropped.

## 2. The model list (§2)

- **Version:** the request sends `tinyasr_version()`; no constant is hardcoded.
  - TelegramCore can't link tinyasr, so the app passes the version in before any account starts.
  - The stored list keeps the version it was asked with, as now.
- **A production account's list:**
  - The list comes from the primary account when it is on production, else from the first production account. A test-DC
    account gets an empty list from the server, and its stored list is ignored.
  - The files are fetched through the same account's engine.
  - With no production account, there is no on-device speech.
- **When to ask** (per account, as now), replacing "at launch and hourly":
  - once a day;
  - every hour while the stored list is empty;
  - at once after an app update or a change of `tinyasr_version()`;
  - when the speech settings open;
  - after a model download failed (a stale file reference, for example).

  Never more than once a minute (the method's flood limit is 20 a minute). A failed request keeps the stored list and
  retries on the hourly schedule. The stored list records when it was fetched and with which app build.
- **Empty list or no stored list:** no on-device speech. Dictation, local transcription and the speech settings are
  hidden; Transcribe goes to the server, as today.

## 3. The files (§2)

- **Gzip or raw:** a file starting with `1f 8b` is unzipped; any other is stored as it came. Today a file that isn't gzip
  counts as a bad copy.
- **A file the library can't load** (`tinyasr_load` or `tinylid_load` fails) counts as missing:
  - it is removed with its manifest entry;
  - its next download is bounded by the existing two-bad-copies-a-launch cap.
- **Updates:**
  - A newer `document.id` for a line replaces the file in the background, only on Wi-Fi and only with auto-download on.
  - The old file serves until then.
  - The loaded handle swaps; the old one is freed once nothing runs on it (reference-counted).
- **Missing files: using a feature is the explicit action (the user, 2026-11-17).**
  - These download at once on any network, with "Downloading… N%", as today:
    - starting a dictation;
    - tapping Transcribe;
    - enabling a language in the settings.
  - Nothing is prefetched, so a user who never dictates downloads nothing, and Delete all models stays deleted.
  - The media auto-download setting gates only updates (above).
- **Delete all models** removes the files and the remembered document ids. Loaded handles are freed once unused, as now.

## 4. Speech and verdicts (§5)

- **Speech is found by energy**, replacing Silero VAD's speech time (`DictationSpeechActivity`, the `tgvad` shim):
  - 30 ms frames;
  - each frame's energy in dB;
  - the threshold is the 10th percentile + 12 dB, at least −55 dB;
  - frames above it are kept, with 200 ms (7 frames) of margin each side, joined.

  The kept length is "speech ms", the clock every rule below counts in. The verdict table is calibrated to it.
  - tinylid gets only the kept audio, `exact = 0`.
  - tinyasr still needs `silero_vad.onnx`, which it runs inside its own sessions, so the file is still downloaded.
  - The `tgvad` shim and `SileroVoiceActivityDetector` go.
- **Verdict:** the top class over all of tinylid's languages (read from the model after each load) is **sure** when:
  - it isn't `other` or `nospeech`;
  - its probability is at least the bar for the speech heard:

    | speech | bar |
    |---|---|
    | < 1 s | never |
    | 1–2 s | 0.85 |
    | 2–5 s | 0.75 |
    | 5–10 s | 0.60 |
    | ≥ 10 s | 0.50 |
- **No flip-flop:** once a language was sure, another needs 0.80.
- **`other` in dictation (the user, 2026-11-18, superseding 2026-11-17's "today's rule stays"):**
  - The user's words: "When the language detected is 'other', we should use the keyboard language (if available),
    then system language (if no keyboard language is available)". Only `other` as the top class counts: the verdict is
    then the fallback's, at `other`'s probability, judged by the same bars (a sure `other` confirms or switches to it).
    A real language on top is judged as if there were no fallback; `other`'s share is never added to anything (the
    first version summed it in every verdict and at the stop's `routeAmong`: corrected 2026-11-18, fix pass 3).
  - A confirmation from `other` holds for the dictation only: not remembered for the next one (the guide remembers
    "the last language tinylid was sure of in the user's own speech"), and it sets no switch bar of its own (a real
    language leaves it at the usual bars, or at 0.80 when it replaced a real confirmation). When it is the dictation's
    only confirmation, the stop still runs its last verdict, which moves only to a real language (2026-11-18, the
    coordinator's call).
  - At the stop, `other` on top: `routeAmong` on tinylid's scores first; the fallback only when no real class reaches
    its floor (the review of fix pass 3; the user: "routeAmong first is fine"). Unless the fallback is a language
    tinylid has no class for (Polish with v12): then `other` most likely is it, and `routeAmong` doesn't take the
    dictation, with `other` on top or after an `other` confirmation; a sure real language still does (the review of
    "Force SpeechAnalyzer", I2). A real language found at the stop is remembered only when it is sure at the live bar
    for that much speech and its route writes it (the pass wrote, or no pass was needed); `routeAmong`'s never (the same
    review, overturning the stop's 0.60).
  - The fallback is the first of these a pack writes: the keyboard up's language (the focused composer's
    `primaryLanguage`, else the chat's stored input language); the first enabled keyboard's in Settings order (past
    emoji and anything that isn't a language; that one only); the system's (`Locale.preferredLanguages.first`).
  - None of them written: `other` is never a language.
  - The old target ("the first candidate tinylid has no class for", the then `SpeechVerdict.mappingOther`) never fired
    under on-device dictation, whose candidates are pack languages only.
  - The verdicts during the recording and the stop's; not with Auto-Detect off or a picked language (no tinylid).
    Messages don't map `other` (§7).

## 5. Routing (§6)

- **A route** is a tinyasr pack and its `langs` string, the most likely language first.
- **Which languages a pack has:** the server's `languages` for it (en-es-it-pt lists `es,it,pt`; only en-ru-uk lists
  `en`). Today's catalog reads them the same way.
- **The candidates** (Auto-Detect on, the default), in priority order:
  1. the remembered language: the last one tinylid was sure of in the user's own speech;
  2. the app's language;
  3. the keyboards' languages, the one up first;
  4. the device's preferred languages;
  5. the language of the phone number's country.

  Differences from the guide and from today:
  - **The chat's language is left out (my call):** the API has no such field (`channelFull`, `chatFull` and `userFull`
    have none).
  - **The "frequent" language** (today's `ChatInputDictationLanguageUsage`) goes: the guide has no such source.
- **Auto-Detect off (my calls):**
  - The candidates are the languages enabled in the settings, in the screen's order: packs as the server lists them,
    languages within each.
  - Turning Auto-Detect off first enables the current candidates that some pack has. The last enabled language can't be
    turned off.
  - Dictation runs no tinylid (guide §7.1), so it stays on the starting route: tinyasr's own several-language passes
    choose among the enabled languages that pack has. There is no verdict at stop either.
  - Messages run tinylid regardless (§7).
- **Starting route (§6.1):**
  - the pack of the first candidate any pack has;
  - when several packs have it, the one with the most other candidates, a downloaded one first;
  - `langs` is that language plus the other candidates the pack has (the sibling rule).
  - **No candidate has a pack** (a German-only or Arabic-only user), or the device lacks `dotprod`: the dictation starts
    on the system recognizer in the first candidate it writes. This is today's behaviour, now behind the fallback setting
    (§8). With that setting off, dictation isn't offered to them.
- **"Another route" (my call):** a route differs from the session's when its pack differs, or when its first language
  isn't in the session's `langs`.
  - The same pack with the language already in `langs` is "the same route": the language is confirmed, and there is no
    restart.
  - The comparison is the same mid-dictation and at stop.
- **`routeFor(lang)` (§6.2):** the first pack with `lang` among:
  1. the current one;
  2. a downloaded one;
  3. one to download, if `lang` is a candidate or tinylid is sure of it.

  `langs = lang`. With no pack for `lang`, the current route stays, or the system recognizer takes over (§8).
- **`routeAmong(probs)` (§6.3):**
  1. The languages tinylid gives at least 0.10 that some pack has.
  2. The pack holding most of their probability.
  3. `langs`: those languages by probability, plus the current language if that pack has it.
- **Sibling rule (§6.4):** a language enters `langs` only as a candidate, a language picked by hand, or one tinylid is
  sure of. It applies to live dictation only, not to messages.

## 6. Dictation (§7.1)

- **Recognition starts at once**, on the starting route, from the first audio. Today it waits for a 2 s pick.
- **The whole capture is kept** for the dictation's length. Today the audio goes once the language is final.
- **tinylid runs on all the speech so far:**
  - at 1, 2, 5 and 10 s of speech;
  - after each pause that follows new speech (my call: 1 s with no kept frame).
- **A sure language on another route:**
  - the session is dropped;
  - a new one starts on `routeFor(lang)` and replays the capture from its start, in pieces of at most 320 ms, so the
    text grows as it is re-read;
  - the language is remembered.
- **A sure language on the same route** is confirmed and remembered.
- **Missing pack:** capturing goes on while it downloads ("Downloading… N%"), then recognition runs from the start.
- **Stop:**
  1. The session finishes (`tinyasr_session_finish`).
  2. If no language was ever confirmed, tinylid gives one more verdict on all the speech: at least 0.60 →
     `routeFor`, otherwise `routeAmong`.
  3. If that is a different route, the capture is read again in one `tinyasr_file_*` pass, and its text replaces the
     field's.
- **Shown text:** the committed words plus the current partial; each partial replaces the last.

**What goes, with today's behaviour:**
- the 2 s / 4 s / pause pick (`DictationLanguageChoice`);
- the 0.9-twice switch;
- the 30 s / 60 s finalization;
- the unsupported-language stop (decision 15).

## 7. Voice and video messages (§7.2)

- **The setting decides:**
  - "Transcribe voice messages locally" is on by default for users without Premium and off for Premium users;
  - it replaces the debug flag "tinyASR Transcription" and the app-config key `ios_tinyasr_transcription`;
  - the killswitch `ios_killswitch_disable_dictation` still turns it off.
- **Without Premium, with the setting on:**
  - Transcribe is shown;
  - it goes local without the Premium upsell and without spending a server trial.
- **Language ID always runs**, whatever the language settings:
  - tinylid is downloaded even with Auto-Detect off;
  - the first time, the transcription waits up to 30 s for it.
  1. The first 90 s of the message are cut to speech (§4); tinylid reads the first 30 s of that.
  2. At least 500 ms of speech is required for a verdict.
  3. The route: sure at 0.60 or more → `routeFor`; unsure → `routeAmong`; no verdict → the default route (the starting
     route of §5).
- **Transcription:**
  - `tinyasr_file_new` with the beam;
  - the text shows as each piece arrives;
  - word times are kept for the highlight;
  - the result is stored on the message, apart from the server's (all three as today).
- **No server fallback for an unsure language:** the 0.9 floor (`MessageLanguageRule`) goes, and with it the three open
  decisions: the floor, the be/gl/ky misses and ru/uk.
- **A message goes to the server** (Premium: the server; without Premium: the trial and its upsell, as today) when:
  - **local can't run:** the setting is off, there are no models, the device lacks `dotprod`, or the killswitch is on;
  - **no pack writes its language** (the user, 2026-11-17):
    - tinylid is sure of a language no pack has (de, fr, ja, ko, zh, yue);
    - or its top class is `other`;
    - or `routeAmong` finds no language at 0.10 or more that a pack has;
  - **a step fails:** a download, decoding or a model load, as today.
- **The 5-minute cap stays (my call):** a longer message decodes to too many floats at once (an hour is 230 MB).
  - Over the cap, a message goes to the server for a Premium user.
  - Without Premium it takes the server trial path, as today.

## 8. The speech settings screen (§8)

**Where (my call):** Settings ▸ Language ▸ a "Speech Recognition" row, beside the translation settings. It is hidden
when there is no on-device speech.

**The rows:**
- **Languages:**
  - Auto-Detect, on by default;
  - when it's off, the languages of every listed pack, each with its pack's download state and size;
  - enabling a language downloads its pack. One pack covers several languages, which the footer says.
- **Transcribe voice messages locally**, on/off (defaults as in §7).
- **Use the system recognizer for other languages**, on/off, on by default: today's Apple recognizers for languages no
  pack has, now optional.
- **Delete all models**, with the space they take.

Opening the screen asks for the list (§2). Debug ▸ Speech Models stays, for testing. New strings go into
`Localizable.strings`.

## Reversed

Earlier decisions this alignment reverses:

| was | now | where it was decided |
|---|---|---|
| the list at launch and hourly, "like message effects" | daily, hourly while empty, on settings open, after updates; once a minute at most | 2026-11-16 spec; the user, 2026-11-16 |
| version constant `1` | `tinyasr_version()` | 2026-11-16 spec |
| the primary account's list, whatever its DC | a production account's | 2026-11-16 spec |
| an update downloads at its next use, any network | updates in the background, on Wi-Fi with auto-download on (missing files still download on use) | 2026-11-16 spec |
| Silero VAD speech time (the user's ask, 2026-11-11) | the guide's energy trim | VAD amendment, decisions 12–14 |
| pick at 2 s (≥ 0.75 share) or 4 s; switch on 0.9 twice; final at 30 s / 60 s | start at once; verdicts at 1/2/5/10 s and after pauses; table bars; 0.80 to switch | 2026-11-10 spec |
| unsupported-language stop (decision 15) | stay on the route, or the system recognizer if enabled | decision 15 |
| Apple's recognizers for every non-pack language | the same, behind an optional fallback setting, on by default | 2026-11-10 spec |
| message floor 0.9, else the server | `routeFor` / `routeAmong` / default route locally; the server only where no pack writes the language | 2026-11-11 and 2026-11-16 specs |
| settings in Debug only (the user, 2026-11-16) | a user-facing screen | the user, 2026-11-17 |
| local transcription behind a debug flag or app config | a user setting, on by default without Premium | 2026-11-11 spec |

## Verification

- **Engine host tests** (real models) for:
  - the energy trim against hand-computed frames;
  - the verdict table and the 0.80 switch;
  - `routeFor`, `routeAmong` and the starting route, with the sibling rule;
  - the dictation flow on replayed clips: start at once, switch with replay, the final verdict at stop with a file pass;
  - the message route.
- **TelegramCore:** the refresh schedule as a pure function of (stored list, fetched-at, app build, library version,
  now, last attempt), and the production-account choice. The sync suite runs, since `Sources/State/` changes.
- **App:** `ChatInputDictationTests`; the settings screen's state and defaults (Premium on and off); the update rule
  (Wi-Fi with auto-download on).
- **On K3:**
  - dictation in en, in ru, and switching between them;
  - a voice message transcribed without Premium;
  - the settings screen;
  - Delete all models.

  Frames are recorded for the visible changes: Downloading in the composer and the bubble, and the settings rows.
