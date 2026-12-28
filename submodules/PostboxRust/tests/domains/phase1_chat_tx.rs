use super::*;

fn p1chattx_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn chat_list_state_fill_dedup() {
    p1chattx_case(
        "P1CTX-01",
        vec![(
            json!(["p1chattx", "fill-dedup"]),
            json!([[6001, 6002], [6010, 6011]]),
        )],
    );
}

#[test]
fn chat_list_state_missing_peer_filter_replay() {
    p1chattx_case(
        "P1CTX-02",
        vec![(
            json!(["p1chattx", "missing-peer-replay"]),
            json!([false, 1, false]),
        )],
    );
}

#[test]
fn chat_list_state_ordered_reverse_indices() {
    p1chattx_case(
        "P1CTX-03",
        vec![(json!(["p1chattx", "reverse-indices"]), json!([1, true, 4]))],
    );
}

#[test]
fn chat_list_table_pinned_hole_skip() {
    p1chattx_case(
        "P1CTX-04",
        vec![(json!(["p1chattx", "pinned-hole"]), json!([[6040]]))],
    );
}

#[test]
fn postbox_debug_state_and_media_key_fallback() {
    p1chattx_case(
        "P1CTX-05",
        vec![(json!(["p1chattx", "debug-and-key"]), json!([true]))],
    );
}

#[test]
fn postbox_deferred_reindex_deinit_and_copy_cleanup() {
    p1chattx_case(
        "P1CTX-06",
        vec![(json!(["p1chattx", "copy-deinit"]), json!([true]))],
    );
}

#[test]
fn postbox_dangling_index_and_clear_range_missing() {
    p1chattx_case(
        "P1CTX-07",
        vec![(
            json!(["p1chattx", "dangling-index"]),
            json!([true, true, [0, -1]]),
        )],
    );
}
