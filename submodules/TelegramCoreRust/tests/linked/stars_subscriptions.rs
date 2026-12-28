use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getStarsSubscriptions";
const CHANGE: &str = "payments.changeStarsSubscription";
const STATUS: &str = "payments.getStarsStatus";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}
fn input_peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn status(subscriptions: &[Bytes], next: Option<&str>, missing: Option<i64>) -> Bytes {
    let flags = 2 | if next.is_some() { 4 } else { 0 } | if missing.is_some() { 16 } else { 0 };
    [
        words(&[0x6c9ce8ed, flags, 0xbbb6b4a3]),
        long(100),
        words(&[0]),
        vector(subscriptions),
        next.map(text).unwrap_or_default(),
        missing.map(long).unwrap_or_default(),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn subscription(id: &str, flags: u32) -> Bytes {
    [
        words(&[0x2e6eab1a, flags]),
        text(id),
        words(&[0x59511722]),
        long(41),
        words(&[7500, 0x05416d58, 2_592_000]),
        long(10),
    ]
    .concat()
}
fn list_request(missing: u32, offset: &str) -> Bytes {
    [words(&[0x032512c5, missing, 0x7da07ec9]), text(offset)].concat()
}
fn change_request(id: &str, cancel: bool) -> Bytes {
    [
        words(&[0xc7770878, 1]),
        input_peer(1000),
        text(id),
        words(&[if cancel { 0x997275b5 } else { 0xbc799737 }]),
    ]
    .concat()
}

fn state(rows: Value, balance: i64, more: bool, loading: bool) -> Value {
    json!({"rows":rows,"balance":[balance,0],"more":more,"loading":loading})
}

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-stars_subscriptions",
        &[json!({"actions":actions,"methods":[LIST, CHANGE, STATUS]})],
    )
    .remove(0)
}

fn payloads(out: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(out["rpc"][method].clone()).unwrap()
}

fn seed(peers: &[i64]) -> Value {
    json!({"op":"seed","peers":peers})
}
fn enqueue(method: &str, replies: &[Bytes]) -> Value {
    json!({"op":"enqueue","method":method,"replies":replies})
}
fn open(name: &str, missing: bool) -> Value {
    json!({"op":"open","name":name,"missing":missing})
}
fn op(kind: &str) -> Value {
    json!({"op":kind,"name":"s"})
}
fn wait(ids: &[&str]) -> Value {
    json!({"op":"wait","name":"s","ids":ids})
}
fn load(force: bool) -> Value {
    json!({"op":"load","name":"s","force":force})
}
fn update(id: &str, cancel: bool) -> Value {
    json!({"op":"update","name":"s","id":id,"cancel":cancel})
}
fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

#[test]
fn subscriptions_page_toggle_cancellation_and_reload_without_refreshing_the_balance() {
    let out = run(vec![
        seed(&[1000, 41]),
        enqueue(
            LIST,
            &[status(
                &[subscription("a", 0), subscription("b", 1)],
                Some("p2"),
                Some(40),
            )],
        ),
        open("s", false),
        wait(&["a", "b"]),
        enqueue(
            LIST,
            &[status(&[subscription("c", 2)], Some("p3"), Some(30))],
        ),
        op("more"),
        wait(&["a", "b", "c"]),
        update("a", true),
        requests(CHANGE, 1),
        op("state"),
        update("b", false),
        requests(CHANGE, 2),
        op("state"),
        update("zz", true),
        requests(CHANGE, 3),
        op("state"),
        enqueue(
            LIST,
            &[status(&[subscription("d", 128)], Some("p4"), Some(5))],
        ),
        load(false),
        wait(&["d"]),
        load(false),
        requests(LIST, 3),
        enqueue(LIST, &[status(&[subscription("e", 0)], None, None)]),
        load(true),
        wait(&["e"]),
        op("more"),
        requests(LIST, 4),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            state(json!([["a", 0], ["b", 1]]), 40, true, false),
            state(json!([["a", 0], ["b", 1], ["c", 2]]), 30, true, false),
            1,
            state(json!([["a", 1], ["b", 1], ["c", 2]]), 30, true, false),
            2,
            state(json!([["a", 1], ["b", 0], ["c", 2]]), 30, true, false),
            3,
            state(json!([["a", 1], ["b", 0], ["c", 2]]), 30, true, false),
            state(json!([["d", 8]]), 30, true, false),
            3,
            state(json!([["e", 0]]), 30, false, false),
            4
        ])
    );
    assert_eq!(
        payloads(&out, LIST),
        vec![
            list_request(0, ""),
            list_request(0, "p2"),
            list_request(0, ""),
            list_request(0, "")
        ]
    );
    assert_eq!(
        payloads(&out, CHANGE),
        vec![
            change_request("a", true),
            change_request("b", false),
            change_request("zz", true)
        ]
    );
}

#[test]
fn a_pending_subscription_load_blocks_further_loads() {
    let out = run(vec![
        seed(&[1000, 41]),
        enqueue(LIST, &[status(&[subscription("a", 0)], Some("p2"), None)]),
        open("s", false),
        wait(&["a"]),
        load(true),
        requests(LIST, 2),
        load(true),
        op("more"),
        requests(LIST, 2),
        op("state"),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            state(json!([["a", 0]]), 0, true, false),
            2,
            2,
            state(json!([["a", 0]]), 0, true, false)
        ])
    );
}

#[test]
fn missing_balance_lists_request_the_flag_and_drop_funded_subscriptions() {
    let out = run(vec![
        seed(&[1000, 41]),
        enqueue(
            LIST,
            &[status(
                &[subscription("funded", 0), subscription("short", 4)],
                None,
                Some(12),
            )],
        ),
        open("s", true),
        wait(&["short"]),
    ]);
    assert_eq!(
        out["trace"],
        json!([state(json!([["short", 4]]), 12, false, false)])
    );
    assert_eq!(payloads(&out, LIST), vec![list_request(1, "")]);
}

#[test]
fn subscriptions_of_an_unsaved_account_stay_loading_and_send_nothing() {
    let out = run(vec![
        open("s", false),
        op("state"),
        update("a", true),
        requests(CHANGE, 0),
        requests(LIST, 0),
    ]);
    assert_eq!(out["trace"], json!([state(json!([]), 0, true, true), 0, 0]));
}

#[test]
fn a_list_seeded_from_a_balance_context_starts_exhausted_but_still_loads() {
    let balance = [
        words(&[0x6c9ce8ed, 0, 0xbbb6b4a3]),
        long(3),
        words(&[0]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let out = run(vec![
        seed(&[1000, 41]),
        enqueue(STATUS, &[balance]),
        json!({"op":"balance"}),
        json!({"op":"open","name":"s","missing":false,"context":true}),
        op("state"),
        requests(LIST, 1),
    ]);
    assert_eq!(out["trace"], json!([state(json!([]), 0, false, true), 1]));
    assert_eq!(payloads(&out, LIST), vec![list_request(0, "")]);
}
