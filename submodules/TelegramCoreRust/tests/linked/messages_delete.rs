use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const ANN: i64 = 10;
const BOB: i64 = 20;
const TEAM: i64 = (1 << 32) | 30;
const ROOM: i64 = (2 << 32) | 40;
const NEWS: i64 = (2 << 32) | 50;
const MONO: i64 = (2 << 32) | 60;
const SEALED: i64 = (3 << 32) | 70;
const BASIC: i64 = (3 << 32) | 71;
const CLOSED: i64 = (3 << 32) | 72;

const ONE: &str = "messages.deleteParticipantReaction";
const ALL: &str = "messages.deleteParticipantReactions";
const EPHEMERAL: &str = "ephemeral.deleteMessage";
const WELCOME: &str = "ephemeral.deleteWelcomeMessage";
const AUTHOR: &str = "channels.deleteParticipantHistory";
const CALLS: &str = "messages.deletePhoneCallHistory";
const TTL: &str = "messages.setHistoryTTL";

const YES: u32 = 0x997275b5;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn request(constructor: u32, parts: &[Bytes]) -> Bytes {
    [words(&[constructor]), parts.concat()].concat()
}
fn peer_user(id: i64) -> Bytes {
    request(0xdde8a54c, &[long(id), long(id + 100)])
}
fn peer_group(id: i64) -> Bytes {
    request(0x35a95cb9, &[long(id)])
}
fn peer_channel(id: i64) -> Bytes {
    request(0x27bcbbfc, &[long(id), long(id + 200)])
}
fn input_channel(id: i64) -> Bytes {
    request(0xf35aec28, &[long(id), long(id + 200)])
}
fn input_user(id: i64) -> Bytes {
    request(0xf21158c6, &[long(id), long(id + 100)])
}
fn int(value: i32) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 0, 0])
}
fn yes() -> Bytes {
    words(&[YES])
}
fn affected_history(pts: u32, offset: u32) -> Bytes {
    words(&[0xb45c69d1, pts, 1, offset])
}
fn affected_found(pts: u32, offset: u32) -> Bytes {
    words(&[0xef8d3e6c, pts, 1, offset, VECTOR, 0])
}

fn peers() -> Value {
    json!([
        {"id": ANN}, {"id": BOB}, {"id": TEAM}, {"id": ROOM}, {"id": NEWS, "broadcast": true},
        {"id": MONO, "monoforum": true}, {"id": SEALED, "user": ANN}, {"id": BASIC, "user": ANN},
        {"id": CLOSED, "user": BOB}
    ])
}

fn message(peer: i64, ns: i32, id: i32, extra: Value) -> Value {
    let mut fields = json!({"id": [peer, ns, id], "ts": id * 100, "author": ANN});
    for (key, value) in extra.as_object().unwrap() {
        fields[key] = value.clone();
    }
    fields
}

fn plain(peer: i64, ns: i32, id: i32) -> Value {
    message(peer, ns, id, json!({}))
}

fn row(ns: i32, id: i32) -> Value {
    json!({"id": [ns, id]})
}

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_delete", &inputs)
}

fn case(messages: Value, actions: Value, replies: Value, report: Value) -> Value {
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    json!({
        "peers": peers(), "messages": messages, "actions": actions, "replies": replies,
        "report": report, "methods": methods
    })
}

fn reacted(peer: i64, id: i32, list: Value, recent: Value, top: Value) -> Value {
    message(
        peer,
        0,
        id,
        json!({"reactions": {"list": list, "recent": recent, "top": top}}),
    )
}

fn reactions(id: i32, list: Value, recent: Value, top: Value) -> Value {
    json!({"id": [0, id], "reactions": list, "recent": recent, "top": top})
}

fn reaction_history() -> Value {
    json!([
        message(
            ROOM,
            0,
            1,
            json!({"forwardAuthor": ANN, "reactions": {
            "list": [["👍", 3, 0], ["*", 7, null], ["c:5", 1, 1]],
            "recent": [["👍", BOB, true], ["👍", ANN, false], ["c:5", BOB, false]],
            "top": [[BOB, 4], [ANN, 3]]}})
        ),
        reacted(
            ROOM,
            2,
            json!([["*", 5, 0]]),
            json!([["*", BOB, false]]),
            json!([[BOB, 2]])
        ),
        message(
            ROOM,
            0,
            3,
            json!({"unique": 3, "reactions": {
                "list": [["*", 2, null]], "recent": [["*", BOB, false]], "top": []}})
        ),
        reacted(
            ROOM,
            4,
            json!([["👍", 1, null]]),
            json!([["👍", ANN, false]]),
            json!([])
        ),
        reacted(
            ROOM,
            5,
            json!([["❤", 1, null]]),
            json!([["👍", BOB, false]]),
            json!([])
        ),
        plain(ROOM, 0, 6),
    ])
}

