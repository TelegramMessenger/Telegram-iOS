use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn run(mut input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut actions = vec![json!(["reset"]), json!(["idle"])];
    actions.extend(input["actions"].as_array().unwrap().clone());
    input["actions"] = Value::Array(actions);
    input["replies"]["updates.getDifference"] = json!([ok(w(&[0x5d75a138, T, 10]))]);
    crate::common::batch("linked-core_exec_counters", &[input])[0]
        .as_array()
        .unwrap()
        .clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn gated(bytes: Vec<u8>, gate: &str) -> Value {
    json!({ "ok": bytes, "gate": gate })
}
fn error(code: i32, text: &str) -> Value {
    json!({ "error": [code, text] })
}
fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}
fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}
fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
const T: u32 = 1700000000;
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const TOPICS: &str = "messages.getForumTopicsByID";
const MENTIONS: &str = "messages.getUnreadMentions";
const REACTIONS: &str = "messages.getUnreadReactions";
const VOTES: &str = "messages.getUnreadPollVotes";
const READ_MENTIONS: &str = "messages.readMentions";
const READ_REACTIONS: &str = "messages.readReactions";
const READ_VOTES: &str = "messages.readPollVotes";
const ALICE: [i64; 2] = [0, 500];
const BOB: [i64; 2] = [0, 501];
const GHOST: [i64; 2] = [0, 502];
const CHANNEL: [i64; 2] = [2, 300];
const MONO: [i64; 2] = [2, 301];

fn peer_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x59511722, a, b])
}
fn peer_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xa2a5371e, a, b])
}
fn input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    let [c, d] = long(1000 + id);
    w(&[0xdde8a54c, a, b, c, d])
}
fn input_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x27bcbbfc, a, b, 1, 0])
}
fn mention(id: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 4) | (1 << 5) | (1 << 8), 0, id]),
        peer_user(500),
        peer_user(500),
        w(&[T + id]),
        text("m"),
    ])
}
fn topic_message(id: u32, topic: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 3) | (1 << 8), 0, id]),
        peer_user(500),
        peer_channel(300),
        w(&[0xddb5ab75, (1 << 3) | (1 << 4), topic]),
        w(&[T + id]),
        text("t"),
    ])
}
fn mention_post(id: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 4) | (1 << 5) | (1 << 8), 0, id]),
        peer_user(500),
        peer_channel(300),
        w(&[T + id]),
        text("c"),
    ])
}
fn new_channel_message(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x62ba04d9]), message, w(&[pts, 1])])
}
fn updates(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        w(&[T, 0]),
    ])
}
fn settings() -> Vec<u8> {
    w(&[0x99622c0c, 0])
}
fn dialog(peer: Vec<u8>, top: u32, counts: [u32; 3], pts: Option<u32>) -> Vec<u8> {
    let flags = if pts.is_some() { 1 } else { 0 };
    let mut bytes = join(&[
        w(&[0xfc89f7f3, flags]),
        peer,
        w(&[top, 0, 0, 0, counts[0], counts[1], counts[2]]),
        settings(),
    ]);
    if let Some(pts) = pts {
        bytes.extend(w(&[pts]));
    }
    bytes
}
fn peer_dialogs(dialogs: &[Vec<u8>], messages: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(dialogs),
        vector(messages),
        vector(&[]),
        vector(&[]),
        w(&[0xa56c2a3e, 100, 5, T, 10, 0]),
    ])
}
fn get_peer_dialogs(peers: &[Vec<u8>]) -> Vec<u8> {
    let items: Vec<_> = peers
        .iter()
        .map(|peer| join(&[w(&[0xfcaafeb7]), peer.clone()]))
        .collect();
    join(&[w(&[0xe470bcfd]), vector(&items)])
}
fn topic(id: u32, top: u32, counts: [u32; 3]) -> Vec<u8> {
    join(&[
        w(&[0xfcdad815, 0, id, T]),
        peer_channel(300),
        text("topic"),
        w(&[0, top, 0, 0, 0, counts[0], counts[1], counts[2]]),
        peer_user(500),
        settings(),
    ])
}
fn forum_topics(topics: &[Vec<u8>], messages: &[Vec<u8>], pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xa9ce6e95, 0, topics.len() as u32]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[]),
        w(&[pts]),
    ])
}
fn get_topics(peer: Vec<u8>, ids: &[u32]) -> Vec<u8> {
    let mut words = vec![0x1cb5c415, ids.len() as u32];
    words.extend_from_slice(ids);
    join(&[w(&[0xaf0a4a08]), peer, w(&words)])
}
fn messages(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x1d73e7ea]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn slice(count: u32, items: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x5f206716, 0, count]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn channel_messages(pts: u32, count: u32, items: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xc776ba4e, 0, pts, count]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn not_modified() -> Vec<u8> {
    w(&[0x74535f21, 0])
}
fn affected(pts: u32, pts_count: u32, offset: u32) -> Vec<u8> {
    w(&[0xb45c69d1, pts, pts_count, offset])
}
fn page_request(
    method: u32,
    flags: u32,
    peer: Vec<u8>,
    extra: Vec<u8>,
    offset_id: u32,
    max_id: u32,
    min_id: u32,
) -> Vec<u8> {
    join(&[
        w(&[method, flags]),
        peer,
        extra,
        w(&[offset_id, (-100i32) as u32, 100, max_id, min_id]),
    ])
}
fn read_request(method: u32, flags: u32, peer: Vec<u8>, extra: Vec<u8>) -> Vec<u8> {
    join(&[w(&[method, flags]), peer, extra])
}
fn key(peer: [i64; 2], kind: &str) -> Value {
    json!([peer, null, kind])
}
fn thread_key(peer: [i64; 2], thread: i64, kind: &str) -> Value {
    json!([peer, thread, kind])
}
fn hole_key(value: Value, upper: u32, count: u32) -> Value {
    json!(["resetKey", value, upper, count, false, []])
}
fn seed(extra: Value) -> Value {
    let mut seed = vec![
        json!(["state", [100, 5, T, 10]]),
        json!(["user", ALICE]),
        json!(["user", BOB]),
    ];
    seed.extend(extra.as_array().unwrap().clone());
    Value::Array(seed)
}
fn requests(method: &str, payloads: &[Vec<u8>]) -> Value {
    let mut result = serde_json::Map::new();
    result.insert(method.to_string(), json!(payloads));
    Value::Object(result)
}

