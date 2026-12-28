use super::*;

fn replay_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn basic() -> (Value, Value) {
    (
        json!([
            "pages",
            "tx",
            ["seed", 11, 1, 100, 0],
            ["seed", 12, 1, 200, 0],
            ["seed", 13, 1, 300, 0]
        ]),
        json!([]),
    )
}

#[test]
fn replay_updates_message_authors_associated_peers_and_presence_independently() {
    replay_case(
        "replay-identity",
        vec![
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 21, "owner", null, null, false],
                    ["put", 22, "alias", 21, null, true],
                    ["put", 23, "other", 21, null, false],
                    ["presence", 21, 100, false],
                    ["presence", 23, 200, false]
                ]),
                json!([]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 22, 0, null],
                    ["include", 23, 0, null]
                ]),
                json!([]),
            ),
            (
                json!([
                    "replaychats",
                    "tx",
                    ["message", 22, 1, 100, "one", 21],
                    ["message", 23, 1, 200, "two", 21]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "watch", "titles"]),
                json!([[
                    [22, "alias", "owner", "owner", 100],
                    [23, "other", "owner", "owner", 200]
                ]]),
            ),
            (
                json!(["peers", "tx", ["put", 21, "renamed", null, null, false]]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[
                    [22, "alias", "renamed", "renamed", 100],
                    [23, "other", "renamed", "renamed", 200]
                ]]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["presence", 21, 300, false],
                    ["presence", 23, 400, false]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[
                    [22, "alias", "renamed", "renamed", 300],
                    [23, "other", "renamed", "renamed", 400]
                ]]),
            ),
            (
                json!(["peers", "tx", ["put", 22, "second", 21, null, true]]),
                json!([]),
            ),
            (
                json!(["replaychats", "stop"]),
                json!([[
                    [22, "second", "renamed", "renamed", 300],
                    [23, "other", "renamed", "renamed", 400]
                ]]),
            ),
        ],
    );
}

#[test]
fn pending_and_committed_mutes_remove_and_restore_rows_in_time_order() {
    replay_case(
        "replay-mutes",
        vec![
            basic(),
            (
                json!(["replaychats", "watch", "mute"]),
                json!([[[11, false], [12, false], [13, false]]]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["currentSettings", 12, 1, null],
                    ["currentSettings", 13, 1, null]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, false], [12, true], [13, true]]]),
            ),
            (
                json!(["replaychats", "watch", "mute", [], []]),
                json!([[[11, false]]]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["pendingSettings", 12, 0],
                    ["pendingSettings", 13, 0]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, false], [12, false], [13, false]]]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["pendingSettings", 12, null],
                    ["pendingSettings", 13, null]
                ]),
                json!([]),
            ),
            (json!(["replaychats", "drain"]), json!([[[11, false]]])),
            (json!(["replaychats", "tx", ["global"]]), json!([])),
            (json!(["replaychats", "stop"]), json!([[[11, false]]])),
        ],
    );
}

#[test]
fn folder_pin_survives_exclusion_and_reinsertion() {
    replay_case(
        "replay-pins",
        vec![
            basic(),
            (
                json!(["replaychats", "watch", "rows", [11, 12], [13]]),
                json!([[[12, 1, 1], [11, 0, 1]]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["message", 11, 2, 400, "new"],
                    ["include", 12, 1, null]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[12, 1, 1], [11, 0, 2]]]),
            ),
            (
                json!(["chats", "tx", ["index", 12]]),
                json!([[1, 12, 1, 200, -1]]),
            ),
            (json!(["chats", "tx", ["exclude", 11]]), json!([])),
            (json!(["replaychats", "drain"]), json!([[[12, 1, 1]]])),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 11, 0, null],
                    ["message", 12, 2, 500, "other"]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "stop"]),
                json!([[[12, 1, 2], [11, 0, 2]]]),
            ),
        ],
    );
    replay_case(
        "replay-pins",
        vec![
            basic(),
            (
                json!(["replaychats", "watch", "rows", [12, 11, 12], [13]]),
                json!([[[11, 1, 1], [12, 0, 1]]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 12, 1, null],
                    ["message", 11, 2, 400, "new"]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, 1, 2], [12, 0, 1]]]),
            ),
            (
                json!(["chats", "tx", ["index", 12]]),
                json!([[1, 12, 1, 200, -1]]),
            ),
            (
                json!([
                    "chats",
                    "tx",
                    ["include", 12, 0, null],
                    ["message", 11, 3, 600, "last"]
                ]),
                json!([]),
            ),
            (
                json!(["replaychats", "stop"]),
                json!([[[11, 1, 3], [12, 0, 1]]]),
            ),
            (
                json!(["chats", "tx", ["index", 12]]),
                json!([[0, 12, 1, 200, -1]]),
            ),
        ],
    );
}

