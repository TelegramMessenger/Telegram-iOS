# Aligning on-device speech with the guide of 2026-11-24

The guide `2026-11-24-speech-on-device-guide.md` (Telegram Android's integration guide, with Android's sources beside
it in the copy the user handed over, `~/Downloads/Telegram Desktop/speech-on-device/android/`) supersedes
`2026-11-17-speech-on-device-guide.md`, which the engine follows today (`2026-11-17-speech-guide-alignment-design.md`;
`ChatInputDictationEngine/CLAUDE.md`). The user asked on 2026-11-24 to "begin aligning with the new guide". This
document lists every difference, what we do about each, and the phases.

**The authority is the new guide**, except where the user decided otherwise. Their decisions of 2026-11-24 (asked
when the alignment started):

| Question | The user's answer |
|---|---|
| Apple's recognizer (the guide drops it) | **Keep only the stand-in** while a model downloads. No Apple fallback or route for a language no model has: "Force SpeechAnalyzer" and the unused `systemFallback` setting go. |
| Round videos (the guide: voice messages only) | **Keep them on the phone** (the no-server rule and the privacy sheet's promise). |
| The Speech to Text screen | **The user's design plus the guide's states:** Update, the variant in the row's name, Delete Local Transcriptions. The tapped-row progress and Delete All Models stay. |
| Uzbek's default variant | **The guide:** the user's pick, else the model's default (Latin); the keyboard no longer counts. |
| Missing models (asked 2026-11-24, answered 2026-11-25) | **Auto-download regardless** of the network and the auto-download preset ("No, we should auto-download regardless"): the 2026-11-18 rule stays; dictation is offered whenever supported. |
| Force SpeechAnalyzer (2026-11-25) | **Removed**, as read above ("Correct"). |
| Several languages per tinyasr session (2026-11-25, after a two-language stream was seen losing one language's text) | **"It is important that we pass only one language to tinyasr"**: every route has one language; another language of the same model is another route (a replay in it); with Auto-Detect off and several languages checked, tinylid chooses among them (restricted). The guide passes the candidates a model has together. |

Earlier user decisions that still stand where the guide differs: tapped-row download progress (2026-11-24); "Mixed"
for a variant that isn't a script; missing models download on use on any network (2026-11-18, confirmed 2026-11-25; the guide: only with the
auto-download preset on, else by an explicit action); dictation entered by locking a voice
recording, drag-to-dictate off (2026-11-18); a failure reason shown in the bubble (2026-11-24); tinyasr's "..." kept
(2026-11-21); `other` in dictation standing for the keyboard's language, then the system's (2026-11-18).

## Differences and what we do

### Libraries (§0, §1, §4–§6)

| Guide | Today | Action |
|---|---|---|
| tinyasr version 6: TZF4–6, per-language decoder vector, models without English, per-character units (Chinese), sentence ends from the model, `eou` at `finish` | version 3 (`5a2c076`) | Phase 1: bump to upstream `58acbfd` (version 6). The version sent to the server is `tinyasr_version()` already, so the list becomes version 6's (ar, id-ms, fr-de, uz). |
| tinylid 58 languages + `other`, `tinylid_restrict` | v12, 15 languages, no restrict | Phase 1: bump to `dc720ee`, bind `tinylid_restrict`. The model file is now `tinylid.bin.gz` upstream. |
| Threads: Apple: user-initiated QoS, `hw.perflevel0.physicalcpu` | `tinyasr_set_parallel_for` on GCD, performance cores, capped | Keep (the guide allows `dispatch_apply_f`; ours was measured). |
| `join` units and model sentence ends (`。？！`, `។`) | `join` honoured (Khmer); sentence splitting where? | Phase 1: check every place that splits sentences or joins words (captions, the live card's trim). |

### Models and files (§2, §3)

| Guide | Today | Action |
|---|---|---|
| `speech_to_text` app config: `enabled` (default), `premium`, `disabled`, unknown = disabled | not read | Phase 2: gate everything on it with the list (supported). |
| Supported vs usable (usable: a model downloaded or the auto-download preset on) | offered whenever supported | Keep: models auto-download regardless (the user, 2026-11-25). |
| Quality `2 × variants + 1 if subtags`; the model of a language is the best; superseded models dropped; unlisted downloaded models kept usable | newest record per line (`SpeechModelCatalog.packs`) | Phase 2: the guide's rule in `SpeechModelCatalog`, with its tests (old `uz` beside the new, `id` beside `id-ms`, `en-ru-uz`). |
| tinylid updates on any network, the list asked at most hourly when tinylid is about to be used | every update on Wi-Fi with auto-download on | Phase 2. |
| Update button for a skipped recognizer update (downloads on any network) | no such state | Phase 2 (the library's "update available"), Phase 5 (the row). |
| Stalled download given up after 2 min | 20 s (`stallTimeout`) | Phase 2: 2 min, as the guide. |
| File names with `+` | `<documentId>-<name>` | Keep: the document id already keeps names apart. |

### Variants (§3.2)

| Guide | Today | Action |
|---|---|---|
| The pick, else the model's default by CLDR likely subtags (`uz` → `uz-Latn`), else the first code, else the base | the pick, else the keyboard's script, else Latin | Phase 3 (the user's answer). The menu loses its plain entry (it would equal Latin); with no pick, Latin shows checked. |
| Names: langpack `Language` + subtags, else system names, else subtags joined | Locale names, else "%@ (Mixed)" | Phase 1: the guide's steps, with our own "Mixed" as step 1 for Uzbek's Latin-Russian (the user's menu); "Arabic (Egypt)", "Arabic (Levantine)". |

### Routing (§7)

| Guide | Today | Action |
|---|---|---|
| Candidates: the server's chat languages (switched off in Android), else the keyboards only | remembered, app, keyboards, device, phone country (four at most) | Phase 3: keyboards only, the one up first. `getTranscriptionLangs` not called, as Android. The remembered language starts the next dictation through `routeFor`. |
| Starting route: `1000 × quality + 10 × other candidates + 1 if downloaded`; no known candidate → the first downloaded model (else first listed), all its languages | first candidate's pack, downloaded first, then most candidates | Phase 3. |
| `tinylid_restrict` in dictation: candidates + every language `routeFor` finds a model for | no restriction | Phase 3. The `other` → keyboard → system rule stays for what restriction still leaves as `other`. **Departs since 2026-11-26** (the user): the keyboards' languages, the system language and the languages of models on the device only, less close languages folded onto a keyboard language (specs 2026-11-26-dictation-keyboard-languages-only, -close-keyboard-languages). |
| `routeAmong`: a not-downloaded model counts only for a candidate language; plus the current route's first language | check | Phase 3. |
| No system recognizer | "Force SpeechAnalyzer" makes Apple a route | Phase 3: remove the flag (Debug row, server key `ios_dictation_speech_analyzer`), `prefersSystem`, the message analyzer path, the unnamed-language rules, `systemFallback`. The stand-in stays. |

### Message transcription (§8.3)

| Guide | Today | Action |
|---|---|---|
| Voice messages only | voice and round videos | Keep (the user's answer). |
| Secret chats always local, never the server; hidden if local is impossible | the switch decides | Phase 4. |
| Starting route: the server's chat languages, never the keyboard's | the starting route without siblings, from candidates incl. keyboards | Phase 4: the first downloaded model (else first listed), as §7.1's "no known candidate". |
| Unknown language (`other` ≥ 60%, no model, `routeAmong` empty): "No words recognized.", not stored | the reason stored and shown | Phase 4: keep showing our reason, don't store it, so a later model retries. Other failures stay stored. |
| 300 MB of samples (about 82 min) | 5 min | Phase 4: measure the peak memory of a long message on a phone (decoded floats + tinyasr's copy) before raising. |
| A model that can't be had opens the speech settings | downloads on any network | Keep: auto-download regardless (the user, 2026-11-25). |
| Switching the setting closes open transcriptions made the other way | check | Phase 4. |
| Two stored values, Premium (off) and free (on) | one optional value | Phase 4: two values; an old explicit value seeds both. |
| Word highlight: the last word whose start passed, the player's real position | check | Phase 4. |

### Settings (§9)

Phase 5, in the user's design: the variant in the row's name with an arrow ("Uzbek (Latin) ›"); Update in place of the
checkmark for a skipped update; Delete Local Transcriptions; a language row is one accessibility element with actions
for Update and the variants. Delete All Models stays (always, not beta-only). The Learn More sheet could mention "about
30 MB per language" (its copy is the user's).

### Not in this alignment

Live captions in calls (§8.4; our caption UI is one mixed stream, the guide's is bubbles per sentence with avatar and
name: with the captions engine, a separate project by the user's earlier call), captions for video (§8.5), hold to
dictate where voice messages are forbidden, slide to "A" with live text off, Enhance (§8.1): new features, each its own
project.

## Phases

Each phase is its own commits, tests first, the engine suite and the touched iOS targets green, a fresh review.

1. **Libraries.** tinyasr `58acbfd`, tinylid `dc720ee`; `tinylid_restrict` bound and tested; test models from the
   new upstream files (tinylid gzipped); the engine suite green on version 6; `join` and sentence ends checked.
   **Moved in, because the bump brings them:** the fixed list of pack languages goes (it kept ar, id-ms and fr-de
   out); superseded models are dropped (from phase 2: the version 6 list has the old `id` beside `id-ms`, and
   Indonesian took the old one); and the variant rules (§3.2; from phase 3): the Arabic pack names `ar` and eleven dialects, which the old menu
   named eleven times "Arabic (Mixed)", and a picked dialect lost to the bare `ar`. Found on the way, not the bump's:
   a two-language stream (`en,ru`) sometimes loses one language's text on the wall clock, in version 3 as well
   (`third-party/tinyasr/CLAUDE.md`).
2. **Catalog and updates.** `speech_to_text` gate; unlisted downloaded models (also a downloaded file of a superseded
   record: kept by `prune`, which keeps every listed document, but never served, updated or pruned, and counted in
   the size until Delete All; the review of phase 1, finding 5); tinylid's update policy; skipped updates as a state;
   2 min stall.
   **Done 2026-11-25** (116e1d61d3, fixes 21de266078 and after). Deferred from the reviews (server layouts not seen):
   listed en, ru, uk packs beside an unlisted en-ru-uk on the device show ru as not downloaded although en-ru-uk
   writes it; the settle order among unlisted packs can drop a smaller one that nothing left supersedes; a withdrawn
   newer file serving a listed older one shows "Update available" for a downgrade. A ruling: when a likelier language
   has no model on the device, the stop keeps the live text even with the `other` fallback's language at the floor (a
   Portuguese phrase and Russian speech give the same scores' shape).
3. **Routing.** Keyboard-only candidates; the starting route's score; `tinylid_restrict` in dictation; Force
   SpeechAnalyzer and `systemFallback` removed; a downloaded model's own language list over its record's (§3.1: the
   Uzbek model writes English, which its record and its name "uz-v3" don't say, so English isn't routed to it since
   the review of phase 1; the library would keep each file's codes from its first load). Also from that review: a
   checked row whose file came bad `maxBadCopies` times this launch can't be unchecked from its own row (its tap
   fetches, which fails at once).
   **Force SpeechAnalyzer and `systemFallback`: removed 2026-11-25** (the Debug row, the server key, the gate,
   `prefersSystem`, the message analyzer path, the unnamed-language rules; the stand-in stays:
   `ChatInputDictationEngine/CLAUDE.md`). **Keyboard-only candidates: done 2026-11-25** (the app's, the device's and
   the phone country's languages dropped; the remembered language starts through `route(for:)`; no candidate a pack
   writes starts on the first downloaded pack, in its first language, one language per route; the starting route's
   score and a pack to download take the model of the language, the best for it, §3.3). Open: `tinylid_restrict`, the
   loaded file's own languages, the bad-copies row. **`tinylid_restrict` under Auto-Detect: done 2026-11-25** (the
   candidates and every language a pack writes, `SpeechRouting.identifiableLanguages`; a code tinylid has no class for
   doesn't undo it, `TinyLibrariesTests.testRestrictingIgnoresACodeTinylidDoesntKnow`). **A loaded file's own
   languages: done 2026-11-25** (for routing; the variants menu still reads the record's codes). **The bad-copies row:
   done 2026-11-25** (a checked row whose model the library gave up on this launch unchecks on tap,
   `SpeechModelLibrary.hasGivenUp`). Phase 3 is complete. Its review (2026-11-25) found a language a pack writes by its
   name or loaded file scored quality 0 (English always started on en-ru-uk), the no-candidate fallback running with no
   tinylid to correct it, and the remembered language missing from the live card's menu: fixed. Left for phase 5: the
   guide's §8.1 menu lists every language; ours lists the candidates, the remembered, heard and picked ones. Deferred
   from the fixes' re-review (minor): the no-fallback rule keys on the coordinator having an identifier, not on
   tinylid loading (a tinylid file that won't load lets a no-candidate dictation start on the first pack, uncorrected);
   the card's menu checks the first candidate, not the remembered language, before a route exists (tinylid and the VAD
   downloading again); `SpeechRouting`'s `qualities: [:]` default scores a record-only language 0 (both app callers
   pass `packQualities`).
4. **Message transcription.** Secret chats; the starting route; unknown language not stored; two stored values; the
   length limit after measuring; switching closes the other way's transcriptions; the highlight rule.
   **Done 2026-11-25:** two stored values (an old value seeds both); secret chats always local, Transcribe there only
   where the device can; no candidates for a message (first downloaded model; an unsure verdict takes downloaded models
   only), `other` on top under 0.60 unsure, `nospeech` the starting route; how a transcription was made kept on the
   message (a server request clears the device's mark, reason and word times), and one made the other way made anew
   when opened. A ruling: an open one isn't closed the moment the switch flips (each bubble keeps its own expanded
   state), only made anew when next opened. Another: an unknown language's failure stays stored, since a stored
   failure never blocks another try (Transcribe again starts a new job, which a model listed since then serves), which
   is what the guide's "so a later model can retry" asks; its reason keeps showing across launches. Checked: the word
   highlight is the guide's (the last word whose start passed, the player's real position, colour on the text's own
   ranges so right-to-left text is right); while scrubbing it shows plain text, not the scrub position (minor,
   deferred). **The length limit: 20 minutes** (2026-11-25; the user chose a Mac estimate over a phone measurement):
   the peak over the loaded model, measured on the Mac (`MessageMemoryMeasurementTests`), was 57 MB at 1 minute, 102 at
   5, 143 at 10, 212 at 20 (about 7 MB a minute: the samples and tinyasr's copy); the guide's 82 minutes would be
   about 650 MB, too much on a 3 GB phone. The decoder now sizes its buffer from the file (growing, it doubled).
   Its review (2026-11-25) found, and the fixes cover: expanding a transcription asked whether the server may
   transcribe (Premium's tooltip for a free user); the trial cooldown locked a secret chat's Transcribe; a secret
   chat's round video did nothing; a failed remake replaced the server's text; an unsure verdict with no model here
   named a language a listed model writes; Transcribe showed in a secret chat on a message over the limit. Deferred
   (minor): the switch flipped while a job runs and the message reopened in another bubble lets the job's partial text
   read as the server's (the job's mark is per job); a server text pushed by `updateTranscribedAudio` (another device)
   keeps the device's mark. The user, 2026-11-25: an unsure message with no model of it on the device isn't
   transcribed ("Follow the guide"; before, a keyboard candidate let it download); a sure one still downloads. The
   fixes' re-review: remakes follow the switch, not the device path's availability (a killswitch or the gate kept
   showing a free user Premium's offer at each open), a remake that failed isn't tried again this launch, and the
   server's question is asked only when nothing starts anyway: fixed. Deferred (minor): a button locked by the
   cooldown while the device's path was off isn't promoted to expanded when text arrives (pre-existing; a tap
   recovers it except in a switch-off-mid-job case); the failed-remake check reads the job's message as queued, so a
   remake that stored partial text before failing has already replaced the server's text.
5. **Settings.** Variant in the name, Update, Delete Local Transcriptions, accessibility.
   **2026-11-25: the designer's patch** (`dictation-settings-and-learn-more.patch`, cut from origin/master before
   512897ab53) laid over the screen, with the user's answers: the name "Dictation"; the first block (the red
   microphone, the text, Learn More); the designer's row (the variant's chevron, the arrow and pause sign, the size
   once downloaded, taps by where they land: the row selects, the name opens the variants, the state downloads or
   pauses, an update too: the guide's Update); the designer's Learn More sheet and its copy ("Private by Design");
   On-Device Voice Transcription kept (the designer dropped it); "Mixed" kept (not "Latin with Russian Words");
   `speech_to_text` read as a boolean or a number too (false or 0 hides everything; "true" read as disabled before).
   The patch's settings-model, catalog, variant and live-text parts were already in the tree, newer. Its review: the
   state's button shows only where it acts, VoiceOver gets a row's download, update, pause and variants as its
   actions, the first block's texts are anchored: fixed. The user, 2026-11-25: background updates of models already
   on the phone may download while `speech_to_text` is off, and the Learn More animation may run at full rate in Low
   Power Mode and with Reduce Motion ("That's ok"). Delete Local Transcriptions is a Debug Settings row (the user: "Add
   it to debug settings"; the guide's Android offers it in beta builds only, a tester's tool):
   `LocalMessageTranscription.deleteAllMadeOnDevice`, TelegramCore's `deleteLocallyMadeTranscriptions` (every chat of the
   list and the archive, voice and video messages carrying the device's marks; a server's transcription is never
   touched). Deferred (minor): Learn More's tap
   target is its text line. Phase 5 is complete.
