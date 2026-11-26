# Dictation: a close language without a keyboard counts as the keyboard's (2026-11-26)

## Intent

The user, 2026-11-26: "If tinylid detects a language that belongs to a multi-language tinyasr model, then we should
filter its output by the languages that are included in the keyboard list. Example: for a bundle en/ru/uk tinylid
detected uk, but the user doesn't have the ukrainian keyboard installed. In this case we should recognize Russian."
Narrowed in the discussion to **close languages only** (the user's answer): Ukrainian speech from someone with a Russian
keyboard and no Ukrainian one is written in Russian; Spanish speech from someone with only an English keyboard is still
written in Spanish, though en-es-it-pt writes English.

## Today

With Auto-Detect, tinylid is restricted (`tinylid_restrict`) to the candidates (keyboard languages a model writes) and
every language any model writes (`SpeechRouting.identifiableLanguages`, the guide's §7.2). Ukrainian is in that list
because en-ru-uk writes it, so Ukrainian can win over Russian, and `route(for: "uk")` writes Ukrainian.

## Goals

- Under Auto-Detect in the composer's dictation, a language L that is not a keyboard language is left out of tinylid's
  list when one of the person's keyboard languages K is **close** to L (tinylid's own close-language groups) and **a
  model writing L also writes K** (the user's "belongs to a multi-language model"). tinylid then gives L's probability
  to K itself (`tinylid_restrict` folds a language onto its listed close one), so every later step (the live bar, the
  remembered language, `routeAmong`, the stop's pass) works on K's numbers unchanged.
- A remembered language that is folded this way counts as its keyboard language (a Ukrainian remembered before this
  change starts the next dictation in Russian, not Ukrainian).

## Non-goals

- Auto-Detect off (tinylid already chooses only among the checked languages), a picked language, voice and video
  messages (no keyboards), and Story captions: unchanged.
- Languages that share a model but aren't close (Spanish, Italian, Portuguese, Persian with English; German with
  French): unchanged, written in their own language.

## Anti-goals

- No language list of ours to keep in sync with tinylid's groups.
- No change to the tinylid submodule.

## Approaches

1. **Picked (the user, 2026-11-26).** Leave the close languages out of tinylid's list, asking tinylid which are close:
   restrict a vector holding all of L's probability to the keyboard languages on L's models; if it lands on one of
   them, L is close to it. The groups come from the model file, so a new model brings its own. A few restrict calls
   over 60 numbers a dictation.
2. A tinylid function returning a language's close group: cleaner, but a change in the tinylid repo and a submodule
   bump for the same result.
3. Keep tinylid's list and swap the language when routing (sure of uk → route ru): the numbers stay Ukrainian's, and
   the unsure route, the stop's pass and the remembered language each need the same swap.

## Constraints

- Keyboard languages: the session's keyboards and the keyboard up (all of them, not only the first 4 candidates), as
  tinylid labels; only those a model writes count (a fold onto a language no model writes would route nowhere).
- tinylid is loaded before the dictation begins (`ChatInputDictationSession.prepareLanguageChoice`), so the closeness
  check needs no wait.

## Left to the builder

- Where the pure rule lives (the engine, so the replay tests can use it) and how closeness is passed in (a function of
  the loaded model, so the rule is testable with a fake).
- Tests: the closeness check against the real model (uk among en, ru → ru; es among en → none; ms among id → id), the
  rule with a fake, and a replay of `Tests/Clips/uk.wav` with keyboards en, ru under Auto-Detect writing Russian.
- The engine's `CLAUDE.md` and the guide-alignment spec's notes.
