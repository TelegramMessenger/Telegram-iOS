# AyuGram iOS port

This branch is the isolated starting point for the AyuGram iOS fork. The upstream Telegram iOS tree and its licensing notices are retained.

## Product requirements

- App display name: **AyuGram**
- Installation target: IPA that can be imported into ESign and re-signed with the user's own certificate/profile
- Planned privacy features: Ghost Mode, Anti-Read, Anti-Recording, Anti-Typing, Anti-Delete, Anti-Edit, Stealth Stories
- Planned appearance: selectable themes

## Important implementation notes

The feature list is a porting target, not a claim that these features are implemented yet. Telegram iOS does not expose every Android AyuGram behavior directly. Each feature must be mapped to the iOS message/story/update pipeline and tested against current server behavior.

- Read/online/typing/recording/story stealth can be limited by Telegram server semantics and may not work in every chat or account state.
- Anti-Delete and Anti-Edit can only preserve updates already received and stored on the device; they cannot restore content that was never delivered.
- Do not use Telegram's official app name or official paper-plane logo as AyuGram branding. Keep the app clearly unofficial.
- Keep upstream copyright and license notices. Publish corresponding source changes under the applicable upstream license.

## Build configuration

A placeholder configuration is provided at `build-system/ayugram-configuration.template.json`. Copy it to a private local file and fill in:

- `api_id` and `api_hash`: create an app at https://my.telegram.org/apps
- `team_id`: your Apple Developer Team ID
- `bundle_id`: a unique reverse-DNS identifier you control

Do not commit real API credentials, signing certificates, or provisioning profiles. Do not send private signing material in chat.

The upstream README documents the supported build entry point:

```bash
python3 build-system/Make/Make.py \
  --cacheDir="$HOME/ayugram-bazel-cache" \
  generateProject \
  --configurationPath=build-system/ayugram-configuration.json \
  --xcodeManagedCodesigning
```

For an ESign workflow, export an IPA suitable for re-signing with your own certificate/profile. ESign signing is a separate step from compiling the IPA; this repository branch does not contain a signing certificate or profile.

## Current status

This branch currently contains setup documentation and a non-secret configuration template only. The app branding, privacy feature implementations, and a verified IPA build still need to be completed and tested.
