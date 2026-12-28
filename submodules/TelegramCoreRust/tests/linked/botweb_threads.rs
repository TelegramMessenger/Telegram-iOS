use serde_json::{json, Value};

const DISCUSSION: &str = "messages.getDiscussionMessage";
const REPLIES: &str = "messages.getReplies";
const READ: &str = "messages.readDiscussion";
const GROUP: i64 = (2_i64 << 32) | 42;
const FORUM_GROUP: i64 = (2_i64 << 32) | 43;
const POST: i64 = (2_i64 << 32) | 41;
const NO_HASH: i64 = (2_i64 << 32) | 44;
const UNKNOWN: i64 = (2_i64 << 32) | 99;
type Bytes = Vec<u8>;

fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut bytes = vec![s.len() as u8];
    bytes.extend_from_slice(s.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn channel(id: i64) -> Bytes {
    [w(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn discussion(peer: i64, id: u32) -> Bytes {
    [w(&[0x446972fd]), channel(peer), w(&[id])].concat()
}
fn record(id: u32, thread: u32) -> Bytes {
    [
        w(&[0xf901a47e, 8, 0, id, 0xa2a5371e]),
        long(42),
        w(&[0xddb5ab75, 18, thread, thread, 100 + id]),
        text("reply"),
    ]
    .concat()
}
fn answer(records: Vec<Bytes>, inbox: Option<u32>, outbox: Option<u32>, unread: u32) -> Bytes {
    let flags = ((inbox.is_some() as u32) << 1) | ((outbox.is_some() as u32) << 2);
    [
        w(&[0xa6341782, flags]),
        vector(records),
        w(inbox.as_slice()),
        w(outbox.as_slice()),
        w(&[unread]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn page(records: Vec<Bytes>) -> Bytes {
    [
        w(&[0x1d73e7ea]),
        vector(records),
        vector(vec![]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn thread_replies(thread: u32, top: u32, limit: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(42),
        w(&[thread, top, 0, 0, limit, top, 1, 0, 0]),
    ]
    .concat()
}
fn outbox(channel: i64, thread: u32, max: u32) -> Bytes {
    [w(&[0x695c9e7c]), long(channel), w(&[thread, max])].concat()
}
fn read_request(thread: u32, max: u32) -> Bytes {
    [w(&[0xf731a9f4]), channel(42), w(&[thread, max])].concat()
}

fn context(
    thread: i64,
    max: Option<u32>,
    inbox: Option<u32>,
    out: Option<u32>,
    unread: u32,
) -> Value {
    json!({"op":"context","peer":GROUP,"thread":thread,"max":max,"in":inbox,"out":out,"unread":unread})
}
fn read(peer: i64, id: u32) -> Value {
    json!({"op":"read","peer":peer,"id":id})
}
fn requests(method: &str, count: u32) -> Value {
    json!({"op":"requests","method":method,"count":count})
}
fn unread(value: u32) -> Value {
    json!({"op":"awaitUnread","value":value})
}
fn outgoing(value: u32) -> Value {
    json!({"op":"awaitOutgoing","value":value})
}
fn holes(ranges: Value) -> Value {
    json!({"op":"awaitState","ranges":ranges})
}
fn stored(peer: i64, id: u32, thread: Option<u32>) -> Value {
    json!({"peer":peer,"id":id,"thread":thread})
}

fn observe(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs: Vec<Value> = inputs
        .into_iter()
        .map(|mut input| {
            input["channels"] = json!([
                {"peer":GROUP},
                {"peer":POST,"broadcast":true},
                {"peer":FORUM_GROUP,"flags":1 << 11},
                {"peer":NO_HASH,"noHash":true}
            ]);
            input
        })
        .collect();
    crate::common::batch("linked-botweb_threads", &inputs)
}

#[test]
fn a_thread_view_fills_its_holes_and_outbox_updates_move_only_their_own_thread() {
    let observed = observe(vec![json!({
        "replies":{
            (DISCUSSION):[answer(vec![record(20, 20)], None, Some(17), 3)],
            (REPLIES):[page(vec![])]
        },
        "actions":[
            {"op":"store","rows":[stored(GROUP, 30, Some(20))]},
            context(20, Some(40), Some(25), Some(22), 5),
            holes(json!([[1, 41]])),
            {"op":"view","peer":GROUP,"thread":20},
            requests(REPLIES, 1),
            holes(json!([])),
            {"op":"threadHoles","peer":GROUP,"thread":20,"ids":[1,30,40,41]},
            outgoing(22),
            {"op":"push","updates":[outbox(42, 21, 70), outbox(42, 20, 55)]},
            outgoing(55)
        ]
    })]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            [true, [GROUP, 20, [[0, [[1, 41]]]], 25, 22]],
            1,
            [true, [GROUP, 20, [[0, []]], 25, 22]],
            [false, false, false, true],
            22,
            55
        ])
    );
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[discussion(42, 20)],(REPLIES):[thread_replies(20, 41, 100)]})
    );
}

#[test]
fn the_context_keeps_its_read_position_when_the_opening_refresh_fails() {
    let observed = observe(vec![json!({
        "replies":{(DISCUSSION):["CHANNEL_PRIVATE", answer(vec![], None, Some(90), 0), answer(vec![record(23, 23)], None, Some(33), 0)]},
        "actions":[
            {"op":"context","peer":UNKNOWN,"thread":20,"out":11},
            outgoing(11),
            {"op":"context","peer":NO_HASH,"thread":20,"out":12},
            outgoing(12),
            context(21, None, None, Some(13), 0),
            requests(DISCUSSION, 1),
            {"op":"settle"},
            outgoing(13),
            context(22, None, None, Some(14), 0),
            requests(DISCUSSION, 2),
            {"op":"settle"},
            outgoing(14),
            context(23, None, None, None, 0),
            outgoing(33)
        ]
    })]);
    assert_eq!(observed[0]["trace"], json!([11, 12, 1, 13, 2, 14, 33]));
    assert_eq!(
        observed[0]["requests"],
        json!({(DISCUSSION):[discussion(42, 21), discussion(42, 22), discussion(42, 23)]})
    );
}

fn close(peer: i64, thread: i64) -> Value {
    close_up_to(peer, thread, 100)
}
fn close_up_to(peer: i64, thread: i64, hi: i32) -> Value {
    json!({"op":"closeThread","peer":peer,"thread":thread,"lo":1,"hi":hi})
}
fn topic(peer: i64, thread: i64, unread: u32, inbox: u32, max: u32) -> Value {
    json!({"op":"topic","peer":peer,"thread":thread,"unread":unread,"inbox":inbox,"max":max})
}
fn topic_data(peer: i64, thread: i64) -> Value {
    json!({"op":"topicData","peer":peer,"thread":thread})
}

#[test]
fn reading_without_a_server_peer_or_in_a_local_namespace_queues_nothing() {
    let observed = observe(vec![json!({
        "actions":[
            {"op":"context","peer":UNKNOWN,"thread":20,"in":25,"unread":5},
            read(UNKNOWN, 31),
            unread(5),
            {"op":"pending"},
            {"op":"context","peer":NO_HASH,"thread":20,"in":25,"unread":6},
            read(NO_HASH, 31),
            unread(6),
            {"op":"pending"},
            context(20, None, Some(25), None, 7),
            {"op":"read","peer":GROUP,"id":31,"namespace":1},
            unread(7),
            {"op":"pending"}
        ]
    })]);
    assert_eq!(observed[0]["trace"], json!([5, [], 6, [], 7, []]));
}

#[test]
fn comment_reads_advance_the_source_post_and_count_down_unread_comments() {
    let mut post = stored(POST, 10, None);
    post["replies"] = json!({"peer":GROUP,"max":90,"read":5});
    let mut head = stored(GROUP, 20, Some(20));
    head["source"] = json!([POST, 10]);
    let attribute = json!({"op":"attribute","peer":POST,"id":10});
    let mut unread_post = stored(POST, 11, None);
    unread_post["replies"] = json!({"peer":GROUP,"max":90});
    let mut unread_head = stored(GROUP, 21, Some(21));
    unread_head["source"] = json!([POST, 11]);
    let observed = observe(vec![
        json!({
            "replies":{(DISCUSSION):["CHANNEL_PRIVATE"]},
            "actions":[
                {"op":"store","rows":[post, head, stored(GROUP, 30, Some(20)), stored(GROUP, 31, Some(20))]},
                close(GROUP, 20),
                context(20, None, Some(25), None, 5),
                holes(json!([])),
                read(GROUP, 30),
                unread(4),
                attribute,
                {"op":"pending"},
                read(GROUP, 31),
                unread(0),
                attribute,
                {"op":"pending"}
            ]
        }),
        json!({
            "replies":{(DISCUSSION):["CHANNEL_PRIVATE"]},
            "actions":[
                {"op":"store","rows":[unread_post, unread_head, stored(GROUP, 30, Some(21))]},
                close(GROUP, 21),
                context(21, None, Some(25), None, 1),
                holes(json!([])),
                read(GROUP, 30),
                unread(0),
                {"op":"attribute","peer":POST,"id":11}
            ]
        }),
    ]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            [true, [GROUP, 20, [[0, []]], 25, null]],
            4,
            [3, 90, 30],
            [[GROUP, 20, 30]],
            0,
            [3, 90, 31],
            [[GROUP, 20, 31]]
        ])
    );
    assert_eq!(
        observed[1]["trace"],
        json!([[true, [GROUP, 21, [[0, []]], 25, null]], 0, [3, 90, 30]])
    );
}

#[test]
fn stored_thread_counters_follow_the_read_position_but_clear_only_without_any_hole_above() {
    let run = |ids: &[u32], closed: i32| {
        let rows: Vec<Value> = ids.iter().map(|id| stored(GROUP, *id, Some(20))).collect();
        json!({
            "replies":{(DISCUSSION):["CHANNEL_PRIVATE"]},
            "actions":[
                {"op":"store","rows":rows},
                topic(GROUP, 20, 9, 29, 31),
                close_up_to(GROUP, 20, closed),
                context(20, None, Some(29), None, 4),
                holes(json!([])),
                read(GROUP, 30),
                {"op":"awaitUnread","value":if ids[0] == 29 { 3 } else { 4 }},
                topic_data(GROUP, 20),
                read(GROUP, 32),
                unread(0),
                topic_data(GROUP, 20),
                read(GROUP, 10),
                topic_data(GROUP, 20)
            ]
        })
    };
    let observed = observe(vec![
        run(&[29, 30, 31, 32], i32::MAX - 1),
        run(&[29, 30, 31, 32], 100),
        run(&[30, 31, 32], i32::MAX - 1),
    ]);
    let loaded = json!([true, [GROUP, 20, [[0, []]], 29, null]]);
    assert_eq!(
        observed[0]["trace"],
        json!([loaded, 3, [8, 30, 31], 0, [0, 32, 32], [0, 32, 32]])
    );
    assert_eq!(
        observed[1]["trace"],
        json!([loaded, 3, [8, 30, 31], 0, [6, 32, 32], [6, 32, 32]])
    );
    assert_eq!(
        observed[2]["trace"],
        json!([loaded, 4, [9, 30, 31], 0, [0, 32, 32], [0, 32, 32]])
    );
}

#[test]
fn the_forum_is_marked_read_only_on_the_read_after_its_last_topic_was_saved_as_read() {
    let forum_read = json!({"op":"readState","peer":FORUM_GROUP});
    let observed = observe(vec![json!({
        "replies":{(DISCUSSION):["CHANNEL_PRIVATE"]},
        "actions":[
            {"op":"store","rows":[stored(FORUM_GROUP, 30, Some(20)), stored(FORUM_GROUP, 51, Some(50)), stored(FORUM_GROUP, 61, Some(60))]},
            {"op":"resetReadState","peer":FORUM_GROUP,"inbox":10,"max":61,"count":3},
            topic(FORUM_GROUP, 20, 1, 29, 30),
            topic(FORUM_GROUP, 50, 0, 51, 51),
            {"op":"junkTopic","peer":FORUM_GROUP,"thread":60},
            close_up_to(FORUM_GROUP, 20, i32::MAX - 1),
            {"op":"context","peer":FORUM_GROUP,"thread":20,"in":29,"unread":1},
            holes(json!([])),
            read(FORUM_GROUP, 30),
            topic_data(FORUM_GROUP, 20),
            forum_read,
            read(FORUM_GROUP, 30),
            forum_read
        ]
    })]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            [true, [FORUM_GROUP, 20, [[0, []]], 29, null]],
            [0, 30, 30],
            [10, 3],
            [30, 2]
        ])
    );
}

