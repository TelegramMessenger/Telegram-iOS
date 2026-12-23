# News ads' About This Ad sheet (2026-11-30)

A small change, approved by the user on 2026-11-30 from their mockup.

## Intent

A sponsored post in News (For you or Added) opens its own About This Ad sheet, as the mockup draws it: what Telegram Ads
are and how to launch one. Chats, bots, the media viewer and search keep today's sheet (the user's answer: News only).

## The design

- **Approach:** a `.feed` mode of `AdsInfoScreen` with content of its own. The sheet's frame (`ResizableSheetComponent`),
  its close button and its bottom button are reused. A separate sheet in the News module would only duplicate those.
  News opens `AdsInfoScreen(mode: .feed, message:)` from its ad menu's About This Ad.
- **Content**, top to bottom: the gradient circle with the megaphone logo (`Ads/AdsLogo`), "Telegram Ads", then three
  rows of an icon, a title and a text:
  - Private (lock, `Ads/Privacy`): "Your messages and contact lists are never used for ads. More in our Privacy Policy."
    The link opens telegram.org/privacy.
  - Powerful (the `target` system symbol): "Reach relevant audiences based on channel topics and public search terms."
  - Easy to Launch (a rocket): "Anyone can launch ads — even with minimal budgets."
- **The button** "Launch Your Ad" opens promote.telegram.org (`AdsInfo.Launch.Text_URL`) and closes the sheet.
- **No "⋮" button:** the post's own "Ad ⋮" menu has Report and About.
- **Strings:** new English keys for the title, the rows and the button.
- **Sizes and fonts:** measured from the mockup, then checked against a simulator screenshot.
- **The rocket** is in neither the assets nor SF Symbols: `paperplane` stands in until the designer's icon comes, a
  one-file change (the builder's call, told to the user).

## Non-goals

- Today's sheet for chats, bots, the media viewer and search is unchanged.
- No Premium paragraph and no revenue-split paragraph in the News sheet.
