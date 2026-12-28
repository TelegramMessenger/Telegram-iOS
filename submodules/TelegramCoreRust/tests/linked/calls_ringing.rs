use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
const RECEIVED: &str = "phone.receivedCall";
const ACCEPT: &str = "phone.acceptCall";
const DISCARD: &str = "phone.discardCall";

const HANGUP: u32 = 0x57adc690;
const BUSY: u32 = 0xfaf7e8c9;
const DISCONNECT: u32 = 0xe095c1a0;
const MISSED: u32 = 0x85e42301;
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

fn waiting(id: i64) -> Vec<u8> {
    wire([
        words(&[0xc5226f17, 0]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(ADMIN as i64),
        long(1000),
        protocol(92, &["5.0.0"]),
    ])
}

fn accepted_update(id: i64, versions: &[&str]) -> Vec<u8> {
    wire([
        words(&[0x3660c311, 0]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(ADMIN as i64),
        long(1000),
        blob(&theirs()),
        protocol(92, versions),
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

fn empty(id: i64) -> Vec<u8> {
    wire([words(&[0x5366c915]), long(id)])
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

fn received_request(id: i64) -> Vec<u8> {
    wire([words(&[0x17d54f61]), peer_input(id)])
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

fn ring(name: &str, video: bool) -> Value {
    json!({"id":name,"peer":ADMIN,"video":video,"videoPossible":true,"source":null,"others":[]})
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

fn plain(id: i64) -> Value {
    active(
        id,
        shared(),
        vec![first_connection()],
        [json!(null), json!(false), json!(false)],
    )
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

fn scenario(powers: Value, replies: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"users":[ADMIN],"powers":powers,"prime":hex(PRIME),"replies":replies,"maxLayer":92,
        "versions":[["5.0.0",false],["7.0.0",true]],"actions":actions,"methods":methods})
}

fn standard(replies: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    scenario(powers(mine(), shared()), replies, actions, methods)
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-calls_ringing", &[input]).remove(0)
}

fn run_all(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_ringing", inputs)
}

#[test]
fn declining_a_ringing_call_maps_each_reason_and_the_current_call_type() {
    let cases = [
        (700, "hangUp", HANGUP, json!("hungUp"), false),
        (701, "busy", BUSY, json!("busy"), false),
        (
            702,
            "disconnect",
            DISCONNECT,
            json!(["error", "disconnected"]),
            true,
        ),
        (703, "missed", MISSED, json!("missed"), true),
    ];
    let mut actions = vec![plain_op("watchRinging")];
    for (id, reason, _, _, video) in &cases {
        let name = id.to_string();
        actions.extend([
            named(&name, *id),
            update(requested(*id, false, &hash())),
            op("watch", &name),
            json!({"op":"callType","id":name,"video":video}),
            plain_op("ringing"),
            drop_call(&name, reason),
            drop_call(&name, reason),
            wait(&name, "terminated"),
        ]);
    }
    actions.extend([
        named("s", 704),
        update(requested(704, false, &hash())),
        op("watch", "s"),
        json!({"op":"dropStable","stable":9999,"reason":"busy"}),
        json!({"op":"dropStable","stable":704,"reason":"busy"}),
        json!({"op":"dropStable","stable":704,"reason":"busy"}),
        wait("s", "terminated"),
        drop_call("nobody", "busy"),
        op("accept", "nobody"),
        json!({"op":"send","id":"nobody","data":[1]}),
        op("conference", "nobody"),
        json!({"op":"callType","id":"nobody","video":true}),
        plain_op("unwatchRinging"),
        plain_op("release_manager"),
    ]);
    let result = run(standard(
        json!({(DISCARD):vec![updates(&[]);5]}),
        actions,
        &[DISCARD],
    ));
    let mut trace = Vec::new();
    let mut rings = vec![json!([])];
    let mut sent = Vec::new();
    for (id, _, code, reason, video) in &cases {
        let name = id.to_string();
        trace.push(json!([ring(&name, *video)]));
        trace.push(session(
            &name,
            *id,
            *video,
            true,
            terminated(*id, reason.clone(), 0),
        ));
        rings.push(json!([ring(&name, false)]));
        rings.push(json!([]));
        sent.push(discard_request(*id, *video, 0, *code));
    }
    trace.push(session(
        "s",
        704,
        false,
        true,
        terminated(704, json!("busy"), 0),
    ));
    rings.push(json!([ring("s", false)]));
    rings.push(json!([]));
    sent.push(discard_request(704, false, 0, BUSY));
    assert_eq!(result["trace"], json!(trace));
    assert_eq!(result["ringing"], json!(rings));
    assert_eq!(result["payloads"][DISCARD], json!(sent));
    assert_eq!(
        result["watch"]["s"],
        json!([
            session("s", 704, false, true, json!(["ringing"])),
            gone("s", json!(null), false, true, json!(["dropping", "busy"])),
            session("s", 704, false, true, terminated(704, json!("busy"), 0)),
        ])
    );
}

#[test]
fn a_remote_discard_ends_the_call_from_every_incoming_state() {
    let cases: [(i64, Option<u32>, u32, Value, u32); 6] = [
        (720, Some(BUSY), 0, json!("busy"), 0),
        (
            721,
            Some(DISCONNECT),
            1 << 2,
            json!(["error", "disconnected"]),
            1,
        ),
        (722, Some(HANGUP), 1 << 3, json!("hungUp"), 2),
        (723, Some(MISSED), 0, json!("missed"), 0),
        (724, None, 0, json!("hungUp"), 0),
        (725, Some(MIGRATE), 0, json!(null), 0),
    ];
    let mut actions = vec![plain_op("watchRinging")];
    for (id, reason, flags, _, _) in &cases {
        let name = id.to_string();
        actions.extend([named(&name, *id), update(requested(*id, false, &hash()))]);
        actions.push(op("watch", &name));
        if *id == 721 {
            actions.extend([op("accept", &name), requests(ACCEPT, 1)]);
        }
        if *id == 722 {
            actions.extend([
                op("accept", &name),
                requests(ACCEPT, 2),
                json!({"op":"settle","ms":100}),
            ]);
        }
        if *id == 723 {
            actions.extend([op("accept", &name), wait(&name, "active")]);
        }
        actions.extend([
            update(discarded(*id, *flags, *reason)),
            update(discarded(*id, 0, Some(BUSY))),
            update(phone(*id).bytes()),
            update(waiting(*id)),
            drop_call(&name, "hangUp"),
            op("state", &name),
        ]);
    }
    actions.extend([
        update(discarded(9999, 0, None)),
        update(empty(720)),
        update(phone(9999).bytes()),
        update(waiting(9999)),
        update(accepted_update(9999, &["5.0.0"])),
    ]);
    let result = run(standard(
        json!({(DH):[dh(),dh(),dh()],
            (ACCEPT):[{"hold":"a","value":phone(721).reply()},phone_reply(waiting(722)),phone(723).reply()]}),
        actions,
        &[DISCARD],
    ));
    let trace = result["trace"].as_array().unwrap();
    let mut expected = Vec::new();
    for (id, _, _, reason, options) in &cases {
        let name = id.to_string();
        if *id == 723 {
            expected.push(session(&name, *id, false, true, plain(*id)));
        }
        let state = if *id == 725 {
            gone(&name, json!(id), false, true, json!(["switched", "move"]))
        } else {
            session(
                &name,
                *id,
                false,
                true,
                terminated(*id, reason.clone(), *options),
            )
        };
        expected.push(state);
    }
    assert_eq!(trace, &expected);
    assert_eq!(result["payloads"][DISCARD], json!([]));
    let mut rings = vec![json!([])];
    for (id, ..) in &cases {
        rings.push(json!([ring(&id.to_string(), false)]));
        rings.push(json!([]));
    }
    assert_eq!(result["ringing"], json!(rings));
}

#[test]
fn an_accepted_update_for_an_incoming_call_disconnects_it() {
    let actions = vec![
        named("a", 730),
        update(requested(730, false, &hash())),
        op("watch", "a"),
        update(accepted_update(730, &["5.0.0"])),
        wait("a", "terminated"),
        named("b", 731),
        update(requested(731, false, &hash())),
        op("watch", "b"),
        update(accepted_update(731, &["1.0.0"])),
        wait("b", "terminated"),
    ];
    let result = run(standard(
        json!({(DISCARD):[updates(&[]),updates(&[])]}),
        actions,
        &[DISCARD],
    ));
    let done = |name: &str, id| {
        session(
            name,
            id,
            false,
            true,
            terminated(id, json!(["error", "disconnected"]), 0),
        )
    };
    assert_eq!(result["trace"], json!([done("a", 730), done("b", 731)]));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([
            discard_request(730, false, 0, DISCONNECT),
            discard_request(731, false, 0, DISCONNECT)
        ])
    );
}

#[test]
fn a_rejected_receipt_marks_the_call_missed_and_forgets_it() {
    let actions = vec![
        named("a", 740),
        op("watch", "a"),
        plain_op("watchRinging"),
        update(requested(740, false, &hash())),
        watched("a", 2),
        op("unwatch", "a"),
        op("watch", "a"),
        update(requested(740, false, &hash())),
        json!({"op":"settle","ms":100}),
    ];
    let unwatched = vec![
        plain_op("watchRinging"),
        update(requested(741, false, &hash())),
        requests(RECEIVED, 1),
        json!({"op":"awaitRinging","count":0}),
        named("b", 741),
        op("watch", "b"),
        update(requested(741, false, &hash())),
        requests(RECEIVED, 2),
        json!({"op":"awaitRinging","count":1}),
    ];
    let result = run_all(&[
        standard(
            json!({(RECEIVED):["CALL_PEER_INVALID", ok()]}),
            actions,
            &[RECEIVED],
        ),
        standard(
            json!({(RECEIVED):["CALL_PEER_INVALID", ok()]}),
            unwatched,
            &[RECEIVED],
        ),
    ]);
    let missed = gone(
        "a",
        json!(null),
        false,
        true,
        json!(["terminated", null, "missed", 0]),
    );
    assert_eq!(result[0]["trace"], json!([]));
    assert_eq!(
        result[0]["watch"]["a"],
        json!([
            session("a", 740, false, true, json!(["ringing"])),
            missed,
            session("a", 740, false, true, json!(["ringing"])),
        ])
    );
    assert_eq!(
        result[0]["payloads"][RECEIVED],
        json!([received_request(740), received_request(740)])
    );
    assert_eq!(result[1]["trace"], json!([[], [ring("b", false)]]));
    assert_eq!(
        result[1]["watch"]["b"],
        json!([session("b", 741, false, true, json!(["ringing"]))])
    );
}

#[test]
fn signaling_data_waits_for_a_receiver_and_is_delivered_in_order() {
    let data = |id: i64, value: u8| json!({"op":"signal","stable":id,"data":[value]});
    let receive = |tag: &str| json!({"op":"receive","id":"a","tag":tag});
    let actions = vec![
        named("a", 750),
        data(750, 1),
        data(750, 2),
        receive("early"),
        update(requested(750, false, &hash())),
        receive("first"),
        data(750, 3),
        data(751, 9),
        json!({"op":"stopReceive","tag":"first"}),
        json!({"op":"stopReceive","tag":"early"}),
        data(750, 4),
        data(750, 5),
        receive("second"),
        data(750, 6),
    ];
    let result = run(standard(json!({}), actions, &[]));
    assert_eq!(
        result["signals"],
        json!({"first":[[[1],[2]],[[3]]],"second":[[[4],[5]],[[6]]]})
    );
}

#[test]
fn dropping_every_call_discards_each_ringing_one() {
    let actions = vec![
        named("a", 760),
        named("b", 761),
        update(requested(760, false, &hash())),
        update(requested(761, true, &hash())),
        op("watch", "a"),
        op("watch", "b"),
        plain_op("ringing"),
        plain_op("dropAll"),
        wait("a", "terminated"),
        wait("b", "terminated"),
        plain_op("ringing"),
    ];
    let result = run(standard(
        json!({(DISCARD):[updates(&[]),updates(&[])]}),
        actions,
        &[DISCARD],
    ));
    assert_eq!(
        result["trace"],
        json!([
            [ring("a", false), ring("b", true)],
            session("a", 760, false, true, terminated(760, json!("hungUp"), 0)),
            session("b", 761, true, true, terminated(761, json!("hungUp"), 0)),
            []
        ])
    );
    let mut sent: Vec<Vec<u8>> =
        serde_json::from_value(result["payloads"][DISCARD].clone()).unwrap();
    sent.sort();
    let mut expected = vec![
        discard_request(760, false, 0, HANGUP),
        discard_request(761, true, 0, HANGUP),
    ];
    expected.sort();
    assert_eq!(sent, expected);
}
