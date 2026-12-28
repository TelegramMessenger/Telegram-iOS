use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
const DISCARD: &str = "phone.discardCall";
const SIGNAL: &str = "phone.sendSignalingData";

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

fn update(bytes: Vec<u8>) -> Value {
    json!({"op":"update","call":bytes,"quiet":true})
}

fn drop_call(id: &str, reason: &str) -> Value {
    json!({"op":"drop","id":id,"reason":reason})
}

fn watched(id: &str, count: usize) -> Value {
    json!({"op":"watched","id":id,"count":count})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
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
    crate::common::batch("linked-calls_dialing", &[input]).remove(0)
}

const REQUEST: &str = "phone.requestCall";
const CONFIRM: &str = "phone.confirmCall";

const CALLER_VISUAL: &str = "0fc9f1c972894e5ef8fa6aa1369480ffc8d7e8b2522173a9061459567a2f5759";
const PUBLIC_HASH: &str = "e075f2f51cad23d0537186cfcd50f911ea954f9c2e32a437f45327f1b7899bbb";

fn waiting_since(id: i64, date: Option<u32>) -> Vec<u8> {
    let mut bytes = wire([
        words(&[0xc5226f17, date.is_some() as u32]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(ADMIN as i64),
        long(1000),
        protocol(92, &["5.0.0"]),
    ]);
    if let Some(date) = date {
        bytes.extend(words(&[date]));
    }
    bytes
}

fn request(id: &str, video: bool, enable: bool) -> Value {
    json!({"op":"request","id":id,"peer":ADMIN,"video":video,"enableVideo":enable})
}

fn request_call(video: bool, versions: &[&str]) -> Vec<u8> {
    wire([
        words(&[0x42ff96ed, video as u32, 0xf21158c6]),
        long(ADMIN as i64),
        long(ADMIN as i64 + 1000),
        words(&[0]),
        blob(&hex(PUBLIC_HASH)),
        protocol(92, versions),
    ])
}

fn confirm_call(id: i64, key_id: i64, version: &str) -> Vec<u8> {
    wire([
        words(&[0x2efe1722]),
        peer_input(id),
        blob(&mine()),
        long(key_id),
        protocol(92, &[version]),
    ])
}

fn masked(payloads: &Value, offset: usize) -> Value {
    let mut rows: Vec<Vec<u8>> = serde_json::from_value(payloads.clone()).unwrap();
    for row in &mut rows {
        row[offset..offset + 4].fill(0);
    }
    json!(rows)
}

fn outgoing(name: &str, id: Value, video: bool, possible: bool, state: Value) -> Value {
    json!({"id":name,"stable":id,"outgoing":true,"video":video,"videoPossible":possible,"state":state})
}

fn requesting(name: &str, id: Value, ringing: bool) -> Value {
    outgoing(name, id, false, true, json!(["requesting", ringing]))
}

fn live(id: i64, key: Vec<u8>, visual: &str) -> Value {
    let mut state = plain(id);
    state[2] = json!(key);
    state[3] = json!(hex(visual));
    state
}

fn ended(reason: Value) -> Value {
    json!(["terminated", null, reason, 0])
}

#[test]
fn an_outgoing_call_rings_is_confirmed_and_is_disconnected_by_a_repeated_answer() {
    let answer = accepted_update(600, &["5.0.0", "7.0.0"]);
    let mut confirmed = phone(600);
    confirmed.fingerprint = 1;
    confirmed.versions = vec!["7.0.0"];
    let actions = vec![
        json!({"op":"signal","stable":600,"data":[1]}),
        op("watch", "o"),
        request("o", false, true),
        json!({"op":"receive","id":"o","tag":"r"}),
        requests(REQUEST, 1),
        json!({"op":"release","tag":"request"}),
        watched("o", 2),
        update(waiting_since(600, None)),
        update(waiting_since(600, Some(5))),
        update(waiting_since(600, Some(6))),
        json!({"op":"send","id":"o","data":[2]}),
        json!({"op":"signal","stable":600,"data":[3]}),
        op("accept", "o"),
        update(answer.clone()),
        watched("o", 5),
        clock(1334),
        update(answer.clone()),
        watched("o", 7),
    ];
    let result = run(standard(
        json!({(DH):[dh()],
            (REQUEST):[{"hold":"request","value":phone_reply(requested(600, false, &hash()))}],
            (CONFIRM):[confirmed.reply()],(DISCARD):[updates(&[])]}),
        actions,
        &[DH, REQUEST, CONFIRM, SIGNAL, DISCARD],
    ));
    let mut on = live(600, shared(), CALLER_VISUAL);
    on[6] = json!("7.0.0");
    assert_eq!(result["trace"], json!(["o"]));
    assert_eq!(
        result["watch"]["o"],
        json!([
            requesting("o", json!(null), false),
            requesting("o", json!(600), false),
            requesting("o", json!(600), true),
            requesting("o", json!(600), true),
            outgoing("o", json!(600), false, true, on),
            outgoing(
                "o",
                json!(null),
                false,
                true,
                json!(["dropping", ["error", "disconnected"]])
            ),
            outgoing(
                "o",
                json!(600),
                false,
                true,
                terminated(600, json!(["error", "disconnected"]), 0)
            ),
        ])
    );
    assert_eq!(result["signals"], json!({"r":[[[1]],[[3]]]}));
    assert_eq!(
        result["powers"],
        json!([[0, 256, 0, true], [1, 256, 0, true]])
    );
    assert_eq!(
        masked(&result["payloads"][REQUEST], 28),
        json!([request_call(false, &["7.0.0", "5.0.0"])])
    );
    assert_eq!(
        result["payloads"][CONFIRM],
        json!([confirm_call(600, KEY_ID, "7.0.0")])
    );
    assert_eq!(result["payloads"][SIGNAL], json!([]));
    assert_eq!(
        result["payloads"][DISCARD],
        json!([discard_request(600, false, 100, DISCONNECT)])
    );
}

#[test]
fn request_answers_and_errors_map_to_their_session_states() {
    let failures: [(&str, Value, bool, Value); 6] = [
        (
            "a",
            json!("PARTICIPANT_VERSION_OUTDATED"),
            true,
            json!(["error", "notSupported", true]),
        ),
        (
            "b",
            json!("USER_PRIVACY_RESTRICTED"),
            false,
            json!(["error", "privacy"]),
        ),
        (
            "c",
            json!({"code":406,"text":"UPDATE_APP_TO_CALL"}),
            false,
            json!(["error", "server", "UPDATE_APP_TO_CALL"]),
        ),
        (
            "d",
            json!("CALL_OCCUPY_FAILED"),
            false,
            json!(["error", "generic"]),
        ),
        (
            "e",
            json!(phone_reply(empty(1))),
            false,
            json!(["error", "generic"]),
        ),
        (
            "f",
            json!(phone_reply(discarded(1, 0, None))),
            false,
            json!(["error", "generic"]),
        ),
    ];
    let mut replies: Vec<Value> = failures.iter().map(|row| row.1.clone()).collect();
    replies.push(json!(phone_reply(waiting_since(610, Some(9)))));
    replies.push(json!(phone_reply(waiting_since(611, None))));
    let mut actions = Vec::new();
    for (name, _, video, _) in &failures {
        actions.extend([
            op("watch", name),
            request(name, *video, false),
            watched(name, 2),
        ]);
    }
    actions.extend([
        op("watch", "missing"),
        json!({"op":"request","id":"missing","peer":999,"video":false,"enableVideo":false}),
        watched("missing", 2),
        json!({"op":"versions","versions":[["2.0.0",true]]}),
        op("watch", "g"),
        request("g", false, false),
        watched("g", 2),
        op("watch", "h"),
        request("h", false, false),
        watched("h", 2),
        update(waiting_since(611, Some(3))),
        watched("h", 3),
    ]);
    let result = run(standard(
        json!({(DH):vec![dh();9],(REQUEST):replies}),
        actions,
        &[REQUEST],
    ));
    for (name, _, video, reason) in &failures {
        assert_eq!(
            result["watch"][name],
            json!([
                outgoing(
                    name,
                    json!(null),
                    *video,
                    *video,
                    json!(["requesting", false])
                ),
                outgoing(name, json!(null), *video, *video, ended(reason.clone())),
            ])
        );
    }
    let missing = |state| outgoing("missing", json!(null), false, false, state);
    assert_eq!(
        result["watch"]["missing"],
        json!([
            missing(json!(["requesting", false])),
            missing(ended(json!(["error", "generic"])))
        ])
    );
    let other = |name: &str, id: Value, ringing: bool| {
        outgoing(name, id, false, false, json!(["requesting", ringing]))
    };
    assert_eq!(
        result["watch"]["g"],
        json!([other("g", json!(null), false), other("g", json!(610), true)])
    );
    assert_eq!(
        result["watch"]["h"],
        json!([
            other("h", json!(null), false),
            other("h", json!(611), false),
            other("h", json!(611), true)
        ])
    );
    let mut expected: Vec<_> = failures
        .iter()
        .map(|row| request_call(row.2, &["7.0.0", "5.0.0"]))
        .collect();
    expected.extend([
        request_call(false, &["2.0.0"]),
        request_call(false, &["2.0.0"]),
    ]);
    assert_eq!(masked(&result["payloads"][REQUEST], 28), json!(expected));
}

#[test]
fn an_unsafe_outgoing_public_value_fails_before_requesting() {
    let actions = vec![
        op("watch", "o"),
        request("o", false, false),
        watched("o", 2),
    ];
    let result = run(scenario(
        powers(vec![2], shared()),
        json!({(DH):[dh()]}),
        actions,
        &[REQUEST],
    ));
    assert_eq!(
        result["watch"]["o"][1]["state"],
        ended(json!(["error", "generic"]))
    );
    assert_eq!(result["payloads"][REQUEST], json!([]));
}

#[test]
fn cancelling_before_the_request_is_answered_hangs_up_locally() {
    let actions = vec![
        request("o", false, false),
        op("watch", "o"),
        requests(REQUEST, 1),
        drop_call("o", "busy"),
        json!({"op":"release","tag":"late"}),
        json!({"op":"settle","ms":100}),
        op("state", "o"),
        op("unwatch", "o"),
        op("watch", "o"),
        request("p", false, false),
        requests(REQUEST, 2),
        drop_call("p", "hangUp"),
        op("watch", "p"),
    ];
    let result = run(standard(
        json!({(DH):[dh(),dh()],
            (REQUEST):[{"hold":"late","value":phone_reply(requested(620, false, &hash()))}]}),
        actions,
        &[DISCARD],
    ));
    let done = outgoing("o", json!(null), false, false, ended(json!("hungUp")));
    assert_eq!(result["trace"], json!(["o", done, "p"]));
    assert_eq!(
        result["watch"],
        json!({"o":[
            outgoing("o", json!(null), false, false, json!(["requesting", false])),
            done
        ]})
    );
    assert_eq!(result["payloads"][DISCARD], json!([]));
}

#[test]
fn dropping_an_unanswered_call_reports_it_as_missed_unless_disconnected() {
    let cases = [
        ("hangUp", MISSED, json!("missed"), true),
        ("busy", MISSED, json!("missed"), false),
        (
            "disconnect",
            DISCONNECT,
            json!(["error", "disconnected"]),
            false,
        ),
        ("missed", MISSED, json!("missed"), false),
    ];
    let mut actions = Vec::new();
    let mut replies = Vec::new();
    for (index, (reason, _, _, video)) in cases.iter().enumerate() {
        let name = index.to_string();
        let id = 630 + index as i64;
        replies.push(phone_reply(requested(id, false, &hash())));
        actions.extend([
            op("watch", &name),
            request(&name, *video, false),
            watched(&name, 2),
            drop_call(&name, reason),
            watched(&name, 4),
        ]);
    }
    let result = run(standard(
        json!({(DH):vec![dh();4],(REQUEST):replies,(DISCARD):vec![updates(&[]);4]}),
        actions,
        &[DISCARD],
    ));
    let mut sent = Vec::new();
    for (index, (_, code, reason, video)) in cases.iter().enumerate() {
        let name = index.to_string();
        let id = 630 + index as i64;
        assert_eq!(
            result["watch"][&name][3],
            outgoing(
                &name,
                json!(id),
                *video,
                *video,
                terminated(id, reason.clone(), 0)
            )
        );
        sent.push(discard_request(id, *video, 0, *code));
    }
    assert_eq!(result["payloads"][DISCARD], json!(sent));
}
