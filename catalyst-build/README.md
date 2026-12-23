# Building Telegram for Mac Catalyst on Apple Silicon

Use this patch on `peter-iakovlev/telegram-ios` at commit
`2d51b003229e9076d6716d99cca010be25bc25a7`. The output is a debug
Mac Catalyst app. The commands below run locally and leave the app closed.

This is the inline window-controls variant. A single patch contains the full Catalyst port.
Apply it directly to the clean GitLab base. In this version macOS places its traffic lights
beside the navigation row, with no window title, on macOS 14 and later. Earlier systems retain a system title bar for dragging. Chat list Edit/Done and Compose use the
right edge, and the top-row Add Story button is hidden. The standard-titlebar build is a
separate alternative patch based on the same commit.


## Check out the source

Set `PATCH` to the absolute path to the patch you received.

```sh
git clone --no-checkout git@gitlab.com:peter-iakovlev/telegram-ios.git telegram-ios-catalyst
cd telegram-ios-catalyst
git checkout --detach 2d51b003229e9076d6716d99cca010be25bc25a7
git submodule update --init --recursive
git apply --check "$PATCH"
git apply "$PATCH"
```

The parent pins the private `tgcalls` submodule at `a79e10e62a59395cd8b042ce219794c565fc3ae7`.
If you have access, the submodule command above uses it. The build script applies the four
Catalyst source changes inside the initialized submodule. It is safe to rerun.

The clean-build verification used public `TelegramMessenger/tgcalls` at
`50bec62794ff46263d3953fd04cbb3bb548e9dbd`. To reproduce this variant on a
fresh checkout, replace the recursive submodule command above with the following commands.
They leave the GitLab parent at the same commit. The submodule will show as locally modified.

```sh
git submodule update --init --recursive -- . ':(exclude)submodules/TgVoipWebrtc/tgcalls'
git init submodules/TgVoipWebrtc/tgcalls
git -C submodules/TgVoipWebrtc/tgcalls fetch --depth=1 https://github.com/TelegramMessenger/tgcalls.git 50bec62794ff46263d3953fd04cbb3bb548e9dbd
git -C submodules/TgVoipWebrtc/tgcalls checkout --detach FETCH_HEAD
```

## Prepare the Mac

The build was tested with Xcode 27.2 (27B52), the matching Metal Toolchain 27.2,
CMake 4.1.2, Ninja 1.12.1, Meson 1.6.0, and Rust 1.96.1. Select the full Xcode
developer directory and install Metal Toolchain in Xcode Settings → Components.
The Mac also needs Git, Python 3 and network access for upstream source and tool downloads.
For example, with Homebrew and rustup:

```sh
brew install cmake ninja meson rustup
export PATH="$HOME/.cargo/bin:$(brew --prefix rustup)/bin:$PATH"
rustup toolchain install 1.96.1 --profile minimal --component rustfmt --component clippy --target aarch64-apple-ios-macabi
export RUSTUP_TOOLCHAIN=1.96.1
xcodebuild -version
xcrun --sdk macosx --show-sdk-path
```

## Build and check the app

From the checkout root:

```sh
bash catalyst-build/tools/app.sh --configuration catalyst-build/build-check.json --classic-icon --no-sign
app="$PWD/catalyst-build/app/Telegram.app"
plutil -lint "$app/Contents/Info.plist"
xcrun vtool -show-build "$app/Contents/MacOS/Telegram"
```

Look for `platform MACCATALYST`. The included build-check configuration has placeholder
API credentials for compilation. The command generates the Bazel graph, localization,
bindings and plist inputs, builds the native libraries from source, then compiles and
links Telegram using Ninja. The bundle includes freshly compiled asset catalogs and Metal
shaders. `--classic-icon` uses the official 1024-pixel Telegram icon from this checkout.
Omit it to use the Icon Composer document on a Mac that supports rendering it.

For a development build that can sign in, copy
`build-system/template_minimal_development_configuration.json` outside the repo. Set
your bundle ID, Apple team ID and Telegram API ID/hash from my.telegram.org/apps.
Use the path to that file with `--configuration`. For signing, select the matching
Mac Catalyst development profile and pass `--no-launch`:

```sh
bash catalyst-build/tools/app.sh --configuration "$CONFIG" --classic-icon --no-launch --profile "$PROFILE"
codesign --verify --deep --strict "$PWD/catalyst-build/app/Telegram.app"
```

See [development signing](signing/README.md) for the certificate and App Groups requirements.
The Catalyst reCAPTCHA stub returns an error for flows that require Google's SDK.
Signing, account login and calls are separate from the compile-and-package check.

## Rebuild after source changes

```sh
bash catalyst-build/tools/app.sh --no-sign --classic-icon --jobs 8
```

Run again with `--configuration` after changing the build configuration, the dependency
graph or generated sources. Use `--output-user-root /absolute/path` for a separate Bazel
cache. Logs for the native compiler and Ninja are under `catalyst-build/logs/`.

If Xcode's Metal component is installed but `xcrun` cannot find it, set
`METAL_TOOLCHAIN` to the installed `Metal.xctoolchain` directory. In an environment
that restricts compiler-plugin processes, `CATALYST_IN_PROCESS_MACROS=1` selects
the in-process Swift macro libraries supplied by Xcode 27.2.

For a host where LaunchServices cannot enumerate Xcode for Bazel, prepare an rc
file from the pinned Bazel distribution in this checkout and pass it to the build:

```sh
python3 catalyst-build/tools/prepare-restricted-bazel.py
export CATALYST_IN_PROCESS_MACROS=1
bash catalyst-build/tools/app.sh --configuration catalyst-build/build-check.json --no-sign --classic-icon \
  --bazelrc "$PWD/build-input/catalyst-restricted/bazelrc" \
  --output-user-root "$PWD/../telegram-catalyst-bazel-cache"
```
