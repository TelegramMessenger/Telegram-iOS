use super::*;

fn queue_case(id: &str, steps: impl IntoIterator<Item = (Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn manual_indices_sort_locally_while_merged_order_tracks_insertion() {
    let high = json!(["51", 90, 1, "high"]);
    let low = json!(["51", 3, 2, "low"]);
    queue_case(
        "QBND01",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, 90, true, "high"],
                    ["log-add", "51", 7, 3, true, "low"],
                    ["log-list", "51", 7, 1],
                    ["log-list", "51", 7, 0],
                    ["log-next", "51", 7]
                ]),
                json!([[low], [low, high], 0]),
            ),
            (
                json!(["ops", "watch", "merged", "order", 7, null, 2]),
                json!([[high, low]]),
            ),
        ],
    );
}

#[test]
fn reset_without_rows_persists_only_for_the_selected_peer_and_tag() {
    queue_case(
        "QBND02",
        [
            (json!(["ops", "tx", ["log-reset", "51", 7, 19]]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-next", "51", 8],
                    ["log-next", "52", 7],
                    ["log-add", "51", 7, null, false, "resume"],
                    ["log-list", "51", 7, 0],
                    ["log-next", "51", 7]
                ]),
                json!([0, 0, [["51", 19, null, "resume"]], 20]),
            ),
        ],
    );
}

#[test]
fn inclusive_cut_handles_the_maximum_manual_local_index() {
    queue_case(
        "QBND03",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, 2147483647, true, "last"],
                    ["log-cut", "51", 7, 2147483646],
                    ["log-list", "51", 7, 0],
                    ["log-cut", "51", 7, 2147483647],
                    ["log-list", "51", 7, 0]
                ]),
                json!([[["51", 2147483647, 1, "last"]], []]),
            ),
            (
                json!(["ops", "watch", "merged", "empty", 7, null, 1]),
                json!([[]]),
            ),
        ],
    );
}

#[test]
fn clearing_one_log_preserves_matching_local_indices_in_sibling_logs() {
    queue_case(
        "QBND04",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, null, true, "drop"],
                    ["log-add", "52", 7, null, true, "peer"],
                    ["log-add", "51", 8, null, true, "tag"],
                    ["log-clear", "51", 7],
                    ["log-clear", "51", 7]
                ]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["ops", "watch", "merged", "peers", 7, null, 3]),
                json!([[["52", 0, 2, "peer"]]]),
            ),
            (
                json!(["ops", "watch", "merged", "tags", 8, null, 3]),
                json!([[["51", 0, 3, "tag"]]]),
            ),
        ],
    );
}

#[test]
fn missing_move_does_not_reserve_a_merged_index() {
    queue_case(
        "QBND05",
        [(
            json!([
                "ops",
                "tx",
                ["log-update", "51", 7, 0, "move", "ghost"],
                ["log-next", "51", 7],
                ["log-add", "51", 7, null, true, "first"],
                ["log-list", "51", 7, 0]
            ]),
            json!([null, 0, [["51", 0, 1, "first"]]]),
        )],
    );
}

#[test]
fn demoting_an_already_local_row_still_applies_the_payload_change() {
    queue_case(
        "QBND06",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, null, false, "before"],
                    ["log-update", "51", 7, 0, "remove", "after"],
                    ["log-list", "51", 7, 0]
                ]),
                json!([["51", 0, null, "before"], [["51", 0, null, "after"]]]),
            ),
            (
                json!(["ops", "watch", "merged", "local", 7, null, 1]),
                json!([[]]),
            ),
        ],
    );
}

#[test]
fn promoting_a_demoted_row_after_reopen_keeps_the_edited_payload() {
    queue_case(
        "QBND07",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, null, true, "a"],
                    ["log-update", "51", 7, 0, "remove", "b"]
                ]),
                json!([["51", 0, 1, "a"]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-update", "51", 7, 0, "move", null],
                    ["log-list", "51", 7, 0],
                    ["log-next", "51", 7]
                ]),
                json!([["51", 0, null, "b"], [["51", 0, 2, "b"]], 1]),
            ),
        ],
    );
}

#[test]
fn repeated_moves_leave_only_the_last_merged_position_after_reopen() {
    queue_case(
        "QBND08",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, 5, true, "a"],
                    ["log-update", "51", 7, 5, "move", "b"],
                    ["log-update", "51", 7, 5, "move", "c"]
                ]),
                json!([["51", 5, 1, "a"], ["51", 5, 2, "b"]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["ops", "watch", "merged", "moved", 7, null, 4]),
                json!([[["51", 5, 3, "c"]]]),
            ),
        ],
    );
}

#[test]
fn deleting_a_local_row_leaves_the_live_merged_window_silent() {
    queue_case(
        "QBND09",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "51", 7, null, false, "local"],
                    ["log-add", "51", 7, null, true, "visible"]
                ]),
                json!([]),
            ),
            (
                json!(["ops", "watch", "merged", "window", 7, null, 1]),
                json!([[["51", 1, 1, "visible"]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-remove", "51", 7, 0],
                    ["log-next", "51", 7]
                ]),
                json!([true, 2]),
            ),
            (json!(["ops", "drain", "window"]), json!([[]])),
        ],
    );
}

