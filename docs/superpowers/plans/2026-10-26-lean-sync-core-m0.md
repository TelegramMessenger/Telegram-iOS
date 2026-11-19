# Lean sync core, phase M0 (infrastructure) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A trivial Lean core is built from source by Bazel, linked into TelegramCore on iOS and macOS with a
tree-shaken standard library and a trimmed runtime, proved, called from `TelegramCoreTests`, and buildable by SwiftPM
for Telegram-Mac.

**Architecture:** The Lean release (pinned, checksummed) runs inside Bazel actions: one action per Lean module turns the
package's modules and the standard library's import closure into C, a Lean program (the shaker) walks the compiled IR
from the exported roots and writes the one initializer the app runs, and a second Lean program (the bindings generator)
writes the C exports, the header and the Swift wrappers. The Lean runtime, libuv and mimalloc are vendored C/C++ in
`third-party/lean-runtime`. Proofs are checked by an action that every build depends on.

**Tech Stack:** Lean 4 v4.34.1, Bazel 9.2.0 (rules_cc, rules_swift, rules_apple), Python 3 (build driver), C/C++20,
Swift 6.4, SwiftPM.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (sections 2, 10, 11, 12 "M0"; owner decisions
1–5 in section 1). The spike recipe and its traps: memory note `project_lean_core_ios_spike`.

## Global Constraints

- Work in the worktree `/Users/isaac/build/telegram/telegram-ios/.claude/worktrees/state-sync`, branch
  `refactor/state-sync`. Absolute paths; never `cd`; never `git checkout`/`restore`/`reset`/`stash`. Commit each task;
  never push.
- The controller runs every Bazel and Make.py build and test; a subagent never does (it edits and reports).
- TelegramCore and Postbox import no UIKit/Display. Swift is compiled with `-warnings-as-errors`.
- Every external download carries a checksum. Generated code is never checked in; SwiftPM reads a gitignored,
  locally generated copy (as `submodules/TelegramApi/generate-swiftpm.sh` does).
- Lean is v4.34.1 everywhere: release `lean-4.34.1-darwin_aarch64.tar.zst`,
  sha256 `65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866`, commit
  `5045d0056413266e57c625dcd7c365b10e377c52`. Nothing may resolve `lean` through elan's default toolchain (on this
  machine elan's `stable` is v4.35.0, whose `.olean` headers v4.34.1 rejects).
- Linked Lean modules: total functions only (no `partial`), no `IO`, no `Float`, no module-level `initialize`;
  `@[export]` functions take no `@&` parameters; imports only `Init`, `Std.Data.HashMap*`, `Std.Data.HashSet*` and the
  package's own linked modules; proofs live in `Proofs/`.