#[test]
fn assigned_pin_for_associated_peer_is_not_duplicated_by_owner_cache_replay() {
    replay_case(
        "replay-associated-pin",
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
                json!(["replaychats", "watch", "rows", [], [21]]),
                json!([[]]),
            ),
            (
                json!(["replaychats", "watch", "rows", [22], []]),
                json!([[[22, 0, 1]]]),
            ),
            (json!(["peers", "tx", ["cache", 21, [31], null]]), json!([])),
            (
                json!(["chats", "tx", ["message", 22, 2, 200, "two"]]),
                json!([]),
            ),
            (json!(["replaychats", "stop"]), json!([[[22, 0, 2]]])),
        ],
    );
}

#[test]
fn account_and_saved_topic_preference_trigger_only_relevant_updates() {
    replay_case(
        "replay-account",
        vec![
            (
                json!(["replaychats", "watch", "account"]),
                json!([[null, null]]),
            ),
            (json!(["chats", "tx", ["peer", 90, "Me"]]), json!([])),
            (json!(["replaychats", "drain"]), json!([["Me", null]])),
            (json!(["replaychats", "tx", ["topics", "0001"]]), json!([])),
            (json!(["replaychats", "drain"]), json!([["Me", "0001"]])),
            (json!(["tx", ["put", "abcd", "ee"]]), json!([])),
            (json!(["replaychats", "tx", ["topics", "0001"]]), json!([])),
            (json!(["replaychats", "drain"]), json!([])),
            (json!(["chats", "tx", ["peer", 90, "Self"]]), json!([])),
            (json!(["replaychats", "tx", ["topics", null]]), json!([])),
            (
                json!(["replaychats", "stop"]),
                json!([["Self", "0001"], ["Self", null]]),
            ),
        ],
    );
}

#[test]
fn story_and_cached_data_project_onto_a_live_row_without_replacing_its_message() {
    replay_case(
        "replay-badges",
        vec![
            (json!(["pages", "tx", ["seed", 11, 1, 100, 0]]), json!([])),
            (json!(["peers", "tx", ["cache", 11, [20], null]]), json!([])),
            (
                json!(["replaychats", "watch", "badges"]),
                json!([[[11, [20], null]]]),
            ),
            (
                json!([
                    "stories",
                    "tx",
                    [
                        "replaceItems",
                        11,
                        [[1, "aa", null, true, false], [2, "bb", null, false, true]]
                    ],
                    ["putPeer", 11, "00", 0]
                ]),
                json!([[], []]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, [20], [2, 2, true, true]]]]),
            ),
            (
                json!(["stories", "tx", ["putPeer", 11, "01", 1]]),
                json!([[], []]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, [20], [2, 1, false, true]]]]),
            ),
            (
                json!(["peers", "tx", ["cache", 11, [22, 21], null]]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[[11, [21, 22], [2, 1, false, true]]]]),
            ),
            (
                json!([
                    "stories",
                    "tx",
                    ["replaceItems", 11, []],
                    ["putPeer", 11, "02", 2]
                ]),
                json!([[], []]),
            ),
            (
                json!(["replaychats", "stop"]),
                json!([[[11, [21, 22], null]]]),
            ),
        ],
    );
}

