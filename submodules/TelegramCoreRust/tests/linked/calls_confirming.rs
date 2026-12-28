use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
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

fn wait(id: &str, kind: &str) -> Value {
    json!({"op":"await","id":id,"kind":kind})
}

fn watched(id: &str, count: usize) -> Value {
    json!({"op":"watched","id":id,"count":count})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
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
    crate::common::batch("linked-calls_confirming", &[input]).remove(0)
}

const BUSY: u32 = 0xfaf7e8c9;
const REQUEST: &str = "phone.requestCall";
const ACCEPT: &str = "phone.acceptCall";
const CONFIRM: &str = "phone.confirmCall";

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

fn confirm_call(id: i64, key_id: i64, version: &str) -> Vec<u8> {
    wire([
        words(&[0x2efe1722]),
        peer_input(id),
        blob(&mine()),
        long(key_id),
        protocol(92, &[version]),
    ])
}

fn outgoing(name: &str, id: Value, video: bool, possible: bool, state: Value) -> Value {
    json!({"id":name,"stable":id,"outgoing":true,"video":video,"videoPossible":possible,"state":state})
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
fn a_call_that_cannot_be_confirmed_is_abandoned() {
    let mut versionless = phone(641);
    versionless.versions = vec![];
    let confirms = vec![
        json!("CALL_ALREADY_DECLINED"),
        json!(versionless.reply()),
        json!(phone_reply(discarded(642, 1 << 2, Some(BUSY)))),
        json!({"hold":"late","value":phone(643).reply()}),
        json!({"hold":"later","value":phone(644).reply()}),
        json!({"hold":"never","value":phone(645).reply()}),
    ];
    let mut actions = Vec::new();
    let mut replies = Vec::new();
    for index in 0..6i64 {
        let name = index.to_string();
        let id = 640 + index;
        replies.push(phone_reply(requested(id, false, &hash())));
        actions.extend([
            op("watch", &name),
            request(&name, false, false),
            watched(&name, 2),
            update(accepted_update(id, &["5.0.0"])),
            json!({"op":"requests","method":CONFIRM,"count":index + 1}),
        ]);
        match index {
            3 => actions.extend([
                drop_call(&name, "missed"),
                json!({"op":"release","tag":"late"}),
            ]),
            4 => actions.push(update(accepted_update(id, &["5.0.0"]))),
            5 => actions.push(update(discarded(id, 1 << 3, Some(HANGUP)))),
            _ => {}
        }
        actions.push(watched(&name, if index == 2 || index == 5 { 4 } else { 5 }));
    }
    actions.push(json!({"op":"settle","ms":200}));
    let result = run(standard(
        json!({(DH):vec![dh();6],(REQUEST):replies,(CONFIRM):confirms,(DISCARD):vec![updates(&[]);4]}),
        actions,
        &[CONFIRM, DISCARD],
    ));
    let reasons = [
        (json!("hungUp"), 0),
        (json!("hungUp"), 0),
        (json!("busy"), 1),
        (json!("hungUp"), 0),
        (json!("hungUp"), 0),
        (json!("hungUp"), 2),
    ];
    for (index, (reason, options)) in reasons.iter().enumerate() {
        let name = index.to_string();
        let id = 640 + index as i64;
        let states = result["watch"][&name].as_array().unwrap();
        assert_eq!(
            states[2],
            outgoing(&name, json!(id), false, false, json!(["requesting", true]))
        );
        assert_eq!(
            states.last().unwrap(),
            &outgoing(
                &name,
                json!(id),
                false,
                false,
                terminated(id, reason.clone(), *options)
            )
        );
    }
    assert_eq!(
        result["payloads"][CONFIRM],
        json!((640..646)
            .map(|id| confirm_call(id, KEY_ID, "5.0.0"))
            .collect::<Vec<_>>())
    );
    assert_eq!(
        result["payloads"][DISCARD],
        json!([640, 641, 643, 644]
            .map(|id| discard_request(id, false, 0, HANGUP))
            .to_vec())
    );
}

#[test]
fn an_unusable_answer_disconnects_the_requested_call() {
    let actions = vec![
        op("watch", "a"),
        request("a", false, false),
        watched("a", 2),
        update(accepted_update(650, &["1.0.0"])),
        watched("a", 4),
    ];
    let mut unsafe_answer = accepted_update(650, &["5.0.0"]);
    let start = unsafe_answer
        .windows(4)
        .position(|window| window == [0x52, 0x52, 0x52, 0x52])
        .unwrap()
        - 4;
    unsafe_answer.splice(start..start + 260, blob(&[1]));
    let second = vec![
        op("watch", "a"),
        request("a", false, false),
        watched("a", 2),
        update(unsafe_answer),
        watched("a", 4),
    ];
    let inputs: Vec<Value> = [actions, second]
        .into_iter()
        .map(|actions| {
            standard(
                json!({(DH):[dh()],(REQUEST):[phone_reply(requested(650, false, &hash()))],(DISCARD):[updates(&[])]}),
                actions,
                &[CONFIRM, DISCARD],
            )
        })
        .collect();
    super::require_linked_backend();
    for result in crate::common::batch("linked-calls_confirming", &inputs) {
        assert_eq!(
            result["watch"]["a"][3],
            outgoing(
                "a",
                json!(650),
                false,
                false,
                terminated(650, json!(["error", "disconnected"]), 0)
            )
        );
        assert_eq!(result["payloads"][CONFIRM], json!([]));
        assert_eq!(
            result["payloads"][DISCARD],
            json!([discard_request(650, false, 0, DISCONNECT)])
        );
    }
}

#[test]
fn reusing_an_identifier_leaves_the_old_call_mapped_to_the_new_request() {
    let actions = vec![
        op("watch", "a"),
        request("a", false, false),
        watched("a", 2),
        request("a", false, false),
        requests(REQUEST, 2),
        update(waiting_since(660, Some(4))),
        update(phone(660).bytes()),
        update(discarded(660, 0, Some(BUSY))),
        watched("a", 4),
        op("watch", "b"),
        request("b", false, false),
        watched("b", 2),
        request("b", false, false),
        requests(REQUEST, 4),
        update(accepted_update(661, &["5.0.0"])),
        watched("b", 4),
    ];
    let result = run(standard(
        json!({(DH):vec![dh();4],(REQUEST):[
            phone_reply(requested(660, false, &hash())),
            {"hold":"first","value":phone_reply(requested(662, false, &hash()))},
            phone_reply(requested(661, false, &hash()))]}),
        actions,
        &[DISCARD],
    ));
    for (name, id, reason) in [("a", 660, "busy"), ("b", 661, "hungUp")] {
        let of = |id: Value, state| outgoing(name, id, false, false, state);
        assert_eq!(
            result["watch"][name],
            json!([
                of(json!(null), json!(["requesting", false])),
                of(json!(id), json!(["requesting", false])),
                of(json!(null), json!(["requesting", false])),
                of(json!(null), ended(json!(reason))),
            ])
        );
    }
    assert_eq!(result["payloads"][DISCARD], json!([]));
}

#[test]
fn shared_secrets_are_padded_or_cut_to_two_hundred_fifty_six_bytes() {
    let mut short_key = vec![0; 251];
    short_key.extend([1, 2, 3, 4, 5]);
    let mut long_secret = vec![0x11; 256];
    long_secret.extend([0xaa, 0xbb]);
    let cases: [(Vec<u8>, Vec<u8>, i64, &str); 2] = [
        (
            vec![1, 2, 3, 4, 5],
            short_key,
            -4513960093358538090,
            "f7bf40e56d6ec88533900a7ad1ea2d6fb367af5f94bf6115c4bb62d1ccf893fc",
        ),
        (
            long_secret,
            vec![0x11; 256],
            6690992803503684045,
            "1d89435553079d799012485e7546d095e75cd0ca2760bcfa8c8e2361d8b0772e",
        ),
    ];
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(secret, _, key_id, _)| {
            let mut confirmed = phone(670);
            confirmed.fingerprint = *key_id;
            confirmed.custom = Some("{\"c\":3}");
            scenario(
                powers(mine(), secret.clone()),
                json!({(DH):[dh()],(REQUEST):[phone_reply(requested(670, false, &hash()))],
                    (CONFIRM):[confirmed.reply()]}),
                vec![
                    op("watch", "o"),
                    request("o", false, false),
                    watched("o", 2),
                    update(accepted_update(670, &["5.0.0"])),
                    wait("o", "active"),
                ],
                &[CONFIRM],
            )
        })
        .collect();
    super::require_linked_backend();
    let results = crate::common::batch("linked-calls_confirming", &inputs);
    for (result, (_, key, key_id, visual)) in results.iter().zip(&cases) {
        let mut on = live(670, key.clone(), visual);
        on[7] = json!("{\"c\":3}");
        assert_eq!(
            result["trace"][1],
            outgoing("o", json!(670), false, false, on)
        );
        assert_eq!(
            result["payloads"][CONFIRM],
            json!([confirm_call(670, *key_id, "5.0.0")])
        );
    }
}