fn first_rewritten() -> Value {
    json!({"id": [0, 1], "forward": ANN, "reactions": [["👍", 2, null], ["*", 3, null]],
        "recent": [ANN], "top": [[ANN, 3]]})
}

fn untouched_rows() -> Vec<Value> {
    vec![
        reactions(2, json!([["*", 5, 0]]), json!([BOB]), json!([[BOB, 2]])),
        reactions(3, json!([["*", 2, null]]), json!([BOB]), json!([])),
        reactions(4, json!([["👍", 1, null]]), json!([ANN]), json!([])),
        reactions(5, json!([["❤", 1, null]]), json!([BOB]), json!([])),
        row(0, 6),
    ]
}

fn loaded_history_case(actions: Value, replies: Value) -> Value {
    let mut value = case(reaction_history(), actions, replies, json!([ROOM]));
    value["loaded"] = json!([ROOM]);
    value
}

fn peer_report(messages: Vec<Value>, operations: Value, inclusion: Value) -> Value {
    json!({"messages": messages, "operations": operations, "inclusion": inclusion})
}

#[test]
fn removing_one_reaction_rewrites_counts_before_the_request() {
    let actions = json!([
        {"do": "reaction", "message": [ROOM, 0, 1], "author": BOB},
        {"do": "reaction", "message": [ROOM, 0, 4], "author": BOB},
        {"do": "reaction", "message": [ROOM, 0, 3], "author": ANN},
        {"do": "reaction", "message": [ROOM, 0, 2], "author": 99},
        {"do": "reaction", "message": [99, 0, 2], "author": BOB}
    ]);
    let output = run(vec![case(
        reaction_history(),
        actions,
        json!({ONE: [updates(), "MESSAGE_ID_INVALID", updates()]}),
        json!([ROOM]),
    )]);
    let mut rows = vec![first_rewritten()];
    rows.extend(untouched_rows());
    assert_eq!(
        output,
        vec![json!({
            "peers": [peer_report(rows, json!([]), json!(1))],
            "resources": [],
            "requests": {ONE: [
                request(0xe3b7f82c, &[peer_channel(40), int(1), peer_user(20)]),
                request(0xe3b7f82c, &[peer_channel(40), int(4), peer_user(20)]),
                request(0xe3b7f82c, &[peer_channel(40), int(3), peer_user(10)])
            ]},
            "trace": [true, true, true, true, true],
            "deleted": []
        })]
    );
}

#[test]
fn removing_an_authors_reactions_rewrites_every_loaded_message() {
    let replies = json!({ALL: [yes(), "PEER_ID_INVALID"]});
    let output = run(vec![
        loaded_history_case(
            json!([{"do": "allReactions", "peer": ROOM, "author": BOB}]),
            replies.clone(),
        ),
        loaded_history_case(
            json!([
                {"do": "allReactions", "peer": ROOM, "author": 99},
                {"do": "allReactions", "peer": 99, "author": BOB},
                {"do": "allReactions", "peer": ROOM, "author": ANN, "around": [ANN, 0, 1]},
                {"do": "allReactions", "peer": ROOM, "author": ANN, "around": [ROOM, 0, 1]}
            ]),
            replies,
        ),
    ]);
    let request_for = |id: i64| request(0xa0b80cf8, &[peer_channel(40), peer_user(id)]);
    assert_eq!(
        output,
        vec![
            json!({
                "peers": [peer_report(vec![
                    first_rewritten(),
                    reactions(2, json!([["*", 3, 0]]), json!([]), json!([])),
                    reactions(3, json!([["*", 1, null]]), json!([]), json!([])),
                    reactions(4, json!([["👍", 1, null]]), json!([ANN]), json!([])),
                    reactions(5, json!([["❤", 1, null]]), json!([]), json!([])),
                    row(0, 6),
                ], json!([]), json!(1))],
                "resources": [],
                "requests": {ALL: [request_for(20)]},
                "trace": [true],
                "deleted": []
            }),
            json!({
                "peers": [peer_report(vec![
                    json!({"id": [0, 1], "forward": ANN,
                        "reactions": [["👍", 2, 0], ["*", 4, null], ["c:5", 1, 1]],
                        "recent": [BOB, BOB], "top": [[BOB, 4]]}),
                    reactions(2, json!([["*", 5, 0]]), json!([BOB]), json!([[BOB, 2]])),
                    reactions(3, json!([["*", 2, null]]), json!([BOB]), json!([])),
                    reactions(4, json!([]), json!([]), json!([])),
                    reactions(5, json!([["❤", 1, null]]), json!([BOB]), json!([])),
                    row(0, 6),
                ], json!([]), json!(1))],
                "resources": [],
                "requests": {ALL: [request_for(10), request_for(10)]},
                "trace": [true, true, true, true],
                "deleted": []
            })
        ]
    );
}

