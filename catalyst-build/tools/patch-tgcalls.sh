#!/bin/bash
set -eu
repo="$(cd "$(dirname "$0")/../.." && pwd)"
child="$repo/submodules/TgVoipWebrtc/tgcalls"
patch="$repo/catalyst-build/tgcalls-catalyst.patch"
if [ ! -e "$child/.git" ]; then
    echo "Initialize the tgcalls submodule before building. See catalyst-build/README.md." >&2
    exit 1
fi
if git -C "$child" apply --reverse --check "$patch" 2>/dev/null; then
    exit 0
fi
git -C "$child" apply --check "$patch"
git -C "$child" apply "$patch"
