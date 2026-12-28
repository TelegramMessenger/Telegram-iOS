use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn run(mut input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut actions = vec![json!(["reset"]), json!(["idle"])];
    actions.extend(input["actions"].as_array().unwrap().clone());
    input["actions"] = Value::Array(actions);
    let mut replies = input["replies"]["updates.getDifference"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    replies.insert(0, ok(w(&[0x5d75a138, T, 10])));
    input["replies"]["updates.getDifference"] = Value::Array(replies);
    crate::common::batch("linked-core_exec_reads", &[input])[0]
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
const MAX: u32 = 2147483647;
const READ: &str = "messages.readHistory";
const CHANNEL_READ: &str = "channels.readHistory";
const SECRET_READ: &str = "messages.readEncryptedHistory";
const UNREAD: &str = "messages.markDialogUnread";
const DISCUSSION: &str = "messages.readDiscussion";
const SAVED: &str = "messages.readSavedHistory";
const HISTORY: &str = "messages.getHistory";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const ALICE: [i64; 2] = [0, 500];
const GHOST: [i64; 2] = [0, 502];
const CHANNEL: [i64; 2] = [2, 300];
const LEFT: [i64; 2] = [2, 301];
const MONO: [i64; 2] = [2, 302];
const SECRET: [i64; 2] = [3, 40];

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
fn input_channel_peer(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x27bcbbfc, a, b, 1, 0])
}
fn affected(pts: u32, count: u32) -> Vec<u8> {
    w(&[0x84d19185, pts, count])
}
fn yes() -> Vec<u8> {
    w(&[0x997275b5])
}
fn read_history(peer: Vec<u8>, max: u32) -> Vec<u8> {
    join(&[w(&[0x0e306d3a]), peer, w(&[max])])
}
fn channel_read_history(id: i64, max: u32) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xcc104937, 0xf35aec28, a, b, 1, 0, max])
}
fn mark_unread(peer: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0x8c5006f8, 1, 0xfcaafeb7]), peer])
}
fn read_encrypted(date: u32) -> Vec<u8> {
    w(&[0x7f4b690a, 0xf141b5e1, 40, 77, 0, date])
}
fn read_discussion(peer: Vec<u8>, thread: u32, max: u32) -> Vec<u8> {
    join(&[w(&[0xf731a9f4]), peer, w(&[thread, max])])
}
fn read_saved(parent: Vec<u8>, peer: Vec<u8>, max: u32) -> Vec<u8> {
    join(&[w(&[0xba4a3b5b]), parent, peer, w(&[max])])
}
fn top_request(peer: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0x4423e6c5]), peer, w(&[MAX, MAX, 0, 1, MAX, 1, 0, 0])])
}
fn dialogs_request(peer: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7]), peer])
}
fn message(id: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(500),
        peer_user(500),
        w(&[T + id]),
        text("m"),
    ])
}
fn history(messages: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn dialog(peer: Vec<u8>, flags: u32, values: [u32; 4], draft: Option<(&str, u32)>) -> Vec<u8> {
    let flags = flags | if draft.is_some() { 1 << 1 } else { 0 };
    let mut bytes = join(&[
        w(&[0xfc89f7f3, flags]),
        peer,
        w(&[
            values[0], values[1], values[2], values[3], 0, 0, 0, 0x99622c0c, 0,
        ]),
    ]);
    if let Some((body, date)) = draft {
        bytes.extend(join(&[w(&[0x9cb1d4fa, 0]), text(body), w(&[date])]));
    }
    bytes
}
fn folder_dialog() -> Vec<u8> {
    join(&[
        w(&[0x71bd134c, 0, 0xff544e65, 0, 1]),
        text("a"),
        peer_user(500),
        w(&[0, 0, 0, 0, 0]),
    ])
}
fn community_dialog(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xf78a0973, 0, a, b, 0x99622c0c, 0])
}
fn peer_dialogs(dialogs: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[0xa56c2a3e, 100, 5, T, 10, 0]),
    ])
}
fn chat(peer: [i64; 2], read_in: u32, count: u32) -> Vec<Value> {
    vec![
        json!(["message", peer, 10]),
        json!(["message", peer, 20]),
        json!(["closeHistory", peer, [1, 100]]),
        json!(["readState", peer, [read_in, 0, 20, count]]),
    ]
}
fn seed(items: Vec<Vec<Value>>) -> Value {
    let mut seed = vec![
        json!(["state", [100, 5, T, 10]]),
        json!(["user", ALICE]),
        json!(["megagroup", CHANNEL, {"pts": 50}]),
    ];
    seed.extend(items.concat());
    Value::Array(seed)
}
fn requests(pairs: &[(&str, Vec<Vec<u8>>)]) -> Value {
    let mut result = serde_json::Map::new();
    for (method, payloads) in pairs {
        result.insert(method.to_string(), json!(payloads));
    }
    Value::Object(result)
}
fn state_of(read_in: u32, read_out: u32, known: u32, count: u32, unread: bool) -> Value {
    json!([[0, read_in, read_out, known, count, unread]])
}

