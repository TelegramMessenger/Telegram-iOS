#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
AYUGRAM_GROUP_TEST_DIR="$(mktemp -d)"
trap 'rm -f "$AYUGRAM_GROUP_TEST_DIR/app-group-checks"; rmdir "$AYUGRAM_GROUP_TEST_DIR"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation \
    -I submodules/BuildConfig/PublicHeaders \
    submodules/BuildConfig/Sources/AyuGramAppGroup.m Tests/AyuGram/AppGroupTests.m \
    -o "$AYUGRAM_GROUP_TEST_DIR/app-group-checks"
"$AYUGRAM_GROUP_TEST_DIR/app-group-checks"
