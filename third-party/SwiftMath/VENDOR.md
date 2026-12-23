# SwiftMath (vendored, with local changes)

[SwiftMath](https://github.com/mgriebling/SwiftMath) renders formulas (`InstantPageBlock.formula`, `RichText.formula`)
for `submodules/InstantPageUI` (`InstantPageMath.swift`), and the formula source is whatever a message's sender wrote.
It was added in `d574182374` with local additions already (`MTMathRenderer`, which upstream's README does not mention);
the upstream commit it was taken at is not recorded, and those first additions are not listed below.

Each change below names what changed, why, and the test that pins it. Keep each one small, marked
`Telegram change, VENDOR.md` in a comment where it is made.

Worth knowing before changing it: typesetting changes the list it typesets in place (`preprocessMathList` restyles
variables and fuses neighbouring ordinary atoms), so a site that typesets the same list twice draws wrong text and can
grow super-linearly (changes 4 and 9). Every nesting level costs stack (change 3), and any loop over a size taken from
the input should be checked for being quadratic (changes 6 and 8).

## Changes

1. **`Character.utf32Char` no longer sums a character's scalars** (`MathRender/MTUnicode.swift`). It returned the sum
   of all the scalars' values of a grapheme cluster with checked `UInt32` addition, so one cluster of thousands of
   combining marks overflowed it and trapped in the parser, in every chat showing such a formula. It now returns the
   scalar's value for a single-scalar character and `multiScalarUTF32Char` (`UInt32.max`) for any other. The parser's
   callers (`atom(forCharacter:)`, `skipSpaces`) only ask whether it is printable ASCII, which the old sum of a
   multi-scalar character never was (CR LF, sum 0x17, was skipped as a control character and still is), so parsing is
   unchanged. The Greek predicates no longer match by accident (`"a\u{350}"` summed to 0x3B1, alpha).
2. **`changeFont` keeps a character it cannot style** (`MathRender/MTTypesetter.swift`). A multi-scalar character is
   appended as it is, and a styled value that is no scalar falls back to the character instead of force-unwrapping.
   The parser puts no multi-scalar character in the variable and number atoms that `changeFont` restyles, but
   `isUpperEnglish` and friends compare `Character`s, so such a character (`"A\u{E01EF}"`) would pass them and then
   overflow in `styleStart + (utf32Char - "A")`.
3. **The parser refuses more than `MTMathListBuilder.maxNestingDepth` (16) nested levels**
   (`MathRender/MTMathListBuilder.swift`). Every nested group (braces, a command's argument, a sub- or superscript,
   `\left`…`\right`, an environment, `\over`) is parsed by a recursive call of `buildInternal(_:stopChar:)`, which
   counts them in `depth` and fails the parse with `MTParseErrors.nestingTooDeep` past the limit; a failed parse is
   drawn as plain source text. The typesetter, `finalized` and the display tree follow the parsed structure, so the
   limit bounds them too. A formula renders on the thread that lays its message out, a GCD worker with 512 KiB of
   stack, and a level costs up to ~11 KiB of it at `-Onone`: the deepest formula the parser takes uses at most
   ~190 KiB, under the 256 KiB `InstantPageMathTypesettingTests` allows it, half of the worker's stack. Each `\frac`
   and each braced script is two levels (the argument and its braces), so 8 of them nest.
4. **`makeLeftRight` typesets its inner list once** (`MathRender/MTTypesetter.swift`). Typesetting it to measure the
   delimiters and again to place it doubled the work for each nested `\left`…`\right` (or `pmatrix`, which wraps
   one). Typesetting also changes the list in place (`preprocessMathList` turns variables into ordinary atoms and
   fuses neighbours), so a second pass fuses again: `\left( ab \right)` is drawn `(ab)`, not `(abb)`. Formulas
   without `\left` lay out as they would without the change.
5. **A group that typesets to nil is laid out as an empty display** (`MTTypesetter.emptyDisplay()`, in
   `makeRadical`, `makeLeftRight`, `makeUnderline`, `makeOverline`, the limits of `addLimitsToDisplay` and a radical's
   degree in `MTAtomTokenizer.tokenizeRadical`). A list whose atoms all draw nothing (a style change such as
   `\displaystyle`, or a colour, whose content the tokenizing typesetter does not draw) typesets to nil, which those
   sites force-unwrapped (or, for limits, asserted against): `\sqrt{\color{red}{x}}` trapped. A whole formula that
   typesets to nil still does, so `MTMathRenderer.render` returns nil for it.
6. **A radical's degree is not finalized again** (`MTAtomTokenizer.tokenizeRadical`). The radical's own `finalized`
   finalizes it, and finalizing copies the whole subtree, so finalizing it again at every level made a chain of
   degrees cost the square of its depth in copies of its content. Finalizing a finalized list changes nothing
   (display trees compared).
7. **`MTMathRenderer.render(…, maxPixelCount:, maxHeight:)`** (iOS) returns nil, before drawing, for a formula whose
   image would have more pixels or more points of height. Nothing else bounds its size: within 16 Ki characters, a
   `\text` or a matrix can be wide and tall enough for an image of hundreds of MB, and a narrow one hundreds of
   thousands of points tall.
8. **A delimiter's extender count is searched for, up to `maxExtenders`** (`MTTypesetter.constructGlyphWithParts`, the
   assembly itself in `assembleGlyphWithParts`). Building the whole assembly for 0, 1, 2, … extenders until one
   reaches the height is quadratic in the height, and loops forever on a height no count reaches. Whether a count fits
   only changes from no to yes from 2 extenders on (while connectors are no longer than advances), so the counts below
   2 are tried in turn and the rest by doubling and bisection: the count, and so the glyphs, are the ones counting
   finds (display trees compared). At most 4,096 are used (~17,800 pt of parentheses at 19 pt, over 4 times the
   tallest formula the app draws, 4096 pt).
9. **An accent's scripts do not move onto an accent** (`MTTypesetter.movesScriptsToAccentee`, used where
   `makeAccent` checked `isSingleCharAccentee` and scripts). The scripts of an accent over a single character move
   onto the character, which is typeset again with them. An accent nested in an accent passed for a single character
   (its nucleus is its accent character), so the scripts would move down the chain and every level typeset all of it
   again, after the first pass had changed it in place: `\hat{\hat{ab}}^2` drew abb. The outer accent keeps them, as
   TeX does (its rule 12 is for a character); the only display that changes is such an accent with scripts, whose
   script is drawn at the same place (display trees compared).
