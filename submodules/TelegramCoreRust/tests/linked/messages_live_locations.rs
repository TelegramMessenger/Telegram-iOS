use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const ANN: i64 = 10;
const BOB: i64 = 20;
const ROOM: i64 = (2 << 32) | 40;
const HALL: i64 = (2 << 32) | 41;
const SEALED: i64 = (3 << 32) | 70;

const FOREVER: i64 = 2147483647;

const CHANNEL: &str = "channels.getMessages";
const PLAIN: &str = "messages.getMessages";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn ids(values: &[i32]) -> Bytes {
    vector(
        &values
            .iter()
            .map(|id| words(&[0xa676a322, *id as u32]))
            .collect::<Vec<_>>(),
    )
}

fn channel_request(id: i64, messages: &[i32]) -> Bytes {
    [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(id),
        long(id + 200),
        ids(messages),
    ]
    .concat()
}

fn live_message(id: i32, channel: i64, latitude: f64, longitude: f64) -> Bytes {
    [
        words(&[0xf901a47e, (1 << 8) | (1 << 9), 0, id as u32]),
        words(&[0x59511722]),
        long(BOB),
        words(&[0xa2a5371e]),
        long(channel),
        words(&[1000, 0]),
        words(&[0xb940c666, 0, 0xb2a2f663, 0]),
        longitude.to_le_bytes().to_vec(),
        latitude.to_le_bytes().to_vec(),
        long(7),
        words(&[FOREVER as u32]),
    ]
    .concat()
}

