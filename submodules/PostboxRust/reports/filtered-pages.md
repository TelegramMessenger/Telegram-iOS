# Filtered scans and equal keys at 3c1574a8b6

[Checks in Rust](../tests/domains/filtered_pages.rs) · [Ordered observations](filtered-pages.csv) · [Evidence verifier](../scripts/verify_filtered_pages.py)

## Observed pagination

All four combinations of binary or signed Int64 keys and ascending or descending order used 17 keys inserted in reverse order, committed and reopened. Each combination ran the same 17 paired queries. Rust enumerates positions in scan order, removes skipped positions and excludes the stop position from accepted results. The stop position itself is visited if reached. The values overload ends at the requested acceptance rank. The keys overload completes that rank's page unless a stop or exhaustion intervenes. Zero allows the full range. The matrix includes entirely skipped pages, partial pages, stops on either side of the acceptance threshold, exact limits of 17 and 13, an oversized limit and all rows skipped.

In 16 of the 68 comparisons the keys overload accepted extra keys. For example, FILTER-BA step 8 skips 01 through 07 with limit three. Values visits 01 through 0a and accepts 08, 09 and 0a with their exact payloads. Keys visits 01 through 0c and accepts all five from 08 through 0c. All four directions and layouts show the same difference by rank. SqliteValueBox.swift lines 1991 and 2030 check the accepted count at different times. ValueBox.swift lines 124–125 declare a limit without specifying which behavior is intended. Row 995 stays open for that decision. A strict cap would change the observed contract.

## Public effect

The key-only caller in ChatListTable.swift line 752 is countWithPredicate. It skips holes and rejected peers and passes 10,000 for each group. Transaction.getChatCountMatchingPredicate in Postbox.swift lines 1269–1314 adds the root and requested additional groups, then counts explicitly included indexed peers missed by those scans. FILTER-COUNT step 23 isolates the root with no extra inclusions. With 10,002 contacts it returned 10,000 with no exclusions, 10,001 excluding peer 5000, 10,000 excluding peers 5000 and 5001, and 9,999 excluding those two and 5002. Excluding one peer made the count increase. The test records compatibility and leaves the intended count policy unresolved.

The other direct calls in ChatListTable.swift lines 522, 541, 640, 669 and 733 use the values overload for chat-list windows and traversal. No additional Swift call to getChatCountMatchingPredicate was found in the searched Telegram submodule, macOS packages or Telegram-Mac app sources outside the harness. External users of the public overloads are unknown.

## Hashable

Row 1125 now has a direct witness in KEY-PAIR step 1. The test adapter allocates two equal keys independently and copies a single initial Swift Hasher before feeding either key. Rust checks equality and compares both raw finalized integers within each pair. Fifteen lengths from 0 to 257 exercise fresh states and states prefixed with 0 or −19. Only equality booleans enter the portable comparison ledger. No numeric hash is pinned and unequal keys may collide. This proves the sampled equality law only. A constant hash could also satisfy that law. The exact encoding supplied to Hasher remains outside the public guarantee.

## Verification

Run the offline Debug probe with POSTBOX_SWIFT set and separate POSTBOX_EXPORT, POSTBOX_OBSERVED and POSTBOX_RAW_REPLIES directories named export, observed and raw_replies under a fresh run directory. Run `cargo test --offline --locked --test conformance filtered_pages:: -- --test-threads=2` followed by `python3 -B scripts/verify_filtered_pages.py RUN_DIRECTORY`. The six focused cases passed. The 337 inline controls cover 45 changed hashes, 272 altered visited or accepted streams, 16 substitutions of a strict cap and four wrong public counts.

The [first pilot](filtered-pages-pilot.txt) passed five cases and failed FILTER-COUNT at step 28 with four zeros. Its five process restarts discarded the in-memory Reindex fixture. The corrected case retains all setup batches and original expected counts in one process. The four on-disk scans retain their restarts. No deadline changed. The probe also logged missing t19 SQL diagnostics during the focused run. Earlier P2MB44, P1M07 and P2C-PITR-06 failures remain [separately recorded](adapter-failures.md).

## Full offline run

The frozen Debug run via `python3 -B scripts/parallel.py` passed all 6,658 conformance tests exactly once. The 213 Swift guards and four unchanged regressions passed separately. All six new exports and normalized reply streams matched the focused run byte for byte. Every previous corpus, behavior and comparison row was unchanged. The 6,657 traces cover 30,921 requests, 30,916 replies and five deliberate interruptions across 9,293 Swift batches. All 1,127 profile links and five observable hook invariants verified. Rust rejected 4,808 top-level changes to 520 selected replies separately from the inline controls. Reference, API, migration and storage checks passed along with 15 API verifier, 12 behavior verifier and four skip tests.

The 15,000 generated schedules passed with 141,703 steps and 768 reopens. The 46 partition schedules checked 99 partitions with 210 steps, 20 reopens and 2,963 rejected changes. Three interruption cases and two simulated damage cases passed separately. Extended controls rejected 50 recovery and 90 seed mutations.

`python3 -B scripts/verify_behavior.py RUN_DIRECTORY` passed. Adding `--strict` reported all nine [open obligations](../resources/outcome_gaps.csv). Strict progress failed at 53,692 of 54,802 mapped lines with 266 uncovered functions, 813 uncovered regions and unmeasured branches. The misses and skip ledgers were byte-identical to the prior run. No candidate or modified-copy fault result contributes to this evidence.

| SHA-256 subject | Digest |
|---|---|
| Scope | 03c9156b35771fb059d3ad137f497f4d8c1f573b4721cff96bdc252090077508 |
| Probe | 04473f698ec6a039a5dea47179705bcf20a4dda738b6c26eaad27bdaf526f494 |
| Comparisons | 90f83f4cfea99d293dc163a5337b9f574e434413c765a5af445911455ca5af16 |
| Ordered scans | b475d893bffd08b42a1ced138f3466ca6ca568433d93a3cae3497bf47bcd7939 |
| Overload evidence | 056c5e20360f1458447abdddee6cb45774c0f2447d9f6a4aa20588ad43c0db47 |
| Overload controls | b2e45fce6329cd7911e13f7396b20fa28eb8da6684b7cf2ee91be3ac15b85a35 |
