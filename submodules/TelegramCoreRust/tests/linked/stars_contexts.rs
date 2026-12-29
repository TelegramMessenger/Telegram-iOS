use serde_json::{json, Value};

type Bytes = Vec<u8>;
const STATUS: &str = "payments.getStarsStatus";
const HISTORY: &str = "payments.getStarsTransactions";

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
fn stars(value: i64, nanos: u32) -> Bytes {
    [words(&[0xbbb6b4a3]), long(value), words(&[nanos])].concat()
}
fn ton(value: i64) -> Bytes {
    [words(&[0x74aee3e0]), long(value)].concat()
}
fn status(balance: Bytes, history: &[Bytes], next: Option<&str>) -> Bytes {
    [
        words(&[0x6c9ce8ed, 8 | u32::from(next.is_some())]),
        balance,
        vector(history),
        next.map(text).unwrap_or_default(),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn transaction(id: &str, amount: i64, flags: u32, peer: Bytes, extra: &[u32]) -> Bytes {
    [
        words(&[0x412c50f7, flags]),
        text(id),
        stars(amount, 0),
        words(&[7200]),
        peer,
        words(extra),
    ]
    .concat()
}
fn fragment(id: &str, amount: i64) -> Bytes {
    transaction(id, amount, 0, words(&[0xe92fd902]), &[])
}
fn from_user(id: &str, amount: i64, peer: i64) -> Bytes {
    let peer = [words(&[0xd80da15d, 0x59511722]), long(peer)].concat();
    transaction(id, amount, (1 << 8) | (1 << 13), peer, &[31, 32])
}
fn balance_push(amount: Bytes) -> Bytes {
    [words(&[0x78d4dec1, 0x4e80a379]), amount, words(&[7300])].concat()
}
fn status_request(flags: u32) -> Bytes {
    [words(&[0x4ea9b3bf, flags]), input_peer(1000)].concat()
}
fn history_request(flags: u32, peer: i64, offset: &str, limit: u32) -> Bytes {
    [
        words(&[0x69da4557, flags]),
        input_peer(peer),
        text(offset),
        words(&[limit]),
    ]
    .concat()
}

fn row(id: &str, amount: i64) -> Value {
    json!([id, amount, 0, null, null])
}
fn local(amount: i64) -> Value {
    json!(["local", amount, 2, null, null])
}
fn balance(flags: u32, value: i64, nanos: u32, rows: Value, more: bool) -> Value {
    json!({"flags":flags,"balance":[value,nanos],"rows":rows,"more":more,"subscriptions":[0,0],"loading":false})
}
fn listed(rows: Value, more: bool, loading: bool) -> Value {
    json!({"rows":rows,"more":more,"loading":loading})
}

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-stars_contexts",
        &[json!({"actions":actions,"methods":[STATUS, HISTORY]})],
    )
    .remove(0)
}

fn payloads(out: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(out["rpc"][method].clone()).unwrap()
}

fn seed(peers: &[i64]) -> Value {
    json!({"op":"seed","peers":peers})
}
fn open(name: &str, ton: bool) -> Value {
    json!({"op":"open","name":name,"ton":ton})
}
fn enqueue(method: &str, replies: &[Bytes]) -> Value {
    json!({"op":"enqueue","method":method,"replies":replies})
}
fn wait(name: &str, balance: i64) -> Value {
    json!({"op":"wait","name":name,"balance":balance})
}
fn op(kind: &str, name: &str) -> Value {
    json!({"op":kind,"name":name})
}
fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}
fn load(name: &str, force: bool) -> Value {
    json!({"op":"load","name":name,"force":force})
}
fn add(name: &str, amount: i64, transaction: bool) -> Value {
    json!({"op":"add","name":name,"amount":amount,"transaction":transaction})
}
fn listen(name: &str, key: &str) -> Value {
    json!({"op":"listen","name":name,"key":key})
}
fn heard(key: &str) -> Value {
    json!({"op":"heard","key":key})
}
fn online() -> Vec<Value> {
    vec![
        enqueue("updates.getDifference", &[words(&[0x5d75a138, 7200, 0])]),
        json!({"op":"online"}),
    ]
}
fn push(amount: Bytes) -> Value {
    json!({"op":"push","bytes":balance_push(amount)})
}

