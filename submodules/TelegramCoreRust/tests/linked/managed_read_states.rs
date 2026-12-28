use serde_json::{json, Value};

type Bytes = Vec<u8>;
const HISTORY: &str = "messages.getHistory";
const DIALOGS: &str = "messages.getPeerDialogs";
const READ: &str = "messages.readHistory";
const CHANNEL_READ: &str = "channels.readHistory";
const MARK: &str = "messages.markDialogUnread";
const ENCRYPTED: &str = "messages.readEncryptedHistory";
const DIFFERENCE: &str = "updates.getDifference";
const MAX: u32 = 0x7fffffff;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn user(id: i64) -> Value {
    json!(["user", id])
}
fn group(id: i64) -> Value {
    json!(["group", id])
}
fn channel(id: i64) -> Value {
    json!(["channel", id])
}
fn secret(id: i64) -> Value {
    json!(["secret", id])
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn input_group(id: i64) -> Bytes {
    [words(&[0x35a95cb9]), long(id)].concat()
}
fn input_channel_peer(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn read_history(peer: Bytes, max: u32) -> Bytes {
    [words(&[0x0e306d3a]), peer, words(&[max])].concat()
}
fn channel_read(id: i64, max: u32) -> Bytes {
    [
        words(&[0xcc104937, 0xf35aec28]),
        long(id),
        long(id + 2000),
        words(&[max]),
    ]
    .concat()
}
fn mark_unread(peer: Bytes) -> Bytes {
    [words(&[0x8c5006f8, 1, 0xfcaafeb7]), peer].concat()
}
fn encrypted_read(id: u32, date: u32) -> Bytes {
    [
        words(&[0x7f4b690a, 0xf141b5e1, id]),
        long(id as i64 + 3000),
        words(&[date]),
    ]
    .concat()
}
fn get_history(peer: Bytes) -> Bytes {
    [
        words(&[0x4423e6c5]),
        peer,
        words(&[MAX, MAX, 0, 1, MAX, 1]),
        long(0),
    ]
    .concat()
}
fn get_dialogs(peer: Bytes) -> Bytes {
    [words(&[0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7]), peer].concat()
}
fn affected(pts: u32) -> Bytes {
    words(&[0x84d19185, pts, 1])
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn peer_user(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}
fn peer_group(id: i64) -> Bytes {
    [words(&[0x36c6019a]), long(id)].concat()
}
fn peer_channel(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}
fn message(peer: Bytes, id: u32) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer,
        words(&[700]),
        text(""),
    ]
    .concat()
}
fn empty_message(id: u32) -> Bytes {
    words(&[0x90a6ca84, 0, id])
}
fn lists(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn history_messages(items: &[Bytes]) -> Bytes {
    lists(&[
        words(&[0x1d73e7ea]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn history_channel(items: &[Bytes]) -> Bytes {
    lists(&[
        words(&[0xc776ba4e, 0, 1, 1]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn history_slice(items: &[Bytes]) -> Bytes {
    lists(&[
        words(&[0x5f206716, 0, 1]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn history_not_modified() -> Bytes {
    words(&[0x74535f21, 0])
}
fn dialog(peer: Bytes, flags: u32, ids: [u32; 4], pts: Option<u32>, draft: Option<Bytes>) -> Bytes {
    let flags = flags | pts.is_some() as u32 | (draft.is_some() as u32) << 1;
    let mut data = [
        words(&[0xfc89f7f3, flags]),
        peer,
        words(&ids),
        words(&[0, 0, 0, 0x99622c0c, 0]),
    ]
    .concat();
    if let Some(pts) = pts {
        data.extend(words(&[pts]));
    }
    if let Some(draft) = draft {
        data.extend(draft);
    }
    data
}
fn community_dialog(id: i64) -> Bytes {
    [words(&[0xf78a0973, 0]), long(id), words(&[0x99622c0c, 0])].concat()
}
fn draft(value: &str, date: u32) -> Bytes {
    [words(&[0x9cb1d4fa, 0]), text(value), words(&[date])].concat()
}
fn dialogs(items: &[Bytes]) -> Bytes {
    [
        words(&[0xa749f3e5, 0]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0xa56c2a3e, 5, 0, 700, 0, 0]),
    ]
    .concat()
}
fn cloud(incoming: i32, outgoing: i32, known: i32, count: i32, marked: bool) -> Value {
    json!(["cloud", incoming, outgoing, known, count, marked])
}
fn index(timestamp: i32, count: i32, marked: bool) -> Value {
    json!(["secret", timestamp, count, marked])
}
fn state(peer: Value, value: Value) -> Value {
    json!(["state", peer, value])
}
fn push(peer: Value, then_sync: bool) -> Value {
    json!(["push", peer, then_sync])
}
fn validate(peer: Value) -> Value {
    json!(["validate", peer])
}
fn settle(peer: Value) -> Value {
    json!(["settle", peer])
}
fn read(peer: Value) -> Value {
    json!(["read", peer])
}
fn direct(peer: Value, push: bool, validate: bool) -> Value {
    json!(["direct", peer, push, validate])
}
fn done(value: Value) -> Value {
    json!([[value], null])
}
fn pushing(value: Value, then_sync: bool) -> Value {
    json!([[value], ["push", then_sync]])
}
fn check(mut input: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    if input.get("replies").is_none() {
        input["replies"] = json!({});
    }
    if input.get("core").is_none() {
        input["core"] = json!(false);
    }
    input["replies"][DIFFERENCE] = json!([words(&[0x5d75a138, 1, 1])]);
    let methods: Vec<_> = requests.as_object().unwrap().keys().cloned().collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_read_states", &[input]);
    assert_eq!(actual[0], json!({"trace":trace,"requests":requests}));
}

#[test]
fn queued_pushes_report_the_local_mark_with_the_method_of_each_chat_kind() {
    let me = user(2001);
    let unread = user(2004);
    let small = group(3001);
    let joined = channel(4001);
    let flagged = channel(4003);
    let left = channel(4002);
    let unknown = user(2002);
    let one = |peer: &Value, value: Value| {
        vec![
            state(peer.clone(), value),
            push(peer.clone(), false),
            settle(peer.clone()),
            read(peer.clone()),
        ]
    };
    let mut actions = vec![json!(["start"])];
    actions.extend(one(&me, cloud(10, 4, 12, 0, false)));
    actions.push(json!(["pts", 2]));
    actions.extend(one(&unread, cloud(11, 4, 12, 0, true)));
    actions.extend(one(&small, cloud(13, 4, 13, 1, true)));
    actions.extend(one(&joined, cloud(20, 5, 20, 0, false)));
    actions.extend(one(&flagged, cloud(21, 5, 21, 0, true)));
    actions.extend(one(&left, cloud(30, 5, 30, 2, false)));
    actions.extend(one(&unknown, cloud(40, 5, 40, 0, false)));
    actions.push(json!(["stop"]));
    check(
        json!({
            "peers":[me, unread, small, ["channel",4001], ["channel",4003], ["channel",4002,"left"]],
            "replies":{
                READ:[affected(2), "PEER_ID_INVALID", affected(3)],
                CHANNEL_READ:[yes(), "CHANNEL_PRIVATE"],
                MARK:[yes(), yes(), "PEER_ID_INVALID"]
            },
            "actions":actions
        }),
        json!([
            done(cloud(10, 4, 12, 0, false)),
            2,
            done(cloud(11, 4, 12, 0, true)),
            done(cloud(13, 4, 13, 1, true)),
            done(cloud(20, 5, 20, 0, false)),
            done(cloud(21, 5, 21, 0, true)),
            done(cloud(30, 5, 30, 2, false)),
            done(cloud(40, 5, 40, 0, false))
        ]),
        json!({
            READ:[
                read_history(input_user(2001), 10),
                read_history(input_user(2004), 11),
                read_history(input_group(3001), 13)
            ],
            CHANNEL_READ:[channel_read(4001, 20), channel_read(4003, 21)],
            MARK:[
                mark_unread(input_user(2004)),
                mark_unread(input_group(3001)),
                mark_unread(input_channel_peer(4003))
            ]
        }),
    );
}

#[test]
fn a_transient_push_error_is_asked_again_and_index_marks_of_cloud_chats_send_nothing() {
    let me = user(2001);
    let indexed = user(2004);
    let joined = channel(4001);
    check(
        json!({
            "peers":[me, indexed, ["channel",4001]],
            "replies":{READ:["FLOOD_WAIT_1", affected(2)]},
            "actions":[
                state(me.clone(), cloud(10, 4, 12, 0, false)),
                push(me.clone(), false),
                ["start"],
                settle(me.clone()),
                read(me.clone()),
                ["stop"],
                state(joined.clone(), index(50, 0, false)),
                state(indexed.clone(), index(50, 0, false)),
                push(joined.clone(), false),
                direct(joined.clone(), true, false),
                read(joined.clone()),
                push(indexed.clone(), false),
                direct(indexed.clone(), true, false),
                read(indexed.clone())
            ]
        }),
        json!([
            done(cloud(10, 4, 12, 0, false)),
            true,
            done(index(50, 0, false)),
            true,
            done(index(50, 0, false))
        ]),
        json!({
            READ:[read_history(input_user(2001), 10), read_history(input_user(2001), 10)],
            CHANNEL_READ:[]
        }),
    );
}

#[test]
fn a_push_is_confirmed_only_while_the_local_mark_is_still_the_pushed_one() {
    let me = user(2001);
    let other = user(2004);
    check(
        json!({
            "peers":[me, other],
            "replies":{READ:[{"held":affected(2)}, {"held":affected(3)}]},
            "actions":[
                state(me.clone(), cloud(10, 4, 12, 0, false)),
                push(me.clone(), false),
                state(other.clone(), cloud(10, 4, 12, 0, false)),
                push(other.clone(), false),
                ["begin", me, true, false, "moved"],
                ["requests", READ, 1],
                ["begin", other, true, false, "recounted"],
                ["requests", READ, 2],
                state(me.clone(), cloud(15, 4, 15, 0, false)),
                push(me.clone(), false),
                state(other.clone(), cloud(10, 4, 12, 3, false)),
                push(other.clone(), false),
                ["release"],
                ["finish", "moved"],
                ["finish", "recounted"],
                read(me.clone()),
                read(other.clone())
            ]
        }),
        json!([
            false,
            false,
            pushing(cloud(15, 4, 15, 0, false), false),
            pushing(cloud(10, 4, 12, 3, false), false)
        ]),
        json!({READ:[read_history(input_user(2001), 10), read_history(input_user(2004), 10)]}),
    );
}

#[test]
fn a_newer_operation_waits_for_the_one_in_flight_and_runs_after_it() {
    let me = user(2001);
    check(
        json!({
            "peers":[me],
            "replies":{READ:[{"held":affected(2)}, affected(3)]},
            "actions":[
                state(me.clone(), cloud(10, 4, 12, 0, false)),
                push(me.clone(), false),
                ["start"],
                ["requests", READ, 1],
                push(me.clone(), false),
                state(me.clone(), cloud(15, 4, 15, 0, false)),
                push(me.clone(), false),
                ["sleep", 100],
                ["count", READ],
                ["release"],
                settle(me.clone()),
                read(me.clone()),
                ["stop"]
            ]
        }),
        json!([1, done(cloud(15, 4, 15, 0, false))]),
        json!({READ:[read_history(input_user(2001), 10), read_history(input_user(2001), 15)]}),
    );
}

#[test]
fn a_chat_without_an_access_hash_stays_queued_and_backs_off() {
    let me = user(2005);
    check(
        json!({
            "peers":[["user",2005,"nohash"]],
            "actions":[
                state(me.clone(), cloud(10, 4, 12, 0, false)),
                push(me.clone(), false),
                ["start"],
                ["sleep", 700],
                read(me.clone()),
                ["stop"],
                direct(me.clone(), true, false),
                direct(me.clone(), false, true)
            ]
        }),
        json!([pushing(cloud(10, 4, 12, 0, false), false), false, false]),
        json!({READ:[], HISTORY:[]}),
    );
}

#[test]
fn a_push_without_a_read_state_is_confirmed_unless_a_validation_follows() {
    let me = user(2001);
    let left = channel(4002);
    check(
        json!({
            "peers":[me, ["channel",4002,"left"]],
            "replies":{HISTORY:[history_messages(&[])]},
            "actions":[
                push(me.clone(), false),
                direct(me.clone(), true, false),
                read(me.clone()),
                push(me.clone(), true),
                direct(me.clone(), true, true),
                read(me.clone()),
                validate(left.clone()),
                direct(left.clone(), true, true),
                read(left.clone())
            ]
        }),
        json!([true, [[], null], true, [[], null], true, [[], null]]),
        json!({READ:[], HISTORY:[get_history(input_user(2001))], DIALOGS:[]}),
    );
}

#[test]
fn validation_stores_the_dialog_state_keeping_the_larger_outgoing_mark_and_the_draft() {
    let me = user(2001);
    let small = group(3001);
    let joined = channel(4001);
    let dialog_of =
        |peer: Bytes, flags: u32, ids: [u32; 4]| dialogs(&[dialog(peer, flags, ids, None, None)]);
    check(
        json!({
            "peers":[me, small, ["channel",4001]],
            "replies":{
                HISTORY:[
                    history_messages(&[message(peer_user(2001), 30)]),
                    history_slice(&[message(peer_group(3001), 31)]),
                    history_channel(&[message(peer_channel(4001), 32)])
                ],
                DIALOGS:[
                    dialogs(&[
                        dialog(peer_user(2002), 0, [9, 9, 9, 9], None, None),
                        dialog(peer_user(2001), 0, [30, 25, 28, 2], None, Some(draft("typed", 800)))
                    ]),
                    dialog_of(peer_group(3001), 8, [31, 31, 9, 0]),
                    dialogs(&[dialog(peer_channel(4001), 0, [32, 20, 21, 7], Some(66), None)])
                ]
            },
            "actions":[
                state(me.clone(), cloud(20, 29, 29, 4, false)),
                validate(me.clone()),
                ["start"],
                settle(me.clone()),
                read(me.clone()),
                ["draft", me],
                validate(small.clone()),
                settle(small.clone()),
                read(small.clone()),
                validate(joined.clone()),
                settle(joined.clone()),
                read(joined.clone()),
                ["stop"]
            ]
        }),
        json!([
            done(cloud(25, 29, 30, 2, false)),
            ["typed", 800],
            done(cloud(31, 9, 31, 0, true)),
            done(cloud(20, 21, 32, 7, false))
        ]),
        json!({
            HISTORY:[
                get_history(input_user(2001)),
                get_history(input_group(3001)),
                get_history(input_channel_peer(4001))
            ],
            DIALOGS:[
                get_dialogs(input_user(2001)),
                get_dialogs(input_group(3001)),
                get_dialogs(input_channel_peer(4001))
            ]
        }),
    );
}

#[test]
fn validation_keeps_and_pushes_a_local_mark_that_is_ahead_of_the_server() {
    let me = user(2001);
    check(
        json!({
            "peers":[me],
            "replies":{
                HISTORY:[history_messages(&[message(peer_user(2001), 40)])],
                DIALOGS:[dialogs(&[dialog(peer_user(2001), 0, [40, 33, 37, 5], None, None)])],
                READ:[affected(2)]
            },
            "actions":[
                state(me.clone(), cloud(36, 29, 39, 3, false)),
                validate(me.clone()),
                ["start"],
                settle(me.clone()),
                read(me.clone()),
                ["stop"]
            ]
        }),
        json!([done(cloud(36, 37, 40, 3, false))]),
        json!({
            HISTORY:[get_history(input_user(2001))],
            DIALOGS:[get_dialogs(input_user(2001))],
            READ:[read_history(input_user(2001), 36)]
        }),
    );
}

#[test]
fn a_validation_that_learns_nothing_is_confirmed_without_changing_the_mark() {
    let me = user(2001);
    let unchanged = done(cloud(20, 29, 29, 4, false));
    let histories = [
        json!(history_not_modified()),
        json!(history_messages(&[])),
        json!(history_messages(&[empty_message(50)])),
        json!("PEER_ID_INVALID"),
    ];
    for history in histories {
        check(
            json!({
                "peers":[me],
                "replies":{HISTORY:[history]},
                "actions":[
                    state(me.clone(), cloud(20, 29, 29, 4, false)),
                    validate(me.clone()),
                    direct(me.clone(), false, true),
                    read(me.clone())
                ]
            }),
            json!([true, unchanged]),
            json!({HISTORY:[get_history(input_user(2001))], DIALOGS:[]}),
        );
    }
    let joined = channel(4001);
    for answer in [
        json!("CHANNEL_PRIVATE"),
        json!(dialogs(&[community_dialog(4001)])),
    ] {
        check(
            json!({
                "peers":[["channel",4001]],
                "replies":{
                    HISTORY:[history_channel(&[message(peer_channel(4001), 30)])],
                    DIALOGS:[answer]
                },
                "actions":[
                    state(joined.clone(), cloud(20, 29, 29, 4, false)),
                    validate(joined.clone()),
                    direct(joined.clone(), false, true),
                    read(joined.clone())
                ]
            }),
            json!([true, unchanged]),
            json!({
                HISTORY:[get_history(input_channel_peer(4001))],
                DIALOGS:[get_dialogs(input_channel_peer(4001))]
            }),
        );
    }
}

#[test]
fn a_dialog_list_without_the_chat_asks_the_validation_to_run_again() {
    let me = user(2001);
    let answer = dialogs(&[dialog(peer_user(2002), 0, [9, 9, 9, 9], None, None)]);
    check(
        json!({
            "peers":[me],
            "replies":{
                HISTORY:[history_messages(&[message(peer_user(2001), 30)])],
                DIALOGS:[answer]
            },
            "actions":[
                state(me.clone(), cloud(20, 29, 29, 4, false)),
                validate(me.clone()),
                direct(me.clone(), false, true),
                read(me.clone())
            ]
        }),
        json!([false, [[cloud(20, 29, 29, 4, false)], "validate"]]),
        json!({
            HISTORY:[get_history(input_user(2001))],
            DIALOGS:[get_dialogs(input_user(2001))]
        }),
    );
}

#[test]
fn chats_that_are_not_stored_end_their_validation_without_a_request() {
    let unknown = user(2002);
    check(
        json!({
            "peers":[],
            "actions":[
                validate(unknown.clone()),
                direct(unknown.clone(), false, true),
                read(unknown.clone()),
                validate(secret(5)),
                direct(secret(5), false, true),
                read(secret(5))
            ]
        }),
        json!([true, [[], null], true, [[], null]]),
        json!({HISTORY:[]}),
    );
}

#[test]
fn secret_chat_pushes_send_the_read_date_and_end_even_when_refused() {
    let chat = secret(7);
    let refused = secret(8);
    let fresh = secret(9);
    let unknown = secret(10);
    let cloudy = secret(11);
    let mut actions = vec![json!(["start"])];
    for (peer, value) in [
        (&chat, index(50, 0, false)),
        (&refused, index(60, 0, false)),
        (&fresh, index(0, 0, true)),
        (&unknown, index(70, 0, false)),
        (&cloudy, cloud(5, 5, 5, 0, false)),
    ] {
        actions.push(state(peer.clone(), value));
        actions.push(push(peer.clone(), false));
        actions.push(settle(peer.clone()));
        actions.push(read(peer.clone()));
    }
    actions.push(json!(["stop"]));
    check(
        json!({
            "peers":[chat, refused, fresh, cloudy],
            "replies":{ENCRYPTED:[yes(), "MAX_DATE_INVALID"]},
            "actions":actions
        }),
        json!([
            done(index(50, 0, false)),
            done(index(60, 0, false)),
            done(index(0, 0, true)),
            done(index(70, 0, false)),
            done(cloud(5, 5, 5, 0, false))
        ]),
        json!({ENCRYPTED:[encrypted_read(7, 50), encrypted_read(8, 60)], READ:[]}),
    );
}

#[test]
fn a_pushed_mark_covers_only_local_marks_of_the_same_kind_that_are_not_ahead() {
    let pairs = [
        (cloud(5, 1, 9, 0, false), cloud(5, 2, 9, 3, false), true),
        (cloud(6, 1, 9, 0, false), cloud(5, 1, 9, 0, false), false),
        (cloud(5, 1, 9, 0, true), cloud(6, 1, 9, 0, false), false),
        (index(5, 0, false), index(5, 4, false), true),
        (index(6, 0, false), index(5, 0, false), false),
        (index(5, 0, true), index(5, 0, false), false),
        (index(5, 0, false), cloud(9, 9, 9, 0, false), false),
    ];
    let actions: Vec<_> = pairs
        .iter()
        .map(|(local, pushed, _)| json!(["covers", local, pushed]))
        .collect();
    let trace: Vec<_> = pairs.iter().map(|(_, _, covered)| *covered).collect();
    check(
        json!({"peers":[],"actions":actions}),
        json!(trace),
        json!({READ:[]}),
    );
}

#[test]
fn the_lean_core_path_hands_stored_operations_to_the_read_state_machine() {
    let me = user(2001);
    check(
        json!({
            "core":true,
            "peers":[me],
            "replies":{READ:[affected(2)]},
            "actions":[
                state(me.clone(), cloud(10, 4, 12, 0, false)),
                push(me.clone(), false),
                ["start"],
                settle(me.clone()),
                read(me.clone()),
                ["stop"]
            ]
        }),
        json!([done(cloud(10, 4, 12, 0, false))]),
        json!({READ:[read_history(input_user(2001), 10)]}),
    );
}

#[test]
fn validation_replaces_an_index_based_cloud_state_with_the_dialog_state() {
    let me = user(2001);
    check(
        json!({
            "peers":[me],
            "replies":{
                HISTORY:[history_messages(&[message(peer_user(2001), 30)])],
                DIALOGS:[dialogs(&[dialog(peer_user(2001), 0, [30, 25, 28, 2], None, None)])]
            },
            "actions":[
                state(me.clone(), json!(["secret", 90, 1, false, "cloud"])),
                validate(me.clone()),
                direct(me.clone(), false, true),
                read(me.clone())
            ]
        }),
        json!([true, done(cloud(25, 28, 30, 2, false))]),
        json!({
            HISTORY:[get_history(input_user(2001))],
            DIALOGS:[get_dialogs(input_user(2001))]
        }),
    );
}
