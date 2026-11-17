# SwiftMath (vendored, with local changes)

[SwiftMath](https://github.com/mgriebling/SwiftMath), added in `d574182374` (2026-04-27), apparently with local
additions already (`MTMathRenderer`, which upstream's README does not mention); there is no record of the upstream
commit it was taken at. It renders formulas (`InstantPageBlock.formula`, `RichText.formula`) for
`submodules/InstantPageUI` (`InstantPageMath.swift`), and the formula source is whatever a message's sender wrote.

The changes below are recorded since 2026-11-17; those made when it was added are not listed. Each names what changed,
why, and the test that pins it. Keep each one small, marked `Telegram change, VENDOR.md` in a comment where it is made.

Worth knowing before changing it: typesetting changes the list it typesets in place (`preprocessMathList` restyles
variables and fuses neighbouring ordinary atoms), so a site that typesets the same list twice draws wrong text and can
grow super-linearly (changes 4 and 9 fixed the two found). Every nesting level costs stack (change 3), and any loop over
a size taken from the input should be checked for being quadratic (changes 6 and 8).

## Changes

1. **`Character.utf32Char` no longer sums a character's scalars** (`MathRender/MTUnicode.swift`). It returned the sum
   of all the scalars' values of a grapheme cluster with checked `UInt32` addition, so one cluster of many combining
   marks (a letter and 4,679 U+E01EF) trapped in the parser, in every chat showing such a formula (issue #263). It now
   returns the scalar's value for a single-scalar character and `multiScalarUTF32Char` (`UInt32.max`) for any other.
   The parser's callers (`atom(forCharacter:)`, `skipSpaces`) only ask whether it is printable ASCII, which the old
   sum of a multi-scalar character never was (CR LF, sum 0x17, was skipped as a control character and still is), so
   parsing is unchanged. The Greek predicates no longer match by accident (`"a\u{350}"` summed to 0x3B1, alpha).
2. **`changeFont` keeps a character it cannot style** (`MathRender/MTTypesetter.swift`). A multi-scalar character is
   appended as it is, and a styled value that is no scalar falls back to the character instead of force-unwrapping.
   The parser puts no multi-scalar character in the variable and number atoms that `changeFont` restyles, but
   `isUpperEnglish` and friends compare `Character`s, so such a character (`"A\u{E01EF}"`) would pass them and then
   overflow in `styleStart + (utf32Char - "A")`.
3. **The parser refuses more than `MTMathListBuilder.maxNestingDepth` (64) nested levels**
   (`MathRender/MTMathListBuilder.swift`). Every nested group (braces, a command's argument, a sub- or superscript,
   `\left`…`\right`, an environment, `\over`) is parsed by a recursive call of `buildInternal(_:stopChar:)`, which
   now counts them in `depth` and fails the parse with `MTParseErrors.nestingTooDeep` past the limit; a failed parse
   is drawn as plain source text. The typesetter, `finalized` and the display tree follow the parsed structure, so the
   limit bounds them too. Before it, 200 nested braces (a 400-byte source) overflowed a 512 KiB stack in a debug
   build. A level costs up to ~11 KiB of stack at `-Onone` (`buildInternal` plus `atomForCommand`), so 64 levels can
   still take ~730 KiB: the app renders on a 4 MiB stack of its own (`instantPageMathRunOnRenderStack`). Each
   `\frac` and each braced script is two levels (the argument and its braces), so 32 of them nest.
4. **`makeLeftRight` typesets its inner list once** (`MathRender/MTTypesetter.swift`). It typeset it to measure the
   delimiters and again to place it, so each nested `\left`…`\right` (or `pmatrix`, which wraps one) doubled the
   work: 18 levels took 39 s in a debug build. Typesetting also changes the list in place (`preprocessMathList` turns
   variables into ordinary atoms and fuses neighbours), so the second pass fused again and `\left( ab \right)` was
   drawn `(abb)`; it is now `(ab)`. Formulas without `\left` lay out as before.
5. **A group that typesets to nil is laid out as an empty display** (`MTTypesetter.emptyDisplay()`, in
   `makeRadical`, `makeLeftRight`, `makeUnderline`, `makeOverline`, the limits of `addLimitsToDisplay` and a radical's
   degree in `MTAtomTokenizer.tokenizeRadical`). A list whose atoms all draw nothing (a style change such as
   `\displaystyle`, or a colour, whose content the tokenizing typesetter does not draw) typesets to nil, which those
   sites force-unwrapped (or, for limits, asserted against): `\sqrt{\color{red}{x}}` trapped. A whole formula that
   typesets to nil still does, so `MTMathRenderer.render` returns nil for it as before.
6. **A radical's degree is not finalized again** (`MTAtomTokenizer.tokenizeRadical`). The radical's own `finalized`
   finalized it, and finalizing copies the whole subtree, so a chain of 64 degrees around 15,000 characters took 8.5 s
   (debug) and as many copies of the content. Finalizing a finalized list changes nothing (display trees compared).
7. **`MTMathRenderer.render(…, maxPixelCount:, maxHeight:)`** (iOS) returns nil, before drawing, for a formula whose
   image would have more pixels or more points of height. Nothing else bounds its size: within 16 Ki characters, a
   `\text` or a matrix can be wide and tall enough for an image of hundreds of MB, and a narrow one ~233,000 pt tall.
8. **A delimiter's extender count is searched for, up to `maxExtenders`** (`MTTypesetter.constructGlyphWithParts`, the
   assembly itself now `assembleGlyphWithParts`). It built the whole assembly for 0, 1, 2, … extenders until one
   reached the height: quadratic in the height, so a `pmatrix` of 8,000 empty rows (16 KB) took 201 s (debug). Whether
   a count fits only changes from no to yes from 2 extenders on (while connectors are no longer than advances), so the
   counts below 2 are tried in turn and the rest by doubling and bisection: the count, and so the glyphs, are the ones
   counting found (display trees compared). At most 4,096 are used (~17,800 pt of parentheses at 19 pt, over 4 times
   the tallest formula the app draws, 4096 pt): 62 parentheses around such a matrix still took 6.6 s in a release build
   with 65,536, and counting up looped forever on a height no count reaches.
9. **An accent's scripts do not move onto an accent** (`MTTypesetter.movesScriptsToAccentee`, used where
   `makeAccent` checked `isSingleCharAccentee` and scripts). The scripts of an accent over a single character move
   onto the character, which is typeset again with them. An accent nested in an accent passed for a single character
   (its nucleus is its accent character), so the scripts moved down the chain and every level typeset all of it
   again, after the first pass had changed it in place: `\hat{\hat{ab}}^2` drew abb, and 21 accents around 16 KB
   took 6.6 s in a release build. Now the outer accent keeps them, as TeX does (its rule 12 is for a character); the
   only display that changes is such an accent with scripts, whose script is drawn at the same place (display trees
   compared).
10. **A table adds every row its count skipped** (`MTMathListBuilder.buildTable`). A `\\` read inside a group or
    an argument (`a \\ {b \\ c \\ d}`, `\begin{matrix}a^\\b\\c\end{matrix}`) still counts a row of the
    table around it, so the count could jump by two while one row was added, and the next cell indexed past the end:
    a 16-byte formula trapped in release builds (found by fuzzing). The rows skipped are now empty rows; a table whose
    count moved by one is built as before.
11. **No assert on a `}` while another stop character is pending** (`MTMathListBuilder.buildInternal`): `\sqrt[}]{x}`
    stopped debug builds, while release builds report the mismatched brace it is.
12. **Glyphs looked up by name are cached** (`MTGlyphNameCache`, in `MTFont.get(glyphWithName:)`, shared by a font's
    copies, locked since copies render on several threads). `CGFont`'s lookup by name is slow and every delimiter
    makes several: 16 KB of `\ket\bra\ket x` took 2 s in a release build (0.9 s after the changes above).

Grammar fuzzing (about 330,000 generated formulas and 400,000 mutations of them, parsed, typeset and drawn in `-Osize`
and `-Onone` builds of these sources) finds no trap or assert after change 10. `InstantPageMathFuzzTests` keeps a seeded
3,000-formula version of it, which finds change 10's trap without the change.

Tests: `//submodules/InstantPageUI:InstantPageUITests`. `InstantPageMathParsingTests`: how ordinary formulas parse,
recorded before change 1; the reported source, 4,678 and 4,679 marks; `changeFont`. `InstantPageMathNestingTests`: 64
and 65 levels of braces, `\sqrt`, `\left`, and of `\frac` and scripts at two levels each. `InstantPageMathTypesettingTests`
typesets with the app's font (`//submodules/TelegramUI:MathFontResources`): the deepest accepted formulas render from a
512 KiB thread through the render stack and use less than half of it, `\left` draws its content once and nests in
linear time. `InstantPageMathRenderingTests` renders through `instantPageMathAttachment` with that font installed in
`MTFontManager` (change 5's inputs, change 7's pixel and height limits, and hang guards for changes 6, 8, 9 and 12 and the longest
`\text`).
`InstantPageMathTypesettingTests` also pins change 9's drawn text, `InstantPageMathRenderingTests` changes 10 and 11, and that change 12's cache returns the font's glyphs and is shared
by copies (its speed only through the hang guard, which passes without it too). `InstantPageMath.swift` also refuses, before
SwiftMath sees it, a source over 16 Ki UTF-16 units or with a cluster of more than 32 scalars
(`InstantPageMathSourceGuardTests`).