#[test]
fn balance_contexts_load_status_once_until_forced() {
    let out = run(vec![
        seed(&[1000]),
        enqueue(
            STATUS,
            &[status(
                stars(100, 5),
                &[fragment("a", 5), from_user("paid", -7, 1000)],
                Some("n2"),
            )],
        ),
        open("main", false),
        wait("main", 100),
        load("main", false),
        requests(STATUS, 1),
        enqueue(STATUS, &[status(stars(200, 0), &[fragment("b", 1)], None)]),
        load("main", true),
        wait("main", 200),
        enqueue(STATUS, &[status(ton(9), &[], None)]),
        open("ton", true),
        wait("ton", 9),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            balance(
                0,
                100,
                5,
                json!([row("a", 5), ["paid", -7, 0, [1000, 31], [1000, 32]]]),
                true
            ),
            1,
            balance(0, 200, 0, json!([row("b", 1)]), false),
            balance(0, 9, 0, json!([]), false)
        ])
    );
    assert_eq!(
        payloads(&out, STATUS),
        vec![status_request(0), status_request(0), status_request(1)]
    );
}

#[test]
fn pending_amounts_wait_for_a_loaded_state_and_settle_on_the_next_load() {
    let mut actions = vec![
        seed(&[1000]),
        open("main", false),
        op("current", "main"),
        add("main", 5, true),
        op("current", "main"),
        listen("main", "first"),
    ];
    actions.extend(online());
    actions.extend([
        push(stars(50, 0)),
        op("current", "main"),
        requests(STATUS, 1),
        heard("first"),
        enqueue(STATUS, &[status(stars(100, 0), &[fragment("a", 5)], None)]),
        load("main", true),
        wait("main", 100),
        heard("first"),
        listen("main", "settled"),
        heard("settled"),
        add("main", 7, true),
        op("current", "main"),
        listen("main", "pending"),
        add("main", -1000, false),
        op("current", "main"),
        heard("pending"),
        enqueue(STATUS, &[status(stars(80, 0), &[], None)]),
        load("main", true),
        wait("main", 80),
        heard("pending"),
    ]);
    let out = run(actions);
    assert_eq!(
        out["trace"],
        json!([
            null,
            null,
            null,
            1,
            [0, 0],
            balance(0, 100, 0, json!([row("a", 5)]), false),
            [1, 0],
            [1, 0],
            balance(1, 107, 0, json!([local(7), row("a", 5)]), false),
            balance(1, 0, 0, json!([local(7), row("a", 5)]), false),
            [0, 0],
            balance(0, 80, 0, json!([]), false),
            [1, 0]
        ])
    );
}

#[test]
fn pushed_balances_replace_the_matching_currency_and_reload() {
    let mut actions = vec![
        seed(&[1000]),
        enqueue(
            STATUS,
            &[status(stars(100, 0), &[fragment("a", 5)], Some("n"))],
        ),
        open("main", false),
        wait("main", 100),
        enqueue(STATUS, &[status(ton(9), &[], None)]),
        open("ton", true),
        wait("ton", 9),
    ];
    actions.extend(online());
    actions.extend([
        push(stars(55, 3)),
        wait("main", 55),
        requests(STATUS, 3),
        op("current", "ton"),
        push(ton(12)),
        wait("ton", 12),
        requests(STATUS, 4),
        op("current", "main"),
    ]);
    let out = run(actions);
    let pushed = balance(0, 55, 3, json!([row("a", 5)]), true);
    assert_eq!(
        out["trace"],
        json!([
            balance(0, 100, 0, json!([row("a", 5)]), true),
            balance(0, 9, 0, json!([]), false),
            pushed,
            3,
            balance(0, 9, 0, json!([]), false),
            balance(0, 12, 0, json!([]), false),
            4,
            pushed
        ])
    );
    assert_eq!(
        payloads(&out, STATUS),
        vec![
            status_request(0),
            status_request(1),
            status_request(0),
            status_request(1)
        ]
    );
}

