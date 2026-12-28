use serde_json::{json, Value};

const ME: i64 = 1000;
const BROADCAST: i64 = 2 << 32;
const FAILED: u32 = 2;
const INCOMING: u32 = 4;
const PHOTO: u32 = 1;
const CALLS: u32 = 1;
const MISSED: u32 = 3;

fn run(cases: Vec<(Vec<Value>, Vec<Value>)>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(steps, _)| json!({ "steps": steps }))
        .collect();
    let actual = crate::common::batch("linked-msgfacade_local", &inputs);
    for (index, (actual, (_, trace))) in actual.into_iter().zip(cases).enumerate() {
        assert_eq!(actual, json!({ "trace": trace }), "case {index}");
    }
}

fn peer(id: i64, kind: &str, title: &str) -> Value {
    json!({"id":id,"kind":kind,"title":title})
}

fn peers(values: &[Value]) -> Value {
    json!(["peers", values])
}

fn row(peer: i64, id: i32, date: i32, extra: Value) -> Value {
    let mut value = json!({"peer":peer,"id":id,"date":date});
    if let Some(map) = extra.as_object() {
        for (key, item) in map {
            value[key.as_str()] = item.clone();
        }
    }
    value
}

fn rows(values: &[Value]) -> Value {
    json!(["rows", values])
}

fn mid(peer: i64, id: i32) -> Value {
    json!([peer, 0, id])
}

fn saved_rows() -> Value {
    rows(&[
        row(ME, 1, 100, json!({"thread":5})),
        row(ME, 2, 200, json!({"thread":6})),
        row(ME, 3, 300, json!({"thread":ME})),
    ])
}

fn saved_peers() -> Value {
    peers(&[
        peer(ME, "user", "Me"),
        peer(5, "user", "Alice"),
        peer(6, "user", "Bob"),
    ])
}

#[test]
fn saved_messages_queries_wait_for_the_index_and_then_report_its_threads() {
    run(vec![
        (
            vec![
                saved_peers(),
                saved_rows(),
                json!(["head"]),
                json!(["others"]),
                json!(["stats"]),
                json!(["threads", ME, true]),
                json!(["boundary", ME, 1]),
                json!(["head"]),
                json!(["others"]),
                json!(["stats"]),
                json!(["threads", ME, true]),
                json!(["localSaved", ME, "ali", {}]),
                json!(["localSaved", ME, "ali", {"6":"Alicia"}]),
                json!(["localSaved", ME, "zzz", {}]),
                rows(&[row(ME, 4, 400, json!({"thread":8}))]),
                json!(["head"]),
                json!(["stats"]),
                json!(["threads", ME, true]),
            ],
            vec![
                json!(null),
                json!(false),
                json!(null),
                json!([[], true]),
                json!(ME),
                json!(true),
                json!(3),
                json!([[[5, 5, null], [6, 6, null], [ME, ME, null]], false]),
                json!([5]),
                json!([6, 5]),
                json!([]),
                json!(null),
                json!(4),
                json!([[[5, 5, null], [6, 6, null], [ME, ME, null]], false]),
            ],
        ),
        (
            vec![
                saved_peers(),
                rows(&[row(ME, 3, 300, json!({"thread":ME}))]),
                json!(["boundary", ME, 1]),
                json!(["head"]),
                json!(["others"]),
                json!(["stats"]),
            ],
            vec![json!(ME), json!(false), json!(1)],
        ),
    ]);
}

#[test]
fn forum_threads_skip_undecodable_topics_and_report_loading_until_the_index_is_valid() {
    let forum = BROADCAST + 7;
    run(vec![(
        vec![
            peers(&[peer(forum, "channel", "Forum")]),
            rows(&[
                row(forum, 11, 100, json!({"thread":1})),
                row(forum, 12, 200, json!({"thread":2})),
                row(forum, 13, 300, json!({"thread":3})),
            ]),
            json!(["thread", forum, 1, 4, false]),
            json!(["thread", forum, 2, 0, false]),
            json!(["thread", forum, 3, 0, true]),
            json!(["threads", forum, false]),
            json!(["boundary", forum, 1]),
            json!(["threads", forum, false]),
        ],
        vec![
            json!([[], true]),
            json!([[[2, null, ["T2", 0]], [1, null, ["T1", 4]]], false]),
        ],
    )]);
}

