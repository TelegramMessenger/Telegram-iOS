use super::*;

fn watcher_case(id: &str, steps: impl IntoIterator<Item = (Value, Value)>) {
    let mut rows = vec![];
    for (action, snapshots) in steps {
        let mut op = vec![json!("watchers")];
        op.extend(action.as_array().unwrap().iter().cloned());
        push(&mut rows, id, json!(op), json!([snapshots]), json!([]));
    }
    check(rows);
}

#[test]
fn tracked_history_requests_follow_live_views_and_publish_distinct_snapshots() {
    let peer = (3_i64 << 32) | 710;
    let tagged_peer = (3_i64 << 32) | 711;
    let custom_peer = (3_i64 << 32) | 712;
    let end = i32::MAX - 1;
    let around = json!([peer, 0, null, ["around", [peer, 0, 22]], [], 100, null]);
    let tagged = json!([
        tagged_peer,
        0,
        55,
        ["around", [tagged_peer, 0, 30]],
        [8],
        100,
        null
    ]);
    let custom = json!([
        custom_peer,
        0,
        null,
        ["around", [custom_peer, 0, 40]],
        ["ff", null],
        100,
        null
    ]);
    let range = json!([
        peer,
        0,
        null,
        ["range", [peer, 0, end], [peer, 0, 1]],
        [],
        100,
        null
    ]);
    watcher_case(
        "WH01",
        [
            (
                json!(["watch", "historyHoles", "main"]),
                json!({"main": [[]]}),
            ),
            (
                json!([
                    "historyTx",
                    ["close", 710, 0, null, [], 1, end],
                    ["open", 710, 0, null, [], 20, 25],
                    ["open", 711, 0, 55, [8], 30, 31],
                    ["open", 712, 0, null, ["ff"], 40, 45]
                ]),
                json!({}),
            ),
            (
                json!(["watch", "history", "untracked", 710, null, 22, false, []]),
                json!({}),
            ),
            (
                json!(["watch", "history", "primary", 710, null, 22, true, []]),
                json!({"main": [[around]]}),
            ),
            (
                json!(["watch", "history", "duplicate", 710, null, 22, true, []]),
                json!({}),
            ),
            (
                json!(["watch", "historyHoles", "second"]),
                json!({"second": [[around]]}),
            ),
            (
                json!(["historyTx", ["close", 710, 0, null, [], 23, 25]]),
                json!({}),
            ),
            (
                json!(["watch", "history", "tagged", 711, 55, 30, true, [8]]),
                json!({"main": [[around, tagged]], "second": [[around, tagged]]}),
            ),
            (
                json!(["watch", "history", "custom", 712, null, 40, true, ["ff"]]),
                json!({"main": [[around, tagged, custom]], "second": [[around, tagged, custom]]}),
            ),
            (json!(["stop", "duplicate"]), json!({})),
            (
                json!(["historyTx", ["close", 710, 0, null, [], 20, 22]]),
                json!({"main": [[tagged, custom]], "second": [[tagged, custom]]}),
            ),
            (
                json!(["historyTx", ["close", 711, 0, 55, [8], 30, 31]]),
                json!({"main": [[custom]], "second": [[custom]]}),
            ),
            (json!(["stop", "second"]), json!({})),
            (json!(["stop", "custom"]), json!({"main": [[]]})),
            (json!(["stop", "primary"]), json!({})),
            (
                json!(["watch", "history", "top", 710, null, null, true, []]),
                json!({}),
            ),
            (
                json!(["historyTx", ["open", 710, 0, null, [], 17, 19]]),
                json!({}),
            ),
            (
                json!(["watch", "history", "fresh", 710, null, null, true, []]),
                json!({"main":[[range]]}),
            ),
            (json!(["stop", "fresh"]), json!({"main":[[]]})),
            (json!(["stop", "main"]), json!({})),
            (json!(["stop", "top"]), json!({})),
            (
                json!(["watch", "historyHoles", "after"]),
                json!({"after": [[]]}),
            ),
        ],
    );
}

