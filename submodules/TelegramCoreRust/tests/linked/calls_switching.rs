use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
const RECEIVED: &str = "phone.receivedCall";
const ACCEPT: &str = "phone.acceptCall";
const DISCARD: &str = "phone.discardCall";

const HANGUP: u32 = 0x57adc690;
const DISCONNECT: u32 = 0xe095c1a0;
const MIGRATE: u32 = 0x9fbbf1f7;

const KEY_ID: i64 = -6113554788775389024;
const ADMIN: u64 = 42;
const PEER_HASH: &str = "1a1ab528466e36d92ab1d52aa56515c027612c9b1ac6b6f40007d0b9f78fd397";
const VISUAL: &str = "9c5ef2f9536336eb4206d3d9bb6d13beaf05e426f896cd3ec120bb9fe4759c4b";

const PRIME: &str = concat!(
    "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f",
    "48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c37",
    "20fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f64",
    "2477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4",
    "a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754",
    "fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4",
    "e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f",
    "0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b",
);

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|index| u8::from_str_radix(&value[index..index + 2], 16).unwrap())
        .collect()
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire<const N: usize>(parts: [Vec<u8>; N]) -> Vec<u8> {
    parts.concat()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut bytes = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = value.len() as u32;
        words(&[254 | (length << 8)])
    };
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn text(value: &str) -> Vec<u8> {
    blob(value.as_bytes())
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire([words(&[0x1cb5c415, records.len() as u32]), records.concat()])
}

fn ok() -> Vec<u8> {
    words(&[0x997275b5])
}

fn mine() -> Vec<u8> {
    vec![0x41; 256]
}

fn theirs() -> Vec<u8> {
    vec![0x52; 256]
}

fn shared() -> Vec<u8> {
    vec![9; 256]
}

fn powers(public: Vec<u8>, key: Vec<u8>) -> Value {
    json!([[[0, 0, 0, 3], public], [theirs(), key]])
}

fn hash() -> Vec<u8> {
    hex(PEER_HASH)
}

fn dh() -> Vec<u8> {
    wire([
        words(&[0x2c221edd, 3]),
        blob(&hex(PRIME)),
        words(&[1]),
        blob(&[]),
    ])
}

fn protocol(max: u32, versions: &[&str]) -> Vec<u8> {
    let rows: Vec<_> = versions.iter().map(|value| text(value)).collect();
    wire([words(&[0xfc878fc8, 3, 65, max]), vector(&rows)])
}

