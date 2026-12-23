# News ads' About This Ad sheet Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A sponsored post in News opens the mockup's About This Ad sheet; every other caller keeps today's.

**Architecture:** A `.feed` case of `AdsInfoScreen.Mode` whose sheet content is a new component in the same file; the
sheet frame, close button and bottom button stay `AdsInfoSheetComponent`'s, with the button's title and action
chosen by mode. News's ad menu opens `.feed`.

**Tech Stack:** Swift, ComponentFlow, Bazel (`Make.py`).

**Spec:** `docs/superpowers/specs/2026-11-30-news-ads-info-sheet-design.md`

## Global Constraints

- `.channel`, `.bot` and `.search` render exactly as before.
- Strings go in `Telegram/Telegram-iOS/en.lproj/Localizable.strings` (PresentationStrings is generated from it).
- No `UILabel`: text is `MultilineTextComponent` / `BalancedTextComponent`.
- Measured from the mockup (402 × 874 pt screen, sheet top at 303 pt), relative to the sheet's top: logo circle 100 pt,
  top at 34; title "Telegram Ads" bold 25, cap top at 157; rows' title cap tops at 216.7, 302.7, 389 (15 pt semibold
  titles, 15 pt regular texts on a 20 pt line pitch, 2 lines each); row icons centred at x 47.5; texts from x 72.5 to
  36.5 pt from the right; the button 52 pt tall, its top 38.6 pt under the last text line's bottom.

## Review Focus

- The sheet on a small phone (375 pt wide) and with the largest Dynamic Type the sheet's text follows: rows wrap, the
  sheet scrolls rather than cutting the button off (the screenshot check covers 402 pt only).
- Dark theme: the logo, rows and button keep the theme's colours (checked in a dark screenshot).
- The Privacy Policy link and Launch Your Ad open their URLs (checked by tapping on the simulator).

---

### Task 1: The `.feed` sheet

**Files:**
- Modify: `submodules/TelegramUI/Components/Ads/AdsInfoScreen/Sources/AdsInfoScreen.swift`
- Modify: `Telegram/Telegram-iOS/en.lproj/Localizable.strings` (after `"AdsInfo.Understood"`)
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsScreen.swift:329` (`mode: .feed`)

**Interfaces:**
- Produces: `AdsInfoScreen.Mode.feed`; strings `AdsInfo.Feed.Title` "Telegram Ads", `AdsInfo.Feed.Private.Title`
  "Private", `AdsInfo.Feed.Private.Text` "Your messages and contact lists are never used for ads. More in our
  [Privacy Policy]().", `AdsInfo.Feed.Powerful.Title` "Powerful", `AdsInfo.Feed.Powerful.Text` "Reach relevant
  audiences based on channel topics and public search terms.", `AdsInfo.Feed.Launch.Title` "Easy to Launch",
  `AdsInfo.Feed.Launch.Text` "Anyone can launch ads — even with minimal budgets.", `AdsInfo.Feed.LaunchButton`
  "Launch Your Ad".

- [ ] **Step 1: Strings and the mode.** Add the keys; `case feed` in `Mode`; every `switch` over the mode handles it.
- [ ] **Step 2: The content.** A `FeedSheetContent` component (the measured metrics above): `Ads/AdsLogo` white,
  scaled to the 100 pt circle, on the existing gradient; the title; three rows (`Ads/Privacy`; the `target` system
  symbol; `paperplane` standing in for the rocket) with the Privacy Policy link opening `Settings.PrivacyPolicy_URL`.
  `AdsInfoSheetComponent` picks it for `.feed`, with the bottom button "Launch Your Ad" opening
  `AdsInfo.Launch.Text_URL` and closing the sheet.
- [ ] **Step 3: News opens `.feed`.**
- [ ] **Step 4: Verify.** BUILD → `Build completed successfully`. On the granted simulator (whole-`.app` copy, md5
  check): open an ad's menu → About This Ad; a screenshot's measured positions are within 2 pt of the Global
  Constraints' numbers; a dark-theme screenshot looks right; the Privacy Policy link and the button open their URLs.
- [ ] **Step 5: Commit** the three files and the spec and plan.
