# Network telemetry audit

Reference revision `6e7316a65a`, packets 0126 and 0127. The source digests
match [files.csv](files.csv). The line counts and inclusive misses below come
from the pinned macOS Rust run in [rust-gaps.csv](rust-gaps.csv).
The Swift adapters call the linked TelegramCore and return observations.
Rust supplies inputs and checks results. All four additional contracts passed on macOS and the simulator. The 42 focused
simulator tests hit 153 of 157 reporter lines and 936 of 1,194 telemetry lines.
They exercised all 24 managed reporter lines and all seven policy lines that the
macOS build skips. See [verification commands](verification.md).

## Exact macOS line misses

| Source | Misses | Reason and disposition |
| --- | --- | --- |
| [NetworkTelemetry.swift](../../TelegramCore/Sources/Network/NetworkTelemetry.swift) | **65–71** | The legacy-events guard at 64 exits ahead of the override, account eligibility and server configuration. [AppLogEventCollection.swift](../../TelegramCore/Sources/State/AppLogEventCollection.swift) lines 39–45 disables legacy events on macOS at compile time. The new recording-policy matrix has separate macOS and simulator expectations for override precedence, both denied account types, and enabled configuration in an eligible account. |
| [NetworkTelemetry.swift](../../TelegramCore/Sources/Network/NetworkTelemetry.swift) | **1735** | The retry requires a real interrupted write between lines 1733 and 1734. The previous signal-delivery attempt on the GCD store thread is recorded in [unreachable.csv](unreachable.csv). A file-size limit produces a short write and a subsequent failure, which checks rollback and leaves the interrupted-write retry unmeasured. |
| [NetworkTelemetryReporter.swift](../../TelegramCore/Sources/Network/NetworkTelemetryReporter.swift) | **45, 54, 60–61** | The private recursive converter receives JSONSerialization output at 24–27. Every JSON value type has a conversion branch, so valid array and dictionary children cannot take the failed-recursion returns, and the fallback has no valid JSON input. Existing encoding assertions cover nulls, Booleans, fractions and containers, along with top-level scalar and encoder rejection. |
| [NetworkTelemetryReporter.swift](../../TelegramCore/Sources/Network/NetworkTelemetryReporter.swift) | **173–175** | The managed reporter exits at 172 on macOS. On the legacy-enabled target the existing `managed` probe supplies a real offline account whose `Network.makeForTesting` has no recorder. Its completion checks the absent-recorder outcome on that target. |
| [NetworkTelemetryReporter.swift](../../TelegramCore/Sources/Network/NetworkTelemetryReporter.swift) | **176–188** | Constructing the managed reporter and subscribing to configuration both require the legacy-enabled path. The new preferences contract initializes an offline network with recording enabled, then observes labels as the real Postbox preference changes from disabled to enabled to disabled. It exercises the disabled branch and variant sanitization on that target. The existing delayed-report contract checks the managed enqueue closure when the first scheduled check finds data due. |
| [NetworkTelemetryReporter.swift](../../TelegramCore/Sources/Network/NetworkTelemetryReporter.swift) | **189–196** | Scheduling runs only with a recorder, legacy events and enabled preferences. The existing delayed contract observes the initial 60-second check on a legacy-enabled target. The new preferences contract covers enabling and disabling a live subscription before that check. |

Pinned counts are **1,186 / 1,194** instrumented lines in the recorder and
**129 / 157** in the reporter. The historical [gaps.csv](gaps.csv) combines
other profiles and has separate denominators and outcomes. No line counts
in this audit credit the new contracts.

## Contract IDs

| Rust test | Observable behavior |
| --- | --- |
| `net_telemetry::recording_policy_prioritizes_platform_and_overrides_before_account_eligibility` | macOS vetoes every case. Where legacy events are allowed, a forced enable bypasses role and configuration checks, a forced disable wins over an enabled configuration, supplementary accounts and extensions are excluded independently, and the server switch enables an eligible account. |
| `net_telemetry::reporter_starts_enqueue_before_commit_and_preserves_failures_recorded_during_enqueue` | Constructing the signal leaves the period and pending failures intact. The enqueue signal starts with the old sequence list, emits a summary and two failure chunks under one hexadecimal ID, and receives another failure during enqueue. The report commits before acknowledgment and removes only its own sequences. Closing and reopening preserves the new failure and its period. A disposed report does not forward a late completion. Acknowledging the next report forwards completion exactly once and the final reopen has no pending failures. |
| `net_telemetry::enqueue_stores_each_event_in_order_even_when_the_subscription_is_disposed` | Postbox snapshots observe the actual operation log after empty and nonempty batches. Where legacy events are allowed, duplicate event types, order, fractional payload data, one timestamp per batch, the account-independent peer and a missing collection ID are retained after immediate disposal. macOS has no legacy entries. |
| `net_telemetry::managed_reporting_uses_live_preferences_to_label_an_existing_recorder` | The network starts under its launch label and follows three persisted configuration updates on the legacy-enabled target, including labels applied when reporting is disabled. macOS starts without a recorder. The immediate snapshots contain no queued events. |
| `net_telemetry::a_record_that_cannot_be_written_whole_leaves_the_file_as_it_was` | Existing file-size-limit contract checks that an incomplete append preserves the line count and preceding record, leaves no fragment of the new record, and retains the failure in memory. |
| `net_telemetry_store::the_reporter_commits_a_due_report_as_soon_as_it_is_queued` | Existing contract covers due, not due, empty report, synchronous enqueue, JSON encoding and managed completion with the offline account. |
| `z3e_telemetry_wait::a_due_report_is_queued_a_minute_after_start_only_where_legacy_events_are_allowed` | Existing legacy-enabled test observes the initial real timer, a restored older period, the queued summary and the resulting recorder state. macOS completes without recording or writing an event. |

## Residual risks

- The first real delayed enqueue passed on the simulator. The build-dependent
  default for disabled recording with no override remains untested on a
  legacy-enabled target. The full 15-minute repeat, cancellation
  at the timer boundary and simultaneous account scheduling remain unverified.
- The file-size-limit case exercises partial append rollback. It does not
  establish interrupted-write retry, crash recovery between a Postbox commit
  and recorder cleanup, or file replacement failure after the queue is started.
- The Postbox contract reads an actual transaction after subscription disposal.
  It does not establish process-crash durability or server acceptance.
- Foundation type changes could invalidate the dead-branch classification.
  Existing encoder cases should be rerun when its input domain changes.

To repeat the focused checks, run
`cargo test --locked --features linked --test linked net_telemetry` against
the linked bundle, then `cargo test --locked --features linked --test linked
z3e_telemetry_wait` separately for the real-delay contract.