fn requested(id: i64, video: bool, gahash: &[u8]) -> Vec<u8> {
    wire([
        words(&[0x14b0ed0c, if video { 1 << 6 } else { 0 }]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(ADMIN as i64),
        long(1000),
        blob(gahash),
        protocol(92, &["7.0.0", "5.0.0"]),
    ])
}

fn reflector(id: i64, tcp: bool, port: u32) -> Vec<u8> {
    wire([
        words(&[0x9cc123c7, tcp as u32]),
        long(id),
        text("1.2.3.4"),
        text("::1"),
        words(&[port]),
        blob(&[7, 8, 9]),
    ])
}

struct Call {
    id: i64,
    flags: u32,
    peer: Vec<u8>,
    fingerprint: i64,
    versions: Vec<&'static str>,
    connections: Vec<Vec<u8>>,
    custom: Option<&'static str>,
}

fn phone(id: i64) -> Call {
    Call {
        id,
        flags: 0,
        peer: theirs(),
        fingerprint: KEY_ID,
        versions: vec!["5.0.0"],
        connections: vec![reflector(11, false, 600)],
        custom: None,
    }
}

impl Call {
    fn bytes(&self) -> Vec<u8> {
        let custom = self
            .custom
            .map(|value| wire([words(&[0x7d748d04]), text(value)]))
            .unwrap_or_default();
        wire([
            words(&[
                0x30535af5,
                self.flags | if self.custom.is_some() { 1 << 7 } else { 0 },
            ]),
            long(self.id),
            long(self.id + 100),
            words(&[100]),
            long(ADMIN as i64),
            long(1000),
            blob(&self.peer),
            long(self.fingerprint),
            protocol(92, &self.versions),
            vector(&self.connections),
            words(&[1234]),
            custom,
        ])
    }

    fn reply(&self) -> Vec<u8> {
        wire([words(&[0xec82e140]), self.bytes(), vector(&[])])
    }
}

fn phone_reply(call: Vec<u8>) -> Vec<u8> {
    wire([words(&[0xec82e140]), call, vector(&[])])
}

fn discarded(id: i64, flags: u32, reason: Option<u32>) -> Vec<u8> {
    let mut bytes = wire([
        words(&[0x50ca4de1, flags | reason.is_some() as u32]),
        long(id),
    ]);
    if let Some(reason) = reason {
        bytes.extend(words(&[reason]));
        if reason == MIGRATE {
            bytes.extend(text("move"));
        }
    }
    bytes
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}

fn peer_input(id: i64) -> Vec<u8> {
    wire([words(&[0x1e36fded]), long(id), long(id + 100)])
}

fn discard_request(id: i64, video: bool, duration: u32, reason: u32) -> Vec<u8> {
    wire([
        words(&[0xb2cbc1c0, video as u32]),
        peer_input(id),
        words(&[duration, reason]),
        long(0),
    ])
}

fn session(name: &str, id: i64, video: bool, possible: bool, state: Value) -> Value {
    json!({"id":name,"stable":id,"outgoing":false,"video":video,"videoPossible":possible,"state":state})
}

fn gone(name: &str, id: Value, video: bool, possible: bool, state: Value) -> Value {
    json!({"id":name,"stable":id,"outgoing":false,"video":video,"videoPossible":possible,"state":state})
}

fn terminated(id: i64, reason: Value, options: u32) -> Value {
    json!(["terminated", [id, id + 100], reason, options])
}

fn first_connection() -> Value {
    json!(["reflector", 11, "1.2.3.4", "::1", false, 600, [7, 8, 9]])
}

fn active(id: i64, key: Vec<u8>, connections: Vec<Value>, rest: [Value; 3]) -> Value {
    let [custom, p2p, conference] = rest;
    json!([
        "active",
        [id, id + 100],
        key,
        hex(VISUAL),
        connections,
        92,
        "5.0.0",
        custom,
        p2p,
        conference
    ])
}

fn op(name: &str, id: &str) -> Value {
    json!({"op":name,"id":id})
}

fn named(id: &str, stable: i64) -> Value {
    json!({"op":"name","id":id,"stable":stable})
}

fn update(bytes: Vec<u8>) -> Value {
    json!({"op":"update","call":bytes,"quiet":true})
}

fn reported(bytes: Vec<u8>) -> Value {
    json!({"op":"update","call":bytes})
}

fn drop_call(id: &str, reason: &str) -> Value {
    json!({"op":"drop","id":id,"reason":reason})
}

fn wait(id: &str, kind: &str) -> Value {
    json!({"op":"await","id":id,"kind":kind})
}

fn watched(id: &str, count: usize) -> Value {
    json!({"op":"watched","id":id,"count":count})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn plain_op(name: &str) -> Value {
    json!({ "op": name })
}

fn clock(now: u32) -> Value {
    json!({"op":"clock","now":now})
}

fn scenario(powers: Value, replies: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"users":[ADMIN],"powers":powers,"prime":hex(PRIME),"replies":replies,"maxLayer":92,
        "versions":[["5.0.0",false],["7.0.0",true]],"actions":actions,"methods":methods})
}

fn standard(replies: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    scenario(powers(mine(), shared()), replies, actions, methods)
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-calls_switching", &[input]).remove(0)
}

const CREATE: &str = "phone.createConferenceCall";
const EXPORT: &str = "phone.exportGroupCallInvite";

fn group_update(discarded: bool) -> Vec<u8> {
    let call = if discarded {
        wire([words(&[0x7780bcb4]), long(900), long(901), words(&[5])])
    } else {
        wire([
            words(&[0xefb2b617, 0]),
            long(900),
            long(901),
            words(&[1, 30, 1]),
        ])
    };
    updates(&[wire([words(&[0x9d2216e0, 0]), call])])
}

fn invite_link() -> Vec<u8> {
    wire([words(&[0x204bd158]), text("https://t.me/call/abc")])
}

