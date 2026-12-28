#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export POSTBOX_BACKEND="${POSTBOX_BACKEND:-swift}"
case "${1:-}" in
  "") ;;
  list) shift; exec python3 -B scripts/cases.py "$@" ;;
  test) [[ $# -ge 2 ]] || { echo 'Provide a domain or case filter' >&2; exit 2; } ;;
  targets|regressions|strict|coverage) [[ "$POSTBOX_BACKEND" == swift ]] || exit 2 ;;
  *) exit 2 ;;
esac
run_conformance() (
  export POSTBOX_EXPORT
  POSTBOX_EXPORT="$(mktemp -d)"
  trap 'rm -rf -- "$POSTBOX_EXPORT"' EXIT
  if [[ "$POSTBOX_BACKEND" == swift ]]; then
    python3 -B scripts/parallel.py
  else
    cargo test --locked --test conformance
  fi
  python3 scripts/report.py "$POSTBOX_EXPORT" resources/corpus.csv
)
case "$POSTBOX_BACKEND" in
  swift) ;;
  candidate|both) : "${POSTBOX_CANDIDATE:?Set POSTBOX_CANDIDATE to the test executable}" ;;
  *) exit 2 ;;
esac
run_selected() {
  shift
  local names
  names="$(python3 -B scripts/cases.py "$@")"
  local selected=()
  while IFS= read -r name; do selected+=("$name"); done <<< "$names"
  unset POSTBOX_PROFILES POSTBOX_EXPORT
  export LLVM_PROFILE_FILE=/dev/null
  cargo test --locked --test conformance -- --exact "${selected[@]}"
}
if [[ "$POSTBOX_BACKEND" == candidate ]]; then
  if [[ "${1:-}" == test ]]; then run_selected "$@"; exit 0; fi
  unset LLVM_PROFILE_FILE POSTBOX_PROFILES
  run_conformance
  exit 0
fi
test -f "../Postbox/Sources/SwiftPMGenerated/SyncIndexBindings.swift"
python3 scripts/baseline.py
work="$PWD/.build/postbox-conformance"
mkdir -p "$work"
if [[ "${POSTBOX_ISOLATED_BUILD:-0}" == 1 ]]; then
  work="$(mktemp -d "$work/isolated.XXXXXXXX")"
fi
export CARGO_TARGET_DIR="$work/rust"
peers="../Postbox/Tests/FixturePeers.swift"
if ! cmp -s "$peers" TestSupport/adapter/FixturePeers.swift; then cp "$peers" TestSupport/adapter/FixturePeers.swift; fi
swift build --package-path TestSupport --build-system native --scratch-path "$work/swift" -j 8 -Xswiftc -enable-testing -Xswiftc -profile-generate -Xswiftc -profile-coverage-mapping
export POSTBOX_SWIFT="$work/swift/debug/PostboxProbe"
if [[ "${1:-}" == test ]]; then run_selected "$@"; exit 0; fi
if [[ "${1:-}" == targets ]]; then exec python3 scripts/individual.py; fi
if [[ "${1:-}" == regressions ]]; then exec cargo test --locked --test regressions; fi
if [[ "$POSTBOX_BACKEND" == both ]]; then
  unset POSTBOX_PROFILES POSTBOX_EXPORT
  export LLVM_PROFILE_FILE=/dev/null
  exec cargo test --locked --test conformance
fi
profiles="$(mktemp -d "$work/profiles.XXXXXXXX")"
export POSTBOX_PROFILES="$profiles"
run_conformance
if [[ "${1:-}" == coverage || "${1:-}" == strict ]]; then
  cargo test --locked --test swift_guards -- --ignored --test-threads=2
fi
python3 scripts/measure.py "$profiles" "$work/swift/debug"
python3 scripts/classify.py
cargo run --locked --quiet --example adjusted
result=0
if [[ "${1:-}" == strict ]]; then
  python3 -B scripts/check_api_profiles.py "$profiles" "$POSTBOX_SWIFT" > "$profiles/api-profiles.csv" || result=1
fi
if [[ "${POSTBOX_KEEP_RAW:-0}" != 1 ]]; then
  find "$profiles" -type f \( -name '*.profraw' -o -name '*.completed' -o -name 'profiles.txt' \) -delete
fi
printf 'Profile directory %s\n' "$profiles"
if [[ "${1:-}" == strict ]]; then
  python3 -B scripts/verify_references.py --strict || result=1
  python3 -B scripts/test_verify_public_api.py || result=1
  python3 -B scripts/verify_public_api.py --strict || result=1
  python3 -B scripts/verify_migrations.py --strict || result=1
  python3 -B scripts/verify_storage_format.py --strict || result=1
  python3 scripts/progress.py --strict || result=1
  cargo test --locked --test regressions || result=1
  exit "$result"
fi
python3 scripts/progress.py
