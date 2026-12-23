#!/bin/bash
# Run a command while holding the catalyst-build lock (shared with ninja-locked.sh): tools/with-lock.sh <cmd...>
REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
exec python3 - "$REPO/catalyst-build" "$@" <<'PY'
import fcntl, os, subprocess, sys
out = sys.argv[1]; cmd = sys.argv[2:]
lock = open(os.path.join(out, ".ninja.lock"), "w"); fcntl.flock(lock, fcntl.LOCK_EX)
rc = subprocess.call(cmd); fcntl.flock(lock, fcntl.LOCK_UN); sys.exit(rc)
PY
