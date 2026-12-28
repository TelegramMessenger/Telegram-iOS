# Generated branch outcomes at 3c1574a8b6

The unchanged 1,477-test suite reproduced 14,869 of 15,814 generated branch directions. Its compiled and interpreted traces matched. The [baseline](checks/branch-baseline.tsv) records all 945 unobserved directions across 944 conditions. Both directions at One/Step.c line 784 were absent. The [geometry](checks/branch-geometry.tsv) pins all 62 generated C files, their LLVM branch coordinates and module denominators. Source locations refer to the pinned SyncCore tree. A declaration identifies the owner of a specialization. It does not establish that every internal outcome of the declaration ran.

The [delta](branch-evidence.tsv) joins the baseline by module, generated line, column and missing direction. The [bounded cases](checks/branch-cases.tsv) link 81 observations to source definitions and 26 Rust tests. To inspect the checks that ran, use the Rust test ID as the key under `traces` in [assertions.json](assertions.json). The values are successful calls by source file, line and column in each mode. A batch can reuse a check. Cases and branch directions have different denominators.

## Changes

| Generated module | Missing before | Newly observed | Remaining |
|---|---:|---:|---:|
| Account/Step | 72 | 2 | 70 |
| One/Step | 71 | 1 | 70 |
| Counters/Step | 60 | 0 | 60 |
| One/Hold | 57 | 1 | 56 |
| One/Launch | 35 | 1 | 34 |
| Sync | 35 | 0 | 35 |
| All 62 modules | 945 | 5 | 940 |

The two [account](tests/branch_account.rs) hits at Step.c lines 8740 and 8763 are the false directions of the exclusivity and reuse checks in `State.finish`. The test consumes or retains a prior queue and supplies empty or nonempty events. Rust checks the old snapshot, running custom operation, idle transition, ordered dispatch and exact status effect. Those two directions represent one sharing decision. The app and extension histories separately stage both write orders through Model.World and real account steps. They check stale writes, slice widths one through three, event preservation and restarts. The stale reset writer is a separate production Writes call. This is a deterministic transaction schedule, with no live store or concurrent network clients.

The [withdrawal adapter](Probes/Branchwithdraw.lean) calls One.Hold, One.Launch, One.Step and One.Host APIs. Their overlapping imports reach the already initialized arms at Hold.c line 4281, Launch.c line 2837 and Step.c line 5042. These three hits concern initialization only. [Rust](tests/branch_withdraw.rs) independently enumerates all four-action words over two preload wants, two matching withdrawals and one wrong-source withdrawal. Both policies and two release causes give 2,500 schedules. Checks include the kept order, the hold flag, timer ownership, stale cap, repeated start, phase, empty inbox, reoffers, release and post-release silence. This exercises the direct hold interface. The [mixed One histories](tests/branch_one.rs) also cover the integrated queue, page replacement, paced commits, expiration and transfer of held work. The injected history timer and pre-launch resume state are synthetic boundary fixtures.

The [counter histories](tests/branch_counters.rs) compare states and ordered effects across ten histories, each with and without retained values. They include backoff competition, read replacement, competing fills, late callbacks and settlement after departure. In particular a visible ended key stays silent on unconfirmed stats. At Counters/Step.c lines 9567, 9585, 9699 and 9707–9708 the join receives zero, including the visible ended case. The false direction at 9800 remains open.

The [routing tests](tests/branch_sync.rs) check all eleven domain snapshots and tagged effects after every move. Sixty moves in four ownership modes plus three seeded interleavings in two modes give 600 transitions. All 22 missing Sync ownership directions inspect the result wrapper from a child step. Retaining a parent input or snapshot does not retain that intermediate wrapper. [Page tests](tests/branch_pages.rs) check 1,920 ordered page and hint combinations and 512 close decisions over interior hole subsets, send-time values, spaces and channel flags. The latter supply the view after a concurrent store directly.

## Residual directions

| Kind | Open | Evidence and limits |
|---|---:|---|
| Ownership | 566 | 245 exclusive and 321 shared directions. The baseline records the exclusivity check and its object origin, including intermediate calls and constructor fields. Reuse can repeat one check. Alias reachability remains unproved. |
| Import error | 236 | Each row identifies the initializer whose error would propagate. No runtime failure was injected. |
| Repeated initialization | 24 | Module-local already-initialized guards. Repeated API use alone need not reenter initialization. |
| Formatting | 70 | Empty-input cases in derived Repr joinSep and its specialized fold. The ledger identifies the declaring type. Diagnostic output is separate from machine behavior. |
| Option comparison | 18 | Generic comparisons retain two right-side none checks even at call sites constructing some. Each row names the operands. |
| Specialized flag | 14 | Caller filtering, short-circuiting, or a literal constrains a forwarded boolean. The ledger gives the controlling C locations or Lean branch. |
| Source implication | 12 | Four paired minimum and maximum results on identical IDs, two filtered request constructors, three filterMap bounds outcomes, one filtered wall deadline, one guarded erase and one natural-number successor bound. |

All 940 directions remain in the denominator. The code review gives local reasons to investigate reachability. It does not formally establish dead code. Generated helper coverage, finite source guards, unbounded histories and future implementation parity remain separate.

## Verification

Run `python3 -B checks/branches.py` to check saved evidence and `python3 -B checks/branch_evidence_tests.py` for seven damaged-evidence controls. After the [full sweeps](BEHAVIOR.md#reproduce), `python3 -B checks/branches.py --fresh` exports all directions from LLVM and checks geometry, conditions, exact outcomes, per-module totals and both trace sets. An unexpected miss outside the baseline fails verification. `python3 -B checks/branch_controls.py` runs eight clean cases followed by isolated observation faults. Each must fail its own Rust equality check. The two cases with new directions also require isolated clean profiles hitting those coordinates. These profiles and simulated faults stay out of the full measurement.