10. **A table adds every row its count skipped** (`MTMathListBuilder.buildTable`). A `\\` read inside a group or
    an argument (`a \\ {b \\ c \\ d}`, `\begin{matrix}a^\\b\\c\end{matrix}`) still counts a row of the table around
    it, so the count can jump by two while one row is added, and the next cell indexed past the end, a trap in
    release builds. The rows skipped are empty rows; a table whose count moves by one is built as without the change.
11. **No assert on a `}` while another stop character is pending** (`MTMathListBuilder.buildInternal`): `\sqrt[}]{x}`
    stopped debug builds, while release builds report the mismatched brace it is.
12. **Glyphs looked up by name are cached** (`MTGlyphNameCache`, in `MTFont.get(glyphWithName:)`, shared by a font's
    copies, locked since copies render on several threads). `CGFont`'s lookup by name is slow and every delimiter
    makes several.

Tests: `//submodules/InstantPageUI:InstantPageUITests`. `InstantPageMathParsingTests`: how ordinary formulas parse
(recorded without change 1); the cluster of marks; `changeFont`. `InstantPageMathNestingTests`: 16 and 17 levels of
braces, `\sqrt`, `\left`, and of `\frac` and scripts at two levels each. `InstantPageMathTypesettingTests` renders
with the app's font (`//submodules/TelegramUI:MathFontResources`): the deepest accepted formulas render through
`instantPageMathAttachment` from a 512 KiB thread and use less than 256 KiB of stack, deeper ones are refused, `\left`
draws its content once and nests in linear time, and change 9's drawn text. `InstantPageMathRenderingTests` renders
through `instantPageMathAttachment` with that font installed in `MTFontManager` (change 5's inputs, change 7's pixel
and height limits, changes 10 and 11, change 12's cache returning the font's glyphs and being shared by copies, and
hang guards for changes 6, 8, 9 and 12 and the longest `\text`). `InstantPageMathFuzzTests` parses, typesets and
draws 3,000 seeded generated and mutated formulas; it finds change 10's trap without the change. `InstantPageMath.swift`
also refuses, before SwiftMath sees it, a source over 16 Ki UTF-16 units or with a cluster of more than 32 scalars
(`InstantPageMathSourceGuardTests`).
