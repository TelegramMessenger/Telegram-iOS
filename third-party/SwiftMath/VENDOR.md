# SwiftMath (vendored, with local changes)

[SwiftMath](https://github.com/mgriebling/SwiftMath), added in `d574182374` (2026-04-27) together with Telegram's own
additions (`MTMathRenderer`, among others); there is no record of the upstream commit it was taken at. It renders
formulas (`InstantPageBlock.formula`, `RichText.formula`) for `submodules/InstantPageUI` (`InstantPageMath.swift`), and
the formula source is whatever a message's sender wrote.

The changes below are recorded since 2026-11-17; those made when it was added are not listed. Each names what changed,
why, and the test that pins it. Keep each one small, marked `Telegram change, VENDOR.md` in a comment where it is made.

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

Tests: `//submodules/InstantPageUI:InstantPageUITests`. `InstantPageMathParsingTests`: how ordinary formulas parse,
recorded before change 1; the reported source, 4,678 and 4,679 marks; `changeFont`. `InstantPageMathNestingTests`: 64
and 65 levels of braces, `\sqrt`, `\left`, and of `\frac` and scripts at two levels each. `InstantPageMathTypesettingTests`
typesets with the app's font (`//submodules/TelegramUI:MathFontResources`): the deepest accepted formulas render from a
512 KiB thread through the render stack and use less than half of it, `\left` draws its content once and nests in
linear time. `InstantPageMath.swift` also refuses, before SwiftMath sees it, a source over 16 Ki UTF-16 units or with a
cluster of more than 32 scalars (`InstantPageMathSourceGuardTests`).