#[test]
fn merged_peer_filter_applies_before_the_window_limit() {
    queue_case(
        "QBND10",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "52", 7, null, true, "other"],
                    ["log-add", "51", 7, null, true, "first"],
                    ["log-add", "51", 7, null, true, "second"]
                ]),
                json!([]),
            ),
            (
                json!(["ops", "watch", "merged", "peer", 7, "51", 1]),
                json!([[["51", 0, 2, "first"]]]),
            ),
            (
                json!(["ops", "tx", ["log-remove", "51", 7, 0]]),
                json!([true]),
            ),
            (
                json!(["ops", "drain", "peer"]),
                json!([[[["51", 1, 3, "second"]]]]),
            ),
        ],
    );
}

#[test]
fn pending_action_with_empty_payload_survives_reopen_until_explicit_removal() {
    let id = json!(["51", 0, 1]);
    queue_case(
        "QBND11",
        [
            (
                json!(["ops", "tx", ["add", id, "sent"], ["pending-set", 3, id, ""]]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-get", 3, id],
                    ["pending-count", 3, "51", 0],
                    ["pending-set", 3, id, null],
                    ["pending-get", 3, id],
                    ["pending-count", 3, "51", 0]
                ]),
                json!(["", 1, null, 0]),
            ),
        ],
    );
}

#[test]
fn pending_actions_do_not_transfer_to_a_recreated_message() {
    let id = json!(["51", 0, 2]);
    queue_case(
        "QBND12",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", id, "sent"],
                    ["pending-set", 1, id, "stale"],
                    ["delete", id]
                ]),
                json!([]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["add", id, "sent"],
                    ["pending-get", 1, id],
                    ["pending-count", 1, "51", 0],
                    ["pending-set", 1, id, "new"],
                    ["pending-list", 1]
                ]),
                json!([null, 0, [["51", 0, 2, "new"]]]),
            ),
        ],
    );
}

#[test]
fn clearing_one_namespace_preserves_pending_action_on_equal_numeric_id() {
    let a = json!(["51", 0, 8]);
    let b = json!(["51", 1, 8]);
    queue_case(
        "QBND13",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", a, "sent"],
                    ["add", b, "sent"],
                    ["pending-set", 2, a, "a"],
                    ["pending-set", 2, b, "b"],
                    ["pending-set", 2, a, null]
                ]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-list", 2],
                    ["pending-count", 2, "51", 0],
                    ["pending-count", 2, "51", 1]
                ]),
                json!([[["51", 1, 8, "b"]], 0, 1]),
            ),
        ],
    );
}

#[test]
fn pending_action_survives_delivery_until_message_deletion() {
    let id = json!(["51", 0, 3]);
    queue_case(
        "QBND14",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", id, "unsent"],
                    ["pending-set", 1, id, "retain"]
                ]),
                json!([]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["update", id, "sent"],
                    ["outbox"],
                    ["pending-get", 1, id],
                    ["delete", id],
                    ["pending-list", 1]
                ]),
                json!([[], "retain", []]),
            ),
        ],
    );
}

#[test]
fn deleting_failed_message_preserves_equal_id_for_another_peer() {
    let a = json!(["51", 0, 5]);
    let b = json!(["52", 0, 5]);
    queue_case(
        "QBND15",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", a, "failed"],
                    ["add", b, "failed"],
                    ["delete", a],
                    ["failed-list", "51"],
                    ["failed-list", "52"]
                ]),
                json!([[], [b]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["outbox"],
                    ["failed-list", "51"],
                    ["failed-list", "52"]
                ]),
                json!([[b], [], [b]]),
            ),
        ],
    );
}

#[test]
fn retrying_failed_message_as_sending_switches_live_queues() {
    let id = json!(["51", 0, 6]);
    queue_case(
        "QBND16",
        [
            (json!(["ops", "tx", ["add", id, "failed"]]), json!([])),
            (
                json!(["ops", "watch", "failed", "failure", "51"]),
                json!([[id]]),
            ),
            (json!(["ops", "watch", "unsent", "retry"]), json!([[]])),
            (
                json!([
                    "ops",
                    "tx",
                    ["update", id, "sending"],
                    ["outbox"],
                    ["failed-list", "51"]
                ]),
                json!([[id], []]),
            ),
            (
                json!(["ops", "drain", "failure", "retry"]),
                json!([[[]], [[id]]]),
            ),
        ],
    );
}

#[test]
fn delivery_of_failed_unsent_message_clears_both_queues_durably() {
    let id = json!(["51", 0, 7]);
    queue_case(
        "QBND17",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", id, "failed-unsent"],
                    ["failed-list", "51"],
                    ["outbox"]
                ]),
                json!([[id], [id]]),
            ),
            (json!(["ops", "tx", ["update", id, "sent"]]), json!([])),
            (json!(["restart"]), json!([])),
            (json!(["ops", "watch", "unsent", "sending"]), json!([[]])),
            (
                json!(["ops", "tx", ["outbox"], ["failed-list", "51"]]),
                json!([[], []]),
            ),
        ],
    );
}

#[test]
fn batch_delete_clears_mixed_outbox_and_pending_actions_across_peers() {
    let a = json!(["51", 0, 1]);
    let b = json!(["52", 0, 2]);
    queue_case(
        "QBND18",
        [
            (
                json!([
                    "ops",
                    "tx",
                    ["add", a, "sending"],
                    ["add", b, "failed"],
                    ["pending-set", 1, a, "one"],
                    ["pending-set", 2, b, "two"],
                    ["outbox"]
                ]),
                json!([[a, b]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["delete", b, a],
                    ["outbox"],
                    ["pending-list", 1],
                    ["pending-list", 2],
                    ["pending-count", 1, "51", 0],
                    ["pending-count", 2, "52", 0]
                ]),
                json!([[], [], [], 0, 0]),
            ),
        ],
    );
}
