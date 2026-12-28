use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PRIME: &str = "\
    c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f\
    48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c37\
    20fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f64\
    2477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4\
    a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754\
    fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4\
    e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f\
    0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const PADDED_KEY_FINGERPRINT: i64 = -9143930511323258855;
const FULL_KEY_FINGERPRINT: i64 = 5056822312110593227;

fn run(chat: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let input = json!({"chat": chat, "steps": steps});
    let mut results = crate::common::batch("linked-secret_in_rekey", &[input]);
    results.pop().unwrap().as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let len = data.len() as u32;
        vec![254, len as u8, (len >> 8) as u8, (len >> 16) as u8]
    };
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn abort(session: i64) -> Bytes {
    [words(&[0xdd05ec6b]), long(session)].concat()
}
fn accept(session: i64, gb: &[u8], fingerprint: i64) -> Bytes {
    [
        words(&[0x6fe1735b]),
        long(session),
        bytes(gb),
        long(fingerprint),
    ]
    .concat()
}
fn commit(session: i64, fingerprint: i64) -> Bytes {
    [words(&[0xec2e0b9b]), long(session), long(fingerprint)].concat()
}
fn request(session: i64, ga: &[u8]) -> Bytes {
    [words(&[0xf3c9611b]), long(session), bytes(ga)].concat()
}

fn receive(actions: Vec<Bytes>) -> Vec<Value> {
    let ops = actions
        .into_iter()
        .enumerate()
        .map(|(index, action)| {
            let index = index as i64;
            let body = [words(&[0x73164160]), long(500 + index), action].concat();
            json!({"layer": 144, "date": 100 + index, "body": hex(&body), "seq": [0, index]})
        })
        .collect::<Vec<_>>();
    vec![
        json!({"do": "add", "ops": ops}),
        json!({"do": "process"}),
        dump(),
    ]
}
fn dump() -> Value {
    json!({"do": "dump", "parts": ["state", "peer", "outgoing", "incoming"]})
}
fn noop(count: i32) -> Value {
    json!({"do": "noop", "count": count})
}
fn step(name: &str) -> Value {
    json!({"do": name})
}

fn chat(layer: i32, base_out: i32, rekey: Value, keys: Value) -> Value {
    let mut state = json!({"role": 0, "kind": "sequence", "layer": layer, "local": 144,
        "remote": 144, "in": 0, "out": base_out, "top": null, "keys": keys});
    if !rekey.is_null() {
        state["rekey"] = rekey;
    }
    state
}
fn session(id: i64, data: &str) -> Value {
    json!({"id": id, "data": data, "a": "00*255+01", "p": PRIME, "key": "07*256", "fp": 1234})
}
fn requested() -> Value {
    session(5, "requested")
}

#[test]
fn concurrent_rekey_keeps_the_larger_signed_exchange_id() {
    let resolve =
        |own: i64, received: i64| json!({"do": "resolve", "own": own, "received": received});
    let results = run(
        chat(144, 0, Value::Null, json!([])),
        vec![
            resolve(5, 3),
            resolve(3, 5),
            resolve(4, 4),
            resolve(-1, 1),
            resolve(1, i64::MIN),
        ],
    );
    assert_eq!(
        json!(results),
        json!([
            "keepOwn",
            "acceptReceived",
            "abandonBoth",
            "acceptReceived",
            "keepOwn"
        ])
    );
}

#[test]
fn accepted_keys_are_committed_with_validity_from_the_next_outgoing_index() {
    for (peer_key, stored_key, fingerprint) in [
        (
            [vec![0x00], vec![0x55; 255]].concat(),
            format!("00{}", "55".repeat(255)),
            PADDED_KEY_FINGERPRINT,
        ),
        (vec![0x66; 256], "66*256".to_string(), FULL_KEY_FINGERPRINT),
    ] {
        let mut steps = vec![noop(3)];
        steps.extend(receive(vec![accept(5, &peer_key, fingerprint)]));
        let results = run(chat(101, 1, requested(), json!([])), steps);
        assert_eq!(
            results[1]["outgoing"],
            json!([
                [1, 2, "noop", 46],
                [2, 3, "noop", 46],
                [3, 4, "pfsCommit", 101, 5, fingerprint]
            ])
        );
        assert_eq!(results[1]["state"]["rekey"], json!(null));
        assert_eq!(
            results[1]["state"]["keys"],
            json!([[fingerprint, stored_key, 3, 0]])
        );
        assert_eq!(results[1]["incoming"], json!([]));
    }
}

