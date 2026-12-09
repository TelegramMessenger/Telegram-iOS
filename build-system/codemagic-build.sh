#!/usr/bin/env bash
set -euo pipefail
umask 077

AYUGRAM_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$AYUGRAM_ROOT"
AYUGRAM_OUTPUT="$AYUGRAM_ROOT/build/codemagic-artifacts"
AYUGRAM_CACHE="${AYUGRAM_CACHE_DIR:-$HOME/.cache/ayugram-bazel}"
AYUGRAM_TASK="${1:-checks}"

case "$AYUGRAM_TASK" in checks|sync|ipa) ;; *) echo 'Usage: bash build-system/codemagic-build.sh checks|sync|ipa' >&2; exit 2 ;; esac
mkdir -p "$AYUGRAM_OUTPUT"

cleanup() {
    rm -f "$AYUGRAM_ROOT/build-input/ayugram-configuration.json" \
          "$AYUGRAM_ROOT/build-input/configuration-repository/variables.bzl"
}

preflight() {
    if [[ "$(uname -s)" != Darwin ]]; then
        echo 'This build requires macOS. In Codemagic select the M2 / Xcode 27.1 workflow.' >&2
        return 1
    fi
    python3 - <<'PY'
import json
import subprocess
required = json.load(open('versions.json'))['xcode']
actual = subprocess.check_output(['xcodebuild', '-version'], text=True).splitlines()[0].split()[1]
if actual != required and not actual.startswith(required + '.'):
    raise SystemExit(f'Expected Xcode {required}, found {actual}. Update the Codemagic Xcode selection.')
print(f'Using Xcode {actual}')
PY
}

prepare_metal() {
    bash build-system/prepare-ayugram-metal.sh
}

checks() {
    local check_dir
    check_dir="$(mktemp -d)"
    swiftc -warnings-as-errors \
        submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramFeatures.swift \
        submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramArchiveRecord.swift \
        submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramObservationRecord.swift \
        submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramAttachmentStore.swift \
        submodules/Postbox/Sources/MediaBoxFileCipher.swift \
        submodules/Postbox/Sources/FileSize.swift \
        submodules/Postbox/Sources/PostboxLogging.swift \
        submodules/PasscodeCore/Sources/PasscodeScope.swift \
        Tests/AyuGram/main.swift -o "$check_dir/ayugram-checks"
    "$check_dir/ayugram-checks"
    rm -f "$check_dir/ayugram-checks"
    rmdir "$check_dir"
    bash build-system/check-ayugram-app-groups.sh
    python3 build-system/check-ayugram-swift.py
    python3 build-system/check-ayugram-gates.py
    python3 build-system/Make/PostboxImportCheck.py
    python3 build-system/Make/QuickJSImportCheck.py
    python3 -m unittest discover -s build-system/Make/tests
}

check_sync() {
    python3 build-system/prepare-ayugram-config.py
    git submodule sync --recursive
    git submodule update --init --recursive --jobs 4
    checks
    mkdir -p "$AYUGRAM_CACHE"
    python3 build-system/Make/Make.py --cacheDir="$AYUGRAM_CACHE" \
        test --configurationPath=build-input/ayugram-configuration.json \
        --unsigned --suite=sync
}

build_ipa() {
    rm -f "$AYUGRAM_OUTPUT/AyuGram.ipa" "$AYUGRAM_OUTPUT/AyuGram.ipa.sha256" "$AYUGRAM_OUTPUT/build-info.json"
    # Validate the secret before cloning large dependencies. Never enable set -x.
    python3 build-system/prepare-ayugram-config.py
    prepare_metal
    git submodule sync --recursive
    git submodule update --init --recursive --jobs 4
    checks
    mkdir -p "$AYUGRAM_CACHE"
    python3 build-system/Make/Make.py --cacheDir="$AYUGRAM_CACHE" \
        build --configurationPath=build-input/ayugram-configuration.json \
        --unsigned --configuration=release_arm64 --buildNumber="${BUILD_NUMBER:-1}" \
        --outputBuildArtifactsPath="$AYUGRAM_OUTPUT"
    test -s "$AYUGRAM_OUTPUT/Telegram.ipa"
    python3 build-system/verify-ayugram-ipa.py "$AYUGRAM_OUTPUT/Telegram.ipa" \
        --output "$AYUGRAM_OUTPUT/build-info.json"
    mv "$AYUGRAM_OUTPUT/Telegram.ipa" "$AYUGRAM_OUTPUT/AyuGram.ipa"
    (cd "$AYUGRAM_OUTPUT" && shasum -a 256 AyuGram.ipa > AyuGram.ipa.sha256)
    echo 'Finished: build/codemagic-artifacts/AyuGram.ipa (re-sign in ESign/LCSign).'
}

preflight
if [[ "$AYUGRAM_TASK" == ipa ]]; then
    trap cleanup EXIT
    build_ipa 2>&1 | tee "$AYUGRAM_OUTPUT/build.log"
elif [[ "$AYUGRAM_TASK" == sync ]]; then
    trap cleanup EXIT
    check_sync 2>&1 | tee "$AYUGRAM_OUTPUT/sync.log"
else
    checks 2>&1 | tee "$AYUGRAM_OUTPUT/checks.log"
fi
