use super::*;

fn audit_chat(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn chataudit_new_group_validation_and_extra_row_read_state() {
    audit_chat(
        "audit-chat-validation",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "one", false, null],
                    ["peer", 2, "two", false, null],
                    ["message", 1, null],
                    ["read", 1, 3],
                    ["read", 2, 4],
                    ["extra", 2]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["validate"], ["include", 1]]),
                json!([[]]),
            ),
            (
                json!(["chataudit", ["validate"], ["compare"], ["recount"]]),
                json!([[[0, 0]], [false, true, false, 4], [3, 3, 1]]),
            ),
        ],
    );
}

#[test]
fn chataudit_forum_and_linked_peer_recount() {
    audit_chat(
        "audit-chat-recount",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "forum", true, null],
                    ["peer", 2, "linked", false, 3],
                    ["peer", 3, "owner", false, null],
                    ["message", 1, 1],
                    ["message", 2, null],
                    ["include", 1],
                    ["include", 2]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["topic", 1, 4], ["read", 1, 5], ["read", 2, 2]]),
                json!([]),
            ),
            (
                json!(["chataudit", ["recount"], ["raw"]]),
                json!([[3, 3, 2], 3]),
            ),
            (
                json!([
                    "chataudit",
                    ["peer", 1, "renamed", true, null],
                    ["cache", 1],
                    ["topic", 1, 0]
                ]),
                json!([]),
            ),
            (json!(["chataudit", ["raw"]]), json!([7])),
        ],
    );
}

#[test]
fn chataudit_archive_caps_pins_and_regular_rows_together() {
    let mut seed = vec![json!("pages"), json!("tx")];
    for p in 1..=10 {
        seed.push(json!(["seed", p, 1, p * 10, 1]));
    }
    let latest: Vec<_> = (3..=10).rev().map(|p| json!([p, false])).collect();
    audit_chat(
        "audit-chat-archive",
        vec![
            (Value::Array(seed), json!([])),
            (json!(["chats", "tx", ["pin", 1, [1, 2]]]), json!([])),
            (
                json!(["pages", "groups", 0, "tail", 15]),
                json!([[[1, null, latest]]]),
            ),
            (json!(["pages", "stop"]), json!([])),
        ],
    );
}

#[test]
fn chataudit_filtered_list_waits_for_peer_metadata() {
    audit_chat(
        "audit-chat-hydration",
        vec![
            (
                json!(["pages", "watch", 0, "tail", 8, [], [], []]),
                json!([[null, [], null]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["message", 25, 1, 110, "pending"],
                    ["include", 25, 0, null]
                ]),
                json!([]),
            ),
            (json!(["pages", "stop"]), json!([])),
            (
                json!(["pages", "watch", 0, "tail", 8, [], [], []]),
                json!([[null, [], null]]),
            ),
            (json!(["pages", "stop"]), json!([])),
            (
                json!(["pages", "watch", 0, "tail", 8]),
                json!([[null, [[25, 1, 110, -1]], null]]),
            ),
            (json!(["pages", "stop"]), json!([])),
            (json!(["chats", "tx", ["peer", 25, "loaded"]]), json!([])),
            (
                json!(["pages", "watch", 0, "tail", 8, [], [], []]),
                json!([[null, [[25, 1, 110, -1]], null]]),
            ),
            (json!(["pages", "stop"]), json!([])),
        ],
    );
}

#[test]
fn chataudit_tracks_a_single_hole_above_lower_anchor() {
    audit_chat(
        "audit-chat-onlyhole",
        vec![
            (json!(["folders", "tx", ["hole", 0, 111]]), json!([])),
            (
                json!(["pages", "watch", 0, null, 6]),
                json!([[null, [["hole", 111]], null]]),
            ),
            (json!(["replaychats", "holes"]), json!([[0, 111]])),
            (json!(["pages", "stop"]), json!([])),
        ],
    );
}

#[test]
fn chataudit_table_lookup_after_group_clear() {
    audit_chat(
        "audit-chat-clear",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 8, "row", false, null],
                    ["message", 8, null],
                    ["include", 8]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["lookup", 8], ["clear"]]),
                json!([[500, 500]]),
            ),
            (json!(["chataudit", ["lookup", 8]]), json!([[null, null]])),
        ],
    );
}

#[test]
fn chataudit_replay_resolves_archived_read_changes_and_send_failures() {
    audit_chat(
        "audit-chat-replay",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "sender", false, null],
                    ["peer", 2, "regular", false, null],
                    ["peer", 3, "forum", true, null],
                    ["message", 1, null],
                    ["message", 2, null],
                    ["message", 3, 1],
                    ["message", 4, null],
                    ["include", 1],
                    ["archive", 2],
                    ["archive", 3],
                    ["include", 4]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["cache", 2], ["read", 2, 0], ["read", 3, 0]]),
                json!([]),
            ),
            (
                json!(["chataudit", ["capture"], ["recount"]]),
                json!([[[2, false], [3, false]], [0, 0, 0]]),
            ),
            (
                json!([
                    "chataudit",
                    ["read", 2, 4],
                    ["read", 3, 1],
                    ["topic", 3, 5],
                    ["failed", 1]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["replay"]]),
                json!([[true, [[2, true], [3, true]], true, false, false, false]]),
            ),
        ],
    );
}