- The C ABI seen by Swift uses `void *` for every Lean object; only C files include `lean.h`. Exports take owned
  arguments (Lean's default); the Swift side increments a value it keeps before passing it.
- `Nat` crosses the boundary as `uint64_t` / Swift `UInt64` (a `Nat` ≥ 2^64 is truncated; the core never makes one).
- The runtime is built with `-DLEAN_MULTI_THREAD` (without it start-up blocks forever in `uv_run`), without GMP, with
  OpenSSL stubbed, with mimalloc v3.4.4 (the version Lean's CMake pins), libuv v1.48.0, and a
  `lean_initialize_runtime_module` that does not call `initialize_process`, `initialize_stack_overflow` or
  `initialize_libuv`.
- Budgets (spec section 11): the core's share under 0.5 MB stripped, its start-up under 1 ms.
- Avoid the Swift 6.4 `[weak x]`-in-a-local-closure-that-captures-a-`var` shape (root `CLAUDE.md`).
- Bazel on the host: `/Users/isaac/build/telegram/telegram-ios/.claude/worktrees/state-sync/build-input/bazel-9.2.0-darwin-arm64`
  (below: `$BAZEL`). The app and iOS tests go through
  `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build|test`.

## Review Focus

1. A standard-library constant reached only through a closure or a partial application (`toString` passed to `map`):
   the shaker must follow IR `pap` references, not only calls. Pinned: `describeAll` in Task 6 and Task 7.
2. Two accounts initializing at once: `LeanSyncCore.ensureInitialized()` racing on two threads must initialize exactly
   once. Pinned: `testInitializationIsIdempotentAcrossThreads` (Task 7).
3. The last reference to a handle dropped on another thread than the one that made it: the Swift object is released
   once, there. Pinned: `testHandleReleasedOnAnotherThread` (Task 7).
4. A `Nat` at the top of the `uint64_t` range (a bignum inside Lean above 2^63) crossing both ways. Pinned:
   `testNatRoundTripsAtTheTopOfUInt64` (Task 7).
5. A machine whose elan default is another Lean version running the SwiftPM script: it must refuse, not generate C
   that the vendored runtime miscompiles. Pinned: Task 8 step 4.

---

### Task 1: Vendored Lean runtime

**Files:**
- Create: `third-party/lean-runtime/lean/` — from lean4 at commit `5045d00…`: `src/runtime/` (all `.cpp`, `.h`,
  `uv/`), `src/include/lean/{lean.h,lean_libuv.h,lean_gmp.h}` → `lean/include/lean/`, the `src/util/` headers the
  runtime includes (`alloc.h`, `io.h`, `macros.h` and whatever the compile asks for) → `lean/util/`.
- Create: `third-party/lean-runtime/lean/include/lean/{config.h,version.h,mimalloc.h}`, `lean/githash.h`.
- Create: `third-party/lean-runtime/libuv/` (v1.48.0, commit `e9f29cb`: `include/`, `src/*.c`, `src/unix/` darwin and
  common files only), `third-party/lean-runtime/mimalloc/` (v3.4.4: `include/`, `src/`), `mimalloc/lean_static.cpp`.
- Create: `third-party/lean-runtime/BUILD`, `VENDOR.md`, `runtime_lean_exports.txt`,
  `tests/runtime_init_test.c`, `tests/check_runtime_exports.py`.

**Interfaces:**
- Produces: `//third-party/lean-runtime:lean_runtime` (cc_library; headers `lean/lean.h` etc. under include path
  `third-party/lean-runtime/lean/include`), `:runtime_lean_exports.txt` (exported file: the C names of Lean-implemented
  functions the runtime calls, one per line, sorted).

- [ ] **Step 1: Write the failing test** `tests/runtime_init_test.c` (a `cc_test` named `LeanRuntimeInitTests`):

```c
// In a fresh process: no SIGSEGV/SIGBUS handler before or after start-up, no extra thread, and an
// object allocates and frees.
int main(void) {
    struct sigaction before, after;
    sigaction(SIGSEGV, NULL, &before);
    unsigned threads_before = thread_count();          // task_threads(mach_task_self(), …)
    lean_initialize_runtime_module();
    lean_io_mark_end_initialization();
    sigaction(SIGSEGV, NULL, &after);
    CHECK(after.sa_handler == SIG_DFL && before.sa_handler == SIG_DFL);
    CHECK(thread_count() == threads_before);            // no libuv loop thread
    lean_object *o = lean_alloc_ctor(0, 1, 0);
    lean_ctor_set(o, 0, lean_box(7));
    CHECK(lean_unbox(lean_ctor_get(o, 0)) == 7);
    lean_dec(o);
    puts("PASS");
    return 0;
}
```

`lean_initialize_runtime_module` is not declared in `lean.h`; the test declares it.

- [ ] **Step 2: Run it to see it fail**

Run: `$BAZEL test //third-party/lean-runtime:LeanRuntimeInitTests --test_output=errors`
Expected: FAIL (no BUILD yet: "no such package").

- [ ] **Step 3: Vendor and build.** Copy the sources (from the clones in the spike's
  `scratchpad/lean-spike/vendor/` or fresh `git clone --depth 1 --branch <tag>`; verify the commits). Local edits,
  each recorded in `VENDOR.md` with what and why:
  - `runtime/debug.cpp`: `if (system(buffer.str().c_str()) == 0)` → `if (false)` (iOS has no `system()`);
  - `runtime/init_module.cpp`: `lean_initialize_runtime_module` drops `initialize_process()`,
    `initialize_stack_overflow()`, `initialize_libuv()` (no process set-up, no SIGSEGV/SIGBUS handler competing with a
    crash reporter, no libuv loop thread);
  - `runtime/openssl.cpp` → replaced by its own `#else` branch (no OpenSSL);
  - `config.h` = the toolchain's `include/lean/config.h` (with `LEAN_MIMALLOC`), `version.h` = the toolchain's,
    `mimalloc.h` = mimalloc v3.4.4's `include/mimalloc.h`, `githash.h` = `#define LEAN_GITHASH "5045d00…"` (full hash);
  - `mimalloc/lean_static.cpp` = `#include "src/static.c"` (Lean's CMake compiles `static.c` as C++).

  `BUILD`: `cc_library(name = "libuv")`, `cc_library(name = "mimalloc", srcs = ["mimalloc/lean_static.cpp"], …)` with
  copts `-std=c++20 -DMI_SHARED_LIB -DMI_SHARED_LIB_EXPORT -O3 -DNDEBUG -DMI_WIN_NOREDIRECT -DMI_SECURE=0 -w`,
  `cc_library(name = "lean_runtime")` with copts
  `-std=c++20 -O3 -DNDEBUG -DLEAN_EXPORTING -DLEAN_MULTI_THREAD -D__CLANG__
  -fvisibility=hidden -fvisibility-inlines-hidden -ffp-contract=off -w`, `defines = ["LEAN_MULTI_THREAD"]` (so every
  dependent's C sees it), `includes = ["lean/include"]`, deps `:libuv`, `:mimalloc`, `linkopts = ["-lc++"]` if Bazel
  does not add it. No GMP (`USE_GMP` off: Lean's `mpn.cpp`). Optimized in every configuration, like quickjs-ng.

- [ ] **Step 4: Run it to see it pass**

Run: `$BAZEL test //third-party/lean-runtime:LeanRuntimeInitTests --test_output=errors`
Expected: PASS.

- [ ] **Step 5: The runtime's Lean-implemented calls.** Write `tests/check_runtime_exports.py`: run `nm -u` and
  `nm -U` over the three archives (`$(locations …)` of a `filegroup` with `output_group = "archive"`, or the
  `cc_library`'s `.a`), take the undefined `_lean_*` and `_l_*` symbols that none of them defines, strip the leading
  `_`, sort, and compare with `runtime_lean_exports.txt`; on mismatch print the expected file. Register it as
  `sh_test(name = "RuntimeLeanExportsTest")` running `python3`. Generate the file with the script's `--write` mode.

Run: `$BAZEL test //third-party/lean-runtime:RuntimeLeanExportsTest --test_output=errors`
Expected: PASS; the file lists the IO-error constructors (`lean_mk_io_user_error` and its siblings) and nothing from
libuv or mimalloc.

- [ ] **Step 6: Commit** (`git add third-party/lean-runtime`; message "Lean runtime: vendored, trimmed start-up").

### Task 2: Lean toolchain in Bazel, `lean_library`, the first module and the proof check

**Files:**
- Modify: `MODULE.bazel` (an `http_archive` named `lean_toolchain`).
- Create: `build-system/lean/{lean_toolchain.BUILD,lean.bzl,lean_build.py,BUILD}`,
  `build-system/lean/tests/test_lean_build.py`.
- Create: `submodules/TelegramCore/SyncCore/{lean-toolchain,lakefile.lean,BUILD,.gitignore}`,
  `SyncCore/Sequence.lean`, `Proofs/Sequence.lean`, `Proofs/Trailing.txt`, `Tools/AxiomCheck.lean`.

**Interfaces:**
- Produces (`build-system/lean/lean.bzl`):
  - `LeanInfo` provider: `modules` (list of module names), `oleans` (depset of files), `olean_root` (the output
    directory to put on `LEAN_PATH`), `c_files` (depset).
  - `lean_library(name, srcs, deps = [], root = ".")`: one action per module, in `srcs` order, running
    `lean_build.py compile-module`; outputs `<module path>.olean`, `.ilean`, `.c`.
  - `lean_proof_check(name, srcs, deps, trailing)`: elaborates `srcs` (no C), then runs `Tools/AxiomCheck.lean`; output
    `<name>.stamp`.
- Produces (`lean_build.py compile-module --lean BIN --root DIR --src FILE --olean OUT --ilean OUT [--c OUT]
  --lean-path DIRS [--allowed-imports PREFIXES] [--stdlib-modules FILE]`): runs
  `BIN --root=DIR -o OUT.olean -i OUT.ilean [-c OUT.c] FILE` with `LEAN_PATH=DIRS`; fails when the module imports
  anything outside `--allowed-imports` (comma-separated module prefixes); `--stdlib-modules` is used from Task 4 on.
- Produces (`SyncCore/Sequence.lean`, namespace `SyncCore`): `structure Span where last : Nat; count : Nat`,
  `inductive SpanClass | alreadyApplied | apply | gap`, `def classify (localValue : Nat) (afterHole : Bool)
  (span : Span) : SpanClass`, with the rule of `SequenceSpan.classify`
  (`submodules/TelegramCore/Sources/State/Sync/SyncSequencing.swift:43`) written as `localValue + span.count =
  span.last` (not `last - count`, which truncates in `Nat`).

- [ ] **Step 1: The toolchain repository.** `MODULE.bazel`:

```starlark
http_archive(
    name = "lean_toolchain",
    urls = ["https://github.com/leanprover/lean4/releases/download/v4.34.1/lean-4.34.1-darwin_aarch64.tar.zst"],
    sha256 = "65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866",
    strip_prefix = "lean-4.34.1-darwin_aarch64",
    build_file = "//build-system/lean:lean_toolchain.BUILD",
)
```

  `lean_toolchain.BUILD` exports `bin/lean` and filegroups `runtime_libs` (`lib/*.dylib`), `stdlib_oleans`
  (`lib/lean/Init*`, `lib/lean/Std*`, recursive), `compiler_oleans` (`lib/lean/Lean*`, for the tools in Tasks 4–5),
  `stdlib_sources` (`src/lean/Init*`, `src/lean/Std*`). Check the archive's top directory before relying on
  `strip_prefix`.

  `build-system/lean/BUILD` gets `genrule(name = "lean_version", tools = ["@lean_toolchain//:bin/lean",
  "@lean_toolchain//:runtime_libs"], outs = ["lean_version.txt"], cmd = "$(execpath …) --version > $@")`.

Run: `$BAZEL build //build-system/lean:lean_version && cat bazel-bin/build-system/lean/lean_version.txt`
Expected: `Lean (version 4.34.1, arm64-apple-darwin…, commit 5045d0056413…, Release)`.

- [ ] **Step 2: Write the failing tests.** `Proofs/Sequence.lean` states (and proves; the proofs are the test):

```lean
theorem classify_alreadyApplied_iff : classify l h s = .alreadyApplied ↔ s.last ≤ l
theorem classify_apply_iff : classify l h s = .apply ↔ (l < s.last ∧ h = false ∧ l + s.count = s.last)
theorem classify_apply_advances : classify l h s = .apply → l < s.last
```

  `Tools/AxiomCheck.lean` (run with `lean --run`): imports the proof modules given on the command line, and for every
  theorem whose name starts with `Proofs.` fails unless `Lean.collectAxioms` returns a subset of
  `{propext, Classical.choice, Quot.sound}`, or the theorem is listed in `Proofs/Trailing.txt` (liveness theorems
  allowed to trail, owner decision 4; empty in M0). It prints each failing theorem with its axioms.
  `build-system/lean/tests/test_lean_build.py`: `test_import_outside_the_allowed_prefixes_fails` and
  `test_allowed_imports_pass` on a two-line fixture module (call the import check function directly).

Run: `$BAZEL build //submodules/TelegramCore/SyncCore:SyncCoreProofsCheck` and
`python3 -m unittest discover -s build-system/lean/tests`
Expected: both FAIL (no rule, no module, no driver yet).

- [ ] **Step 3: Implement** `lean.bzl`, `lean_build.py compile-module` and its import check, `SyncCore/Sequence.lean`,
  the proofs, and the package `BUILD`:
  `lean_library(name = "SyncCoreLean", srcs = ["SyncCore/Sequence.lean"], allowed imports `Init,Std.Data.HashMap,
  Std.Data.HashSet,SyncCore`)` and `lean_proof_check(name = "SyncCoreProofsCheck", srcs = ["Proofs/Sequence.lean"],
  deps = [":SyncCoreLean"], trailing = "Proofs/Trailing.txt")`. `lakefile.lean` declares the same modules for editing
  with elan (`lean-toolchain` = `leanprover/lean4:v4.34.1`); `.gitignore` has `.lake/`.

- [ ] **Step 4: Run the tests to see them pass, then a mutant.**

Run: `$BAZEL build //submodules/TelegramCore/SyncCore:SyncCoreProofsCheck //submodules/TelegramCore/SyncCore:SyncCoreLean`
and `python3 -m unittest discover -s build-system/lean/tests`
Expected: PASS. Then replace one proof with `sorry` (scratch edit): the check fails naming the theorem and `sorryAx`;
restore by copy and re-run: PASS.

- [ ] **Step 5: Commit** ("Lean sync core: toolchain, lean_library, Sequence and its proofs").

### Task 3: The standard library as C

**Files:**
- Create: `build-system/lean/{lean_stdlib.bzl,closure.py}`, `build-system/lean/tests/test_closure.py` (+ a fixture
  tree under `tests/fixtures/closure/`).
- Modify: `MODULE.bazel` (`lean_stdlib_modules` repository rule), `build-system/lean/lean.bzl` (`lean_stdlib_c`),
  `build-system/lean/lean_build.py` (`stdlib-module`, `closure` subcommands), `build-system/lean/BUILD`
  (`cc_library(name = "lean_stdlib")`).

**Interfaces:**
- Produces: `@lean_stdlib_modules//:modules.bzl` with `LEAN_STDLIB_MODULES` (sorted module names of the import closure
  of `Init`, `Std.Data.HashMap`, `Std.Data.HashSet`); `//build-system/lean:lean_stdlib` (cc_library of one C file per
  module, copts `-O3 -DNDEBUG -fstack-clash-protection -ffp-contract=off -fdata-sections -ffunction-sections -w`,
  deps `//third-party/lean-runtime:lean_runtime`).
- Produces: `lean_build.py stdlib-module --lean BIN --sysroot DIR --module NAME --c OUT`: `lean -c` of the module from
  `DIR/src/lean`, then every `static lean_object* _init_l_` at line start becomes `lean_object* _init_l_` (so the
  shaker's initializer can call them); fails if the module's C defines `initialize_<Module>` but the rewrite count does
  not equal the number of `l_X = _init_l_X();` lines in its initializers.
- Produces: `lean_build.py closure --sysroot DIR --roots A,B,…` printing one module per line (the spike's
  `closure.py` logic: `import`, `public import`, `meta import`, `import all`, stopping at the first non-header line).

- [ ] **Step 1: Write the failing tests** `test_closure.py`: on the fixture tree (`A` imports `B` and `public import C`,
  `C` has `meta import D`, `E` unreachable) the closure of `A` is `[A, B, C, D]`; a comment block containing
  `import X` is ignored.

Run: `python3 -m unittest discover -s build-system/lean/tests`
Expected: FAIL (no `closure.py`).

- [ ] **Step 2: Implement** `closure.py`, the repository rule (reads `@lean_toolchain` files through `Label`s, runs
  `python3 closure.py`, writes `modules.bzl` and an empty `BUILD`), `lean_stdlib_c` (one action per module, declared
  outputs `<Module>.c`, tools `@lean_toolchain//:bin/lean` with `runtime_libs`, `stdlib_oleans`, `stdlib_sources`), and
  the `cc_library`.

- [ ] **Step 3: Run the tests and the build.**

Run: `python3 -m unittest discover -s build-system/lean/tests` then `$BAZEL build //build-system/lean:lean_stdlib`
Expected: tests PASS; the build compiles about 790 C files (the spike's closure of `Init` and `Std.Data.HashMap` was
783) and `grep -c '^static lean_object\* _init_l_'` over the generated C prints 0 for every file.

- [ ] **Step 4: Commit** ("Lean sync core: the standard library as C").

### Task 4: The shaker

**Files:**
- Create: `submodules/TelegramCore/SyncCore/Tools/Shaker.lean`, `Tools/check_eager_agreement.py`.
- Modify: `submodules/TelegramCore/SyncCore/BUILD`, `build-system/lean/lean.bzl` (`lean_shaker` rule),
  `build-system/lean/lean_build.py` (`--stdlib-modules`: in the package's own C, every
  `res = initialize_<M>(builtin);` with `M` a standard-library module becomes
  `res = lean_sync_core_stdlib_init(builtin);`).

**Interfaces:**
- Consumes: `LeanInfo` (Task 2), `LEAN_STDLIB_MODULES` and the stdlib C (Task 3), `runtime_lean_exports.txt` (Task 1).
- Produces: `lean --run Tools/Shaker.lean -- --modules M1,M2,… --runtime-exports FILE --out-c FILE --out-list FILE
  [--all-eager FILE]` and the rule `lean_shaker(name, lib, runtime_exports)` with outputs
  `lean_sync_core_stdlib_init.c` and `eager_globals.txt`. The C file defines
  `lean_object* lean_sync_core_stdlib_init(uint8_t builtin)`: once (a static flag), for each eager standard-library
  constant reachable from the roots, in initialization order, `l_X = _init_l_X(); lean_mark_persistent(l_X);`, then
  returns `lean_io_result_mk_ok(lean_box(0))`. `eager_globals.txt` lists those `l_X`, one per line.

The algorithm (the decisions; the Lean API is the builder's):
1. Load the environment of `--modules` with `importModules (loadExts := true)` after `enableInitializersExecution`
   (`main` must be `unsafe`), search path set to the toolchain's prefix explicitly (never `findSysroot`, which asks
   elan's default `lean`).
2. Roots: every declaration of the package's modules with an export name, plus every standard-library declaration whose
   export name is in `--runtime-exports`.
3. Reachability over IR (`Lean.IR.findEnvDecl`): follow every constant an `FnBody` mentions (`Expr.fap`, `Expr.pap`,
   and constants in any other position), transitively.
4. Eager constants: read `emitDeclInit` and its callers in the toolchain's `src/lean/Lean/Compiler/IR/EmitC.lean` and
   mirror exactly which declarations the module initializer assigns with `_init_` (in v4.34.1: arity-0 declarations
   that are not extracted closed terms, which `lean_obj_once` initializes lazily, and not `[init]` declarations).
   A reachable `[init]`/IO-initialized declaration fails the shaker with its name (unsupported in M0).
5. Order: modules in `env.header.moduleNames` order, declarations in the order `EmitC` emits their initialization.

- [ ] **Step 1: Write the failing test** `check_eager_agreement.py` (an `sh_test`, `EagerAgreementTest`): for every
  standard-library module, the shaker's `--all-eager` output (every module's eager constants in order, reachable or not)
  equals, in order, the `l_X = _init_l_X();` lines of that module's generated C. It prints the first module that
  disagrees.

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:EagerAgreementTest --test_output=errors`
Expected: FAIL (no shaker).

- [ ] **Step 2: Implement** `Shaker.lean`, `lean_shaker`, and the `--stdlib-modules` rewrite (it must count its
  rewrites and fail if a stdlib initializer call remains in the package's C).

- [ ] **Step 3: Run the test to see it pass.**

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:EagerAgreementTest --test_output=errors`
Expected: PASS for all modules. For `SyncCore.Sequence` alone, `eager_globals.txt` may be empty (no reachable stdlib
constant); that is correct, and Task 5 pins a non-empty case. The shaker's log names zero reachable `[init]`
declarations for this core (and, in Task 5, for `describe`, `describeAll` and the `Std.HashMap` paths). If it names
one, stop and report it: supporting IO-initialized constants is a design change, not a step to improvise.

- [ ] **Step 4: Commit** ("Lean sync core: the IR-level shaker").

### Task 5: The core skeleton, the bindings generator and the host C

**Files:**
- Create: `submodules/TelegramCore/SyncCore/SyncCore/{Core.lean,Smoke.lean}`, `Proofs/Core.lean`,
  `Bindings/{Spec.lean,Generator.lean,Main.lean}`, `Host/{lean_sync_core_host.h,lean_sync_core_host.c}`,
  `Host/tests/bindings_smoke_test.c`.
- Modify: `submodules/TelegramCore/SyncCore/BUILD`, `build-system/lean/lean.bzl` (`lean_bindings` rule).

**Interfaces:**
- Produces (Lean, namespace `SyncCore`):
  - `Handle` (the `NonemptyType` pattern, implemented as a Lean external object), with an `Inhabited` instance so
    generated accessors are total;
  - `inductive Input | ping (n : Nat) | hold (h : Handle)`, `inductive Effect | pong (n : Nat) | release (h : Handle)`,
    `structure Core where pings : Nat`, `def initialCore : Core`,
    `def step (c : Core) (i : Input) : Core × Array Effect`
    (`ping n` → pings + 1 and `#[.pong (n + 1)]`; `hold h` → unchanged and `#[.release h]`);
  - `def describe (n : Nat) : String := toString n ++ "/" ++ toString System.Platform.numBits`,
    `def describeAll (ns : Array Nat) : String := ",".intercalate (ns.toList.map toString)`.
- Produces (`Bindings/Spec.lean`): the binding spec as data: `toLean := [Input, Span]` (Swift builds them),
  `toSwift := [Effect, SpanClass]` (Swift reads them), `opaqueRefs := [Core]` (Swift holds, never reads),
  `functions := [initialCore, step, classify, describe, describeAll]`.
- Produces (generator outputs, from `lean --run Bindings/Main.lean -- --out-lean F --out-h F --out-swift F`):
  - `SyncCoreExport.lean` (module `SyncCoreExport`): `@[export]` wrappers. C names: `sync_core_mk_<Type>_<ctor>`,
    `sync_core_tag_<Type>` (`uint32_t`, constructor index), `sync_core_get_<Type>_<ctor>_<field>`,
    `sync_core_array_<Elem>_empty(uint64_t capacity)` / `_push` / `_size` / `_get`, `sync_core_fn_<function>`.
    Type mapping: `Nat` ↔ `uint64_t` (`Nat.toUInt64` / `UInt64.toNat`), `Bool` ↔ `uint8_t`, `UIntN` ↔ `uintN_t`,
    `String` ↔ object (`lean_mk_string` / `lean_string_cstr` in the host C), `Array T`, structures and inductives
    ↔ object, `Handle` ↔ object, opaque refs ↔ object. A product result (`Core × Array Effect`) is returned through
    `sync_core_fn_step(void *core, void *input, void **second)`, the first component as the return value.
  - `SyncCoreBindings.h`: those functions with `void *` for objects.
  - `SyncCoreBindings.swift`: `struct SyncCoreSpan { var last: UInt64; var count: UInt64 }`,
    `enum SyncCoreSpanClass { case alreadyApplied, apply, gap }`, `enum SyncCoreInput { case ping(n: UInt64);
    case hold(h: AnyObject) }`, `enum SyncCoreEffect { case pong(n: UInt64); case release(h: AnyObject) }`,
    `final class SyncCoreCoreRef` (owns its object; `deinit` releases it), and
    `func syncCoreInitialCore() -> SyncCoreCoreRef`, `func syncCoreStep(_ core: SyncCoreCoreRef, _ input: SyncCoreInput)
    -> [SyncCoreEffect]` (replaces the ref's object by the new state, so a uniquely held state is updated in place),
    `func syncCoreClassify(localValue: UInt64, afterHole: Bool, span: SyncCoreSpan) -> SyncCoreSpanClass`,
    `func syncCoreDescribe(_ n: UInt64) -> String`, `func syncCoreDescribeAll(_ ns: [UInt64]) -> String`.
- Produces (`Host/lean_sync_core_host.h`, no `lean.h` included):

```c
typedef void (*lean_sync_core_release_fn)(void *swift_object);
// Idempotent and thread-safe (pthread_once): trimmed runtime start-up, lean_sync_core_stdlib_init, the package
// modules' initializers, lean_io_mark_end_initialization, the handle class. Returns 0, or 1 if a Lean
// initializer failed (it prints why).
int lean_sync_core_initialize(lean_sync_core_release_fn release);
void *lean_sync_core_handle_make(void *retained_swift_object);  // takes over one retain
void *lean_sync_core_handle_get(void *handle);                  // borrowed object, unretained Swift pointer
void *lean_sync_core_string_make(const char *utf8);
const char *lean_sync_core_string_utf8(void *string);           // borrowed
void lean_sync_core_inc(void *object);
void lean_sync_core_dec(void *object);
```

- Produces (BUILD): `lean_library(name = "SyncCoreLean", srcs = [Sequence, Core, Smoke])`,
  `lean_bindings(name = "SyncCoreBindings")`, `lean_library(name = "SyncCoreExportLean")` over the generated module,
  `lean_shaker(name = "SyncCoreShaken")` over both, and `cc_library(name = "SyncCoreC")` (all generated package C,
  `lean_sync_core_stdlib_init.c`, `Host/lean_sync_core_host.c`; deps `//build-system/lean:lean_stdlib`,
  `//third-party/lean-runtime:lean_runtime`; same copts as `lean_stdlib`). The bindings action also takes
  `:SyncCoreProofsCheck`'s stamp as an input, so no build succeeds with a failing proof. (The spec has the proofs
  as "a separate test target, run in CI"; `.gitlab-ci.yml` has no test stage, so the check gates every build, which
  CI runs. `SyncCoreProofsCheck` stays buildable on its own.)

- [ ] **Step 1: Write the failing tests.** `Proofs/Core.lean`:
  `theorem step_pings_monotone : c.pings ≤ (step c i).1.pings` and
  `theorem step_ping : step c (.ping n) = ({ pings := c.pings + 1 }, #[.pong (n + 1)])`.
  `Host/tests/bindings_smoke_test.c` (`cc_test` `SyncCoreBindingsSmokeTests`): initialize; `step(initialCore,
  ping 41)` gives one effect with tag `pong` and `n` 42; `describe(1234567)` is `"1234567/64"`;
  `describeAll([1,2,3])` is `"1,2,3"`; a handle made from a counter struct comes back from `hold` → `release` as the
  same pointer, and dropping every reference calls the release function exactly once.

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreBindingsSmokeTests --test_output=errors`
Expected: FAIL (nothing generated yet).

- [ ] **Step 2: Implement** the core modules, their proofs, the generator (reads constructors and fields with
  `Lean.Meta` over the spec's types; rejects a field type outside the mapping with its name), `lean_bindings`, the host
  C, and the BUILD wiring. Add `Proofs/Core.lean` to `SyncCoreProofsCheck`.

- [ ] **Step 3: Run the tests to see them pass.**

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreBindingsSmokeTests //submodules/TelegramCore/SyncCore:EagerAgreementTest --test_output=errors`
Expected: PASS. `eager_globals.txt` now contains `l_System_Platform_numBits` and the private `Nat.reprArray` constant
(`l___private_Init_Data_Repr_0__Nat_reprArray`), the two the spike found. `describe` and `describeAll` pass only
because the shaker initialized those two: without the generated initializer this test dies with SIGSEGV (the spike's
exit 139). A crash here is a shaker defect, not a bindings one.

- [ ] **Step 4: Commit** ("Lean sync core: skeleton, bindings generator, host C").

### Task 6: The budget and the shaker checked against the linker

**Files:**
- Create: `submodules/TelegramCore/SyncCore/Budget/{probe.c,baseline.c,check_budget.py}`.
- Modify: `submodules/TelegramCore/SyncCore/BUILD`.

**Interfaces:**
- Consumes: `:SyncCoreC`, `:SyncCoreShaken`'s `eager_globals.txt`.
- Produces: `sh_test(name = "SyncCoreBudgetTest")` (all checks, start-up time included), and
  `genrule(name = "SyncCoreBudgetGate")`: `tools = [":probe", ":baseline"]` (built for the exec platform, macOS), runs
  `check_budget.py --deterministic` (size, linker agreement and the strings; no timing, which a loaded build machine
  would make flaky) and writes `sync_core_budget_gate.h`, a header holding one comment. Task 7's `LeanSyncCoreC` lists
  it in `hdrs`, so every app build, CI's included, enforces the budget and the shaker's agreement with the linker (the
  spec's "checked in CI as the export lists are"). The host size stands in for the device's: the spike measured them
  within 1% (408 KB device, 410 KB macOS). Cost: the gate compiles the core and the ~790 stdlib C files a second time,
  for the exec platform, on every clean build (about 20 s with 16 jobs in the spike, cached afterwards); that is not a
  regression to chase. Every build runs the gate; where it falls within the build is Bazel's choice.

- [ ] **Step 1: Write the failing test** `check_budget.py`, given the unstripped `probe` and `baseline` `cc_binary`s
  (`-Wl,-dead_strip`) and `eager_globals.txt`:
  - strips copies of both (`strip`), and fails when `size(probe) - size(baseline) >= 512 * 1024`;
  - runs `probe`, which prints `init_ns=<n>` (`clock_gettime_nsec_np(CLOCK_UPTIME_RAW)` around
    `lean_sync_core_initialize`) and the results of `describe(1234567)` and `describeAll([1,2,3])`; fails when
    `n >= 1_000_000` or the strings differ from `1234567/64` and `1,2,3`;
  - lists the probe's data symbols (`nm -m`: sections `__DATA,__data|__bss|__common`) named `_l_…`, drops the
    package's own (`_l_SyncCore…`) and the lazy closed terms (`…___closed__…`), and fails if any is missing from
    `eager_globals.txt` (an uninitialized constant the linker kept).
  It prints the three numbers either way.

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreBudgetTest --test_output=all`
Expected: FAIL (no probe).

- [ ] **Step 2: Implement** `probe.c`, `baseline.c` (the same `main` without Lean) and the BUILD targets.

- [ ] **Step 3: Run it to see it pass, then a mutant.**

Run: `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreBudgetTest --test_output=all`
Expected: PASS, with the spike's order of magnitude (about 0.3 MB, under 0.15 ms). Then drop
`l_System_Platform_numBits` from the generated initializer (scratch: a `--drop` debug flag on the shaker, or a
hand-edited copy): the test fails naming it. Restore and re-run: PASS.

- [ ] **Step 4: Commit** ("Lean sync core: budget and linker check of the shaker").

### Task 7: TelegramCore links the core

**Files:**
- Create: `submodules/TelegramCore/Sources/State/Core/LeanSyncCore.swift`,
  `submodules/TelegramCore/Tests/SyncCore/{LeanSequenceSpanTests.swift,LeanCoreSmokeTests.swift}`.
- Modify: `submodules/TelegramCore/SyncCore/BUILD` (`objc_library(name = "LeanSyncCoreC", module_name =
  "LeanSyncCoreC", enable_modules = True, hdrs = [the generated header, Host/lean_sync_core_host.h,
  ":SyncCoreBudgetGate"], deps =
  [":SyncCoreC"], visibility = ["//submodules/TelegramCore:__pkg__"])`), `submodules/TelegramCore/BUILD` (dep
  `//submodules/TelegramCore/SyncCore:LeanSyncCoreC`; `srcs` += the generated `SyncCoreBindings.swift`; the glob
  excludes `Sources/**/SwiftPMGenerated/**`).

**Interfaces:**
- Consumes: Task 5's generated Swift API and host header.
- Produces: `enum LeanSyncCore { static func ensureInitialized() }` in TelegramCore (internal): a `static let` whose
  initializer calls `lean_sync_core_initialize` with a C release function that does
  `Unmanaged<AnyObject>.fromOpaque(p).release()`, and `preconditionFailure`s on a non-zero result. The generated Swift
  calls `LeanSyncCore.ensureInitialized()` before its first Lean call, so callers need not. Files that use the C module
  write `internal import LeanSyncCoreC`.

- [ ] **Step 1: Write the failing tests.**

```swift
final class LeanSequenceSpanTests: XCTestCase {
    func testClassifyMatchesSequenceSpan() {
        for local in Int32(0) ... 40 { for last in Int32(0) ... 40 { for count in Int32(0) ... 5 {
            for afterHole in [false, true] {
                let swift = SequenceSpan(end: last, count: count).classify(local: local, afterHole: afterHole)
                let lean = syncCoreClassify(localValue: UInt64(local), afterHole: afterHole,
                                            span: SyncCoreSpan(last: UInt64(last), count: UInt64(count)))
                XCTAssertEqual(name(swift), name(lean), "local \(local) last \(last) count \(count) afterHole \(afterHole)")
            }
        }}}
    }
}
```

  (`name(_:)` maps each enum to `"alreadyApplied"`, `"apply"`, `"gap"`.) `LeanCoreSmokeTests`:
  - `testPingAdvances`: two `ping`s from `syncCoreInitialCore()` give `pong(n + 1)` each;
  - `testHandleRoundTripsAndIsReleased`: `hold(object)` gives `release(h)` with `h === object`; after the effects and
    the core are dropped, a `weak` reference to `object` is nil;
  - `testHandleReleasedOnAnotherThread`: the core and effects are made on the test thread and dropped inside a
    `DispatchQueue.global().sync`; the weak reference is nil afterwards;
  - `testNatRoundTripsAtTheTopOfUInt64`: `ping(UInt64.max - 1)` gives `pong(UInt64.max)`; `ping(1 << 40)` gives
    `pong((1 << 40) + 1)`;
  - `testStdlibConstantsReachableFromTheCoreAreInitialized`: `syncCoreDescribe(1234567) == "1234567/64"` and
    `syncCoreDescribeAll([1, 2, 3]) == "1,2,3"`;
  - `testInitializationIsIdempotentAcrossThreads`: `DispatchQueue.concurrentPerform(iterations: 8) { _ in
    LeanSyncCore.ensureInitialized() }`, then a `ping` works;
  - `testStepsOnASerialQueueAcrossThreads`: 1000 `ping`s, each in its own `queue.async` on one serial queue, then
    `sync`; the last `pong` is 1000 + the first `n`.

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: FAIL to build (`syncCoreClassify` unknown).

- [ ] **Step 2: Implement** `LeanSyncCore.swift` and the BUILD changes.

- [ ] **Step 3: Run the tests to see them pass.**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: `Executed 766 tests, with 1 test skipped and 0 failures` (the 758 of today plus the 8 new). Confirm in the
log that `LeanCoreSmokeTests` started (a failed bundle can print green: memory `feedback_failed_bundle_prints_green`).

- [ ] **Step 4: Commit** ("TelegramCore: link the Lean sync core").

### Task 8: SwiftPM for Telegram-Mac

**Files:**
- Create: `third-party/lean-runtime/Package.swift` (package `LeanRuntime`, C/C++ targets `LeanUV`, `LeanMimalloc`,
  `LeanRuntime` with the copts of Task 1 as `cSettings`/`cxxSettings`, `.macOS(.v10_15)`, `.iOS(.v15)`),
  `submodules/TelegramCore/SyncCore/Package.swift` (package `LeanSyncCore`, C target `LeanSyncCoreC` at
  `SwiftPMGenerated/`, depending on `LeanRuntime`), `submodules/TelegramCore/SyncCore/generate-swiftpm.sh`.
- Modify: `submodules/TelegramCore/Package.swift` (dependency on `LeanSyncCore`), `.macOS(.v10_13)` → `.macOS(.v10_15)`
  in `submodules/TelegramCore/Package.swift`, `submodules/Postbox/Package.swift`, `submodules/SSignalKit/Package.swift`
  (owner: Telegram-Mac moves to 10.15); `.gitignore` (`submodules/TelegramCore/SyncCore/SwiftPMGenerated/`,
  `submodules/TelegramCore/Sources/State/Core/SwiftPMGenerated/`).

**Interfaces:**
- Consumes: `lean_build.py` (`compile-module`, `stdlib-module`, `closure`), `Tools/Shaker.lean`, `Bindings/Main.lean`.
- Produces: `generate-swiftpm.sh`, which runs the same steps as Bazel with the toolchain at
  `$LEAN_TOOLCHAIN` (default `~/.elan/toolchains/leanprover--lean4---v4.34.1`) and writes the package C, the stdlib C,
  the shaken initializer, the host C and the header into `SyncCore/SwiftPMGenerated/`, and `SyncCoreBindings.swift`
  into `Sources/State/Core/SwiftPMGenerated/`.

- [ ] **Step 1: Baseline.** Generate TelegramApi's SwiftPM copy (`bash submodules/TelegramApi/generate-swiftpm.sh`)
  and run `swift build --package-path submodules/TelegramCore` before any change. Record whether it builds; if it does
  not, record the first error, and Step 5 verifies the two new packages and the generated sources only.

- [ ] **Step 2: Implement** the packages, the script and the platform changes. The script starts with a version check:
  `"$LEAN_TOOLCHAIN/bin/lean" --version` must contain `version 4.34.1` and the commit `5045d00`, else it exits 1 with
  "Lean v4.34.1 is required at $LEAN_TOOLCHAIN".

- [ ] **Step 3: Run it.**

Run: `bash submodules/TelegramCore/SyncCore/generate-swiftpm.sh && swift build --package-path submodules/TelegramCore/SyncCore`
then `swift build --package-path submodules/TelegramCore/SyncCore --triple x86_64-apple-macosx10.15`
Expected: both builds succeed (arm64 and Intel 10.15).

- [ ] **Step 4: The wrong-toolchain refusal.**

  Make a fake toolchain in the scratchpad: `<scratch>/fake-lean/bin/lean`, an executable script that prints
  `Lean (version 4.35.0, arm64-apple-darwin, commit 0000000, Release)`.

Run: `LEAN_TOOLCHAIN=<scratch>/fake-lean bash submodules/TelegramCore/SyncCore/generate-swiftpm.sh; echo "exit $?"`
Expected: `Lean v4.34.1 is required …` and `exit 1`; nothing under `SwiftPMGenerated/` changed.

- [ ] **Step 5: TelegramCore's package.** If Step 1's baseline built: `swift build --package-path
  submodules/TelegramCore` builds again. Either way, `git status --short` shows no generated file.

- [ ] **Step 6: Commit** ("Lean sync core: SwiftPM packages for Telegram-Mac; macOS 10.15").

### Task 9: The gates, the size in the app, the notes

**Files:**
- Create: `docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`,
  `submodules/TelegramCore/SyncCore/CLAUDE.md`.
- Modify: root `CLAUDE.md` ("Subsystem guides": one entry for the Lean sync core pointing to
  `submodules/TelegramCore/SyncCore/CLAUDE.md` and the spec).

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: The matrix script.** `verify-matrix.sh` runs, logging each to `build-input/`: the debug app build and
  `TelegramCoreTests` (`run-make.sh build|test`), `PostboxTests` (the Make.py
  `--target //submodules/Postbox:PostboxTests`
  command), the `release_sim_arm64` app build, and the `-Osize`/WMO build (the release_sim bazel command with
  `-c opt --ios_multi_cpus=sim_arm64 --features=swift.opt_uses_wmo --features=swift.opt_uses_osize`), then the host
  targets (`$BAZEL test //third-party/lean-runtime/... //submodules/TelegramCore/SyncCore/...`) and
  `python3 -m unittest discover -s build-system/lean/tests`. It prints each step's exit status and test counts.

- [ ] **Step 2: Run it.**

Run: `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`
Expected: every step exits 0; TelegramCoreTests 766/0 (1 skipped), PostboxTests 236/0; the release build links
(TelegramCoreFramework's export list is computed with the Lean archives inside: no client references a Lean symbol).

- [ ] **Step 3: The truth runs.** Run seeds 1–5000, then `TRUTH_SHAPE=large` and `TRUTH_TIMING=jitter` 1–1000 with
  `docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh` (M0 changes no sync code; the spec's gates
  still apply). Expected: no failing seed, as in the last runs
  (`docs/superpowers/reports/2026-10-25-state-sync-truth-run.md`).

- [ ] **Step 4: The size in the app.** Compare the stripped `TelegramCoreFramework` binary of the `release_sim_arm64`
  `.ipa` with the same build at the commit before Task 1 (unzip both `.ipa`s, `strip -x` copies, `stat -f %z`).
  Expected: the difference is under 0.5 MB; record it in the commit message and in `SyncCore/CLAUDE.md`.

- [ ] **Step 5: The notes.** `SyncCore/CLAUDE.md`: the layout (linked modules, proofs, tools, generated outputs),
  how a new type crosses the boundary (add it to `Bindings/Spec.lean`; the mapping table), the rules of the Global
  Constraints that do not show up as build errors (no `partial`/`IO`/module `initialize` in linked modules, no `@&` on
  exports, imports limited, proofs in `Proofs/`, `Proofs/Trailing.txt` only for liveness theorems), the runtime's local
  edits and why (pointing at `third-party/lean-runtime/VENDOR.md`), the shaker's guarantee and its two tests, the
  budget, `generate-swiftpm.sh` and the pinned toolchain (elan's default is not used), and the first-build download
  (562 MB, then cached). The root `CLAUDE.md` entry is one or two lines.

- [ ] **Step 6: Commit** ("Lean sync core M0: verification and notes").
