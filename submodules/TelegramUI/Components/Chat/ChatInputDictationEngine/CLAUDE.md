# ChatInputDictationEngine

The on-device speech engine: Swift over tinyasr (`third-party/tinyasr`) and tinylid (`third-party/tinylid`), and the
policy that runs them, for the composer's dictation and voice/video message transcription. Foundation only, so
everything here runs as a host test with the real models:
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests --test_output=errors`.

**Being aligned with the guide of 2026-11-24** (`docs/superpowers/specs/2026-11-24-speech-on-device-guide.md`, which
supersedes the one below): the differences, the user's decisions and the phases are in
`docs/superpowers/specs/2026-11-24-speech-guide-v2-alignment-design.md`; until a phase lands, this file describes what
the code does. **The authority was the integration guide**, `docs/superpowers/specs/2026-11-17-speech-on-device-guide.md` (Android's
numbers). `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md` lists where this client follows it and
the calls it makes; its "Reversed" table names every earlier decision (2026-11-10 to 2026-11-16 specs) the alignment
overturned. The app side is `ChatInputDictation` (`ChatInputDictationSession`, `ChatInputDictationModels`), the bubbles'
`ChatMessageLocalTranscription`, and Settings ▸ Data and Storage ▸ Transcription (`SpeechToTextSettingsScreen`, below).

## The models (from the server)

- **The list:** TelegramCore asks `messages.getTranscriptionModels` with `tinyasr_version()` (the app passes it,
  `setTranscriptionModelsClient`, at launch) on the guide's schedule (`transcriptionModelsNextRequest`): daily, hourly
  while the list is empty, at once after an app update or a version change, an hour after a failed request, and on
  request (the speech settings opening, a failed model download, and tinylid about to run when the list is an hour
  old: `ChatInputDictationModels.languageIdentifierWillRun`, `SpeechModelListCheck`, the guide of 2026-11-24, §2.3),
  never within a minute of the last request.
  Production accounts only: a test-DC account gets an empty list. The app follows a production account's list and
  fetcher (`ChatInputDictationModels.bind`). `SpeechModelCatalog` reads the records: `["tinylid"]`, `["silero-vad"]`,
  and packs writing the languages they list (English only en-ru-uk's). For routing a pack writes those and the
  languages its file's name spells (`SpeechRouting.languages(of:)`: "en-es-it-pt" and "en-fa"
  have English; "fr-de", "ar", "id-ms" and "uz-v3" don't). Until 2026-11-24 every pack was given English (the old
  guide's "English is in all of them"), which version 6's packs without English broke: a French keyboard with English
  routed English to fr-de, whose model can't write it (the review of phase 1, finding 1;
  `SpeechRoutingTests.testAPackWithoutEnglishIsNeverRoutedEnglish`). The Uzbek model writes English but its record and
  its name don't say so: until it has loaded once English isn't routed to it; after, its file's own list wins (the
  guide's §3.1, below). A language a pack writes by its name or its loaded file has its codes' quality (2 for a bare
  code), not 0 (`testALanguageAPackWritesByNameOrFileHasItsCodesQuality`).
- **The files:** `SpeechModelLibrary` downloads through the app's fetcher; a gzip file (`1f 8b`) is unzipped (CRC-32
  and length checked), any other stored as it came; files are `<documentId>-<name>` in `manifest.json`. A file the
  libraries can't load counts as missing (`fileDidNotLoad`): removed, downloaded again at its next use, at most twice a
  launch (`maxBadCopies`). A newer document of a line already here downloads in the background only on Wi-Fi with
  Wi-Fi auto-download on (`allowsUpdates`, `downloadUpdates`), **except tinylid's, on any network** (§2.3: an old file
  doesn't know the newer languages); the old file serves meanwhile, and the store loads the new file at its next load
  (packs are keyed by file). Of every line only its newest record updates (tinylid's and the VAD's too: two listed
  records of one line replaced each other's file). A background update that failed twice isn't started again that
  launch (`maxFailedUpdates`: tinylid's looped on cellular through failure, list refresh, update). A skipped update shows
  as "Update available · 33 MB" in Dictation (`SpeechModelRowState.updateAvailable`); a tap on it downloads the update
  (phase 5), and newly checking the language fetches the newest. The screen
  redraws when the files change (`SpeechModelLibrary.filesChanged`, `ChatInputDictationModels.filesChanged`). Missing files download on use, on any network (starting a dictation, tapping
  Transcribe, enabling a language in the settings; the user, 2026-11-25: "auto-download regardless"); nothing is
  prefetched. A download with no progress for 2 minutes fails (`defaultStallTimeout`; was 20 s).
- **Downloaded models the list no longer names stay usable** (§3.3), after the listed ones, unless superseded: the
  library hands them to the catalog (`SpeechModelCatalog(records:unlisted:)`) and `prune` keeps them. They never
  displace a listed one: the listed packs are settled first, and an unlisted one is added only when no listed pack has
  its line and the listed ones don't supersede it (a withdrawn Uzbek v3 doesn't hide a listed v2; an unlisted en-ru-uk
  doesn't drop listed en, ru, uk packs). The gate counts the list's own models only. `prune` deletes a
  superseded pack's file (it was kept, never used, updated or deleted); one whose line no list has any more stays, as an
  unlisted model; a file serving a listed line is kept whatever every account's `lines` say (they can lag); an older
  file of a listed line serves until the newest is in. For routing, "downloaded" is "a file serves it", the newest or
  an older one (`library.localURL(for:)`; `isDownloaded` is the newest only).
- **The gate** (§2.1): the `speech_to_text` app config key (`SpeechToTextGate`: `enabled`, absent too; `premium`;
  `disabled` or any other value) and a list with tinylid, the VAD and at least one tinyasr model
  (`SpeechModelCatalog.offersSpeech`). Closed: no dictation (`canDictate`), no local transcription
  (`LocalMessageTranscriptionGate`), no speech settings row (`isOfferedOnDevice`). No "usable" level apart from
  "supported": models auto-download regardless (the user, 2026-11-25).
- **Empty list:** no on-device speech: no dictation, no local transcription, no speech settings row.

## Speech, verdicts, routes (`SpeechTrim`, `SpeechVerdict`, `SpeechRouting`)

- **Speech is found by energy** (`SpeechTrim`): 30 ms frames, kept above the 10th-percentile energy + 12 dB (at least
  −55 dB), 7 frames of margin each side, joined. Its length is "speech seconds", every rule's clock. Steady sound has
  no quiet frames to set the percentile by, so nothing is kept: synthetic test speech needs gaps.
- **Verdicts** (`SpeechVerdict.judge`): the top class is sure at 0.85 (1–2 s), 0.75 (2–5 s), 0.60 (5–10 s), 0.50
  (10 s+), never under 1 s, never `other`/`nospeech`; leaving a confirmed language needs 0.80.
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
  - **Not remembered.** A sure `other` confirms the fallback for this dictation (or switches to it on another pack; a
    stand-in may write it), but it isn't reported (`languageConfirmed`), so neither the session's `confirmedLanguage`
    nor the composer's `recordDictationLanguage` keeps it: the guide remembers "the last language tinylid was sure of
    in the user's own speech". A real verdict of the same language later is reported then. The menu's check
    (`session.language`) does show it: it is the language being written.
  - **The stop still runs its last verdict** when the dictation's only confirmation is `other`'s (item 0 of the flag
    pass, the coordinator's call), as when nothing was confirmed: a short phrase heard as `other` at 1–2 s and stopped
    before the next check gets the verdict on all its speech. It moves only to a real language: sure at 0.60
    (`routeFor`; reported only as the next bullet says), or from `routeAmong` (not reported); never back to the
    fallback. A pass that moves the
    route drops `other`'s confirmation, so `language` (and the session's `completedLanguage`) reads the pass's. A real
    confirmation, even one an `other` guess replaced since, skips it as before. After a stand-in, a pass whose pack
    isn't on the device writes nothing and Apple's text stays.
  - **No switch bar of its own** (fix pass 3's ruling): a real language leaves an `other`-made confirmation at the
    usual bars, not 0.80, so a later check that hears a real language takes the dictation there as it would with no
    fallback. When the `other` confirmation replaced a real one, leaving it takes that real one's bar
    (`lastRealConfirmed`, the review of fix pass 3, M1): 0.80 for any language but that one. Leaving a language
    confirmed for real for the fallback still takes 0.80, and `other` standing for a language already confirmed for
    real leaves that confirmation (and its bar) as it was.
  - **A real language found at the stop is remembered once its route writes it**: sure at the stop's bar (0.60 over
    at least 1 s of speech), and the pass wrote or the route needed no pass. Until 2026-11-25 it also had to be sure
    at the live bar (`SpeechVerdict.bar(speechSeconds:)`: 0.75 for 2–5 s), so a short Russian dictation that flipped
    to Russian at the stop wasn't remembered and the next started in English again (the user: "My transcriptions
    flipped to Russian several times, yet the next one is still started in English"). The pass writing stays the
    condition (the review of "Force SpeechAnalyzer", ruling (c), remembered it even when the pass wrote nothing).
    Neither reported nor confirmed before the pass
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
    on to the next source. None written: `other` counts for nothing. Never with Auto-Detect off (tinylid restricted to the checked
    languages, since 2026-11-24, has no fallback) or a picked language (no tinylid), never in message transcription. The engine still supports system routes (its tests use them).
- **Routes** (`SpeechRoute`: a pack with **one language**, or a system language). **One language per tinyasr session
  or file** (the user, 2026-11-24/25: "It is important that we pass only one language to tinyasr"; a session in
  `en,ru` decoded each and kept the surest, and sometimes lost one language's text, in tinyasr 3 and 6 alike;
  `SpeechRoutingTests.testEveryRouteHasOneLanguage`). The guide passes a pack's candidates together; we don't.
  - **The remembered start** (the user, 2026-11-25: "use that as the first language until tinylid is sure, if the
    keyboard is not up"): with the keyboard down the language tinylid was last sure of starts the dictation; with it
    up the keyboard's language leads (`ChatInputDictationLanguages.candidates(keyboardIsUp:)`). On a remembered start
    only a sure verdict moves the dictation: tinylid's `other` stands for the remembered language (not the keyboard's
    fallback) and the stop's unsure verdict keeps it (`DictationCoordinator.isOnRememberedStart`;
    `testARememberedStartStaysUntilTinylidIsSure`). The language is saved as soon as tinylid is sure of it (the
    session's `languageConfirmed`), not only when the text is sent or kept: an English device's first keyboard no
    longer starts every Russian dictation after a cancelled one.
  - The starting route (`startingRoute(remembered:)`, the guide of 2026-11-24, §7.1): the remembered language (the
    last tinylid was sure of in the person's speech; no candidate) through `route(for:)` when a pack writes it; else
    the first candidate a pack writes, alone, on the pack the guide's score picks (`1000 × quality + 10 × other
    candidates + 1 if downloaded`, as an order: the best model of the language, `qualities` from
    `SpeechModelCatalog.packQualities`; then most candidates; then downloaded); else (no candidate any pack writes, a
    German keyboard alone) the first downloaded pack, else the first listed, in its first language, where tinylid takes
    it from there (until 2026-11-25: no route, "unavailable"), only when tinylid runs (`fallsBack`: the coordinator has
    an identifier; with a picked language or one checked, unavailable as before). Messages take it too, with no tinylid
    verdict (the guide's §8.3's starting route). No pack: no route. A pack to download for a language
    (`route(for:)`'s step 3, `routeAmong`'s last) is the model of it too, not the server's first that writes it
    (`testAPackToDownloadIsTheBestModelOfTheLanguage`).
  - **A loaded file's own languages win** over its record's and its name's (the guide's §3.1, since 2026-11-25): the
    store reports a pack's codes at each load (`DictationModelStore.loaded`), the library keeps them while the file is
    on the device (`SpeechModelLibrary.noteLanguages`, `fileLanguages(for:)`, in its manifest), and routing reads them
    (`SpeechRouting.fileLanguages`). So English, which the Uzbek model writes and its record ("uz") doesn't say, stays
    on it once it has loaded (`testALoadedFilesOwnLanguagesWinOverItsRecords`); before its first load, the record and
    the name still decide.
  - `route(for:)`: the current pack, a downloaded one, one to download if a candidate or sure; else the system
    recognizer if it takes the language.
  - `routeAmong`: the most likely language at 0.10+ that a pack can take, on its pack (the current one, else a
    downloaded one, else the model of the language; `testRouteAmongTakesTheMostLikelyLanguage`: the pack holding most of the
    share let es 0.30 beat ru 0.42). **A pack that isn't downloaded counts only for a candidate** (the guide's §7.3;
    `testRouteAmongCountsAModelNotDownloadedOnlyForACandidate`): an unsure verdict neither downloads a model for a
    language the person doesn't use (a voice message) nor picks one the stop's pass can't run (it doesn't download).
    So the 2026-11-18 Portuguese phrase after a Russian fallback gets its pass when en-es-it-pt is on the device, as
    in the app it always needed. With `keepingCurrent` (the coordinator: the language was confirmed, at the stop
    only `other`'s can be) the current language stays when the most likely one is on its own pack and it is within
    `keepCurrentMargin` (0.10) of it (`testTheCurrentLanguageIsKeptOnlyAgainstItsOwnPack`), so an
    unsure stop doesn't replace the live text with a pass in a language barely more likely
    (`testAnUnsureVerdictKeepsTheCurrentLanguage`, `DictationCoordinatorTests
    .testAnUnsureStopKeepsTheLanguageAnOtherConfirmationSwitchedTo`); an unconfirmed starting language isn't kept
    (`testAnUnsureStopDoesntKeepAnUnconfirmedStartingLanguage`). A language `other`'s fallback switched to that
    tinylid scores under the floor at the stop (`other` 0.62, en 0.22, ru 0.09) gives way to English: a choice, made
    in the review of the one-language change (keeping it would undo the user's "routeAmong first is fine" for pt).
  - **A likelier language with no model on the device keeps the live text** (the review of b71bb46562): `routeAmong`
    gives nothing when a language it may not take is likelier than everything the chosen pack writes at the floor
    (es 0.34 beside uk 0.33 + ru 0.25 still goes to en-ru-uk), and the stop's `other` fallback then doesn't run
    either (`SpeechRouting.writesAtFloor`: it runs only when no real language reaches the floor). A ruling (the
    re-review of 21de266078): also with the fallback's own language at the floor, since a Portuguese phrase (`other`
    0.66, pt 0.20, ru 0.10) and Russian speech (`other` 0.62, es 0.25, ru 0.12) give the same shape
    (`testTheFallbackDoesntRunWhenALikelierLanguageHasNoModelHere…`).
  - With Auto-Detect off the checked languages start with the person's own (the remembered one, the keyboard up, the
    other keyboards; `ChatInputDictationLanguages.enabledInOrder`, the guide's §7.1), since the first is where a
    dictation starts.
  - A route is another one when its pack or its language differs, so **a sure verdict for another language of the
    same pack switches** (ru heard on en-ru-uk [en]): the recognizer is replaced and the whole capture replayed in it,
    at the stop a file pass. A recording that changes language mid-way comes out in the last language confirmed (the
    en→ru clip's English opening, replayed in Russian, still came out in Latin letters).

## Dictation (`DictationCoordinator`, guide §7.1)

1. Recognition starts on the first audio, on the starting route; the whole capture is kept.
2. With Auto-Detect (an identifier), tinylid hears all the speech so far (30 s at most) at 1, 2, 5 and 10 s of speech
   and after each pause (1 s with no kept frame) that follows new speech. One verdict at a time. Restricted (the user,
   2026-11-26; the guide's §7.2, our rule from 2026-11-25 until then, listed every language a listed model writes) to
   the keyboards' languages (both of a two-language keyboard: it is two input modes, tagged `ml=1`, and
   `activeInputModes` lists both, checked on the iOS 27.0 simulator), the system language and the languages the models
   on the device write, each only when a pack writes it (`SpeechRouting.identifiableLanguages(keyboardLanguages:
   systemLanguage:)`; spec `docs/superpowers/specs/2026-11-26-dictation-keyboard-languages-only-design.md`;
   `dictationLanguageList` puts it together). A sure verdict is then always one of those, so a dictation downloads a
   model only for the person's languages (a language picked from the card's menu, and a voice message's transcription,
   still download theirs, and the latter's model then widens the list); a remembered language outside the list doesn't
   start a dictation; with no candidate the dictation starts in the list's first language. When the list would be empty
   (none of the person's languages has a model, none on the device) dictation isn't offered at all (the user,
   2026-11-26: "simply hide the dictation UI"; `ChatInputDictationLanguages.isOffered`, Telegram's own language
   counting as a keyboard since 2026-11-26, `dictationKeyboards`; `SpeechModelLibrary.hasDownloadedPack`, cached for the
   composer's layouts); the session still fails
   as unavailable then rather than run tinylid with an empty list, which `tinylid_restrict` reads as no limit. Speech in another language lands on its closest listed one (Ukrainian
   with only Russian counts as Russian), else on `other`, whose fallback then applies. Less, since 2026-11-26 (the user;
   close languages only): a language with no keyboard that tinylid
   counts as close to a keyboard language on a model writing both is left out (`SpeechRouting.closeFolds`,
   `TinyLIDModel.closeLanguage`: the model file's own groups), so Ukrainian speech with a Russian keyboard and no
   Ukrainian one is written in Russian, and a remembered Ukrainian starts in Russian; Spanish with an English keyboard
   stays Spanish (not close). Spec `docs/superpowers/specs/2026-11-26-dictation-close-keyboard-languages-design.md`. With Auto-Detect off
   and several languages checked, tinylid runs too, restricted to them (`TinyLIDIdentifier(store:restrictedTo:)`,
   `tinylid_restrict`; `ChatInputDictationLanguages.identification`): one language per session means something must
   choose among them. One language checked, or a language picked from the card: no tinylid.
3. A sure language on another route: the recognizer is replaced and the new one gets the whole capture in 320 ms
   pieces (its text grows); on the same route it is confirmed. A confirmed language leads the next dictation.
4. Stop: the recognizer finishes; with no language confirmed in the speech itself (none, or only `other`'s guess), one
   more verdict on all the speech (a real language at 0.60 after at least 1 s → `route(for:)`, reported once its route
   writes it; on a remembered start nothing else moves it; else `routeAmong`; else `other` at 0.60 with no real language at the floor
   → the fallback's route, unless `other` confirmed it already); another route → one full-context pass
   (`DictationFilePass`) whose text is the result.
5. tinyasr is waited for however long its backlog takes; any other recognizer (Apple's stand-in) is given up on after
   2.5 s without progress.
6. **A stand-in while the pack downloads** (the user's decisions, 2026-11-18; the ledger
   `.superpowers/sdd/designer-port/progress.md`, "Apple stand-in during a pack download"). The maker says the route's
   recognizer waits for its pack (`downloading`: nothing on the device serves it, `library.localURL(for:) == nil`).
   - **When:** once the language is known: no identifier (Auto-Detect off, a picked language) and a route of one
     language, or a sure verdict (a switch to the downloading pack, or one confirming the starting route while its pack
     still downloads; then the confirmed language). Auto-Detect off with several enabled languages has tinylid among
     them since 2026-11-24 (below), so it waits for a sure verdict as Auto-Detect does. Before a sure verdict nothing
     changes.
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
   - **Its make limit** (`Configuration.standInMakeTimeout`, 3 s; its SpeechAnalyzer path, `AnalyzerRecognizer.make`,
     doesn't promise to answer): at the limit it is given up on (taken as refused) only when something waits on it
     (the review of the flag's fix pass, M-a): the stop, which then waits for the pack, or a pack whose download failed
     meanwhile (`deferredMakeFailure`, which waits for the stand-in's answer), which then ends the dictation as
     without a stand-in instead of never. With nothing waiting it stays asked for, and one that answers late writes,
     its language not refused; a stop or a failed pack after the limit gives up on it at once.
   - **Apple's recognizer** (`AnalyzerRecognizer`, iOS 26+): its audio is converted and handed to the analyzer on a
     serial queue of its own (`feedQueue`, `.userInitiated`: the person watches the live words), in order, its finish
     queued behind, so the replay of the whole capture is never converted on the main queue; word times from
     `audioTimeRange`. The no-answer rule (step 5) applies.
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

The app: candidates are the keyboards' languages only, the one up first (`ChatInputDictationLanguages
.dictationCandidates`, four at most; the guide of 2026-11-24, §7.1: the app's, the device's and the phone number's
country's languages were candidates until 2026-11-25, and aren't necessarily spoken), with the remembered language
beside them (`remembered`, the coordinator's `Configuration.remembered`); none a pack writes still dictates with
tinylid, on the first downloaded pack; with Auto-Detect off, the
enabled languages, the person's own first, and tinylid among them when there are several (one alone: no tinylid; the
"Routes" above); a language picked from the live card's menu, alone and with no tinylid
(`identifiesLanguage: false`). **Dictation is on-device only** (the user's decisions, 2026-11-17 and 2026-11-18): the
session keeps only candidates a pack writes and routes with no system languages (`routing()`'s `systemLanguages: []`);
`transcribedLanguages` is the packs' languages (the speech settings' old `systemFallback` key is no longer read or
written). Apple's recognizers (`ChatInputDictationAppleRecognizers.swift`) are never a route, only the stand-in while a
pack downloads (step 6 above), and never send audio off the phone:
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

## Voice and video messages (`MessageTranscriber`, guide §7.2)

The first 90 s cut to speech; tinylid on the first 30 s of it (waited for up to 30 s the first time); at least 0.5 s
of speech for a verdict. Sure at 0.60 → `route(for:)`; `other` on top at 0.60 → an unknown language; otherwise unsure
→ `routeAmong` (`other` under the bar too, since 2026-11-25); no verdict or `nospeech` → the starting route. Someone
else's speech, so **no candidates** (the guide of 2026-11-24, §8.3; `MessageTranscriber.routing`): the starting route
is the first downloaded model, else the first listed, and an unsure verdict takes only downloaded models (§7.3).
tinyasr's whole-file mode in the route's one language, with the beam. The settings' switch (On-Device Voice
Transcription) decides, one value with Premium (off by default) and one without (on;
`SpeechRecognitionSettings.transcribesLocally`); with it on, Transcribe shows without Premium and spends no trial,
and **the server is never used** (the user, 2026-11-24). **A secret chat's are always on the device**, whatever the
switch, and Transcribe shows there only where the device can (`LocalMessageTranscription.isEnabled(context:peerId:)`;
before 2026-11-25 never). A message the
device doesn't write (a language no pack writes, `other` included; a failed step or a missing model; no speech; over 20
minutes, `maximumDuration`: the peak memory measured on the Mac, about 7 MB a minute over 55 MB,
`MessageMemoryMeasurementTests`) ends `.failed` (`MessageTranscriptionScheduler`): its reason is stored on the message
(`LocalTranscriptionFailure`, derived data "tinyasr.failure", with the transcription's error) and the bubble says it
("German can't be transcribed on this phone yet.", "No speech detected", "too long", "Couldn't transcribe this on your
phone."). Transcribe again retries; a later success clears the reason. With the switch off, Transcribe is the server's,
as before. **How a transcription was made is kept** (the guide's §8.3, since 2026-11-25): the device's path marks the
message at its first store or failure (derived data "tinyasr.local", `LocalTranscriptionMark`; one made before counts by
its word times or reason), and a server request clears the mark, the reason and the word times
(`LocalMessageTranscription.forgetOnDevice`), so neither shows on the server's text. **The server's text has word times
too** (layer 239, 2026-12-15): `messages.transcribeAudio`'s reply and `updateTranscribedAudio` bring positions in pairs,
the start and the end of a stretch of the text (offset, milliseconds; two stretches with no pause between them share
one), kept on the transcription attribute as sent and made timings when read
(`TranscriptionWordTimings(text:positions:)`), so playback highlights a server transcription as the device's. **A
stretch is a word only in short messages**: a 76 s one came as 14, the longest 134 characters over 17.5 s. A
longer stretch is cut into its words, which share its time by their lengths (an estimate: on a 76 s message measured
against tinyasr's times 0.2-0.5 s off on average, up to 3 s after a long pause inside a phrase), so one word at a time
is highlighted. One stored before has none. Seen on Whisper's replies: times a few hundred ms late on
quickly spoken words. The device's mark counts only with the transcription id 0, the device's
(`LocalMessageTranscription.isMadeOnDevice`): until 2026-12-15 clearing a message's last derived entry didn't stick
(`mergeMessageAttributes` put it back), so marks are left beside servers' transcriptions in databases. Opening a transcription made the
other way than the switch (or a secret chat) says now makes it anew that way (`LocalTranscriptionWay.remakes`: the
device's only for a message within the limit, where its path runs, and not again this launch after it failed; the
server's only when the switch itself was turned off, never because the device's path is merely unavailable, and only
where it is allowed, asked only then, since asking shows Premium's tooltip); a remake that fails leaves the other
way's finished text as it was (`failureReplaces`). Since 2026-12-14 a voice message's finished transcription shows at
once (`TranscriptionAtOnce`, specs 2026-12-14-voice-transcription-shown-at-once and
2026-12-15-voice-transcript-preview-and-word-tint): one longer than three lines as a faded preview with a "Show
transcript" pill, which opens it in place; the button, a chevron then, folds it a step a tap (whole, preview, away), and
its →A brings the whole text back. An in-chat search finds it by its words (TelegramCore's
`_internal_searchTranscribedVoiceMessages`) and highlights them, opening a text that hides them in the result it is at
(`ChatControllerInteraction.searchCurrentResultId`; another one growing beside it would push it away). Nothing that opens or
folds it makes it anew (round videos still are; so are voices in Debug Settings ▸ "Speech: Re-transcribe Every Time"). Debug Settings ▸ "Delete Local Transcriptions" removes every transcription the device made
(`LocalMessageTranscription.deleteAllMadeOnDevice`; TelegramCore's `deleteLocallyMadeTranscriptions` scans each chat's
voice and video messages for the device's marks). The device's path has no Premium, trial or cooldown: the trial cooldown never locks its Transcribe
(`LocalMessageTranscriptionGate.isLockedByTrialCooldown`), and a secret chat's round videos transcribe too
(`isTranscribable`: they are never in the cloud namespace). An unsure verdict with no model of it on the device is an
unknown language ("other"), never one a listed model writes by name. A ruling: one open while the switch flips isn't closed then (the bubbles keep
their expanded state each, unwatched), only made anew when next opened (a round video's; opening a voice message's never is
what makes it anew, above).

**Video captions** (`VideoCaptions`, the guide of 2026-11-24, §8.5) use the transcriber in two steps, `identify` (no route
without a verdict) and `recognize` (a piece in that route); `makeMessageTranscriber(downloads: false)` never downloads.
Being a message's transcriber, its verdict and its pieces' passes take the GPU where a message's do (below, "The
GPU"), with no load ahead.

## Call captions (`CallCaptionsEngine`, guide §8.4)

Live captions in group calls (design `docs/superpowers/specs/2026-12-07-group-call-captions-tinyasr-design.md`; the call
side and the bubbles: `submodules/TelegramCallsUI/CLAUDE.md`, "Group call captions"). UIKit-free and host-tested with the
real models (`Tests/CallCaptionsEngineTests.swift`, `Tests/CallCaptionRulesTests.swift`).

- **Input**: a drain the engine calls every 60 ms on its one worker queue, `[key: [Float]]` at 16 kHz: the call's tap
  (the speaker's audio SSRC, 0 for the user's microphone; `submodules/TgVoipWebrtc`, "Live captions: the audio tap"),
  clips in tests. **Output**: `[CallCaption]` (`id`, `key`, `finalized`, `volatile`, `isFinished`, `language`,
  `lastUpdate`) and a `Status` (`running`, `downloading`, `unavailable`), both on the main queue. A finished caption is
  dropped from the list 10 s after its last change (the app shows it 5).
- **One worker steps every stream in turn** (the guide's "one worker thread"), each step one piece of at most 320 ms:
  the call's recognition is at most one tinyasr step at a time, within tinyasr's thread cap (Rules, "Threads"). The
  engine drives `TinyASRStream`s itself, not `TinyASRRecognizer` (whose queue per instance would run four steps at
  once). tinylid answers on its own queue, **on the CPU** (the user, 2026-12-07: the GPU classifier is for messages).
- **Per speaker** (`CallCaptionGate`): a session opens on a drained chunk (about 60 ms) whose RMS reaches 400/32768
  (about −38 dBFS), starting with the 0.5 s before it, and closes after 6 s of silence (a speaker's language and
  rating stay for the rest of the call); **at most 4 at once** (`maximumSessions`), a
  fifth speaker waits for one to close. Until the phone measures the CPU (the guide's open item below), 4 stays.
  **Pauses are timed from a speaker's last voiced chunk** (Android's `LiveCaptions`, copied at the user's request of
  2026-12-08): every tick, by the engine's clock (`checkPause`), 6 s since their last chunk at the gate's RMS closes
  the session and 1.6 s may end the sentence (below). A speaker the drains stop bringing (a muted microphone, a channel
  the custom engine removed: the tap writes nothing for them) is silent by the same clock, with nothing pushed to their
  stream, as Android skips a muted microphone's audio (`testASpeakerWhoseAudioStopsIsFinishedAndClosed`,
  `testAMutedSpeakerGoesOnInTheSameSession`). This replaced counting silence in the drained audio and the zeros filled
  in for a missing speaker (the review of 2026-12-08, C2). A session with no stream (its pack never came) closes after
  6 s too.
- **Sentences** (`CallCaptionSentenceEnd`, as Android's `DictationAsr.Stream.handle` and `LiveCaptions.Speaker` decide
  them, since 2026-12-08): **a sentence ends only once none of its words is open, whole.** tinyasr's end of turn above
  0.5 ends it; one that comes while words are open waits for the first push with events that leaves none open (the
  words heard meanwhile join it). A pause past 1.6 s ends it once its words are settled and it reads something; past
  180 characters (UTF-16, trimmed) it ends at the first text with no open word. A session's close finishes the stream
  and the sentence as it reads, open words included. tinyasr leaves words open through continuous speech (inside it,
  it commits only up to a full stop the next sentence followed; everything only at an end of utterance, 0.48 s into a
  pause the head ends, or 3 s of silence; Android's tinyasr 7 the same), so **a caption runs on while someone talks
  without such a pause**, as Android's does. An end of turn heard 0.24 s into a pause that speech breaks before 0.48 s
  ends nothing then and waits (`ru-talk` at 46.0 and 60.9 s: tinyasr's partial grows on). Neither bubble has a line
  limit (ours is a `.generic` `MessageItemComponent`, measured at any height): `en-talk` splits at its first four
  ends of turn (25-41 characters) and is then one caption of 881 characters for the rest of it (about 50 s), `ru-talk` 786
  (`testATalkIsSplitIntoSentences` prints them). Until 2026-12-08 a sentence ended at its last settled word, its open
  words going to the next caption, and one past 180 characters was cut at a space (the Task 5 ruling).
- **Languages** (since 2026-12-10, the user: "language identification takes too much time, and is not remembered per
  user"): a speaker starts in the language rated theirs in this call; else in the one found for them before, by who
  they are (`Configuration.rememberedLanguage`; the app's `GroupCallCaptionLanguageMemory`, across sessions and calls);
  the user (key 0) else in their last dictation language; otherwise on **the call's route** (`callRoute`, Android's
  `DictationLanguages.collect` route): the first of the user's languages (`Configuration.startLanguages`: their last
  dictation language, their keyboards' with Telegram's, the system's) whose pack is on the device; with no pack on the
  device, the first of them a pack writes, which downloads (the server's first before); else the first pack on the
  device in its first language. Only the start follows the user's languages: routing has no candidates (someone else's
  speech, as a message's, `MessageTranscriber.routing`), so a verdict downloads only what it is sure of. Until
  2026-12-10 the call's route was the first downloaded pack's first language (the 2026-12-07 design's "no
  candidates"): every Russian speaker started on en-ru-uk in English and was replayed after tinylid's first sure
  verdict (`testSomeoneUnknownStartsInTheUsersLanguage`).
- **A language from before** is their rated language counting 6 s of sure speech
  (`CallCaptionLanguageRating.rememberedMilliseconds`): one misheard second doesn't move them (`ru-talk`'s first second
  reads uk 0.92, sure), two sure verdicts for another language do (1.5 s of sure speech;
  `testAWrongRememberedLanguageGivesWay`). It is asked for at a session's open and at its steps while tinylid has been
  sure of nothing for them (who a key is may be known only later: a stream already running then moves to it, its
  sentence replayed). What is kept (`Configuration.languageFound`): a language a pack writes that a sure verdict made
  their rated one, or confirmed.
- **What tinylid hears** (since 2026-12-10, as dictation, messages and Android's `speechOnly` do): the session's speech
  as `SpeechTrim` keeps it, its first 30 s, and the verdicts' bars count that speech (Android's `speechMs`). It checks
  at 1, 2, 5, 10 and 20 s of it, after an unsure verdict again after each 0.5 s of audio that brought more speech (in a
  pause it would hear what it heard), and never after 60 s of the session's audio, sure or not (Android keeps no more
  of a speech; the audio is let go then, or after a sure 20 s check) (`CallCaptionIdentificationSchedule`); the counts
  start again when a session opens. Thresholds are §6's (`SpeechVerdict`); `other` and the catch-alls never count as
  sure, and **neither does a language no pack writes** (since 2026-12-10, Android's `routeForCaptions` null: stay): it
  isn't rated and tinylid hears them again as after an unsure verdict. Before, it became their language: `pt.wav`,
  heard as sk 0.86 sure at 1.9 s, then waited for the 5 s check and needed 0.80 to leave sk; now pt 0.75 is sure at
  3.4 s (`testASureLanguageNoPackWritesIsIgnored`). Until then it heard the latest 30 s of the raw audio, pauses and noise included, and the bars counted the
  60 ms chunks loud enough to open a session: on `ru-talk` 10 s of speech where tinylid had heard 16.4 s
  (`testAVerdictCountsTheSpeechTinyLIDHeard`), so a quiet speaker's bars came late.
- **The rating** (`CallCaptionLanguageRating`): the milliseconds of the speaker's speech tinylid was sure are in their
  language, up to 30 s; another language takes over once it was heard for a quarter of that, with no sure verdict for
  the current one in between (which resets the rival), and starts with its own count. One misheard phrase never moves
  a speaker. A switch opens a stream on the new route, **replays the current sentence's audio** into it and clears the
  caption's text until the replay writes.
- **Packs** (its own `DictationModelStore(maximumPacks: 2)`): the call's route and one more stay loaded, the least
  recently asked for let go when a third loads (a stream still on it keeps its own reference until it ends, so for a
  while three can be in memory). Dictation and message transcription keep the shared store, so a message transcribed
  during a call evicts none of the captions' packs. **A pack not on the phone downloads** (on any network, the user,
  2026-11-25 and 2026-12-07: `prepare(.recognizer(pack))`, the speech library): the speaker stays on their route and
  moves to it **as soon as it lands** (`packArrived`, the review's I2), with their sentence replayed, if their rating
  still names its language; waiting for the next sure verdict left them in the wrong language once tinylid's checks
  were over (`testASpeakerMovesToTheirPackWhenItArrives`).
- **Asking for a model** (`ask(Need)`, one rule for tinylid and the packs, the review's I1 and I3): asked for once
  while its download runs; after a failure, again no sooner than 30 s later (`retrySeconds`), at the next moment it is
  needed (a step, a verdict, tinylid's next check). Before, a failed tinylid was asked for on every tick (15,422 asks
  in a test's 60 s). **tinylid and the call's starting pack are asked for at the start** (the first tick,
  `begin()`), before anyone speaks (the review's M13), not at the first speaker's speech; tinylid also whenever a check
  is due while it is missing (the check waits, its schedule unspent). The app's `makeEngine` keeps each download's
  request only until it completes (`Requests`), so a long call holds none it no longer needs.
- **The status** (derived in one place, `derivedStatus`, and published when something it reads changed, I4):
  `running` once any open speaker has a stream, or the starting pack is on the device; `downloading` while the starting
  pack downloads; otherwise `unavailable` (its download failed, or no pack to start on). Another speaker's download
  changes nothing (before, the first download made the status `downloading` and a stream starting made it `running`,
  whichever came last).
- **Logs** (`[Captions]` in the dictation log; counts, languages and timings, never text): started and stopped,
  sessions opened and closed, verdicts with their probability, switches, models asked for, come and not come. A
  session's close gives its **real-time factor** (the wall time of its stream's pushes and finish over the audio
  seconds it recognized: `speaker N closed after X s, real-time factor 0.123 (45.6 s recognized)`, or `nothing
  recognized`), the number the phone check of 4 sessions needs (I6). **The tap's counts** (`Configuration
  .tapStatistics`, the call's `captionAudioStatisticsSource()`: rings claimed, frames dropped for a busy lock or no
  rate, frames dropped for want of a ring; the call's totals, kept while the tap is off) every 10 s of the engine's
  clock and at stop.
- **The app's side** (`ChatInputDictation`, `ChatInputDictationCallCaptions`): `isOffered` (the speech gate,
  `ios_killswitch_disable_call_captions`, not broadcast mode, not a stream), `makeEngine` (the store, tinylid on it,
  the routing of downloaded packs, downloads through the library), `lastDictationLanguage`, each person's languages
  from before (`callCaptionLanguages`, `rememberCallCaptionLanguage`) and the user's
  (`ChatInputDictationLanguages.callCaptionStartLanguages`).
- **Open**: never run in a real call (names per speaker, the user's own speech, mute); the CPU of 4 sessions beside a
  call and the limit per device class, measured on the iPhone Duo.

## The GPU: tinyasr's encoder and tinylid

**tinylid on the GPU** (since 2026-12-03; design `docs/superpowers/specs/2026-12-03-tinylid-gpu-design.md`, plan
`docs/superpowers/plans/2026-12-03-tinylid-gpu.md`): a voice or video message's (and a story caption's) verdict is
classified on Metal 4 by `ChatInputDictationGPU`'s `TinyLIDGPUClassifier`, from the log-mel tinylid computes and hands
over (`tinylid_predict_with`, our patch `third-party/tinylid/patches/0001-host-classifier.patch`;
`TinyLIDModel.predict(_:exact:host:accept:)`). Only **clear-cut** answers are taken
(`MessageTranscriber.acceptsHostVerdict`: top ≥ `sureBar` + 0.02 and a lead of ≥ 0.04), anything else classified again
on the CPU from the same log-mel, so with the GPU's probabilities within 0.02 of the CPU's (0.0020 at most over 58
verdicts of the clips, `TinyLIDGPUGraphTests`) the route is the CPU's. The same switches as the encoder below
(`languageClassification(context:)` = `fileEncoder(context:)`'s answer), its classifier made per tinylid file
(`DictationModelStore.languageClassifierMaker` / `languageClassifier()`, at the tap by `loadAhead`, let go with tinylid,
which now reloads when its file changes), its build, wait bound, front rule and fallbacks those of the encoder; its
scratch lives only during a call (26.8 MB at 30 s). **A dictation's tinylid stays on the CPU** (the user, 2026-12-03:
"Messages only for now"). The verdict's line says which ran: `tinylid: N ms on S s of speech, gpu` or `…, cpu (<why>)`.
On the iPhone Duo (release, 2026-12-03, a 95 s Russian message): tinylid on 30 s of speech **33 ms on the GPU** against
401 ms on the CPU, the same verdict; tap → first words laid out 300 ms and whole text 660 ms warm (670 and 1030 before),
466 and 844 ms cold, where the classifier's build (258 ms from the tap, beside the decode) is still running when the
audio is ready.

**A message's cold start** (2026-12-04; nothing loaded before the tap, the goal "no preloaded models"): what runs at
the tap, in `MessageTranscriber.loadAhead` and `run`, so a 90 s message's critical path is the audio's decode → tinylid
→ tinyasr's pass, with nothing else waited for:
- **The GPU's parts at once, from their files** (`DictationModelStore.startHostBuilds`): the tinylid classifier and the
  starting pack's encoder need only the files, so their builds (a shader-cache miss compiles for ~250 ms) start at the
  tap, not after the models load; the models' first asks take them. The two builds share their pipelines
  (`GPUPipelines`: each kernel compiled once a process, the missing ones at once).
- **The pack beside tinylid** (`startLoading`): its load starts at the tap off the store's queue; the queue's next ask
  for that file takes it. The queue and the order of its completions are unchanged (a dictation behaves as before: two
  queues let a fast-fed replay's verdict overtake its starting recognizer). Only with no pack loaded or loading
  (`queueLoading`): at most one pack in memory.
- **The VAD beside tinylid** (`Configuration.speechAhead`; tinyasr patch `0005`): the speech (the VAD's
  probabilities) from the VAD's file as soon as the audio is decoded, which the pass takes
  (`TinyASRFile(models:speech:…)`) instead of running the VAD first, making its flags with the pack's own thresholds
  (tinyasr 9's TZF7: Arabic's are lower). The same words.
- **The encoder's weights expanded once a pass** (below, "The scratch"), **made while tinylid runs**: a message begins
  its pass on the starting pack's encoder (`hostEncoderMade`) as its audio arrives, and a busy period's `beginPass`
  prepares the scratch and the weights in the background; the file's own pass runs inside it.
- **The end-of-turn head reads its greedy search's LSTM state** (tinyasr patch `0006`) instead of running the LSTM over
  the text again: the checks of a 90 s note 116 → 101 ms.
On the MacBook Neo (A18 Pro: the CPU ~1.2x and the GPU 2–3x slower than the Duo's), fresh processes after 3 s idle,
the model files not in the page cache, first text / whole text, the same text, as the app runs (the weights not kept
expanded): a 90 s Russian note 308 / 780 → 234 / 693 ms, a 90 s English one 333 / 636 → 255 / 557. With them expanded
(`expandsWeights`): 236 / 656 and 247 / 517, `ru-talk` (66 s) 271 / 626 → 194 / 528, after an install (no shaders
cached) 456 / 925 → 334 / 754. **On the iPhone Duo** (release, through 2e1af3b995, the 95 s Russian message, Debug
"Speech: Re-transcribe Every Time"), first words / whole text laid out: cold after a relaunch 317 / 721 and 343 / 717 ms
(the day before: 373 / 733), warm 305 / 669; the audio 85–92 ms, tinylid 33–45 ms, the speech flags beside it (waited
2–11 ms), the pass 513–540 ms (the GPU's 16 calls 252 ms). Its profile: 281 s of audio encoded for 95 s (end-of-turn
checks 204 s, three pieces cut at the 25 s cap encoded again in full, 78 s), and each capped piece decoded on the scan
thread (~70 ms, before the scan after it and before the words before it go out). Now (tinyasr patch `0007`) the scan
thread only encodes a capped piece and the decode thread searches it beside the next scan, the same words: on the Neo
`ru-talk` 560 → 457 ms and `en-talk` 501 → 411 ms whole text; on the phone not measured yet. Measured with `ChatInputDictationGPU`'s `SpeechBenchmark` (`BENCH_COLD_ONLY`, a `.ogg` read at the
tap, a hash of the text, the peak footprint) over SSH. Tried and dropped (measured): other `matmul2d` tiles and
simdgroup counts (none faster on the A18 Pro than 32 x 32 with 4; the closest tie), the end-of-turn head's greedy
search on one thread (no change) or its joint rows computed ahead (slower), the Opus decode in parallel halves (not the
same samples: up to 0.007 apart for up to 10 s after the split, whatever the pre-roll). What is left on the Neo, ru 90 s:
the decode ~105 ms (58 ms in a process not idle before: the CPU's clock), tinylid ~59 ms, the pass ~490 ms (the GPU's
encodes ~305 ms over 131 s of audio, as end-of-turn checks encode growing windows; the head ~113 ms; fbank ~34 ms).
Encoding less of the audio again changes the words. Measured one way (2026-12-04, a tinyasr patch kept out of the
build: after a file's first piece, no end-of-turn check before 8, 10 or 12 s from the piece's first speech, so fewer
growing turns encoded and longer pieces): the whole text 23–52 ms sooner on average over six notes on the Neo but from
−205 to +116 ms by note, the first text later (up to +109 ms: a piece's words come out only after the next piece's
scan, which grows), and the English 2-minute files' WER 13.74% → 14.47% (8 s) / 14.56% (10 s) (Russian 7.61% →
7.40 / 7.56%, the TED talks 5.88% → 5.86 / 5.94%). Dropped.

**tinyasr's encoder on the GPU** (whole-file passes): tinyasr's full-context encoder on Metal 4 for whole-file passes (design
`docs/superpowers/specs/2026-12-02-tinyasr-gpu-encoder-integration-design.md`, plan
`docs/superpowers/plans/2026-12-02-tinyasr-gpu-encoder-integration.md`): `ChatInputDictationGPU`'s
`TinyASRGPUEncoder`, which tinyasr calls through our patch's host-encoder hook (`TinyASRHostEncoder`,
`TinyASRFile(…encoder:)`, `third-party/tinyasr/CLAUDE.md`). A call it can't run answers 0 and tinyasr encodes that
call on the CPU, so the words never depend on the GPU being there.
- **Where:** voice and video messages (`MessageTranscriber.Configuration.encoder`) and a dictation's pass at the stop
  (`DictationFilePass.run(encoder:)`, `ChatInputDictationSession.fileEncoder`, set where the session is made), each a
  `FilePassEncoder`: `.host`, or `.own(reason:)` (tinyasr's own, and why). **A live dictation never uses it** (the
  user, 2026-12-02): its stream stays on the CPU and shares the faster search only.
- **Who** (`ChatInputDictationModels.fileEncoder(context:)`): iOS/iPadOS 26 or later on a Metal 4 GPU
  (`TinyASRGPUSupport`; not a Mac Catalyst app, not an iOS app on a Mac, not the simulator, whose SDK has no Metal 4
  family: check it on a phone), the shaders in the app
  (`ChatInputDictationGPUShaders.bundle`, `TinyASRGPU.metallib`), no `ios_killswitch_disable_speech_gpu` (any value)
  in the account's app config, and Debug Settings ▸ "Speech: GPU" on (the default; `gpuEncoderEnabled`,
  UserDefaults). Off for any reason: the passes encode on the CPU as before. **Zipformer packs only**: tinyasr 9's
  Zapformer packs (`bg-sr-hr-bs-sl-mk`, `he`, `ja`, `kk-ky`, `ko`, `nl-sv-no-da-is-af`, `vi`) have another encoder,
  which tinyasr never hands to a host (its patch `0001`); the GPU's build is refused for them (`TZFTensors
  .isZapformer`; logged `gpu encoder: build failed, … a Zapformer pack`), and their passes log `gpu: 0 calls, …, build
  failed`.
- **Loading on first decode:** the store's `hostEncoderMaker` (set once in `ChatInputDictationModels.store`) makes a
  pack's encoder at its first pass that asks (`DictationModelStore.hostEncoder(for:)`, on the store's queue); it builds
  on a background queue meanwhile (the Linear weights stay the mapped pack's codes, read in place: 7.6 MB at rest on
  the Mac, built in ~10 ms there once the shaders are compiled for the GPU). A busy period's first call waits for the
  build up to 1 s (`waitBound`), then goes to the CPU; later calls don't wait. The encoder goes with the pack's models
  (`releaseLoadedModels`: 60 s idle, a memory warning; another pack; another file of it).
- **The scratch** (the call's working buffers) is made as a busy period's first pass begins, in the background
  (`prepareScratch`; a message begins its pass as its audio arrives, so it is ready by tinylid's verdict), or by its
  first call if that comes sooner, sized from the model's shapes for the longest call any running pass may make
  (`TinyASRFile.maxEncoderFrames`: 7.9 MB for a 2.6 s message, 95 MB for a 32 s call), and let go when the last pass
  ends (`scratchBytes` is 0 between passes). **It can hold the Linear weights expanded to fp16**
  (`TinyASRGPUEncoder.expandsWeights`), so calls read them instead of expanding each into the stage before its product
  (~3.3 ms a call on an A18 Pro: a 90 s message's whole text 25–34 ms sooner on the MacBook Neo; the same frames to the
  bit, `testWeightsExpandedForThePassWriteTheCodesFrames`), at ~105 MB more while a pass runs (a 90 s message's peak
  footprint 306 → ~410 MB), nothing at rest. **Off** (the user, 2026-12-04: the memory).
- **Only in front:** iOS refuses a background app's GPU work, so while the app isn't in front
  (`TinyASRGPUEncoder.isAppInFront`, kept from `applicationBindings.applicationInForeground` in `bind`) every call
  answers 0 without touching the GPU, and the scratch goes as the app leaves (a suspended app would keep up to
  ~95 MB until the pass ends); a command-buffer error (the app leaving mid-call) or an output that isn't finite (fp16
  activations out of range) sends that call to the CPU, logged, never sticky. Calls run one at a time; two passes at
  once share the encoder.
- **Its output:** tinyasr's float model to fp16's precision (cosine >= 0.9999 on every frame of every call against
  tinyasr's own float kernel, every pack: `ChatInputDictationGPUFloatTests`); against the app's CPU path (int8
  activations) the words differ in at most 1% (2 in 443 over the clips: a comma read as a full stop). The int8 path
  drifts from both on speech a pack doesn't write (0.979 at the end of a 26 s call of the Uzbek pack on Russian).
- **Measured** (the Mac, 2026-12-02, `ChatInputDictationGPU`'s `FileWERMeasurementTests` with its data, en-ru-uk,
  beam 4; WER CPU path / GPU path, each the spike's to the hundredth): FLEURS clips en 7.87 / 7.78%, ru 7.88 / 7.93%;
  FLEURS 2-minute files en 13.92 / 13.74%, ru 7.67 / 7.61%; 8 whole TED talks 5.89 / 5.88%. **On a phone the app's
  path is not measured yet** (the benchmark's GPU arm on the Duo: the plan's Task 10, step 3); the spike's standalone
  app measured a 1-minute Russian message in 240 ms warm and 443 ms the first of a launch on the Duo.
- **Timing it in the app:** Debug Settings ▸ "Speech: Re-transcribe Every Time"
  (`ChatInputDictationModels.retranscribesEveryTime`, off by default) makes every open of a voice or video message's
  transcription transcribe it anew on the device, ignoring the text stored on the message
  (`LocalTranscriptionWay.remakes`'s `forcedOnDevice`; never the server). The times are in the transcription's log
  lines (`real-time factor`, `first text in`, the GPU's `gpu: … ms`). A release build prints those lines (and
  dictation's) only while this switch is on, and only to stdout (`ChatInputDictationModels.releaseTimingLog`): launch it
  with `xcrun devicectl device process launch --console --terminate-existing --device <udid> ph.telegra.Telegraph`
  and read the `[Transcription]` lines, each stamped with the time of day; `first text stored N ms after the tap` and
  `final text stored N ms after the tap` are the times the person sees. **The bubble shows the remake as a first
  transcription:** the text stored before it is hidden (`ChatMessageInteractiveFileNode.hiddenTranscription`,
  `LocalTranscriptionWay.shownText`) until the remake's own text comes, partials included (`partialReplaces`'
  `showsAsNew`); shown, the old text appeared at once and the remake's landed unseen (the user, 2026-12-03: "I press
  the button and see the text in ~50ms tops"). Voice messages only: a round video's bubble shows the old text. A
  remake for any other reason (one made the other way than the switch says) keeps the finished text on screen and
  stores no partial text (`partialReplaces`: its first partial showed the opening words in place of the whole text for
  a moment, the user, 2026-12-03). A tap that starts a transcription over
  stored text decides whether it opens or closes by the state at the tap (`TranscriptionTapExpansion`): the start's
  layout opens it at once, and reading that as an open transcription closed it in the same tap (2026-12-03; remakes
  after a switch flip, stored errors and a pending text from another launch took the same path). **The bubble keeps
  its top while its transcription opens, grows and closes**, as a message widget's top anchor does (the user,
  2026-12-04): it grows downward, and at the chat's bottom upward until its top reaches the screen's top inset, then
  downward (the CoreList backend's `keepingEdge`). The tap's relayouts carry the edge as the request is made (both
  bubbles' `requestRelayoutKeepingTop`; a round video no longer scrolls to the message as its transcription opens or
  closes); the text arriving with an update of the chat's history carries it while the transcription is open and its
  text changes (`TranscriptionResize`, `ChatMessageItemView.resizeAnchor(updatingTo:)`), only in a transition that
  just updates rows (`ChatHistoryListViewUpdateItem.keepingEdges`: a message arriving below an open transcription at
  the chat's bottom must not land under the input panel).
- **Log:** the build (`gpu encoder built in … ms: … MB at rest, the file mapped`), and a line per pass in the
  message's or the stop's log: on the GPU `gpu: N calls, M on the CPU, … ms, scratch … MB, built in … ms` (when the
  pass ends, a cancelled one too: `TinyASRFile.encoderPassEnd`), else `file pass: tinyasr's encoder (<why>)`.
