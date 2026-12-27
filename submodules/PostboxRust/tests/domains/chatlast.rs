use super::*;

fn last_chat_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn namespace_queries_fall_back_for_unpinned_rows_only() {
    last_chat_case(
        "chatlast-namespace",
        vec![
            (
                json!([
                    "chatlast",
                    "tx",
                    ["peer", 1, false],
                    ["peer", 2, false],
                    ["send", 1, 1, 5, 50, false, null],
                    ["send", 1, 0, 10, 200, false, null],
                    ["send", 2, 1, 6, 60, false, null],
                    ["send", 2, 0, 10, 100, false, null]
                ]),
                json!([]),
            ),
            (
                json!([
                    "chatlast",
                    "tx",
                    ["read", 1, [[0, 3], [1, 2]]],
                    ["read", 2, [[0, 4], [1, 1]]],
                    ["summary", 1, 0, 3],
                    ["summary", 1, 1, 1],
                    ["summary", 2, 0, 2],
                    ["summary", 2, 1, 1]
                ]),
                json!([]),
            ),
            (
                json!(["chatlast", "tx", ["namespace", 1], ["refresh", 1]]),
                json!([
                    [[2, 6, 60, null, 1, 1], [1, 5, 50, null, 2, 1]],
                    [false, false, 200, 0]
                ]),
            ),
            (json!(["chatlast", "tx", ["pin", [2]]]), json!([])),
            (
                json!([
                    "chatlast",
                    "tx",
                    ["namespace", 0],
                    ["namespace", 1],
                    ["relative"]
                ]),
                json!([
                    [[2, 10, 100, 0, 4, 2], [1, 10, 200, null, 3, 3]],
                    [[1, 5, 50, null, 2, 1]],
                    [1, 2]
                ]),
            ),
        ],
    );
}

#[test]
fn seeded_holes_are_initialized_once_for_each_nonroot_group() {
    last_chat_case(
        "chatlast-initial",
        vec![
            (
                json!([
                    "chatlast",
                    "tx",
                    ["init", 0],
                    ["init", 1],
                    ["init", 1],
                    ["init", 2]
                ]),
                json!([[], [5], [5], [5]]),
            ),
            (json!(["chatlast", "tx", ["remove", 1, 5]]), json!([])),
            (
                json!(["chatlast", "tx", ["init", 1], ["init", 2]]),
                json!([[], [5]]),
            ),
        ],
    );
}

#[test]
fn failed_sends_and_presence_replay_above_lower_anchor() {
    let first = json!([1, 1, false, null, null, null]);
    let second = json!([2, 1, false, null, null, null]);
    let failed = json!([1, 2, true, null, null, null]);
    let online = json!([2, 1, false, 11, null, null]);
    last_chat_case(
        "chatlast-failed",
        vec![
            (
                json!([
                    "chatlast",
                    "tx",
                    ["peer", 1, false],
                    ["peer", 2, false],
                    ["send", 1, 0, 1, 100, false, null],
                    ["send", 2, 0, 1, 300, false, null],
                    ["hole", 50]
                ]),
                json!([]),
            ),
            (
                json!(["chatlast", "watch", []]),
                json!([[["hole", 50], first, second]]),
            ),
            (
                json!(["chatlast", "tx", ["send", 1, 0, 2, 200, true, null]]),
                json!([]),
            ),
            (
                json!(["chatlast", "drain"]),
                json!([[["hole", 50], failed, second]]),
            ),
            (json!(["chatlast", "tx", ["presence", 2, 11]]), json!([])),
            (
                json!(["chatlast", "drain"]),
                json!([[["hole", 50], failed, online]]),
            ),
            (json!(["chatlast", "tx", ["delete", 1, 0, 2]]), json!([])),
            (
                json!(["chatlast", "stop"]),
                json!([[["hole", 50], first, online]]),
            ),
        ],
    );
}

#[test]
fn filtered_forum_replay_updates_topics_across_holes_and_folder_pins() {
    let pin = json!([3, 1, false, null, 0, null]);
    let regular = json!([2, 1, false, null, null, null]);
    let forum = json!([1, 1, false, null, null, null]);
    let topic = json!([1, 1, false, null, null, 7]);
    last_chat_case(
        "chatlast-topics",
        vec![
            (
                json!([
                    "chatlast",
                    "tx",
                    ["peer", 1, true],
                    ["peer", 2, false],
                    ["peer", 3, false],
                    ["send", 2, 0, 1, 300, false, null],
                    ["send", 3, 0, 1, 400, false, null]
                ]),
                json!([]),
            ),
            (json!(["chatlast", "watch", [3]]), json!([[regular, pin]])),
            (
                json!([
                    "chatlast",
                    "tx",
                    ["hole", 50],
                    ["send", 1, 0, 1, 100, false, 1],
                    ["cache", 1, 9]
                ]),
                json!([]),
            ),
            (
                json!(["chatlast", "drain"]),
                json!([[["hole", 50], forum, regular, pin]]),
            ),
            (
                json!([
                    "chatlast",
                    "tx",
                    ["topic", 1, 7],
                    ["cache", 1, 10],
                    ["cache", 2, 20]
                ]),
                json!([]),
            ),
            (
                json!(["chatlast", "drain"]),
                json!([[["hole", 50], topic, regular, pin]]),
            ),
            (json!(["chatlast", "tx", ["remove", 0, 50]]), json!([])),
            (json!(["chatlast", "stop"]), json!([[topic, regular, pin]])),
        ],
    );
}

#[test]
fn linked_secret_chat_is_hidden_and_owner_settings_are_resolved() {
    let secret = (2_i64 << 32) + 8;
    last_chat_case(
        "chatlast-linked",
        vec![
            (
                json!(["identity","tx",
          ["peer",{"id":1,"title":"Owner"}],["peer",{"id":2,"title":"Linked","associated":1,"notificationPeer":1}],
          ["peer",{"id":secret,"title":"Secret","associated":1,"notificationPeer":1,"overrides":true}],
          ["group",1,0,null],["group",2,0,null],["group",secret,0,null],
          ["message",1,1,"owner"],["message",2,2,"linked"],["message",secret,3,"private"],["current",1,1]]),
                json!([]),
            ),
            (
                json!(["replaychats", "watch", "mute"]),
                json!([[[1, true], [2, true]]]),
            ),
            (json!(["replaychats", "tx", ["global"]]), json!([])),
            (json!(["replaychats", "stop"]), json!([])),
        ],
    );
}

#[test]
fn filtered_replay_unpins_global_pins_and_merges_intermediate_forum_rows() {
    let pinned_globally = json!([4, 1, false, null, null, null]);
    let ordinary = json!([2, 1, false, null, null, null]);
    let forum = json!([1, 1, false, null, null, null]);
    last_chat_case(
        "chatlast-filtered",
        vec![
            (
                json!([
                    "chatlast",
                    "tx",
                    ["peer", 1, true],
                    ["peer", 2, false],
                    ["peer", 4, false],
                    ["send", 2, 0, 1, 300, false, null],
                    ["send", 4, 0, 1, 200, false, null]
                ]),
                json!([]),
            ),
            (json!(["chatlast", "tx", ["pin", [4]]]), json!([])),
            (
                json!(["chatlast", "watch", []]),
                json!([[pinned_globally, ordinary]]),
            ),
            (
                json!([
                    "chatlast",
                    "tx",
                    ["send", 1, 0, 1, 100, false, 1],
                    ["cache", 1, 8]
                ]),
                json!([]),
            ),
            (
                json!(["chatlast", "stop"]),
                json!([[forum, pinned_globally, ordinary]]),
            ),
        ],
    );
}
