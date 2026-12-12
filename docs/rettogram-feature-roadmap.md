# Rettogram feature roadmap

This document is the implementation contract for Rettogram's client-side feature set. It is a roadmap, not a claim that the features below are already shipped.

## Product identity

- Product name: **Rettogram**
- Platform: iOS
- Foundation: native Telegram-iOS codebase; keep the existing Telegram networking, account, database and UI architecture.
- Visual identity: near-black surfaces, restrained red accents, readable contrast and native iOS interaction patterns.
- Main entry point: a dedicated **Rettogram** section in Settings.
- Experimental entry point: **Rettogram Lab**, separated from stable settings and disabled by default where a feature is not ready.

## Product rules

1. **Local means local.** A feature described as local must not silently change server state or sync private data to another service.
2. **No false privacy promises.** The app must explain when Telegram's servers or the other participant can still observe an action. A client cannot undo a read receipt or typing event after it has been sent.
3. **Preserve Telegram behaviour by default.** Every modification is opt-in, reversible and has a safe fallback.
4. **Protect user data.** Local archives, hidden-chat metadata, drafts and preferences must use the existing account-scoped storage patterns. Sensitive local data should be protected with iOS Data Protection and Keychain-backed keys where appropriate.
5. **Respect platform limits.** iOS does not let an app universally block screenshots, guarantee stealth presence, or download media that Telegram has not made available to the account.
6. **Keep the fork maintainable.** Feature code belongs in focused native modules; avoid invasive changes to TelegramCore unless a feature genuinely requires protocol or storage work.

## Feature catalogue

Status key: **Planned** = not implemented yet; **Research** = platform/protocol feasibility must be confirmed before implementation; **Existing platform capability** = prefer reusing Telegram's implementation and expose a Rettogram-specific entry point only where needed.

### 1. Privacy

| Feature | Intended behaviour | Notes / limits | Status |
| --- | --- | --- | --- |
| Ghost Mode | A single privacy dashboard for read-receipt and presence-related preferences. | Never promise invisible reading. Once a read action reaches Telegram, a client cannot retract it. Prefer safe local controls and clearly label any server-visible action. | Research |
| Anti-Screenshot | Show an in-app notice when iOS reports a screenshot or screen-capture state where detection is available. | Cannot prevent screenshots on ordinary chats or detect every external camera/recording method. | Research |
| Stealth Typing | Avoid sending typing activity only where the existing client flow can safely suppress it. | Do not imply that the server or recipient cannot see activity in every situation. | Research |
| Stealth Recording | Same policy for recording/uploading activity indicators. | Must be tested separately for voice, video and media uploads. | Research |
| Anti-Delete | Optional on-device archive of messages already received by this installation. | Cannot recover messages never delivered to this device, server-side history, or another person's deleted data. | Planned |
| Auto-Delete | Per-chat local cleanup rules for Rettogram-managed local data. | Distinguish local cache cleanup from Telegram's server-side auto-delete timer; never silently change the latter. | Planned |
| Fake Offline | Local UI preference that can hide or simplify presence indicators inside Rettogram. | It does not change Telegram server presence and must not be presented as doing so. | Planned |

### 2. Customization

- Theme presets and user-created themes.
- Per-element colour editor with accessible contrast checks.
- Custom fonts with sensible fallbacks.
- Transition and motion preferences, including a reduced-motion option.
- App icon selection using supported alternate app icons.
- Custom notification sounds, respecting iOS notification capabilities.
- Message bubble styles and outgoing-message effects.
- Profile appearance controls.
- Navigation bar appearance and layout preferences.

All appearance preferences should be account/device scoped as appropriate, exportable where practical, and resettable to defaults.

### 3. Chats

- Unlimited local chat pins, without changing Telegram's server-side pin state.
- Custom folders with user-selected icons.
- Hidden chats protected by a local authentication gate.
- Bulk message deletion using Telegram's normal confirmation and permission rules.
- Search across chats, reusing Telegram's indexed search where possible.
- Message translation, reusing the existing translation infrastructure.
- Copy as plain text.
- Saved/favourite messages.
- Local edit history for Rettogram notes only; do not imply access to Telegram's hidden server-side edit history.
- Quick replies and reusable snippets.