fn held(tag: &str, value: Vec<u8>) -> Value {
    json!({"hold":tag,"value":value})
}

fn release(tag: &str) -> Value {
    json!({"op":"release","tag":tag})
}

fn settle() -> Value {
    json!({"op":"settle","ms":150})
}

fn ringing_call(id: i64, video: bool) -> Vec<Value> {
    vec![
        named("c", id),
        op("watch", "c"),
        reported(requested(id, video, &hash())),
        requests(RECEIVED, 1),
    ]
}

fn answer() -> Vec<Value> {
    vec![op("accept", "c"), wait("c", "active")]
}

fn replies(id: i64, create: Vec<Value>, export: Vec<Value>, discards: usize) -> Value {
    json!({(DH):[dh()],(RECEIVED):[ok()],(ACCEPT):[phone_reply(phone(id).bytes())],
        (CREATE):create,(EXPORT):export,(DISCARD):vec![updates(&[]);discards]})
}

fn migrate_request(id: i64, video: bool) -> Vec<u8> {
    wire([
        words(&[0xb2cbc1c0, video as u32]),
        peer_input(id),
        words(&[0, MIGRATE]),
        text("abc"),
        long(0),
    ])
}

fn create_request() -> Vec<u8> {
    words(&[0x7d0444bb, 0, 0])
}

fn export_request() -> Vec<u8> {
    wire([words(&[0xe6aa647f, 1, 0xd8aa840f]), long(900), long(901)])
}

fn masked(payloads: &Value) -> Value {
    let mut rows: Vec<Vec<u8>> = serde_json::from_value(payloads.clone()).unwrap();
    for row in &mut rows {
        row[8..12].fill(0);
    }
    json!(rows)
}

fn states(result: &Value) -> Vec<Value> {
    result["watch"]["c"]
        .as_array()
        .unwrap()
        .iter()
        .map(|session| session["state"].clone())
        .collect()
}

fn batch(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_switching", inputs)
}

#[test]
fn an_active_call_moves_into_a_conference_exactly_once() {
    let mut actions = ringing_call(700, true);
    actions.extend(answer());
    actions.extend([
        op("conference", "c"),
        requests(CREATE, 1),
        op("conference", "c"),
        release("create"),
        wait("c", "switched"),
        op("conference", "c"),
        drop_call("c", "hangUp"),
        plain_op("dropAll"),
        settle(),
        op("state", "c"),
    ]);
    let result = run(standard(
        replies(
            700,
            vec![held("create", group_update(false))],
            vec![json!(invite_link())],
            1,
        ),
        actions,
        &[CREATE, EXPORT, DISCARD],
    ));
    let on = active(
        700,
        shared(),
        vec![first_connection()],
        [json!(null), json!(false), json!(false)],
    );
    assert_eq!(
        result["watch"]["c"],
        json!([
            session("c", 700, true, true, json!(["ringing"])),
            session("c", 700, true, true, json!(["accepting"])),
            session("c", 700, true, true, on),
            gone(
                "c",
                json!(null),
                true,
                true,
                json!(["dropping", ["switched", "abc"]])
            ),
            gone("c", json!(null), true, true, json!(["switched", "abc"])),
        ])
    );
    assert_eq!(
        masked(&result["payloads"][CREATE]),
        json!([create_request()])
    );
    assert_eq!(result["payloads"][EXPORT], json!([export_request()]));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([migrate_request(700, true)])
    );
}

#[test]
fn a_conference_that_cannot_be_created_disconnects_the_call() {
    let cases = [
        (json!("GROUPCALL_FORBIDDEN"), vec![]),
        (json!(updates(&[])), vec![]),
        (json!(group_update(true)), vec![]),
        (json!(group_update(false)), vec![json!("GROUPCALL_INVALID")]),
    ];
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(create, export)| {
            let mut actions = ringing_call(710, false);
            actions.extend(answer());
            actions.extend([clock(1334), op("conference", "c"), watched("c", 5)]);
            standard(
                replies(710, vec![create.clone()], export.clone(), 1),
                actions,
                &[EXPORT, DISCARD],
            )
        })
        .collect();
    for (result, (_, export)) in batch(&inputs).iter().zip(&cases) {
        assert_eq!(
            states(result)[3..],
            [
                json!(["dropping", ["error", "disconnected"]]),
                terminated(710, json!(["error", "disconnected"]), 0)
            ]
        );
        let exported = vec![export_request(); export.len()];
        assert_eq!(result["payloads"][EXPORT], json!(exported));
        assert_eq!(
            result["payloads"][DISCARD],
            json!([discard_request(710, false, 100, DISCONNECT)])
        );
    }
}