#[test]
fn a_local_read_is_pushed_and_settled_and_its_pts_is_applied() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {READ: [ok(affected(101, 1))]},
        "actions": [
            ["readUpTo", ALICE, 20], ["sync", ALICE], ["readFeeders"],
            ["waitSync", ALICE, "none"], ["waitState", 101],
            ["readState", ALICE], ["requests", [READ, UNREAD]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            "push",
            state_of(20, 0, 20, 0, false),
            requests(&[
                (READ, vec![read_history(input_user(500), 20)]),
                (UNREAD, vec![])
            ])
        ])
    );
}

#[test]
fn an_unread_mark_is_pushed_after_the_read_and_a_channel_uses_its_own_read() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 20, 0), vec![
            json!(["message", CHANNEL, 10]),
            json!(["message", CHANNEL, 20]),
            json!(["closeHistory", CHANNEL, [1, 100]]),
            json!(["readState", CHANNEL, [10, 0, 20, 1]])
        ]]),
        "replies": {READ: [ok(affected(100, 0))], UNREAD: [ok(yes())], CHANNEL_READ: [ok(yes())]},
        "actions": [
            ["markUnread", ALICE, true], ["readFeeders"],
            ["waitSync", ALICE, "none"],
            ["readUpTo", CHANNEL, 20],
            ["waitSync", CHANNEL, "none"],
            ["readState", ALICE], ["requests", [READ, UNREAD, CHANNEL_READ]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(20, 0, 20, 0, true),
            requests(&[
                (READ, vec![read_history(input_user(500), 20)]),
                (UNREAD, vec![mark_unread(input_user(500))]),
                (CHANNEL_READ, vec![channel_read_history(300, 20)])
            ])
        ])
    );
}

#[test]
fn a_secret_chat_pushes_its_read_date_and_a_zero_date_sends_nothing() {
    let result = run(json!({
        "seed": seed(vec![]),
        "replies": {SECRET_READ: [ok(yes())]},
        "actions": [
            ["secretChat", SECRET, ALICE, 1500],
            ["readFeeders"],
            ["markUnread", SECRET, true],
            ["waitSync", SECRET, "none"],
            ["requests", [SECRET_READ]],
            ["readSecret", SECRET, 1500],
            ["waitSync", SECRET, "none"],
            ["requests", [SECRET_READ, UNREAD]],
            ["validate", SECRET],
            ["waitSync", SECRET, "none"],
            ["requests", [HISTORY, PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            requests(&[(SECRET_READ, vec![])]),
            requests(&[(SECRET_READ, vec![read_encrypted(1500)]), (UNREAD, vec![])]),
            requests(&[(HISTORY, vec![]), (PEER_DIALOGS, vec![])])
        ])
    );
}

#[test]
fn a_refused_push_is_settled_and_a_transient_one_is_sent_again() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {READ: [error(500, "INTERNAL"), error(400, "PEER_ID_INVALID")]},
        "actions": [
            ["readUpTo", ALICE, 20], ["readFeeders"],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["requests", [READ]]
        ]
    }));
    let request = read_history(input_user(500), 20);
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(20, 0, 20, 0, false),
            requests(&[(READ, vec![request.clone(), request])])
        ])
    );
}

