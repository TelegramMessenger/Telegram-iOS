use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
const RECEIVED: &str = "phone.receivedCall";
const ACCEPT: &str = "phone.acceptCall";
const DISCARD: &str = "phone.discardCall";
const SIGNAL: &str = "phone.sendSignalingData";

const HANGUP: u32 = 0x57adc690;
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

fn webrtc(id: i64, flags: u32) -> Vec<u8> {
    wire([
        words(&[0x635fe375, flags]),
        long(id),
        text("5.6.7.8"),
        text("::2"),
        words(&[3478]),
        text("user"),
        text("secret"),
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

fn too_long() -> Vec<u8> {
    words(&[0xe317af7e])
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

fn accept_request(id: i64) -> Vec<u8> {
    wire([
        words(&[0x3bd2b4a0]),
        peer_input(id),
        blob(&mine()),
        protocol(92, &["7.0.0", "5.0.0"]),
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

fn rung(name: &str, id: i64, video: bool) -> Value {
    json!({"ringing":[ring(name, video)],"session":session(name, id, video, true, json!(["ringing"]))})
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
    crate::common::batch("linked-calls_accepting", &[input]).remove(0)
}

#[test]
fn an_incoming_video_call_rings_is_confirmed_and_hangs_up_with_server_options() {
    let mut call = phone(500);
    call.flags = 1 << 5 | 1 << 8;
    call.custom = Some("{\"a\":1}");
    call.connections = vec![reflector(11, true, 600), webrtc(12, 1), webrtc(13, 2)];
    let mut again = phone(500);
    again.connections = vec![reflector(99, false, 1)];
    let discard_reply = updates(&[
        wire([words(&[0x2661bf09]), long(1), blob(&[1])]),
        wire([words(&[0xab0f6b1e]), empty(500)]),
        wire([words(&[0xab0f6b1e]), discarded(500, 1 << 2 | 1 << 3, None)]),
    ]);
    let actions = vec![
        named("c", 500),
        op("watch", "c"),
        plain_op("watchRinging"),
        reported(requested(500, true, &hash())),
        reported(requested(500, true, &hash())),
        requests(RECEIVED, 1),
        op("accept", "c"),
        op("accept", "c"),
        requests(ACCEPT, 1),
        json!({"op":"settle","ms":100}),
        op("state", "c"),
        update(waiting(500)),
        update(call.bytes()),
        wait("c", "active"),
        update(again.bytes()),
        json!({"op":"send","id":"c","data":[1,2,3]}),
        requests(SIGNAL, 1),
        clock(5000),
        drop_call("c", "hangUp"),
        watched("c", 7),
        drop_call("c", "hangUp"),
        json!({"op":"send","id":"c","data":[4]}),
        op("unwatch", "c"),
        op("watch", "c"),
        plain_op("ringing"),
    ];
    let result = run(standard(
        json!({(DH):[dh()],(RECEIVED):[ok()],(ACCEPT):[phone_reply(waiting(500))],
            (SIGNAL):[ok()],(DISCARD):[discard_reply.clone()]}),
        actions,
        &[DH, RECEIVED, ACCEPT, SIGNAL, DISCARD],
    ));
    let connections = vec![
        json!(["reflector", 11, "1.2.3.4", "::1", true, 600, [7, 8, 9]]),
        json!(["webrtc", 12, false, true, "5.6.7.8", "::2", 3478, "user", "secret"]),
        json!(["webrtc", 13, true, false, "5.6.7.8", "::2", 3478, "user", "secret"]),
    ];
    let on = active(
        500,
        shared(),
        connections,
        [json!("{\"a\":1}"), json!(true), json!(true)],
    );
    let accepting = session("c", 500, true, true, json!(["accepting"]));
    let live = session("c", 500, true, false, on);
    let dropping = gone("c", json!(null), true, false, json!(["dropping", "hungUp"]));
    let done = session("c", 500, true, false, terminated(500, json!("hungUp"), 3));
    assert_eq!(
        result["trace"],
        json!([rung("c", 500, true), null, accepting, live, []])
    );
    assert_eq!(
        result["watch"],
        json!({"c":[
            session("c",500,true,true,json!(["ringing"])),
            accepting, accepting, live, live, dropping, done
        ]})
    );
    assert_eq!(result["ringing"], json!([[], [ring("c", true)], []]));
    assert_eq!(
        result["powers"],
        json!([[0, 256, 0, true], [1, 256, 0, true]])
    );
    assert_eq!(result["updates"], json!([discard_reply]));
    assert_eq!(result["payloads"][DH], json!([words(&[0x26cf8950, 0, 0])]));
    assert_eq!(result["payloads"][RECEIVED], json!([received_request(500)]));
    assert_eq!(result["payloads"][ACCEPT], json!([accept_request(500)]));
    assert_eq!(
        result["payloads"][SIGNAL],
        json!([wire([
            words(&[0xff7a9383]),
            peer_input(500),
            blob(&[1, 2, 3])
        ])])
    );
    assert_eq!(
        result["payloads"][DISCARD],
        json!([discard_request(500, true, 3766, HANGUP)])
    );
}

#[test]
fn an_immediate_accept_answer_activates_without_checking_the_fingerprint() {
    let ids = [501, 502, 503];
    let mut actions = Vec::new();
    let mut accept = Vec::new();
    for (index, (id, reason)) in ids.iter().zip(["busy", "disconnect", "missed"]).enumerate() {
        let name = format!("c{index}");
        let mut call = phone(*id);
        call.fingerprint = 1;
        call.custom = Some("{\"b\":2}");
        accept.push(call.reply());
        actions.extend([
            named(&name, *id),
            update(requested(*id, false, &hash())),
            op("accept", &name),
            wait(&name, "active"),
            clock(2000),
            op("watch", &name),
            drop_call(&name, reason),
            wait(&name, "terminated"),
        ]);
    }
    let result = run(standard(
        json!({(DH):[dh(),dh(),dh()],(ACCEPT):accept,
            (DISCARD):[too_long(), updates(&[]), "DISCARD_FAILED"]}),
        actions,
        &[DISCARD],
    ));
    let mut trace = Vec::new();
    for (index, (id, reason)) in ids
        .iter()
        .zip([
            json!("hungUp"),
            json!(["error", "disconnected"]),
            json!("missed"),
        ])
        .enumerate()
    {
        let name = format!("c{index}");
        let mut on = plain(*id);
        on[7] = json!("{\"b\":2}");
        trace.push(session(&name, *id, false, true, on));
        trace.push(session(&name, *id, false, true, terminated(*id, reason, 0)));
    }
    assert_eq!(result["trace"], json!(trace));
    assert_eq!(result["updates"], json!([too_long(), updates(&[])]));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([
            discard_request(501, false, 766, HANGUP),
            discard_request(502, false, 766, DISCONNECT),
            discard_request(503, false, 0, MISSED),
        ])
    );
}

#[test]
fn every_rejected_accept_answer_abandons_the_call_as_hung_up() {
    let mut mismatched = phone(999);
    mismatched.id = 999;
    let mut versionless = phone(604);
    versionless.versions = vec![];
    let mut unsafe_peer = phone(605);
    unsafe_peer.peer = vec![2];
    let good = phone(606);
    let answers = vec![
        json!("ACCEPT_FAILED"),
        json!(phone_reply(empty(601))),
        json!(mismatched.reply()),
        json!(versionless.reply()),
        json!(unsafe_peer.reply()),
        json!(good.reply()),
        json!(phone_reply(requested(607, false, &hash()))),
        json!(phone_reply(accepted_update(608, &["5.0.0"]))),
        json!(phone_reply(discarded(609, 0, None))),
    ];
    let ids = [600, 601, 602, 604, 605, 606, 607, 608, 609];
    let mut actions = Vec::new();
    for id in ids {
        let name = id.to_string();
        let gahash = if id == 606 { vec![0; 32] } else { hash() };
        actions.extend([
            named(&name, id),
            update(requested(id, false, &gahash)),
            op("watch", &name),
            op("accept", &name),
            wait(&name, "terminated"),
        ]);
    }
    let result = run(standard(
        json!({(DH):vec![dh();9],(ACCEPT):answers,(DISCARD):vec![updates(&[]);9]}),
        actions,
        &[ACCEPT, DISCARD],
    ));
    let trace: Vec<_> = ids
        .iter()
        .map(|id| {
            session(
                &id.to_string(),
                *id,
                false,
                true,
                terminated(*id, json!("hungUp"), 0),
            )
        })
        .collect();
    assert_eq!(result["trace"], json!(trace));
    assert_eq!(
        result["payloads"][ACCEPT],
        json!(ids.map(accept_request).to_vec())
    );
    assert_eq!(
        result["payloads"][DISCARD],
        json!(ids.map(|id| discard_request(id, false, 0, HANGUP)).to_vec())
    );
}

#[test]
fn an_unsafe_own_public_value_never_reaches_the_server() {
    let actions = vec![
        named("c", 610),
        update(requested(610, false, &hash())),
        op("watch", "c"),
        op("accept", "c"),
        wait("c", "terminated"),
    ];
    let result = run(scenario(
        powers(vec![2], shared()),
        json!({(DH):[dh()],(DISCARD):[updates(&[])]}),
        actions,
        &[ACCEPT, DISCARD],
    ));
    assert_eq!(
        result["trace"],
        json!([session(
            "c",
            610,
            false,
            true,
            terminated(610, json!("hungUp"), 0)
        )])
    );
    assert_eq!(result["payloads"][ACCEPT], json!([]));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([discard_request(610, false, 0, HANGUP)])
    );
    assert_eq!(result["powers"], json!([[0, 256, 0, true]]));
}

#[test]
fn a_confirmation_update_is_verified_before_the_call_becomes_active() {
    let mut unsafe_peer = phone(620);
    unsafe_peer.peer = vec![1];
    let mut wrong_fingerprint = phone(621);
    wrong_fingerprint.fingerprint = 5;
    let mut versionless = phone(622);
    versionless.versions = vec![];
    let bad_hash = phone(623);
    let mut video = phone(624);
    video.versions = vec!["7.0.0"];
    let calls = [unsafe_peer, wrong_fingerprint, versionless, bad_hash, video];
    let mut actions = Vec::new();
    for call in &calls {
        let name = call.id.to_string();
        let gahash = if call.id == 623 { vec![0; 32] } else { hash() };
        actions.extend([
            named(&name, call.id),
            update(requested(call.id, false, &gahash)),
            op("watch", &name),
            op("accept", &name),
            json!({"op":"requests","method":ACCEPT,"count":call.id - 619}),
            json!({"op":"settle","ms":100}),
            update(call.bytes()),
            wait(
                &name,
                if call.id == 624 {
                    "active"
                } else {
                    "terminated"
                },
            ),
        ]);
    }
    let accept: Vec<_> = calls
        .iter()
        .map(|call| phone_reply(waiting(call.id)))
        .collect();
    let result = run(standard(
        json!({(DH):vec![dh();5],(ACCEPT):accept,(DISCARD):vec![updates(&[]);4]}),
        actions,
        &[DISCARD],
    ));
    let mut trace: Vec<_> = [620, 621, 622, 623]
        .iter()
        .map(|id| {
            session(
                &id.to_string(),
                *id,
                false,
                true,
                terminated(*id, json!("hungUp"), 0),
            )
        })
        .collect();
    let mut on = plain(624);
    on[6] = json!("7.0.0");
    trace.push(session("624", 624, false, true, on));
    assert_eq!(result["trace"], json!(trace));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([620, 621, 622, 623]
            .map(|id| discard_request(id, false, 0, HANGUP))
            .to_vec())
    );
}

#[test]
fn dropping_while_accepting_or_awaiting_confirmation_aborts() {
    let actions = vec![
        named("a", 710),
        update(requested(710, false, &hash())),
        op("watch", "a"),
        op("accept", "a"),
        requests(ACCEPT, 1),
        drop_call("a", "missed"),
        json!({"op":"release","tag":"late"}),
        wait("a", "terminated"),
        json!({"op":"settle","ms":100}),
        op("state", "a"),
        named("b", 711),
        update(requested(711, false, &hash())),
        op("watch", "b"),
        op("accept", "b"),
        requests(ACCEPT, 2),
        json!({"op":"settle","ms":100}),
        drop_call("b", "disconnect"),
        wait("b", "terminated"),
    ];
    let result = run(standard(
        json!({(DH):[dh(),dh()],(ACCEPT):[{"hold":"late","value":phone(710).reply()},phone_reply(waiting(711))],
            (DISCARD):[updates(&[]),updates(&[])]}),
        actions,
        &[DISCARD],
    ));
    let done = |name: &str, id| session(name, id, false, true, terminated(id, json!("hungUp"), 0));
    assert_eq!(
        result["trace"],
        json!([done("a", 710), done("a", 710), done("b", 711)])
    );
    assert_eq!(
        result["payloads"][DISCARD],
        json!([
            discard_request(710, false, 0, HANGUP),
            discard_request(711, false, 0, HANGUP)
        ])
    );
}
