use serde_json::{json, Value};

const DIALOGS: &str = "messages.getPeerDialogs";
const TOPICS: &str = "messages.getForumTopicsByID";
const FIRST: i64 = 5;
const SECOND: i64 = 6;
const STRANGER: i64 = 999;
const FORUM: i64 = (2_i64 << 32) | 300;
const PLAIN_GROUP: i64 = (2_i64 << 32) | 400;
const DATE: u32 = 1_700_000_000;

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "replies": replies, "methods": [DIALOGS, TOPICS]})];
    let actual = crate::common::batch("linked-viewing_counters", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    actual["requests"].clone()
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn text(value: &str) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bcbbfc]), long(id & 0xffff_ffff), long(77)].concat()
}

fn dialogs_request(peers: &[i64]) -> Vec<u8> {
    let items: Vec<_> = peers
        .iter()
        .map(|id| [words(&[0xfcaafeb7]), input_user(*id)].concat())
        .collect();
    [words(&[0xe470bcfd]), vector(&items)].concat()
}

fn topics_request(topics: &[u32]) -> Vec<u8> {
    let mut list = vec![0x1cb5c415, topics.len() as u32];
    list.extend_from_slice(topics);
    [words(&[0xaf0a4a08]), input_channel(FORUM), words(&list)].concat()
}

fn dialog(user: i64, top: u32, counts: [u32; 3]) -> Vec<u8> {
    [
        words(&[0xfc89f7f3, 0, 0x59511722]),
        long(user),
        words(&[top, 0, 0, 0, counts[0], counts[1], counts[2]]),
        words(&[0x99622c0c, 0]),
    ]
    .concat()
}

fn dialogs(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0xa749f3e5, 0]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0xa56c2a3e, 100, 5, DATE, 10, 0]),
    ]
    .concat()
}

fn forum_topics(topic: u32, top: u32, counts: [u32; 3]) -> Vec<u8> {
    let channel = long(FORUM & 0xffff_ffff);
    let entry = [
        words(&[0xfcdad815, 0, topic, DATE, 0xa2a5371e]),
        channel,
        text("topic"),
        words(&[0, top, 0, 0, 0, counts[0], counts[1], counts[2]]),
        words(&[0x59511722]),
        long(FIRST),
        words(&[0x99622c0c, 0]),
    ]
    .concat();
    [
        words(&[0xa9ce6e95, 0, 1]),
        vector(&[entry]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[60]),
    ]
    .concat()
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn peers(users: &[i64]) -> (Value, Value) {
    done(json!({"op":"peers","users":users,"forums":[FORUM],"groups":[PLAIN_GROUP]}))
}

fn key(peer: i64, kind: &str) -> Value {
    json!([peer, null, kind])
}

fn topic_key(peer: i64, topic: i64, kind: &str) -> Value {
    json!([peer, topic, kind])
}

fn show(context: i64, keys: Value) -> (Value, Value) {
    done(json!({"op":"show","context":context,"keys":keys}))
}

fn requested(method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"await","method":method,"count":count}),
        json!(true),
    )
}

fn after(seconds: f64, method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"idle","method":method,"seconds":seconds}),
        json!(count),
    )
}

fn settled(keys: Value, stats: Value) -> (Value, Value) {
    (json!({"op":"awaitStats","keys":keys,"stats":stats}), stats)
}

fn stats(keys: Value, stats: Value) -> (Value, Value) {
    (json!({"op":"stats","keys":keys}), stats)
}

fn unconfirm(keys: Value) -> (Value, Value) {
    done(json!({"op":"unconfirm","keys":keys}))
}

fn waited(least: f64, most: f64) -> (Value, Value) {
    (
        json!({"op":"waited","least":least,"most":most}),
        json!("in range"),
    )
}

#[test]
fn keys_that_appear_together_are_asked_once_and_written_from_the_answer() {
    let shown = || {
        json!([
            key(SECOND, "reaction"),
            key(FIRST, "mention"),
            key(FIRST, "poll")
        ])
    };
    let answer = dialogs(&[dialog(FIRST, 20, [3, 0, 0]), dialog(SECOND, 30, [0, 2, 0])]);
    let requests = run(
        json!({DIALOGS: [answer]}),
        vec![
            peers(&[FIRST, SECOND]),
            show(1, shown()),
            show(2, json!([key(FIRST, "mention")])),
            requested(DIALOGS, 1),
            settled(shown(), json!([[2, true], [3, true], [0, true]])),
            show(3, shown()),
            show(1, json!([])),
            after(0.8, DIALOGS, 1),
        ],
    );
    assert_eq!(
        requests[DIALOGS],
        json!([dialogs_request(&[FIRST, SECOND])])
    );
}

