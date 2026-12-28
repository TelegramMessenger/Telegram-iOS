# First replay and comparison rules

These expectations come from the pinned source. Confirm them against the running reference before freezing anything. Reuse SequenceSpanTests, StandaloneSendGroupingTests, DownloadThroughputMeterTests and TruthServer where applicable.

| Packet and operation | Input and expected observations | Deliberate defect the case must catch |
|---|---|---|
| 0202 SequenceSpan.classify | Combined sequence 10…12. Local 9, 10, 12 yields apply, gap, alreadyApplied. After a hole the same inputs yield gap, gap, alreadyApplied | Apply a partial overlap or ignore the hole |
| 0136 standaloneSendBatches | Eleven 7s then null, null, 7, 7. Half-open batches [0,10), [10,11), [11,12), [12,13), [13,15). Requests are album, single, single, single, album | Merge adjacent nulls |
| 0229 PeerReference | Decode Int32 fields _r=1 and i=42 into group 42. Re-encode _r as Int32 and i as Int64 | Write the old width despite returning the right group |
| 0305 _internal_currencyRates | At Unix 10000 seed USD 1.25 at 9100. One getCurrencyRates returns EUR 0.9. Emit only EUR and replace the cache at 10000. At 9101 seed time emit USD without any request. On stale RPC failure emit nil and keep the old entry | Treat age 900 as fresh or erase on failure |

## Proposed record

One JSON line per case. A manifest binds the corpus to the reference revision, runner versions, schema, configuration and fixture digests. For example, a pure operation has no storage or transport effects.

```json
{"schema":1,"id":"sequence.overlap.001","packet":"0202","variant":"default","seed":"0","clockMs":"0","initial":{},"steps":[{"op":"sequence.classify","seqStart":10,"seq":12,"local":10,"afterHole":false}],"expected":{"events":[{"step":0,"kind":"return","value":"gap"}],"writes":[],"requests":[],"final":{}}}
```

FORMAT must specify types per operation, required fields, bounds and rejection of duplicate IDs, unknown operations and trailing events. Use tagged decimal strings for 64-bit integers, exact byte strings encoded as base64, and distinguish absent keys, explicit nil, empty and zero. Preserve raw IEEE bits for contractual floats. Compare maps by key and arrays by position. Normalize only documented nondeterminism, with stable bijections for generated IDs. Preserve cross-stream ordering using a single event index. If two orders are legal, list the permitted partial order explicitly.

Drive clock, RNG, queue and RPC responses from the input. Assert requests before releasing responses. Record subscriptions, emissions, errors, completion, cancellation, transactions, pending timers and reopen state. A final event must be followed by silence through an explicit scheduler drain. Fail on unconsumed steps or extra effects. Keep expected observations inaccessible to the candidate. Store the first divergent step, field path, expected and actual values, seed and minimized reproducer. Review ambiguous legacy behavior separately before changing any expectation.

## Additional packet seeds

- **0066** Replay TruthSessionTests large-account seeds 698 and 916. Remove the stale message deleted offline in a private chat on page two after reset. Seed 1667 must include channel 301 message 1 when opening around the first post. Require zero server discrepancies.
- **0092** From password entry at Unix 1000, mock deleteAccount failure 2FA_CONFIRM_WAIT_60. Expect success and awaitingAccountReset until 1060, retaining number, false syncContacts, environment and DC.
- **0117** Two Wi-Fi transfers of 262144 bytes over [7,10] and [8,11] give 1048576 bit/s at 12 and 130, nil at 131. A zero-duration cellular sample contributes nothing.
- **0125** Close NetworkRequestGate twice with A active, deliver late success, then add B. One disposal precedes A's sole 400 ACCOUNT_REMOVED completion with zero metadata. Only A reaches the service. B has no completion.
- **0133** Destination forum A topic 42. Replies to A topics 7, 42, unknown and peer B unknown require explicit peer true, false, false, true respectively. Nonforum A with topic 7 returns false.
- **0217** Decode CloudChatRemoveChatOperation with Int64 p=42 and m.p=42, Int32 r=-1 and m.n=0, absent m.i and deletion flag. Expect spam true, global delete false, top ID nil. Write r=1, deletion flag 0 and all three m fields explicitly nil.
- **0283** Insert notification keys r1…r256, replace r1, insert r257. Keep 256 entries, evict r2 and return the replacement for r1.
- **0289** A successful fill around 42 for a different thread still requires refill around 42 when the server reports comments there.
- **0305** Payment form 42, slug order, info ID info, no shipping, zero tip, generic {} credentials with save enabled. Expect flags 5, credentials flags 1 and tip 0. Verification URL https://example.test/verify produces one external verification event and no state-manager updates.
- **0309** Stars (5,100000000) plus (0,-250000000) yields (4,850000000).
- **0325** Resolve @Alice with campaign referrer and fresh cache. Expect progress, resolveUsername flags 1 for Alice with campaign, then result nil on failure with cache preserved.
- **0328** Root limit 2 with normal A, secret B, normal C pinned. Pin normal D. Expect limitExceeded(2,2), unchanged order and no sync operation.
- **0333** Global privacy bit 4 with 25 paid stars persists paidMessages(25,0). Zero stars with the same bit persists requirePremium.
- **0336** Buffer bytes 41 42 hex at offset 0 with complete false, then size update 0. Keep upstream open. Expect exactly one empty temporary file move and immediate completion.