#[test]
fn keys_on_screen_are_asked_in_one_request_of_their_chats_and_unstored_chats_end() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {PEER_DIALOGS: [ok(peer_dialogs(&[dialog(peer_user(500), 10, [2, 1, 0], None)], &[mention(10)]))]},
        "actions": [
            ["counters", 1, [key(ALICE, "mention"), key(ALICE, "reaction"), key(BOB, "mention"), key(GHOST, "mention")]],
            ["waitStats", key(ALICE, "mention"), [2, 1, 10, true]],
            ["waitStats", key(BOB, "mention"), [0, 0, null, true]],
            ["quiet"],
            ["stats", key(ALICE, "reaction")], ["stats", key(GHOST, "mention")],
            ["messages", ALICE], ["requests", [PEER_DIALOGS]],
            ["counters", 2, [key(GHOST, "reaction")]], ["quiet"],
            ["stats", key(GHOST, "reaction")], ["requests", [PEER_DIALOGS]]
        ]
    }));
    let request = requests(
        PEER_DIALOGS,
        &[get_peer_dialogs(&[input_user(500), input_user(501)])],
    );
    assert_eq!(
        Value::Array(result),
        json!([
            [1, 0, null, true],
            null,
            [[10, "m", T + 10, 68, 0]],
            request,
            null,
            request
        ])
    );
}

