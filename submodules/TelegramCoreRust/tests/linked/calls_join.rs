use serde_json::{json, Value};

const CALL: i64 = 900;
const HASH: i64 = 901;
const SELF: i64 = 1000;

const JOIN: &str = "phone.joinGroupCall";
const POLL: &str = "phone.getGroupCallChainBlocks";
const GET: &str = "phone.getGroupCall";
const LIST: &str = "phone.getGroupParticipants";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn joined(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn call() -> Vec<u8> {
    joined(&[words(&[0xd8aa840f]), long(CALL), long(HASH)])
}

fn channel(id: i64, flags: u32) -> Vec<u8> {
    joined(&[
        words(&[0x7ad15240, flags | 1 << 8 | 1 << 13, 0]),
        long(id),
        long(id + 1000),
        blob(b"C"),
        words(&[0x37c1011c, 5]),
    ])
}

fn group(id: i64, flags: u32) -> Vec<u8> {
    joined(&[
        words(&[0x41cbf256, flags]),
        long(id),
        blob(b"G"),
        words(&[0x37c1011c, 3, 5, 1]),
    ])
}

fn peer(kind: &str, id: i64) -> Value {
    json!([kind, id])
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    joined(&[
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ])
}

fn chain(sub_chain: u32, blocks: &[&[u8]], next: u32) -> Vec<u8> {
    let blocks: Vec<Vec<u8>> = blocks.iter().map(|block| blob(block)).collect();
    joined(&[
        words(&[0xa477288f]),
        call(),
        words(&[sub_chain]),
        vector(&blocks),
        words(&[next]),
    ])
}

fn plain_call() -> Vec<u8> {
    joined(&[
        words(&[0xefb2b617, 0]),
        long(CALL),
        long(HASH),
        words(&[4, 3, 1]),
    ])
}

fn rich_call() -> Vec<u8> {
    let flags = 1 << 1
        | 1 << 2
        | 1 << 3
        | 1 << 5
        | 1 << 6
        | 1 << 7
        | 1 << 9
        | 1 << 12
        | 1 << 17
        | 1 << 18
        | 1 << 20
        | 1 << 21;
    joined(&[
        words(&[0xefb2b617, flags]),
        long(CALL),
        long(HASH),
        words(&[7]),
        blob(b"Talk"),
        words(&[40, 80, 6, 1]),
        long(15),
        words(&[0x59511722]),
        long(1),
    ])
}

fn call_update(call: Vec<u8>) -> Vec<u8> {
    joined(&[words(&[0x9d2216e0, 0]), call])
}

fn connection(params: &str) -> Vec<u8> {
    joined(&[words(&[0x0b783982, 0, 0x7d748d04]), blob(params.as_bytes())])
}

fn participant(flags: u32, id: i64, date: u32, source: u32) -> Vec<u8> {
    joined(&[
        words(&[0x2a3dc7ac, flags, 0x59511722]),
        long(id),
        words(&[date, source]),
    ])
}

fn video(endpoint: &str) -> Vec<u8> {
    joined(&[
        words(&[0x67753ac8, 0]),
        blob(endpoint.as_bytes()),
        vector(&[]),
    ])
}

fn filmed(flags: u32, id: i64, date: u32) -> Vec<u8> {
    joined(&[
        words(&[0x2a3dc7ac, flags | 1 << 6 | 1 << 14, 0x59511722]),
        long(id),
        words(&[date, 5]),
        video("cam"),
        video("screen"),
    ])
}

fn participants(rows: &[Vec<u8>]) -> Vec<u8> {
    joined(&[words(&[0xf2ebdb4e]), call(), vector(rows), words(&[2])])
}

fn fetched_call(flags: u32) -> Vec<u8> {
    joined(&[
        words(&[0x9e727aad, 0xefb2b617, flags]),
        long(CALL),
        long(HASH),
        words(&[2, 3, 1]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
    ])
}

fn discarded() -> Vec<u8> {
    joined(&[words(&[0x7780bcb4]), long(CALL), long(HASH), words(&[5])])
}

fn fetched_discarded() -> Vec<u8> {
    joined(&[
        words(&[0x9e727aad]),
        discarded(),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
    ])
}

fn listed() -> Vec<u8> {
    joined(&[
        words(&[0xf47751b6, 0]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
        words(&[1]),
    ])
}

fn step(name: &str, fields: Value) -> Value {
    let mut op = json!({"do":name,"id":CALL,"hash":HASH});
    for (key, value) in fields.as_object().unwrap() {
        op[key] = value.clone();
    }
    op
}

fn join(fields: Value, replies: Value) -> Value {
    let mut op = step("join", fields);
    op["replies"] = replies;
    op["watch"] = json!([POLL, JOIN]);
    op
}

fn answered(method: &str, reply: Vec<u8>) -> Value {
    json!([method, reply])
}

fn refusal(method: &str, error: &str) -> Value {
    json!([method, error])
}

fn poll_request() -> Value {
    json!([
        POLL,
        joined(&[words(&[0xee9f88a6]), call(), words(&[0, 0xffff_ffff, 1])])
    ])
}

fn join_request(flags: u32, join_as: Vec<u8>, extra: Vec<u8>) -> Value {
    json!([
        JOIN,
        joined(&[
            words(&[0x8fb53057, flags]),
            call(),
            join_as,
            extra,
            words(&[0x7d748d04]),
            blob(b"{}"),
        ])
    ])
}

fn myself() -> Vec<u8> {
    words(&[0x7da07ec9])
}

fn settle() -> Value {
    step("settle", json!({}))
}

fn cached() -> Value {
    step("cached", json!({}))
}

fn errored(name: &str) -> Value {
    json!(["error", name])
}

fn observe(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_join", inputs)
}

#[test]
fn an_encrypted_join_merges_the_connection_call_and_participants() {
    let key: Vec<u8> = (1..=32).collect();
    let success = updates(&[
        call_update(rich_call()),
        connection(r#"{"stream":true,"rtmp":true}"#),
        participants(&[
            filmed(1 | 1 << 2 | 1 << 15, 1, 200),
            participant(0, 999, 300, 8),
            filmed(1, SELF, 100),
        ]),
        chain(0, &[&[1]], 1),
        chain(1, &[&[2], &[3]], 4),
    ]);
    let poll = updates(&[chain(1, &[&[5]], 9), chain(0, &[&[7, 7], &[8]], 5)]);
    let observed = observe(&[json!({
        "users": [1, SELF],
        "chats": [channel(10, 1)],
        "cached": [{"peer":peer("channel", 10),"call":555}],
        "ops": [
            join(
                json!({"peer":peer("channel", 10),"admins":[peer("user", 1)],"e2e":{"key":key,"block":[6, 6]}}),
                json!([answered(POLL, poll), answered(JOIN, success), answered(GET, fetched_call(0)), answered(LIST, listed())])
            ),
            settle(),
            cached()
        ]
    })]);
    let extra = joined(&[key.clone(), blob(&[6, 6])]);
    assert_eq!(
        observed[0][0],
        json!([
            [{
                "call": [CALL, HASH, 7], "mode": "external", "params": r#"{"stream":true,"rtmp":true}"#,
                "creator": true, "admins": [1], "title": "Talk", "recording": 40, "schedule": 80,
                "video": true, "videoLimit": 6, "stream": true, "sendAs": 1, "sort": true,
                "muted": [true, true], "messages": [true, true, 15],
                "participants": [
                    [1, 5, 200, [true, false], "cam", "screen", null, false, true],
                    [SELF, 5, 100, [false, false], "", "", null, false, false]
                ],
                "e2e": [[1, [[1]]], [4, [[2], [3]]]]
            }, "completed"],
            [poll_request(), join_request(12, myself(), extra)],
            [[8]]
        ])
    );
    assert_eq!(
        observed[0][2],
        json!([
            [
                [[
                    [CALL, HASH, "Talk", null, false, true],
                    null,
                    [false, false]
                ]],
                "completed"
            ],
            []
        ])
    );
}

#[test]
fn an_encrypted_join_needs_a_chain_and_restarts_when_the_chain_moved() {
    let key = vec![9u8; 32];
    let bare = updates(&[call_update(plain_call()), connection("{}")]);
    let empty = updates(&[chain(0, &[], 3)]);
    let one = updates(&[chain(0, &[&[9]], 4)]);
    let e2e = json!({"peer":peer("channel", 10),"e2e":{"key":key,"block":[6]}});
    let observed = observe(&[
        json!({"chats":[channel(10, 0)],"ops":[
            join(e2e.clone(), json!([
                refusal(POLL, "GROUPCALL_INVALID"),
                answered(JOIN, bare),
                answered(GET, fetched_call(0)),
                answered(LIST, listed())
            ]))
        ]}),
        json!({"chats":[channel(10, 0)],"ops":[
            join(e2e, json!([
                answered(POLL, empty),
                refusal(JOIN, "CONF_WRITE_CHAIN_INVALID"),
                answered(POLL, one),
                refusal(JOIN, "GROUPCALL_PARTICIPANTS_TOO_MUCH")
            ]))
        ]}),
    ]);
    assert_eq!(
        observed[0],
        json!([[
            [errored("generic")],
            [poll_request(), join_request(4, myself(), vec![])],
            []
        ]])
    );
    let block = |value: u8| joined(&[key.clone(), blob(&[value])]);
    assert_eq!(
        observed[1],
        json!([[
            [errored("tooManyParticipants")],
            [
                poll_request(),
                poll_request(),
                join_request(12, myself(), block(6)),
                join_request(12, myself(), block(6))
            ],
            [null, [9]]
        ]])
    );
}

#[test]
fn join_refusals_forget_the_stale_call_or_identity() {
    let attempt = |kind: &str, id: i64, error: &str| {
        join(
            json!({"peer":peer(kind, id)}),
            json!([refusal(JOIN, error)]),
        )
    };
    let preset = |kind: &str, id: i64, call: i64| json!({"peer":peer(kind, id),"call":call,"joinAs":peer("user", 1)});
    let observed = observe(&[json!({
        "users": [1],
        "chats": [channel(10, 0), group(20, 0), group(21, 0), channel(11, 0), group(22, 0), channel(12, 0)],
        "cached": [
            preset("channel", 10, CALL), preset("group", 20, CALL), preset("group", 21, 555),
            preset("channel", 11, 555), preset("group", 22, CALL), preset("channel", 12, CALL)
        ],
        "ops": [
            attempt("channel", 10, "GROUPCALL_INVALID"),
            attempt("group", 20, "GROUPCALL_INVALID"),
            attempt("group", 21, "GROUPCALL_INVALID"),
            attempt("channel", 11, "GROUPCALL_INVALID"),
            attempt("group", 22, "JOIN_AS_PEER_INVALID"),
            attempt("channel", 12, "JOIN_AS_PEER_INVALID"),
            attempt("user", 1, "JOIN_AS_PEER_INVALID"),
            attempt("user", 1, "GROUPCALL_INVALID"),
            attempt("channel", 10, "GROUPCALL_ANONYMOUS_FORBIDDEN"),
            attempt("channel", 10, "SOMETHING_ELSE"),
            join(json!({"peer":peer("channel", 10),"joinAs":peer("user", 77)}), json!([])),
            join(json!({"joinAs":peer("user", 1)}), json!([refusal(JOIN, "JOIN_AS_PEER_INVALID")])),
            settle(),
            cached()
        ]
    })]);
    let plain = join_request(4, myself(), vec![]);
    let failed = |name: &str| json!([[errored(name)], [plain]]);
    let as_user = joined(&[words(&[0xdde8a54c]), long(1), long(1001)]);
    for (index, name) in [
        "generic",
        "generic",
        "generic",
        "generic",
        "invalidJoinAsPeer",
        "invalidJoinAsPeer",
        "invalidJoinAsPeer",
        "generic",
        "anonymousNotAllowed",
        "generic",
    ]
    .iter()
    .enumerate()
    {
        assert_eq!(observed[0][index], failed(name), "attempt {index}");
    }
    assert_eq!(observed[0][10], json!([[errored("generic")], []]));
    assert_eq!(
        observed[0][11],
        json!([
            [errored("invalidJoinAsPeer")],
            [join_request(4, as_user, vec![])]
        ])
    );
    let old = |call: i64| json!([call, call + 1, "old", null, true, false]);
    let me = 1;
    assert_eq!(
        observed[0][13],
        json!([
            [
                [
                    [null, me, [false, false]],
                    [null, me, [false, false]],
                    [old(555), me, [false, false]],
                    [old(555), me, [false, false]],
                    [old(CALL), null, [false, false]],
                    [old(CALL), null, [false, false]]
                ],
                "completed"
            ],
            []
        ])
    );
}

#[test]
fn a_plain_join_needs_the_call_the_connection_and_the_participant_list() {
    let attempt = |kind: &str, id: i64, reply: Vec<u8>, fetched: Value, extra: Value| {
        let mut op = join(
            json!({"peer":peer(kind, id),"joinAs":peer("user", 1)}),
            json!([answered(JOIN, reply), fetched, answered(LIST, listed())]),
        );
        for (key, value) in extra.as_object().unwrap() {
            op[key] = value.clone();
        }
        op
    };
    let good = |params: &str| updates(&[call_update(plain_call()), connection(params)]);
    let got = || answered(GET, fetched_call(0));
    let observed = observe(&[json!({
        "users": [1],
        "chats": [group(20, 1), group(21, 0), channel(10, 0)],
        "cached": [{"peer":peer("group", 20)}, {"peer":peer("group", 21)}, {"peer":peer("channel", 10)}],
        "ops": [
            attempt("group", 20, good(r#"{"stream":false}"#), got(), json!({})),
            attempt("group", 21, good("not json"), got(), json!({})),
            attempt("channel", 10, good(r#"{"stream":true}"#), got(), json!({"flag":true})),
            attempt("channel", 10, updates(&[call_update(plain_call())]), got(), json!({})),
            attempt("channel", 10, updates(&[connection("{}")]), got(), json!({})),
            attempt("channel", 10, good("{}"), refusal(GET, "CALL_REFUSED"), json!({})),
            attempt("channel", 10, updates(&[call_update(discarded()), connection("{}")]), got(), json!({})),
            attempt("channel", 10, good("{}"), answered(GET, fetched_discarded()), json!({})),
            settle(),
            cached()
        ]
    })]);
    let state = |index: usize| observed[0][index][0][0].clone();
    let summary = |index: usize| {
        let value = state(index);
        json!([
            value["mode"],
            value["creator"],
            value["admins"],
            value["stream"],
            value["sort"],
            value["participants"],
            value["e2e"]
        ])
    };
    assert_eq!(summary(0), json!(["rtc", true, [], false, false, [], null]));
    assert_eq!(
        summary(1),
        json!(["broadcast", false, [], false, false, [], null])
    );
    assert_eq!(
        summary(2),
        json!(["broadcast", false, [], false, false, [], null])
    );
    for index in 3..8 {
        assert_eq!(
            observed[0][index][0],
            json!([errored("generic")]),
            "{index}"
        );
    }
    let as_user = joined(&[words(&[0xdde8a54c]), long(1), long(1001)]);
    assert_eq!(observed[0][0][1], json!([join_request(4, as_user, vec![])]));
    let call = json!([CALL, HASH, null, null, false, false]);
    assert_eq!(
        observed[0][9],
        json!([
            [
                [
                    [call, 1, [false, false]],
                    [call, 1, [false, false]],
                    [call, 1, [false, false]]
                ],
                "completed"
            ],
            []
        ])
    );
}
