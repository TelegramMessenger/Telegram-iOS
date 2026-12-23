# Dictation hears only the person's languages (2026-11-26)

## Intent

The user, 2026-11-26: "limit speech recognition to the languages that are in the list of system keyboards (including
dual keyboards, like english+portuguese), or the system language", then "We need to limit this to explicitly downloaded
languages" (beyond those), and, as no flag is needed for that: once the limit is in, a dictation downloads a model only
for the person's own languages, so every model on the phone is one they downloaded or one for their languages.

## Today

With Auto-Detect, tinylid is restricted to the candidates (the keyboards' `primaryLanguage`s a model writes) and every
language any model the server lists writes (`SpeechRouting.identifiableLanguages`, the guide's §7.2); a sure verdict in
one of those downloads its model (`route(for:)`).

A two-language keyboard is two input modes, each tagged `ml=1` in the system's keyboard list (`AppleKeyboards`:
`en_US@sw=QWERTY;hw=Automatic;ml=1`, `pt_BR@sw=QWERTY;hw=Automatic;ml=1`), and `UITextInputMode.activeInputModes` lists
both (`en-US`, `pt-BR`): checked on the iOS 27.0 simulator with an English keyboard given Portuguese in Settings ▸
General ▸ Keyboard ▸ Keyboards ▸ English (US) ▸ Add Language. So the keyboard list dictation already reads has both
languages; `AppleKeyboards` isn't needed.

## Goals

- Under Auto-Detect (`ChatInputDictationLanguages.identification == .any`) in the composer's dictation, tinylid's list
  is, in this order and once each, only languages some model writes:
  1. the keyboards' languages: the keyboard up's and `UITextInputMode.activeInputModes`' `primaryLanguage`s (both
     languages of a two-language keyboard are there; emoji and dictation modes skipped:
     `ChatInputDictationLanguages.keyboardLanguages`);
  2. the system language (`Locale.preferredLanguages.first`);
  3. the languages written by models on the phone (the library's served files).
  The close-language fold (2026-11-26) then applies as before.
- The starting candidates are unchanged (they already come from the same keyboard list).
- A remembered language starts the next dictation only if it is in the list.

## Non-goals

- Auto-Detect off (the checked languages), a language picked from the card's menu, tinylid's `other` fallback, voice and
  video message transcription, Story captions: unchanged.
- No record of who downloaded a model.

## Anti-goals

- No private API (`UIKeyboardInputMode.multilingualLanguages` would be exact, but App Store review).

## Approaches

1. **Picked.** The keyboard list from `UITextInputMode` (it has both languages of a two-language keyboard; the
   `AppleKeyboards` preference was the plan until the simulator showed it unneeded); downloaded = every model on the
   phone.
2. The private `multilingualLanguages`: exact, but private API.
3. A flag for models downloaded in Settings ▸ Dictation: unneeded once the limit is in (the user, 2026-11-26).

## Known consequences

- A model writes several languages, so a downloaded model adds its others: a close one folds onto a keyboard language
  (Ukrainian onto Russian); others are heard (Spanish, Italian, Portuguese beside English when English's model is
  en-es-it-pt).
- Models earlier dictations downloaded for other languages stay in the list until deleted in Settings ▸ Dictation.
- A voice message's on-device transcription downloads its language's model (someone else's speech), which then widens
  the list (the review of 0e6f2ae4ad; left as it is: the model is on the phone).
- With no candidate the dictation starts in the list's first language; with an empty list (none of the person's
  languages has a model, nothing on the device) dictation isn't offered at all (the user, 2026-11-26: "simply hide the
  dictation UI").
- Telegram's own language counts as a keyboard (the user, 2026-11-26: "as if it were a keyboard"): after the keyboards
  (`ChatInputDictationLanguages.dictationKeyboards`), in offering, the candidates, tinylid's list and the folds.
- Speech in a language outside the list folds onto a close listed language, or counts as `other` (the keyboard's
  language): written in the wrong language.

## Left to the builder

- Where the list is built (the engine, testable with fakes) and its tests; the guide's §7.2 row in the alignment spec's
  differences table and the engine's `CLAUDE.md`.
