# AyuGram iOS

Development branch: `ayugram-dev`. Based on Telegram iOS; keep all upstream license notices.

## Implemented in source

Open **Settings > Privacy and Security > AyuGram**.

- **Ghost Mode** composes Anti-Read, Anti-Typing, Anti-Recording and Stealth Stories, and suppresses explicit online presence. Switching it off restores the independent choices. These device-local switches apply to every account in the main app. They are off by default.
- **Anti-Read** stops new interactive reads from chats, forums, chat-list actions, folders, notification/Siri actions, mentions, reactions, content consumption and read metrics. Chats remain unread locally. Queued peer/thread/content reads pause while enabled, on both the old and Lean sync paths; disabling resumes work queued before enabling it.
- **Anti-Typing** suppresses outgoing typing and sticker-choice indicators (including encrypted typing). **Anti-Recording** suppresses voice and instant-video recording indicators. Existing activity requests are disposed when the settings change.
- **Stealth Stories** suppresses new ordinary and pinned story view reports; ordinary stories remain unread locally. Previously queued view reports pause.
- **Anti-Delete / Anti-Edit** save *text snapshots* into a separate account-local Postbox archive before received delete/edit updates apply. New messages carrying a previous edit in an in-order difference are covered too. The archive viewer shows the chat, author, original time, capture time and text, with a clear confirmation. Up to 500 snapshots, each capped at 16,384 characters; duplicate deliveries do not fill it. Media files, secret chats and expiring messages are excluded. Normal history sync and its counters still process deletes/edits.
- **Themes** opens Telegram's existing appearance controller.
- Home-screen display name changed to AyuGram, including Arabic/Korean localized overrides. Artwork is still upstream and needs separate AyuGram branding before distribution.

## Limits and validation status

This is a source implementation, not a claim of verified device behavior. Already-sent requests cannot be recalled. Sending messages, other sessions and server behavior can expose activity. Extensions have separate UserDefaults; main-app switches are not a cross-process privacy guarantee. Archive capture covers delivered delete/edit updates and in-order edits, not all reset/history reconciliation paths, messages never stored, or media recovery. Deletions remain applied to the live chat; saved texts are in the separate archive.

Host checks compile the real Foundation-only settings/archive sources and test all privacy combinations, retention, duplicate delivery and Unicode persistence. XCTest regressions cover request pausing/completion, received deletion/edit replay and Anti-Read. Full debug/sync tests, release build and iPhone/simulator visual checks are still required before treating the build as usable.

## IPA for ESign / LCSign

No personal Apple Team ID, certificate or profile is required to compile the re-signable IPA. `--unsigned` creates an ad-hoc build: install it only after re-signing with your own certificate/profile. ESign must rewrite bundle entitlements and app-group/keychain identifiers to match that profile. Some extension/push capabilities can depend on the signing profile.

1. Set repository Actions secret **TELEGRAM_API_HASH** for API ID **32065396**. Never put it in the public source.
2. **AyuGram checks** runs on pushes to `ayugram-dev`. **AyuGram IPA** also runs on pushes, or manually from Actions; it selects Xcode 27.1 from `versions.json`, runs the sync regression suite and builds `release_arm64`.
3. Download the **AyuGram-IPA** artifact and import `AyuGram.ipa` into ESign/LCSign.

Equivalent local build on a Mac with the pinned Xcode and recursive submodules:

```bash
# Supply TELEGRAM_API_HASH in the environment; do not echo it.
python3 build-system/prepare-ayugram-config.py
python3 build-system/Make/Make.py --cacheDir="$HOME/ayugram-bazel-cache" build \
  --configurationPath=build-input/ayugram-configuration.json --unsigned \
  --configuration=release_arm64 --buildNumber=1 --outputBuildArtifactsPath=build/artifacts
```

Unsigned support locally adjusts the pinned rules_apple profile-validation guard **only for** the `ayugram.unsigned` feature. Normal signed builds retain the guard. The helper checks the upstream source shape and fails if it changed; it never changes the submodule commit. This compilation path still needs an actual CI build to verify it.