#[test]
fn a_refused_batch_is_asked_in_halves_and_a_single_refused_chat_ends() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {PEER_DIALOGS: [
            error(400, "PEER_ID_INVALID"),
            ok(peer_dialogs(&[dialog(peer_user(500), 10, [3, 0, 0], None)], &[mention(10)])),
            error(400, "PEER_ID_INVALID")
        ]},
        "actions": [
            ["counters", 1, [key(ALICE, "mention"), key(BOB, "mention")]],
            ["waitStats", key(ALICE, "mention"), [3, 1, 10, true]],
            ["quiet"],
            ["stats", key(BOB, "mention")], ["requests", [PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            null,
            requests(
                PEER_DIALOGS,
                &[
                    get_peer_dialogs(&[input_user(500), input_user(501)]),
                    get_peer_dialogs(&[input_user(500)]),
                    get_peer_dialogs(&[input_user(501)])
                ]
            )
        ])
    );
}

#[test]
fn a_transient_confirmation_is_sent_again_after_a_backoff() {
    let answer = peer_dialogs(&[dialog(peer_user(500), 10, [0, 0, 4], None)], &[]);
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {PEER_DIALOGS: [error(500, "INTERNAL"), ok(answer)]},
        "actions": [
            ["counters", 1, [key(ALICE, "pollVote")]],
            ["waitStats", key(ALICE, "pollVote"), [4, 0, null, true]],
            ["requests", [PEER_DIALOGS]]
        ]
    }));
    let request = get_peer_dialogs(&[input_user(500)]);
    assert_eq!(
        Value::Array(result),
        json!([requests(PEER_DIALOGS, &[request.clone(), request])])
    );
}

#[test]
fn a_confirmation_raced_by_a_change_writes_nothing_and_is_asked_again() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {PEER_DIALOGS: [
            gated(peer_dialogs(&[dialog(peer_user(500), 11, [5, 0, 0], None)], &[mention(11)]), "first"),
            gated(peer_dialogs(&[dialog(peer_user(500), 12, [3, 0, 0], None)], &[mention(12)]), "second")
        ]},
        "actions": [
            hole_key(key(ALICE, "mention"), 10, 1),
            ["counters", 1, [key(ALICE, "mention")]],
            ["wait", PEER_DIALOGS, 1],
            ["member", key(ALICE, "mention"), 12, true],
            ["release", "first"],
            ["wait", PEER_DIALOGS, 2],
            ["stats", key(ALICE, "mention")], ["messages", ALICE],
            ["release", "second"],
            ["waitStats", key(ALICE, "mention"), [3, 2, 11, true]],
            ["messages", ALICE]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [3, 2, 11, false],
            [[11, "m", T + 11, 68, 0]],
            [[11, "m", T + 11, 68, 0], [12, "m", T + 12, 68, 0]]
        ])
    );
}

fn forum() -> Value {
    json!(["megagroup", CHANNEL, {"forum": true, "pts": 50}])
}

