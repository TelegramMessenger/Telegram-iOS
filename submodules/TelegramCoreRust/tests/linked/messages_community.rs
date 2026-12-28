use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const CAT: i64 = 30;
const DAN: i64 = 40;
const EVE: i64 = 50;
const FOX: i64 = 60;
const GUS: i64 = 70;
const SEALED: i64 = (3 << 32) | 80;

const MAIN: i64 = (2 << 32) | 101;
const OPEN: i64 = (2 << 32) | 102;
const BARE: i64 = (2 << 32) | 103;
const QUIET: i64 = (2 << 32) | 104;
const PRIVATE: i64 = (2 << 32) | 105;
const HOLLOW: i64 = (2 << 32) | 106;
const LOCAL: i64 = (2 << 32) | 107;
const FRESH: i64 = (2 << 32) | 108;
const UNKNOWN: i64 = (2 << 32) | 199;

const FULL: &str = "channels.getFullChannel";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn full_request(community: i64) -> Bytes {
    let raw = community & 0xffff_ffff;
    [
        words(&[0x08736a09, 0xf35aec28]),
        raw.to_le_bytes().to_vec(),
        (raw + 500).to_le_bytes().to_vec(),
    ]
    .concat()
}

fn user(id: i64) -> Value {
    json!({"id": id})
}

fn community(id: i64, date: i32, collapsed: Value) -> Value {
    json!({"id": id, "kind": "community", "hash": (id & 0xffff_ffff) + 500, "date": date, "collapsed": collapsed})
}

fn message(peer: i64, ns: i32, id: i32, ts: i32) -> Value {
    json!({"id": [peer, ns, id], "ts": ts})
}

fn state(peer: i64, read_in: i32, read_out: i32, known: i32, count: i32, marked: bool) -> Value {
    json!({"peer": peer, "in": read_in, "out": read_out, "known": known, "count": count, "marked": marked})
}

fn links(community: i64, peers: &[i64]) -> Value {
    json!({"community": community, "peers": peers})
}

fn counters(
    namespace: i32,
    read_in: i32,
    read_out: i32,
    known: i32,
    count: i32,
    marked: bool,
) -> Value {
    json!([
        [[namespace, read_in, read_out, known, count, marked]],
        false
    ])
}

fn row(
    community: i64,
    top: Value,
    counters: Value,
    timestamp: Value,
    linked: bool,
    collapsed: bool,
) -> Value {
    json!([community, top, counters, timestamp, linked, collapsed])
}

fn empty(community: i64) -> Value {
    row(
        community,
        Value::Null,
        Value::Null,
        Value::Null,
        false,
        false,
    )
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_community", inputs)
}

