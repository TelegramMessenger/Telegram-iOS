use crate::common::batch;
use serde_json::{json, Value};

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn hexes(items: &[Vec<u8>]) -> Vec<String> {
    items.iter().map(|item| hex(item.clone())).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn private(id: i32, from: i64, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(0),
            int(id),
            peer_user(from),
            peer_user(from),
            int(1500),
            text(body),
        ],
    )
}

#[derive(Default)]
struct Difference {
    topics: Option<Vec<Vec<u8>>>,
    messages: Vec<Vec<u8>>,
    encrypted: Vec<Vec<u8>>,
    updates: Vec<Vec<u8>>,
    chats: Vec<Vec<u8>>,
    users: Vec<Vec<u8>>,
    slice: bool,
}

impl Difference {
    fn wire(&self, state: [i32; 4]) -> String {
        let mut parts = vec![int(self.topics.is_some() as i32)];
        if let Some(topics) = &self.topics {
            parts.push(list(topics));
        }
        parts.extend([
            list(&self.messages),
            list(&self.encrypted),
            list(&self.updates),
            list(&self.chats),
            list(&self.users),
            tl(
                0xa56c2a3e,
                &[
                    int(state[0]),
                    int(state[1]),
                    int(state[2]),
                    int(state[3]),
                    int(0),
                ],
            ),
        ]);
        hex(tl(if self.slice { 0x07c52f53 } else { 0xb78fca40 }, &parts))
    }
}

fn empty(date: i32, seq: i32) -> String {
    hex(tl(0x5d75a138, &[int(date), int(seq)]))
}

fn too_long(pts: i32) -> String {
    hex(tl(0x4afe8f6d, &[int(pts)]))
}

fn request(flags: i32, pts: i32, limit: Option<i32>, date: i32, qts: i32) -> String {
    let mut parts = vec![int(flags), int(pts)];
    parts.extend(limit.map(int));
    parts.push(int(date));
    parts.push(int(qts));
    hex(tl(0x19c2f763, &parts))
}

fn seeded() -> Vec<Value> {
    let users = vec![
        user(1000, "Me"),
        user(1001, "Ann"),
        user(777000, "Telegram"),
    ];
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":hexes(&users)}),
        json!({"op":"include","peers":["u:1001","u:777000"]}),
    ]
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch(
        "linked-sync_replay_difference",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn answer(wire: String) -> Value {
    json!({"op":"answer","wire":wire})
}

fn state() -> Value {
    observe(json!([{"kind":"state"}]))
}

#[test]
fn each_answer_comes_to_one_outcome_and_only_an_unmoved_state_is_written() {
    let slice = Difference {
        messages: vec![private(5, 1001, "one")],
        slice: true,
        ..Default::default()
    };
    let late = Difference {
        messages: vec![private(6, 1001, "two")],
        slice: true,
        ..Default::default()
    };
    let results = run(
        json!({}),
        seeded(),
        vec![
            json!({"op":"answer"}),
            answer(too_long(99)),
            answer(slice.wire([12, 0, 2100, 0])),
            state(),
            answer(empty(2200, 4)),
            state(),
            json!({"op":"answer","wire":empty(3000, 5),"policy":"extension"}),
            state(),
            json!({"op":"answer","wire":empty(3100, 6),"from":[1,0,1,0]}),
            json!({"op":"answer","wire":late.wire([14, 0, 2400, 0]),"moveState":[50,0,50,0]}),
            state(),
            observe(json!([{"kind":"messages","peer":"u:1001"}])),
            json!({"op":"state","value":null}),
            json!({"op":"answer","wire":empty(3200, 7),"from":[50,0,50,0]}),
            json!({"op":"push","wire":[]}),
            json!({"op":"pollRead","marker":1}),
            json!({"op":"record","channels":[["c:400",5]]}),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"outcome": "authKeyDuplicated", "reads": 0}),
            json!({"reads": 0, "tooLong": 99}),
            json!({
                "applied": {"added": ["u:1001/0/5"], "typing": ["u:1001 global u:1001 none"]},
                "reads": 1,
                "slice": true
            }),
            json!([[12, 0, 2100, 0]]),
            json!({"applied": {}, "reads": 1, "slice": false}),
            json!([[12, 0, 2200, 4]]),
            json!({"applied": {}, "reads": 1, "slice": false}),
            json!([[12, 0, 2200, 4]]),
            json!({"outcome": "stateChanged", "reads": 0}),
            json!({"outcome": "rejected", "reads": 1}),
            json!([[50, 0, 50, 0]]),
            json!([
                [
                    {
                        "attrs": ["entities:"],
                        "author": "u:1001",
                        "date": 1500,
                        "flags": 68,
                        "id": "0/5",
                        "text": "one"
                    }
                ]
            ]),
            json!(null),
            json!({"outcome": "stateChanged", "reads": 0}),
            json!({"noState": true}),
            json!({
                "disables": false,
                "invalidated": [],
                "limit": 10000,
                "pts": null,
                "recorded": []
            }),
            json!(null),
        ]
    );
}

