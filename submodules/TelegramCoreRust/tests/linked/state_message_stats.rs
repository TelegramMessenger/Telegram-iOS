use serde_json::{json, Value};

type Bytes = Vec<u8>;
const MESSAGE: &str = "stats.getMessageStats";
const POLL: &str = "stats.getPollStats";
const GRAPH: &str = "stats.loadAsyncGraph";
const CHANNEL: i64 = 2 << 32;
const HOURLY: &str = r#"{"columns":[["x",1000,3601000,9000000],["y",1,2,3]],"types":{}}"#;
const SINGLE: &str = r#"{"columns":[["x",5000],["y",1]],"types":{}}"#;
const PLAIN: &str = r#"{"columns":[["y",1,2]]}"#;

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
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn pending(token: &str) -> Bytes {
    [words(&[0x4a27eb2d]), text(token)].concat()
}
fn failed(error: &str) -> Bytes {
    [words(&[0xbedc9822]), text(error)].concat()
}
fn loaded(data: &str, zoom: Option<&str>) -> Bytes {
    [
        words(&[0x8ea464b6, zoom.is_some() as u32, 0x7d748d04]),
        text(data),
        zoom.map(text).unwrap_or_default(),
    ]
    .concat()
}
fn message_stats(views: Bytes, reactions: Bytes) -> Bytes {
    [words(&[0x7fe91c14]), views, reactions].concat()
}
fn poll_stats(votes: Bytes) -> Bytes {
    [words(&[0x2999beed]), votes].concat()
}
fn message_request(id: i64, msg: u32) -> Bytes {
    [
        words(&[0xb6e0a3f5, 0, 0xf35aec28]),
        long(id),
        long(id + 2000),
        words(&[msg]),
    ]
    .concat()
}
fn poll_request(id: i64, msg: u32) -> Bytes {
    [
        words(&[0xc27dfa68, 0, 0x27bcbbfc]),
        long(id),
        long(id + 2000),
        words(&[msg]),
    ]
    .concat()
}
fn graph_request(token: &str, x: Option<i64>) -> Bytes {
    [
        words(&[0x621d5fa0, x.is_some() as u32]),
        text(token),
        x.map(long).unwrap_or_default(),
    ]
    .concat()
}
fn channel(id: i64, datacenter: Option<i32>) -> Value {
    json!({"id": CHANNEL + id, "hash": id + 2000, "dc": datacenter})
}
fn run(peers: Value, messages: Value, replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    let input = json!({"peers": peers, "messages": messages, "replies": replies, "methods": methods, "actions": actions});
    crate::common::batch("linked-state_message_stats", &[input])
        .pop()
        .unwrap()
}
fn op(name: &str, peer: i64, id: u32) -> Value {
    json!({"op": name, "peer": CHANNEL + peer, "id": id})
}