#[test]
fn community_summaries_aggregate_linked_peers() {
    let ids = json!([MAIN, OPEN, BARE, QUIET, PRIVATE, HOLLOW, LOCAL, MAIN, UNKNOWN]);
    let out = run(&[json!({
        "setup": {
            "peers": [
                user(ANN), user(BOB), user(CAT), user(DAN), user(EVE), user(FOX), user(GUS),
                {"id": SEALED, "kind": "secret", "user": ANN},
                community(MAIN, 50, json!(true)), community(OPEN, 60, json!(false)),
                community(BARE, 70, json!(true)), community(QUIET, 80, json!(true)),
                community(PRIVATE, 90, Value::Null), community(HOLLOW, 95, json!(true)),
                community(LOCAL, 96, json!(false))
            ],
            "links": [
                links(MAIN, &[ANN, MAIN, ANN, BOB]),
                links(OPEN, &[CAT, EVE]),
                links(QUIET, &[DAN]),
                links(PRIVATE, &[SEALED]),
                links(HOLLOW, &[]),
                links(LOCAL, &[FOX, GUS])
            ],
            "messages": [
                message(ANN, 0, 5, 100), message(BOB, 0, 2, 90), message(BOB, 0, 3, 200),
                message(CAT, 0, 7, 150), message(EVE, 0, 9, 150), message(SEALED, 2, 4, 120),
                message(FOX, 1, 1, 300), message(GUS, 0, 8, 250)
            ],
            "states": [
                state(ANN, 2, 1, 5, 3, false), state(BOB, 1, 6, 3, 4, true),
                state(CAT, 7, 0, 7, 0, false), state(EVE, 8, 9, 9, 1, false),
                state(DAN, 0, 0, 0, 2, false), state(FOX, 0, 0, 0, 2, false),
                {"peer": SEALED, "secret": true, "count": 5}
            ]
        },
        "actions": [{"do": "summaries", "ids": ids}]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([[
            row(
                MAIN,
                json!([BOB, 0, 3]),
                counters(0, 1, 6, 3, 7, true),
                json!(200),
                true,
                true
            ),
            row(
                OPEN,
                json!([EVE, 0, 9]),
                counters(0, 8, 9, 9, 1, false),
                json!(150),
                true,
                false
            ),
            empty(BARE),
            row(
                QUIET,
                Value::Null,
                counters(0, 1, 1, 1, 2, false),
                Value::Null,
                true,
                true
            ),
            row(
                PRIVATE,
                json!([SEALED, 2, 4]),
                json!([[[2, [0, 2, 0], [0, 2, 0], 5, false]], false]),
                json!(120),
                true,
                false
            ),
            row(HOLLOW, Value::Null, Value::Null, Value::Null, false, true),
            row(
                LOCAL,
                json!([FOX, 1, 1]),
                counters(1, 1, 1, 1, 2, false),
                json!(300),
                true,
                false
            ),
            empty(UNKNOWN)
        ]])
    );
}

#[test]
fn community_summaries_without_any_linked_peer_are_blank() {
    let out = run(&[json!({
        "setup": {
            "peers": [community(HOLLOW, 95, json!(true)), community(BARE, 70, json!(true))],
            "links": [links(HOLLOW, &[HOLLOW])]
        },
        "actions": [
            {"do": "summaries", "ids": []},
            {"do": "summaries", "ids": [HOLLOW, BARE, UNKNOWN]}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([[], [empty(BARE), empty(HOLLOW), empty(UNKNOWN)]])
    );
}

#[test]
fn community_summaries_follow_messages_links_and_collapse() {
    let out = run(&[json!({
        "setup": {
            "peers": [user(ANN), user(BOB), user(CAT), community(MAIN, 50, json!(true))],
            "links": [links(MAIN, &[ANN, BOB])],
            "messages": [message(ANN, 0, 5, 100), message(BOB, 0, 3, 200)],
            "states": [state(ANN, 2, 1, 5, 3, false), state(BOB, 1, 6, 3, 4, true)]
        },
        "actions": [
            {"do": "watch", "ids": [MAIN]},
            {"do": "emissions"},
            {"do": "apply", "messages": [message(CAT, 0, 1, 500)]},
            {"do": "emissions"},
            {"do": "apply", "messages": [message(BOB, 0, 10, 300)]},
            {"do": "emissions"},
            {"do": "apply", "links": [links(MAIN, &[ANN])]},
            {"do": "emissions"},
            {"do": "apply", "peers": [community(MAIN, 50, json!(false))]},
            {"do": "emissions"},
            {"do": "apply", "links": [links(MAIN, &[])]},
            {"do": "emissions"}
        ]
    })]);
    let ann = |collapsed: bool| {
        row(
            MAIN,
            json!([ANN, 0, 5]),
            counters(0, 2, 1, 5, 3, false),
            json!(100),
            true,
            collapsed,
        )
    };
    assert_eq!(
        out[0]["trace"],
        json!([
            [[row(
                MAIN,
                json!([BOB, 0, 3]),
                counters(0, 1, 6, 3, 7, true),
                json!(200),
                true,
                true
            )]],
            [],
            [
                [row(
                    MAIN,
                    json!([BOB, 0, 3]),
                    counters(0, 1, 6, 3, 8, true),
                    json!(200),
                    true,
                    true
                )],
                [row(
                    MAIN,
                    json!([BOB, 0, 10]),
                    counters(0, 1, 6, 3, 8, true),
                    json!(300),
                    true,
                    true
                )]
            ],
            [[ann(true)]],
            [[ann(false)]],
            [[empty(MAIN)]]
        ])
    );
}

#[test]
fn managed_communities_update_chat_list_inclusion() {
    let all = json!([MAIN, OPEN, QUIET, BARE, PRIVATE, FRESH]);
    let out = run(&[json!({
        "setup": {
            "peers": [
                user(ANN), user(BOB), user(CAT), user(DAN), user(EVE),
                community(MAIN, 50, json!(true)), community(OPEN, 60, json!(false)),
                community(QUIET, 70, json!(true)), community(BARE, 75, json!(true)),
                community(PRIVATE, 80, json!(true)), community(FRESH, 65, json!(true))
            ],
            "links": [
                links(MAIN, &[ANN]), links(OPEN, &[BOB]), links(QUIET, &[]),
                links(BARE, &[CAT]), links(PRIVATE, &[EVE]), links(FRESH, &[DAN])
            ],
            "messages": [
                message(ANN, 0, 5, 100), message(BOB, 0, 3, 200),
                message(CAT, 0, 7, 150), message(EVE, 0, 9, 160)
            ],
            "inclusions": [
                {"peer": OPEN, "group": 0, "pin": null, "min": 5},
                {"peer": BARE, "group": 1, "pin": 3, "min": 500},
                {"peer": PRIVATE, "group": 0, "pin": 2, "min": 50},
                {"peer": FRESH, "group": 1, "pin": null, "min": null}
            ],
            "communities": all
        },
        "actions": [
            {"do": "manage"},
            {"do": "settle"},
            {"do": "report", "ids": all},
            {"do": "apply", "messages": [message(ANN, 0, 6, 300)]},
            {"do": "report", "ids": [MAIN]},
            {"do": "apply", "delete": [[ANN, 0, 6]]},
            {"do": "report", "ids": [MAIN]},
            {"do": "apply", "peers": [community(MAIN, 50, json!(false))]},
            {"do": "report", "ids": [MAIN]},
            {"do": "apply", "peers": [community(MAIN, 50, json!(true))]},
            {"do": "report", "ids": [MAIN]},
            {"do": "apply", "communities": []},
            {"do": "apply", "peers": [community(MAIN, 50, json!(false))]},
            {"do": "report", "ids": [MAIN]}
        ]
    })]);
    let included = |group: i32, pin: Value, min: i32| json!([group, pin, min]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [
                [MAIN, included(0, Value::Null, 100), [ANN]],
                [OPEN, null, [BOB]],
                [QUIET, included(0, Value::Null, 70), []],
                [BARE, included(1, json!(3), 500), [CAT]],
                [PRIVATE, included(0, json!(2), 160), [EVE]],
                [FRESH, included(1, Value::Null, 65), [DAN]]
            ],
            [[MAIN, included(0, Value::Null, 300), [ANN]]],
            [[MAIN, included(0, Value::Null, 300), [ANN]]],
            [[MAIN, null, [ANN]]],
            [[MAIN, included(0, Value::Null, 100), [ANN]]],
            [[MAIN, included(0, Value::Null, 100), [ANN]]]
        ])
    );
    assert_eq!(
        out[0]["requests"],
        json!([
            full_request(MAIN),
            full_request(OPEN),
            full_request(QUIET),
            full_request(BARE),
            full_request(PRIVATE),
            full_request(FRESH)
        ])
    );
}

#[test]
fn managed_communities_wait_for_a_state_and_refresh_on_change() {
    let out = run(&[json!({
        "setup": {
            "peers": [user(ANN), community(MAIN, 50, json!(true)), community(OPEN, 60, json!(true))],
            "links": [links(MAIN, &[ANN]), links(OPEN, &[ANN])],
            "messages": [message(ANN, 0, 5, 100)]
        },
        "actions": [
            {"do": "manage"},
            {"do": "settle"},
            {"do": "report", "ids": [MAIN, OPEN]},
            {"do": "apply", "communities": [MAIN]},
            {"do": "settle"},
            {"do": "report", "ids": [MAIN, OPEN]},
            {"do": "apply", "communities": [MAIN, OPEN]},
            {"do": "settle"},
            {"do": "report", "ids": [MAIN, OPEN]}
        ]
    })]);
    let included = json!([0, null, 100]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [[MAIN, null, [ANN]], [OPEN, null, [ANN]]],
            [[MAIN, included, [ANN]], [OPEN, null, [ANN]]],
            [[MAIN, included, [ANN]], [OPEN, included, [ANN]]]
        ])
    );
    assert_eq!(
        out[0]["requests"],
        json!([full_request(MAIN), full_request(MAIN), full_request(OPEN)])
    );
}

#[test]
fn refused_community_refresh_erases_the_linked_peers() {
    let out = run(&[json!({
        "setup": {
            "peers": [user(ANN), community(MAIN, 50, json!(true))],
            "links": [links(MAIN, &[ANN])],
            "messages": [message(ANN, 0, 5, 100)],
            "communities": [MAIN]
        },
        "replies": {FULL: ["CHANNEL_PRIVATE"]},
        "actions": [
            {"do": "report", "ids": [MAIN]},
            {"do": "manage"},
            {"do": "settle"},
            {"do": "report", "ids": [MAIN]},
            {"do": "summaries", "ids": [MAIN]}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([[[MAIN, null, [ANN]]], [[MAIN, null, []]], [empty(MAIN)]])
    );
    assert_eq!(out[0]["requests"], json!([full_request(MAIN)]));
}