#[test]
fn a_hundred_and_one_chats_go_in_two_requests() {
    let users: Vec<i64> = (101..=201).collect();
    let shown: Vec<Value> = users.iter().rev().map(|id| key(*id, "mention")).collect();
    let requests = run(
        json!({}),
        vec![
            peers(&users),
            show(1, json!(shown)),
            requested(DIALOGS, 2),
            after(0.6, DIALOGS, 2),
        ],
    );
    assert_eq!(
        requests[DIALOGS],
        json!([
            dialogs_request(&users[..100]),
            dialogs_request(&users[100..])
        ])
    );
}

#[test]
fn forum_topics_are_answered_before_any_chat_is_asked() {
    let shown = || json!([topic_key(FORUM, 3, "mention"), key(FIRST, "mention")]);
    let requests = run(
        json!({}),
        vec![
            peers(&[FIRST]),
            show(1, shown()),
            requested(TOPICS, 1),
            after(0.8, DIALOGS, 0),
        ],
    );
    assert_eq!(requests[TOPICS], json!([topics_request(&[3])]));

    let requests = run(
        json!({
            TOPICS: [forum_topics(3, 15, [4, 0, 0])],
            DIALOGS: [dialogs(&[dialog(FIRST, 20, [1, 0, 0])])]
        }),
        vec![
            peers(&[FIRST]),
            show(1, shown()),
            settled(shown(), json!([[4, true], [1, true]])),
        ],
    );
    assert_eq!(requests[TOPICS], json!([topics_request(&[3])]));
    assert_eq!(requests[DIALOGS], json!([dialogs_request(&[FIRST])]));
}

#[test]
fn a_definite_error_halves_the_batch_and_ends_the_failing_chat_until_it_reappears() {
    let shown = || json!([key(FIRST, "mention"), key(SECOND, "mention")]);
    let requests = run(
        json!({DIALOGS: [
            "PEER_ID_INVALID",
            dialogs(&[dialog(FIRST, 20, [3, 0, 0])]),
            "PEER_ID_INVALID"
        ]}),
        vec![
            peers(&[FIRST, SECOND]),
            show(1, shown()),
            requested(DIALOGS, 3),
            settled(shown(), json!([[3, true], null])),
            unconfirm(json!([key(SECOND, "mention")])),
            after(1.8, DIALOGS, 3),
            show(1, json!([key(FIRST, "mention")])),
            show(1, shown()),
            requested(DIALOGS, 4),
            after(0.6, DIALOGS, 4),
        ],
    );
    assert_eq!(
        requests[DIALOGS],
        json!([
            dialogs_request(&[FIRST, SECOND]),
            dialogs_request(&[FIRST]),
            dialogs_request(&[SECOND]),
            dialogs_request(&[SECOND]),
        ])
    );
}

#[test]
fn chats_and_topics_that_cannot_be_addressed_are_not_asked_again() {
    let shown = || {
        json!([
            key(STRANGER, "mention"),
            topic_key(PLAIN_GROUP, 3, "mention")
        ])
    };
    let requests = run(
        json!({}),
        vec![
            peers(&[FIRST]),
            show(1, shown()),
            after(0.8, DIALOGS, 0),
            after(0.0, TOPICS, 0),
            unconfirm(shown()),
            after(1.8, DIALOGS, 0),
            after(0.0, TOPICS, 0),
        ],
    );
    assert_eq!(requests, json!({DIALOGS: [], TOPICS: []}));
}

#[test]
fn a_split_that_includes_an_unknown_chat_retries_the_known_one_alone() {
    let shown = || json!([key(STRANGER, "mention"), key(FIRST, "mention")]);
    let requests = run(
        json!({DIALOGS: ["PEER_ID_INVALID", "PEER_ID_INVALID"]}),
        vec![
            peers(&[FIRST]),
            show(1, shown()),
            requested(DIALOGS, 2),
            after(0.8, DIALOGS, 2),
            stats(shown(), json!([null, null])),
        ],
    );
    assert_eq!(
        requests[DIALOGS],
        json!([dialogs_request(&[FIRST]), dialogs_request(&[FIRST])])
    );
}