#[test]
fn forum_topic_keys_are_asked_by_id_and_a_topic_the_answer_omits_has_nothing() {
    let result = run(json!({
        "seed": seed(json!([forum()])),
        "replies": {TOPICS: [ok(forum_topics(&[topic(3, 15, [1, 2, 0])], &[topic_message(15, 3), topic_message(14, 3)], 60))]},
        "routes": {"channels.getMessages": ok(channel_messages(50, 0, &[]))},
        "actions": [
            ["counters", 1, [thread_key(CHANNEL, 3, "mention"), thread_key(CHANNEL, 3, "reaction"), thread_key(CHANNEL, 4, "mention")]],
            ["waitStats", thread_key(CHANNEL, 3, "mention"), [1, 0, null, true]],
            ["quiet"],
            ["stats", thread_key(CHANNEL, 4, "mention")],
            ["stats", thread_key(CHANNEL, 3, "reaction")],
            ["messages", CHANNEL], ["requests", [TOPICS, PEER_DIALOGS, "channels.getMessages"]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [0, 0, null, true],
            [2, 0, null, true],
            [[15, "t", T + 15, 68, 0]],
            {
                TOPICS: [get_topics(input_channel(300), &[3, 4])],
                PEER_DIALOGS: [],
                "channels.getMessages": [w(&[0xad8c9a23, 0xf35aec28, 300, 0, 1, 0, 0x1cb5c415, 1, 0xbad88395, 15])]
            }
        ])
    );
}

#[test]
fn topic_keys_end_on_a_refusal_or_without_a_forum_and_retry_a_transient_failure() {
    let result = run(json!({
        "seed": seed(json!([forum(), ["channel", [2, 302], {"pts": 50}]])),
        "replies": {TOPICS: [
            error(500, "INTERNAL"),
            ok(forum_topics(&[topic(3, 15, [7, 0, 0])], &[], 50)),
            error(400, "TOPIC_ID_INVALID")
        ]},
        "actions": [
            ["counters", 1, [thread_key(CHANNEL, 3, "mention")]],
            ["waitStats", thread_key(CHANNEL, 3, "mention"), [7, 0, null, true]],
            ["counters", 2, [thread_key(CHANNEL, 9, "mention")]],
            ["wait", TOPICS, 3], ["quiet"],
            ["stats", thread_key(CHANNEL, 9, "mention")],
            ["counters", 3, [thread_key([2, 302], 3, "mention")]], ["quiet"],
            ["stats", thread_key([2, 302], 3, "mention")],
            ["requests", [TOPICS]]
        ]
    }));
    let first = get_topics(input_channel(300), &[3]);
    assert_eq!(
        Value::Array(result),
        json!([
            null,
            null,
            requests(
                TOPICS,
                &[first.clone(), first, get_topics(input_channel(300), &[9])]
            )
        ])
    );
}

#[test]
fn a_jump_fills_the_lowest_hole_and_a_short_page_covers_it() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {MENTIONS: [ok(messages(&[mention(15), mention(12)]))]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 2),
            ["fill", key(ALICE, "mention"), [1, 20]], ["filled", 0],
            ["stats", key(ALICE, "mention")], ["counterHoles", key(ALICE, "mention")],
            ["messages", ALICE], ["requests", [MENTIONS]],
            ["fill", key(ALICE, "mention"), [1, 20]], ["filled", 1],
            ["fill", key(GHOST, "mention"), [1, 20]], ["filled", 2],
            ["requests", [MENTIONS]]
        ]
    }));
    let request = requests(
        MENTIONS,
        &[page_request(
            0xf107e790,
            0,
            input_user(500),
            vec![],
            1,
            21,
            0,
        )],
    );
    assert_eq!(
        Value::Array(result),
        json!([
            [2, 2, 12, true],
            [],
            [[12, "m", T + 12, 68, 0], [15, "m", T + 15, 68, 0]],
            request,
            request
        ])
    );
}

#[test]
fn a_full_page_covers_up_to_its_highest_id_or_nothing() {
    let below: Vec<_> = (10..110).map(mention).collect();
    let above: Vec<_> = (330..430).map(mention).collect();
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {MENTIONS: [ok(slice(150, &below))], REACTIONS: [ok(slice(150, &above))]},
        "actions": [
            hole_key(key(ALICE, "mention"), 200, 150),
            ["fill", key(ALICE, "mention"), [1, 200]], ["filled", 0],
            ["counterHoles", key(ALICE, "mention")], ["stats", key(ALICE, "mention")],
            hole_key(key(BOB, "reaction"), 20, 5),
            ["fill", key(BOB, "reaction"), [1, 20]], ["filled", 1],
            ["counterHoles", key(BOB, "reaction")], ["stats", key(BOB, "reaction")],
            ["requests", [REACTIONS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [[110, 200]],
            [150, 100, 10, false],
            [[1, 20]],
            [5, 0, null, false],
            requests(
                REACTIONS,
                &[page_request(
                    0xbd7f90ac,
                    0,
                    input_user(501),
                    vec![],
                    1,
                    21,
                    0
                )]
            )
        ])
    );
}

