# Measured coverage by task

See [task definitions](../docs/tasks.md), [line ranges](misses.csv), [reachability review](reachability.csv) and [release blockers](STATUS.md).

**41 of the original 46 unresolved lines executed.** See [per-line results](target-results.csv) and [isolated case profiles](individual.csv). The overall measure includes all mapped lines.

| Metric | Hit | Mapped | Coverage |
|---|---:|---:|---:|
| Lines from conformance tests alone | 53085 | 54802 | 96.87% |
| Functions | 7448 | 7714 | 96.55% |
| Source regions | 23997 | 24809 | 96.73% |
| Branches | 0 | 0 | Unmeasured |

212 isolated Swift guard checks contributed 610 additional lines. Function and region totals include those profiles. The Swift build emits no branch counters when the mapped branch count is zero.

| Task | Hit | Mapped | Missed | Coverage |
|---|---:|---:|---:|---:|
| D01 | 2592 | 2683 | 91 | 96.61% |
| D02 | 3755 | 3806 | 51 | 98.66% |
| D03 | 1577 | 1792 | 215 | 88.00% |
| D04 | 7783 | 7908 | 125 | 98.42% |
| D05 | 2050 | 2055 | 5 | 99.76% |
| D06 | 3079 | 3145 | 66 | 97.90% |
| D07 | 1950 | 1978 | 28 | 98.58% |
| D08 | 4504 | 4594 | 90 | 98.04% |
| D09 | 1229 | 1231 | 2 | 99.84% |
| D10 | 3302 | 3334 | 32 | 99.04% |
| D11 | 8759 | 8874 | 115 | 98.70% |
| D12 | 821 | 823 | 2 | 99.76% |
| D13 | 1581 | 1654 | 73 | 95.59% |
| D14 | 10512 | 10722 | 210 | 98.04% |
| D15 | 201 | 203 | 2 | 99.01% |
| Overall | 53695 | 54802 | 1107 | 97.98% |

12 of 244 files have no line counters. They receive no coverage credit.
See the [source review](../resources/no-counters.csv) for each unmapped file.

6628 traces contain 30696 steps across 6685 store sequences.

## Missed lines by review status

The largest categories appear below. The [complete review](reachability.csv) records each range. None of these classifications change the coverage calculation. A line marked open still needs a reliable input or a proof that execution is impossible. Other categories can also need investigation.

| Classification | Lines |
|---|---:|
| unused | 609 |
| lifetime guard | 79 |
| explicit trap | 30 |
| no producer | 29 |
| encoding invariant | 28 |
| identity invariant | 28 |
| control flow | 27 |
| unreachable | 24 |
| after trap | 20 |
| caller invariant | 19 |
| disabled trace | 18 |
| unused branch | 15 |
| All other categories | 181 |
| **Total missed** | **1107** |
