# Building Telegram for Mac Catalyst on Apple Silicon

This snapshot includes the Catalyst sources. Initialize the public dependencies from the root of the checkout.

```sh
git submodule update --init --recursive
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
