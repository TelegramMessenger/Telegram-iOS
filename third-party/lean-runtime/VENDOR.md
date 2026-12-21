# Lean runtime (vendored for the sync core)

The C/C++ runtime that the Lean sync core (`submodules/TelegramCore/SyncCore`) runs on, with the two libraries it
needs. Design: `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`, section 11. The Lean code itself and the
standard library are compiled to C by Bazel on every build (`build-system/lean/`); only the runtime is vendored.

| Directory | Source | Version |
|---|---|---|
| `lean/runtime/`, `lean/include/lean/{lean.h,lean_libuv.h,lean_gmp.h}`, `lean/util/{alloc,io,macros}.h` | github.com/leanprover/lean4 `src/runtime`, `src/include/lean`, `src/util` | v4.36.0, `611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9` |
| `libuv/` (`include/`, `src/*.c`, the darwin and common `src/unix/*.c`, as libuv's CMake builds them for Apple) | github.com/libuv/libuv | v1.53.0 |
| `mimalloc/` (`include/`, `src/`) | github.com/microsoft/mimalloc | v3.7.2 |

The toolchain's version must match: the Lean release that generates the C (`MODULE.bazel`, `lean_toolchain`) is the
same v4.36.0, and `lean.h` here is byte-identical to the release's `include/lean/lean.h`. Upgrading Lean means
upgrading all of this together, re-applying the changes below, and re-running `//third-party/lean-runtime/...` and
`//submodules/TelegramCore/SyncCore/...`.

## Files that upstream generates (fixed here)

- `lean/include/lean/config.h` and `version.h`: the v4.36.0 release's `include/lean/` copies (`LEAN_MIMALLOC` on).
- `lean/include/lean/mimalloc.h`: mimalloc v3.7.2's `include/mimalloc.h`, where Lean's CMake copies it.
- `lean/githash.h`: `LEAN_GITHASH`, the commit above (CMake writes it upstream).
- `mimalloc/lean_static.cpp`: `#include "src/static.c"`; Lean's CMake compiles `static.c` as C++.

Build configuration (`BUILD`): no GMP (Lean's own `mpn.cpp`), `LEAN_MULTI_THREAD` as a define on `lean_runtime`, so
every C file compiled against `lean.h` sees it. **Without it, `lthread` runs its function inline and start-up never
returns** from `uv_run` (the spike's first simulator run hung there).

## SwiftPM

`Package.swift` builds the same three libraries for SwiftPM consumers (Telegram-Mac, through
`submodules/TelegramCore/SyncCore/Package.swift`). SwiftPM compiles each target's public headers as a Clang module,
so each `include/` has a `module.modulemap` exposing only what consumers use (`lean/lean.h`, `uv.h`, `mimalloc.h`):
otherwise the module would pull in `lean_gmp.h` (GMP is off) and libuv's other platforms' headers. Bazel does not use
them.

## Changes

1. **`lean/runtime/debug.cpp`: no `system()`.** The interactive debugger hook calls `system("gdb …")`, which iOS
   does not have (`'system' is unavailable: not available on iOS`); the condition is `if (false)`.
2. **`lean/runtime/init_module.cpp`: a trimmed start-up.** `lean_initialize_runtime_module` no longer calls
   `initialize_process()`, `initialize_stack_overflow()` or `initialize_libuv()`. The stack-overflow detector
   installs a SIGSEGV/SIGBUS handler when none is set, which would compete with a crash reporter depending on which
   starts first; `initialize_libuv` starts the libuv loop thread; the core does no process or libuv work.
   `finalize_runtime_module` is unchanged and never called by the app.
3. **`lean/runtime/openssl.cpp`: no OpenSSL.** Only the file's own non-OpenSSL (`#else`) branch.
4. **`lean/runtime/io.cpp`: SIGPIPE is left alone.** `initialize_io` set it to `SIG_IGN` for the whole process; the
   app sets no SIGPIPE disposition today and the core does no I/O, so start-up no longer changes it.

5. **`lean/runtime/object.cpp`: macOS 10.13 once cells.** When the deployment target predates macOS 11,
   a mutex and condition variable provide the once-cell wait and wake operations. Different cells share
   the condition variable, so unlock wakes all waiters and each rechecks its own cell. The mutex is
   released before running the initializer, which can initialize other cells.
6. **`lean/runtime/mimalloc.cpp`: mimalloc 3.7.2 lazy theap init.** On macOS with mimalloc 3.7.2 (`MI_THEAP_INITASNULL`),
   uninitialized threads have `_mi_theap_default() == NULL` rather than `&_mi_theap_empty`, so `lean_alloc_small_object_core`
   initializes `tls->mi_theap_default = mi_theap_get_default()` when it still holds the empty sentinel.
7. **`lean/runtime/platform.cpp`: export `lean_get_githash`.** Upstream 4.36.0 omitted `LEAN_EXPORT` on
   `lean_get_githash`, hiding the symbol under `-fvisibility=hidden` when linking `LeanSyncCoreC` into `SharedCore`.

`LeanRuntimeInitTests` pins changes 2 and 4 (no SIGSEGV/SIGBUS handler, SIGPIPE unchanged, no new thread) in a fresh
process, linked with stubs of the standard library's functions (`tests/make_stdlib_stubs.py`): start-up calls
`lean_stream_of_handle`, which Lean's `Init.System.IO` implements.

## The runtime's calls into Lean

`runtime_lean_exports.txt` lists the 29 functions the standard library implements and the runtime calls (I/O-error
constructors, `lean_io_eprintln`, `lean_io_error_to_string`, `lean_list_to_array`, `lean_array_to_list_impl`,
`lean_stream_of_handle`). The sync core's shaker takes them as roots, so whatever standard-library constants they
reach are initialized. `RuntimeLeanExportsTest` recomputes the list from the archives (undefined `lean_*`/`l_*`
symbols that none of the three defines) and fails when it is stale; `tests/check_runtime_exports.py --write
runtime_lean_exports.txt <archives>` rewrites it.