#[test]
fn chataudit_combined_peer_and_cache_change_switches_to_threads_once() {
    audit_chat(
        "audit-chat-thread-mode",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "regular", false, null],
                    ["message", 1, 1],
                    ["include", 1]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["read", 1, 5], ["topic", 1, 3]]),
                json!([]),
            ),
            (json!(["chataudit", ["raw"]]), json!([5])),
            (
                json!([
                    "chataudit",
                    ["peer", 1, "forum", true, null],
                    ["threadMode", 1]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["raw"], ["recount"]]),
                json!([1, [1, 1, 1]]),
            ),
        ],
    );
}

#[test]
fn chataudit_owner_cache_replay_keeps_unpinned_alias_unique() {
    audit_chat(
        "audit-chat-alias",
        vec![
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 21, "owner", null, null, false],
                    ["put", 22, "alias", 21, null, true]
                ]),
                json!([]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 22, 0, null],
                    ["message", 22, 1, 100, "one"]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "watch", "rows", [], []]),
                json!([[[22, null, 1]]]),
            ),
            (json!(["peers", "tx", ["cache", 21, [31], null]]), json!([])),
            (json!(["replaychats", "stop"]), json!([])),
        ],
    );
}

#[test]
fn chataudit_message_anchor_at_a_hole_keeps_the_boundary_visible() {
    audit_chat(
        "audit-chat-hole-anchor",
        vec![
            (json!(["folders", "tx", ["hole", 0, 111]]), json!([])),
            (
                json!(["pages", "watch", 0, [7, 111, 111, -1], 6]),
                json!([[null, [["hole", 111]], null]]),
            ),
            (json!(["pages", "stop"]), json!([])),
        ],
    );
}

#[test]
fn filtered_search_skips_a_stale_name_index_when_peer_data_is_missing() {
    audit_chat(
        "CHAT-ORPHAN",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 9, "violet", false, null],
                    ["message", 9, null],
                    ["include", 9]
                ]),
                json!([]),
            ),
            (
                json!([
                    "chataudit",
                    ["query", "vio"],
                    ["unindexPeer", 9],
                    ["query", "vio"]
                ]),
                json!([[9], true, []]),
            ),
        ],
    );
}

#[test]
fn fresh_chat_list_retains_earlier_failure_until_failed_row_is_removed() {
    audit_chat(
        "FRESH-FAILURE",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "sender", false, null],
                    ["peer", 2, "other", false, null],
                    ["message", 1, null],
                    ["message", 2, null],
                    ["include", 1],
                    ["include", 2]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["failed", 1]]),
                json!([[10, false]]),
            ),
            (
                json!([
                    "chataudit",
                    ["fresh-status", 1],
                    ["fresh-status", 2],
                    ["later", 1]
                ]),
                json!([[11, true], [10, false]]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["remove-failure", 1]]),
                json!([[12, true]]),
            ),
            (
                json!(["chataudit", ["fresh-status", 1], ["fresh-status", 2]]),
                json!([[12, false], [10, false]]),
            ),
        ],
    );
}

#[test]
fn chataudit_reindex_clamps_wrapped_totals_but_preserves_namespace_counts() {
    let count = 1_i32 << 30;
    let empty = json!([[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0], [0, 0], [0, 0]]);
    audit_chat(
        "audit-chat-reindex-wrap",
        vec![
            (
                json!(["reindex", ["seed", 1, 0, 100], ["seed", 3, 0, 200]]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    ["read", 1, 0, 0, false],
                    ["read", 3, 1, 0, false]
                ]),
                json!([]),
            ),
            (
                json!([
                    "reindex",
                    ["read", 1, 0, count, false],
                    ["read", 3, 1, count, false],
                    ["rebuild"],
                    ["stats", 0],
                    ["read", 1, 0, 0, false],
                    ["read", 3, 1, 0, false],
                    ["rebuild"],
                    ["stats", 0]
                ]),
                json!([
                    [
                        [0, 2, 0, 2],
                        [0, 0, 0, 0],
                        [0, 2, 0, 2],
                        [count, 1],
                        [count, 1]
                    ],
                    empty
                ]),
            ),
            (json!(["reindex", ["stats", 0]]), json!([empty])),
        ],
    );
}

#[test]
fn chataudit_group_recount_skips_max_namespace_message_rows() {
    let reserved = (7_i64 << 32) | 42;
    audit_chat(
        "audit-chat-max-namespace",
        vec![
            (
                json!([
                    "chataudit",
                    ["peer", 1, "regular", false, null],
                    ["peer", reserved, "reserved", false, null],
                    ["message", 1, null],
                    ["message", reserved, null],
                    ["include", 1],
                    ["include", reserved],
                    ["read", 1, 3],
                    ["read", reserved, 5]
                ]),
                json!([]),
            ),
            (
                json!(["chataudit", ["lookup", reserved], ["recount"]]),
                json!([[500, 500], [8, 3, 1]]),
            ),
        ],
    );
}
