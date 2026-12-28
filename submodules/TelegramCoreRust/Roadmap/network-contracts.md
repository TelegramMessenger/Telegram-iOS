# Multiplexed request contracts

Rust defines the schedules and compares each full trace. The linked Swift bridge sends scripted transport results and records worker lookups, submitted request IDs, transport cancellations, and signal events. A drain places a synchronous barrier on the manager queue. Timer snapshots read the pending idle timer handles on that queue. Each handle receives a trace ID on first observation, and its disposal flag remains observable after it leaves the pending set.

## Idle timer lifecycle

`netmore_manager::idle_timers_arm_on_completion_and_cancellation_and_dispose_on_reuse_and_release` holds one request each on `dc2`, `dc3`, and `dc4`.

| Step | Active timer IDs | Disposed flags in timer ID order |
|---|---|---|
| All three requests are in flight | `[]` | `[]` |
| Request `idle` on `dc2` succeeds | `[0]` | `[false]` |
| Subscriber disposes request `cancel` on `dc3` | `[0, 1]` | `[false, false]` |
| Request `warm` reuses the `dc2` worker | `[1]` | `[true, false]` |
| Request `warm` fails with `400 FILE_PART_INVALID` | `[1, 2]` | `[true, false, false]` |
| Manager is released and its queue drains | `null` | `[true, true, true]` |

The request IDs are exactly `[1, 2, 3, 4]` and worker lookups are exactly `["dc2", "dc3", "dc4"]`. Transport disposal indices are `[1, 2]`, for `cancel` and the still-busy `dc4` request. A late success for `cancel` and a late failure for the released `dc4` request add no events. The event log is exactly `[["value", "idle", true], ["completed", "idle"], ["error", "warm", 400, "FILE_PART_INVALID"]]`.

The existing `idle_worker_expires_while_a_busy_target_retains_its_worker` test still exercises the actual 20-minute deadline. It requires initial lookups `["dc2", "dc3"]` and a single later lookup `["dc2"]` after the 1,220-second wait. Its request IDs are `[1, 2, 3, 4, 5]` and its event log is `[["value", "idle", true], ["error", "warm", 400, "FILE_PART_INVALID"]]`.

## Negative controls

| Rust case | Input and exact outcome |
|---|---|
| `canceled_requests_stay_silent_while_a_false_reply_still_completes` | The first 12 requests fill `dc2`. Disposing queued request ID 12 leaves the sent IDs at `0..=11`. Disposing in-flight ID 11 cancels transport index 11 and admits ID 13. The final sent IDs are `0..=11` followed by `13`, and the only transport cancellation is `[11]`. Late success and failure for index 11 add no events. The TL `boolFalse` reply to live transport index 12 yields exactly `[["value", "live", false], ["completed", "live"]]`. |
| `disposing_a_request_with_no_worker_leaves_a_live_target_free_to_complete` | The initial worker lookup is `["dc2"]` with zero sends and zero events. After the queued request is disposed, the worker lookup is `["dc3"]`, the sent IDs are `[2]`, and there are zero transport cancellations. The TL `boolTrue` reply yields exactly `[["value", "live", true], ["completed", "live"]]`. |

The three new cases passed against the linked SwiftPM bundle.
