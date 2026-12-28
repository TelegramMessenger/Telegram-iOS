use super::*;

#[test]
fn global_lookup_and_deletion_respect_registered_namespaces_after_reopen() {
    let mut rows = Vec::new();
    let id = "REV-tx-global-namespace";
    let indexed_peer = (1_i64 << 32) | 42;
    for (operation, expected) in [
        (
            json!([
                "messages",
                indexed_peer,
                0,
                ["add", 71, 100, "indexed", null, 0],
                ["global", [70, 71, 72]]
            ]),
            json!([[[indexed_peer, 71]]]),
        ),
        (
            json!(["messages", 42, 0, ["add", 71, 200, "unindexed", null, 0]]),
            json!([]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "messages",
                indexed_peer,
                0,
                ["global", [71]],
                ["delete-global", [71]],
                ["global", [71]],
                ["exists", 71],
                ["recent", 71]
            ]),
            json!([[[indexed_peer, 71]], [], false, true]),
        ),
        (
            json!(["messages", 42, 0, ["exists", 71], ["recent", 71]]),
            json!([true, false]),
        ),
    ] {
        push(&mut rows, id, operation, expected, json!([]));
    }
    check(rows);
}

#[test]
fn notice_keys_with_equal_concatenations_share_pending_and_durable_values() {
    let mut rows = Vec::new();
    let id = "REV-tx-notice-concatenation";
    for (operation, expected) in [
        (
            json!([
                "states",
                "tx",
                ["setNotice", "01", "0203", "abcd"],
                ["notice", "0102", "03"],
                ["notice", "01", "0204"],
                ["setNotice", "0102", "03", "ff"],
                ["notice", "01", "0203"]
            ]),
            json!(["abcd", null, "ff"]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "states",
                "tx",
                ["allNotices"],
                ["notice", "01", "0203"],
                ["notice", "0102", "03"]
            ]),
            json!([{"010203": "ff"}, "ff", "ff"]),
        ),
    ] {
        push(&mut rows, id, operation, expected, json!([]));
    }
    check(rows);
}

#[test]
fn custom_hole_reset_clears_both_custom_tables_but_preserves_regular_holes() {
    let mut rows = Vec::new();
    let id = "REV-tx-custom-hole-reset";
    let peer = 903;
    for (operation, expected) in [
        (
            json!([
                "holes",
                "tx",
                ["open", peer, 0, null, ["00"], 5, 7],
                ["open", peer, 0, null, ["00", 2], 9, 11],
                ["close", peer, 0, null, [], 1, 20],
                ["open", peer, 0, null, [], 12, 13],
                ["initialized", peer, 0, null, ["00"]],
                ["initialized", peer, 0, null, ["00", 2]],
                ["list", peer, 0, null, ["00"], 1, 20],
                ["list", peer, 0, null, ["00", 2], 1, 20],
                ["list", peer, 0, null, [], 1, 20]
            ]),
            json!([true, true, [[5, 7]], [[9, 11]], [[12, 13]]]),
        ),
        (json!(["txextra", ["reset-custom"]]), json!([])),
        (json!(["restart"]), json!([])),
        (
            json!([
                "holes",
                "tx",
                ["initialized", peer, 0, null, ["00"]],
                ["initialized", peer, 0, null, ["00", 2]],
                ["list", peer, 0, null, ["00"], 1, 20],
                ["list", peer, 0, null, ["00", 2], 1, 20],
                ["list", peer, 0, null, [], 1, 20]
            ]),
            json!([false, true, [], [], [[12, 13]]]),
        ),
    ] {
        push(&mut rows, id, operation, expected, json!([]));
    }
    check(rows);
}