### 4. Multimedia

- Material Music Player presentation for supported audio.
- Equalizer, subject to the audio pipeline and platform constraints.
- Playback queue and background playback for supported media.
- Improved video viewer and playback-speed controls.
- Media downloader for files the current account is permitted to access.
- GIF discovery/gallery and favourite animations.

Do not bypass Telegram access controls, protected-content restrictions, or iOS background execution rules.

### 5. Additional tools

- **Channel Swipe:** gesture-based navigation between channel posts.
- **Quick Reactions:** configurable reaction shortcuts.
- **Profile Studio:** profile presentation editor using Telegram-supported fields.
- **Sticker Studio:** create and manage sticker packs through supported Telegram flows.
- **Emoji Manager:** organise available emoji and shortcuts.
- **Account Switcher:** faster access to Telegram's existing multi-account support.
- **Chat Translator:** translation entry point for messages and conversations.
- **Message Scheduler:** use Telegram's native scheduled-message capability.
- **Smart Notifications:** local notification filtering and per-chat rules.
- **Chat Statistics:** on-device statistics derived only from data available to the current account/device.
- **Custom Badge:** Rettogram identity badge, clearly separate from Telegram verification badges.

### 6. Rettogram Lab

A separate experimental section for:
- UI experiments;
- new transitions and animations;
- test themes;
- additional gestures;
- experimental media player;
- beta features.

Every Lab item needs an explanation, a stability label, an enable/disable control and a reset path. Experimental code must not silently migrate user data or change server-side settings.

## Implementation sequence

The order below prioritises a visible, testable foundation before protocol-sensitive privacy work.

### Phase 0 — Foundation
- Add Rettogram settings entry point and branded settings grouping.
- Add a central preferences model with defaults, migration/versioning and reset support.
- Add the dark/red design tokens and theme preview.
- Add feature availability labels so planned items are never shown as working controls.

### Phase 1 — Safe local features
- Theme presets and accent editor.
- Custom navigation appearance and app icon selection.
- Local chat pins and custom folders.
- Plain-text copy, quick replies and favourite messages.
- Local Auto-Delete rules and Anti-Delete archive for already-delivered messages.
- Smart Notifications and local Chat Statistics.

### Phase 2 — Telegram-native integrations
- Message scheduling and translation entry points.
- Sticker/emoji tools and Profile Studio.
- Channel Swipe and Quick Reactions.
- Media viewer improvements and supported playback queue.

### Phase 3 — Privacy feasibility
- Audit read-receipt, typing and recording event paths.
- Document exactly which actions are local and which reach Telegram.
- Prototype Ghost Mode controls only after protocol behaviour is verified.
- Add screenshot/screen-capture notices with platform-accurate wording.
- Add tests proving that local archive and cleanup never mutate remote messages.

### Phase 4 — Rettogram Lab
- Add a feature registry with experimental flags.
- Gate each experiment independently.
- Add diagnostics and a one-tap reset for Lab preferences.

## Engineering architecture

- **RettogramPreferences:** typed, versioned preferences; no scattered UserDefaults keys.
- **RettogramSettingsUI:** native settings screens and reusable rows, following the existing Telegram UI component conventions.
- **RettogramTheme:** semantic colour tokens and theme serialization.
- **RettogramLocalArchive:** account-scoped local archive with explicit retention limits and deletion controls.
- **RettogramPrivacy:** capability descriptions and narrowly scoped policy hooks; no blanket claim of invisibility.
- **RettogramLab:** registry of experimental features, each with a stable identifier and default-off state.

Before adding a new target or framework, check the existing package and BUILD conventions. Keep implementation close to the owning subsystem and add regression tests for storage, account isolation and message behaviour.

## Acceptance criteria

A feature is not complete merely because a settings switch exists. Each shipped feature must have:
- working native behaviour, not a mock control;
- an explicit description of local vs server-visible effects;
- persistence and reset behaviour;
- account isolation where relevant;
- unit or integration tests for its core logic;
- accessibility labels and dark-mode/contrast checks;
- simulator frame review for visual changes and animations, following the repository's agent guidance.

## Current implementation status

This roadmap records requested scope only. No feature in the catalogue should be treated as implemented until its native code, tests and verification are present in the repository.