#[test]
fn an_accept_with_another_fingerprint_aborts_the_session() {
    let results = run(
        chat(144, 0, requested(), json!([])),
        receive(vec![accept(5, &[0x66; 256], FULL_KEY_FINGERPRINT + 1)]),
    );
    assert_eq!(results[1]["outgoing"], json!([[0, 1, "pfsAbort", 144, 5]]));
    assert_eq!(results[1]["state"]["rekey"], json!(null));
    assert_eq!(results[1]["state"]["keys"], json!([]));
    assert_eq!(results[1]["state"]["kind"], json!("sequence"));
}

#[test]
fn an_unsafe_accept_terminates_the_chat_and_drops_what_follows() {
    let unsafe_value = [vec![0x00; 255], vec![0x02]].concat();
    let results = run(
        chat(144, 0, requested(), json!([])),
        receive(vec![accept(5, &unsafe_value, 1), commit(5, 1)]),
    );
    assert_eq!(results[1]["outgoing"], json!([]));
    assert_eq!(
        results[1]["state"],
        json!({"role": 0, "kind": "terminated", "keys": []})
    );
    assert_eq!(results[1]["peer"], json!([0, null, 0, 99, 4000, 1700]));
    assert_eq!(results[1]["incoming"], json!([]));
}

#[test]
fn answers_for_another_session_are_ignored_and_a_matching_abort_clears_it() {
    let results = run(
        chat(144, 0, requested(), json!([])),
        receive(vec![accept(6, &[0x66; 256], 1), abort(6)]),
    );
    assert_eq!(results[1]["outgoing"], json!([]));
    assert_eq!(
        results[1]["state"]["rekey"],
        json!([5, ["requested", format!("{}01", "00".repeat(255)), PRIME]])
    );
    let results = run(
        chat(144, 0, requested(), json!([])),
        receive(vec![abort(5)]),
    );
    assert_eq!(results[1]["state"]["rekey"], json!(null));
    assert_eq!(results[1]["outgoing"], json!([]));
    let results = run(
        chat(144, 0, Value::Null, json!([])),
        receive(vec![abort(5), accept(5, &[0x66; 256], 1)]),
    );
    assert_eq!(results[1]["state"]["rekey"], json!(null));
    assert_eq!(results[1]["outgoing"], json!([]));
    let results = run(
        json!({"role": 0, "kind": "basic"}),
        vec![json!({"do": "abort", "session": 5}), dump()],
    );
    assert_eq!(
        results[0]["state"],
        json!({"role": 0, "kind": "basic", "keys": []})
    );
}

#[test]
fn a_matching_commit_installs_the_accepted_key_and_queues_a_noop() {
    let keys = json!([[9, "01*256", null, 4]]);
    let mut steps = vec![noop(4)];
    steps.extend(receive(vec![commit(5, 1234)]));
    let results = run(chat(73, 2, session(5, "accepted"), keys), steps);
    assert_eq!(
        results[1]["outgoing"],
        json!([[2, 3, "noop", 46], [3, 4, "noop", 46], [4, 5, "noop", 73]])
    );
    assert_eq!(results[1]["state"]["rekey"], json!(null));
    assert_eq!(
        results[1]["state"]["keys"],
        json!([[9, "01*256", null, 4], [1234, "07*256", 2, 0]])
    );
}

#[test]
fn a_peer_request_is_accepted_unless_our_larger_request_is_pending() {
    let ga = [0x44; 256];
    let accepted = |id: i64| json!([0, 1, "pfsAccept", 144, id, "44*256", 256]);
    for existing in [
        Value::Null,
        session(5, "accepting"),
        session(5, "accepted"),
        session(3, "requesting"),
        session(3, "requested"),
    ] {
        let results = run(
            chat(144, 0, existing, json!([])),
            receive(vec![request(4, &ga)]),
        );
        assert_eq!(results[1]["outgoing"], json!([accepted(4)]));
        assert_eq!(results[1]["state"]["rekey"], json!([4, "accepting"]));
    }
    for existing in [session(9, "requesting"), session(9, "requested")] {
        let results = run(
            chat(144, 0, existing.clone(), json!([])),
            receive(vec![request(4, &ga)]),
        );
        assert_eq!(results[1]["outgoing"], json!([]));
        assert_eq!(results[1]["state"]["rekey"][0], json!(9));
    }
    for existing in [session(4, "requesting"), session(4, "requested")] {
        let results = run(
            chat(144, 0, existing, json!([])),
            receive(vec![request(4, &ga)]),
        );
        assert_eq!(results[1]["outgoing"], json!([]));
        assert_eq!(results[1]["state"]["rekey"], json!(null));
    }
}

