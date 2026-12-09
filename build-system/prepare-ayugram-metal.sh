#!/usr/bin/env bash
set -euo pipefail

metal_ready() {
    # --find only locates Xcode's launcher, which can exist without the compiler.
    xcrun --no-cache --sdk iphoneos metal -v
}

if metal_ready; then
    exit 0
fi
xcrun --kill-cache || true
if metal_ready; then
    exit 0
fi

AYUGRAM_METAL_EXPORT="$(mktemp -d)"
trap 'rm -rf "$AYUGRAM_METAL_EXPORT"' EXIT
echo 'Downloading and importing the Metal Toolchain for the selected Xcode...'
xcodebuild -downloadComponent metalToolchain -exportPath "$AYUGRAM_METAL_EXPORT"
AYUGRAM_METAL_COMPONENT="$(python3 - "$AYUGRAM_METAL_EXPORT" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
packages = [p for p in root.iterdir() if p.suffix.lower() in ('.dmg', '.exportedbundle')]
if len(packages) != 1:
    raise SystemExit('Expected one exported Metal component; found: ' + ', '.join(p.name for p in root.iterdir()))
print(packages[0])
PY
)"
if xcodebuild -importComponent metalToolchain -importPath "$AYUGRAM_METAL_COMPONENT" > "$AYUGRAM_METAL_EXPORT/import.log" 2>&1; then
    cat "$AYUGRAM_METAL_EXPORT/import.log"
else
    AYUGRAM_METAL_IMPORT_STATUS=$?
    cat "$AYUGRAM_METAL_EXPORT/import.log" >&2
    # downloadComponent may also install the asset. An existing asset is not an
    # import failure; every other error still stops here, and readiness below is
    # mandatory even for this exact idempotent case.
    if ! grep -Fq 'Asset is already installed for Metal Toolchain' "$AYUGRAM_METAL_EXPORT/import.log"; then
        exit "$AYUGRAM_METAL_IMPORT_STATUS"
    fi
fi
xcrun --kill-cache || true

# Component registration can finish shortly after xcodebuild returns. Do not
# redownload the 800 MB asset on each probe or start Bazel before it is ready.
for AYUGRAM_METAL_ATTEMPT in {1..12}; do
    if metal_ready; then
        exit 0
    fi
    if [[ "$AYUGRAM_METAL_ATTEMPT" -lt 12 ]]; then
        sleep 2
    fi
done
echo 'Metal Toolchain was imported but is still unavailable on this build machine.' >&2
xcodebuild -version
xcode-select -p
exit 1