#[test]
fn the_request_carries_the_limit_and_date_of_its_policy_and_retries_until_answered() {
    let results = run(
        json!({"updates.getDifference":[
            {"error":"INTERNAL","code":500},
            empty(2000, 0),
            Difference::default().wire([11, 1, 1001, 2]),
            {"error":"AUTH_KEY_DUPLICATED","code":406},
        ]}),
        vec![],
        vec![
            json!({"op":"request","from":[10,1,1000,2],"limit":10000}),
            json!({"op":"request","from":[10,1,1000,2],"policy":"extension"}),
            json!({"op":"request","from":[11,0,5,0],"limit":3}),
            observe(json!([{"kind":"payloads","method":"updates.getDifference"}])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!("empty"),
            json!("difference"),
            json!("authKeyDuplicated"),
            json!([[
                request(1, 10, Some(10000), 1000, 1),
                request(1, 10, Some(10000), 1000, 1),
                request(0, 10, None, i32::MAX, 1),
                request(1, 11, Some(3), 5, 0),
            ]]),
        ]
    );
}

#[test]
fn a_poll_reads_the_difference_limit_and_the_channels_left_invalidated() {
    let chats = vec![
        channel(400, "Current", 1 << 5),
        channel(401, "Earlier", 1 << 5),
        channel(402, "Refused", 1 << 5),
    ];
    let read = json!({"op":"pollRead","marker":7});
    let config = |value: Value| json!({"op":"appConfig","data":{"pts_total_limit":value}});
    let mut setup = seeded();
    setup.push(json!({"op":"peers","chats":hexes(&chats)}));
    let results = run(
        json!({}),
        setup,
        vec![
            read.clone(),
            config(json!(5.5)),
            read.clone(),
            config(json!(0.5)),
            read.clone(),
            config(json!(1e12)),
            read.clone(),
            config(json!("many")),
            read.clone(),
            json!({"op":"debugLimit","value":3}),
            read.clone(),
            json!({"op":"debugLimit","value":0}),
            read.clone(),
            json!({"op":"debugLimit","value":null}),
            json!({"op":"invalidate","channels":[["c:400",5,7],["c:401",null,3],["c:402",9,0],["c:499",1,3]]}),
            read.clone(),
            json!({"op":"appConfig","data":{"ios_disable_parallel_channel_reset_v2":1}}),
            read.clone(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "disables": false,
                "invalidated": [],
                "limit": 10000,
                "pts": 10,
                "recorded": []
            }),
            json!(null),
            json!({"disables": false, "invalidated": [], "limit": 5, "pts": 10, "recorded": []}),
            json!(null),
            json!({"disables": false, "invalidated": [], "limit": null, "pts": 10, "recorded": []}),
            json!(null),
            json!({
                "disables": false,
                "invalidated": [],
                "limit": 2147483647,
                "pts": 10,
                "recorded": []
            }),
            json!(null),
            json!({
                "disables": false,
                "invalidated": [],
                "limit": 10000,
                "pts": 10,
                "recorded": []
            }),
            json!(null),
            json!({"disables": false, "invalidated": [], "limit": 3, "pts": 10, "recorded": []}),
            json!(null),
            json!({"disables": false, "invalidated": [], "limit": null, "pts": 10, "recorded": []}),
            json!(null),
            json!(null),
            json!({
                "disables": false,
                "invalidated": ["c:401 -", "c:402 9"],
                "limit": 10000,
                "pts": 10,
                "recorded": []
            }),
            json!(null),
            json!({
                "disables": true,
                "invalidated": [],
                "limit": 10000,
                "pts": 10,
                "recorded": ["c:402 9"]
            }),
        ]
    );
}

#[test]
fn channels_reset_inline_are_recorded_once_and_dropped_only_with_their_own_marker() {
    let invalidated = observe(json!([{"kind":"invalidated"}]));
    let results = run(
        json!({}),
        seeded(),
        vec![
            json!({"op":"record","channels":[["c:400",5],["c:401",null]]}),
            invalidated.clone(),
            json!({"op":"record","channels":[["c:400",8],["c:402",2]],"ahead":true}),
            invalidated.clone(),
            json!({"op":"record","channels":[["c:400",9]]}),
            invalidated.clone(),
            json!({"op":"invalidate","channels":[["c:400",5,0],["c:403",1,3],["c:401",null,0]]}),
            json!({"op":"drop","peers":["c:400","c:403"]}),
            invalidated.clone(),
            json!({"op":"drop","peers":["c:499"]}),
            json!({"op":"drop","peers":[]}),
            invalidated.clone(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!(null),
            json!([["c:400 5 0", "c:401 - 0"]]),
            json!(null),
            json!([["c:400 5 0", "c:401 - 0", "c:402 2 0"]]),
            json!(null),
            json!([["c:400 5 0", "c:401 - 0", "c:402 2 0"]]),
            json!(null),
            json!(null),
            json!([["c:403 1 3", "c:401 - 0"]]),
            json!(null),
            json!(null),
            json!([["c:403 1 3", "c:401 - 0"]]),
        ]
    );
}