fn waiting(id: i64) -> Vec<u8> {
    waiting_since(id, None)
}

#[test]
fn a_remote_discard_ends_an_outgoing_call_that_is_still_ringing() {
    let result = run(standard(
        json!({(DH):[dh()],(REQUEST):[phone_reply(requested(680, false, &hash()))]}),
        vec![
            op("watch", "o"),
            request("o", false, false),
            watched("o", 2),
            update(discarded(680, 1 << 2 | 1 << 3, Some(BUSY))),
            watched("o", 3),
            drop_call("o", "hangUp"),
            op("state", "o"),
            update(discarded(680, 0, None)),
            drop_call("o", "hangUp"),
        ],
        &[DISCARD],
    ));
    assert_eq!(result["watch"]["o"].as_array().unwrap().len(), 3);
    assert_eq!(result["trace"][1], result["watch"]["o"][2]);
    assert_eq!(
        result["watch"]["o"][2],
        outgoing(
            "o",
            json!(680),
            false,
            false,
            terminated(680, json!("busy"), 3)
        )
    );
    assert_eq!(result["payloads"][DISCARD], json!([]));
}

#[test]
fn an_incoming_shared_secret_is_padded_or_cut_to_two_hundred_fifty_six_bytes() {
    let mut short_key = vec![0; 251];
    short_key.extend([1, 2, 3, 4, 5]);
    let mut long_secret = vec![0x11; 256];
    long_secret.extend([0xaa, 0xbb]);
    let cases: [(Vec<u8>, Vec<u8>, i64, &str); 2] = [
        (
            vec![1, 2, 3, 4, 5],
            short_key,
            -4513960093358538090,
            "4a8c3b52deac44b45b0a87cc83b9570800426288d39e770c730f3a8a84d11467",
        ),
        (
            long_secret,
            vec![0x11; 256],
            6690992803503684045,
            "c80b12ba0f5f65fe39d0a34c3780a9596d7c4f028b640f3ed21b82767894d2a3",
        ),
    ];
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(secret, _, key_id, _)| {
            let mut confirmed = phone(690);
            confirmed.fingerprint = *key_id;
            scenario(
                powers(mine(), secret.clone()),
                json!({(DH):[dh()],(ACCEPT):[phone_reply(waiting(690))]}),
                vec![
                    json!({"op":"name","id":"c","stable":690}),
                    update(requested(690, false, &hash())),
                    op("watch", "c"),
                    op("accept", "c"),
                    requests(ACCEPT, 1),
                    json!({"op":"settle","ms":100}),
                    update(confirmed.bytes()),
                    wait("c", "active"),
                ],
                &[],
            )
        })
        .collect();
    super::require_linked_backend();
    let results = crate::common::batch("linked-calls_confirming", &inputs);
    for (result, (_, key, _, visual)) in results.iter().zip(&cases) {
        let on = live(690, key.clone(), visual);
        assert_eq!(
            result["trace"][0],
            json!({"id":"c","stable":690,"outgoing":false,"video":false,"videoPossible":false,"state":on})
        );
    }
}
