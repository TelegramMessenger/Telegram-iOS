use super::*;

fn observe(case: &str, mode: &str, options: Value, initial: Value, changes: Value, states: Value) {
    let mut op = vec![json!("replay"), json!(mode), options, initial];
    op.extend(changes.as_array().unwrap().iter().cloned());
    let mut rows = vec![];
    let batches = states
        .as_array()
        .unwrap()
        .iter()
        .map(|snapshot| {
            if snapshot.is_null() {
                json!([])
            } else {
                json!([snapshot])
            }
        })
        .collect();
    push(
        &mut rows,
        case,
        Value::Array(op),
        Value::Array(batches),
        json!([]),
    );
    check(rows);
}

#[test]
fn story_media_and_attribute_links_refresh_independently_of_author_statistics() {
    let updated = json!([[[7, "01"], [8, "01"]]]);
    let both = json!([[[7, "77"], [8, "88"]]]);
    observe(
        "RP01",
        "stories",
        json!({}),
        json!([[["peers",[9931,"sender"]],["put",[1],{"media":"image","refs":[]}]]]),
        json!([
            [["story", 7, "77"]],
            [["story", 9, "99"]],
            [["story", 8, "88"]],
            [["items", [7, 8]]],
            [["seen", 7]],
            [["seen", 8]],
            [["story", 7, "cc"]],
            [["items", []]],
            [["seen", 9]]
        ]),
        json!([
            [null, [[]]],
            [null, [[[7, "77"]]]],
            null,
            [null, both],
            [[2, 2, true], updated],
            [[2, 1, true], updated],
            [[2, 0, false], updated],
            [[2, 0, false], [[[7, "cc"], [8, "01"]]]],
            null,
            [null, [[[7, "cc"], [8, "01"]]]]
        ]),
    );
}

#[test]
fn media_changes_reload_referenced_peers_and_shared_attachment_rows() {
    observe(
        "RP02",
        "media",
        json!({"at":2}),
        json!([[["peers",[9932,"first"],[9933,"second"]],["put",[1],{"media":"a"}]]]),
        json!([[["media","b",9933]],[["media","b",9933]],[["put",[3],{"media":"b"}]],[["media","c",9932]]]),
        json!([
            [[1, ["a"], ["first"]]],
            [[1, ["b"], ["second"]]],
            null,
            [[1, ["b"], ["second"]], [3, ["b"], ["second"]]],
            [[1, ["c"], ["first"]], [3, ["c"], ["first"]]]
        ]),
    );
}

#[test]
fn reply_target_author_refreshes_inside_both_message_and_reply() {
    observe(
        "RP03",
        "replies",
        json!({"at":3}),
        json!([[["peers",[9931,"author"],[9932,"source"]],["put",[2,4],{"refs":[1]}]]]),
        json!([[["put",[1],{"author":9932}]],[["peers",[9932,"renamed"]]],
            [["peers",[9931,"writer"]]],[["remove",[1]]]]),
        json!([
            [[2, "author", [null]], [4, "author", [null]]],
            [
                [1, "source", []],
                [2, "author", ["source"]],
                [4, "author", ["source"]]
            ],
            [
                [1, "renamed", []],
                [2, "author", ["renamed"]],
                [4, "author", ["renamed"]]
            ],
            [
                [1, "renamed", []],
                [2, "writer", ["renamed"]],
                [4, "writer", ["renamed"]]
            ],
            [[2, "writer", [null]], [4, "writer", [null]]]
        ]),
    );
}