#[test]
fn tracked_chat_list_holes_follow_groups_and_subscriber_lifetimes() {
    let root = json!([0, 720, 0, 1, 100]);
    let replacement = json!([0, 721, 0, 4, 320]);
    let archive = json!([1, 722, 0, 6, 200]);
    watcher_case(
        "WH02",
        [
            (json!(["watch", "chatHoles", "main"]), json!({"main": [[]]})),
            (
                json!(["chatTx", ["hole", 0, 720, 1, 100], ["hole", 1, 722, 6, 200]]),
                json!({}),
            ),
            (
                json!(["watch", "chat", "root", 0]),
                json!({"main": [[root]]}),
            ),
            (json!(["watch", "chat", "sameGroup", 0]), json!({})),
            (
                json!(["watch", "chat", "archive", 1]),
                json!({"main": [[root, archive]]}),
            ),
            (
                json!(["watch", "chatHoles", "second"]),
                json!({"second": [[root, archive]]}),
            ),
            (json!(["chatTx", ["hole", 0, 720, 1, 100]]), json!({})),
            (
                json!([
                    "chatTx",
                    ["removeHole", 0, 720, 1, 100],
                    ["hole", 0, 721, 4, 320]
                ]),
                json!({"main": [[replacement, archive]], "second": [[replacement, archive]]}),
            ),
            (json!(["stop", "root"]), json!({})),
            (json!(["stop", "second"]), json!({})),
            (json!(["stop", "sameGroup"]), json!({"main": [[archive]]})),
            (
                json!(["chatTx", ["removeHole", 1, 722, 6, 200]]),
                json!({"main": [[]]}),
            ),
            (json!(["stop", "archive"]), json!({})),
            (
                json!(["watch", "chat", "root", 0]),
                json!({"main": [[replacement]]}),
            ),
        ],
    );
}

#[test]
fn forum_and_saved_index_holes_track_exact_boundaries_and_remove_stale_requests() {
    let forum = json!([731, null]);
    let saved = json!([732, null]);
    let forum_page = json!([731, [400, 81, 44]]);
    let saved_page = json!([732, [320, 82, 35]]);
    watcher_case(
        "WH03",
        [
            (
                json!(["watch", "topicHoles", "main"]),
                json!({"main": [[]]}),
            ),
            (
                json!(["watch", "forum", "forum", 731]),
                json!({"main": [[forum]]}),
            ),
            (json!(["watch", "saved", "samePeer", 731]), json!({})),
            (
                json!(["watch", "saved", "saved", 732]),
                json!({"main": [[forum, saved]]}),
            ),
            (
                json!(["watch", "topicHoles", "second"]),
                json!({"second": [[forum, saved]]}),
            ),
            (
                json!(["boundary", 731, 400, 81, 44]),
                json!({"main": [[forum_page, saved]], "second": [[forum_page, saved]]}),
            ),
            (json!(["boundary", 731, 400, 81, 44]), json!({})),
            (
                json!(["boundary", 732, 320, 82, 35]),
                json!({"main": [[forum_page, saved_page]], "second": [[forum_page, saved_page]]}),
            ),
            (json!(["stop", "forum"]), json!({})),
            (
                json!(["boundary", 732, 10, 82, 1]),
                json!({"main": [[forum_page]], "second": [[forum_page]]}),
            ),
            (json!(["stop", "samePeer"]), json!({})),
            (json!(["stop", "second"]), json!({})),
            (json!(["boundary", 739, 20, 83, 10]), json!({"main": [[]]})),
            (
                json!(["boundary", 732, 0, 0, null]),
                json!({"main": [[saved]]}),
            ),
            (json!(["stop", "main"]), json!({})),
            (json!(["boundary", 732, 10, 82, 1]), json!({})),
            (
                json!(["watch", "topicHoles", "after"]),
                json!({"after": [[]]}),
            ),
        ],
    );
}

#[test]
fn hidden_chat_filters_compose_across_disposables_and_restore_rows() {
    watcher_case(
        "WH04",
        [
            (
                json!([
                    "chatTx",
                    ["peer", 741, "First"],
                    ["peer", 742, "Second"],
                    ["peer", 743, "Third"],
                    ["include", 741, 0, null],
                    ["include", 742, 0, null],
                    ["include", 743, 0, null],
                    ["message", 741, 1, 100, "first"],
                    ["message", 742, 1, 200, "second"],
                    ["message", 743, 1, 300, "third"]
                ]),
                json!({}),
            ),
            (
                json!(["watch", "chatRows", "plain", 0, false]),
                json!({"plain": [[741, 742, 743]]}),
            ),
            (
                json!(["watch", "chatRows", "filtered", 0, true]),
                json!({"filtered": [[741, 742, 743]]}),
            ),
            (
                json!(["hide", "first", [741]]),
                json!({"plain": [[742, 743]], "filtered": [[742, 743]]}),
            ),
            (json!(["hide", "overlap", [741]]), json!({})),
            (
                json!(["hide", "multiple", [742, 743]]),
                json!({"plain": [[]], "filtered": [[]]}),
            ),
            (
                json!(["watch", "chatRows", "late", 0, false]),
                json!({"late": [[]]}),
            ),
            (json!(["stop", "first"]), json!({})),
            (
                json!(["stop", "overlap"]),
                json!({"plain": [[741]], "filtered": [[741]], "late": [[741]]}),
            ),
            (json!(["stop", "late"]), json!({})),
            (
                json!(["stop", "multiple"]),
                json!({"plain": [[741, 742, 743]], "filtered": [[741, 742, 743]]}),
            ),
        ],
    );
}