#[test]
fn the_reaction_sweep_takes_fifty_messages_on_each_side_of_the_anchor() {
    let messages: Vec<_> = (1..=120)
        .map(|id| {
            reacted(
                ROOM,
                id,
                json!([["👍", 1, null]]),
                json!([["👍", BOB, false]]),
                json!([]),
            )
        })
        .collect();
    let replies = json!({ALL: [yes()]});
    let output = run([Value::Null, json!([ROOM, 0, 40]), json!([ROOM, 0, 2])]
        .into_iter()
        .map(|around| {
            let mut action = json!({"do": "allReactions", "peer": ROOM, "author": BOB});
            if !around.is_null() {
                action["around"] = around;
            }
            let mut value = case(
                json!(messages),
                json!([action]),
                replies.clone(),
                json!([ROOM]),
            );
            value["loaded"] = json!([ROOM]);
            value
        })
        .chain([case(
            json!(messages),
            json!([{"do": "allReactions", "peer": ROOM, "author": BOB}]),
            replies.clone(),
            json!([ROOM]),
        )])
        .collect());
    let swept: Vec<Value> = output
        .iter()
        .map(|value| {
            let ids: Vec<i64> = value["peers"][0]["messages"]
                .as_array()
                .unwrap()
                .iter()
                .filter(|message| message["reactions"] == json!([]))
                .map(|message| message["id"][1].as_i64().unwrap())
                .collect();
            json!([ids.first(), ids.last(), ids.len()])
        })
        .collect();
    assert_eq!(
        swept,
        vec![
            json!([71, 120, 50]),
            json!([1, 90, 90]),
            json!([1, 52, 52]),
            json!([120, 120, 1])
        ]
    );
}

fn outgoing_history() -> Value {
    json!([
        message(ANN, 0, 1, json!({"unique": 555})),
        message(ANN, 0, 2, json!({"group": 9})),
        message(ANN, 0, 3, json!({"group": 9})),
        message(ANN, 1, 4, json!({"deferred": 8})),
        plain(ANN, 0, 8),
        plain(TEAM, 0, 5),
        plain(TEAM, 0, 6),
        message(ME, 5, 1, json!({"thread": 77})),
        message(ME, 6, 2, json!({"thread": 77})),
        message(ME, 5, 3, json!({"thread": 78})),
    ])
}

fn removal(peer: i64, ids: &[i32], thread: Value, everyone: i32) -> Value {
    let ids: Vec<_> = ids.iter().map(|id| json!([peer, 0, id])).collect();
    json!(["remove", ids, thread, everyone])
}

