# Story contract outcomes

Rust owns the inputs, wire packets, expected state, and assertions. Swift observes the reference API, callback sequence, cache bytes, and recorded requests. The schedules use reply gates, state emissions, and queue barriers. The three new cases passed against the linked SwiftPM bundle.

## Folder owner lifetime

`story_folders::dropping_the_folder_list_during_a_rename_keeps_the_write_and_suppresses_its_callback` runs on a fresh store for each owner schedule. Both start with story 1 pinned and folders `[(3, "Old"), (4, "Keep")]`. Both submit exactly one `stories.updateAlbum` for user 7 with access hash 1007, flag 1, album 3, and title `Requested title`. The held reply names album 3 and supplies `Server title`.

| Owner at gate release | Callbacks while gated | Callbacks after the cache write and main-queue barrier | Committed profile head |
|---|---|---|---|
| Retained | `[]` | `[true]` | Story 1 and its pin survive. Folders are `[(3, "Server title"), (4, "Keep")]`. |
| Released | `[]` | `[]` | Same exact bytes as the retained case. |

The request disposable stays alive in both schedules. An item-cache view observes changed bytes, and a subsequent Postbox transaction delivered on the main queue samples the result after the rename callback's queue handoff. The retained schedule checks that the callback observer can receive the success.

## Album item ordering

`story_folders::album_order_validates_locally_and_only_a_matching_reply_invalidates_the_album_cache` starts with a profile head and separate cached pages for albums 3 and 4. Album 3 initially holds stories 1 and 2. Album 4 holds story 3.

| Input or reply | Completion | `stories.updateAlbum` requests at this step | Cache outcome |
|---|---|---|---|
| Profile context with no album ID, order `[2, 1]` | `false` | 0 | All three heads keep their original bytes. |
| Album ID 0, order `[2, 1]` | `false` | 0 | All three heads keep their original bytes. |
| Album ID 2147483648, order `[2, 1]` | `false` | 0 | All three heads keep their original bytes. |
| Album 3, order `[2, 0, 1]` | `false` | 0 | All three heads keep their original bytes. |
| Album 3, empty order | `true` | 0 | All three heads keep their original bytes. |
| Album 3, order `[2, 2, 1]`, reply naming album 4 | `false` | 1 | All three heads keep their original bytes. |
| Album 3, order `[2, 2, 1]`, reply naming album 3 | `true` | 1 | Album 3's head is removed. The profile and album 4 keep their original bytes. |

Each step checks the cache bytes and cumulative request packets. Both server cases send the same packet with flag 8, user 7 with access hash 1007, album 3, and deduplicated order `[2, 1]`.

## Viewer pagination

`story_viewers::a_held_viewer_page_blocks_only_its_own_list_and_merges_once_when_released` holds the second reply for the main list. Request snapshots follow a Postbox read barrier. Each request uses the story and peer fixed by the fixture and a page limit of 50.

| Checkpoint | Main list | Search list | Cumulative viewer RPCs |
|---|---|---|---|
| Head received, repeated loads while the tail is held | Count 4, reacted 2, cursor `next`, one row for user 41 (stars) | | 2, flags 0 for offsets `""` and `next` |
| Search settles while the tail remains held, then main is asked to load again | Same count, reaction count, cursor, and row | Count 1, reacted 0, no cursor, one row for user 43 | 3, adding flags 2, query `other`, and offset `""` |
| Tail released and both exhausted lists are asked to load again | Count 2, reacted 2, no cursor, rows 41 then 42 (heart) | Same count, reaction count, cursor, and row | Same 3 exact packets |

`story_viewers::repeated_loads_while_in_flight_issue_one_request_and_a_failed_tail_keeps_the_first_page` now samples the held request after repeated loads. It sees exactly one contacts request with empty offset while the gate is closed, then one contacts request at `tail`. The failed tail clears pagination and leaves both head rows and their reaction count intact.

The three new IDs and the strengthened viewer test are outside the historical `core_chan:: r5_review:: story_more_lists:: z4b_release::` stress filters. The [42-ID stress run](concurrency.md#story-reaction-delivery-fix) remains the baseline.
