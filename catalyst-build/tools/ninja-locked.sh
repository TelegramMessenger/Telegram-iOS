#!/bin/bash
# Serialize ninja runs on the catalyst-build directory (ninja keeps no lock; concurrent runs corrupt
# .ninja_log/.ninja_deps). Usage: tools/ninja-locked.sh [ninja args...]   (defaults: -C catalyst-build -k 0 -j 8)
REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
OUT="$REPO/catalyst-build"
exec python3 - "$OUT" "$@" <<'PY'
import fcntl, os, subprocess, sys
out = sys.argv[1]; args = sys.argv[2:]
lock = open(os.path.join(out, ".ninja.lock"), "w")
fcntl.flock(lock, fcntl.LOCK_EX)
cmd = ["ninja", "-C", out] + (args if args else ["-k", "0", "-j", "8"])
rc = subprocess.call(cmd)
fcntl.flock(lock, fcntl.LOCK_UN)
sys.exit(rc)
PY