#[test]
fn interactive_deletion_logs_remote_ids_and_keeps_local_ones_off_the_server() {
    let with_self = |mut value: Value| {
        value["peers"]
            .as_array_mut()
            .unwrap()
            .push(json!({"id": ME}));
        value
    };
    let output = run(vec![
        with_self(case(
            outgoing_history(),
            json!([
                {"do": "delete", "ids": [[ANN, 0, 2]], "group": true, "everyone": true},
                {"do": "delete", "ids": [[ANN, 1, 4]], "everyone": true},
                {"do": "delete", "ids": [[TEAM, 0, 5]]},
                {"do": "delete", "ids": [[ME, 5, 1], [ME, 6, 2]]}
            ]),
            json!({}),
            json!([ANN, TEAM, ME]),
        )),
        with_self(case(
            outgoing_history(),
            json!([
                {"do": "delete", "ids": [[ANN, 0, 1]], "group": true},
                {"do": "delete", "ids": [[TEAM, 0, 6]]},
                {"do": "delete", "ids": [[ME, 5, 3]], "group": true}
            ]),
            json!({}),
            json!([ANN, TEAM, ME]),
        )),
        case(
            outgoing_history(),
            json!([{"do": "delete", "ids": [[ME, 5, 9]]}]),
            json!({}),
            json!([TEAM]),
        ),
    ]);
    assert_eq!(
        output[0],
        json!({
            "peers": [
                peer_report(vec![row(0, 1), row(0, 3)], json!([
                    removal(ANN, &[2], Value::Null, 1),
                    removal(ANN, &[8], Value::Null, 1)
                ]), Value::Null),
                peer_report(vec![row(0, 6)], json!([removal(TEAM, &[5], Value::Null, 0)]), Value::Null),
                peer_report(vec![row(5, 3)], json!([
                    ["remove", [[ME, 5, 1]], 77, 0]
                ]), Value::Null),
            ],
            "resources": [],
            "requests": {},
            "trace": [true, [[ANN, 0, 2]], true, [], true, [[TEAM, 0, 5]], true, [[ME, 6, 2]]],
            "deleted": [
                [[ANN, 0, 2]],
                [[ANN, 1, 4], [ANN, 0, 8]],
                [[TEAM, 0, 5]],
                [[ME, 5, 1], [ME, 6, 2]]
            ]
        })
    );
    assert_eq!(
        output[1]["peers"],
        json!([
            peer_report(
                vec![row(0, 2), row(0, 3), row(0, 8), row(1, 4)],
                json!([removal(ANN, &[1], Value::Null, 0)]),
                Value::Null
            ),
            peer_report(
                vec![row(0, 5)],
                json!([removal(TEAM, &[6], Value::Null, 0)]),
                Value::Null
            ),
            peer_report(
                vec![row(5, 1), row(6, 2)],
                json!([["remove", [[ME, 5, 3]], 78, 0]]),
                Value::Null
            ),
        ])
    );
    assert_eq!(
        output[1]["trace"],
        json!([true, [[ANN, 0, 1]], true, [[TEAM, 0, 6]], true, []])
    );
    assert_eq!(output[2]["trace"], json!([true, []]));
    assert_eq!(output[2]["deleted"], json!([[[ME, 5, 9]]]));
}

#[test]
fn ephemeral_messages_ask_their_own_endpoints() {
    let ephemeral = |ns: i32, id: i32, receiver: i64, welcome: bool| {
        message(
            ROOM,
            ns,
            id,
            json!({"ephemeral": [receiver, welcome as i32]}),
        )
    };
    let messages = json!([
        ephemeral(7, 1, ME, false),
        ephemeral(7, 2, ANN, false),
        ephemeral(7, 3, 99, false),
        ephemeral(9, 4, 0, false),
        ephemeral(7, 5, ANN, true),
        plain(ROOM, 7, 6),
    ]);
    let ids: Vec<_> = [(7, 1), (7, 2), (7, 3), (9, 4), (7, 5), (7, 6)]
        .iter()
        .map(|(ns, id)| json!([ROOM, ns, id]))
        .collect();
    let output = run(vec![case(
        messages,
        json!([{"do": "delete", "ids": ids, "everyone": true}]),
        json!({EPHEMERAL: [yes(), "MESSAGE_ID_INVALID"], WELCOME: ["PEER_ID_INVALID", yes()]}),
        json!([ROOM]),
    )]);
    let delete = |receiver: Bytes, id: i32| {
        request(
            0x92f6e797,
            &[words(&[1]), peer_channel(40), receiver, int(id)],
        )
    };
    let welcome = |id: i32| request(0xe882a9e1, &[peer_channel(40), int(id)]);
    assert_eq!(
        output,
        vec![json!({
            "peers": [peer_report(vec![], json!([]), json!(1))],
            "resources": [],
            "requests": {
                EPHEMERAL: [delete(words(&[0xf7c1b13f]), 1), delete(input_user(10), 2)],
                WELCOME: [welcome(4), welcome(5)]
            },
            "trace": [true, ids],
            "deleted": [ids]
        })]
    );
}

fn secret_case(actions: Value) -> Value {
    let messages = json!([
        message(SEALED, 1, 1, json!({"random": 111, "image": [1]})),
        message(SEALED, 2, 2, json!({"random": 222, "file": [2, 3]})),
        message(SEALED, 1, 3, json!({"image": [6]})),
        message(BASIC, 1, 1, json!({"random": 333})),
        message(CLOSED, 1, 1, json!({"random": 444})),
        message(ANN, 0, 1, json!({"image": [4]})),
    ]);
    let mut value = case(
        messages,
        actions,
        json!({}),
        json!([SEALED, BASIC, CLOSED, ANN]),
    );
    value["secrets"] = json!([
        {"peer": SEALED, "state": "layer", "layer": 144},
        {"peer": BASIC, "state": "basic"},
        {"peer": CLOSED, "state": "terminated"}
    ]);
    value["resources"] = json!([1, 2, 3, 4, 6]);
    value
}