#[test]
fn cached_message_set_tracks_insertions_deletions_and_chat_state_outside_page() {
    observe(
        "RP04",
        "metadata",
        json!({"count":2}),
        json!([[["put", [1, 8, 9], {}], ["cache", [1, 2]], ["chat", [8]]]]),
        json!([[["put",[2],{"group":4}]],[["put",[3],{"group":4}]],
               [["remove",[1]]],[["chat",[9]],["cache",[2,3]]],[["remove",[2]]]]),
        json!([
            [[1, 2], ["m1"], [8], []],
            [[1, 2], ["m1", "m2"], [8], ["m2"]],
            [[1, 2], ["m1", "m2"], [8], ["m2", "m3"]],
            [[1, 2], ["m2"], [8], ["m2", "m3"]],
            [[2, 3], ["m2", "m3"], [9], ["m2", "m3"]],
            [[2, 3], ["m3"], [9], []]
        ]),
    );
}

#[test]
fn forum_history_maps_read_receipts_per_topic_and_drops_removed_state() {
    observe(
        "RP05",
        "forum",
        json!({}),
        json!([[["peers",[9930,"forum"]],["put",[1,3],{"thread":4,"out":true}],
            ["put",[2],{"thread":5,"out":true}],["put",[4],{"out":true}],["topic",4,1],["topic",5,0]]]),
        json!([
            [["topic", 4, 3]],
            [["topic", 5, 2]],
            [["topic", 4, null]],
            [["remove", [2]], ["topic", 5, null]]
        ]),
        json!([
            [[1, true], [2, false], [3, false], [4, false]],
            [[1, true], [2, false], [3, true], [4, false]],
            [[1, true], [2, true], [3, true], [4, false]],
            [[1, false], [2, true], [3, false], [4, false]],
            [[1, false], [3, false], [4, false]]
        ]),
    );
}

#[test]
fn explicit_unread_anchor_uses_read_state_kind_and_defaults_to_end_for_threads() {
    for (case, count, time, thread, anchor, ids) in [
        (
            "RP06",
            2,
            json!(null),
            json!(null),
            json!([2, 20]),
            json!([1, 2, 3, 4]),
        ),
        (
            "RP07",
            2,
            json!(25),
            json!(null),
            json!([2, 25]),
            json!([1, 2, 3, 4]),
        ),
        (
            "RP08",
            0,
            json!(25),
            json!(null),
            json!("upper"),
            json!([4, 5]),
        ),
        (
            "RP09",
            0,
            json!(null),
            json!(null),
            json!("upper"),
            json!([4, 5]),
        ),
        (
            "RP10",
            2,
            json!(null),
            json!(7),
            json!("upper"),
            json!([4, 5]),
        ),
    ] {
        observe(
            case,
            "unread",
            json!({"count":2,"thread":thread}),
            json!([[["peers",[9930,"chat"]],["put",[1,2,3,4,5],{"thread":7}],["include"]],
                   [["read",2,count,time]]]),
            json!([]),
            json!([[anchor, ids, true]]),
        );
    }
}

#[test]
fn replay_filters_ignored_timestamp_and_expands_new_tagged_album_siblings() {
    observe(
        "RP11",
        "filtered",
        json!({"at":2,"skip":[50,60],"expand":true,"tag":1}),
        json!([[["put",[2],{"tag":1,"group":7}]]]),
        json!([[["put",[3],{"group":7}]],[["put",[4],{"tag":1}]],[["put",[5],{"tag":1}]],
               [["put",[7],{"tag":1}]]]),
        json!([
            [[2, 20], [2], false],
            [[2, 20], [2, 3], false],
            [[2, 20], [2, 3, 4], false],
            null,
            [[2, 20], [2, 3, 4, 7], false]
        ]),
    );
}

#[test]
fn location_offsets_preserve_month_and_distinguish_intermediate_and_rendered_counts() {
    let none = json!([null, null, null]);
    observe(
        "RP12",
        "offsets",
        json!({}),
        json!([[["put", [3], {}]]]),
        json!([]),
        json!([[
            [none, none, [3, 6, 3], [2, 4, 3], [1, 4, 3], [2, 4, 3]],
            [none, none, [3, 6, 3], [2, 6, 3], [1, 4, 3], [2, 4, 3]]
        ]]),
    );
}
