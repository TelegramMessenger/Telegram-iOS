use super::*;

#[test]
fn group_counters_round_trip_preserves_namespaces_and_wraps_totals() {
    let mut rows = vec![];
    for (input, expected) in [
        (json!([]), json!([[], 0, 0])),
        (
            json!([[12, 3, 1], [-1, 5, 2], [12, 7, 4]]),
            json!([[[-1, 5, 2], [12, 7, 4]], 12, 6]),
        ),
        (
            json!([[0, i32::MAX, 1], [1, 1, 1]]),
            json!([[[0, i32::MAX, 1], [1, 1, 1]], i32::MIN, 2]),
        ),
    ] {
        push(
            &mut rows,
            "BADGE-GROUP",
            json!(["badgegaps", "summary", input]),
            expected,
            json!([]),
        );
    }
    check(rows)
}

#[test]
fn peer_read_equality_ignores_order_and_requires_matching_namespaces() {
    let mut rows = vec![];
    push(
        &mut rows,
        "BADGE-EQ",
        json!(["badgegaps", "state"]),
        json!([
            6,
            null,
            true,
            false,
            4,
            3,
            true,
            false,
            true,
            [true, false, false, false]
        ]),
        json!([]),
    );
    check(rows)
}
#[test]
fn explicit_refresh_identifies_changed_stats_and_deadline_independently() {
    let mut rows = vec![];
    push(
        &mut rows,
        "BADGE-REFRESH",
        json!([
            "badgegaps",
            "refresh",
            null,
            [4, 60],
            null,
            [4, 30],
            [1, 30],
            [1, null],
            null
        ]),
        json!([
            [false, false, null, null],
            [true, true, 4, 60],
            [false, false, 4, 60],
            [false, true, 4, 30],
            [true, false, 1, 30],
            [false, true, 1, null],
            [false, false, 1, null]
        ]),
        json!([]),
    );
    check(rows)
}

#[test]
fn group_summary_survives_cache_drop_reopen_and_namespace_removal() {
    let mut rows = vec![];
    for (operation, result) in [
        (
            json!(["badgegaps", "stored", [[2, 9, 2], [4, 3, 1]]]),
            json!([12, 3]),
        ),
        (json!(["restart"]), json!([])),
        (json!(["badgegaps", "stored", null]), json!([12, 3])),
        (json!(["badgegaps", "stored", []]), json!([0, 0])),
        (json!(["restart"]), json!([])),
        (json!(["badgegaps", "stored", null]), json!([0, 0])),
    ] {
        push(&mut rows, "BADGE-DISK", operation, result, json!([]));
    }
    check(rows)
}