#[test]
fn message_statistics_combine_stored_counters_with_the_graph_step() {
    let answer = run(
        json!([channel(1, Some(2)), channel(2, Some(4)), channel(3, None)]),
        json!([
            {"peer": CHANNEL + 1, "id": 7, "views": 100, "forwards": 4, "reactions": [3, 5]},
            {"peer": CHANNEL + 1, "id": 8},
            {"peer": CHANNEL + 2, "id": 9, "views": 2},
            {"peer": CHANNEL + 3, "id": 10, "views": 2}
        ]),
        json!({
            (MESSAGE): [
                "STATS_UNAVAILABLE",
                message_stats(loaded(HOURLY, Some("zoom")), pending("reaction-token")),
                message_stats(loaded(SINGLE, None), failed("NO_DATA")),
                message_stats(loaded(PLAIN, None), pending(""))
            ],
            (GRAPH): [loaded(SINGLE, None), "GRAPH_INVALID_RELOAD"]
        }),
        json!([
            op("message", 1, 7),
            {"op": "nextMessage"},
            {"op": "messageDetail", "graph": ["loaded", "zoom", HOURLY], "x": 3601000},
            {"op": "messageDetail", "graph": ["pending", "later"], "x": 5},
            {"op": "messageDetail", "graph": ["empty"], "x": 5},
            op("message", 1, 8),
            {"op": "nextMessage"},
            op("message", 2, 9),
            {"op": "nextMessage"},
            op("message", 3, 10),
            {"op": "settleMessage"},
            op("message", 1, 99),
            {"op": "settleMessage"},
            {"op": "equality"}
        ]),
    );
    let failure = json!(["failed", "An error occured. Please try again later."]);
    assert_eq!(
        answer["trace"],
        json!([
            null,
            [
                100,
                4,
                8,
                ["loaded", "zoom", HOURLY],
                3600,
                ["pending", "reaction-token"]
            ],
            ["loaded", null, SINGLE],
            null,
            null,
            null,
            [
                0,
                0,
                0,
                ["loaded", null, SINGLE],
                86400,
                ["failed", "NO_DATA"]
            ],
            null,
            [2, 0, 0, ["loaded", null, PLAIN], 86400, failure],
            null,
            null,
            null,
            null,
            [
                [true, false, false, false, false, false, false],
                [true, false],
                [1, 2, 3, ["failed", "x"], 4, ["empty"]]
            ]
        ])
    );
    assert_eq!(
        answer["payloads"],
        json!({
            (MESSAGE): [message_request(1, 7), message_request(1, 7), message_request(1, 8), message_request(2, 9)],
            (GRAPH): [graph_request("zoom", Some(3601000)), graph_request("later", Some(5))]
        })
    );
}

#[test]
fn poll_statistics_load_a_deferred_votes_graph_once_requested() {
    let answer = run(
        json!([
            channel(1, Some(2)),
            channel(2, Some(4)),
            channel(3, Some(0)),
            channel(4, None)
        ]),
        json!([]),
        json!({
            (POLL): [
                "POLL_UNAVAILABLE",
                poll_stats(pending("votes")),
                poll_stats(loaded(SINGLE, Some("deeper"))),
                poll_stats(failed("NO_VOTES")),
                poll_stats(loaded(PLAIN, None)),
                poll_stats(pending(""))
            ],
            (GRAPH): [loaded(HOURLY, None), loaded(PLAIN, None), "GRAPH_INVALID_RELOAD"]
        }),
        json!([
            op("poll", 1, 5),
            {"op": "nextPoll"},
            {"op": "votes"},
            {"op": "nextPoll"},
            op("poll", 2, 6),
            {"op": "nextPoll"},
            {"op": "votes"},
            {"op": "pollDetail", "graph": ["loaded", "deeper", SINGLE], "x": 5000},
            {"op": "pollDetail", "graph": ["pending", "gone"], "x": 1},
            {"op": "pollDetail", "graph": ["empty"], "x": 1},
            op("poll", 3, 7),
            {"op": "nextPoll"},
            op("poll", 4, 8),
            {"op": "nextPoll"},
            op("poll", 1, 9),
            {"op": "nextPoll"},
            {"op": "votes"},
            {"op": "settlePoll"},
            op("poll", 9, 1),
            {"op": "settlePoll"}
        ]),
    );
    assert_eq!(
        answer["trace"],
        json!([
            null,
            ["pending", "votes"],
            null,
            ["loaded", null, HOURLY],
            null,
            ["loaded", "deeper", SINGLE],
            null,
            ["loaded", null, PLAIN],
            null,
            null,
            null,
            ["failed", "NO_VOTES"],
            null,
            ["loaded", null, PLAIN],
            null,
            ["failed", "An error occured. Please try again later."],
            null,
            ["failed", "An error occured. Please try again later."],
            null,
            null
        ])
    );
    assert_eq!(
        answer["payloads"],
        json!({
            (POLL): [
                poll_request(1, 5),
                poll_request(1, 5),
                poll_request(2, 6),
                poll_request(3, 7),
                poll_request(4, 8),
                poll_request(1, 9)
            ],
            (GRAPH): [graph_request("votes", None), graph_request("deeper", Some(5000)), graph_request("gone", Some(1))]
        })
    );
}
