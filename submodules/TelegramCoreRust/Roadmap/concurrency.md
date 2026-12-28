# Concurrent reference checks

## Story reaction delivery fix

The [previous eight-thread failures](#story-failures-outside-channel-lookup) both showed story 8 without its expected 🔥 reaction. The server and cached lists subscribe before the injection. The reaction still needs a Postbox read to finish and the update to reach the list queue.

At `406897232a`, `PeerStoryListContext` took the first ready value from its initialization promise, mapped it to the read, and delivered the combined signal on the list queue. A fast read could enqueue its value and finish while the synchronous initialization callback was still running. SwiftSignalKit’s `switchToLatest` then saw no active read when the outer signal completed. That completion ran inline on the list queue, terminating the subscriber before its queued value arrived. This explains why waiting for the refresh alone could not guarantee delivery.

The production helper `storyListReadAfterInitialization` now delivers the read on the list queue inside `mapToSignal`. The inner signal stays active until the queue receives the value and completion in order. The existing load cancellation and restart rules are unchanged. The same pin-first, newest-first comparator now serves cache, page and structural updates.

### Controlled ordering

An isolated probe linked against the built SwiftSignalKit used two serial queues. In one schedule the read queue emitted 8 and completed before subscription returned. In the other it did so after subscription returned. These are operator observations with synthetic input, separate from the full story tests.

| Read finishes | Original delivery placement | Delivery inside the read |
|---|---|---|
| During subscription | Completion only | 8, completion |
| After subscription | 8, completion | 8, completion |

The new Rust test `story_more_lists::update_reads_deliver_the_story_before_completion_on_either_side_of_subscription` drives both schedules through the production helper. It asserts where the read ran, its position relative to subscription return, the value and completion, and the receiving queue. The two existing story tests still require exact server and cached reactions, pinned order, folders, loading flags, equality and two or three exact RPCs. One opens the refresh before the update. The other holds it until the replacement request is observed. The bridge now throws with the action and observed state or request count when a wait fails.

### Verification on the updated sources

The offline instrumented build used the unchanged local manifest patch. SwiftPM stopped one incremental compile when a documentation comment moved during compilation. Verification used the completed build on stable sources. The `StoryListContext.swift` row in `files.csv` changed from 3,973 to 3,943 lines with SHA-256 `d6de7bc51ad8f57771558238ac0bc37e4ccacc3bf4315a5e00b14cc86acf0e71`. All 1,593 inventory rows and 104 extraction hashes matched. No standalone replay extracts this file. All 20 Python harness tests passed and the historical gap inventory reconciled against 4,411 discovered tests, including 4,372 linked. Historical coverage totals and source coordinates remain tied to their original run.

Use the [offline build](verification.md) and `stress` function below with fresh output directories.

```bash
stress focus story_more_lists::a_cached_profile_list_shows_pins_in_their_order_then_newest_first story_more_lists::a_reaction_during_a_cached_profile_refresh_restarts_only_the_in_flight_request story_more_lists::update_reads_deliver_the_story_before_completion_on_either_side_of_subscription --rounds 10 --threads 3
stress modules core_chan:: r5_review:: story_more_lists:: z4b_release:: --rounds 3 --threads 8
```

[All attempts and process exits](story-reaction-fix.csv) show **30/30** focused passes in ten three-thread rounds and **126/126** passes in three eight-thread rounds. All 41 previous IDs ran in each wide round, plus the new ordering test. This includes all 20 channel cases. No ignored tests, retries or increased deadlines. All 13 processes exited zero. The final Swift executable had SHA-256 `618cda0fe7ca8c3b04cd0fed06fb18bdf86bfc37517fe1f7b824166e231065ea` and the Rust runner `b3b715b7a6b4d755d3dac47ae832d86bf9bc1de6b7ebd9a2b3b78782078c9df1`.

## Channel lookup fix

At base `49217956da`, the six corrected schedules on the pre-fix executable (`db692560d8a8041a80d172edb69e469414af65f797873ac9e580a74273c6543a`) passed four and failed two, exit 101. Both failures had a usable chat in the push. One stored peer was missing and the other lacked an access hash. Neither issued the required request. The [original wider failures](channel-lookup.csv) remain unchanged.

The main app now keeps the matching pushed peer in memory when Postbox cannot supply a usable input channel. Only a personal access hash qualifies as a fallback. A usable stored peer still wins. The difference carries its fallback into the reply snapshot because that read can also precede account replay. The existing channel machine owns requests, retries, cancellation and PTS checks. Classification writes no peer or channel state. Account and channel replay drop fallbacks once Postbox has usable inputs, even if a guard rejected the attempted write. An unstored fallback stays available for a rejected commit’s next poll. The manager owns the cache and releases it on teardown. Extension requests never consume it. Exclusion removes only the matching pending peer.

The original ungated test is byte-for-byte unchanged. The three original `channel_lookup_before_replay` schedules still inject the same chat in the same held push. The two previously broken expectations now require the same outcome as the usable-peer case. Three additional controls omit that chat.

| Stored peer | Push includes channel with hash 1 | Push omits channel |
|---|---|---|
| Missing | Fetch from 1 | Remain missing, no request |
| Hashless | Fetch from 1 | Remain hashless, no request |
| Usable | Fetch from 1 | Fetch from 1 |

Each fetch requires one exact channel difference from PTS 1, peer hash 1, PTS 8 and only the reply message `from-difference`. Each no-request case requires absent PTS and no messages. Rust checks the full initial snapshot, the held drain and the post-release drain, including the exact account request and zero peer-dialog requests throughout. A duplicate after release fails the same assertion.

The four production rows in `files.csv` track the working sources on top of the base. The source archive check overlays these four files onto `git archive HEAD:submodules/TelegramCore` before verification, preserving the tracked package manifest. The `sources.json` digest for `SyncCoreExecutors.swift` changed because account replay now cleans up the fallback. The archive-recovery extract at lines 184–199 is byte-for-byte unchanged. All 26 archive cases passed twice. The historical gap inventories and their line numbers still refer to the pre-fix measurement.

The instrumented macOS build used the existing local manifest patch and generated Lean sources. The first build stopped when Postbox changed during compilation. The following Postbox source digests identify the concurrent changes used for the comparison.

| Postbox source | SHA-256 |
|---|---|
| ChatListViewState.swift | `1c91e4173d2892b19007595e5ca805d15eaeece05543ea238308b71ef97e38c5` |
| InvalidatedMessageHistoryTagsSummaryTable.swift | `538e70b2ef8ba3135c17c877954761d9a727c97014f8d9a81f61e9462c96adbb` |
| MessageHistoryTable.swift | `7e8ddb6778f0b7dcf721e9d2809c245dc0a6b3551cbc4b4cc363533ed559812e` |
| SqliteValueBox.swift | `c9120cbc792619c66d0d8a812d7a577d9efc8ebf4a087f260a9b38b64edbd47e` |

### Offline execution

Cargo discovered 4,410 tests in six targets, including 4,371 linked. All 20 Python harness tests passed, the 1,593-file inventory and 104 extraction hashes matched, and the historical gap reconciliation passed against discovery. The first fixed build (`2e8c8af1706c8b91db94ff7bbc17e33946e412e8de7a5808e801237bdc1996b3`) passed the strict test and all six schedules together at seven threads. The final build (`3ed7497ac67e457029e90f4317e10a71107e565baae81cc75e731d78fa5bd281`) moves Postbox reads outside the cache lock and checks for stored peers on rejected writes too.

Use the [offline build](verification.md) and the `stress` function below. Each invocation uses a fresh result directory. Capture every exit code, including any failing wider round.

```bash
stress strict core_chan::a_push_for_an_unstored_channel_asks_its_difference_from_pts_one --rounds 1 --threads 1
stress pilot core_chan::channel_lookup_before_replay --rounds 1 --threads 6
stress modules core_chan:: r5_review:: story_more_lists:: z4b_release:: --rounds 3 --threads 8
stress focus core_chan::channel_lookup_before_replay --rounds 10 --threads 6
stress related core_chan_batch:: core_exec:: core_host_account:: core_host_boundary:: sync_hosts:: z1_exec_chan_acct:: r2_release:: archive_recovery:: --rounds 1 --threads 8
```

[Per-test results and process exits](channel-lookup-fix.csv) preserve every attempt. Empty cells indicate tests outside the selection. The final strict run passed 1/1, the pilot 6/6, focused runs 60/60 and related checks 66/66. All 20 channel tests passed in each wider round. The four modules together passed **121/123** (41, 40, 40 with exits 0, 101, 101). No test was ignored or retried.

The 60 focused raw profiles recorded 20 carries at `SyncCoreChannelExecutors.swift:228`, 40 requests at 319 and zero unavailable returns at 317. The strict profile recorded one carry and one request. Each wider round had 46 profiles, three carries, 15 requests and zero unavailable returns. These counters supplement the exact Rust request and state checks.

### Story failures outside channel lookup

In round 2, `story_more_lists::a_cached_profile_list_shows_pins_in_their_order_then_newest_first` failed at `story_more_lists.rs:257`. In round 3, `story_more_lists::a_reaction_during_a_cached_profile_refresh_restarts_only_the_in_flight_request` failed at line 289. In both server lists, story 8 had no reaction where Rust required 🔥. Both IDs passed all six historical eight-thread rounds in [concurrency.csv](concurrency.csv) and [channel-lookup.csv](channel-lookup.csv). The incremental build replaced the earlier executable, so this is a historical comparison.

The last profiles in rounds 2 and 3 were written 19 and 59 seconds after the preceding profiles. Both hit `LinkedStoryMoreLists.swift:177` once and recorded zero hits in `SyncCoreChannelExecutors.swift`, `SyncCoreExecutors.swift`, `ChannelPolling.swift`, `ChatListViewState.swift` and the changed lines of `InvalidatedMessageHistoryTagsSummaryTable.swift:23`, `MessageHistoryTable.swift:1287` and `SqliteValueBox.swift:1837`. The empty cache initializer at `AccountStateManager.swift:211` ran once. Timing and injection counters support attribution but do not identify a test by name. There is no direct execution evidence implicating the channel logic. The [subsequent investigation](#story-reaction-delivery-fix) reproduced a lost update at the story read boundary.

## Historical baseline at `6e7316a65a`

The original four-thread run recorded three observations that disagreed with assertions. None of the original traces identified which queues had drained at the assertion. The paired schedules below force the relevant ordering and compare exact results in Rust. They do not identify the order of events in any earlier process.

## Results on December 28, 2026

Cargo discovered 4,404 tests across six targets, including 4,365 in the linked target. The [per-round results](concurrency.csv) list all 35 distinct IDs exercised. Empty cells indicate tests outside the focused selection. The production tree remained `faaffc5de61b912e874dcf7095f407a725a71514`. The final macOS SwiftPM Debug executable had SHA-256 `2e94d130a4638ef9d7ec220632c0bf29240dcce87150c6ffedc2a31ed463b488`. Only the test bridge, Rust contracts and verification artifacts changed.

| Stage | Threads | Executions | Outcome |
|---|---:|---:|---|
| Initial pilot | 7 | 7 | Six passed. The adapter inspected an optional wrapper instead of the upload manager, failing before the edit assertion. |
| Corrected pilot | 7 | 7 | All passed after unwrapping the manager. |
| Focused schedules | 7 | 10 × 7 | 70 passed, zero ignored, zero failed. |
| Four complete modules | 8 | 3 × 35 | 34 passed and one failed per round. All three processes exited 101. |
| Subscription pair alone | 1 | 1 | Passed. Three completion callbacks, one released owner and two live completions. |
| Unstored channel alone | 1 | 1 | Passed. This does not supersede the three failures. |

The first Swift build stopped when the subscription adapter changed during compilation. The subsequent build completed. The corrected pilot and both repeated runs used the same rebuilt executable. All 20 Python harness tests passed. The full source-gap reconciliation passed against six-target discovery. The 80 focused raw profiles alone hit 11,826 of 203,597 production lines. Every round independently recorded four callbacks at line 531, two returns at 532, two live completions at 535, one active-load cancellation at 1832 and one restart at 1846. The union recorded 20 visits each to the channel resource submission at 478, the preupload progress replay at 114 and the upload combination at 1512. These counters corroborate the schedules. They do not measure behavioral completeness.

## Channel thumbnail

At `State/Core/SyncCoreChannelExecutors.swift:478`, the executor submits a resource write before it starts the Postbox transaction. The default at `Postbox/Sources/MediaBox.swift:639–654` queues the write asynchronously. The original fixture waited for channel PTS 12 and opened a file directly. That PTS only establishes the database commit.

- `core_chan::a_channel_photo_post_commits_while_its_inline_thumbnail_write_is_held` suspends the MediaBox data queue before opening the scripted response gate. It checks channel state, stored message fields and the absent file before resuming the queue. A queue barrier precedes the second file read.
- `core_chan::a_photo_post_in_a_channel_difference_keeps_its_inline_thumbnail` opens the same response, waits for PTS and drains the data queue before checking bytes. Both require `[1, 2, 3]` and one exact channel difference RPC from PTS 10.

## Editing with an encrypted preupload

`r5_review::editing_a_cloud_message_with_a_secretly_pre_uploaded_document_sends_the_text_without_media` uses two accounts with the same completed encrypted byte upload. The initial progress is 0.027 at `PendingMessages/RequestEditMessage.swift:83`. The manager at `State/MessageMediaPreuploadManager.swift:113–116` replays 1.0 followed immediately by the cached result. `PendingMessages/PendingMessageUploadedContent.swift:1512` combines that upload with the transformed file and resource status. SwiftSignalKit's `Signal_Combine.swift` subscribes in order and publishes only once every input has a value.

- Starting on the manager queue allows synchronous replay to replace 1.0 with the result before all inputs have subscribed. The expected trace in rounded percent is `progress 3, done false`.
- Holding the manager queue through subscription lets the remaining inputs subscribe first. Rust checks the intermediate trace and then `progress 3, progress 100, done false`.

Both require exactly one saved part, zero media uploads, the same text-only edit payload and successful signal completion. The queue and replay checkpoints are test controls. The visible progress sequence depends on scheduling.

## Cached profile refresh

`story_more_lists::a_cached_profile_list_shows_pins_in_their_order_then_newest_first` records the second pinned request and completes the refresh before injecting a reaction. The test checks the cached pin order, folder metadata, equality results, both updated lists and two exact RPC payloads. The original fixture read the count after the server list changed, while the cached list could still be processing the update.

`story_more_lists::a_reaction_during_a_cached_profile_refresh_restarts_only_the_in_flight_request` holds that second response during the update. At `TelegramEngine/Messages/StoryListContext.swift:1826–1848`, an update cancels an active load and schedules its replacement. This test checks the third request and the loading state before releasing two separate gates. Distinct old and replacement pages make the final list observable. The scripted transport does not acknowledge cancellation or guarantee which release callback runs first.

## Subscription owner lifetime

`z4b_release::subscriptions_released_while_saving_still_keep_the_saved_state` checks persistence. `z4b_release::releasing_during_the_feed_commit_cancels_only_the_queued_page` schedules another page while the first reply is gated. The Postbox state view places a barrier on the subscription queue when it sees the first cursor. One schedule releases the context at that point. Both read the cursor in a subsequent transaction before opening the barrier.

At `StoryListContext.swift:430–438`, the network request is held by the owner. Its nested transaction captures the implementation and starts independently. At lines 530–532, the completion only holds a weak reference. QueueLocalObject schedules destruction on the same serial queue. The barrier allows the transaction to finish before completion is delivered. The retained control must request the exact next page and persist its cursor. The released case must leave the first cursor intact and send no page request. Reflection reads only the queue. Input gates, weak-owner observations and the actual stored cursor remain separate from expected values.

## Separate failure under load

In all three module rounds, `core_chan::a_push_for_an_unstored_channel_asks_its_difference_from_pts_one` timed out waiting for message text `u` at `LinkedCoreExec.swift:239`. Its original expectation of channel PTS 8, one message, one exact channel request from PTS 1 and zero dialog requests remains unchanged. No other module test failed.

An isolated diagnostic exported the same Rust input from the test helper and ran eight instances at a time through the real bridge. The following are observations, separate from the contract pass counts.

| Input or observation change | Observed channel request | No channel request or timeout |
|---|---:|---:|
| Unchanged actions | 4 | 4 message timeouts |
| Insert `["online"]` before the push | 6 | 2 message timeouts |
| Gate the channel difference reply and wait for the first request before releasing it | 3 | 5 request timeouts |
| Replace the text wait with `["settle"]`, `["state"]`, `["updating"]` and include the account difference in the request snapshot | 5 | 3 empty channel snapshots |

All eight snapshots recorded account state `[100, 5, 1700000001, 10]`, no invalidated channels and updating `[true, false]`. The three empty snapshots had no channel state, message, channel difference or peer dialog request. The other five had PTS 8 and message 1. Across only these 32 profiles, `State/Core/SyncCoreChannelExecutors.swift:304` ran 32 times. The missing-peer or unusable-access-hash branch at 305–306 ran 14 times, and the request at 308 ran 18 times.

Classification accepts a usable chat from the push itself at lines 200–202 and 217–223. Sending reads the peer from Postbox at lines 294–304. The observed failure is consistent with the channel send racing persistence of the pushed peer. These observations do not distinguish a missing peer from a missing access hash, or establish a live-account impact. Seeding a peer would remove the unstored-channel condition. A later serial pass, an online mock and delaying the answer do not resolve it.

## Unstored channel lookup before account replay

This section preserves the original failure and its pre-fix test IDs. See the [corrected schedules](#channel-lookup-fix) for the current contract.

The push carries channel 2000, access hash 1, and the text `u`. None of these cases has an initial channel PTS. The scripted channel difference contains `from-difference` so storing the push itself cannot satisfy the positive assertion. The original ungated test still uses `u` in both places and retains its separate expectation of one request from PTS 1.

The bridge starts a real account custom operation. The first value acknowledges that the operation has begun. The second ends it on scope exit. While the account queue can still process events, its next account operation cannot start. The fixture injects the same serialized push in each test, waits for `channelWorkSettled()`, and reads Postbox and transport observations before releasing the operation. It then drains account and channel work and reads both again. These are completion observations, with no sleep or retry. They bound the observation to work already submitted, excluding future timers, new pushes and later channel opens.

| Rust test in `core_chan` | Before and during the hold | Channel result at drain and after release |
|---|---|---|
| `channel_lookup_before_replay_missing_peer_sends_nothing` | No channel peer | No channel RPC, state or message |
| `channel_lookup_before_replay_hashless_peer_sends_nothing` | Channel peer without a hash | No channel RPC, state or message |
| `channel_lookup_before_replay_usable_peer_fetches_from_one` | Channel peer with hash 1 | One exact difference from PTS 1, PTS 8, one message from the reply |

The production ordering is visible in these sources under `TelegramCore/Sources/State/Core`, at the pinned revision.

1. `SyncCoreHost.swift:474–481` feeds the account event and starts channel classification without waiting for account replay. The custom operation delays that replay through `runCustom` at 2408–2420. The channel drain at 1892–1912 checks reads, held effects, in-flight work and the inbox.
2. `SyncCoreChannelExecutors.swift:200–202,217–230` accepts a usable channel from the push itself. The request path at 294–308 looks up the peer again using only Postbox. Both an absent peer and one lacking a hash fail the input-channel guard. The resulting `.unavailable` is treated as a definite exclusion at 323–331.
3. `SyncCoreExecutors.swift:268–306,321–343` keeps the chats in the account batch and merges them on replay. It treats channels without stored state as already polled by the channel machine and subtracts them from explicit follow-up polls. The send can therefore fail before the chat becomes usable, even when the push supplied a valid hash.

After release, **all three cases stored the channel with hash 1**. Neither negative case issued a channel request by the second drain. All three recorded the exact initial account difference and zero peer dialog requests. The positive case already had the expected PTS and reply while the account operation was held. This reproduces a production ordering defect in the offline reference. The peer was usable in the push but its availability at the independent Postbox lookup mattered. Seeding the original test would hide the defect. No live-account impact, permanent loss or eventual recovery is established.

### Verification on December 28, 2026

The first build stopped because the adapter changed during compilation. A subsequent offline instrumented build completed with executable SHA-256 `9e604d1562157c56cb604acc23f707aaf1349dc11c380232ff2dbbf57dd62596`. The production tree stayed at `faaffc5de61b912e874dcf7095f407a725a71514`. Cargo discovered 4,407 tests across six targets including 4,368 linked. The gap reconciliation passed against that discovery and all 20 Python harness tests passed. This was a focused execution of 38 distinct Rust IDs.

The pilot passed 3/3 at three threads. The [repeated results](channel-lookup.csv) preserve ten three-thread rounds with 30/30 passes and three eight-thread module rounds with **112/114 passes**. No tests were ignored. The unchanged `core_chan::a_push_for_an_unstored_channel_asks_its_difference_from_pts_one` passed in round 1 and timed out waiting for message text `u` at `LinkedCoreExec.swift:239` in rounds 2 and 3. Process exits were 0, 101 and 101. The three isolated profile checks each passed once.

| Profile set | Raw profiles | Guard (304) | Unavailable (306) | Request (308) | Exclusion (331) |
|---|---:|---:|---:|---:|---:|
| Missing alone | 1 | 1 | 1 | 0 | 1 |
| Hashless alone | 1 | 1 | 1 | 0 | 1 |
| Usable alone | 1 | 1 | 0 | 1 | 0 |
| Ten controlled rounds | 30 | 30 | 20 | 10 | 20 |
| Module round 1 | 43 | 14 | 2 | 12 | 5 |
| Module round 2 | 43 | 14 | 3 | 11 | 6 |
| Module round 3 | 43 | 14 | 3 | 11 | 6 |

Counts refer to `SyncCoreChannelExecutors.swift`. Line 202 accepted the pushed peer in each isolated check and 30 times in the focused run. Each failing round's last profile, written at the timeout over five seconds after the preceding profile, recorded one pushed peer, one unavailable return and no request. This timing corroborates the failures but does not independently identify a Rust test by name. The controlled tests distinguish the two guard inputs directly.

Use the reproduction setup below with fresh output directories. Run the profile exports even when the module command fails.

```bash
stress pilot core_chan::channel_lookup_before_replay --rounds 1 --threads 3
stress focus core_chan::channel_lookup_before_replay --rounds 10 --threads 3
stress modules core_chan:: r5_review:: story_more_lists:: z4b_release:: --rounds 3 --threads 8
for kind in missing hashless usable; do
  stress "$kind" "core_chan::channel_lookup_before_replay_${kind}_peer" --rounds 1 --threads 1
done
for name in focus missing hashless usable modules/profiles-{1,2,3}; do
  find "$r/$name" -name '*.profraw' >"$r/$name.list"
  xcrun llvm-profdata merge -sparse --num-threads=4 --failure-mode=any --input-files="$r/$name.list" -o "$r/$name.profdata"
  xcrun llvm-cov export -format=lcov -skip-expansions -instr-profile="$r/$name.profdata" "$binary" "$PWD/../TelegramCore/Sources/State/Core/SyncCoreChannelExecutors.swift" >"$r/$name.lcov"
  grep -E '^DA:(202|304|306|308|331),' "$r/$name.lcov"
done
```

## Reproduction

Use the [offline macOS build](verification.md) from a clean scratch directory with all adapter sources in place. Use its `r`, `offline`, `binary`, `CARGO_TARGET_DIR` and `TELEGRAM_CORE_LINKED_BUNDLE` variables. Capture both output streams for Cargo discovery. The following commands assume Bash.

```bash
sandbox-exec -p "$offline" cargo test --locked --offline --features linked --test linked -- --list >"$r/list.log" 2>&1
runner=("$r"/cargo/debug/deps/linked-????????????????)
focused=(
  core_chan::a_photo_post_in_a_channel_difference_keeps_its_inline_thumbnail
  core_chan::a_channel_photo_post_commits_while_its_inline_thumbnail_write_is_held
  r5_review::editing_a_cloud_message_with_a_secretly_pre_uploaded_document_sends_the_text_without_media
  story_more_lists::a_cached_profile_list_shows_pins_in_their_order_then_newest_first
  story_more_lists::a_reaction_during_a_cached_profile_refresh_restarts_only_the_in_flight_request
  z4b_release::releasing_during_the_feed_commit_cancels_only_the_queued_page
  z4b_release::subscriptions_released_while_saving_still_keep_the_saved_state
)
stress() {
  local output=$1
  shift
  sandbox-exec -p "$offline" python3 -B Roadmap/stress.py "${runner[0]}" "$r/$output" "$@"
}
stress focused "${focused[@]}" --rounds 10 --threads 7
stress owner z4b_release::releasing_during_the_feed_commit_cancels_only_the_queued_page --rounds 1 --threads 1
stress modules core_chan:: r5_review:: story_more_lists:: z4b_release:: --rounds 3 --threads 8
```

The broader command returned nonzero. Inspect the failures and export the focused profiles independently.

```bash
find "$r/focused" -name '*.profraw' >"$r/controlled.list"
xcrun llvm-profdata merge -sparse --num-threads=4 --failure-mode=any --input-files="$r/controlled.list" -o "$r/controlled.profdata"
xcrun llvm-cov export -format=lcov -skip-expansions -instr-profile="$r/controlled.profdata" "$binary" >"$r/controlled.lcov"
python3 -B coverage_report.py --output "$r/controlled.json" "$r/controlled.lcov"
```

[The runner](stress.py) takes a new output path, queries the executable with the same filters, and writes one log and a separate profile directory per round. The `attempts.csv` file retains each result. Any missing test, unexpected ID, ignored test, failure or nonzero process exit makes the run fail. Set the number of rounds before running. Do not replace a failed round with a later pass.