#[test]
fn topic_and_monoforum_fills_name_their_thread() {
    let result = run(json!({
        "seed": seed(json!([forum()])),
        "replies": {
            VOTES: [ok(not_modified())],
            REACTIONS: [ok(not_modified())]
        },
        "actions": [
            ["monoforum", MONO, 50],
            hole_key(thread_key(CHANNEL, 3, "pollVote"), 20, 2),
            ["fill", thread_key(CHANNEL, 3, "pollVote"), [1, 20]], ["filled", 0],
            hole_key(thread_key(MONO, 500, "reaction"), 30, 2),
            ["fill", thread_key(MONO, 500, "reaction"), [1, 30]], ["filled", 1],
            ["counterHoles", thread_key(CHANNEL, 3, "pollVote")],
            ["stats", thread_key(MONO, 500, "reaction")],
            ["requests", [VOTES, REACTIONS]]
        ]
    }));
    let vote = page_request(0x43286cf2, 1, input_channel(300), w(&[3]), 1, 21, 0);
    let reaction = page_request(0xbd7f90ac, 2, input_channel(301), input_user(500), 1, 31, 0);
    assert_eq!(
        Value::Array(result),
        json!([
            [[1, 20]],
            [2, 0, null, false],
            {VOTES: [vote], REACTIONS: [reaction]}
        ])
    );
}

#[test]
fn a_refused_fill_ends_and_a_transient_or_raced_fill_is_sent_again() {
    let page = messages(&[mention(15)]);
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {MENTIONS: [
            error(400, "PEER_ID_INVALID"),
            error(500, "INTERNAL"),
            gated(page.clone(), "raced"),
            ok(page)
        ]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 1),
            ["fill", key(ALICE, "mention"), [1, 20]], ["filled", 0],
            ["counterHoles", key(ALICE, "mention")],
            ["fill", key(ALICE, "mention"), [1, 20]],
            ["wait", MENTIONS, 3],
            ["member", key(ALICE, "mention"), 5, true],
            ["release", "raced"],
            ["filled", 1],
            ["counterHoles", key(ALICE, "mention")], ["stats", key(ALICE, "mention")],
            ["requests", [MENTIONS]]
        ]
    }));
    let request = page_request(0xf107e790, 0, input_user(500), vec![], 1, 21, 0);
    assert_eq!(
        Value::Array(result),
        json!([
            [[1, 20]],
            [],
            [1, 1, 15, true],
            requests(
                MENTIONS,
                &[request.clone(), request.clone(), request.clone(), request]
            )
        ])
    );
}

#[test]
fn a_fill_under_a_queued_read_all_stores_nothing() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {MENTIONS: [ok(messages(&[mention(15)]))]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 1),
            ["readAll", "mention", ALICE, null, 20],
            ["fill", key(ALICE, "mention"), [1, 20]], ["filled", 0],
            ["counterHoles", key(ALICE, "mention")], ["messages", ALICE]
        ]
    }));
    assert_eq!(Value::Array(result), json!([[[1, 20]], []]));
}