#[test]
fn secret_deletion_queues_layer_actions_and_drops_cached_media() {
    let output = run(vec![
        secret_case(json!([
            {"do": "delete", "ids": [[SEALED, 1, 1], [SEALED, 2, 2]]},
            {"do": "delete", "ids": [[BASIC, 1, 1]]},
            {"do": "delete", "ids": [[CLOSED, 1, 1]]},
            {"do": "delete", "ids": [[ANN, 0, 1]]}
        ])),
        secret_case(json!([
            {"do": "clear", "peer": SEALED, "type": 0},
            {"do": "clear", "peer": BASIC, "type": 1},
            {"do": "clear", "peer": CLOSED, "type": 1},
            {"do": "clearRange", "peer": SEALED, "min": 0, "max": 1000, "type": 1}
        ])),
        secret_case(json!([
            {"do": "deleteStored", "ids": [[SEALED, 1, 1], [ANN, 0, 1]]},
            {"do": "deleteCounted", "ids": [[SEALED, 2, 2]], "media": false}
        ])),
    ]);
    assert_eq!(
        output[0]["peers"],
        json!([
            peer_report(
                vec![row(1, 3)],
                json!([["delete", "layer144", [111, 222]]]),
                json!(1)
            ),
            peer_report(vec![], json!([["delete", "layer8", [333]]]), json!(1)),
            peer_report(vec![], json!([]), json!(1)),
            peer_report(
                vec![],
                json!([removal(ANN, &[1], Value::Null, 0)]),
                Value::Null
            ),
        ])
    );
    assert_eq!(
        output[0]["resources"],
        json!([false, false, false, true, true])
    );
    assert_eq!(
        output[1]["peers"],
        json!([
            peer_report(vec![], json!([["clearHistory", "layer144"]]), json!(1)),
            peer_report(vec![], json!([["clearHistory", "layer8"]]), json!(1)),
            peer_report(vec![], json!([]), json!(1)),
            peer_report(vec![row(0, 1)], json!([]), Value::Null),
        ])
    );
    assert_eq!(
        output[1]["resources"],
        json!([false, false, false, true, false])
    );
    assert_eq!(
        output[2]["peers"],
        json!([
            peer_report(vec![row(1, 3)], json!([]), json!(1)),
            peer_report(vec![row(1, 1)], json!([]), json!(1)),
            peer_report(vec![row(1, 1)], json!([]), json!(1)),
            peer_report(vec![], json!([]), Value::Null),
        ])
    );
    assert_eq!(
        output[2]["resources"],
        json!([false, true, true, true, true])
    );
}

#[test]
fn stored_deletion_updates_thread_counters_and_removes_replacements() {
    let thread = |peer: i64, id: i32, extra: Value| {
        let mut value = json!({"replyThread": {"count": 3, "users": [ANN, BOB]}});
        for (key, field) in extra.as_object().unwrap() {
            value[key] = field.clone();
        }
        message(peer, 0, id, value)
    };
    let messages = json!([
        thread(ROOM, 10, json!({"sourceRef": [NEWS, 0, 100]})),
        thread(NEWS, 100, json!({})),
        message(ROOM, 0, 11, json!({"thread": 10})),
        message(ROOM, 0, 12, json!({"thread": 10})),
        plain(ROOM, 0, 13),
        message(ROOM, 0, 20, json!({"replacement": [ROOM, 0, 21]})),
        plain(ROOM, 0, 21),
        message(ROOM, 0, 22, json!({"replacement": [ROOM, 0, 23]})),
        plain(ROOM, 0, 23),
    ]);
    let output = run(vec![case(
        messages,
        json!([
            {"do": "deleteStored", "ids": [[ROOM, 0, 11], [ROOM, 0, 13], [ROOM, 0, 99], [ROOM, 0, 20]]},
            {"do": "deleteCounted", "ids": [[ROOM, 0, 12]], "media": true},
            {"do": "deleteReplacements", "ids": [[ROOM, 0, 22], [ROOM, 0, 10]]}
        ]),
        json!({}),
        json!([ROOM, NEWS]),
    )]);
    let head = |id: i32| json!({"id": [0, id], "replies": [2, [ANN, BOB]]});
    assert_eq!(
        output,
        vec![json!({
            "peers": [
                peer_report(vec![head(10), row(0, 22)], json!([]), json!(1)),
                peer_report(vec![head(100)], json!([]), json!(1)),
            ],
            "resources": [],
            "requests": {},
            "trace": [[[ROOM, 10, 0, 1]]],
            "deleted": []
        })]
    );
}