#[test]
fn local_channel_listing_keeps_broadcast_channels_from_both_folders_up_to_the_limit() {
    let [a, b, c, group, unstored] = [1, 2, 3, 4, 9].map(|i| BROADCAST + i);
    run(vec![(
        vec![
            peers(&[
                peer(a, "broadcast", "A"),
                peer(b, "broadcast", "B"),
                peer(c, "broadcast", "C"),
                peer(group, "channel", "Group"),
                peer(5, "user", "User"),
            ]),
            rows(&[
                row(a, 1, 100, json!({})),
                row(b, 1, 200, json!({})),
                row(c, 1, 300, json!({})),
                row(group, 1, 400, json!({})),
                row(5, 1, 500, json!({})),
                row(unstored, 1, 600, json!({})),
            ]),
            json!(["chat", a, 0, 0, false]),
            json!(["chat", b, 1, 0, false]),
            json!(["chat", c, 0, 0, false]),
            json!(["chat", group, 0, 0, false]),
            json!(["chat", 5, 0, 0, false]),
            json!(["chat", unstored, 0, 0, false]),
            json!(["channels", 10]),
            json!(["channels", 2]),
            json!(["channels", 1]),
        ],
        vec![json!([c, a, b]), json!([c, a]), json!([c])],
    )]);
}

#[test]
fn call_history_groups_adjacent_calls_by_day_and_direction_and_filters_missed_calls() {
    let missed = |peer: i64, id: i32, date: i32| {
        row(
            peer,
            id,
            date,
            json!({"call":id,"missed":true,"flags":INCOMING,"global":MISSED,"author":peer}),
        )
    };
    run(vec![(
        vec![
            peers(&[peer(5, "user", "Alice"), peer(6, "user", "Bob")]),
            json!(["clearCallHoles"]),
            rows(&[
                missed(5, 1, 1_000_000),
                missed(5, 2, 1_000_100),
                row(6, 3, 1_000_200, json!({"call":3,"global":CALLS})),
                row(
                    5,
                    4,
                    2_000_000,
                    json!({"call":4,"global":CALLS,"video":true}),
                ),
            ]),
            json!(["callList", "all", 10]),
            json!(["callList", "missed", 10]),
            json!(["callList", "all", 1]),
        ],
        vec![
            json!([
                [
                    [mid(5, 2), [mid(5, 1), mid(5, 2)]],
                    [mid(6, 3), [mid(6, 3)]],
                    [mid(5, 4), [mid(5, 4)]]
                ],
                false,
                false
            ]),
            json!([[[mid(5, 2), [mid(5, 1), mid(5, 2)]]], false, false]),
            json!([[], true, false]),
        ],
    )]);
}

#[test]
fn random_message_lookup_avoids_ignored_ids_and_falls_back_to_all_but_the_last() {
    run(vec![(
        vec![
            peers(&[peer(5, "user", "Alice")]),
            rows(&[
                row(5, 1, 100, json!({"tags":PHOTO})),
                row(5, 2, 200, json!({"tags":PHOTO})),
                row(5, 3, 300, json!({"tags":PHOTO})),
                row(5, 4, 400, json!({"tags":2})),
                row(5, 5, 500, json!({"tags":2})),
            ]),
            json!(["random", 5, PHOTO, [1, 2], [1, 2]]),
            json!(["random", 5, 2, [4, 5], [4, 5]]),
            json!(["random", 5, 4, [], []]),
        ],
        vec![
            json!([mid(5, 3), 300]),
            json!([mid(5, 4), 400]),
            json!(null),
        ],
    )]);
}

#[test]
fn a_failed_group_holds_adjacent_failed_messages_of_one_author() {
    let failed = |id: i32, date: i32, author: i64| {
        row(
            5,
            id,
            date,
            json!({"namespace":1,"flags":FAILED,"author":author,"text":format!("m{id}")}),
        )
    };
    run(vec![(
        vec![
            peers(&[peer(5, "user", "Alice"), peer(ME, "user", "Me")]),
            rows(&[
                failed(10, 100, ME),
                failed(11, 101, ME),
                failed(12, 102, ME),
                failed(13, 103, 5),
                row(5, 14, 104, json!({"namespace":1,"author":ME,"text":"sent"})),
            ]),
            json!(["failedGroup", 5, 1, 11]),
            json!(["failedGroup", 5, 1, 13]),
            json!(["failedGroup", 5, 1, 14]),
            json!(["failedGroup", 5, 1, 99]),
            json!(["correlation", 77]),
        ],
        vec![
            json!([
                [[5, 1, 10], "m10"],
                [[5, 1, 11], "m11"],
                [[5, 1, 12], "m12"]
            ]),
            json!([[[5, 1, 13], "m13"]]),
            json!([]),
            json!([]),
            json!(null),
        ],
    )]);
}