#[test]
fn a_read_over_a_hole_is_revalidated_after_the_queued_read_reaches_the_server() {
    let observed = observe(vec![json!({
        "replies":{
            (DISCUSSION):[
                "CHANNEL_PRIVATE",
                answer(vec![record(20, 20)], Some(33), None, 7),
                "CHANNEL_PRIVATE",
                "CHANNEL_PRIVATE"
            ],
            (READ):[w(&[0x997275b5]), w(&[0x997275b5])]
        },
        "actions":[
            context(20, Some(40), Some(25), None, 5),
            requests(DISCUSSION, 1),
            holes(json!([[1, 41]])),
            read(GROUP, 35),
            {"op":"pending"},
            {"op":"worker"},
            requests(DISCUSSION, 2),
            unread(7),
            context(21, Some(40), None, None, 6),
            requests(DISCUSSION, 3),
            holes(json!([[1, 41]])),
            read(GROUP, 36),
            requests(DISCUSSION, 4),
            unread(6)
        ]
    })]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            1,
            [true, [GROUP, 20, [[0, [[1, 41]]]], 25, null]],
            [[GROUP, 20, 35]],
            2,
            7,
            3,
            [true, [GROUP, 21, [[0, [[1, 41]]]], null, null]],
            4,
            6
        ])
    );
    assert_eq!(
        observed[0]["requests"],
        json!({
            (DISCUSSION):[discussion(42, 20), discussion(42, 20), discussion(42, 21), discussion(42, 21)],
            (READ):[read_request(20, 35), read_request(21, 36)]
        })
    );
}

#[test]
fn releasing_the_context_before_a_read_completes_keeps_the_read_queued_without_revalidating() {
    let observed = observe(vec![json!({
        "replies":{(DISCUSSION):["CHANNEL_PRIVATE", "CHANNEL_PRIVATE"]},
        "actions":[
            context(20, Some(40), None, None, 5),
            requests(DISCUSSION, 1),
            holes(json!([[1, 41]])),
            {"op":"read","peer":GROUP,"id":35,"wait":false},
            {"op":"release"},
            {"op":"pending"},
            {"op":"worker"},
            {"op":"settle"},
            requests(DISCUSSION, 1)
        ]
    })]);
    assert_eq!(
        observed[0]["trace"],
        json!([
            1,
            [true, [GROUP, 20, [[0, [[1, 41]]]], null, null]],
            [[GROUP, 20, 35]],
            1
        ])
    );
}