#[test]
fn a_failed_status_load_is_retried_once_the_account_peer_exists() {
    let out = run(vec![
        enqueue(STATUS, &[status(stars(3, 0), &[], None)]),
        open("main", false),
        requests(STATUS, 0),
        seed(&[1000]),
        wait("main", 3),
    ]);
    assert_eq!(out["trace"], json!([0, balance(0, 3, 0, json!([]), false)]));
    assert_eq!(payloads(&out, STATUS), vec![status_request(0)]);
}

#[test]
fn filtered_histories_follow_the_balance_context_and_page_on_their_own() {
    let history =
        |name: &str, mode: &str| json!({"op":"history","name":name,"context":"main","mode":mode});
    let out = run(vec![
        seed(&[1000]),
        enqueue(
            STATUS,
            &[status(
                stars(100, 0),
                &[fragment("in", 5), fragment("out", -7)],
                None,
            )],
        ),
        open("main", false),
        wait("main", 100),
        history("all", "all"),
        history("in", "incoming"),
        history("out", "outgoing"),
        op("rows", "all"),
        op("rows", "in"),
        op("rows", "out"),
        add("main", 3, true),
        op("rows", "all"),
        op("rows", "in"),
        op("rows", "out"),
        add("main", -2, true),
        op("rows", "all"),
        op("rows", "in"),
        op("rows", "out"),
        enqueue(
            HISTORY,
            &[status(
                stars(90, 0),
                &[fragment("in", 5), fragment("out", -7), fragment("new", 1)],
                Some("p2"),
            )],
        ),
        op("more", "all"),
        wait("main", 90),
        op("rows", "all"),
        op("rows", "in"),
        op("rows", "out"),
        enqueue(
            HISTORY,
            &[status(stars(80, 0), &[fragment("older", -1)], None)],
        ),
        op("more", "all"),
        wait("main", 80),
        op("rows", "all"),
        op("more", "all"),
        requests(HISTORY, 2),
        enqueue(
            HISTORY,
            &[status(stars(70, 0), &[fragment("sent", -4)], None)],
        ),
        op("more", "out"),
        wait("main", 70),
        op("rows", "out"),
    ]);
    let initial = json!([row("in", 5), row("out", -7)]);
    let server = json!([row("in", 5), row("out", -7), row("new", 1)]);
    let paged = json!([
        row("in", 5),
        row("out", -7),
        row("new", 1),
        row("older", -1)
    ]);
    let expected = vec![
        balance(0, 100, 0, initial.clone(), false),
        listed(initial.clone(), true, false),
        listed(json!([row("in", 5)]), true, false),
        listed(json!([row("out", -7)]), true, false),
        listed(json!([local(3), row("in", 5), row("out", -7)]), true, false),
        listed(json!([local(3), row("in", 5)]), true, false),
        listed(json!([row("out", -7)]), true, false),
        listed(
            json!([local(-2), local(3), row("in", 5), row("out", -7)]),
            true,
            false,
        ),
        listed(json!([local(3), row("in", 5)]), true, false),
        listed(json!([local(-2), row("out", -7)]), true, false),
        balance(0, 90, 0, server.clone(), false),
        listed(server.clone(), true, false),
        listed(json!([row("new", 1), row("in", 5)]), true, false),
        listed(json!([local(-2), row("out", -7)]), true, false),
        balance(0, 80, 0, server.clone(), false),
        listed(paged, false, false),
        json!(2),
        balance(0, 70, 0, server, false),
        listed(json!([row("sent", -4)]), false, false),
    ];
    assert_eq!(out["trace"], json!(expected));
    assert_eq!(
        payloads(&out, HISTORY),
        vec![
            history_request(0, 1000, "", 25),
            history_request(0, 1000, "p2", 50),
            history_request(2, 1000, "", 25)
        ]
    );
}

