#!/bin/bash
# Generates the SwiftPM copy of the Lean sync core's generated sources:
#   SwiftPMGenerated/src      the package's C, the standard library's C, the shaken initializer, the C wrappers (the
#                             core's and the index's), the host
#   SwiftPMGenerated/include  the C headers Swift imports (generated: the core's and the index's) and the host header
#   ../Sources/State/Core/SwiftPMGenerated/SyncCoreBindings.swift
#   ../../Postbox/Sources/SwiftPMGenerated/SyncIndexBindings.swift (the index's decisions, Bindings/IndexSpec.lean)
#
# Bazel never reads these: it generates its own copy on every build (BUILD, build-system/lean/lean.bzl). SwiftPM
# consumers do, TelegramCore/Package.swift (which Telegram-Mac builds) among them. The copy is gitignored, the Lean
# sources being the source of truth: run this before a SwiftPM build, and again after the Lean sources, the bindings
# spec or the toolchain change. It runs the same driver as Bazel (build-system/lean/lean_build.py), the proof check
# included, with the pinned toolchain at $LEAN_TOOLCHAIN, which `bazel run //submodules/TelegramCore/SyncCore:generate_swiftpm`
# sets to Bazel's release (MODULE.bazel, lean_toolchain).
set -euo pipefail

package="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$package/../../.." && pwd)"
toolchain="${LEAN_TOOLCHAIN:?run it as bazel run //submodules/TelegramCore/SyncCore:generate_swiftpm, or set LEAN_TOOLCHAIN to the pinned release}"
lean="$toolchain/bin/lean"

version="$("$lean" --version 2>/dev/null || true)"
case "$version" in
    *"version 4.36.0,"*"commit 611c117"*) ;;
    *)
        echo "Lean v4.36.0 is required at $toolchain" >&2
        exit 1
        ;;
esac

driver="$repo/build-system/lean/lean_build.py"
work="$package/.swiftpm-work"
roots="Init,Std.Data.HashMap,Std.Data.HashSet"
mkdir -p "$work"
rm -rf "$work/olean" "$work/c" "$work/gen" "$work/stdlib-c"
mkdir -p "$work/olean" "$work/c" "$work/gen" "$work/stdlib-c"

python3 "$driver" closure --sysroot "$toolchain" --roots "$roots" > "$work/stdlib-modules.txt"
allowed="Init,Std.Data.HashMap,Std.Data.HashSet,SyncCore"

compile() {  # compile <root> <module path> [c] [the modules listed after it, comma-separated]
    local root="$1" path="$2"
    local c_args=()
    if [ "${3:-}" = c ]; then
        c_args=(--c "$work/c/${path//\//.}.c" --allowed-imports "$allowed" --stdlib-modules "$work/stdlib-modules.txt")
    fi
    if [ -n "${4:-}" ]; then
        c_args+=(--later-modules "$4")
    fi
    python3 "$driver" compile-module --lean "$lean" --root "$root" --src "$root/$path.lean" \
        --olean "$work/olean/$path.olean" --ilean "$work/olean/$path.ilean" --lean-path "$work/olean" ${c_args[@]+"${c_args[@]}"}
}

later_than() {  # later_than <index> <module path>...: the modules after <index>, as Lean names, comma-separated
    local index="$1"
    shift
    local names=()
    local module
    for module in "${@:$((index + 2))}"; do
        names+=("${module//\//.}")
    done
    (IFS=,; echo "${names[*]-}")
}

# The module lists are BUILD's own (`srcs` of SyncCoreLean, SyncCoreProofsCheck and BindingsLean, in their order), so
# the copy cannot fall behind the machines Bazel builds (it had: M5c to M7 added five machines it did not compile).
srcs_of() {  # srcs_of <target name>: the target's .lean sources, without the extension
    python3 - "$package/BUILD" "$1" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
match = re.search(r'name = "%s",.*?srcs = \[(.*?)\]' % re.escape(sys.argv[2]), text, re.S)
if not match:
    sys.exit("no srcs for %s in BUILD" % sys.argv[2])
for path in re.findall(r'"([^"]+)\.lean"', match.group(1)):
    print(path)
PY
}
core_modules=($(srcs_of SyncCoreLean))
proof_modules=($(srcs_of SyncCoreProofsCheck))
binding_modules=($(srcs_of BindingsLean))
for index in "${!core_modules[@]}"; do
    compile "$package" "${core_modules[$index]}" c "$(later_than "$index" "${core_modules[@]}")"