- **Phones on the CPU path pipeline too, within the threads' cap:** patch 0002's second and third threads (a
  piece's decode, the closing check) run alone, off the models' threads, so a file's steps keep to at most `threads`
  tasks at once (the user, 2026-11-21; `testAtMostThreadsTasksRunAtOnce`), plus that one thread. The review of
  2026-12-03 proposed putting them on the models' threads (13% faster on the Mac, up to 4 tasks at once on a 2-core
  phone); the user kept the cap. On the Mac's CPU path, 2 threads, `ru-talk`: pipelined 822-900 ms against 895-1165 ms
  one piece at a time. Not measured on a phone.
- **Whole-file passes changed with it, GPU or not** (patch `0003`): 25 s pieces, 6 s of overlap after a cut at the
  cap with a seam, the search's bonus 0.2. The goldens: `Tests/Goldens/<clip>.file25.txt`; under
  `TINYASR_FILE_LEGACY=1` a file is written as before (`<clip>.file.txt`).
- **Tests:** `//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:ChatInputDictationGPUTests` (shaders, the
  reader, the encoder in file passes: scratch, front, two passes, a slow or failed build) and
  `:ChatInputDictationGPUFloatTests` (`TINYASR_KERNEL=f32`), on the Mac's GPU; the engine's store and transcriber tests
  with a counting encoder. The benchmark (`-tinyasr-benchmark`) has an arm on the GPU encoder. tinylid's: the same
  target's `TinyLIDKernelTests`, `TinyLIDTensorsTests`, `TinyLIDGPUGraphTests` (every clip and prefix against the CPU),
  `TinyLIDGPUClassifierTests` (front, build, fallbacks), and the engine's `TinyLibrariesTests` / `MessageTranscriberTests` /
  `DictationModelStoreTests` with recording and counting classifiers.