#[test]
fn a_read_newer_than_the_push_in_flight_is_pushed_next() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {
            READ: [gated(affected(100, 0), "first"), ok(affected(100, 0))],
            HISTORY: [ok(history(&[]))]
        },
        "actions": [
            ["readUpTo", ALICE, 20], ["readFeeders"],
            ["wait", READ, 1],
            ["seed", ["message", ALICE, 30]],
            ["readUpTo", ALICE, 30], ["sync", ALICE],
            ["release", "first"],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["requests", [READ, HISTORY]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            "push then sync",
            state_of(30, 0, 20, 0, false),
            requests(&[
                (
                    READ,
                    vec![
                        read_history(input_user(500), 20),
                        read_history(input_user(500), 30)
                    ]
                ),
                (HISTORY, vec![top_request(input_user(500))])
            ])
        ])
    );
}

#[test]
fn a_push_queued_over_a_validation_is_validated_once_it_commits() {
    let answer = peer_dialogs(&[dialog(peer_user(500), 0, [30, 20, 15, 2], None)]);
    let result = run(json!({
        "seed": seed(vec![vec![
            json!(["message", ALICE, 10]),
            json!(["message", ALICE, 20]),
            json!(["readState", ALICE, [10, 0, 20, 1]])
        ]]),
        "replies": {
            READ: [ok(affected(100, 0))],
            HISTORY: [ok(history(&[message(30)]))],
            PEER_DIALOGS: [ok(answer)]
        },
        "actions": [
            ["readUpTo", ALICE, 20], ["sync", ALICE], ["readFeeders"],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["requests", [READ, HISTORY, PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            "push then sync",
            state_of(20, 15, 30, 2, false),
            requests(&[
                (READ, vec![read_history(input_user(500), 20)]),
                (HISTORY, vec![top_request(input_user(500))]),
                (PEER_DIALOGS, vec![dialogs_request(input_user(500))])
            ])
        ])
    );
}

#[test]
fn a_validation_stores_the_server_state_over_the_outgoing_mark_and_applies_its_draft() {
    let first = peer_dialogs(&[dialog(
        peer_user(500),
        1 << 3,
        [30, 25, 3, 4],
        Some(("hello", T + 40)),
    )]);
    let result = run(json!({
        "seed": seed(vec![vec![
            json!(["message", ALICE, 10]),
            json!(["readState", ALICE, [10, 18, 20, 1]])
        ]]),
        "replies": {
            HISTORY: [error(500, "INTERNAL"), ok(history(&[message(30)]))],
            PEER_DIALOGS: [ok(first)]
        },
        "actions": [
            ["validate", ALICE], ["readFeeders"],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["draft", ALICE], ["requests", [HISTORY, PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(25, 18, 30, 4, true),
            ["hello", T + 40],
            requests(&[
                (
                    HISTORY,
                    vec![top_request(input_user(500)), top_request(input_user(500))]
                ),
                (PEER_DIALOGS, vec![dialogs_request(input_user(500))])
            ])
        ])
    );
}

#[test]
fn a_validation_answer_leaving_the_chat_out_is_asked_again_and_a_local_mark_ahead_is_kept() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 20, 0)]),
        "replies": {
            HISTORY: [ok(history(&[message(20)])), ok(history(&[message(20)])), ok(history(&[message(20)]))],
            PEER_DIALOGS: [
                ok(peer_dialogs(&[])),
                ok(peer_dialogs(&[folder_dialog()])),
                ok(peer_dialogs(&[dialog(peer_user(500), 0, [20, 10, 8, 2], None)]))
            ],
            READ: [ok(affected(100, 0))]
        },
        "actions": [
            ["validate", ALICE], ["readFeeders"],
            ["wait", READ, 1],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["requests", [PEER_DIALOGS, READ]]
        ]
    }));
    let request = dialogs_request(input_user(500));
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(20, 0, 20, 0, false),
            requests(&[
                (
                    PEER_DIALOGS,
                    vec![request.clone(), request.clone(), request]
                ),
                (READ, vec![read_history(input_user(500), 20)])
            ])
        ])
    );
}