fn assert_requesting(state: &Value) {
    assert!(state["rekey"][0].is_i64());
    assert_eq!(state["rekey"][1], json!("requesting"));
}

#[test]
fn a_key_used_one_hundred_times_starts_a_rekey_session_once() {
    let keys = |uses: i32| json!([[9, "01*256", null, uses]]);
    let results = run(
        chat(101, 0, Value::Null, keys(99)),
        vec![step("initiate"), dump()],
    );
    assert_eq!(results[0]["outgoing"], json!([]));
    assert_eq!(results[0]["state"]["rekey"], json!(null));
    let results = run(
        chat(101, 0, Value::Null, keys(100)),
        vec![step("initiate"), step("initiate"), dump()],
    );
    assert_eq!(
        results[0]["outgoing"],
        json!([[0, 1, "pfsRequest", 101, true, 256]])
    );
    assert_requesting(&results[0]["state"]);
    assert_eq!(results[0]["state"]["keys"], keys(100));
    for untouched in [
        json!({"role": 0, "kind": "basic", "keys": keys(100)}),
        chat(101, 0, session(5, "accepting"), keys(100)),
        chat(101, 0, Value::Null, json!([])),
    ] {
        let results = run(untouched, vec![step("initiate"), dump()]);
        assert_eq!(results[0]["outgoing"], json!([]));
    }
}

#[test]
fn the_rekey_check_reads_the_newest_key_valid_at_the_next_outgoing_index() {
    let keys = |newest: i32| {
        json!([
            [1, "01*256", null, 100],
            [2, "02*256", 0, 100],
            [3, "03*256", 2, newest],
            [4, "04*256", 3, 100],
            [5, "05*256", 1, 100]
        ])
    };
    for (newest, expected) in [(99, 0), (100, 1)] {
        let results = run(
            chat(144, 1, Value::Null, keys(newest)),
            vec![noop(3), step("initiate"), dump()],
        );
        assert_eq!(
            results[0]["outgoing"].as_array().unwrap().len(),
            3 + expected,
            "{newest}"
        );
    }
    let results = run(
        chat(
            144,
            0,
            Value::Null,
            json!([[1, "01*256", null, 100], [2, "02*256", 5, 0]]),
        ),
        vec![step("initiate"), dump()],
    );
    assert_eq!(
        results[0]["outgoing"],
        json!([[0, 1, "pfsRequest", 144, true, 256]])
    );
}

#[test]
fn an_outgoing_operation_counts_a_key_use_and_may_start_a_rekey() {
    let results = run(
        chat(144, 0, Value::Null, json!([[9, "01*256", null, 98]])),
        vec![step("outgoing"), dump(), step("outgoing"), dump()],
    );
    assert_eq!(results[0]["outgoing"], json!([[0, 1, "noop", 144]]));
    assert_eq!(
        results[0]["state"]["keys"],
        json!([[9, "01*256", null, 99]])
    );
    assert_eq!(results[0]["state"]["rekey"], json!(null));
    assert_eq!(
        results[1]["outgoing"],
        json!([
            [0, 1, "noop", 144],
            [1, 2, "noop", 144],
            [2, 3, "pfsRequest", 144, true, 256]
        ])
    );
    assert_eq!(
        results[1]["state"]["keys"],
        json!([[9, "01*256", null, 100]])
    );
    assert_requesting(&results[1]["state"]);
}

#[test]
fn an_outgoing_use_is_counted_against_the_incoming_index_of_the_operation() {
    let results = run(
        chat(
            144,
            10,
            Value::Null,
            json!([[1, "01*256", 0, 99], [2, "02*256", 5, 0]]),
        ),
        vec![noop(10), step("outgoing"), dump()],
    );
    assert_eq!(
        results[0]["state"]["keys"],
        json!([[1, "01*256", 0, 99], [2, "02*256", 5, 1]])
    );
    assert_eq!(results[0]["state"]["rekey"], json!(null));
    assert_eq!(results[0]["outgoing"].as_array().unwrap().len(), 11);
}
