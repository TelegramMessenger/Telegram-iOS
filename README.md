# Rettogram for iOS

Rettogram is an unofficial Telegram for iOS fork. It is built on the official Telegram-iOS source tree and keeps Telegram's network protocol and account infrastructure.

## Project direction

- **Visual identity:** dark interface with red accents; the original Telegram blue identity will be replaced gradually and consistently.
- **Rettogram settings:** a dedicated settings section for appearance and client-side features.
- **Customization:** themes, accent colours, fonts and animation preferences.
- **Privacy controls:** clear, honest controls for local visibility and notification behaviour. No claim of invisibility to Telegram servers or other participants.
- **Local message archive:** optional on-device preservation of messages already delivered to this device. It cannot retrieve messages that were never received or recover data from another person's device.
- **Media and quality-of-life:** improved music player, sticker/emoji tools and channel-reading conveniences.

See the [Rettogram feature roadmap](docs/rettogram-feature-roadmap.md) for the full feature catalogue, platform limitations, implementation phases and acceptance criteria.

Features will be implemented incrementally in the native Telegram codebase. Items in this list are goals, not claims that they are already implemented.

## Building

Use the upstream Telegram-iOS build system. A Mac with a compatible Xcode installation is required.

1. Obtain a separate Telegram API ID and hash for Rettogram: https://my.telegram.org/apps
2. Create your own bundle identifier and Apple signing configuration.
3. Edit `build-system/template_minimal_development_configuration.json` with your API credentials and Team ID.
4. Initialize all submodules when cloning:

```sh
git clone --recursive -j8 https://github.com/rett1sm/rettogram.git
```

5. Generate the Xcode project:

```sh
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/rettogram-bazel-cache" \
    generateProject \
    --configurationPath=build-system/template_minimal_development_configuration.json \
    --xcodeManagedCodesigning
```

For advanced build options and troubleshooting, see the upstream compilation guide below and the official source repository: https://github.com/TelegramMessenger/Telegram-iOS.

## Upstream requirements

Rettogram is unofficial and is not affiliated with Telegram. Do not use Telegram's name or standard logo in a way that suggests this is the official app. Use your own API credentials, take care of users' data, and publish the corresponding source code and notices required by the applicable licenses.

---

# Telegram iOS Source Code Compilation Guide

We welcome all developers to use our API and source code to create applications on our platform.
There are several things we require from **all developers** for the moment.

# Creating your Telegram Application

1. [**Obtain your own api_id**](https://core.telegram.org/api/obtaining_api_id) for your application.
2. Please **do not** use the name Telegram for your app — or make sure your users understand that it is unofficial.
3. Kindly **do not** use our standard logo (white paper plane in a blue circle) as your app's logo.
3. Please study our [**security guidelines**](https://core.telegram.org/mtproto/security_guidelines) and take good care of your users' data and privacy.
4. Please remember to publish **your** code too in order to comply with the licences.

# Quick Compilation Guide

## Get the Code

```
git clone --recursive -j8 https://github.com/rett1sm/rettogram.git
```

## Setup Xcode

Install Xcode (directly from https://developer.apple.com/download/applications or using the App Store).

## Adjust Configuration

1. Generate a random identifier:
```
openssl rand -hex 8
```
2. Create a new Xcode project. Use `Telegram` as the Product Name. Use `org.{identifier from step 1}` as the Organization Identifier.
3. Open `Keychain Access` and navigate to `Certificates`. Locate `Apple Development: your@email.address (XXXXXXXXXX)` and double tap the certificate. Under `Details`, locate `Organizational Unit`. This is the Team ID.
4. Edit `build-system/template_minimal_development_configuration.json`. Use data from the previous steps.

## Generate an Xcode project

```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=build-system/template_minimal_development_configuration.json \
    --xcodeManagedCodesigning
```

# Advanced Compilation Guide

## Xcode

1. Copy and edit `build-system/appstore-configuration.json`.
2. Copy `build-system/fake-codesigning`. Create and download provisioning profiles, using the `profiles` folder as a reference for the entitlements.
3. Generate an Xcode project:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=configuration_from_step_1.json \
    --codesigningInformationPath=directory_from_step_2
```

## IPA

1. Repeat the steps from the previous section. Use distribution provisioning profiles.
2. Run:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    build \
    --configurationPath=...see previous section... \
    --codesigningInformationPath=...see previous section... \
    --buildNumber=100001 \
    --configuration=release_arm64
```

# FAQ

## Xcode is stuck at "build-request.json not updated yet"
Occasionally, you might observe the following message in your build log:
```
"/Users/xxx/Library/Developer/Xcode/DerivedData/Telegram-xxx/Build/Intermediates.noindex/XCBuildData/xxx.xcbuilddata/build-request.json" not updated yet, waiting...
```
Should this occur, simply cancel the ongoing build and initiate a new one.

## Telegram_xcodeproj: no such package
Following a system restart, the auto-generated Xcode project might encounter a build failure accompanied by this error:
```
ERROR: Skipping '@rules_xcodeproj_generated//generator/Telegram/Telegram_xcodeproj:Telegram_xcodeproj': no such package '@rules_xcodeproj_generated//generator/Telegram/Telegram_xcodeproj': BUILD file not found in directory 'generator/Telegram/Telegram_xcodeproj' of external repository @rules_xcodeproj_generated. Add a BUILD file to a directory to mark it as a package.
```
If this issue occurs, re-run the project generation steps in the README.

# Tips

## Codesigning is not required for simulator-only builds
Add `--disableProvisioningProfiles`:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=path-to-configuration.json \
    --codesigningInformationPath=path-to-provisioning-data \
    --disableProvisioningProfiles
```

## Versions

Each release is built using a specific Xcode version (see `versions.json`). The helper script checks the versions of the installed software and reports an error if they do not match the pinned versions. It is possible to bypass these checks:

```sh
python3 build-system/Make/Make.py --overrideXcodeVersion build ... # Don't check the Xcode version
```