#[test]
fn chats_without_a_dialog_or_a_read_state_have_nothing_to_validate() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1), vec![
            json!(["channel", LEFT, {"pts": 5, "left": true, "unlisted": true}]),
            json!(["readState", LEFT, [4, 0, 4, 0]])
        ]]),
        "replies": {
            HISTORY: [ok(history(&[])), ok(history(&[message(20)]))],
            PEER_DIALOGS: [ok(peer_dialogs(&[community_dialog(300)]))]
        },
        "actions": [
            ["readFeeders"],
            ["validate", ALICE], ["waitSync", ALICE, "none"],
            ["validate", CHANNEL], ["waitSync", CHANNEL, "none"],
            ["validate", LEFT], ["waitSync", LEFT, "none"],
            ["readState", ALICE], ["readState", LEFT],
            ["requests", [HISTORY, PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(10, 0, 20, 1, false),
            state_of(4, 0, 4, 0, false),
            requests(&[
                (
                    HISTORY,
                    vec![
                        top_request(input_user(500)),
                        top_request(input_channel_peer(300))
                    ]
                ),
                (PEER_DIALOGS, vec![dialogs_request(input_channel_peer(300))])
            ])
        ])
    );
}

#[test]
fn a_push_for_a_left_channel_or_an_unstored_chat_sends_nothing() {
    let result = run(json!({
        "seed": seed(vec![vec![
            json!(["channel", LEFT, {"pts": 5, "left": true, "unlisted": true}]),
            json!(["message", LEFT, 10]),
            json!(["closeHistory", LEFT, [1, 100]]),
            json!(["readState", LEFT, [4, 0, 10, 1]]),
            json!(["message", GHOST, 10]),
            json!(["closeHistory", GHOST, [1, 100]]),
            json!(["readState", GHOST, [4, 0, 10, 1]])
        ]]),
        "actions": [
            ["readUpTo", LEFT, 10], ["readUpTo", GHOST, 10],
            ["sync", LEFT], ["sync", GHOST],
            ["readFeeders"],
            ["waitSync", LEFT, "none"], ["waitSync", GHOST, "none"],
            ["requests", [CHANNEL_READ, READ]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            "push",
            "push",
            requests(&[(CHANNEL_READ, vec![]), (READ, vec![])])
        ])
    );
}

#[test]
fn a_validation_answered_after_an_account_reset_writes_nothing_and_is_asked_again() {
    let empty = join(&[
        w(&[0x2dfdd993, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let stale = peer_dialogs(&[dialog(peer_user(500), 0, [30, 20, 15, 7], None)]);
    let fresh = peer_dialogs(&[dialog(peer_user(500), 0, [30, 30, 16, 1], None)]);
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {
            "updates.getDifference": [ok(w(&[0x4afe8f6d, 500])), ok(w(&[0x5d75a138, T + 5, 12]))],
            "messages.getDialogs": [ok(empty)],
            "messages.getPinnedDialogs": [ok(peer_dialogs(&[]))],
            HISTORY: [ok(history(&[message(30)])), ok(history(&[message(30)]))],
            PEER_DIALOGS: [gated(stale, "stale"), ok(fresh)]
        },
        "actions": [
            ["validate", ALICE], ["readFeeders"],
            ["wait", PEER_DIALOGS, 1],
            ["push", w(&[0xe317af7e])],
            ["waitState", 500],
            ["release", "stale"],
            ["wait", PEER_DIALOGS, 2],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([state_of(30, 16, 30, 1, false)])
    );
}

fn queued(peer: [i64; 2], thread: i64, max: u32) -> Value {
    json!([(peer[0] << 32) | peer[1], thread, max])
}

#[test]
fn thread_reads_are_pushed_and_removed_once_answered() {
    let result = run(json!({
        "seed": seed(vec![]),
        "replies": {
            DISCUSSION: [error(500, "INTERNAL"), ok(yes()), ok(yes())],
            SAVED: [ok(yes())]
        },
        "actions": [
            ["monoforum", MONO],
            ["readFeeders"],
            ["readThread", CHANNEL, 7, 40],
            ["waitThreadReads", 0],
            ["readThread", MONO, 500, 41],
            ["waitThreadReads", 0],
            ["readThread", CHANNEL, 7, 40],
            ["readThread", GHOST, 7, 9],
            ["wait", DISCUSSION, 3],
            ["waitThreadReads", 0],
            ["requests", [DISCUSSION, SAVED]]
        ],
        "routes": {}
    }));
    let discussion = read_discussion(input_channel_peer(300), 7, 40);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[
            (
                DISCUSSION,
                vec![discussion.clone(), discussion.clone(), discussion]
            ),
            (
                SAVED,
                vec![read_saved(input_channel_peer(302), input_user(500), 41)]
            )
        ])])
    );
}

#[test]
fn a_higher_thread_read_queued_during_a_push_is_pushed_next() {
    let result = run(json!({
        "seed": seed(vec![]),
        "replies": {DISCUSSION: [gated(yes(), "first"), gated(yes(), "second")]},
        "actions": [
            ["readFeeders"],
            ["readThread", CHANNEL, 7, 40],
            ["wait", DISCUSSION, 1],
            ["readThread", CHANNEL, 7, 45],
            ["release", "first"],
            ["wait", DISCUSSION, 2],
            ["threadReads"],
            ["release", "second"],
            ["waitThreadReads", 0],
            ["requests", [DISCUSSION]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [queued(CHANNEL, 7, 45)],
            requests(&[(
                DISCUSSION,
                vec![
                    read_discussion(input_channel_peer(300), 7, 40),
                    read_discussion(input_channel_peer(300), 7, 45)
                ]
            )])
        ])
    );
}

const BOB: [i64; 2] = [0, 501];
const HASHLESS: [i64; 2] = [2, 303];

#[test]
fn every_kind_of_top_message_answer_decides_whether_the_dialog_is_read() {
    let slice = join(&[
        w(&[0x5f206716, 0, 1]),
        vector(&[message(20)]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let post = join(&[
        w(&[0xf901a47e, 1 << 14, 0, 20]),
        peer_channel(300),
        w(&[T + 20]),
        text("p"),
    ]);
    let channel = join(&[
        w(&[0xc776ba4e, 0, 50, 1]),
        vector(&[post]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {
            HISTORY: [ok(slice), ok(channel), ok(w(&[0x74535f21, 0]))],
            PEER_DIALOGS: [
                ok(peer_dialogs(&[dialog(peer_user(500), 0, [20, 20, 0, 0], None)])),
                ok(peer_dialogs(&[dialog(peer_channel(300), 0, [20, 12, 0, 3], None)]))
            ]
        },
        "actions": [
            ["readFeeders"],
            ["validate", ALICE], ["waitSync", ALICE, "none"],
            ["validate", CHANNEL], ["waitSync", CHANNEL, "none"],
            ["validate", ALICE], ["waitSync", ALICE, "none"],
            ["validate", GHOST], ["waitSync", GHOST, "none"],
            ["readState", ALICE], ["readState", CHANNEL], ["readState", GHOST],
            ["requests", [PEER_DIALOGS]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(20, 0, 20, 0, false),
            state_of(12, 0, 20, 3, false),
            [],
            requests(&[(
                PEER_DIALOGS,
                vec![
                    dialogs_request(input_user(500)),
                    dialogs_request(input_channel_peer(300))
                ]
            )])
        ])
    );
}

#[test]
fn a_chat_without_an_access_hash_waits_for_one_before_its_read_or_validation() {
    let result = run(json!({
        "seed": seed(vec![vec![
            json!(["megagroup", HASHLESS, {"pts": 5, "noHash": true}]),
            json!(["message", HASHLESS, 10]),
            json!(["closeHistory", HASHLESS, [1, 100]]),
            json!(["readState", HASHLESS, [4, 0, 10, 1]]),
            json!(["megagroup", [2, 304], {"pts": 5, "noHash": true}])
        ]]),
        "replies": {
            CHANNEL_READ: [ok(yes())],
            HISTORY: [ok(history(&[]))]
        },
        "actions": [
            ["readUpTo", HASHLESS, 10], ["validate", [2, 304]], ["readFeeders"], ["pause"],
            ["requests", [CHANNEL_READ, HISTORY]], ["sync", HASHLESS], ["sync", [2, 304]],
            ["seed", ["megagroup", HASHLESS, {"pts": 5}]],
            ["waitSync", HASHLESS, "none"],
            ["seed", ["megagroup", [2, 304], {"pts": 5}]],
            ["waitSync", [2, 304], "none"],
            ["requests", [CHANNEL_READ, HISTORY]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            requests(&[(CHANNEL_READ, vec![]), (HISTORY, vec![])]),
            "push",
            "validate",
            requests(&[
                (CHANNEL_READ, vec![channel_read_history(303, 10)]),
                (HISTORY, vec![top_request(input_channel_peer(304))])
            ])
        ])
    );
}

#[test]
fn a_read_of_a_chat_with_no_read_state_is_validated() {
    let result = run(json!({
        "seed": seed(vec![vec![json!(["user", BOB]), json!(["message", BOB, 10])]]),
        "replies": {HISTORY: [ok(history(&[]))]},
        "actions": [
            ["readUpTo", BOB, 10], ["sync", BOB], ["readFeeders"],
            ["waitSync", BOB, "none"],
            ["readState", BOB], ["requests", [READ, HISTORY]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            "push then sync",
            [],
            requests(&[
                (READ, vec![]),
                (HISTORY, vec![top_request(input_user(501))])
            ])
        ])
    );
}

#[test]
fn an_unread_mark_set_while_the_read_is_in_flight_is_pushed_again_with_it() {
    let result = run(json!({
        "seed": seed(vec![chat(ALICE, 10, 1)]),
        "replies": {
            READ: [gated(affected(100, 0), "first"), ok(affected(100, 0))],
            UNREAD: [ok(yes())]
        },
        "actions": [
            ["readUpTo", ALICE, 20], ["readFeeders"],
            ["wait", READ, 1],
            ["markUnread", ALICE, true],
            ["release", "first"],
            ["waitSync", ALICE, "none"],
            ["readState", ALICE], ["requests", [READ, UNREAD]]
        ]
    }));
    let request = read_history(input_user(500), 20);
    assert_eq!(
        Value::Array(result),
        json!([
            state_of(20, 0, 20, 0, true),
            requests(&[
                (READ, vec![request.clone(), request]),
                (UNREAD, vec![mark_unread(input_user(500))])
            ])
        ])
    );
}

#[test]
fn a_thread_read_without_its_sub_peer_is_dropped_and_one_removed_in_flight_stays_removed() {
    let result = run(json!({
        "seed": seed(vec![]),
        "replies": {DISCUSSION: [gated(yes(), "first")]},
        "actions": [
            ["monoforum", MONO],
            ["readFeeders"],
            ["readThread", MONO, 999, 5],
            ["waitThreadReads", 0],
            ["readThread", CHANNEL, 7, 40],
            ["wait", DISCUSSION, 1],
            ["dropThreadReads"],
            ["release", "first"],
            ["settle"],
            ["threadReads"], ["requests", [DISCUSSION, SAVED]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [],
            requests(&[
                (
                    DISCUSSION,
                    vec![read_discussion(input_channel_peer(300), 7, 40)]
                ),
                (SAVED, vec![])
            ])
        ])
    );
}