#[test]
fn an_unconfirmed_key_is_asked_again_with_a_growing_delay_that_starts_over() {
    let shown = || json!([key(FIRST, "mention")]);
    let answer = || dialogs(&[dialog(FIRST, 20, [3, 0, 0])]);
    let confirmed = || settled(shown(), json!([[3, true]]));
    let requests = run(
        json!({DIALOGS: [answer(), answer(), answer(), answer()]}),
        vec![
            peers(&[FIRST]),
            show(1, shown()),
            confirmed(),
            unconfirm(shown()),
            requested(DIALOGS, 2),
            waited(0.9, 6.0),
            confirmed(),
            unconfirm(shown()),
            requested(DIALOGS, 3),
            waited(1.9, 7.0),
            confirmed(),
            after(30.5, DIALOGS, 3),
            unconfirm(shown()),
            requested(DIALOGS, 4),
            waited(0.9, 3.5),
            confirmed(),
        ],
    );
    assert_eq!(requests[DIALOGS].as_array().unwrap().len(), 4);
}

#[test]
fn a_key_that_leaves_before_the_batch_is_sent_is_left_out_of_it() {
    let requests = run(
        json!({}),
        vec![
            peers(&[FIRST, SECOND]),
            show(1, json!([key(FIRST, "mention"), key(SECOND, "mention")])),
            show(1, json!([key(FIRST, "mention")])),
            requested(DIALOGS, 1),
            after(0.8, DIALOGS, 1),
        ],
    );
    assert_eq!(requests[DIALOGS], json!([dialogs_request(&[FIRST])]));
}

#[test]
fn leaving_the_screen_cancels_what_was_waiting_to_be_asked() {
    let shown = || json!([key(FIRST, "mention")]);
    let answer = dialogs(&[dialog(FIRST, 20, [3, 0, 0])]);
    run(
        json!({DIALOGS: [answer]}),
        vec![
            peers(&[FIRST, SECOND]),
            show(1, json!([key(SECOND, "mention")])),
            show(1, json!([])),
            after(0.8, DIALOGS, 0),
            show(1, shown()),
            settled(shown(), json!([[3, true]])),
            unconfirm(shown()),
            after(0.3, DIALOGS, 1),
            show(1, json!([])),
            after(1.5, DIALOGS, 1),
            show(1, shown()),
            requested(DIALOGS, 2),
            unconfirm(shown()),
            after(1.8, DIALOGS, 2),
            done(json!({"op":"drop"})),
            after(0.3, DIALOGS, 2),
        ],
    );
}

#[test]
fn dropping_the_registry_cancels_waiting_and_repeating_requests() {
    let shown = || json!([key(FIRST, "mention")]);
    let answer = dialogs(&[dialog(FIRST, 20, [3, 0, 0])]);
    run(
        json!({DIALOGS: [answer]}),
        vec![
            peers(&[FIRST, SECOND]),
            show(1, shown()),
            settled(shown(), json!([[3, true]])),
            unconfirm(shown()),
            after(0.3, DIALOGS, 1),
            show(2, json!([key(SECOND, "mention")])),
            done(json!({"op":"drop"})),
            after(1.8, DIALOGS, 1),
        ],
    );
}

#[test]
fn keys_that_keep_arriving_are_still_asked_within_a_second() {
    let users: Vec<i64> = (101..=112).collect();
    let shown: Vec<Value> = users.iter().map(|id| key(*id, "mention")).collect();
    run(
        json!({}),
        vec![
            peers(&users),
            (
                json!({"op":"stream","context":1,"method":DIALOGS,"keys":shown}),
                json!(true),
            ),
        ],
    );
}

#[test]
fn only_the_lean_paths_take_visible_keys_away_from_the_registry() {
    let route = |variant: &str| json!({"op":"route","variant":variant,"context":4,"keys":[key(SECOND, "mention"), key(FIRST, "poll")]});
    let registry = || json!([[4, [FIRST, SECOND]]]);
    run(
        json!({}),
        vec![
            (route("none"), registry()),
            (route("old"), registry()),
            (route("core"), json!([])),
            (route("one"), json!([])),
        ],
    );
}
