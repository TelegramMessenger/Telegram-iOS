# PostboxRust recovery and compatibility audit

## Existing coverage

- **D03, schema migration.** The [migration matrix](migrations.md) maps all 13 registered transitions from 12 through 25. `P3M-CHAIN-STEP` checks the intermediate versions and progress. `P3M-OPEN-12TO25`, `P3M-OPEN-19TO25`, and `P3M-ENC-21TO25` exercise full opens with populated fixtures. `P3M-21TO22` checks that the standalone step commits version 22 in place and returns a nil replacement path. `P3M-INTERRUPT` checks rollback of the v22 history and tag rekey. [D03 cases](../tests/domains/phase3_migrations.rs)
- **D03, compatibility.** `P3M-VERSION-BOUNDS` checks that temporary and read-only opens reject explicit versions 11 and 26 with no progress and preserve the source preferences. `P3M-ISOLATE` checks that a v22 copy can upgrade and write while the live source retains its original version and rows. `P3M-IDEMPOTENT` checks nil-version initialization and quiet opens at 25. [D03 cases](../tests/domains/phase3_migrations.rs)
- **D02, recovery.** `D02-recovery` checks the three-failure threshold, permission exclusion, and successful owner reset. `D02-recovery-policy` checks SQLite result classes and the scoped file set removed during cleanup. `D02-recovery-unavailable` checks a WAL-only fixture and stale handles. The rotation snapshot cases cover four source configurations at ten phases. `WAL-RECOVER` checks recovery of a damaged main-file schema from committed WAL frames. [Counter](../tests/domains/storage.rs), [recovery and snapshots](../tests/domains/recovery.rs), [WAL](../tests/domains/walnext.rs)

## Added Rust cases

Every operation expects protocol status `ok` and an empty event list. An `error` in an open result is a Postbox observation within that reply. Values shown as `""` are present zero-length blobs. `null` represents an absent row.

| Case ID | Domain | Exact expected outcomes |
|---|---|---|
| `REC-V12-ROLLBACK` | D03, migration rollback | The initial and reopened raw inspections both return `[12,7777,2,"","00ff",1,"80","cafe"]`. In query order, the observations include t30 count 2 and its values at `01` and `0100`, t31 count 1 and its value at `02`, and the preference at `ff`. Closing the uncommitted 12→13 migration reports `[12,[]]`. |
| `REC-V24-ROLLBACK` | D03, migration rollback | The initial and reopened raw inspections both return `[24,7777,"0002","000000002a00000065000000",false,1,false,"","00ff"]`. The legacy t8 inclusion and t9 chat record survive. The t10 reindex marker and archive t59 marker are absent, and t59 contains exactly its original empty root marker. Preference `24` stays `00ff`. Closing the uncommitted 24→25 migration reports `[24,[]]`. |
| `REC-NONOWNER-SCHEMA` | D03, compatibility | A writable non-owner requesting encryption of the plaintext v23 store returns `["error",[]]`. A raw keyless inspection returns `[23,7777,"00ff","",null,null,null]`. A writable non-owner allowing plaintext returns `["open",[]]`, reads `"00ff"` and `""`, stores `"80"` at `2301`, and closes. The next keyless inspection returns `[25,7777,"00ff","","80","",""]`, including the empty reindex and archive sync markers. A read-only open then returns `["open",[]]` and reads `"80"`. The write and both explicit closes return `true`. |
| `REC-NONOWNER-FAILURES` | D02, open-failure recovery | Two simulated EIO observations and one EPERM observation return `[[false,1],[false,2],[false,2]]`, where each pair is `[permitsWipe,count]`. After a process restart, a writable non-owner open returns `[[true,false,2]]` and a writable owner open returns `[[true,true,0]]`, in `[opened,removalEnabled,count]` order. The scans after each open both return `[[["01","00ff"],["0100",""]]]`. The fixture commit and restart return `[]`. |

The new assertions are in [recovery_boundaries.rs](../tests/domains/recovery_boundaries.rs). The existing [migration](../TestSupport/adapter/Phase3Migrations.swift) and [storage](../TestSupport/adapter/Storage.swift) adapter operations provide the observations. The two rollback cases close an uncommitted connection and inspect it through another connection. The failure-counter case crosses a process boundary and drives the counter directly with synthetic errno inputs.

[Page recovery](page-crash.md) adds three actual process exits and two isolated file damage cases for the 22-to-23 migration.

## Remaining evidence gaps

- **Interruption across every schema boundary.** REC-INPLACE covers all 12 in-place steps with unchanged schema, master client and adjacent preference values after an uncommitted close. Populated rollback fixtures also cover 12→13, 22→23, and 24→25. Version 21 has a standalone upgrade. A process exit between any two committed schema steps remains a separate scenario. The current `p3mig` adapter can close an in-place step before commit. Its standalone and full-chain operations return after the operation completes, so they provide no process-exit observation at the internal commit boundary.
- **Writable opens on unsupported versions.** The existing rejection assertions exercise temporary and read-only opens. A non-temporary v11 or v26 open reaches a Swift assertion in Debug and a drop path with assertions disabled. The portable compatibility expectation for those modes remains undecided. [Version dispatch](../../Postbox/Sources/Postbox.swift)
- **Open failure policy under real OS errors.** The new stateful case pins EIO and EPERM through the counter helper. Existing standalone classification covers other errnos. Stateful behavior under real permission or resource failures remains outside this synthetic evidence.

The five new Rust tests passed focused Swift probe runs. The additional REC-INPLACE test checks twelve independent stores. See [behavior review](behavior-review.md) for the full run.
