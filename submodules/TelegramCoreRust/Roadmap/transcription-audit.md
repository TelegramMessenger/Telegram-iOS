# Audio file transcription audit

Reference revision `6e7316a65a`, packet 0275, macOS. The source matches the recorded coverage locations. The [Rust line inventory](rust-gaps.csv#L624) records 147 of 148 instrumented lines hit, with line **163** as the sole miss. All 16 tests in the linked transcription target passed on macOS, including the six additions below.

## Miss and defensive branch

| Production lines | Disposition |
|---|---|
| [162–163](../../TelegramCore/Sources/TelegramEngine/Messages/AudioFileTranscription.swift#L162) | The missed line returns `.inputFileInvalid` for an encrypted upload result. This entry point fixes `encrypt: false` at line 117. Multipart upload only builds a key when encryption is enabled and emits `.inputSecretFile` only when that key exists. That arm cannot be reached through this entry point with its production uploader. The same error is reachable from the RPC and tested separately. [Key creation](../../TelegramCore/Sources/Network/MultipartUpload.swift#L445), [result selection](../../TelegramCore/Sources/Network/MultipartUpload.swift#L513) |
| [134](../../TelegramCore/Sources/TelegramEngine/Messages/AudioFileTranscription.swift#L134) | The line has a hit in the inventory. The defensive `.generic` exit is a separate branch. The RPC is typed to `Api.messages.TranscribedAudio` with one case. Network emits a typed value or an RPC failure, so a malformed response does not exercise this exit. [Typed request and response forwarding](../../TelegramCore/Sources/Network/Network.swift#L1162) |

## Rust contracts

The IDs below are in [tests/transcription.rs](../tests/transcription.rs). The [Swift bridge](../SwiftTests/TelegramCoreRustTests/TranscriptionTests.swift) feeds the real resolver and records emissions and source disposals. The timing probe calls the public engine with an offline transport and returns the raw elapsed time, request count and callback trace. The file error cases use the existing `linked-z9_transcription` bridge and read the trial preference from the account Postbox.

| Test ID | Source lines and observable behavior |
|---|---|
| `stream::request_completion_after_a_pending_value_leaves_matching_updates_active` | 69–103. The request completes after a pending value. One unrelated final is ignored, the matching final is delivered, and the resolver completes once. |
| `stream::cancelling_before_a_reply_disposes_both_sources_without_a_terminal_event` | 104–108. Cancel an idle resolver subscription. Both source disposals occur once, request before updates, and subsequent attempts to send an acknowledgment and a final produce no trace rows. |
| `stream::cancelling_from_a_pending_callback_ignores_reentrant_replies_and_updates` | 69–108. Cancel inside the first pending callback. Request teardown attempts a new acknowledgment, a matching final and an error synchronously on the resolver queue while upstream teardown is unwinding. Rust requires the initial value and both disposal rows in order. |
| `stream::language_rpc_failure_completes_before_the_unanswered_request_deadline` | 169–179. One RPC error and one unanswered RPC both emit an empty list and complete. The former must complete before 1,900 ms and the latter between 1,900 and 10,000 ms, measured from subscription with the monotonic clock. |
| `stream::file_upload_and_non_flood_rpc_errors_preserve_the_existing_trial_state` | 117–132, 148–149. An upload error that resembles an RPC transcription error becomes `.generic` without issuing the transcription RPC. The RPC cases preserve two actionable errors and treat an overflowing flood wait as generic. All four preserve the pre-existing trial cooldown and zero quota. |
| `stream::file_flood_wait_starts_at_the_wall_clock_and_clamps_at_int32_max` | 37–38, 148–159. A zero-second wait stores a Unix second between Rust’s before and after readings. The maximum accepted wait stores `Int32.max`. Both report the original mapped errors with zero quota and no transcription value. |

Existing tests `stream::early_final_wins_over_later_partials_and_duplicate_finals_for_the_same_id`, `stream::confirmed_request_overrides_early_updates_and_closes_the_stream`, `stream::latest_early_pending_update_replaces_the_request_and_only_matching_ids_advance_it`, and `stream::request_errors_terminate_without_replaying_unconfirmed_updates` exercise the other resolver terminal and buffering paths. The existing [120-second test](../tests/linked/z3e_transcription_wait.rs), `only_an_unanswered_transcription_times_out_and_a_pending_one_without_updates_stays_open`, covers line 166. SwiftSignalKit invalidates the timeout on the first emitted value, error or completion. One pending value can therefore leave the stream open beyond the initial deadline.

## Residual risks

- The cancellation cases sample idle disposal and reentry from one pending callback. They do not measure network cancellation during an upload, cancellation while a reply transaction is committing, concurrent timer expiry and delivery, or updates injected through the state manager. Some guards overlap with downstream subscription termination, so a line hit does not establish that every guard is independently sensitive to mutation.
- The language timer test depends on host scheduling. The flood wait bounds assume the wall clock does not jump during the test. The file timer remains covered by the separate long-running test and is not accelerated by the new adapter.
- The transport injects scripted results and errors. Live server behavior and byte-level malformed responses are outside these cases. Reachability conclusions for the two defensive branches are based on the pinned call graph and response type.

Swift parsing and Rust formatting passed. Independent mutation checks remain open. With the updated macOS test bundle selected through `TELEGRAM_CORE_LINKED_BUNDLE`, run `cargo test --locked --offline --features linked --test transcription -- --test-threads=1`. To include the existing file deadline test, run `cargo test --locked --offline --features linked --test linked -- z3e_transcription_wait:: --test-threads=1`.
