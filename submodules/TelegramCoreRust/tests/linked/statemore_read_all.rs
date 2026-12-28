use serde_json::{json, Value};

const USER: i64 = 41;
const FORUM: i64 = (2 << 32) + 42;

fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-statemore_read_all",
        &[json!({"forum": FORUM, "steps": steps})],
    )
    .remove(0)["trace"]
        .take()
}
fn keys(peer: i64, thread: Option<i64>) -> Vec<Value> {
    ["mention", "reaction", "pollVote"]
        .iter()
        .map(|kind| json!({"peer": peer, "thread": thread, "kind": kind}))
        .collect()
}

fn forum_keys() -> Vec<Value> {
    [keys(FORUM, None), keys(FORUM, Some(5))].concat()
}

#[test]
fn marking_given_mentions_makes_them_pending_once() {
    let out = run(vec![
        json!({"op":"messages","rows":[
            [[USER, 1], null, ["mention"]],
            [[USER, 2], null, ["pendingMention"]],
            [[USER, 3], null, ["consumedMention"]],
            [[USER, 4], null, ["reaction"]]
        ]}),
        json!({"op":"markMentions","ids":[[USER, 1], [USER, 2], [USER, 3], [USER, 4], [USER, 9]]}),
        json!({"op":"snapshot","peer":USER,"ids":[[USER, 1], [USER, 2], [USER, 3], [USER, 4], [USER, 9]]}),
    ]);
    assert_eq!(
        out,
        json!([{
            "keys": [],
            "messages": [
                [["mention", false, true], true],
                [["mention", false, true], false],
                [["mention", true, false], false],
                [["reaction", true], false],
                null
            ],
            "queued": {"mention": [], "reaction": [], "pollVote": []}
        }])
    );
}

fn key(count: u32, members: u32, lowest: Option<u32>, confirmed: bool, hole: Option<u32>) -> Value {
    let holes = hole.map(|top| vec![[1, top]]).unwrap_or_default();
    json!([count, members, lowest, confirmed, holes])
}
fn zeroed() -> Value {
    key(0, 0, None, false, None)
}
fn empty() -> Value {
    key(0, 0, None, true, None)
}
fn none() -> Value {
    json!({"mention": [], "reaction": [], "pollVote": []})
}
fn mention(peer: i64, thread: Option<i64>, op: &str) -> Value {
    json!({"op": op, "peer": peer, "thread": thread, "kind": "mention"})
}
fn moved(peer: i64, thread: Option<i64>, id: u32) -> Value {
    let mut step = mention(peer, thread, "move");
    step["id"] = json!(id);
    step
}
fn confirm(peer: i64, thread: Option<i64>, version: &str) -> Value {
    let mut step = mention(peer, thread, "confirm");
    step["version"] = json!(version);
    step
}
fn mention_keys(peer: i64, threads: &[Option<i64>]) -> Value {
    let keys: Vec<_> = threads
        .iter()
        .map(|thread| json!({"peer": peer, "thread": thread, "kind": "mention"}))
        .collect();
    json!({"op":"keys","keys":keys})
}
fn snapshot(peer: i64, ids: Value) -> Value {
    json!({"op":"snapshot","peer":peer,"ids":ids})
}

#[test]
fn reading_all_of_a_chat_zeroes_its_thread_keys_and_queues_only_what_counted() {
    let out = run(vec![
        json!({"op":"messages","rows":[
            [[FORUM, 1], 5, ["mention"]],
            [[FORUM, 2], 6, ["reaction"]],
            [[FORUM, 3], 5, ["poll"]],
            [[FORUM, 4], 6, ["mention", "reaction"]]
        ]}),
        json!({"op":"count","peer":FORUM,"thread":null,"top":4,"counts":[2, 2, 0]}),
        json!({"op":"count","peer":FORUM,"thread":5,"top":3,"counts":[1, 0, 1]}),
        json!({"op":"keys","keys":forum_keys()}),
        snapshot(FORUM, json!([])),
        json!({"op":"readMentions","peer":FORUM,"thread":null}),
        snapshot(FORUM, json!([[FORUM, 1], [FORUM, 4]])),
        json!({"op":"readReactions","peer":FORUM,"thread":null}),
        snapshot(FORUM, json!([[FORUM, 2], [FORUM, 3], [FORUM, 4]])),
    ]);
    let counted = key(2, 1, Some(4), true, Some(4));
    assert_eq!(
        out,
        json!([
            {
                "keys": [
                    counted, counted, empty(),
                    key(1, 0, None, true, Some(3)), empty(), key(1, 1, Some(3), true, None)
                ],
                "messages": [],
                "queued": none()
            },
            [4],
            {
                "keys": [
                    zeroed(), counted, empty(),
                    zeroed(), empty(), key(1, 1, Some(3), true, None)
                ],
                "messages": [
                    [["mention", false, false], false],
                    [["mention", true, false], ["reaction", true], false]
                ],
                "queued": {"mention": [[null, 4, 4]], "reaction": [], "pollVote": []}
            },
            [4],
            {
                "keys": [zeroed(), zeroed(), zeroed(), zeroed(), zeroed(), zeroed()],
                "messages": [
                    [["reaction", true], false],
                    [["poll", true], false],
                    [["mention", true, false], ["reaction", false], false]
                ],
                "queued": {"mention": [[null, 4, 4]], "reaction": [[null, 4, 4]], "pollVote": []}
            }
        ])
    );
}

