# Measured coverage by task

See [task definitions](tasks.md), [line ranges](misses.csv), [reachability review](reachability.csv) and [release blockers](STATUS.md).

**36 of the original 46 unresolved lines executed.** See [per-line results](target-results.csv) and [isolated case profiles](individual.csv). The overall measure includes all mapped lines.

| Metric | Hit | Mapped | Coverage |
|---|---:|---:|---:|
| Lines from conformance tests alone | 52871 | 54821 | 96.44% |
| Functions | 7410 | 7714 | 96.06% |
| Source regions | 23811 | 24812 | 95.97% |
| Branches | 0 | 0 | Unmeasured |

195 isolated Swift guard checks contributed 546 additional lines. Function and region totals include those profiles. The Swift build emits no branch counters when the mapped branch count is zero.

| Task | Hit | Mapped | Missed | Coverage |
|---|---:|---:|---:|---:|
| D01 | 2592 | 2683 | 91 | 96.61% |
| D02 | 3667 | 3806 | 139 | 96.35% |
| D03 | 1517 | 1792 | 275 | 84.65% |
| D04 | 7766 | 7908 | 142 | 98.20% |
| D05 | 2050 | 2055 | 5 | 99.76% |
| D06 | 3077 | 3145 | 68 | 97.84% |
| D07 | 1949 | 1977 | 28 | 98.58% |
| D08 | 4491 | 4611 | 120 | 97.40% |
| D09 | 1229 | 1231 | 2 | 99.84% |
| D10 | 3302 | 3334 | 32 | 99.04% |
| D11 | 8677 | 8877 | 200 | 97.75% |
| D12 | 821 | 823 | 2 | 99.76% |
| D13 | 1581 | 1654 | 73 | 95.59% |
| D14 | 10497 | 10722 | 225 | 97.90% |
| D15 | 201 | 203 | 2 | 99.01% |
| Overall | 53417 | 54821 | 1404 | 97.44% |

12 of 244 files have no line counters. They receive no coverage credit.
See the [source review](no-counters.csv) for each unmapped file.

6121 traces contain 29902 steps across 6175 store sequences.

## Missed lines by review status

The largest categories appear below. The [complete review](reachability.csv) records each range. None of these classifications change the coverage calculation. A line marked open still needs a reliable input or a proof that execution is impossible. Other categories can also need investigation.

| Classification | Lines |
|---|---:|
| unused | 611 |
| lifetime guard | 79 |
| unsafe migration | 60 |
| explicit trap | 38 |
| no producer | 30 |
| setup fault | 30 |
| encoding invariant | 28 |
| identity invariant | 28 |
| control flow | 27 |
| regression timeout | 25 |
| unreachable | 24 |
| filesystem dependent | 22 |
| All other categories | 402 |
| **Total missed** | **1404** |
