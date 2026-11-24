# ChatInputDictationEngine

The on-device speech engine: Swift over tinyasr (`third-party/tinyasr`) and tinylid (`third-party/tinylid`), and the
policy that runs them, for the composer's dictation and voice/video message transcription. Foundation only, so
everything here runs as a host test with the real models:
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`.

**The authority is the integration guide**, `docs/superpowers/specs/2026-11-17-speech-on-device-guide.md` (Android's
numbers). `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md` lists where this client follows it and
the calls it makes; its "Reversed" table names every earlier decision (2026-11-10 to 2026-11-16 specs) the alignment
overturned. The app side is `ChatInputDictation` (`ChatInputDictationSession`, `ChatInputDictationModels`), the bubbles'
`ChatMessageLocalTranscription`, and Settings ▸ Data and Storage ▸ Speech to Text (`SpeechToTextSettingsScreen`, below).

## The models (from the server)

- **The list:** TelegramCore asks `messages.getTranscriptionModels` with `tinyasr_version()` (the app passes it,
  `setTranscriptionModelsClient`, at launch) on the guide's schedule (`transcriptionModelsNextRequest`): daily, hourly
  while the list is empty, at once after an app update or a version change, an hour after a failed request, and on
  request (the speech settings opening, a failed model download), never within a minute of the last request.
  Production accounts only: a test-DC account gets an empty list. The app follows a production account's list and
  fetcher (`ChatInputDictationModels.bind`). `SpeechModelCatalog` reads the records: `["tinylid"]`, `["silero-vad"]`,
  and packs writing the languages they list (English only en-ru-uk's; the server's lists decide routing).
- **The files:** `SpeechModelLibrary` downloads through the app's fetcher; a gzip file (`1f 8b`) is unzipped (CRC-32
  and length checked), any other stored as it came; files are `<documentId>-<name>` in `manifest.json`. A file the
  libraries can't load counts as missing (`fileDidNotLoad`): removed, downloaded again at its next use, at most twice a
  launch (`maxBadCopies`). A newer document of a line already here downloads in the background only on Wi-Fi with
  Wi-Fi auto-download on (`allowsUpdates`, `downloadUpdates`); the old file serves meanwhile, and the store loads the
  new file at its next load (packs are keyed by file). Missing files download on use, on any network (starting a
  dictation, tapping Transcribe, enabling a language in the settings); nothing is prefetched.
- **Empty list:** no on-device speech: no dictation, no local transcription, no speech settings row.

## Speech, verdicts, routes (`SpeechTrim`, `SpeechVerdict`, `SpeechRouting`)

- **Speech is found by energy** (`SpeechTrim`): 30 ms frames, kept above the 10th-percentile energy + 12 dB (at least
  −55 dB), 7 frames of margin each side, joined. Its length is "speech seconds", every rule's clock. Steady sound has
  no quiet frames to set the percentile by, so nothing is kept: synthetic test speech needs gaps.
- **Verdicts** (`SpeechVerdict.judge`): the top class is sure at 0.85 (1–2 s), 0.75 (2–5 s), 0.60 (5–10 s), 0.50
  (10 s+), never under 1 s, never `other`/`nospeech`; leaving a confirmed language needs 0.80, and so does leaving
  one tinylid has no class for, confirmed or not, for any language but the last one confirmed for real (below).
- **Dictation's `other`** (the user's words, 2026-11-18: "When the language detected is 'other', we should use the
  keyboard language (if available), then system language (if no keyboard language is available)"; superseding
  2026-11-17's "the first candidate tinylid has no class for", which never fired once the candidates were pack
  languages only):
  - **Only on top.** When `other` is tinylid's top class, the verdict is the fallback language's
    (`Configuration.otherFallback`, `SpeechVerdict.judge`'s `otherFallback`, `isOther`), at `other`'s probability,
    judged by the usual bars. A real language on top is judged as if there were no fallback. `other`'s share is never
    added to anything, the fallback's own class included, and `routeAmong` never counts it (a catch-all). (The first
    version summed `other` onto the fallback in every verdict, which turned a Spanish dictation with an English
    keyboard into an English file pass at the stop: the review of stand-in fix pass 2, fix pass 3.)
  - **At the stop, `routeAmong` first** (the review of fix pass 3, I1; the user: "routeAmong first is fine"): with
    `other` on top, `routeAmong` over tinylid's scores as given; the fallback's route (at 0.60) only when no real class
    reaches its 0.10 floor. `other` means tinylid can't name the language; a pack language at the floor means it can.
    pt.wav cut at 2.6 s of speech reads `other` 0.68, pt 0.15 at the stop: with a Russian keyboard's fallback the stop
    gave en-ru-uk and an empty text; now the Portuguese pass, "Hoje está frio em Lisboa e está chovendo.", as with no
    fallback (`DictationReplayTests.testAShortPortuguesePhraseGetsItsPassWithAFallback`, on the real model's classes).
  - **Unless tinylid has no class for the fallback** (the review of "Force SpeechAnalyzer", I2, refining "routeAmong
    first"): a Polish keyboard's Polish, which v12 can't name (its classes: de en es fa fr it ja km ko pt ru uk uz yue
    zh and `other`; `Configuration.identifiedLanguages`, the loaded model's, nil: taken as named), is what `other` most
    likely is. With `other` on top, or after an `other` confirmation, `routeAmong` doesn't take the stop (Polish heard
    as `other` 0.80, uk 0.12 would have had en-ru-uk's Ukrainian pass replace Apple's Polish); a real language sure at
    0.60 still does, and with no `other` confirmation yet `other` sure at 0.60 still takes the fallback's route, as
    before (the coordinator's ruling: the brief's "keep the current route" read as "skip `routeAmong`").
    `DictationCoordinatorTests` "The review of Force SpeechAnalyzer" section. This applies while the dictation's own
    language is one tinylid names (else the next bullet). Its cost, pinned
    (`testAPolishKeyboardsShortPortuguesePhraseGetsApplesPolishPass`, the review of the flag's fix pass): a Polish
    keyboard's user saying a short Portuguese phrase on en-ru-uk, with pt.wav's profile cut at 2.6 s (`other` 0.68,
    pt 0.15 at the stop), gets Apple's Polish pass over it, not the Portuguese one `routeAmong` would have given.
  - **In a language tinylid has no class for, `other` stands for that language** (the user, 2026-11-19: "Stay in that
    language"; the review of the flag's fix pass, I-1). The I2 exception keyed on the fallback alone, so the Polish app
    language on Apple's Polish with an English keyboard lost Polish: `other` 0.9 at 1 s confirmed English and switched
    to en-ru-uk. Now, when the dictation's language (`language`: the confirmed one, else the route's first) is one the
    loaded model can't name (`identifiedLanguages`; nil, not loaded: named), `other` on top stands for it, not for the
    fallback:
    - **During the recording** a sure `other` confirms it, unreported, as any `other` confirmation; unlike one, it
      doesn't lower the bar to leave (the switch bar, below). There is no switch to the fallback, and no model is
      asked for it.
    - **At the stop** neither `routeAmong` nor the fallback runs: Polish heard as `other` 0.80 / uk 0.12, as `other`
      0.80 with nothing real at the floor, or as uk 0.45 / `other` 0.40, stays Apple's Polish.
    - **Only a real language at the switch bar moves it** (the user, 2026-11-19: "0.80, the switch bar"; the review
      of fix pass 2, I1), confirmed or not, as leaving a confirmed language does:
      - **At the stop** at `max(0.60, 0.80)`: uk 0.65 stays Apple's Polish (it got its pass before); ru 0.82 gets
        its pass, unreported under the live bar for 1.5 s (0.85).
      - **During the recording** at the larger of the usual bar and 0.80: uk 0.52 after 12 s of speech (bar 0.50
        there) stays, with nothing confirmed and after an `other` confirmation of Polish alike; ru 0.85 at 2 s and
        ru 0.9 at 1 s switch.
      - The bar is the last real confirmation's when there is one (`lastRealConfirmed ?? unnamed`), so going back
        from Polish to a language confirmed for real earlier takes that language's usual bar: Russian confirmed at
        1 s, Apple's Polish through `other` at 2 s, Russian 0.62 at 5 s goes back, Ukrainian 0.62 stays
        (`testLeavingAnUnnamedLanguageForTheLastRealOneTakesItsOwnBar`, `…ForAnotherOneTakesTheSwitchBar`).
    - **Otherwise** (a language tinylid names) the keyboard → first keyboard → system rule applies as before, and so
      does the exception above.
    - **Flag off nothing here applies**, structurally: the coordinator reads tinylid's classes only with
      `speechAnalyzer` (`namedLanguages`; the review of fix pass 3, finding 6). Every route's language is then a
      pack's, all of which v12 names, but a later model without one would otherwise turn these rules on
      (`testWithTheFlagOffAnUnnamedPackLanguageGetsNoRulesOfItsOwn`).
    - Tests: `DictationCoordinatorTests` "The review of the flag's fix pass", "The review of fix pass 2" and "The
      review of fix pass 3".
  - **An `other` confirmation and a route that can't be made** (any language `other` confirmed, named or not): when
    Apple's route for it can't be made, or isn't made in 3 s, and the dictation moves to another route (the starting
    route without Apple: en-ru-uk), the confirmation goes with the route, unless that route writes the language (the
    review of fix pass 2, M1: Apple's Russian, confirmed for a Russian keyboard's `other`, failing to en-ru-uk [ru]
    keeps Russian confirmed, `testAnOtherConfirmationStaysWithAnAlternativeThatWritesItsLanguage`). For Apple's Polish
    the dictation's language is then the new route's, which tinylid names
    (`testAnOtherConfirmationGoesWithAnUnnamedRouteThatCantBeMade`).
  - **Not remembered.** A sure `other` confirms the fallback for this dictation (or switches to it on another pack; a
    stand-in may write it), but it isn't reported (`languageConfirmed`), so neither the session's `confirmedLanguage`
    nor the composer's `recordDictationLanguage` keeps it: the guide remembers "the last language tinylid was sure of
    in the user's own speech". A real verdict of the same language later is reported then. The menu's check
    (`session.language`) does show it: it is the language being written.
  - **The stop still runs its last verdict** when the dictation's only confirmation is `other`'s (item 0 of the flag
    pass, the coordinator's call), as when nothing was confirmed: a short phrase heard as `other` at 1–2 s and stopped
    before the next check gets the verdict on all its speech. It moves only to a real language: sure at 0.60 (0.80
    out of a language tinylid has no class for; `routeFor`; reported only as the next bullet says), or from
    `routeAmong` (not reported; not past a fallback tinylid
    can't name); never back to the fallback. A pass that moves the
    route drops `other`'s confirmation, so `language` (and the session's `completedLanguage`) reads the pass's. A real
    confirmation, even one an `other` guess replaced since, skips it as before. After a stand-in, a pass whose pack
    isn't on the device writes nothing and Apple's text stays.
  - **No switch bar of its own** (fix pass 3's ruling): a real language leaves an `other`-made confirmation at the
    usual bars, not 0.80, so a later check that hears a real language takes the dictation there as it would with no
    fallback. When the `other` confirmation replaced a real one, leaving it takes that real one's bar
    (`lastRealConfirmed`, the review of fix pass 3, M1): 0.80 for any language but that one. Leaving a language
    confirmed for real for the fallback still takes 0.80, and `other` standing for a language already confirmed for
    real leaves that confirmation (and its bar) as it was. The exception: leaving a language tinylid has no class for
    takes 0.80, an `other` confirmation of it or none, for any language but the last one confirmed for real (above).
  - **A real language found at the stop is remembered only when it is sure at the live bar** for that much speech
    (`SpeechVerdict.bar(speechSeconds:)`: 0.75 for 2–5 s, not the stop's 0.60) **and its route writes it**: the pass
    wrote, or the route needed no pass (the review of "Force SpeechAnalyzer", overturning the coordinator's ruling (c),
    which remembered it at 0.60 even when the pass wrote nothing). Neither reported nor confirmed before the pass
    answers: a pass that writes nothing leaves `confirmedLanguage` and `language` as they were (the live text's). One
    from `routeAmong` never is.
  - **On the real models** (`DictationReplayTests`, fix pass 3): ru, en, en→ru, pt and en-phrase, each with a
    candidate's fallback and another pack's, confirm, route and write exactly what they do with no fallback. `other`
    tops only in pt's first two checks (0.42 at 1.1 s, 0.66 at 2.1 s: unsure, so nothing changes) and in ar.wav (0.91
    at 2.1 s: the fallback, confirmed unreported). A second of pink noise at -35 dBFS before ru.wav isn't in tinylid's
    first checks (ru 0.94 at 1.1 s), although the trim counts it as speech by the end (6.2 s against ru.wav's 5.1 s);
    after a second of digital silence it is, and tinylid hears it as uz (pink 0.67, white 0.52 at 1 s), not as
    `other`. No real-model run has `other` sure on top followed by a real language (ar.wav has nothing after it), so
    the noise lead-in that would pin a fallback (the review's scenario B) and the switch-bar ruling rest on the fakes.
  - **The fallback:** the session works it out at the dictation's start (`ChatInputDictationLanguages.otherFallback`,
    logged as `other → ru (first keyboard)`): the first a pack writes of the keyboard up's language (the focused
    composer's `primaryLanguage`, else the chat's stored input language), the first enabled keyboard's in Settings
    order (`UITextInputMode.activeInputModes`, past emoji, dictation and anything that isn't a language; that one only,
    the user's choice) and the system's (`Locale.preferredLanguages.first`). A keyboard language no pack writes moves
    on to the next source (with "Force SpeechAnalyzer", one SpeechAnalyzer supports counts as written: a Polish
    keyboard's Polish, which tinylid has no class for, goes to Apple when its model is installed, else asks for it).
    None written: `other` counts for nothing. Never with Auto-Detect off or a picked language (no tinylid), never in
    message transcription. The engine still supports system routes (its tests use them).
- **Routes** (`SpeechRoute`: a pack with its languages, or a system language): the starting route (the first
  candidate's pack, the one with most candidates, a downloaded one first; the sibling rule keeps only candidates);
  `route(for:)` (the current pack, a downloaded one, one to download if a candidate or sure; else the system
  recognizer if it takes the language); `routeAmong` (languages at 0.10+ that a pack has, the pack holding most).
  A route is another one when its pack differs or its first language isn't in the current languages. With "Force
  SpeechAnalyzer", Apple's installed languages come before any pack in all three (`prefersSystem`; the section below).

## Dictation (`DictationCoordinator`, guide §7.1)

1. Recognition starts on the first audio, on the starting route; the whole capture is kept.
2. With Auto-Detect (an identifier), tinylid hears all the speech so far (30 s at most) at 1, 2, 5 and 10 s of speech
   and after each pause (1 s with no kept frame) that follows new speech. One verdict at a time.
3. A sure language on another route: the recognizer is replaced and the new one gets the whole capture in 320 ms
   pieces (its text grows); on the same route it is confirmed. A confirmed language leads the next dictation.
4. Stop: the recognizer finishes; with no language confirmed in the speech itself (none, or only `other`'s guess), one
   more verdict on all the speech (a real language at 0.60 after at least 1 s, 0.80 in a language tinylid has no class
   for → `route(for:)`, reported only when sure at the live bar and its route writes it; in such a language, nothing
   else moves it; else
   `routeAmong`, unless `other` stands for a fallback tinylid has no class for; else `other` at 0.60 → the fallback's
   route, unless `other` confirmed it already); another route → one full-context pass (`DictationFilePass`) whose text
   is the result.
5. tinyasr is waited for however long its backlog takes; a system recognizer is given up on after 2.5 s without
   progress.
6. **A stand-in while the pack downloads** (the user's decisions, 2026-11-18; the ledger
   `.superpowers/sdd/designer-port/progress.md`, "Apple stand-in during a pack download"). The maker says the route's
   recognizer waits for its pack (`downloading`: nothing on the device serves it, `library.localURL(for:) == nil`).
   - **When:** once the language is known: no identifier (Auto-Detect off, a picked language) and a route of one
     language, or a sure verdict (a switch to the downloading pack, or one confirming the starting route while its pack
     still downloads; then the confirmed language). Auto-Detect off with several enabled languages keeps the pack's
     siblings (en-ru-uk [en, ru]) and Apple's recognizers write one: no stand-in. Before a sure verdict nothing changes.
   - **What:** the session's `makeStandIn` writes that language: the whole capture replayed, then live; its text is the
     dictation's. A confirmed language that changes on the same route, or a second switch, starts it over.
   - **Hand-over, unseen** (the user: the stand-in "should be transparent to the user"). A stand-in that has written
     (its own flag, `standInWrote`: a text with a word in it) writes on while the pack's recognizer hears the whole
     capture again; both get the live audio. The pack's text is held until it has caught up (`hasCaughtUp`) or is
     final. Caught up: at least as many words as the text shown (the live card's `chatInputDictationLiveHoldsText`
     rule), anywhere; or, with fewer, something written, in a pause, and less than `catchUpAllowance` (1 s) of the
     *live* capture left unheard. The pause: the trim's silence after speech (`SpeechTrim.silenceAfterSpeechSeconds`,
     counted from the end of its 210 ms margin) at least `catchUpPause` (0.4 s, so about 0.6 s after the last frame of
     speech), and heard into (unheard under the pause's length). Mid-speech tinyasr's text lags what it has consumed,
     so fewer words would shrink the text at the swap (the review of the fix pass, 2026-11-18). Unheard is measured by
     what tinyasr has consumed (`DictationRecognizerCallbacks.consumed`, which `TinyASRRecognizer` reports after every
     piece, text or not), not by its last word's end, which stays far behind the live end in a silence; it runs faster
     than real time, so its backlog shrinks and the rule is reached (a long silence still swaps). Then the stand-in goes
     and the pack's text replaces its in one piece: `transcriptUpdated`'s `replacesText`, which the card shows with
     `showLiveText(crossfade: true)` and the field with `crossfadeFieldText` and `resetText`: laid out at once at full
     strength, with only a snapshot of the old text, riding inside the text view (it follows the card's text moving up
     a line and the field's scrolling; the card's text view and the field's clipping container clip it), fading out
     over it in 0.22 s. Words the two share don't move or dim (the user's own text around it in the field neither); the
     ones that differ show both for that moment, the old fading. No word comes in again. A replacement that arrives
     while the card holds its text over a resumed recording (`heldText`) or the field holds a taken-in text
     (`heldWordCount`, or the stop button's drop) is carried, and the text let go comes in the same way, as it does
     when it parts from the held text before that text's last word (`chatInputDictationLiveReleaseReplacesText`: Record
     more after a pause whose text was Apple's); the first update after the card's hold timer let the hold go with
     nothing written yet is let go by that rule too (`chatInputDictationLiveUpdateReplacesText`, fix pass 3's M2; the
     field gets it as `heldWordCount` 0). A final text with no word in it leaves the stand-in's. A stand-in that
     wrote nothing hands over at once, as a switch. (Comparing with the capture's length *at the hand-over*, the
     brief's first rule, swapped while tinyasr was still behind on what was said during its replay, shortening the
     text: the coordinator's call, 2026-11-18.)
   - **Stop during the catch-up:** with at most `stopCatchUpAllowance` (1.5 s: the catch-up's allowance plus about
     one piece, as consumption is seen only per piece) of the capture unheard by the pack's recognizer, the stand-in
     goes (its text stays shown) and the pack's recognizer finishes; it always answers, so neither the no-answer
     timeout nor the stand-in's end can end the dictation meanwhile, and its final text replaces the stand-in's before
     `finished`. It failing keeps the stand-in's text (before the stop, the stand-in writes on to the end). Further
     behind, the stop comes first (the user's decision for a stop before the pack): the stand-in finishes and its text,
     the one shown, is final, so Edit, Enhance and the field's Send take what the card shows, as its own send does,
     without waiting for tinyasr's replay (4–12 s on a phone); the pack's recognizer is cancelled for this dictation
     (the pack stays downloaded) and nothing it still posts counts. A stand-in that ended before the stop has already
     left the pack's recognizer writing alone: that stop waits for it whatever its backlog (the stand-in's text stops
     where Apple's did).
   - **Stop first:** the stand-in's text is final, with no wait for the pack (its download goes on), under the
     no-answer timeout. But a pack that lands after the stop while the stand-in has written nothing is used (the text
     shown may be an earlier route's): it hears the whole capture and finishes. A stand-in that times out silent before
     the pack lands still ends the dictation empty (the stand-in's ruling, unchanged).
   - **Failures:** a pack that fails leaves it writing to the end. A stand-in refused (no permission, not on device),
     ending before the stop, or failing after it with nothing written is not asked for again in that language, and
     the pack is waited for, as without one.
   - **Refusals across dictations:** what each of Apple's paths found it doesn't run on this phone is remembered per
     language for the app's launch (`ChatInputDictationStandInMemory`); the session rules out the languages neither
     path can write (`appleStandInsRuledOut`, through `Configuration.standInsRuledOut`, which the coordinator reads
     when it first considers a stand-in in a dictation, a pack downloading and the language known, and not otherwise):
     SpeechAnalyzer before iOS 26 or found not on device, and `SFSpeechRecognizer` without Speech Recognition granted
     (read then, once a dictation, never remembered) or found not on device; denied or restricted, all of them. Those
     are never asked for. Nothing that may pass is remembered (a recognizer not available now, Apple's model
     downloading, an analyzer that didn't start). The `SFSpeechRecognizer` path's locale (a recognizer made for each of
     the language's supported locales, on the main queue) is found once per language and given locale for the launch
     (`speechFrameworkLocale`), only once Speech Recognition is granted; the debug availability line reads the same.
   - **The line:** `standInState` (`asking`: the maker hasn't answered; `writing`). While a stand-in writes, no
     "Downloading… N%"; while one is asked for (Apple's model checked, quick, no prompt) the line stays as it was: up,
     it goes on showing the download and goes only if Apple then writes; not up, it doesn't come up, and comes only if
     Apple refuses. So it never blinks: not at a refusal, not at the first audio of a picked language whose pack
     downloads, not between two stand-ins at a switch (`ChatInputDictationDownloadText.shownProgress`, which the
     session applies to its `downloadProgressUpdated`, so the card and the field both). One still asked for past
     `standInMakeTimeout` is `none` (the line shows, as after a refusal); should it answer late, it is `writing` and the
     line goes (the coordinator's ruling in the review of the flag's fix pass, M-a: the one blink left, rather than no
     line for as long as Apple hangs). The ruling that hid it while
     asked for (for a permission prompt that dictation no longer shows) is overturned.

**Word times** (`DictationTranscript.segments`): each word of the text (UTF-16 range) with tinyasr's start and end, a
Khmer syllable joined into its word; the volatile tail's words too. Times count from the first sample the recognizer
got, which is the capture's first for every recognizer (a switch replays from it) and for the file pass; the session
adds where that sample was in the recording (`ChatInputDictationAudioSource.handedOverStart`, past the recording tap's
150 s window), so they are the voice draft's trim-handle seconds. Apple's stand-in counts from the same sample (it is
replayed the capture): SpeechAnalyzer's `audioTimeRange` runs (contiguous input from 0) and `SFTranscriptionSegment`s'
timestamps, made words by `DictationWordTimes` (none when untimed, as `SFSpeechRecognizer`'s partial results may be: the
card's trim then cuts no words, only the voice).

The app: candidates are the remembered language, the app's, the keyboards (the one up first), the device's and the
phone number's country's (`ChatInputDictationLanguages.dictationCandidates`, four at most); with Auto-Detect off, the
enabled languages and no tinylid; a language picked from the live card's menu, alone and with no tinylid
(`identifiesLanguage: false`). **Dictation is on-device only** (the user's decisions, 2026-11-17 and 2026-11-18): the
session keeps only candidates a pack writes and routes with no system languages (`routing()`'s `systemLanguages: []`);
`transcribedLanguages` is the packs' languages, and the settings' stored `systemFallback` (its row removed) is not read.
Without "Force SpeechAnalyzer" (below), Apple's recognizers (`ChatInputDictationAppleRecognizers.swift`) are never a
route, only the stand-in while a pack downloads (step 6 above); either way they never send audio off the phone:
- iOS 26+: SpeechAnalyzer's `DictationTranscriber`, only with Apple's model for the locale already installed (its
  download is never asked for). It needs no Speech Recognition permission: Apple's "Asking Permission to Use Speech
  Recognition" says that process "only applies to speech recognition using SFSpeechRecognizer"; SpeechAnalyzer's
  transcribers "don't send audio data of the user's voice to Apple's servers".
- Otherwise `SFSpeechRecognizer`, only with `supportsOnDeviceRecognition`, and `requiresOnDeviceRecognition` set, and
  **only if Speech Recognition is already granted** (`.authorized`; the user's decision of 2026-11-18, "Only if already
  granted"). Dictation never asks for it: there is no `requestAuthorization` call anywhere in dictation, and not
  determined yet means no `SFSpeechRecognizer` stand-in. The status is read at each stand-in, never remembered; the
  recognizer is made and `supportsOnDeviceRecognition`/`isAvailable` read only once it is authorized. The app's only
  other speech prompt is master's `LocalAudioTranscription` (behind the experimental `localTranscription` setting), so
  `NSSpeechRecognitionUsageDescription` stays, with master's wording.
- Denied or restricted: no stand-in on either path; neither possible: none (the pack is waited for, the line shows).
- **The locale** (item 7, the user, 2026-11-18): on each path the given locale first; when that path doesn't have it on
  the phone, any locale of the same language it does have (`DictationStandInLocale.choose`, host-tested: the
  candidate's region, then the device's, then the first by identifier). SpeechAnalyzer: the given one as
  `supportedLocale(equivalentTo:)` maps it with its model installed, else among `DictationTranscriber.installedLocales`
  (confirmed by `AssetInventory.status`). `SFSpeechRecognizer` (only once granted): the given one on device, else among
  its `supportedLocales()` of the language with `supportsOnDeviceRecognition`. Why it matters: a language found outside
  the candidates comes without a region ("pt"), which SpeechAnalyzer maps to pt_PT while the phone has pt_BR's model
  (seen on the Duo); likewise es_MX/es_US against es_ES, en_GB against en_US. The choice and its reason are logged, and
  the debug availability line reports the locale each path would use.

## Force SpeechAnalyzer (the user, 2026-11-18; the ledger's "Force SpeechAnalyzer flag")

Apple's SpeechAnalyzer (`DictationTranscriber`, iOS 26+, on device) writes the languages it serves on the phone, in
dictation and in voice/video messages; tinylid still picks the language. Off, everything below is as the rest of this
guide says.

- **The flag:** the server's app config `ios_dictation_speech_analyzer` (a bool, missing = off); Debug Settings ▸ "Force
  SpeechAnalyzer" (`ExperimentalUISettings.forceSpeechAnalyzer`) forces it on whatever the server says, off defers to
  the server; the dictation killswitch (`ios_killswitch_disable_dictation`) wins over both; below iOS 26 it does
  nothing (`SpeechAnalyzerGate`, host-tested). One place answers it, `ChatInputDictationModels.isSpeechAnalyzerForced
  (context:)`: the composer reads it as it offers dictation (`canDictate`), builds the candidates, starts a session and
  shows the language menu; `LocalMessageTranscription` per message. Speech Recognition denied or restricted: as off
  (the stand-in's ruling: the person said no to speech recognition), logged.
- **What it serves** (`ChatInputDictationSpeechAnalyzer.languages`, read at each dictation's start and frozen for it,
  and per message): supported, the labels of `DictationTranscriber.supportedLocales`; installed, the candidates it
  supports and the languages of `installedLocales` for which `AnalyzerRecognizer.standInLocale` finds a locale with
  `AssetInventory.status` `.installed` (the given locale as SpeechAnalyzer maps it, else one of the language's
  installed ones by `DictationStandInLocale.choose`: the candidate's region, the device's, the first), or `.supported`
  for a locale whose install request answered nil, nothing to install (`isInstalled`, `SpeechAnalyzerInstallMarks`,
  for the launch: on macOS 27 the status read `.supported` for an en_US model that transcribed, so `.installed` alone
  could leave the flag doing nothing). Those locales are looked up as installed ones of their language too (the read's
  languages, `standInLocale`'s second step), since the install picks its locale among the supported ones (the device's
  region, say), which the given locale may not map to. **The mark heals itself** (the review of the flag's fix pass,
  M-b): when Apple's recognizer for a marked language can't be made or isn't made in 3 s (a dictation's system route:
  the coordinator's `speechAnalyzerNotMade`, once per language a dictation), or when a pass in it (a message's, the
  stop's) finds no recognizer, fails or goes 5 s without progress having written nothing (one that wrote words before
  it stalled ran, so it heals nothing: `missAfterNoProgress`, deferred minor 2), every mark of the language goes, so
  does its asked-for install (`ChatInputDictationSpeechAnalyzer.nothingToInstallFailed`,
  `SpeechAnalyzerInstallMarks.unmark(language:miss:)`, host-tested), and so does its place among `installedLanguages`,
  so the live card's menu stops offering it (the review of fix pass 2, M3); a read of the installed languages already
  running leaves it out of what it lands with too, unless it was marked again (`unmarkCount`, `installedAfterRead`,
  deferred minor 1: before, such a read put it back in the menu until the next one). A later dictation then asks iOS again; a
  language with no mark is left alone. **After a definite failure, at most once per language a launch** (the review of
  fix pass 2, I2; `SpeechAnalyzerMiss.failed`: no model for it on the device, or its pass failed after it started;
  `SpeechAnalyzerInstallMarks.mark` answers false, host-tested): a later "nothing to install" answer for
  that language is logged ("its model didn't run after such an answer in this launch: not counted as installed") and
  marks nothing, and its install stays asked for, so later dictations and messages in it don't pay the failed make
  again. A pack language then goes to its pack; **one no pack writes (Polish, German, French) has no dictation until
  the app restarts**, and a message in it isn't transcribed (the bubble says so; never the server). **After a timeout it doesn't stick** (the review of fix
  pass 3, finding 1; the user, 2026-11-21: `.timedOut`, not made in 3 s or a pass 5 s without progress having written
  nothing), **nor when
  Apple's recognizer wasn't made for now** (the user, 2026-11-21: "Count as timeouts": the analyzer didn't start, no
  audio format, its model downloading; `.unavailableNow` refusals, `DictationFailure.unavailableNow` on the live
  route, `testASystemRecognizerNotMadeForNowIsReportedAsATimeout`): the next answer counts it again, since a model
  that runs can miss a limit or a start on a cold start (`testATimedOutLanguageIsMarkedAgainAtTheNextAnswer`,
  `testATimedOutHealCountsTheLanguageAgainAtTheNextAnswer`). A model that keeps timing out or not starting then costs
  a missed make every other dictation in it. Every SpeechAnalyzer path (the status check, the install, the live recognizer,
  the stop's pass, messages) uses the same transcriber configuration (`AnalyzerRecognizer.transcriber(locale:)`), so
  "installed" means one thing. The supported locales are also kept for the synchronous reads (`supportedIdentifiers`,
  warmed by `canDictate` and at launch with the debug switch on): before the first read ends, those reads answer as
  with the flag off; the installed labels likewise for the language menu (`installedLanguages`).
- **Time limits** (the review of "Force SpeechAnalyzer", I3; `DictationDeadline`, host-tested): every SpeechAnalyzer
  call but the stop's pass (which has its own, below) is given up on. The read at a dictation's start: 2 s
  (`ChatInputDictationSpeechAnalyzer.readTimeout`), then this dictation runs as with the flag off, logged ("what it
  serves wasn't read in 2.0 s"); a late answer is dropped. Making the live system route's recognizer: 3 s
  (`Configuration.systemMakeTimeout`), then as one that can't be made (below), so neither the recording nor the stop
  waits on it; one made late is cancelled. A message's read: 2 s (`MessageTranscriber.Configuration
  .analyzerReadTimeout`), then as with the flag off, and the job's cancel ends the wait at once. The stand-in's make
  (flag or not: its SpeechAnalyzer path is `AnalyzerRecognizer.make` too): 3 s (`Configuration.standInMakeTimeout`),
  after which it is given up on (taken as refused) only when something waits on it (the review of the flag's fix
  pass, M-a): the stop, or a pack whose download failed meanwhile (`deferredMakeFailure`, which waits for the
  stand-in's answer), which then ends the dictation as without a stand-in instead of never. With nothing waiting it
  stays asked for, and one that answers late writes, its language not refused; a stop or a failed pack after the
  limit gives up on it at once.
- **Routes** (`SpeechRouting.preferringSystem`, `prefersSystem`, host-tested): Apple's installed languages are system
  routes taken before any pack, even one that writes them. `startingRoute`: the first candidate a pack or Apple writes,
  Apple's when it takes it. `route(for:)`: Apple's first. `routeAmong`: each of Apple's languages at the floor alone
  (its recognizers write one) against each pack's share of the languages Apple doesn't take; a tie goes to Apple. The
  coordinator (`Configuration.speechAnalyzer`) routes every decision this way; every other language as without the flag.
- **Apple's model not installed** (`SpeechRouting.withSpeechAnalyzer`): when the starting candidate's or a sure
  language's decision (`other`'s fallback included; never `routeAmong`'s guess) would have gone to Apple had its model
  been installed, the coordinator reports it once (`speechAnalyzerModelWanted`) and the session asks iOS for it
  (`ChatInputDictationSpeechAnalyzer.requestInstall`): `AssetInventory.assetInstallationRequest(supporting:)` →
  `downloadAndInstall()`, in the locale `DictationStandInLocale.choose` picks among the supported ones (so the next
  dictation's installed lookup finds it). This dictation goes on as without the flag (tinyasr, downloading a pack if
  needed, with the stand-in as step 6 says); no switch when Apple's model lands mid-way (the languages are frozen); a
  language no pack writes gets no text this time (no route: "unavailable" as before, or the dictation stays where it
  is). **No reserve first:** Apple's AssetInventory docs say the request "automatically reserves those locales" and
  throws when that "would exceed `maximumReservedLocales`" (which "may vary between devices according to storage
  space"). **Installing a message's language never costs the person's dictation languages** (the review of "Force
  SpeechAnalyzer", I1; `SpeechAnalyzerGate`, host-tested): a message asks only when there is room (its locale reserved
  already, or fewer reserved than the maximum: `mayRequestInstall`) and never releases one. For a dictation, only when
  the request throws the reservation limit itself (`SFSpeechError.tooManyAssetLocalesAllocated`) with the reservations
  read full, one reserved locale of a language neither being installed nor the person's is released
  (`reservationToRelease`; the person's: `ChatInputDictationLanguages.userLanguages`, from the raw sources, the
  remembered language, the app's, the keyboards', the device's and the speech settings' enabled languages (with
  Auto-Detect on too: they stay stored; the review of the flag's fix pass, M-c), not capped or filtered, kept through a
  menu pick, with the candidates; "Unsubscribes from any assets that depended on the locale"; "the system will remove the assets at a
  later time") and the request is made once more; with none to release, nothing is installed. Any other error, or a
  failed download, releases nothing. The reservations a request made (`reservedLocales` before and after,
  `newReservations`) are recorded as this app's (`SpeechAnalyzerReservationRecord`, persisted); with the flag off at
  launch (the debug switch and the primary account's stored app config, as its context is made) they, and only they,
  are released (`releaseOurReservations`, the review's M4). A request that answers nil (nothing to install) makes the
  locale count as installed from the next dictation, until its recognizer or a pass in it is found not to run (above),
  and not again in that launch once it was. Asked once per language a launch while it is asked for or
  done; a failure lets it go, so a later dictation asks again. On any network: Apple's model downloads as the system
  does it, with no Wi-Fi gate of ours (unlike our packs' updates).
- **The recognizer:** `AnalyzerRecognizer` (the stand-in's) on a system route, with its word times from
  `audioTimeRange`; the coordinator's no-answer rule applies (it doesn't promise to answer). Its audio is converted and
  handed to the analyzer on a serial queue of its own, in order, its finish queued behind (the review's M2: a whole
  capture, a message or a switch's replay is never converted on the main queue), at `.userInitiated` (the review of
  the flag's fix pass, M-d: the person watches the live words). One that can't be made (no audio
  format, no start, not made in 3 s) drops that language from Apple's for the dictation and routes it again without
  Apple: at a switch its pack, or back to the route that worked; before any route has worked, the starting route, with
  its siblings when it writes the dictation's language (Russian sure while Apple's is made, then the limit: en-ru-uk
  [ru, en], `testAConfirmedLanguageTheStartingRouteWritesKeepsItsSiblings`), else the language's own route when the
  dictation is in it (confirmed, `other`'s too: a Russian keyboard's `other` while the English pack still downloads
  goes to en-ru-uk [ru], not [en], `testAConfirmedLanguageWhoseAppleRouteFailsFirstGoesToItsOwnRoute`; deferred minor
  3), and the starting route otherwise (a language not confirmed, or one with no route of its own); when that route's
  pack writes the language (ru on en-ru-uk [en, ru]) the language stays confirmed (the review's M1).
- **The stand-in** is never asked for a language Apple serves (its route is Apple's; nothing downloads); it stays for
  the rest, as step 6 says, its SpeechAnalyzer path still refusing a model that isn't installed.
- **The stop's pass on a system route:** SpeechAnalyzer over the whole capture
  (`ChatInputDictationSpeechAnalyzer.transcribe`), given up on after 5 s without progress (counted from the call, so a
  recognizer whose making never returns too; again once the audio is in, that is once the feed queue has handed it all
  over, and from each result), and cancellable; nil leaves the live text.
- **Candidates and the offer:** with the flag, a candidate SpeechAnalyzer supports stays (not only the packs'), and
  dictation is offered when the app's or a keyboard's language is one it supports
  (`ChatInputDictationLanguages.transcribedLanguages(speechAnalyzer:)`); `other`'s fallback may be one it supports.
  Apple's languages count only when the list has tinylid and the VAD (`offersLanguageChoice`, which every dictation
  needs; the panel's `canDictate && isAvailable` already kept the offer to that): an empty list writes nothing of
  Apple's (the review's M3). The live card's language menu lists a language only Apple writes only when its model was
  installed at the last read (`menuLanguages`, `installedLanguages`): a language picked there has no tinylid, so one
  not installed couldn't be written.
- **No permission prompt anywhere;** `SFSpeechRecognizer` is never a route.
- **Logs:** one line per recognizer made (one per dictation unless it switches): `route de: SpeechAnalyzer de_DE
  installed (forced)`, `route ru: SpeechAnalyzer ru installing; tinyasr en-ru-uk meanwhile (forced)`, `route uz: tinyasr
  uz (SpeechAnalyzer doesn't support uz; forced)`, `route en: tinyasr en-ru-uk (SpeechAnalyzer: flag off)`; and at
  the start what it serves.
- **Messages:** below.

## Voice and video messages (`MessageTranscriber`, guide §7.2)

The first 90 s cut to speech; tinylid on the first 30 s of it (waited for up to 30 s the first time); at least 0.5 s
of speech for a verdict. Sure at 0.60 → `route(for:)`, unsure → `routeAmong`, no verdict → the default route (the
starting route without siblings). tinyasr's whole-file mode in the route's languages, with the beam. The settings'
switch (On-Device Voice Transcription) decides (on by default without Premium, off with it); with it on, Transcribe
shows without Premium and spends no trial, and **the server is never used** (the user, 2026-11-24). A message the
device doesn't write (a language no pack writes, `other` included; a failed step or a missing model; no speech; over 5
minutes, `maximumDuration`) ends `.failed` (`MessageTranscriptionScheduler`): its reason is stored on the message
(`LocalTranscriptionFailure`, derived data "tinyasr.failure", with the transcription's error) and the bubble says it
("German can't be transcribed on this phone yet.", "No speech detected", "too long", "Couldn't transcribe this on your
phone."). Transcribe again retries; a later success clears the reason. With the switch off, Transcribe is the server's,
as before.

**With "Force SpeechAnalyzer"** (iOS 26+; `MessageTranscriber.decide`, host-tested; `MessageTranscriber.Analyzer` is
the app's, `ChatInputDictationSpeechAnalyzer.messageAnalyzer`): tinylid picks the language as above. What Apple serves
is read only after a sure verdict (a real language at 0.60), at most 2 s (`analyzerReadTimeout`; then as with the flag
off), the job's cancel ending the wait (the review of "Force SpeechAnalyzer", I3). A language tinylid
is sure of (0.60) whose Apple model is installed is transcribed by SpeechAnalyzer on the phone, even where a pack writes
it: the decoded 16 kHz samples fed to the same `AnalyzerRecognizer` the dictation uses, finished, its final text and
word times (`DictationTranscript.timedWords`, for the playback highlight) the message's; given up on after 5 s without
a result, and cancelled with the job. Apple writing nothing (not made, failed, empty, timed out) leaves the message to
the usual way (`Route.usual`: its pack; for a language no pack writes, a failure the bubble shows: a German message
Apple writes nothing for says German can't be transcribed on this phone). One SpeechAnalyzer supports without the model installed asks iOS for it
(`requestInstall`, only with room, never releasing a reservation) and goes the usual way. Unsure (`routeAmong`), no verdict
(the default route) and `other` on top go as without the flag and ask for nothing: Apple writes a message only in a
language tinylid is sure of. Per message the log says which (`SpeechAnalyzer (forced): ru installed → SpeechAnalyzer`,
`… not installed: asked; the usual way`, or `SpeechAnalyzer: flag off`). Speech Recognition refused, or below iOS 26:
as without the flag.

## Rules

- **On by default** (the user, 2026-11-20): the composer's dictation shows unless Speech to Text ▸ "Live Text While
  Recording" turns it off (`SpeechRecognitionSettings.liveText`, the user, 2026-11-24; it replaced Debug Settings ▸
  "Chat: voice dictation", `ExperimentalUISettings.chatDictation`, now gone; `ChatTextInputPanelDictation.isEnabled`,
  `ChatInputDictationFlagTests`). The killswitch still wins. Message transcription has its own switch, On-Device Voice
  Transcription.
- **Speech to Text** (Settings ▸ Data and Storage ▸ Speech to Text, the user's design of 2026-11-24, moved from
  Settings ▸ Language ▸ Speech Recognition; `submodules/TelegramUI/Components/Settings/SpeechToTextSettingsScreen`, a
  ComponentFlow form; its row carries a NEW badge and shows only where `isOfferedOnDevice`):
  - Live Text While Recording; On-Device Voice Transcription, whose footer's Learn More opens `SpeechToTextInfoScreen`
    (a sheet laid out as Cocoon's: on this phone, never sent anywhere, works offline).
  - **Languages, one checkmark list** (`SpeechRecognitionSettings.tappingLanguage`, `choosingAutoDetect`,
    `choosingVariant`; `SpeechRecognitionSettingsTests` in `ChatInputDictationTests`): Auto-Detect, or
    the checked languages. Under Auto-Detect a language's tap chooses it alone; further taps check or uncheck; the
    last unchecked goes back to Auto-Detect. A newly checked language downloads its model (on any network).
  - **Each row shows its model** (`SpeechModelRowState`, `SpeechModelRowTap`, `SpeechModelRowStateTests`): ↓ size;
    downloading ⏸ "10.6 MB / 31.9 MB" with a progress line along the row's bottom; paused ↓ with the bytes so far;
    "Downloaded", also while an older file of the line serves it. A download or a pause shows only on the row tapped
    (the user, 2026-11-24): the model's other languages (en-ru-uk's) show what their files say and turn "Downloaded"
    when it is in. The variant menu's check is at the trailing edge (`additionalLeftIcon`: this menu draws `icon` at
    the leading edge whatever `iconPosition` says). Checking a
    language downloads the line's newest file now, on any network, over an older one (`ensure(updatingOlder:)`). A tap
    on a running download pauses it (`SpeechModelRequest.pause`: the fetch stops unless a dictation or a message waits
    for it, even one a screen left earlier kept running; it keeps its partial data), a tap on a paused checked one
    resumes; a file that lands while paused shows "Downloaded". Downloads started here keep running when the screen
    closes (`release`). Delete All Models stops every download, kept ones and updates included, and fails the requests
    waiting for them (`SpeechModelLibrary.deleteAll`). Updates take only each line's newest record
    (`downloadUpdates`; the review of 2026-11-24: Uzbek's version 2 and 3 replaced each other, 33 MB a swap).
  - **Variants:** a language a pack writes in several codes (Uzbek: `uz-Latn`, `uz-Cyrl`, `uz-Latin-Russian`) opens a
    menu on its tap: the plain entry (the keyboard rule), then the variants, script-only ones first (Latin, Cyrillic),
    then the rest as "Mixed". The pick is stored (`SpeechRecognitionSettings.variants`) and wins over the keyboard rule
    in dictation and messages (`ChatInputDictationLanguages.preferredPackCodes`'s `chosen`). Under Auto-Detect a pick
    only stores the variant; with Auto-Detect off it also checks the language, and the variant already picked, picked
    again on a checked language, unchecks it.
  - Delete All Models, when anything is downloaded or downloading.
- **Labels and a pack's codes** (tinyasr 3, 2026-11-21): routes, candidates and tinylid speak labels ("uz"); a pack
  names its own codes, and the Uzbek pack has only its scripts (`uz-Latn`, `uz-Latin-Russian`, `uz-Cyrl`).
  `TinyASRStream` / `TinyASRFile` take labels and start tinyasr in the pack's codes (`TinyASRLanguageCodes`), with the
  person's preference where a label has several: Uzbek by keyboard, else Latin (the user, 2026-11-21;
  `ChatInputDictationLanguages.preferredPackCodes`, the dictation's current keyboard, else its first Uzbek one; a
  message's enabled keyboards, `MessageTranscriber.Configuration.preferredCodes`). Codes read back as labels (language
  events, `currentLanguage`, a file's `language`), and a server record listing codes reads as its labels
  (`SpeechModelRecord.labels`). Details: `third-party/tinyasr/CLAUDE.md`.
  - **A picked variant wins** (Speech to Text's menu, `SpeechRecognitionSettings.variants`) over the keyboard rule.
  - **The server lists the codes in lower case** ("uz-cyrl", "uz-latin-russian", "uz-latn"; seen 2026-11-24) where the
    pack names "uz-Cyrl": `TinyASRLanguageCodes.code` matches a preferred code whatever its case and returns the
    pack's spelling (`EngineValuesTests.testAPreferredCodeMatchesThePacksWhateverItsCase`).
  - **One record a line, the newest** (`SpeechModelCatalog.packs`): the server lists version 2's Uzbek record ("uz")
    beside version 3's, version 2 first, and `pack(for: "uz")` took version 2 until 2026-11-24 (dictation downloaded
    version 2 and Speech to Text saw no variants). An older downloaded file of the line still serves until the newest
    is in (`SpeechModelCatalogTests.testALineIsItsNewestRecord`).
- **A last word cut off mid-thought ends "..."** (tinyasr 3), in partials during a pause and in the final text when
  the recording stops before its last sentence seems finished; kept as is in dictation and messages (the user,
  2026-11-21: "Keep tinyasr's '...'").
- **Beam:** 4 with `dotprod`, 2 without (`DictationDeviceCapability.beamWidth`); iOS has no device tiering.
- **Threads:** the store loads every pack with the performance cores' count (`DictationDeviceCapability.tinyASRThreads`,
  2 on an iPhone). tinyasr splits its bigger steps into about four tasks a thread, which run on GCD at the caller's
  QoS, **at most that many of a step's at once** (`TinyASRParallelism.capped`; the review of the threads change, I1,
  the user's call of 2026-11-21: uncapped, 2 threads ran up to 11 tasks at once on the host,
  `testAtMostThreadsTasksRunAtOnce`). Per step: two sessions of a pack stepping at once (a stand-in's catch-up beside
  the live stream, a file pass) each run theirs. GCD still picks the cores, so one of the two may be an efficiency
  core; its worker then takes fewer tasks (they are taken one at a time). The app's models count nothing; tests ask
  for the counters (`countsTasks`). A file is written the same to the bit as on one thread; a live stream's partials
  depend on how long its re-decodes take on the wall clock, threads or not (`TinyASRClock`; tests use `.frozen`).
  Details and why GCD: `third-party/tinyasr/CLAUDE.md`. The recognizer's ready line and the message line log the
  count. On the host, capped at 6: file mode (the stop's pass, messages) about 1.45–1.5x, streaming (the live
  dictation) about 1.2x (`testTimings`, two runs). **On the iPhone Duo** (tinyasr `054bd19`, before version 3's busier streams; 2 performance cores, debug build, the
  benchmark below, 2 rounds, 2026-11-21): a 30 s file in 0.54 s on one thread, **0.34 s capped** (same CPU: 0.58 s
  against 0.54–0.73) and 0.31 s uncapped (CPU 0.92 s, 60% more); a 20 s live stream's 100 ms pushes: p50 about 1 ms
  and p95 about 21 ms in all three, max 170–192 ms on one thread, 136 ms capped, 121 ms and once 978 ms uncapped
  (pushes over 100 ms: 7, 5, 4–10). Capped is the default for that: nearly uncapped's speed at one thread's CPU, and
  no stall.
- **`dotprod` gate (provisional):** without it, tinyasr isn't offered at all (`supportsTinyASR`); the host's slow path
  was 2.5x the fast one (floats). Since tinyasr `054bd19` a phone without `dotprod` gets a plain-NEON integer kernel
  instead (`TINYASR_KERNEL=neon` on the host: about 1.4x `dotprod`, measured on a loaded Mac), so the gate may be too
  strict now. Re-measure on a pre-A13 phone.
- **Apple's recognizers write a pack language only as an on-device stand-in while that pack downloads** (never a
  route; voice and video message transcription doesn't use them), unless "Force SpeechAnalyzer" is on: then
  SpeechAnalyzer is the route of the languages whose Apple model is installed, in dictation and messages.
- `@languageid` constraint (the old ECAPA path's): released builds read only the channel's newest 10 posts for
  `LID.zip` / `LID_Legacy.zip`. Never delete those while such builds are in use.
- Both libraries abort the app on a panic. `ios_killswitch_disable_dictation` turns dictation and local
  transcription off.
- **The threads benchmark** (debug builds; `TinyASRBenchmark`, the review of the threads change): launched with
  `-tinyasr-benchmark`, the app waits for a pack writing Russian and Silero VAD on the device (dictate in Russian once
  first), then times one thread, GCD capped at the performance cores and GCD uncapped, alternating, 3 rounds: a file
  pass over `Documents/tinyasr-benchmark.wav` and a 20 s stream paced in real time (100 ms pushes: p50, p95, max,
  pushes over 100 ms), wall and process CPU time, the thermal state. On a phone: `xcrun devicectl device copy to
  --device <udid> --domain-type appDataContainer --domain-identifier ph.telegra.Telegraph --source <16 kHz mono 16-bit
  WAV> --destination Documents/tinyasr-benchmark.wav`, then `xcrun devicectl device process launch --console
  --terminate-existing --device <udid> ph.telegra.Telegraph -- -tinyasr-benchmark` and read the `TinyASRBenchmark`
  lines, which it writes to stdout itself (no `TG_LOG_TO_CONSOLE`: the app log would load the timed run; `dictationLog`
  is `NSLog`). About 4 minutes; keep the phone unlocked. The arms differ in their width and what the width costs (the
  capped arm's per-step cursor and its lock a task): no arm counts anything, and the uncapped arm is the body before
  the review less its one uncontended lock a step.
- Debug builds: `TG_DICTATION_REPLAY_CLIP` (a 16 kHz WAV played as the microphone) and `TG_DICTATION_CANDIDATES`
  (`de-DE,ru-RU`) through `SIMCTL_CHILD_` variables. The composer must not be the native editor (Debug Settings ▸
  "Input V3" off), where dictation is off by design.

## Tunables

The guide's values, in `DictationCoordinator.Configuration`, `MessageTranscriber.Configuration`, `SpeechTrim`,
`SpeechVerdict` and `SpeechRouting`.

## History: measurements before the guide (2026-11-10 to 2026-11-16)

These measured the rules the guide replaced (Silero VAD speech time, the 2 s / 4 s pick, the 0.9 message floor); the
tests that produced them (`CandidateAccuracyMeasurement`, `MessageRouteMeasurement`) are gone. Kept for tinylid v12's
accuracy, which still holds.

### tinylid v12, the server's (2026-11-16, FLEURS dev, up to 300 clips per language)

The model the server serves since the server-models work (`docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`):
15 languages and `other`, where v7 (the tables further down) had 125 and `nospeech`. Same measurements, same rules.

**Dictation** (`CandidateAccuracyMeasurement`, joined window, plain clips; 2 s pair accuracy, and at 2 s with share
≥ 0.75: coverage / errors):

| pair, language | 1 s | 2 s | 3 s | 2 s ≥ 0.75 | v7 2 s |
|---|---|---|---|---|---|
| en/ru, en | 99.3% | 100% | 100% | 100% / 0 | 99.7% |
| en/ru, ru | 98.3% | 99.7% | 100% | 99.3% / 1 | 99.7% |
| ru/uk, ru | 68.0% | **86.3%** | 93.7% | 91.3% / **23** | 95.0% |
| ru/uk, uk | 95.7% | 99.7% | 100% | 99.0% / 1 | 95.7% |
| en/es, en / es | 99.0% / 98.0% | 100% / 99.7% | 100% / 100% | 100% / 0, 99.3% / 0 | |
| ru/uz, ru / uz | 96.0% / 98.7% | 99.7% / 99.7% | 99.7% / 100% | 98.0% / 0, 99.3% / 0 | |
| en/fa, en / fa | 98.3% / 98.0% | 100% / 99.3% | 100% / 100% | 99.7% / 0, 98.7% / 1 | |
| en/km, en / km | 99.3% / 87.3% | 100% / 96.0% | 100% / 98.0% | 99.7% / 0, 94.7% / 9 | |

- **Russian among ru/uk is v12's weak spot:** 23 sure wrong first picks in 300 (v7: 8), heard as Ukrainian; the switch
  (≥ 0.9 on two checks) is what corrects them. Noise in the pauses makes it 36.
- **Pairs across two packs** (where a wrong pick costs a download) are 99%+ at 2 s, Khmer the exception (96.0%).
- **Unsupported stops at the 0.1 floor:** Russian 0.7% (en/ru and ru/uk), Ukrainian 0.3%, Uzbek 0.7%, English and
  Persian 0; under the 1% bar, so the floor stays. **Belarusian among en/ru now stops on only 22.3%** (v7: 95.7%):
  v12 has no Belarusian class and hears it as Ukrainian or Russian, which a dictation then writes.
- **Joined stays:** no spliced row is more than 2 points worse than continuous.

**Message route** (`MessageRouteMeasurement`; the share of clips routed local; pack languages: the lowest of the nine):

| rule | lowest pack language | be | ca | gl | de | tg | ps | ar | kk | ky | th | lo |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| floor 0.5 | 99.7% | 55.0% | 5.3% | 87.0% | 3.3% | 9.2% | 0 | 1.0% | 15.0% | 34.7% | 0.3% | 7.9% |
| floor 0.7 | 98.3% (ru) | 40.3% | 2.0% | 78.0% | 2.3% | 3.8% | 0 | 0 | 8.7% | 22.3% | 0 | 4.7% |
| floor 0.8 | 97.7% (ru) | 30.7% | 1.0% | 68.0% | 2.0% | 2.9% | 0 | 0 | 7.7% | 17.3% | 0 | 2.1% |
| **floor 0.9** | **90.0% (ru)**, km 96.7% | 16.7% | 0.7% | 52.3% | 0.3% | 1.2% | 0 | 0 | 3.7% | 9.7% | 0 | 1.0% |

Requiring the top class to be a pack language changes nothing from 0.5 up. Clips: 300 each, but tg 240, ps 217, ar 295,
lo 191 (their dev splits).

- **What the misses are written as** (at 0.5): Belarusian as uk 92 / ru 73, Galician as es 260, Kyrgyz as uz 104,
  Kazakh as uz 34 / ru 9, Tajik as fa 13, Lao as km 15, Catalan as es 14. v12 has a class for none of them.
- **No floor meets both bars**: Belarusian, Galician and Kyrgyz stay over 5% at any floor that keeps the pack languages
  at 90%. They are recorded misses (spec 2026-11-16, decision 12); the floor is chosen for the rest.
- **The floor is 0.9** (`MessageLanguageRule.default`, was 0.5): the least strict that holds Catalan, Tajik, Kazakh and
  Lao under 5% with every pack language at 90% or more. Russian is exactly at the bar (90.0%): one Russian message in
  ten goes to the server instead. 0.8 keeps Russian at 97.7% and lets Kazakh through on 7.7%.
- **Picked as another pack language** (at 0.5): 8 of 300 Russian clips, 1 of 300 Uzbek.

### tinylid on joined speech (2026-11-11, FLEURS dev, 300 clips per language)

`CandidateAccuracyMeasurement` (skipped unless `TINYLID_MEASURE_DIR` is set; its doc comment has the command). Speech
is found by Silero VAD with the dictation's rules (`DictationSpeechActivity`), and times are seconds of speech.

**The clips:** each is measured three ways:
- as it is (`plain`);
- with pauses of 1, 2, 3, 1… s spliced in after every 1.5 s, of zeros (`silence`);
- the same pauses, of pink noise at −35 dBFS (`noise`).

FLEURS is read speech with few pauses, so only the spliced clips tell the two windows apart:
- **joined:** the speech alone, end to end, which is what the dictation uses;
- **continuous:** the recording from the first speech to where that much speech has been heard.

**2 s pair accuracy (argmax among the pair), and at 2 s with share ≥ 0.75: coverage / errors:**

| clips | pair, language | joined | continuous | joined ≥ 0.75 | continuous ≥ 0.75 |
|---|---|---|---|---|---|
| plain | en/ru, en | 99.7% | 99.7% | 98.7% / 0 | 98.7% / 0 |
| plain | en/ru, ru | 99.7% | 99.7% | 99.3% / 1 | 99.3% / 1 |
| plain | ru/uk, ru | 95.0% | 95.0% | 93.3% / 8 | 93.3% / 8 |
| plain | ru/uk, uk | 95.7% | 95.3% | 92.0% / 6 | 92.0% / 5 |
| silence | en/ru, en | 99.7% | 99.7% | 99.3% / 0 | 99.3% / 0 |
| silence | en/ru, ru | 99.7% | 99.7% | 99.3% / 0 | 99.0% / 0 |
| silence | ru/uk, ru | 95.3% | 95.7% | 92.7% / 6 | 92.3% / 5 |
| silence | ru/uk, uk | 91.7% | 93.7% | 92.0% / 16 | 90.3% / 10 |
| noise | en/ru, en | 96.3% | 96.7% | 89.7% / 3 | 89.7% / 2 |
| noise | en/ru, ru | 99.7% | 100% | 99.3% / 1 | 99.0% / 0 |
| noise | ru/uk, ru | 96.7% | 98.0% | 94.0% / 3 | 97.0% / 2 |
| noise | ru/uk, uk | 85.7% | 82.0% | 84.7% / 28 | 80.7% / 31 |

At 1 s of speech, plain joined: en/ru 98.7% / 98.3%, ru/uk 82.7% / 83.7%. These matter for the pause pick.

**Unsupported-language stops at floor 0.1** (any check at 3, 5, 8 s of speech or all of it):

| clips, candidates | plain joined | plain continuous | silence joined | silence continuous | noise joined | noise continuous |
|---|---|---|---|---|---|---|
| ru, en/ru | 0 | 0 | 0 | 0.7% | 0 | 0.3% |
| ru, ru/uk | 0 | 0 | 0 | 0.7% | 0 | 0.3% |
| uk, ru/uk | 0 | 0 | 0 | 0 | 0.3% | 0 |
| en, en/ru | 0 | 0 | 0 | 0 | 0 | 0 |
| be, en/ru (a correct stop) | 95.7% | 94.3% | 94.3% | 89.3% | 89.3% | 88.0% |

**The decision (the spec's rule): joined stays.**
- **The rule:** joined goes only if a spliced row is more than 2 points worse at 2 s, or it stops more than 1% of
  Russian clips.
- **The worst row is exactly 2 points**, not more: silence, ru/uk, uk, 275 vs 281 of 300.
- **Joined never stopped a Russian clip** as unsupported; continuous did.
- **Joined is better on noise for Ukrainian** (+3.7 points).

**Against stage 1** (below, the −40 dBFS onset): 2 s of Russian among en/ru went from 95.7% to 99.7%, and 1 s from
87.3% to 98.3%. FLEURS recordings have background noise, which started the level onset early; ru/uk didn't move.

**Where noise costs accuracy:** in the noise-spliced clips, English among en/ru drops to about 96% in both windows. A
likely cause is that the VAD's hangover after speech runs into the noise and keeps some of it in the stretches.

### tinylid on the dictation's candidates (2026-11-10, FLEURS dev, 300 clips per language)

History: stage 1's measurement. Its onset detector (`DictationSpeechOnset`, −40 dBFS, 0.2 s lead-in) is gone, replaced
by Silero VAD (above). `exact = 0`.

Restricted to the pair (argmax), and at share ≥ 0.75 (the first-pick threshold): coverage, and errors among those:

| pair | clips | 1 s | 2 s | 3 s | 2 s at ≥ 0.75: coverage / errors |
|---|---|---|---|---|---|
| en/ru | en | 84.7% | 99.0% | 100% | 97.3% / 0 |
| en/ru | ru | 87.3% | 95.7% | 100% | 92.3% / 1 |
| ru/uk | ru | 81.0% | 95.0% | 97.0% | 91.3% / 8 |
| ru/uk | uk | 79.3% | 92.0% | 96.7% | 90.7% / 10 |

- en/ru is as good as the ECAPA model was from onset (2 s: 99.5% / 92.7% then).
- **ru/uk is the hard pair:** about 3% of 2 s first picks are wrong with confidence. That is what the mid-dictation
  switch is for (it needs share ≥ 0.9 on two checks in a row).

Russian, all 125 classes: the top class is `be` for 6.7% / 4.0% / 3.3% of clips at 1 / 2 / 3 s. Restricting to the
candidates fixes those for the pick.

**Unsupported-language stop** (served = tinyasr's six only, the worst case; a stop at any check at 3, 5, 8 s or the
whole clip):

| floor (candidates' combined probability below) | ru as en/ru | ru as ru/uk | uk as ru/uk | en as en/ru | be as en/ru |
|---|---|---|---|---|---|
| **0.1 (default)** | 0.3% | 0.3% | 0 | 0 | 94.3% (a correct stop) |
| 0.05 | 0.3% | 0.3% | 0 | 0 | 92.3% |
| 0.02 | 0.3% | 0 | 0 | 0 | 86.3% |
| 0.01 | 0 | 0 | 0 | 0 | 80.7% |

The default 0.1 stays: under 1% of Russian dictations would stop wrongly, while Belarusian speech stops.

### Message transcription: device or server (2026-11-11, FLEURS dev, 300 clips per language)

`MessageRouteMeasurement` (skipped unless `TINYLID_MEASURE_DIR` is set). A message is routed as `MessageTranscriber`
does: Silero VAD, then tinylid on the first 30 s of joined speech, then `MessageLanguageRule`. The table gives the share
of clips routed local.

The spec's bars (`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`, flow step 3):
- each of the six local on at least 90% of its clips;
- each neighbour or German local on at most 5%.

| rule | en | ru | uk | es | it | pt | be | ca | gl | de |
|---|---|---|---|---|---|---|---|---|---|---|
| floor 0.3 | 100% | 100% | 100% | 100% | 100% | 99.7% | 1.3% | 0 | 4.7% | 0.3% |
| floor 0.4 | 100% | 99.7% | 100% | 100% | 100% | 99.7% | 1.0% | 0 | 2.0% | 0 |
| **floor 0.5 (the default)** | 99.7% | 99.3% | 99.7% | 100% | 100% | 99.7% | 0.7% | 0 | 1.0% | 0 |
| floor 0.6 | 99.3% | 99.0% | 99.0% | 100% | 100% | 99.7% | 0.3% | 0 | 0.7% | 0 |
| floor 0.7 | 98.3% | 98.7% | 99.0% | 100% | 100% | 99.7% | 0.3% | 0 | 0.3% | 0 |

**The rule chosen:**
- **Requiring tinylid's overall top class to be one of the six** changes only floors 0.3 and 0.4; above that it adds
  nothing.
- **Every floor meets both bars, and the default stays at 0.5.** Galician is 1.0% there, with room under the 5% bar,
  while 0.3 sits at 4.7%. The spec's "when unsure, the server" decides it.

**Picked as another of the six:** among clips routed local at 0.5, **6 of 300 Russian clips** were taken for another
of the six (likely Ukrainian), 1 of 300 Ukrainian, none of the others. Such a message is written in the wrong
language, and nothing on the device corrects it. A margin between the top two of the six would be the lever; it isn't
in the spec's bars.

### In the app (iPhone 18 Pro simulator on an M5 Max, 2026-11-10)

English-then-Russian clip replayed as the microphone, candidates en/ru/ar:
- English picked at 2 s; en-ru-uk loaded in 69 ms; checks 26–171 ms (2–13 s windows).
- Switch to Russian at 12 s; the Russian recognizer got 12.1 s.
- Final text verbatim; tinyasr real-time factor 0.080.

In the frames, the English recognizer's gibberish for the Russian speech drops at the switch, the English opening stays
(the field never empties), and the Russian words type in with the dictation's text effect. A German clip went to
`SFSpeechRecognizer` (SpeechAnalyzer's de_DE model wasn't installed).

**With Silero VAD (2026-11-11, same simulator, live replays, candidates en/ru):**
- **4 s of pink noise at −30 dBFS, then `ru.wav`:** "speech from 4.13 s". Checked at 2.1 s of speech and picked ru;
  the recognizer was given 6.0 s, noise included. The final Russian text lacked one "и" that tinyasr dropped after the
  noise. Real-time factor 0.071.
- **`en-phrase.wav` ("Okay, on my way."), then 2.5 s of silence:** "pause after 1.4 s of speech" picked en. The words
  were in the field before Stop. Real-time factor 0.086.
- **Logs:** the live `log stream` once dropped a "speech from" line that `log show` had. Check with `log show` before
  suspecting the code.

**A language outside the candidates (decision 15; 2026-11-11, K3, live replays, candidates en/ru/ar):**
- **`pt.wav`:** English picked at 2.1 s, switched to Portuguese at 4.3 s (pt 0.88 overall, the candidates 0.01). The
  final text was verbatim; real-time factor 0.131.
- **`de.wav`:** switched to German at 3.2 s, the first check from 3 s, with the locale de-DE.
- **Apple's German failed on K3** that day, as a plain candidate too (de/ru): SpeechAnalyzer "no audio format", then
  `SFSpeechRecognizer` kLSRErrorDomain 300 ("Failed to create recognizer from …/com_apple_MobileAsset_UAF_Siri_Understanding/…/mini.json").
  That is the simulator's speech asset, not the dictation. After the switch, the English text the German recognizer
  never replaced stayed ("In Berlin cult."), the deferred minor below.

## Open items (branch `feature/tinyasr-dictation`; aligned with the guide 2026-11-17)

- **Merging is the user's call.**
- **Live captions in calls (guide §7.3):** a separate project, by the user's call.
- **Never run yet:** the real microphone path on a device; the SpeechAnalyzer path.
- **"Force SpeechAnalyzer" has never run on a device** (host tests with fakes for the routing, the coordinator and the
  message decision; the app build-verified only). Only a phone (iOS 26+, the Duo on 27) can show: what
  `DictationTranscriber.supportedLocales` / `installedLocales` and `AssetInventory.status` read there (on this Mac,
  macOS 27, the status read `.supported` for an en_US transcriber that transcribed; since the fix pass a locale whose
  install request answers nil, nothing to install, counts as installed from the next dictation, for the launch: on a
  phone, whether `.supported` with a nil request means a model that runs, and whether that request reserved the
  locale, which the before/after diff then records as ours; where it doesn't run, the mark heals at the first failed
  make, for the launch after a definite failure (the language then goes to its pack, or has no dictation when no pack
  writes it), until the next "nothing to install" answer after a timeout); whether the 2 s read and the 3 s make are
  enough on a
  cold start (a dictation that misses them runs without Apple, logged);
  whether `assetInstallationRequest` + `downloadAndInstall()` run in the background without UI, how long they take, and
  `maximumReservedLocales` and the reservation error (the release-and-retry path); `AnalyzerRecognizer` as the route
  from the first audio (its latency to the first words, word times from `audioTimeRange`, whether it answers the
  finish after silence within the no-answer timeout); a switch from tinyasr to Apple replaying the capture; the stop's
  pass and a message on SpeechAnalyzer (time over a 1–5 minute message, the 5 s no-progress timeout); the composer's
  offer and candidates for a German-only phone (the cache warmed before the first recording?); whether
  `DictationTranscriber` at Speech Recognition `.notDetermined` prompts by itself; how long the read of what
  SpeechAnalyzer serves takes at a dictation's start (it runs before tinylid and the VAD are asked for, so it adds to
  the time to the first words).
- **The stand-in has never run on a device** (nor on K3; host tests with fakes only): SpeechAnalyzer without the
  permission, both paths' word times (whether `SFSpeechRecognizer`'s partial results carry any), the locale fallback
  (`installedLocales`, the on-device `supportedLocales()`), the hand-over's crossfade in the card and the field
  (build-verified only) and how long the catch-up takes on a long capture. Two swaps within the crossfade's 0.22 s:
  the first one's snapshot is removed before the second is taken (fix pass 3, M4), but whether a snapshot taken
  without a screen update still shows the removed one, half faded, is unseen. Whether `DictationTranscriber` at
  `.notDetermined` shows a prompt by itself is unverified (check on a device whose speech permission was never asked).
- **Deferred from the stand-in's reviews:** "as many words" counted against the most words shown rather than the text
  shown now (M1); `resetText` clears the unsure-word dimming, now on more releases (M3); the locale tie-break (M5); a
  same-route confirmation during the catch-up (M6); test gaps: a switch or `cancel` during the catch-up, the session's
  `replacesText` forwarding (M7).
- **Measured on a phone** (the iPhone Duo, 2026-11-21, a debug build, tinyasr `054bd19`: version 3 re-decodes a stream more often, unmeasured): tinyasr at beam 4 writes a 30 s file at a
  real-time factor of 0.018 on one thread, 0.011 on two capped (Rules, "Threads"). **Not yet:** tinylid's ms per
  verdict; the replay time of a switch late in a long dictation (the whole capture is re-read); the benchmark's third
  round (the phone locked mid-run).
- **No FLEURS numbers for the guide's rules on iOS** (the energy trim and the bars); Android's are the guide's.
- **Deferred minors:** speech permission denied with mixed candidates; a switch target that fails before its first
  update; the no-answer timer has no total cap. From the review of
  "Force SpeechAnalyzer": with Auto-Detect off, the speech settings can't enable a language only Apple writes (the
  settings UI).