#[test]
fn deletion_by_author_and_forward_author_drops_their_media() {
    let messages = json!([
        message(TEAM, 0, 1, json!({"file": [5]})),
        message(TEAM, 0, 2, json!({"author": BOB, "image": [7]})),
        message(
            TEAM,
            0,
            3,
            json!({"author": BOB, "forwardAuthor": ANN, "image": [6]})
        ),
        plain(TEAM, 0, 4),
    ]);
    let mut by_author = case(
        messages.clone(),
        json!([{"do": "byAuthor", "peer": TEAM, "author": ANN}]),
        json!({}),
        json!([TEAM]),
    );
    by_author["resources"] = json!([5, 6, 7]);
    let mut by_forward = case(
        messages,
        json!([{"do": "byForwardAuthor", "peer": TEAM, "author": ANN}]),
        json!({}),
        json!([TEAM]),
    );
    by_forward["resources"] = json!([5, 6, 7]);
    let output = run(vec![by_author, by_forward]);
    assert_eq!(
        output,
        vec![
            json!({
                "peers": [peer_report(vec![
                    row(0, 2),
                    json!({"id": [0, 3], "forward": ANN}),
                ], json!([]), Value::Null)],
                "resources": [false, true, true],
                "requests": {},
                "trace": [true],
                "deleted": []
            }),
            json!({
                "peers": [peer_report(vec![row(0, 1), row(0, 2), row(0, 4)], json!([]), Value::Null)],
                "resources": [true, false, true],
                "requests": {},
                "trace": [true],
                "deleted": []
            })
        ]
    );
}

fn cloud_history() -> Value {
    json!([
        plain(ANN, 0, 1),
        message(ANN, 0, 2, json!({"image": [9]})),
        plain(ANN, 0, 3),
        message(ANN, 1, 2, json!({"image": [9]})),
        plain(ANN, 3, 4),
        plain(TEAM, 0, 5),
        plain(TEAM, 0, 9),
        plain(ROOM, 0, 1),
        message(ROOM, 0, 2, json!({"thread": 10, "image": [9]})),
        plain(ROOM, 0, 3),
    ])
}

fn clearing(peer: i64, top: i32, thread: Value, range: (Value, Value), kind: i32) -> Value {
    json!([
        "clear",
        peer,
        [peer, 0, top],
        thread,
        range.0,
        range.1,
        kind
    ])
}

fn whole(peer: i64, top: i32, kind: i32) -> Value {
    clearing(peer, top, Value::Null, (Value::Null, Value::Null), kind)
}

fn clear_case(actions: Value, report: Value) -> Value {
    let mut value = case(cloud_history(), actions, json!({}), report);
    value["channelStates"] = json!([ROOM]);
    value["peers"] = json!(peers()
        .as_array()
        .unwrap()
        .iter()
        .cloned()
        .chain([json!({"id": 40})])
        .collect::<Vec<_>>());
    value
}