#[test]
fn a_history_built_on_another_history_copies_it_only_while_empty() {
    let child =
        |name: &str, mode: &str| json!({"op":"history","name":name,"source":"parent","mode":mode});
    let out = run(vec![
        seed(&[1000]),
        json!({"op":"history","name":"parent","peer":1000,"ton":true,"mode":"all"}),
        child("early", "incoming"),
        child("copy", "all"),
        op("rows", "early"),
        enqueue(
            HISTORY,
            &[status(ton(1), &[fragment("a", 5), fragment("b", -2)], None)],
        ),
        op("more", "parent"),
        requests(HISTORY, 1),
        op("rows", "early"),
        op("rows", "copy"),
        child("late", "outgoing"),
        op("rows", "late"),
        enqueue(HISTORY, &[status(ton(2), &[fragment("c", 8)], None)]),
        op("more", "early"),
        requests(HISTORY, 2),
        op("rows", "early"),
        enqueue(
            HISTORY,
            &[status(ton(3), &[fragment("d", 9), fragment("e", -1)], None)],
        ),
        op("reload", "parent"),
        requests(HISTORY, 3),
        op("rows", "parent"),
        op("rows", "early"),
        op("rows", "late"),
        enqueue(HISTORY, &[status(ton(4), &[fragment("f", -6)], None)]),
        op("more", "late"),
        requests(HISTORY, 4),
        op("rows", "late"),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            listed(json!([]), true, false),
            1,
            listed(json!([row("a", 5)]), true, false),
            listed(json!([row("a", 5), row("b", -2)]), true, false),
            listed(json!([row("b", -2)]), true, false),
            2,
            listed(json!([row("c", 8)]), false, false),
            3,
            listed(json!([row("d", 9), row("e", -1)]), false, false),
            listed(json!([row("c", 8)]), false, false),
            listed(json!([row("b", -2)]), true, false),
            4,
            listed(json!([row("f", -6)]), false, false)
        ])
    );
    assert_eq!(
        payloads(&out, HISTORY),
        vec![
            history_request(16, 1000, "", 25),
            history_request(17, 1000, "", 25),
            history_request(16, 1000, "", 25),
            history_request(18, 1000, "", 25)
        ]
    );
}

#[test]
fn history_loads_are_single_flight_and_use_the_subject_peer() {
    let other = |name: &str, peer: i64| json!({"op":"history","name":name,"peer":peer,"ton":false,"mode":"all"});
    let out = run(vec![
        seed(&[70, 80]),
        other("missing", 99),
        op("more", "missing"),
        op("rows", "missing"),
        op("more", "missing"),
        op("reload", "missing"),
        requests(HISTORY, 0),
        other("channel", 70),
        op("more", "channel"),
        requests(HISTORY, 1),
        op("more", "channel"),
        requests(HISTORY, 1),
        op("rows", "channel"),
        enqueue(
            HISTORY,
            &[status(
                stars(1, 0),
                &[from_user("p", 2, 80), from_user("gone", 3, 81)],
                None,
            )],
        ),
        op("reload", "channel"),
        requests(HISTORY, 2),
        op("rows", "channel"),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            listed(json!([]), true, true),
            0,
            1,
            1,
            listed(json!([]), true, true),
            2,
            listed(json!([["p", 2, 0, [70, 31], [80, 32]]]), false, false)
        ])
    );
    assert_eq!(
        payloads(&out, HISTORY),
        vec![history_request(0, 70, "", 25); 2]
    );
}

#[test]
fn a_history_of_an_unloaded_balance_context_leaves_that_context_empty() {
    let out = run(vec![
        seed(&[1000]),
        open("main", false),
        json!({"op":"history","name":"all","context":"main","mode":"all"}),
        op("rows", "all"),
        enqueue(HISTORY, &[status(stars(5, 0), &[fragment("a", 5)], None)]),
        op("more", "all"),
        requests(HISTORY, 1),
        op("rows", "all"),
        op("current", "main"),
    ]);
    assert_eq!(
        out["trace"],
        json!([
            listed(json!([]), true, false),
            1,
            listed(json!([row("a", 5)]), false, false),
            null
        ])
    );
}