#[test]
fn only_an_active_call_can_start_a_conference() {
    let mut actions = vec![named("c", 720), op("conference", "c")];
    actions.extend(ringing_call(720, false));
    actions.extend([op("conference", "c"), op("conference", "unknown"), settle()]);
    actions.extend(answer());
    actions.extend([op("conference", "c"), wait("c", "switched")]);
    let result = run(standard(
        replies(
            720,
            vec![json!(group_update(false))],
            vec![json!(invite_link())],
            1,
        ),
        actions,
        &[CREATE, DISCARD],
    ));
    assert_eq!(
        masked(&result["payloads"][CREATE]),
        json!([create_request()])
    );
    assert_eq!(
        result["payloads"][DISCARD],
        json!([migrate_request(720, false)])
    );
}

#[test]
fn hanging_up_while_the_conference_is_being_created_wins_over_the_switch() {
    let cases = [
        (true, group_update(false), vec![json!(invite_link())]),
        (false, group_update(false), vec![json!(invite_link())]),
        (true, updates(&[]), vec![]),
        (false, updates(&[]), vec![]),
    ];
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(watching, create, export)| {
            let mut actions = ringing_call(730, false);
            actions.remove(1);
            if *watching {
                actions.push(op("watch", "c"));
            }
            actions.extend(answer());
            actions.extend([
                clock(1334),
                op("conference", "c"),
                requests(CREATE, 1),
                drop_call("c", "hangUp"),
                requests(DISCARD, 1),
                settle(),
                release("create"),
                requests(EXPORT, if *watching { export.len() } else { 0 }),
                settle(),
            ]);
            standard(
                replies(730, vec![held("create", create.clone())], export.clone(), 1),
                actions,
                &[EXPORT, DISCARD],
            )
        })
        .collect();
    for (result, (watching, _, export)) in batch(&inputs).iter().zip(&cases) {
        if *watching {
            assert_eq!(
                states(result)[3..],
                [
                    json!(["dropping", "hungUp"]),
                    terminated(730, json!("hungUp"), 0)
                ]
            );
        }
        let exported = vec![export_request(); if *watching { export.len() } else { 0 }];
        assert_eq!(result["payloads"][EXPORT], json!(exported));
        assert_eq!(
            result["payloads"][DISCARD],
            json!([discard_request(730, false, 100, HANGUP)])
        );
    }
}

#[test]
fn a_remote_migration_reports_the_conference_slug() {
    let mut actions = ringing_call(740, false);
    actions.extend(answer());
    actions.extend([
        update(discarded(740, 1 << 2, Some(MIGRATE))),
        watched("c", 4),
        drop_call("c", "hangUp"),
        settle(),
    ]);
    let result = run(standard(
        replies(740, vec![], vec![], 0),
        actions,
        &[DISCARD],
    ));
    assert_eq!(states(&result)[3..], [json!(["switched", "move"])]);
    assert_eq!(result["payloads"][DISCARD], json!([]));
}

#[test]
fn group_call_references_and_termination_reasons_compare_by_value() {
    let inputs = [
        wire([words(&[0xd8aa840f]), long(5), long(-6)]),
        wire([words(&[0xfe06823f]), text("abc")]),
        words(&[0x8c10603f, 7]),
    ];
    let mut actions: Vec<Value> = inputs
        .iter()
        .map(|call| json!({"op":"reference","call":call}))
        .collect();
    actions.push(plain_op("reasons"));
    let result = run(standard(json!({}), actions, &[]));
    let matrix: Vec<Vec<bool>> = (0..7)
        .map(|row| (0..7).map(|column| row == column).collect())
        .collect();
    assert_eq!(
        result["trace"],
        json!([[5, -6, inputs[0]], null, null, matrix, [0, 1, 2]])
    );
}