#[test]
fn clearing_a_chat_claims_history_to_the_top_and_leaves_a_marker() {
    let mut migrated = clear_case(
        json!([{"do": "clear", "peer": ROOM, "type": 1}]),
        json!([ROOM, TEAM]),
    );
    migrated["migrated"] = json!([{"peer": ROOM, "from": [TEAM, 0, 9]}]);
    let output = run(vec![
        clear_case(
            json!([
                {"do": "clear", "peer": ANN, "type": 1},
                {"do": "clear", "peer": TEAM, "type": 0},
                {"do": "clear", "peer": 40, "type": 0},
                {"do": "clear", "peer": 40, "type": 1}
            ]),
            json!([ANN, TEAM, 40]),
        ),
        migrated,
        clear_case(
            json!([
                {"do": "clear", "peer": ROOM, "thread": 10, "type": 0},
                {"do": "clear", "peer": ANN, "thread": 10, "type": 0}
            ]),
            json!([ROOM, ANN]),
        ),
        clear_case(
            json!([{"do": "clear", "peer": ANN, "type": 2}]),
            json!([ANN]),
        ),
    ]);
    let cleared = json!({"id": [0, 3], "cleared": [300, null, ""]});
    assert_eq!(
        output[0]["peers"],
        json!([
            {"messages": [cleared, row(3, 4)], "operations": [whole(ANN, 3, 1)], "inclusion": null},
            {"messages": [], "operations": [whole(TEAM, 9, 0)], "inclusion": null},
            {"messages": [], "operations": [whole(40, 2147483647, 1)], "inclusion": null},
        ])
    );
    assert_eq!(output[0]["trace"], json!([true, true, true, true]));
    assert_eq!(
        output[1]["peers"],
        json!([
            {"messages": [], "operations": [whole(ROOM, 3, 1)], "inclusion": 300, "anchor": 3},
            {"messages": [], "operations": [whole(TEAM, 10, 1)], "inclusion": null},
        ])
    );
    assert_eq!(
        output[2]["peers"],
        json!([
            {"messages": [row(0, 1), row(0, 3)], "operations": [
                clearing(ROOM, 3, json!(10), (Value::Null, Value::Null), 0)
            ], "inclusion": 300, "anchor": null},
            {"messages": [row(0, 1), row(0, 2), row(0, 3), row(1, 2), row(3, 4)], "operations": [
                clearing(ANN, 3, json!(10), (Value::Null, Value::Null), 0)
            ], "inclusion": null},
        ])
    );
    assert_eq!(
        output[3]["peers"],
        json!([{"messages": [row(0, 1), row(0, 2), row(0, 3), row(1, 2)], "operations": [
            ["remove", [[ANN, 3, 4]], null, 0]
        ], "inclusion": null}])
    );
}

#[test]
fn clearing_a_time_range_only_touches_that_range() {
    let range = |kind: i32| {
        clear_case(
            json!([{"do": "clearRange", "peer": ANN, "min": 150, "max": 400, "type": kind}]),
            json!([ANN]),
        )
    };
    let output = run(vec![range(1), range(2)]);
    assert_eq!(
        output[0]["peers"],
        json!([{"messages": [row(0, 1), row(3, 4)], "operations": [
            clearing(ANN, 3, Value::Null, (json!(150), json!(400)), 1)
        ], "inclusion": null}])
    );
    assert_eq!(
        output[1]["peers"],
        json!([{"messages": [row(0, 1), row(0, 2), row(0, 3), row(1, 2), row(3, 4)], "operations": [
            ["remove", [[ANN, 3, 4]], null, 0]
        ], "inclusion": null}])
    );
    assert_eq!(output[1]["trace"], json!([true]));
}

fn member_history() -> Value {
    json!([
        message(ROOM, 0, 1, json!({"author": BOB})),
        plain(ROOM, 0, 2),
        message(ROOM, 0, 3, json!({"author": BOB})),
        message(MONO, 0, 1, json!({"author": BOB})),
        plain(MONO, 0, 2),
    ])
}

#[test]
fn clearing_a_members_history_pages_until_the_server_is_done() {
    let clear =
        |peer: i64, member: i64| json!({"do": "clearAuthor", "peer": peer, "member": member});
    let output = run(vec![
        case(
            member_history(),
            json!([clear(ROOM, BOB), clear(MONO, BOB), clear(ROOM, 99)]),
            json!({AUTHOR: [affected_history(5, 7), affected_history(6, 0)]}),
            json!([ROOM, MONO]),
        ),
        case(
            member_history(),
            json!([clear(ROOM, BOB)]),
            json!({AUTHOR: ["CHAT_ADMIN_REQUIRED"]}),
            json!([ROOM]),
        ),
    ]);
    let participant = request(0x367544db, &[input_channel(40), peer_user(20)]);
    assert_eq!(
        output,
        vec![
            json!({
                "peers": [
                    peer_report(vec![row(0, 2)], json!([]), json!(1)),
                    peer_report(vec![row(0, 2)], json!([]), json!(1)),
                ],
                "resources": [],
                "requests": {AUTHOR: [participant.clone(), participant.clone()]},
                "trace": [true, true, true],
                "deleted": []
            }),
            json!({
                "peers": [peer_report(vec![row(0, 1), row(0, 2), row(0, 3)], json!([]), json!(1))],
                "resources": [],
                "requests": {AUTHOR: [participant]},
                "trace": [true],
                "deleted": []
            })
        ]
    );
}