#[test]
fn unread_queries_follow_chat_order_and_skip_chat_list_holes() {
    let chat = |peer: i64, date: i32| row(peer, 1, date, json!({"flags":INCOMING,"author":peer}));
    run(vec![(
        vec![
            peers(&[
                peer(5, "user", "A"),
                peer(6, "user", "B"),
                peer(7, "user", "C"),
                peer(8, "user", "D"),
            ]),
            rows(&[chat(5, 100), chat(6, 200), chat(7, 300), chat(8, 400)]),
            json!(["chat", 5, 0, 2, false]),
            json!(["chat", 6, 0, 0, false]),
            json!(["chat", 7, 0, 0, true]),
            json!(["chat", 8, 1, 1, false]),
            json!(["unreadIds", 0]),
            json!(["unreadIds", 1]),
            json!(["relative", false, "later", [5, 1, 100]]),
            json!(["relative", false, "earlier", [5, 1, 100]]),
            json!(["relative", false, "later", [7, 1, 300]]),
            json!(["relative", false, "earlier", null]),
            json!(["clearListHoles"]),
            json!(["listHole", 6, 1, 150]),
            json!(["chatPeers", 0, 10]),
            json!(["chatPeers", 0, 1]),
            json!(["chatPeers", 1, 10]),
            json!(["clearListHoles"]),
            json!(["chatPeers", 1, 10]),
        ],
        vec![
            json!([7, 5]),
            json!([8]),
            json!(null),
            json!([7, 1, 300]),
            json!([5, 1, 100]),
            json!(null),
            json!([[7, 6], false]),
            json!([[], true]),
            json!([[], false]),
            json!([[8], false]),
        ],
    )]);
}

#[test]
fn debug_maintenance_adds_holes_and_removes_queued_autosave_work() {
    run(vec![(
        vec![
            peers(&[peer(5, "user", "A")]),
            rows(&[row(5, 1, 100, json!({"flags":INCOMING,"author":5}))]),
            json!(["chat", 5, 0, 2, false]),
            json!(["upperRows", [row(5, 10, 200, json!({}))]]),
            json!(["holes", 5]),
            json!(["holesEverywhere"]),
            json!(["holes", 5]),
            json!(["totals"]),
            json!(["reindexCounters"]),
            json!(["totals"]),
            json!(["resetTagHoles"]),
            json!(["autosaveAdd", 5, 1, 41]),
            json!(["autosaveAdd", 5, 1, 42]),
            json!(["autosaveList"]),
            json!(["autosave", [0]]),
            json!(["autosaveList"]),
        ],
        vec![
            json!([[1, 9]]),
            json!(true),
            json!([[1, i32::MAX - 1]]),
            json!([[[16, 1, 2]]]),
            json!(true),
            json!([[[16, 1, 2]]]),
            json!(true),
            json!([[0, 41], [1, 42]]),
            json!([[1, 42]]),
        ],
    )]);
}

#[test]
fn reindexing_custom_tags_keeps_the_saved_tag_summary_and_search_results_are_stored() {
    run(vec![(
        vec![
            peers(&[peer(ME, "user", "Me"), peer(5, "user", "A")]),
            json!(["seedSummary", "x", PHOTO]),
            rows(&[row(
                ME,
                1,
                100,
                json!({"tags":PHOTO,"customTag":"x","thread":5}),
            )]),
            json!(["tagSummary", "x", PHOTO]),
            json!(["reindex", null, "x"]),
            json!(["tagSummary", "x", PHOTO]),
            json!(["ensure", [row(5, 7, 100, json!({"text":"found"}))], 5]),
            json!(["unsent"]),
        ],
        vec![
            json!([0, 0]),
            json!([0, 0]),
            json!([[mid(5, 7), "found"]]),
            json!([]),
        ],
    )]);
}