done
for index in "${!proof_modules[@]}"; do
    compile "$package" "${proof_modules[$index]}" "" "$(later_than "$index" "${proof_modules[@]}")"
done
for index in "${!binding_modules[@]}"; do
    compile "$package" "${binding_modules[$index]}" "" "$(later_than "$index" "${binding_modules[@]}")"
done
proof_names=()
for module in "${proof_modules[@]}"; do
    proof_names+=("${module//\//.}")
done
LEAN_PATH="$work/olean" "$lean" --run "$package/Tools/AxiomCheck.lean" --sysroot "$toolchain" \
    --trailing "$package/Proofs/Trailing.txt" --out "$work/axioms.stamp" "${proof_names[@]}"

LEAN_PATH="$work/olean" "$lean" --run "$package/Bindings/Main.lean" --sysroot "$toolchain" \
    --out-lean "$work/gen/SyncCoreExport.lean" --out-h "$work/gen/SyncCoreBindings.h" \
    --out-c "$work/gen/SyncCoreBindings.c" --out-swift "$work/gen/SyncCoreBindings.swift"
compile "$work/gen" SyncCoreExport c

# The index's bindings (Postbox's decisions): their spec is a top-level module of the Bindings/ root (BUILD's
# IndexBindingsLean), their export compiled and shaken with the core's.
compile "$package/Bindings" IndexSpec
LEAN_PATH="$work/olean" "$lean" --run "$package/Bindings/Main.lean" --sysroot "$toolchain" \
    --spec-module IndexSpec --spec Bindings.indexSpec \
    --out-lean "$work/gen/SyncIndexExport.lean" --out-h "$work/gen/SyncIndexBindings.h" \
    --out-c "$work/gen/SyncIndexBindings.c" --out-swift "$work/gen/SyncIndexBindings.swift"
compile "$work/gen" SyncIndexExport c

xargs -P "$(sysctl -n hw.ncpu)" -I{} python3 "$driver" stdlib-module --lean "$lean" --sysroot "$toolchain" \
    --module {} --c "$work/stdlib-c/{}.c" < "$work/stdlib-modules.txt"

LEAN_PATH="$work/olean" "$lean" --run "$package/Tools/Shaker.lean" --sysroot "$toolchain" \
    --modules "$(IFS=,; for module in "${core_modules[@]}"; do printf '%s,' "${module//\//.}"; done)SyncCoreExport,SyncIndexExport" \
    --runtime-exports "$repo/third-party/lean-runtime/runtime_lean_exports.txt" --stdlib-c "$work/stdlib-c" \
    --out-c "$work/gen/lean_sync_core_stdlib_init.c" --out-list "$work/gen/eager_globals.txt"

out="$package/SwiftPMGenerated"
swift_out="$package/../Sources/State/Core/SwiftPMGenerated"
postbox_swift_out="$repo/submodules/Postbox/Sources/SwiftPMGenerated"
rm -rf "$out" "$swift_out" "$postbox_swift_out"
mkdir -p "$out/src" "$out/include" "$swift_out" "$postbox_swift_out"
cp "$work"/c/*.c "$work"/stdlib-c/*.c "$work/gen/SyncCoreBindings.c" "$work/gen/SyncIndexBindings.c" \
    "$work/gen/lean_sync_core_stdlib_init.c" "$package/Host/lean_sync_core_host.c" "$out/src/"
cp "$work/gen/SyncCoreBindings.h" "$work/gen/SyncIndexBindings.h" "$package/Host/lean_sync_core_host.h" "$out/include/"
cp "$work/gen/SyncCoreBindings.swift" "$swift_out/"
cp "$work/gen/SyncIndexBindings.swift" "$postbox_swift_out/"
echo "generate-swiftpm.sh: $(ls "$out/src" | wc -l | tr -d ' ') C files in $out, the Swift bindings in $swift_out" \
    "and $postbox_swift_out"