#[test]
fn clearing_call_history_repeats_until_the_offset_is_zero() {
    let calls = json!([
        message(ANN, 0, 1, json!({"call": true})),
        plain(ANN, 0, 2),
        message(BOB, 0, 3, json!({"call": true})),
    ]);
    let loaded = |mut value: Value| {
        value["callsLoaded"] = json!(true);
        value
    };
    let output = run(vec![
        loaded(case(
            calls.clone(),
            json!([{"do": "callHistory", "everyone": true}]),
            json!({CALLS: [affected_found(3, 9), affected_found(4, 0)]}),
            json!([ANN, BOB]),
        )),
        loaded(case(
            calls.clone(),
            json!([{"do": "callHistory", "everyone": false}]),
            json!({CALLS: ["CALL_HISTORY_FAILED"]}),
            json!([ANN, BOB]),
        )),
        case(
            calls,
            json!([{"do": "callHistory", "everyone": false}]),
            json!({CALLS: [affected_found(3, 0)]}),
            json!([ANN, BOB]),
        ),
    ]);
    assert_eq!(
        output,
        vec![
            json!({
                "peers": [
                    peer_report(vec![row(0, 2)], json!([]), Value::Null),
                    peer_report(vec![], json!([]), Value::Null),
                ],
                "resources": [],
                "requests": {CALLS: [words(&[0xf9cbe409, 1]), words(&[0xf9cbe409, 1])]},
                "trace": [true],
                "deleted": []
            }),
            json!({
                "peers": [
                    peer_report(vec![row(0, 1), row(0, 2)], json!([]), Value::Null),
                    peer_report(vec![row(0, 3)], json!([]), Value::Null),
                ],
                "resources": [],
                "requests": {CALLS: [words(&[0xf9cbe409, 0])]},
                "trace": [true],
                "deleted": []
            }),
            json!({
                "peers": [
                    peer_report(vec![row(0, 1), row(0, 2)], json!([]), Value::Null),
                    peer_report(vec![row(0, 3)], json!([]), Value::Null),
                ],
                "resources": [],
                "requests": {CALLS: [words(&[0xf9cbe409, 0])]},
                "trace": [true],
                "deleted": []
            })
        ]
    );
}

#[test]
fn autoremove_timeouts_are_stored_after_the_server_accepts_them() {
    let timer =
        |peer: i64, timeout: Value| json!({"do": "autoremove", "peer": peer, "timeout": timeout});
    let output = run(vec![
        case(
            json!([]),
            json!([
                timer(ANN, json!(86400)),
                timer(ROOM, Value::Null),
                timer(TEAM, json!(60)),
                timer(99, json!(60))
            ]),
            json!({TTL: [updates(), updates(), updates()]}),
            json!([ANN, ROOM, TEAM]),
        ),
        case(
            json!([]),
            json!([timer(ANN, json!(86400))]),
            json!({TTL: ["CHAT_NOT_MODIFIED"]}),
            json!([ANN]),
        ),
    ]);
    let ttl = |peer: Bytes, period: i32| request(0xb80e5fe4, &[peer, int(period)]);
    let cached = |timeout: Value| json!({"messages": [], "operations": [], "inclusion": null, "timeout": timeout});
    let mut room = cached(json!(["channel", null]));
    room["inclusion"] = json!(1);
    assert_eq!(
        output,
        vec![
            json!({
                "peers": [cached(json!(["user", 86400])), room, cached(json!(["group", 60]))],
                "resources": [],
                "requests": {TTL: [ttl(peer_user(10), 86400), ttl(peer_channel(40), 0), ttl(peer_group(30), 60)]},
                "trace": [true, true, true, false],
                "deleted": []
            }),
            json!({
                "peers": [{"messages": [], "operations": [], "inclusion": null}],
                "resources": [],
                "requests": {TTL: [ttl(peer_user(10), 86400)]},
                "trace": [true],
                "deleted": []
            })
        ]
    );
}

#[test]
fn clearing_the_thread_that_holds_a_whole_private_chat_leaves_a_marker() {
    let messages = json!([
        message(ANN, 0, 1, json!({"thread": 10})),
        message(ANN, 0, 2, json!({"thread": 10})),
    ]);
    let output = run(vec![case(
        messages,
        json!([{"do": "clear", "peer": ANN, "thread": 10, "type": 0}]),
        json!({}),
        json!([ANN]),
    )]);
    assert_eq!(
        output[0]["peers"],
        json!([{"messages": [{"id": [0, 2], "cleared": [200, null, ""]}], "operations": [
            clearing(ANN, 2, json!(10), (Value::Null, Value::Null), 0)
        ], "inclusion": null}])
    );
}
