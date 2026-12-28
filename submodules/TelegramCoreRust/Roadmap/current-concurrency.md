# Current concurrency checks

All runs in this report use synthetic account data. [The per-round ledger](current-stress.csv) has every original ID, the Cargo process exit, the individual result and an SHA-256 digest of its exact input and observation stream. No pass replaces an earlier failure.

## Stored and pushed channel credentials

At `State/Core/SyncCoreChannelExecutors.swift:225–232`, a usable stored peer normally prevents the push from entering the carry cache. Simply seeding two different hashes in a single launch would not prove priority when both inputs are present. The new `core_chan` cases use two gates on the existing real network request path.

1. Start with no stored peer. Hold account replay and push channel 2000 with hash 4294967362. The first difference request must carry all eight bytes of this hash.
2. While the request is held, store the same channel with hash 1. Deliver the first RPC error. Hold the retry response.
3. Observe the same cached object and its original hash, the newly stored hash and both full request packets. The second packet must contain hash 1. Release the answer, drain, and check that the carry cache is empty, PTS is 8 and the difference message has been committed. No third request follows replay.
4. In separate launches, hold a CHANNEL_PRIVATE reply until a newer push replaces the cached peer. Use both an unequal hash and an equal hash on distinct instances. The newer instance must survive the old exclusion. The control without a replacement must remove the original. The Swift observer assigns relative identity numbers using reference equality and keeps the observed objects alive for the trace.

The isolated controls change the observed retry packet to prefer the push, erase a newer peer, compare hashes in place of identities, or retain the old peer. Rust rejects each fault at its equality assertion. This checks observable behavior of the oracle. It does not mutate TelegramCore.

## Search reaction ordering

The first three eight-thread rounds passed 42, 42 and 41 of the original 42 IDs. The failed case was `story_more_lists::a_hashtag_search_applies_updates_that_arrive_while_its_page_loads`. Its first two-item state had no reaction on story 9. After story 8 was deleted, the remaining row for story 9 contained 🔥. The failure is preserved in the [observation record](first-failures.json).

`AccountStateManager.injectStoryUpdates` submits the event to the account queue. Search consumes events on the list queue and increments its pending count when the event arrives there (`StoryListContext.swift:2646–2661`). The previous script submitted the update and opened the held RPC immediately. Submission alone does not establish list delivery before the page. The observation shows late visibility. It cannot distinguish all possible schedules or prove the production code has no race.

The revised Rust script first establishes that the target request is held. It loads a second, live search for the same story, checks the initial absence of the reaction, injects the updates, and checks that the live list received 🔥 before opening the held response. The target still waits only for the two-row count. Its first sampled page must already have the exact two expected rows, including 🔥. The deletion, exhaustion and completion checks remain. The three independent rounds with this checkpoint passed 42, 42 and 42. The original unconstrained result remains separate.

See the other [story schedules](story-contracts.md) and [worker and timer schedules](network-contracts.md).