#[test]
fn a_live_hole_clips_older_rows_and_tracks_only_while_subscribed() {
    replay_case(
        "replay-holes",
        vec![
            basic(),
            (
                json!(["replaychats", "watch", "rows", [], []]),
                json!([[[11, null, 1], [12, null, 1], [13, null, 1]]]),
            ),
            (json!(["folders", "tx", ["hole", 0, 150]]), json!([])),
            (
                json!(["replaychats", "drain"]),
                json!([[["hole", 150], [12, null, 1], [13, null, 1]]]),
            ),
            (json!(["replaychats", "holes"]), json!([[0, 150]])),
            (json!(["folders", "tx", ["move", 0, 150, 250]]), json!([])),
            (
                json!(["replaychats", "drain"]),
                json!([[["hole", 250], [13, null, 1]]]),
            ),
            (json!(["replaychats", "holes"]), json!([[0, 250]])),
            (
                json!(["folders", "tx", ["move", 0, 250, null], ["hole", 1, 50]]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[["hole", 50], [11, null, 1], [12, null, 1], [13, null, 1]]]),
            ),
            (json!(["replaychats", "holes"]), json!([[1, 50]])),
            (json!(["replaychats", "stop"]), json!([])),
            (json!(["replaychats", "holes"]), json!([])),
        ],
    );
}

#[test]
fn additional_rows_replay_overridden_identity_and_forum_topic_details() {
    replay_case(
        "replay-extras",
        vec![
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 21, "owner", null, null, false],
                    ["put", 22, "alias", 21, null, true],
                    ["presence", 21, 100, false],
                    ["cache", 22, [33], null],
                    ["contacts", 21]
                ]),
                json!([]),
            ),
            (
                json!([
                    "threads",
                    0,
                    "tx",
                    ["peers", true, []],
                    ["put", 10, 1, "topic"],
                    ["topic", 10, 4, false, "aa"]
                ]),
                json!([]),
            ),
            (json!(["replaychats", "watch", "extra"]), json!([[]])),
            (
                json!(["folders", "tx", ["replace", [[22, true], [9500, false]]]]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[
                    [22, "alias", true, 100, [33], null, null],
                    [9500, "owner", false, null, null, 1, "aa"]
                ]]),
            ),
            (json!(["replaychats", "compare"]), json!([null])),
            (json!(["replaychats", "compare"]), json!([true])),
            (
                json!(["peers", "tx", ["put", 22, "edited", 21, null, true]]),
                json!([]),
            ),
            (
                json!(["replaychats", "drain"]),
                json!([[
                    [22, "edited", true, 100, [33], null, null],
                    [9500, "owner", false, null, null, 1, "aa"]
                ]]),
            ),
            (json!(["replaychats", "compare"]), json!([false])),
            (
                json!(["folders", "tx", ["replace", [[22, true], [9500, true]]]]),
                json!([]),
            ),
            (json!(["replaychats", "compare"]), json!([false])),
            (
                json!(["replaychats", "stop"]),
                json!([[
                    [22, "edited", true, 100, [33], null, null],
                    [9500, "owner", false, null, null, 1, "aa"]
                ]]),
            ),
        ],
    );
}

#[test]
fn group_summary_only_updates_do_not_replace_archived_peer_identity() {
    replay_case(
        "replay-archive",
        vec![
            (json!(["pages", "tx", ["seed", 11, 1, 100, 1]]), json!([])),
            (
                json!(["replaychats", "watch", "archive"]),
                json!([[[1, 0, 0, [[11, false]]]]]),
            ),
            (
                json!(["replaychats", "tx", ["summary", 1, 7, 2]]),
                json!([]),
            ),
            (
                json!(["replaychats", "stop"]),
                json!([[[1, 7, 2, [[11, false]]]]]),
            ),
        ],
    );
}

#[test]
fn migration_keeps_the_new_forum_topic_when_showing_the_legacy_preview() {
    replay_case(
        "replay-migration",
        vec![
            (
                json!([
                    "replaychats",
                    "migration",
                    ["start", "legacy"],
                    ["topic", "a1"],
                    ["cache", 30],
                    ["capture"],
                    ["watch"],
                    ["topic", "b1"],
                    ["cache", 60],
                    ["refresh"]
                ]),
                json!([
                    [[21, 20, "legacy", "a1", 30]],
                    [[21, 20, "legacy", "b1", 30]],
                    [[21, 20, "legacy", "b1", 60]],
                    [[21, 20, "legacy", "b1", 60]]
                ]),
            ),
            (
                json!([
                    "replaychats",
                    "migration",
                    ["start", "upgrade"],
                    ["topic", "a1"],
                    ["cache", 30],
                    ["watch"],
                    ["topic", "a1"]
                ]),
                json!([[[21, 21, "upgrade", "a1", 30]]]),
            ),
        ],
    );
}
