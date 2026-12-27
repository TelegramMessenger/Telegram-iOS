use super::*;

fn audit(case: &str, requests: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in requests {
        push(&mut rows, case, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn value_box_strict_mode_accepts_a_valid_transaction() {
    audit(
        "D02-audit-strict",
        vec![(json!(["storeaudit", "strict"]), json!([["0042"]]))],
    );
}

#[test]
fn value_box_reader_with_unconfigured_credentials_preserves_the_original() {
    audit(
        "D02-audit-alternate",
        vec![(
            json!(["storeaudit", "alternate"]),
            json!([false, ["abcdef"]]),
        )],
    );
}

#[test]
fn value_box_locked_reader_delays_rotation_without_losing_commits() {
    audit(
        "D02-audit-lock",
        vec![
            (
                json!(["storeaudit", "contention", true]),
                json!([
                    ["aa"],
                    [
                        "failed",
                        "previous",
                        "checkpointed: the WAL could not be checkpointed"
                    ],
                    ["aa"],
                    ["migrated", "previous"],
                    ["aa", "bb"]
                ]),
            ),
            (
                json!(["storeaudit", "contention", false]),
                json!([
                    ["aa"],
                    [
                        "failed",
                        "previous",
                        "exclusive: another connection has the database open"
                    ],
                    ["aa"],
                    ["migrated", "previous"],
                    ["aa"]
                ]),
            ),
        ],
    );
}

#[test]
fn value_box_page_checks_distinguish_missing_empty_and_alternative_page_size() {
    audit(
        "D02-audit-probes",
        vec![(
            json!(["storeaudit", "probes"]),
            json!([14, true, true, true, true, 14, 26, 11, 0, true, false]),
        )],
    );
}

#[test]
fn schema_probe_reports_busy_before_rollback_then_recovers_on_same_handle() {
    audit(
        "D02-schema-lock",
        vec![(
            json!(["storeaudit", "schema-lock"]),
            json!([5, true, true, true, true, true]),
        )],
    );
}

#[test]
fn owner_open_waits_for_delayed_release_and_preserves_the_row() {
    audit(
        "D02-delayed",
        vec![(json!(["storeaudit", "delayed"]), json!([true, ["a1"]]))],
    );
}

#[test]
fn owner_open_proceeds_after_five_minute_lock_timeout_without_losing_rows() {
    audit(
        "D02-owner-timeout",
        vec![(
            json!(["storeaudit", "owner-timeout"]),
            json!([true, ["a1"]]),
        )],
    );
}

#[test]
fn standalone_migration_returns_busy_after_five_minute_lock_timeout() {
    audit(
        "D02-migration-timeout",
        vec![(
            json!(["storeaudit", "migration-timeout"]),
            json!([["unavailable", "5"], true, ["a1"]]),
        )],
    );
}

#[test]
fn edge_review_replacement_during_open_reads_new_rows_and_preserves_old_store() {
    audit(
        "OPEN-SWAP",
        vec![(
            json!(["storeaudit", "replacement"]),
            json!([true, true, false, ["22ff"], true, ["1100"], ["22ff"]]),
        )],
    );
}

fn missing_during_open(mode: &str) {
    audit(
        mode,
        vec![(
            json!(["storeaudit", mode]),
            json!([true, false, true, null, false, ["1100"], ["1100"]]),
        )],
    );
}

#[test]
fn edge_review_previous_store_disappears_before_fallback_open() {
    missing_during_open("previous-missing");
}

#[test]
fn edge_review_current_store_disappears_before_retry() {
    missing_during_open("current-missing");
}