#[test]
fn reading_all_of_a_topic_leaves_the_chat_key_unconfirmed() {
    let out = run(vec![
        json!({"op":"messages","rows":[
            [[FORUM, 1], 5, ["mention", "reaction"]],
            [[FORUM, 2], 6, ["mention"]],
            [[FORUM, 3], 5, ["poll"]]
        ]}),
        json!({"op":"count","peer":FORUM,"thread":null,"top":3,"counts":[2, 1, 1]}),
        json!({"op":"count","peer":FORUM,"thread":5,"top":3,"counts":[1, 0, 1]}),
        json!({"op":"keys","keys":forum_keys()}),
        json!({"op":"readMentions","peer":FORUM,"thread":5}),
        json!({"op":"readReactions","peer":FORUM,"thread":5}),
        snapshot(FORUM, json!([[FORUM, 1], [FORUM, 2], [FORUM, 3]])),
    ]);
    assert_eq!(
        out,
        json!([
            [],
            [3],
            {
                "keys": [
                    key(2, 0, None, false, Some(3)), key(1, 0, None, false, Some(3)), zeroed(),
                    zeroed(), zeroed(), zeroed()
                ],
                "messages": [
                    [["mention", false, false], ["reaction", true], false],
                    [["mention", false, false], false],
                    [["poll", false], false]
                ],
                "queued": {"mention": [[5, 3, 3]], "reaction": [], "pollVote": [[5, 3, 5]]}
            }
        ])
    );
}

#[test]
fn a_thread_without_its_own_keys_reads_its_messages_from_the_chat_key() {
    let out = run(vec![
        json!({"op":"count","peer":USER,"thread":null,"top":1,"counts":[0, 0, 0]}),
        json!({"op":"messages","rows":[
            [[USER, 2], 7, ["mention"]],
            [[USER, 3], 8, ["mention"]]
        ]}),
        mention_keys(USER, &[None]),
        snapshot(USER, json!([])),
        mention(USER, Some(7), "zero"),
        snapshot(USER, json!([])),
        json!({"op":"readMentions","peer":USER,"thread":7}),
        snapshot(USER, json!([[USER, 2], [USER, 3]])),
    ]);
    assert_eq!(
        out,
        json!([
            {"keys": [key(2, 2, Some(2), true, None)], "messages": [], "queued": none()},
            false,
            {"keys": [key(2, 2, Some(2), false, None)], "messages": [], "queued": none()},
            [2],
            {
                "keys": [key(1, 1, Some(3), false, None)],
                "messages": [
                    [["mention", true, false], false],
                    [["mention", false, false], false]
                ],
                "queued": none()
            }
        ])
    );
}