#[test]
fn a_channel_page_ahead_of_the_stored_state_is_forgotten_by_the_next_update() {
    let result = run(json!({
        "seed": seed(json!([["megagroup", CHANNEL, {"pts": 50}]])),
        "replies": {MENTIONS: [ok(channel_messages(60, 1, &[mention_post(15)]))]},
        "actions": [
            hole_key(key(CHANNEL, "mention"), 20, 1),
            ["fill", key(CHANNEL, "mention"), [1, 20]], ["filled", 0],
            ["stats", key(CHANNEL, "mention")],
            ["push", updates(&[new_channel_message(mention_post(25), 51)])],
            ["waitChannelState", CHANNEL, 51],
            ["stats", key(CHANNEL, "mention")],
            ["requests", [MENTIONS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [1, 1, 15, true],
            [2, 0, null, false],
            requests(
                MENTIONS,
                &[page_request(
                    0xf107e790,
                    0,
                    input_channel(300),
                    vec![],
                    1,
                    21,
                    0
                )]
            )
        ])
    );
}

#[test]
fn a_queued_read_all_is_sent_once_and_its_acknowledgement_confirms_the_key() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {READ_MENTIONS: [ok(affected(101, 1, 0))]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 3),
            ["readAll", "mention", ALICE, null, 20],
            ["readAllLoop", "mention"],
            ["waitReadAlls", "mention", ALICE, 0],
            ["quiet"],
            ["stats", key(ALICE, "mention")], ["waitState", 101],
            ["requests", [READ_MENTIONS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [3, 0, null, true],
            requests(
                READ_MENTIONS,
                &[read_request(0x36e5bf4d, 0, input_user(500), vec![])]
            )
        ])
    );
}

#[test]
fn a_topic_read_all_with_more_left_is_sent_again_and_moves_the_channel_pts() {
    let result = run(json!({
        "seed": seed(json!([forum()])),
        "replies": {
            READ_REACTIONS: [gated(affected(51, 1, 7), "more"), ok(affected(52, 1, 0))],
            READ_VOTES: [ok(affected(52, 0, 0))]
        },
        "actions": [
            ["readAll", "reaction", CHANNEL, 3, 20],
            ["readAllLoop", "reaction"],
            ["wait", READ_REACTIONS, 1],
            ["readAlls", "reaction", CHANNEL],
            ["release", "more"],
            ["waitReadAlls", "reaction", CHANNEL, 0],
            ["waitChannelState", CHANNEL, 52],
            ["readAll", "pollVote", CHANNEL, 3, 20],
            ["readAllLoop", "pollVote"],
            ["waitReadAlls", "pollVote", CHANNEL, 0],
            ["requests", [READ_REACTIONS, READ_VOTES]]
        ]
    }));
    let reaction = read_request(0x9ec44f93, 1, input_channel(300), w(&[3]));
    assert_eq!(
        Value::Array(result),
        json!([
            [[3, 20]],
            {
                READ_REACTIONS: [reaction.clone(), reaction],
                READ_VOTES: [read_request(0x1720b4d8, 1, input_channel(300), w(&[3]))]
            }
        ])
    );
}

#[test]
fn monoforum_read_alls_name_the_saved_peer_and_mentions_there_are_not_sent() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {READ_REACTIONS: [ok(affected(50, 0, 0))]},
        "actions": [
            ["monoforum", MONO, 50],
            ["readAll", "mention", MONO, 500, 20],
            ["readAllLoop", "mention"],
            ["waitReadAlls", "mention", MONO, 0],
            ["readAll", "reaction", MONO, 500, 20],
            ["readAllLoop", "reaction"],
            ["waitReadAlls", "reaction", MONO, 0],
            ["readAll", "pollVote", GHOST, null, 20],
            ["readAllLoop", "pollVote"],
            ["waitReadAlls", "pollVote", GHOST, 0],
            ["requests", [READ_MENTIONS, READ_REACTIONS, READ_VOTES]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([{
            READ_MENTIONS: [],
            READ_REACTIONS: [read_request(0x9ec44f93, 2, input_channel(301), input_user(500))],
            READ_VOTES: []
        }])
    );
}

#[test]
fn a_refused_read_all_is_dropped_unconfirmed_and_a_transient_one_is_sent_again() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {READ_MENTIONS: [
            error(500, "INTERNAL"),
            error(400, "PEER_ID_INVALID")
        ]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 3),
            ["readAll", "mention", ALICE, null, 20],
            ["readAllLoop", "mention"],
            ["waitReadAlls", "mention", ALICE, 0],
            ["quiet"],
            ["stats", key(ALICE, "mention")],
            ["requests", [READ_MENTIONS]]
        ]
    }));
    let request = read_request(0x36e5bf4d, 0, input_user(500), vec![]);
    assert_eq!(
        Value::Array(result),
        json!([
            [3, 0, null, false],
            requests(READ_MENTIONS, &[request.clone(), request])
        ])
    );
}

#[test]
fn a_halved_batch_with_a_transient_half_is_asked_again_whole() {
    let alice = peer_dialogs(&[dialog(peer_user(500), 10, [1, 0, 0], None)], &[]);
    let both = peer_dialogs(
        &[
            dialog(peer_user(500), 10, [1, 0, 0], None),
            dialog(peer_user(501), 11, [2, 0, 0], None),
        ],
        &[],
    );
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {PEER_DIALOGS: [error(400, "PEER_ID_INVALID"), ok(alice), error(500, "INTERNAL"), ok(both)]},
        "actions": [
            ["counters", 1, [key(ALICE, "mention"), key(BOB, "mention")]],
            ["waitStats", key(BOB, "mention"), [2, 0, null, true]],
            ["stats", key(ALICE, "mention")], ["requests", [PEER_DIALOGS]]
        ]
    }));
    let whole = get_peer_dialogs(&[input_user(500), input_user(501)]);
    assert_eq!(
        Value::Array(result),
        json!([
            [1, 0, null, true],
            requests(
                PEER_DIALOGS,
                &[
                    whole.clone(),
                    get_peer_dialogs(&[input_user(500)]),
                    get_peer_dialogs(&[input_user(501)]),
                    whole
                ]
            )
        ])
    );
}

