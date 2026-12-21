#!/bin/bash
# A copy of tinyasr's sources (`src/`, `include/`) with the first N patches of this folder applied (all by default),
# as BUILD's `:tinyasr_patched` makes it. The way to change a patch:
#
#   patches/patched-copy.sh /tmp/before 1     # the tree a new or changed patch 0002 applies to
#   patches/patched-copy.sh /tmp/after 1      # the same, to edit
#   ... edit /tmp/after/src/*.rs ...
#   (cd /tmp && diff -ruN before after) | sed -e 's|^--- before/|--- a/|' -e 's|^+++ after/|+++ b/|' > patches/0002-....patch
#
# Patches apply from the crate root with -p1 and no fuzz (-F0), in name order; BUILD's `_PATCHES` lists them in that
# order. usage: patched-copy.sh <dest dir> [N]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
crate="$here/../tinyasr"
dest="$1"
count="${2:-}"
rm -rf "$dest"
mkdir -p "$dest"
cp -R "$crate/src" "$dest/src"
mkdir -p "$dest/include"
cp "$crate/include/tinyasr.h" "$dest/include/"
i=0
for p in "$here"/[0-9][0-9][0-9][0-9]-*.patch; do
    [ -e "$p" ] || break
    if [ -n "$count" ] && [ "$i" -ge "$count" ]; then
        break
    fi
    patch -p1 -s -F0 -d "$dest" < "$p"
    i=$((i + 1))
done
echo "$dest: $i patch(es) applied"
