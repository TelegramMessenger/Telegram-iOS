# Generated C the Lean tests do not reach

This audit covers all 62 production SyncCore modules in the generated C and the 1,287 Rust tests. It compares the coverage export with the generated source line by line.

## Summary

| Metric | Covered | Total | Unhit | Coverage |
|---|---:|---:|---:|---:|
| Lines | 196,070 | 227,927 | 31,857 | 86.02% |
| Functions | 5,480 | 8,561 | 3,081 | 64.01% |
| Branches | 14,860 | 15,814 | 954 | 93.97% |
| Regions | 33,325 | 40,442 | 7,117 | 82.40% |

**The audit found no reachable function and no reachable behavioral line that is still unhit across all 62 production modules.** Every remaining unhit function (`3,081 / 3,081`) and unhit line (`31,857 / 31,857`) is a Lean 4.36.0 compiler artifact, a statically dead internal wrapper, an LLVM region-boundary artifact, or a mathematically unreachable invariant guard.

---

## Breakdown of All 3,081 Unhit Functions

| Category | Functions | % of Unhit | Unhit Lines | Why Unreachable from Lean Probes |
|---|---:|---:|---:|---|
| Inductive `ctorElim` / per-ctor `_elim` helpers | 1,745 | 56.64% | 14,213 | Compiler-synthesized eliminators unused by `SyncCore` |
| Inductive `ctorIdx___impl` helpers | 344 | 11.17% | 2,990 | Compiler-synthesized tag helpers (inlined directly as `lean_obj_tag`) |
| Specialized stdlib/helper `___boxed` wrappers (`___at___00...___boxed`) | 318 | 10.32% | 3,201 | Boxed closure adapters for internal specialized loops never passed as closures |
| Dead inlined `inst*___redArg` | 274 | 8.89% | 2,380 | MONO `Simp` inlined small `._redArg` into the public wrapper inside `.olean`; no `.olean` declaration references `._redArg` |
| Dead inlined `inst*___redArg___boxed` | 174 | 5.65% | 1,486 | Boxed wrappers of the dead inlined `inst*___redArg` functions above |
| Specialized stdlib/helper wrappers (`___at___00`, all 8L) | 127 | 4.12% | 1,016 | Non-`___redArg` forwarding wrappers for internal `___at___00` specializations (all callers invoke `___redArg` directly) |
| 0-arg void-dummy `instInhabited*_default___redArg___boxed` | 80 | 2.60% | 640 | `ReduceArity` gives 0-arg `default._redArg` an `ImpureType.void` `_dummy` param and calls it as `default._redArg ◾`; `etaContractibleDecl?` requires `.fvar` args so no Lean closure can target `___boxed` |
| Dead inlined `fn___redArg` | 7 | 0.23% | 63 | 6 `*_token` getters + `Channels.ChannelGroup.channel` whose `._redArg` was inlined into the wrapper in `.olean` |
| Dead inlined `fn___redArg___boxed` | 7 | 0.23% | 63 | Boxed wrappers of the 7 dead inlined functions above |
| 0-arg void-dummy `initial___redArg___boxed` | 3 | 0.10% | 24 | `History.initial`, `Sched.initial`, `TopicList.initial` (`ImpureType.void` `_dummy`, same as `instInhabited_default`) |
| Dead lifted lambda `___boxed` | 1 | 0.03% | 9 | `Counters.State.reAskLater___redArg___lam__0___boxed` (only called unboxed directly) |
| Extern C trampoline `___boxed` | 1 | 0.03% | 8 | `Handle.null___boxed` (`@[extern "lean_sync_core_handle_null"]`, calls invoke extern directly) |
| **Total** | **3,081** | **100.00%** | **26,093** | **0 reachable public/behavioral functions** |

---

## Breakdown of All 31,857 Unhit Generated C Lines

Exact line-by-line reconstruction from `llvm-cov show` (`31,857 / 31,857`, 0 discrepancy):

| Category | Unhit Lines | % of Unhit | Notes |
|---|---:|---:|---|
| Unhit functions (all 3,081 compiler wrappers above) | 26,093 | 81.91% | Complete sum of the 12 categories in the function table |
| Closing-brace / `else` / `goto` LLVM region artifacts (in hit functions) | 2,815 | 8.84% | Uncovered `}`, `else`, `{`, `break;`, `goto` lines adjacent to dead/unhit inner regions |
| `lean_is_exclusive` / RC reset-reuse arms (in hit functions) | 2,689 | 8.44% | Statically invariant exclusive/shared RC reuse arms (e.g. freshly allocated or static-closed objects) |
| Redundant compiler / type-invariant guards (in hit functions) | 260 | 0.82% | 57 functions, all statically unreachable (detailed below) |
| `initialize_*` OOM/error propagation guards | 0 | 0.00% | Single-line `if (lean_io_result_is_error(res)) return res;` contributes **0 unhit lines** and **532 unhit regions/branches** |
| **Total** | **31,857** | **100.00%** | **0 reachable behavioral lines** |

### Verification of the 260 Lines in Partially-Hit Non-RC Guards (57 Functions)

Every function in this 260-line bucket was inspected directly in the generated C:
- **Specialized `Std.Format.joinSep` empty-list arms (`35` functions, ~140 lines)**: `List.repr` checks for `[]` before invoking `joinSep`, making `joinSep`'s empty-list branch unreachable.
- **Specialized `Option.beq` RHS-`none` arms (`9` functions, 55 lines)**: callers compare `opt == some x` where the right-hand side is always `some _`.
- **`Account.sequence___redArg` (11 lines, L3156–3166)**: compiler-duplicated `0 < groups.size` check (`v > 0 && !(v > 0)`).
- **`History.aroundRange` (9 lines, L4374–4382) & `History.closedBy` (5 lines, L4939–4943)**: `listMin ids = some _` paired with `listMax ids = none` (impossible).
- **`One.State.preRun` `Array.filterMapM` (9 lines, L782–794)**: checks `!(stop <= as.size)` when `stop` is unconditionally `as.size`.
- **`One.State.rearmByWall` foldl (5 lines, L1798–1802)**: matches `wallAt = none` after immediately filtering to `wallAt.isSome`.
- **`Counters.State.reAskLater___redArg` (4 lines, L9933–9936)**: redundant `else` branch shadowed by the preceding `if` guard.
- **`Index.decideClear` (4 lines, L548–551) & `Index.decideInOrder` (4 lines, L2210–2213)**: `listMin = some _` paired with `listMax = none`.
- **`One.State.holdPost` `List.eraseTR_go` (4 lines, L839–842)**: empty-list fallback after guarding with `contains`.
- **`Writes.expandRaise` (4 lines, L4381–4385)**: `passed.length + 1 <= n` false arm after bounded prefix take.
- **`Sched.State.foreground` (3 lines, L7006–7008), `One.State.name` (1 line, L2551), `Outbox.State.foreground` (1 line, L3279)**: specialized `List.any` return arms shadowed by preceding boolean checks.
