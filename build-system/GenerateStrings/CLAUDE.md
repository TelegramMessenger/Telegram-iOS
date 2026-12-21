# GenerateStrings

`GenerateStrings.py` turns `Telegram/Telegram-iOS/en.lproj/Localizable.strings` into `PresentationStrings` (an ObjC
class with one accessor per key, the `GeneratedPresentationStrings` genrule in `Telegram/BUILD`). The strings an
accessor reads come from the language pack (`primaryComponent`) and its base language (`secondaryComponent`, a custom
pack's), built by `dictFromLocalization` (`TelegramPresentationData`), and from the bundled English.

**A plural accessor's lookup order** (`getPluralized`, 2026-12-07):

1. the language's form for the count (`_0`, `_1`, `_2`, `_3_10`, `_many` or `_any` by `NumberPluralizationForm`),
   in the pack, then in its base language;
2. the general form, `_any`, in the pack, then in its base language: every plural entry of a pack has it
   (`dictFromLocalization` stores the server's `other` there and the other forms only when sent);
3. the bundled English: its form for the language's rule, then its form for English's rule;
4. the key itself with English's suffix.

Until 2026-12-07 the bundled English came before step 2, so a pack missing one form of a key it translates showed that
count in English: en.lproj lists forms beyond `_1` and `_any` for 155 of its 709 plural keys (all six for 142).
Russian's pack had every form its rules use for all 737 of its plural keys that day, so Russian never showed it.

**A plain key is never read by a plural accessor.** A key that became plural in the app while the translation platform
still has it as a plain string shows the bundled English in every language until the platform is updated (News'
`News.NewPostsCount`, which the pill works around itself: `newsPackPlainCountFormat`). Do not make the accessor fall
back to the plain key: some plain keys are other strings under the same name (`Passport.Scans` is "SCANS" in the packs).

**Tests**: `python3 -m unittest discover -s build-system/GenerateStrings/tests -v` generates from a small strings file,
compiles the generated `.m` on the Mac with a harness that includes it (the lookup functions are static) and reads plural
strings through it, in about a second. `PresentationStrings` cannot be built in an iOS test process (it asserts without
the app bundle's `PresentationStrings.data`); the harness gives it a bundle of its own.