#[test]
fn an_acknowledged_read_all_confirms_only_an_unmoved_key() {
    let out = run(vec![
        json!({"op":"count","peer":FORUM,"thread":null,"top":4,"counts":[3, 0, 0]}),
        json!({"op":"count","peer":FORUM,"thread":5,"top":4,"counts":[1, 0, 0]}),
        mention_keys(FORUM, &[None, Some(5)]),
        mention(FORUM, None, "zero"),
        confirm(FORUM, None, "none"),
        confirm(FORUM, None, "stale"),
        snapshot(FORUM, json!([])),
        mention(FORUM, None, "zero"),
        confirm(FORUM, None, "last"),
        snapshot(FORUM, json!([])),
        mention(FORUM, Some(5), "zero"),
        moved(FORUM, Some(5), 7),
        confirm(FORUM, Some(5), "last"),
        snapshot(FORUM, json!([])),
    ]);
    assert_eq!(
        out,
        json!([
            true,
            {"keys": [zeroed(), zeroed()], "messages": [], "queued": none()},
            true,
            {"keys": [empty(), zeroed()], "messages": [], "queued": none()},
            true,
            {"keys": [key(0, 0, None, false, None), key(1, 1, Some(7), false, None)], "messages": [], "queued": none()}
        ])
    );
}

#[test]
fn a_key_moved_within_thirty_seconds_of_a_clear_is_forgotten() {
    let out = run(vec![
        json!({"op":"messages","rows":[[[USER, 1], null, ["consumedMention"]]]}),
        json!({"op":"count","peer":USER,"thread":null,"top":1,"counts":[0, 0, 0]}),
        mention_keys(USER, &[None]),
        json!({"op":"clock","now":100}),
        json!({"op":"acknowledge","id":[USER, 1]}),
        moved(USER, None, 7),
        json!({"op":"clock","now":131}),
        json!({"op":"forget"}),
        snapshot(USER, json!([])),
        json!({"op":"clock","now":200}),
        json!({"op":"acknowledge","id":[USER, 1]}),
        moved(USER, None, 8),
        json!({"op":"clock","now":229}),
        json!({"op":"forget"}),
        snapshot(USER, json!([])),
    ]);
    assert_eq!(
        out,
        json!([
            {"keys": [key(1, 1, Some(7), true, None)], "messages": [], "queued": none()},
            {"keys": [key(2, 0, None, false, Some(8))], "messages": [], "queued": none()}
        ])
    );
}

#[test]
fn clears_cover_the_chat_and_the_thread_of_the_read_but_no_other_thread() {
    let threads = [None, Some(5), Some(6)];
    let counted = |top: u32| {
        threads.map(|thread| json!({"op":"count","peer":FORUM,"thread":thread,"top":top,"counts":[0, 0, 0]}))
    };
    let mut steps = vec![json!({"op":"messages","rows":[[[FORUM, 1], 5, []]]})];
    steps.extend(counted(1));
    steps.push(mention_keys(FORUM, &threads));
    steps.push(json!({"op":"clock","now":10}));
    steps.push(json!({"op":"acknowledge","id":[FORUM, 1]}));
    steps.extend(threads.map(|thread| moved(FORUM, thread, 7)));
    steps.push(json!({"op":"forget"}));
    steps.push(snapshot(FORUM, json!([])));
    steps.extend(counted(8));
    steps.push(json!({"op":"clock","now":100}));
    steps.push(confirm(FORUM, Some(6), "none"));
    steps.extend(threads.map(|thread| moved(FORUM, thread, 9)));
    steps.push(json!({"op":"forget"}));
    steps.push(snapshot(FORUM, json!([])));
    let out = run(steps);
    let forgotten = |top: u32| key(1, 0, None, false, Some(top));
    let kept = |top: u32| key(1, 1, Some(top), true, None);
    assert_eq!(
        out,
        json!([
            {"keys": [forgotten(7), forgotten(7), kept(7)], "messages": [], "queued": none()},
            {"keys": [forgotten(9), kept(9), forgotten(9)], "messages": [], "queued": none()}
        ])
    );
}

#[test]
fn a_key_never_counted_is_still_read_and_unstored_members_are_skipped() {
    let out = run(vec![
        mention_keys(USER, &[None]),
        json!({"op":"readMentions","peer":USER,"thread":null}),
        snapshot(USER, json!([])),
        json!({"op":"count","peer":USER,"thread":null,"top":1,"counts":[0, 0, 0]}),
        moved(USER, None, 9),
        json!({"op":"readMentions","peer":USER,"thread":null}),
        snapshot(USER, json!([])),
    ]);
    let queued =
        |version: u32| json!({"mention": [[null, 0, version]], "reaction": [], "pollVote": []});
    assert_eq!(
        out,
        json!([
            [],
            {"keys": [zeroed()], "messages": [], "queued": queued(1)},
            [],
            {"keys": [zeroed()], "messages": [], "queued": queued(3)}
        ])
    );
}