#[test]
fn a_channel_dialog_and_counts_differing_from_a_confirmed_key_are_taken_from_the_answer() {
    let result = run(json!({
        "seed": seed(json!([["megagroup", CHANNEL, {"pts": 50}], forum_mirror()])),
        "replies": {
            PEER_DIALOGS: [ok(peer_dialogs(
                &[dialog(peer_channel(300), 15, [2, 0, 0], Some(50))],
                &[mention_post(14), mention_post(15)]
            ))],
            TOPICS: [ok(forum_topics(&[topic(3, 15, [4, 0, 0])], &[], 50))]
        },
        "actions": [
            ["resetKey", key(CHANNEL, "mention"), 10, 5, true, []],
            ["counters", 1, [key(CHANNEL, "mention")]],
            ["waitStats", key(CHANNEL, "mention"), [2, 1, 15, true]],
            ["messages", CHANNEL],
            ["resetKey", thread_key([2, 303], 3, "mention"), 10, 9, true, []],
            ["counters", 2, [thread_key([2, 303], 3, "mention")]],
            ["waitStats", thread_key([2, 303], 3, "mention"), [4, 0, null, true]]
        ]
    }));
    assert_eq!(Value::Array(result), json!([[[15, "c", T + 15, 68, 0]]]));
}

fn forum_mirror() -> Value {
    json!(["megagroup", [2, 303], {"forum": true, "pts": 50}])
}

#[test]
fn a_topic_reaction_fill_names_the_topic_and_a_read_all_with_nothing_stored_is_not_sent() {
    let result = run(json!({
        "seed": seed(json!([forum()])),
        "replies": {REACTIONS: [ok(not_modified())]},
        "actions": [
            hole_key(thread_key(CHANNEL, 3, "reaction"), 20, 2),
            ["fill", thread_key(CHANNEL, 3, "reaction"), [1, 20]], ["filled", 0],
            hole_key(key(ALICE, "mention"), 20, 3),
            ["showReadAll", key(ALICE, "mention"), 7],
            ["quiet"],
            ["stats", key(ALICE, "mention")],
            ["requests", [REACTIONS, READ_MENTIONS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [3, 0, null, false],
            {
                REACTIONS: [page_request(0xbd7f90ac, 1, input_channel(300), w(&[3]), 1, 21, 0)],
                READ_MENTIONS: []
            }
        ])
    );
}

#[test]
fn the_old_jump_fill_retries_transient_errors_and_stops_at_a_refusal() {
    let result = run(json!({
        "seed": seed(json!([])),
        "replies": {MENTIONS: [error(500, "INTERNAL"), ok(messages(&[mention(15)])), error(400, "PEER_ID_INVALID")]},
        "actions": [
            hole_key(key(ALICE, "mention"), 20, 1),
            ["oldFill", key(ALICE, "mention")],
            ["stats", key(ALICE, "mention")],
            hole_key(key(BOB, "mention"), 20, 1),
            ["oldFill", key(BOB, "mention")],
            ["counterHoles", key(BOB, "mention")],
            ["requests", [MENTIONS]]
        ]
    }));
    let alice = page_request(0xf107e790, 0, input_user(500), vec![], 1, 21, 0);
    let bob = page_request(0xf107e790, 0, input_user(501), vec![], 1, 21, 0);
    assert_eq!(
        Value::Array(result),
        json!([
            [1, 1, 15, true],
            [[1, 20]],
            requests(MENTIONS, &[alice.clone(), alice, bob])
        ])
    );
}
