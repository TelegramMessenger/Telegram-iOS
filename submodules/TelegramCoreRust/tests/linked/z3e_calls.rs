use serde_json::{json, Value};

const DH: &str = "messages.getDhConfig";
const RECEIVED: &str = "phone.receivedCall";
const ACCEPT: &str = "phone.acceptCall";
const DISCARD: &str = "phone.discardCall";
const CREATE: &str = "phone.createConferenceCall";
const EXPORT: &str = "phone.exportGroupCallInvite";

const PEER_HASH: &str = "1a1ab528466e36d92ab1d52aa56515c027612c9b1ac6b6f40007d0b9f78fd397";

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

fn blob(value: &[u8]) -> Vec<u8> {
    let mut bytes = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        words(&[254 | ((value.len() as u32) << 8)])
    };
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn dh() -> Vec<u8> {
    [
        words(&[0x2c221edd, 3]),
        blob(&hex(PRIME)),
        words(&[1]),
        blob(&[]),
    ]
    .concat()
}

fn protocol() -> Vec<u8> {
    [words(&[0xfc878fc8, 3, 65, 92]), vector(&[blob(b"5.0.0")])].concat()
}

fn requested(id: i64) -> Vec<u8> {
    [
        words(&[0x14b0ed0c, 0]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(42),
        long(1000),
        blob(&hex(PEER_HASH)),
        protocol(),
    ]
    .concat()
}

fn accepted(id: i64) -> Vec<u8> {
    let connection = [
        words(&[0x9cc123c7, 0]),
        long(11),
        blob(b"1.2.3.4"),
        blob(b"::1"),
        words(&[600]),
        blob(&[7, 8, 9]),
    ]
    .concat();
    let call = [
        words(&[0x30535af5, 0]),
        long(id),
        long(id + 100),
        words(&[100]),
        long(42),
        long(1000),
        blob(&[0x52; 256]),
        long(5),
        protocol(),
        vector(&[connection]),
        words(&[1234]),
    ]
    .concat();
    [words(&[0xec82e140]), call, vector(&[])].concat()
}

fn created_conference() -> Vec<u8> {
    let call = [
        words(&[0xefb2b617, 0]),
        long(900),
        long(901),
        words(&[1, 30, 1]),
    ]
    .concat();
    updates(&[[words(&[0x9d2216e0, 0]), call].concat()])
}

fn invite() -> Vec<u8> {
    [words(&[0x204bd158]), blob(b"https://t.me/call/abc")].concat()
}

fn update(id: i64) -> Value {
    json!({"op":"update","call":requested(id)})
}

fn call(op: &str, id: i64) -> Value {
    json!({"op":op,"id":id})
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn watched(id: i64, count: usize) -> Value {
    json!({"op":"watched","id":id,"count":count})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn fail(method: &str) -> Value {
    json!({"op":"fail","method":method,"error":"REFUSED"})
}

fn answer(method: &str, data: Vec<u8>) -> Value {
    json!({"op":"answer","method":method,"data":data})
}

fn settle() -> Value {
    json!({"op":"settle","ms":300})
}

fn scenario(held: &[&str], replies: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"held":held,"replies":replies,"actions":actions,"methods":methods})
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-z3e_calls", inputs)
}

fn ringing() -> Value {
    json!(["ringing"])
}

fn accepting() -> Value {
    json!(["accepting"])
}

fn active() -> Value {
    json!(["active"])
}

fn missed() -> Value {
    json!(["terminated", "missed", null])
}

#[test]
fn a_watcher_registered_before_the_call_arrives_sees_it_and_outlives_the_manager() {
    let result = run(&[scenario(
        &[],
        json!({(RECEIVED):[words(&[0x997275b5])]}),
        vec![
            call("watch", 800),
            step("flush"),
            update(800),
            watched(800, 1),
            requests(RECEIVED, 1),
            step("drain"),
            step("release"),
            call("unwatch", 800),
            settle(),
        ],
        &[RECEIVED, DISCARD],
    )]);
    assert_eq!(result[0]["watched"], json!({"800":[ringing()]}));
    assert_eq!(result[0]["requests"], json!({(RECEIVED):1,(DISCARD):0}));
}

#[test]
fn a_refused_receipt_rewrites_the_ending_call_as_missed_only_while_the_manager_lives() {
    let script = |release: bool| {
        let mut actions = vec![
            update(801),
            json!({"op":"watch","id":801,"block":"dropping"}),
            call("accept", 801),
            step("entered"),
        ];
        if release {
            actions.push(step("release"));
        }
        actions.extend([
            step("drain"),
            fail(RECEIVED),
            step("drain"),
            step("unblock"),
            settle(),
        ]);
        scenario(
            &[RECEIVED],
            json!({(DH):[dh()],(ACCEPT):["REFUSED"],(DISCARD):[updates(&[])]}),
            actions,
            &[RECEIVED, ACCEPT, DISCARD],
        )
    };
    let result = run(&[script(false), script(true)]);
    let dropping = json!(["dropping", "hungUp"]);
    assert_eq!(
        result[0]["watched"]["801"],
        json!([
            ringing(),
            accepting(),
            dropping,
            ["terminated", "hungUp", 801],
            missed()
        ])
    );
    assert_eq!(
        result[1]["watched"]["801"],
        json!([
            ringing(),
            accepting(),
            dropping,
            ["terminated", "hungUp", 801]
        ])
    );
    for index in 0..2 {
        assert_eq!(
            result[index]["requests"],
            json!({(RECEIVED):1,(ACCEPT):1,(DISCARD):1})
        );
    }
}

#[test]
fn a_late_refused_receipt_ends_an_active_call_without_discarding_it() {
    let result = run(&[scenario(
        &[RECEIVED],
        json!({(DH):[dh()],(ACCEPT):[accepted(803)]}),
        vec![
            update(803),
            call("watch", 803),
            call("accept", 803),
            watched(803, 3),
            fail(RECEIVED),
            watched(803, 4),
            settle(),
        ],
        &[DISCARD],
    )]);
    assert_eq!(
        result[0]["watched"]["803"],
        json!([ringing(), accepting(), active(), missed()])
    );
    assert_eq!(result[0]["requests"], json!({(DISCARD):0}));
}

fn conference_start(id: i64) -> Vec<Value> {
    vec![
        update(id),
        call("watch", id),
        call("accept", id),
        watched(id, 3),
        call("conference", id),
        call("conference", id),
        requests(CREATE, 1),
    ]
}

#[test]
fn a_conference_created_after_the_call_was_hung_up_and_forgotten_drops_nothing() {
    let mut actions = conference_start(804);
    actions.extend([
        call("drop", 804),
        watched(804, 5),
        call("unwatch", 804),
        step("flush"),
        answer(CREATE, created_conference()),
        requests(EXPORT, 1),
        step("drain"),
        settle(),
        call("watch", 804),
        step("flush"),
    ]);
    let result = run(&[scenario(
        &[RECEIVED, CREATE],
        json!({(DH):[dh()],(ACCEPT):[accepted(804)],(DISCARD):[updates(&[])],(EXPORT):[invite()]}),
        actions,
        &[CREATE, EXPORT, DISCARD],
    )]);
    assert_eq!(
        result[0]["watched"]["804"],
        json!([
            ringing(),
            accepting(),
            active(),
            ["dropping", "hungUp"],
            ["terminated", "hungUp", 804]
        ])
    );
    assert_eq!(
        result[0]["requests"],
        json!({(CREATE):1,(EXPORT):1,(DISCARD):1})
    );
}

#[test]
fn a_conference_answered_after_the_manager_is_gone_neither_switches_nor_drops_the_call() {
    let script = |id: i64, reply: Value, then: Vec<Value>| {
        let mut actions = conference_start(id);
        actions.extend([step("release"), step("drain"), reply]);
        actions.extend(then);
        actions.extend([step("drain"), settle()]);
        scenario(
            &[RECEIVED, CREATE],
            json!({(DH):[dh()],(ACCEPT):[accepted(id)],(EXPORT):[invite()]}),
            actions,
            &[CREATE, EXPORT, DISCARD],
        )
    };
    let result = run(&[
        script(
            805,
            answer(CREATE, created_conference()),
            vec![requests(EXPORT, 1)],
        ),
        script(806, fail(CREATE), vec![]),
    ]);
    for (index, id, exports) in [(0, "805", 1), (1, "806", 0)] {
        assert_eq!(
            result[index]["watched"][id],
            json!([ringing(), accepting(), active()])
        );
        assert_eq!(
            result[index]["requests"],
            json!({(CREATE):1,(EXPORT):exports,(DISCARD):0})
        );
    }
}
