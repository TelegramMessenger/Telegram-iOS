use serde_json::{json, Value};

const CALL: i64 = 900;
const HASH: i64 = 901;
const GET: &str = "phone.getGroupCall";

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

fn full_id(namespace: i64, id: i64) -> i64 {
    (namespace << 32) | id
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

fn step(name: &str, fields: Value) -> Value {
    let mut op = json!({"do":name,"id":CALL,"hash":HASH});
    for (key, value) in fields.as_object().unwrap() {
        op[key] = value.clone();
    }
    op
}

fn answered(method: &str, reply: Vec<u8>) -> Value {
    json!([method, reply])
}

fn refusal(method: &str, error: &str) -> Value {
    json!([method, error])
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
    crate::common::batch("linked-calls_lifecycle", inputs)
}

#[test]
fn call_lifecycle_writes_the_cached_call_of_channels_and_groups() {
    let create = "phone.createGroupCall";
    let start = "phone.startScheduledGroupCall";
    let subscribe = "phone.toggleGroupCallStartSubscription";
    let join_as = "phone.saveDefaultGroupCallJoinAs";
    let with = |name: &str, kind: &str, id: i64, replies: Value, fields: Value| {
        let mut op = step(name, fields);
        op["peer"] = peer(kind, id);
        op["replies"] = replies;
        op
    };
    let announced = |method: &str| json!([answered(method, updates(&[call_update(rich_call())]))]);
    let silent = |method: &str| json!([answered(method, updates(&[]))]);
    let preset = |kind: &str, id: i64| json!({"peer":peer(kind, id),"call":555});
    let base = |ops: Vec<Value>| {
        json!({
            "users": [1],
            "chats": [channel(10, 0), group(20, 0)],
            "cached": [preset("channel", 10), preset("group", 20)],
            "ops": ops
        })
    };
    let true_reply = || json!([answered(join_as, words(&[0x997275b5]))]);
    let observed = observe(&[
        base(vec![
            with(
                "current",
                "channel",
                10,
                json!([answered(GET, fetched_call(0))]),
                json!({}),
            ),
            with(
                "current",
                "group",
                20,
                json!([answered(GET, fetched_call(0))]),
                json!({}),
            ),
            with(
                "current",
                "user",
                1,
                json!([answered(GET, fetched_call(0))]),
                json!({}),
            ),
            cached(),
        ]),
        base(vec![
            with("create", "channel", 10, announced(create), json!({})),
            with("create", "group", 20, announced(create), json!({})),
            with("create", "user", 1, announced(create), json!({})),
            with("create", "channel", 10, silent(create), json!({})),
            cached(),
        ]),
        base(vec![
            with("startScheduled", "channel", 10, announced(start), json!({})),
            with("startScheduled", "group", 20, announced(start), json!({})),
            with("startScheduled", "user", 1, announced(start), json!({})),
            with("startScheduled", "channel", 10, silent(start), json!({})),
            cached(),
        ]),
        base(vec![
            with(
                "subscribe",
                "channel",
                10,
                announced(subscribe),
                json!({"flag":true}),
            ),
            with(
                "subscribe",
                "group",
                20,
                announced(subscribe),
                json!({"flag":false}),
            ),
            with(
                "subscribe",
                "user",
                1,
                announced(subscribe),
                json!({"flag":true}),
            ),
            with(
                "subscribe",
                "channel",
                10,
                silent(subscribe),
                json!({"flag":true}),
            ),
            settle(),
            cached(),
        ]),
        base(vec![
            with(
                "joinAs",
                "channel",
                10,
                true_reply(),
                json!({"joinAs":peer("user", 1)}),
            ),
            with(
                "joinAs",
                "group",
                20,
                true_reply(),
                json!({"joinAs":peer("channel", 10)}),
            ),
            with(
                "joinAs",
                "user",
                1,
                true_reply(),
                json!({"joinAs":peer("group", 20)}),
            ),
            with(
                "joinAs",
                "channel",
                10,
                json!([]),
                json!({"joinAs":peer("user", 77)}),
            ),
            cached(),
        ]),
    ]);
    let done = json!([[[CALL, 0], "completed"], []]);
    assert_eq!(observed[0][0], done);
    assert_eq!(observed[0][1], done);
    assert_eq!(observed[0][2], done);
    let fetched = json!([CALL, HASH, null, null, true, false]);
    let untouched = |call: Value| json!([call, null, [false, false]]);
    assert_eq!(
        observed[0][3],
        json!([
            [
                [untouched(fetched.clone()), untouched(fetched)],
                "completed"
            ],
            []
        ])
    );
    let info = json!([[[CALL, HASH], "completed"], []]);
    let generic = json!([[errored("generic")], []]);
    let announced_call = json!([CALL, HASH, "Talk", 80, false, true]);
    let written = json!([
        [
            [untouched(announced_call.clone()), untouched(announced_call)],
            "completed"
        ],
        []
    ]);
    let started_call = json!([CALL, HASH, "Talk", null, false, true]);
    let started = json!([
        [
            [untouched(started_call.clone()), untouched(started_call)],
            "completed"
        ],
        []
    ]);
    for (scenario, stored) in [(1, &written), (2, &started)] {
        for index in 0..3 {
            assert_eq!(observed[scenario][index], info, "{scenario} {index}");
        }
        assert_eq!(observed[scenario][3], generic, "{scenario}");
        assert_eq!(observed[scenario][4], *stored, "{scenario}");
    }
    let valued = json!([["value", "completed"], []]);
    for index in 0..3 {
        assert_eq!(observed[3][index], valued, "{index}");
    }
    assert_eq!(observed[3][3], generic);
    let optimistic = json!([CALL, HASH, "Talk", 80, true, true]);
    assert_eq!(
        observed[3][5],
        json!([
            [
                [
                    untouched(optimistic),
                    untouched(json!([CALL, HASH, "Talk", 80, false, true]))
                ],
                "completed"
            ],
            []
        ])
    );
    for index in 0..3 {
        assert_eq!(observed[4][index], json!([["completed"], []]), "{index}");
    }
    assert_eq!(observed[4][3], generic);
    let kept = json!([555, 556, "old", null, true, false]);
    assert_eq!(
        observed[4][4],
        json!([
            [
                [
                    [kept, 1, [false, false]],
                    [kept, full_id(2, 10), [false, false]]
                ],
                "completed"
            ],
            []
        ])
    );
}

#[test]
fn stopping_a_call_clears_the_cached_call_and_the_voice_chat_flags() {
    let discard = "phone.discardGroupCall";
    let stop = |kind: &str, id: i64, reply: Value| {
        let mut op = step("stop", json!({}));
        op["peer"] = peer(kind, id);
        op["replies"] = json!([[discard, reply]]);
        op["watch"] = json!([discard]);
        op
    };
    let preset =
        |kind: &str, id: i64| json!({"peer":peer(kind, id),"call":CALL,"joinAs":peer("user", 1)});
    let active = 1 << 23 | 1 << 24;
    let observed = observe(&[json!({
        "users": [1],
        "chats": [channel(10, active), group(20, active), channel(11, active)],
        "cached": [preset("channel", 10), preset("group", 20), preset("channel", 11)],
        "ops": [
            cached(),
            stop("channel", 10, json!(updates(&[]))),
            stop("group", 20, json!(updates(&[]))),
            stop("channel", 11, json!("CALL_REFUSED")),
            stop("user", 1, json!(updates(&[]))),
            cached()
        ]
    })]);
    let request = joined(&[words(&[0x7a777135]), call()]);
    let done = json!([["completed"], [[discard, request]]]);
    let on = json!([[CALL, HASH, "old", null, true, false], 1, [true, true]]);
    assert_eq!(observed[0][0], json!([[[on, on, on], "completed"], []]));
    assert_eq!(observed[0][1], done);
    assert_eq!(observed[0][2], done);
    assert_eq!(
        observed[0][3],
        json!([[errored("generic")], [[discard, request]]])
    );
    assert_eq!(observed[0][4], done);
    let off = json!([null, null, [false, false]]);
    assert_eq!(observed[0][5], json!([[[off, off, on], "completed"], []]));
}

#[test]
fn conference_invitations_return_the_service_message_or_explain_the_refusal() {
    let invite = "phone.inviteConferenceCallParticipant";
    let attempt = |user: i64, replies: Value| {
        let mut op = step("invite", json!({}));
        op["peer"] = peer("user", user);
        op["replies"] = replies;
        op["watch"] = json!([invite]);
        op
    };
    let message = joined(&[
        words(&[0x1f2b0afd, 0x7a800e0a, 1 << 1, 31, 0x59511722]),
        long(1),
        words(&[100, 0x2ffe2f7a, 0]),
        long(CALL),
        words(&[2, 1]),
    ]);
    let observed = observe(&[json!({
        "users": [1],
        "ops": [
            attempt(1, json!([answered(invite, updates(&[message]))])),
            attempt(1, json!([answered(invite, updates(&[]))])),
            attempt(1, json!([refusal(invite, "USER_PRIVACY_RESTRICTED")])),
            attempt(1, json!([refusal(invite, "CALL_REFUSED")])),
            attempt(77, json!([]))
        ]
    })]);
    let request = joined(&[
        words(&[0xbcf22685, 0]),
        call(),
        words(&[0xf21158c6]),
        long(1),
        long(1001),
    ]);
    let sent = |events: Value| json!([events, [[invite, request]]]);
    assert_eq!(
        observed[0],
        json!([
            sent(json!([[1, 0, 31], "completed"])),
            sent(json!([errored("generic")])),
            sent(json!([["error", "privacy", 1]])),
            sent(json!([errored("generic")])),
            [[errored("generic")], []]
        ])
    );
}

#[test]
fn key_pairs_compare_by_identifier_and_the_exact_public_key() {
    let key = |last: u8| {
        let mut bytes = vec![7u8; 31];
        bytes.push(last);
        bytes
    };
    let observed = observe(&[json!({"ops":[
        step("keys", json!({"pairs":[
            [[1, key(1)], [1, key(1)]],
            [[1, key(1)], [2, key(1)]],
            [[1, key(1)], [1, key(2)]],
            [[1, key(1)], [1, vec![7u8; 31]]],
            [[1, key(1)], [1, vec![7u8; 33]]]
        ]}))
    ]})]);
    assert_eq!(
        observed[0],
        json!([[[[true, false, false, null, null], "completed"], []]])
    );
}

#[test]
fn invitations_identities_and_inline_refreshes_handle_non_user_peers() {
    let identities = "phone.getGroupCallJoinAs";
    let forbidden = joined(&[words(&[0x6592a1a7]), long(30), blob(b"F")]);
    let answer = joined(&[
        words(&[0xafe5623f]),
        vector(&[]),
        vector(&[forbidden]),
        vector(&[]),
    ]);
    let discarded = joined(&[
        words(&[0x9e727aad, 0x7780bcb4]),
        long(CALL),
        long(HASH),
        words(&[45]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
    ]);
    let with = |name: &str, kind: &str, id: i64, replies: Value| {
        let mut op = step(name, json!({}));
        op["peer"] = peer(kind, id);
        op["replies"] = replies;
        op
    };
    let observed = observe(&[json!({
        "users": [1],
        "chats": [channel(10, 0)],
        "ops": [
            with("inviteToCall", "channel", 10, json!([])),
            with("inviteToCall", "user", 77, json!([])),
            with("displayAs", "channel", 10, json!([answered(identities, answer)])),
            with("forwardedCall", "user", 1, json!([answered(GET, discarded)]))
        ]
    })]);
    let generic = json!([[errored("generic")], []]);
    assert_eq!(observed[0][0], generic);
    assert_eq!(observed[0][1], generic);
    assert_eq!(
        observed[0][2],
        json!([[[(1i64 << 32) | 30], "completed"], []])
    );
    assert_eq!(
        observed[0][3],
        json!([["refreshed", "completed", [1, "sig", 45]], []])
    );
}