## Rules

- **On by default** (the user, 2026-11-20): the composer's dictation shows unless Transcription ▸ "Transcribe While
  Recording" ("Live Text While Recording" until 2026-11-27) turns it off (`SpeechRecognitionSettings.liveText`, the
  user, 2026-11-24; it replaced Debug Settings ▸ "Chat: voice dictation", `ExperimentalUISettings.chatDictation`, now
  gone; `ChatTextInputPanelDictation.isEnabled`, `ChatInputDictationFlagTests`). The killswitch still wins. Message
  transcription has its own choice, Voice Message Transcription.
- **Transcription** (Settings ▸ Data and Storage ▸ Transcription, the design of 2026-11-27; "Dictation" from
  2026-11-25, "Speech to Text" before; the user's design of 2026-11-24 moved from Settings ▸ Language ▸ Speech
  Recognition; the designer's patch of 2026-11-25 laid over it, Figma "Speech to Text · iOS";
  `submodules/TelegramUI/Components/Settings/SpeechToTextSettingsScreen`, a ComponentFlow form;
  its row carries a NEW badge and shows only where `isOfferedOnDevice`: `speech_to_text` false, 0 or "disabled" hides
  it, dictation and the device's transcription; `SpeechToTextGate`):
  - The first block (`SpeechToTextFeaturesComponent`, the design of 2026-11-27): one icon line each for Dictation,
    Captions and 100% Private (the icons `Settings/Dictation/Feature*`, SVGs traced from the mockup), and Learn More,
    which opens `SpeechToTextInfoScreen` (the designer's sheet: speech bars run into the chat's recording blob,
    `ChatRecordingBlobView`, public for it, `VoiceBlobView` under its killswitch, break into dust round it and come out
    as text, `SpeechToTextAnimationComponent`; "Private by Design": Fully Private, Models by Telegram, Compact
    Languages; "Understood"). Then Transcribe While Recording; the languages ("Supported Languages"); Delete All
    Languages; and **Voice Message Transcription**, On Device or Cloud-based (the server's), in place of the On-Device
    Voice Transcription switch (`SpeechRecognitionSettings.choosingVoiceMessageTranscription`). Cloud-based needs
    Premium: without it the row has a lock and a tap shows privacy's "Premium Required" toast, whose Add opens Premium
    (`.voiceToText`). The rows show what transcription does (`transcribesLocally`, the gate's value), so a value stored
    off without Premium (the old switch could) shows Cloud-based checked, unlocked, until On Device is chosen. The
    footer under it is ours: the mockup's is hidden behind the toast.
  - **Languages, one checkmark list** (`SpeechRecognitionSettings.tappingLanguage`, `choosingAutoDetect`,
    `choosingVariant`; `SpeechRecognitionSettingsTests` in `ChatInputDictationTests`): Auto-Detect, or
    the checked languages. Under Auto-Detect a language's tap chooses it alone; further taps check or uncheck; the
    last unchecked goes back to Auto-Detect. A newly checked language downloads its model (on any network).
  - **Each row shows its model** (the designer's row; `SpeechModelRowState`, `SpeechModelRowTap`,
    `SpeechModelRowStateTests`): the name, with an up-down chevron where the language has variants; under it the
    designer's arrow and the size (not downloaded, paused with the bytes so far, or "Update available · 33 MB" for a
    skipped update), the pause sign and "10.6 MB / 31.9 MB" with a progress line along the row's foot while it
    downloads, the size alone once it is in. **A tap is by where it lands** (`SpeechModelRowTap.action(target:)`): the
    row checks or unchecks (the user's "the row tap selects", 2026-11-24); the name and chevron open the variants; the
    arrow or pause sign and the size download (an update too, on any network: the guide's Update), resume or pause, and
    do nothing where no download can start (the model downloads from another row, or the library gave up on it this
    launch); the state's button shows only where it acts (`SpeechModelRowTap.rowActions`). The row's title takes those
    touches (`ListActionItemComponent.titleIsInteractive`), only on its two buttons. VoiceOver reads a row as one
    element that checks it, with its download, update or pause and Choose Variant as the row's actions (its
    `contextOptions`; the review of phase 5). A download or a pause shows only on the row tapped (the user, 2026-11-24): the model's other languages
    (en-ru-uk's) show what their files say. The variant menu's check is at the trailing edge (`additionalLeftIcon`:
    this menu draws `icon` at the leading edge whatever `iconPosition` says). Checking a language downloads the line's
    newest file now, on any network, over an older one (`ensure(updatingOlder:)`, `downloadsAfterSelection`). A pause
    stops the fetch unless a dictation or a message waits for it (`SpeechModelRequest.pause`; it keeps its partial
    data). Downloads started here keep running when the screen closes (`release`). Delete All Languages stops every
    download, kept ones and updates included, and fails the requests waiting for them (`SpeechModelLibrary.deleteAll`).
    Updates take only each line's newest record (`downloadUpdates`; the review of 2026-11-24: Uzbek's version 2 and 3
    replaced each other, 33 MB a swap).
  - **Variants** (the guide of 2026-11-24, §3.2; the user: "Follow the guide"; `SpeechModelVariants`,
    `SpeechModelVariantsTests`): a language a pack writes in several codes (Uzbek: `uz-Latn`, `uz-Cyrl`,
    `uz-Latin-Russian`; Arabic: `ar` and eleven dialects) opens a menu on its tap: the model's default first, then the
    others by their names (the design of 2026-11-27: Arabic, then Algeria, Egypt, Gulf, Iraq, Levantine, Libya…;
    `SpeechModelVariants.menu`); no plain entry. Names: "Mixed" for Uzbek's Latin with
    Russian words (the user's), else the system's ("Uzbek (Cyrillic)", "Arabic (Egypt)"), else the subtags as written
    ("Arabic (Levantine)"). The row's name is the variant in use ("Uzbek (Latin)"). The pick is stored
    (`SpeechRecognitionSettings.variants`) and used in dictation and messages; under Auto-Detect a pick only stores it;
    with Auto-Detect off it also checks the language, and the variant in use picked again on a checked language
    unchecks it (`choosingVariant`'s `inUse`).
  - Delete All Languages ("Delete All Models" until 2026-11-27), when anything is downloaded or downloading (the
    mockup shows it always).
- **Labels and a pack's codes** (tinyasr 3, 2026-11-21): routes, candidates and tinylid speak labels ("uz"); a pack
  names its own codes, and the Uzbek pack has only its scripts (`uz-Latn`, `uz-Latin-Russian`, `uz-Cyrl`).
  `TinyASRStream` / `TinyASRFile` take labels and start tinyasr in the pack's codes (`TinyASRLanguageCodes.code`):
  where a label has several, the variant picked in Transcription (`SpeechRecognitionSettings.variants`, the
  dictation's and `MessageTranscriber.Configuration.preferredCodes`), else the model's default (`defaultCode`: the
  language's own code, "ar"; else its likely script by CLDR, "uz" → "uz-Latn", "sr" → "sr-Cyrl"; else the first). No
  keyboard counts (until 2026-11-24: Uzbek by keyboard, else Latin). Codes read back as labels (language events,
  `currentLanguage`, a file's `language`), and a server record listing codes reads as its labels
  (`SpeechModelRecord.labels`). Details: `third-party/tinyasr/CLAUDE.md`.
  - **Norwegian is "no"** (tinyasr 9, 2026-12-09): tinylid's class and the pack's codes (`no-Bokmål`, `no-Nynorsk`)
    read as "no", while a Norwegian keyboard or system language is Bokmål ("nb") or Nynorsk ("nn"), which
    `DictationLanguageLabel` reads as "no" too (`EngineValuesTests.testEveryNewPacksKeyboardIsItsLabel`); the model's
    default is Bokmål, Nynorsk a variant. Serbian in Latin is the pack's `sr_latn`, a variant of "sr".
  - **The server lists the codes in lower case** ("uz-cyrl", "uz-latin-russian", "uz-latn"; seen 2026-11-24) where the
    pack names "uz-Cyrl": `TinyASRLanguageCodes.code` matches a preferred code whatever its case and returns the
    pack's spelling (`EngineValuesTests.testAPreferredCodeMatchesThePacksWhateverItsCase`).
  - **One record a line, the newest** (`SpeechModelCatalog.packs`): the server lists version 2's Uzbek record ("uz")
    beside version 3's, version 2 first, and `pack(for: "uz")` took version 2 until 2026-11-24 (dictation downloaded
    version 2 and Speech to Text saw no variants). An older downloaded file of the line still serves until the newest
    is in (`SpeechModelCatalogTests.testALineIsItsNewestRecord`).
  - **Superseded models are dropped** (the guide of 2026-11-24, §3.3; `SpeechModelCatalog.quality`, `isSuperseded`):
    quality for a language is 2 × the model's codes for it, + 1 if any has subtags; a model goes when every one of its
    languages is offered at least as well elsewhere and one better, or when one other model holds all its languages and
    more, each at least as well (the version 6 list has the old `id` beside `id-ms`, `id` first). A language's model is
    the best one left, the first among equals (`pack(for:)`). Tests: `testAModelAnotherHoldsWithMoreIsDropped`,
    `testAModelOfferedBetterElsewhereIsDropped`.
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
  route; voice and video message transcription doesn't use them). The user removed "Force SpeechAnalyzer" (Apple's
  SpeechAnalyzer as the route of the languages whose model was installed, in dictation and messages; Debug Settings
  and the server's `ios_dictation_speech_analyzer`) on 2026-11-25, with the unused `systemFallback` setting: Apple's
  recognizers are only the stand-in (the alignment spec of 2026-11-24, its first table).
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
  (`de-DE,ru-RU`; a candidate that isn't a keyboard language is no longer in tinylid's list, so it can start a
  dictation but tinylid never confirms it) through `SIMCTL_CHILD_` variables. The composer must not be the native editor (Debug Settings ▸
  "Input V3" off), where dictation is off by design. `TG_DEBUG_VOICE_MESSAGES_FORBIDDEN=1` makes every user's chat one
  that doesn't accept voice messages, for the greyed mic's long press (a pinned recording whose text goes into the field;
  spec `docs/superpowers/specs/2026-11-26-dictation-in-voice-forbidden-chats-design.md`); with the replay clip it runs
  in Saved Messages on a simulator (axe for the long press: the mic has no tappable element there).
- Any build, a dictation from a phone: Debug Settings ▸ "Record Dictation Audio (Last 3)" keeps the full audio of the
  last 3 dictations into the text field (`ChatInputDictationAudioArchive`, the user, 2026-11-26), as `Tests/Clips` are
  (16 kHz mono 16-bit WAV: what the recognizer was handed, exactly), each with a note: what the session was given
  (candidates, keyboards, remembered language, settings), every line of its log with the audio heard by then, and how it
  ended. "Send Dictation Audio" zips them to a chat. A clip replays through `TG_DICTATION_REPLAY_CLIP` or a
  `DictationReplayTests` case. The live card's sessions of one recording (a language change, a resume after a pause)
  keep one slot, each session's WAV and note in it: a later session hears what the tap still keeps (the last 150 s, cut
  by a trim), not always all an earlier one heard. Off, nothing more is kept and what was kept stays, to be sent.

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

**A language outside the candidates (decision 15; 2026-11-11, Simulator C, live replays, candidates en/ru/ar):**
- **`pt.wav`:** English picked at 2.1 s, switched to Portuguese at 4.3 s (pt 0.88 overall, the candidates 0.01). The
  final text was verbatim; real-time factor 0.131.
- **`de.wav`:** switched to German at 3.2 s, the first check from 3 s, with the locale de-DE.
- **Apple's German failed on Simulator C** that day, as a plain candidate too (de/ru): SpeechAnalyzer "no audio format", then
  `SFSpeechRecognizer` kLSRErrorDomain 300 ("Failed to create recognizer from …/com_apple_MobileAsset_UAF_Siri_Understanding/…/mini.json").
  That is the simulator's speech asset, not the dictation. After the switch, the English text the German recognizer
  never replaced stayed ("In Berlin cult."), the deferred minor below.

## Open items (branch `feature/tinyasr-dictation`; aligned with the guide 2026-11-17)

- **Merging is the user's call.**
- **Live captions in calls:** "Call captions" above (2026-12-07); the phone check is open.
- **Never run yet:** the real microphone path on a device; the stand-in's SpeechAnalyzer path (below).
- **The stand-in has never run on a device** (nor on Simulator C; host tests with fakes only): SpeechAnalyzer without the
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
  update; the no-answer timer has no total cap.