fn channel_answer(pts: u32, messages: &[Bytes]) -> Bytes {
    [
        words(&[0xc776ba4e, 0, pts, messages.len() as u32]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn live(peer: i64, id: i32, author: i64, period: i64, ago: i64) -> Value {
    json!({"id": [peer, 0, id], "author": author, "period": period, "ago": ago})
}

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_live_locations", &inputs)
}

fn case(fields: Value) -> Value {
    let mut input = json!({"peers": [ME, ANN, BOB, ROOM, HALL, SEALED]});
    for (key, value) in fields.as_object().unwrap() {
        input[key] = value.clone();
    }
    let methods: Vec<&str> = vec![CHANNEL, PLAIN];
    input["methods"] = json!(methods);
    input
}

fn subscribe(name: &str, peer: i64) -> Value {
    json!({"do": "subscribe", "name": name, "peer": peer})
}

fn named(action: &str, name: &str) -> Value {
    json!({"do": action, "name": name})
}

fn awaited(method: &str, count: i32) -> Value {
    json!({"do": "requests", "method": method, "count": count})
}

fn shown(id: i32, period: i64) -> Value {
    json!([[ROOM, 0, id], [1, 2, period]])
}

#[test]
fn only_stale_long_lived_locations_of_others_are_fetched_again() {
    let mut own = live(ROOM, 4, ME, FOREVER, 900);
    own["outgoing"] = json!(true);
    let mut moving = live(ROOM, 6, BOB, FOREVER, 900);
    moving["edited"] = json!(60);
    let mut moved_long_ago = live(ROOM, 7, BOB, FOREVER, 900);
    moved_long_ago["edited"] = json!(700);
    let local = json!({"id": [ROOM, 1, 8], "author": BOB, "period": FOREVER, "ago": 900});
    let mut mine_incoming = live(ROOM, 9, ME, FOREVER, 900);
    mine_incoming["outgoing"] = json!(false);
    let messages = json!([
        live(ROOM, 1, BOB, FOREVER, 90000),
        live(ROOM, 2, BOB, 3600, 600),
        live(ROOM, 3, BOB, 600, 3600),
        own,
        live(ROOM, 5, BOB, 1200, 600),
        moving,
        moved_long_ago,
        local,
        mine_incoming,
        live(ROOM, 10, BOB, FOREVER, 60)
    ]);
    let output = run(vec![case(json!({
        "messages": messages,
        "actions": [
            subscribe("map", ROOM),
            awaited(CHANNEL, 1),
            named("current", "map"),
            {"do": "count", "method": CHANNEL}
        ]
    }))]);
    let requests = output[0]["requests"][CHANNEL].clone();
    assert_eq!(requests, json!([channel_request(40, &[1, 2, 7])]));
    let current = &output[0]["trace"][0];
    assert_eq!(current[0], json!(ME));
    assert_eq!(
        current[1],
        json!([
            shown(1, FOREVER),
            shown(2, 3600),
            shown(4, FOREVER),
            shown(5, 1200),
            shown(6, FOREVER),
            shown(7, FOREVER),
            shown(9, FOREVER),
            [[ROOM, 1, 8], [1, 2, FOREVER]],
            shown(10, FOREVER)
        ])
    );
}

#[test]
fn a_refetch_updates_the_kept_location_and_deletes_the_missing_one() {
    let old =
        |id: i32| json!({"id": [ROOM, 0, id], "author": BOB, "period": FOREVER, "date": 1000});
    let output = run(vec![case(json!({
        "messages": [old(1), old(2)],
        "replies": {CHANNEL: [channel_answer(55, &[live_message(1, 40, 3.0, 4.0)])]},
        "actions": [
            subscribe("map", ROOM),
            awaited(CHANNEL, 1),
            named("current", "map"),
            subscribe("banner", ROOM),
            named("current", "banner"),
            {"do": "count", "method": CHANNEL}
        ],
        "report": [[ROOM, 0, 1], [ROOM, 0, 2]]
    }))]);
    let updated = json!([ME, [[[ROOM, 0, 1], [3, 4, FOREVER]]]]);
    assert_eq!(output[0]["trace"], json!([updated, updated, 1]));
    assert_eq!(output[0]["stored"], json!([[[3, 4], 55], null]));
    assert_eq!(
        output[0]["requests"][CHANNEL],
        json!([channel_request(40, &[1, 2])])
    );
}

#[test]
fn a_definite_refusal_changes_nothing_and_waits_before_asking_again() {
    let old =
        |id: i32| json!({"id": [ROOM, 0, id], "author": BOB, "period": FOREVER, "date": 1000});
    let output = run(vec![case(json!({
        "messages": [old(1)],
        "replies": {CHANNEL: ["CHANNEL_PRIVATE"]},
        "actions": [
            subscribe("map", ROOM),
            awaited(CHANNEL, 1),
            named("unsubscribe", "map"),
            subscribe("again", ROOM),
            named("current", "again"),
            {"do": "count", "method": CHANNEL}
        ],
        "report": [[ROOM, 0, 1]]
    }))]);
    assert_eq!(
        output[0]["trace"],
        json!([[ME, [[[ROOM, 0, 1], [1, 2, FOREVER]]]], 1])
    );
    assert_eq!(output[0]["stored"], json!([[[1, 2], null]]));
}

#[test]
fn a_refetch_is_shared_by_observers_and_cancelled_with_the_last_one() {
    let old = |peer: i64, id: i32| json!({"id": [peer, 0, id], "author": BOB, "period": FOREVER, "date": 1000});
    let output = run(vec![
        case(json!({
            "messages": [old(ROOM, 1)],
            "actions": [
                subscribe("map", ROOM),
                awaited(CHANNEL, 1),
                subscribe("banner", ROOM),
                named("unsubscribe", "map"),
                subscribe("third", ROOM),
                {"do": "count", "method": CHANNEL},
                named("unsubscribe", "banner"),
                named("unsubscribe", "third"),
                subscribe("fresh", ROOM),
                awaited(CHANNEL, 2),
                {"do": "count", "method": CHANNEL}
            ]
        })),
        case(json!({
            "messages": [old(ROOM, 1)],
            "routes": {CHANNEL: {"code": 500, "text": "RPC_CALL_FAIL"}},
            "actions": [
                subscribe("map", ROOM),
                awaited(CHANNEL, 2),
                named("unsubscribe", "map"),
                {"do": "stopped", "method": CHANNEL}
            ]
        })),
    ]);
    assert_eq!(output[0]["trace"], json!([1, 2]));
    assert_eq!(output[1]["trace"], json!([true]));
}

#[test]
fn private_chats_refetch_without_a_channel_and_empty_answers_delete() {
    let old = json!({"id": [ANN, 0, 3], "author": ANN, "period": FOREVER, "date": 1000});
    let empty = [words(&[0x90a6ca84, 0, 3])].concat();
    let answer = [
        words(&[0x1d73e7ea]),
        vector(&[empty]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let output = run(vec![case(json!({
        "messages": [old],
        "replies": {PLAIN: [answer]},
        "actions": [
            {"do": "refresh", "ids": []},
            {"do": "refresh", "ids": [[99, 0, 1]]},
            {"do": "refresh", "ids": [[SEALED, 0, 1]]},
            {"do": "refresh", "ids": [[ANN, 0, 99]]},
            {"do": "refresh", "ids": [[ANN, 0, 3]]}
        ],
        "report": [[ANN, 0, 3]]
    }))]);
    assert_eq!(output[0]["trace"], json!([true, true, true, true, true]));
    let plain_request = [words(&[0x63c66506]), ids(&[3])].concat();
    assert_eq!(
        output[0]["requests"],
        json!({CHANNEL: [], PLAIN: [plain_request]})
    );
    assert_eq!(output[0]["stored"], json!([null]));
}

#[test]
fn the_newest_location_of_each_user_is_kept_and_chat_posts_all_stay() {
    let dated = |id: i32, author: i64, date: i32| json!({"id": [ROOM, 0, id], "author": author, "period": FOREVER, "date": date});
    let mut edited = dated(1, BOB, 100);
    edited["edited"] = json!(50);
    let messages = json!([
        edited,
        dated(2, BOB, 200),
        dated(3, ANN, 300),
        dated(4, ANN, 300),
        dated(5, ROOM, 100),
        dated(6, ROOM, 100),
        {"id": [ROOM, 0, 7], "period": FOREVER, "date": 100}
    ]);
    let all: Vec<_> = (1..=7).map(|id| json!([ROOM, 0, id])).collect();
    let output = run(vec![case(json!({
        "messages": messages,
        "actions": [
            {"do": "newest", "ids": all},
            {"do": "updated", "id": [ROOM, 0, 1]},
            {"do": "updated", "id": [ROOM, 0, 2]}
        ]
    }))]);
    assert_eq!(
        output[0]["trace"],
        json!([
            [
                [ROOM, 0, 1],
                [ROOM, 0, 4],
                [ROOM, 0, 5],
                [ROOM, 0, 6],
                [ROOM, 0, 7]
            ],
            50,
            200
        ])
    );
}
