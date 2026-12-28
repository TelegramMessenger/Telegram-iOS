use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut results = crate::common::batch("linked-secret_in_layers", &[input]);
    results.pop().unwrap().as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn longs(values: &[i64]) -> Bytes {
    let mut out = words(&[0x1cb5c415, values.len() as u32]);
    values.iter().for_each(|x| out.extend(long(*x)));
    out
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn service(random_id: i64, action: Bytes) -> Bytes {
    [words(&[0x73164160]), long(random_id), action].concat()
}
fn service8(random_id: i64, action: Bytes) -> Bytes {
    [
        words(&[0xaa48327d]),
        long(random_id),
        bytes(&[9; 3]),
        action,
    ]
    .concat()
}
fn text8(random_id: i64, text: &str) -> Bytes {
    [
        words(&[0x1f814f1f]),
        long(random_id),
        bytes(&[9; 3]),
        bytes(text.as_bytes()),
        words(&[0x089f5c4a]),
    ]
    .concat()
}
fn text73(random_id: i64, text: &str) -> Bytes {
    [
        words(&[0x91cc4674, 0]),
        long(random_id),
        int(0),
        bytes(text.as_bytes()),
    ]
    .concat()
}
fn text46(random_id: i64, text: &str) -> Bytes {
    [
        words(&[0x36b091de, 0]),
        long(random_id),
        int(0),
        bytes(text.as_bytes()),
    ]
    .concat()
}
fn text_with_entities(layer: i32, random_id: i64, text: &str, entities: &[Bytes]) -> Bytes {
    let constructor = if layer == 46 { 0x36b091de } else { 0x91cc4674 };
    [
        words(&[constructor, 1 << 7]),
        long(random_id),
        int(0),
        bytes(text.as_bytes()),
        words(&[0x1cb5c415, entities.len() as u32]),
        entities.concat(),
    ]
    .concat()
}
fn voice73(random_id: i64) -> Bytes {
    [
        words(&[0x91cc4674, 1 << 9]),
        long(random_id),
        int(0),
        bytes(b""),
        words(&[0x57e0a9cb]),
        int(3),
        bytes(b"audio/ogg"),
        int(40),
        bytes(&[1; 32]),
        bytes(&[2; 32]),
    ]
    .concat()
}
fn delete(ids: &[i64]) -> Bytes {
    [words(&[0x65614304]), longs(ids)].concat()
}
fn flush() -> Bytes {
    words(&[0x6719e45c])
}
fn notify(layer: i32) -> Bytes {
    [words(&[0xf3048883]), int(layer)].concat()
}
fn read(ids: &[i64]) -> Bytes {
    [words(&[0x0c4f40be]), longs(ids)].concat()
}
fn screenshot() -> Bytes {
    [words(&[0x8ac1f475]), longs(&[])].concat()
}
fn ttl(seconds: i32) -> Bytes {
    [words(&[0xa1733aec]), int(seconds)].concat()
}
fn resend(from: i32, to: i32) -> Bytes {
    [words(&[0x511110b0]), int(from), int(to)].concat()
}

fn op(layer: i32, date: i32, body: Bytes) -> Value {
    json!({"layer": layer, "date": date, "body": hex(&body)})
}
fn seq(layer: i32, date: i32, peer_received: i32, index: i32, body: Bytes) -> Value {
    json!({"layer": layer, "date": date, "body": hex(&body), "seq": [peer_received, index]})
}
fn add(ops: Vec<Value>) -> Value {
    json!({"do": "add", "ops": ops})
}
fn noop(count: i32) -> Value {
    json!({"do": "noop", "count": count})
}
fn process() -> Value {
    json!({"do": "process"})
}
fn dump(parts: &[&str]) -> Value {
    json!({"do": "dump", "parts": parts})
}

fn basic(role: i32) -> Value {
    json!({"role": role, "kind": "basic"})
}
fn sequence(
    role: i32,
    layer: i32,
    local: Value,
    remote: Value,
    base_in: i32,
    base_out: i32,
    top: Value,
) -> Value {
    json!({"role": role, "kind": "sequence", "layer": layer, "local": local, "remote": remote,
        "in": base_in, "out": base_out, "top": top})
}
fn described(mut state: Value) -> Value {
    state["keys"] = json!([]);
    state
}
fn steady(role: i32, top: Value) -> Value {
    sequence(role, 144, json!(144), json!(144), 0, 0, top)
}
fn peer(state: i32, timeout: Value) -> Value {
    json!([state, timeout, 0, 99, 4000, 1700])
}
fn incoming_message(id: i32, guid: i64, date: i32, text: &str) -> Value {
    json!({"id": [2, id], "guid": guid, "date": date, "flags": 4, "text": text, "from": 4000})
}
fn screenshot_message(id: i32, guid: i64, date: i32) -> Value {
    let mut value = incoming_message(id, guid, date, "");
    value["media"] = json!([["screenshot"]]);
    value
}
fn timeout_message(id: i32, guid: i64, date: i32, period: i32) -> Value {
    let mut value = incoming_message(id, guid, date, "");
    value["media"] = json!([["timeout", period]]);
    value
}
fn row(tag: i32, date: i32, layer: i32, sequence: Value, body: Bytes) -> Value {
    json!([tag, date, layer, sequence, hex(&body), null])
}

#[test]
fn basic_layer_applies_each_legacy_action_in_log_order() {
    let results = run(json!({"chat": basic(0), "steps": [
        add(vec![
            op(8, 100, text8(11, "first")),
            op(8, 101, service8(12, screenshot())),
            op(8, 102, service8(13, ttl(60))),
            op(8, 103, service8(14, read(&[11]))),
            op(8, 104, words(&[0x1f814f1f])),
            op(46, 105, text46(15, "too new")),
            op(8, 106, service8(16, notify(45))),
        ]),
        process(),
        dump(&["state", "peer", "incoming", "outgoing", "messages"]),
        add(vec![op(8, 107, service8(17, delete(&[11, 12, 13, 555])))]),
        process(),
        dump(&["messages"]),
        add(vec![op(8, 108, service8(18, flush())), op(8, 109, text8(19, "after"))]),
        process(),
        dump(&["messages", "incoming"]),
    ]}));
    assert_eq!(results[0], json!({"added": [11, 12, 13]}));
    let mut state = described(basic(0));
    state["timeout"] = json!(60);
    assert_eq!(results[1]["state"], state);
    assert_eq!(results[1]["peer"], peer(2, json!(60)));
    assert_eq!(results[1]["incoming"], json!([]));
    assert_eq!(results[1]["outgoing"], json!([]));
    assert_eq!(
        results[1]["messages"],
        json!([
            incoming_message(0, 11, 100, "first"),
            screenshot_message(1, 12, 101),
            timeout_message(2, 13, 102, 60)
        ])
    );
    assert_eq!(results[2], json!({"added": []}));
    assert_eq!(
        results[3]["messages"],
        json!([screenshot_message(1, 12, 101)])
    );
    assert_eq!(results[4], json!({"added": [19]}));
    assert_eq!(
        results[5],
        json!({"incoming": [], "messages": [incoming_message(9, 19, 109, "after")]})
    );
}

#[test]
fn unknown_layer_stops_the_queue_and_keeps_the_entry() {
    let unknown = text8(21, "later");
    let results = run(json!({"chat": basic(1), "steps": [
        add(vec![
            op(8, 100, text8(20, "kept")),
            op(17, 101, unknown.clone()),
            op(8, 102, service8(22, ttl(5))),
        ]),
        process(),
        dump(&["state", "incoming", "messages"]),
    ]}));
    assert_eq!(results[0], json!({"added": [20]}));
    assert_eq!(results[1]["state"], described(basic(1)));
    assert_eq!(
        results[1]["incoming"],
        json!([
            row(1, 101, 17, Value::Null, unknown),
            row(2, 102, 8, Value::Null, service8(22, ttl(5)))
        ])
    );
    assert_eq!(
        results[1]["messages"],
        json!([incoming_message(0, 20, 100, "kept")])
    );
}

#[test]
fn layer_notification_upgrades_a_basic_chat_to_each_sequence_layer() {
    for (role, remote, active, local, reported_layer, support) in [
        (0, 150, 144, 144, 144, 144),
        (1, 120, 101, 101, 101, 101),
        (0, 80, 73, 73, 73, 144),
        (1, 46, 73, 46, 73, 144),
    ] {
        let results = run(json!({"chat": basic(role), "steps": [
            noop(2),
            add(vec![
                op(8, 100, service8(31, notify(remote))),
                op(8, 101, text8(32, "no sequence")),
                op(8, 102, service8(33, notify(remote))),
            ]),
            process(),
            dump(&["state", "peer", "incoming", "outgoing", "messages"]),
        ]}));
        assert_eq!(results[0], json!({"added": []}), "{remote}");
        assert_eq!(
            results[1]["state"],
            described(sequence(
                role,
                active,
                json!(local),
                json!(remote),
                0,
                2,
                Value::Null
            )),
            "{remote}"
        );
        assert_eq!(results[1]["peer"], json!([2, null, role, 99, 4000, 1700]));
        assert_eq!(results[1]["incoming"], json!([]));
        assert_eq!(
            results[1]["outgoing"],
            json!([
                [0, 1, "noop", 46],
                [1, 2, "noop", 46],
                [2, 3, "report", reported_layer, support]
            ]),
            "{remote}"
        );
        assert_eq!(results[1]["messages"], json!([]));
    }
}

#[test]
fn sequence_layer_notification_renegotiates_only_when_the_remote_layer_changes() {
    for (active, local, old_remote, new_remote, expected_active, expected_local, report) in [
        (46, Value::Null, json!(46), 101, 101, json!(144), Some(101)),
        (73, json!(144), json!(73), 101, 101, json!(144), None),
        (46, json!(46), Value::Null, 46, 46, json!(144), Some(46)),
        (46, json!(101), json!(46), 73, 73, json!(144), Some(73)),
        (73, Value::Null, json!(73), 144, 144, json!(144), Some(144)),
        (73, Value::Null, json!(73), 66, 144, json!(144), Some(144)),
        (101, json!(101), json!(101), 101, 101, json!(101), None),
        (144, Value::Null, json!(144), 101, 144, Value::Null, None),
    ] {
        let results = run(
            json!({"chat": sequence(0, active, local, old_remote, 0, 0, Value::Null), "steps": [
                add(vec![seq(46, 100, 0, 0, service(41, notify(new_remote)))]),
                process(),
                dump(&["state", "incoming", "outgoing"]),
            ]}),
        );
        assert_eq!(
            results[1]["state"],
            described(sequence(
                0,
                expected_active,
                expected_local,
                json!(new_remote),
                0,
                0,
                json!(0)
            )),
            "{active} {new_remote}"
        );
        assert_eq!(results[1]["incoming"], json!([]));
        let outgoing = match report {
            Some(layer) => json!([[0, 1, "report", layer, 144]]),
            None => json!([]),
        };
        assert_eq!(results[1]["outgoing"], outgoing, "{active} {new_remote}");
    }
}

#[test]
fn holes_request_a_resend_and_apply_in_sequence_once_filled() {
    for (role, parity) in [(0, 0), (1, 1)] {
        let third = text73(53, "third");
        let results = run(json!({"chat": steady(role, Value::Null), "steps": [
            add(vec![seq(144, 102, 0, 2, third.clone())]),
            process(),
            dump(&["state", "incoming", "outgoing", "messages"]),
            add(vec![
                seq(144, 100, 0, 0, text73(51, "first")),
                seq(144, 101, 0, 1, text73(52, "second")),
            ]),
            process(),
            add(vec![
                seq(144, 106, 0, 6, text73(57, "seventh")),
            ]),
            process(),
            dump(&["state", "incoming", "outgoing", "messages"]),
            add(vec![seq(144, 109, 0, 1, text73(58, "replayed"))]),
            process(),
            dump(&["state", "incoming"]),
        ]}));
        assert_eq!(results[0], json!({"added": []}));
        assert_eq!(results[1]["state"], described(steady(role, Value::Null)));
        assert_eq!(
            results[1]["incoming"],
            json!([row(2, 102, 144, json!([0, 2]), third)])
        );
        assert_eq!(
            results[1]["outgoing"],
            json!([[0, 1, "resend", 144, parity, 2 + parity]])
        );
        assert_eq!(results[1]["messages"], json!([]));
        assert_eq!(results[2], json!({"added": [51, 52, 53]}));
        assert_eq!(results[3], json!({"added": []}));
        assert_eq!(results[4]["state"], described(steady(role, json!(2))));
        assert_eq!(
            results[4]["incoming"],
            json!([row(6, 106, 144, json!([0, 6]), text73(57, "seventh"))])
        );
        assert_eq!(
            results[4]["outgoing"],
            json!([
                [0, 1, "resend", 144, parity, 2 + parity],
                [1, 2, "resend", 144, 6 + parity, 10 + parity]
            ])
        );
        assert_eq!(
            results[4]["messages"],
            json!([
                incoming_message(0, 51, 100, "first"),
                incoming_message(1, 52, 101, "second"),
                incoming_message(2, 53, 102, "third")
            ])
        );
        assert_eq!(results[5], json!({"added": []}));
        assert_eq!(results[6]["state"], described(steady(role, json!(2))));
        assert_eq!(results[6]["incoming"], results[4]["incoming"]);
    }
}

#[test]
fn processed_sequence_numbers_are_dropped_and_the_first_accepted_index_may_be_one() {
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        add(vec![seq(144, 101, 0, 1, text73(61, "starts at one"))]),
        process(),
        dump(&["state", "incoming"]),
        add(vec![
            seq(144, 100, 0, 0, text73(62, "stale")),
            seq(144, 102, 0, 2, text73(63, "next")),
            op(144, 103, text73(64, "no sequence")),
        ]),
        process(),
        dump(&["state", "incoming", "outgoing", "messages"]),
    ]}));
    assert_eq!(results[0], json!({"added": [61]}));
    assert_eq!(results[1]["state"], described(steady(0, json!(1))));
    assert_eq!(results[2], json!({"added": [63]}));
    assert_eq!(results[3]["state"], described(steady(0, json!(2))));
    assert_eq!(results[3]["incoming"], json!([]));
    assert_eq!(results[3]["outgoing"], json!([]));
    assert_eq!(
        results[3]["messages"],
        json!([
            incoming_message(1, 61, 101, "starts at one"),
            incoming_message(2, 63, 102, "next")
        ])
    );
}

#[test]
fn resend_requests_requeue_the_stored_operations_of_matching_parity() {
    for (role, parity) in [(0, 1), (1, 0)] {
        let results = run(
            json!({"chat": sequence(role, 144, json!(144), json!(144), 0, 1, Value::Null), "steps": [
                noop(4),
                add(vec![
                    seq(144, 100, 0, 0, service(70, resend(2 + parity, 4 + parity))),
                    seq(144, 101, 0, 1, service(71, resend(1 - parity, 3 - parity))),
                    seq(144, 102, 0, 2, service(72, resend(parity - 2, parity))),
                    seq(144, 103, 0, 3, service(73, resend(parity, parity - 2))),
                    seq(144, 104, 0, 4, service(74, resend(parity, 1 - parity))),
                    seq(144, 105, 0, 5, service(75, resend(4 + parity, 2 + parity))),
                ]),
                process(),
                dump(&["state", "incoming", "outgoing", "messages"]),
            ]}),
        );
        assert_eq!(results[0], json!({"added": []}));
        assert_eq!(
            results[1]["state"],
            described(sequence(role, 144, json!(144), json!(144), 0, 1, json!(5)))
        );
        assert_eq!(results[1]["incoming"], json!([]));
        assert_eq!(
            results[1]["outgoing"],
            json!([[1, 2, "noop", 46], [2, 5, "noop", 46], [3, 6, "noop", 46]])
        );
        assert_eq!(results[1]["messages"], json!([]));
    }
}

#[test]
fn a_resend_request_for_a_missing_operation_blocks_every_incoming_message() {
    let request = service(81, resend(1, 9));
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        noop(2),
        add(vec![
            seq(144, 100, 0, 0, text73(80, "blocked")),
            seq(144, 101, 0, 1, request.clone()),
        ]),
        process(),
        dump(&["state", "incoming", "outgoing", "messages"]),
        process(),
        dump(&["outgoing"]),
    ]}));
    assert_eq!(results[0], json!({"added": []}));
    assert_eq!(results[1]["state"], described(steady(0, Value::Null)));
    assert_eq!(
        results[1]["incoming"],
        json!([
            row(0, 100, 144, json!([0, 0]), text73(80, "blocked")),
            row(1, 101, 144, json!([0, 1]), request)
        ])
    );
    assert_eq!(
        results[1]["outgoing"],
        json!([[0, 3, "noop", 46], [1, 4, "noop", 46]])
    );
    assert_eq!(results[1]["messages"], json!([]));
    assert_eq!(results[2], json!({"added": []}));
    assert_eq!(
        results[3]["outgoing"],
        json!([[0, 5, "noop", 46], [1, 6, "noop", 46]])
    );
}

#[test]
fn a_basic_chat_ignores_resend_requests_older_than_sequence_numbers() {
    let request = service(82, resend(1, 9));
    let results = run(json!({"chat": basic(0), "steps": [
        add(vec![op(46, 100, request)]),
        process(),
        dump(&["incoming", "outgoing"]),
    ]}));
    assert_eq!(results[1], json!({"incoming": [], "outgoing": []}));
}

#[test]
fn the_highest_acknowledged_sequence_number_drops_older_outgoing_operations() {
    for (base, received, remaining) in [
        (0, 0, vec![0, 1, 2, 3, 4]),
        (2, 0, vec![2, 3, 4]),
        (2, 1, vec![3, 4]),
        (0, 3, vec![3, 4]),
        (2, 3, vec![]),
    ] {
        let results = run(
            json!({"chat": sequence(0, 144, json!(144), json!(144), 0, base, Value::Null), "steps": [
                noop(5),
                add(vec![
                    seq(144, 100, received, 0, text73(90, "a")),
                    seq(144, 101, 0, 1, text73(91, "b")),
                ]),
                process(),
                dump(&["outgoing"]),
            ]}),
        );
        let expected: Vec<Value> = remaining
            .iter()
            .map(|tag| json!([tag, tag + 1, "noop", 46]))
            .collect();
        assert_eq!(results[1]["outgoing"], json!(expected), "{base} {received}");
    }
    let results = run(json!({"chat": basic(0), "steps": [
        noop(2),
        add(vec![seq(8, 100, 7, 0, text8(92, "basic ignores acknowledgements"))]),
        process(),
        dump(&["outgoing"]),
    ]}));
    assert_eq!(
        results[1]["outgoing"],
        json!([[0, 1, "noop", 46], [1, 2, "noop", 46]])
    );
}

#[test]
fn a_chat_without_an_established_key_discards_one_operation_per_pass() {
    for (kind, tag, peer_state) in [
        ("terminated", "terminated", 0),
        ("accepting", "accepting", 1),
    ] {
        let second = text73(101, "second");
        let results = run(json!({"chat": {"role": 0, "kind": kind}, "steps": [
            add(vec![op(144, 100, text73(100, "first")), op(144, 101, second.clone())]),
            process(),
            dump(&["state", "peer", "incoming", "messages"]),
            process(),
            dump(&["incoming"]),
        ]}));
        assert_eq!(results[0], json!({"added": []}));
        assert_eq!(
            results[1]["state"],
            json!({"role": 0, "kind": tag, "keys": []})
        );
        assert_eq!(results[1]["peer"], peer(peer_state, Value::Null));
        assert_eq!(
            results[1]["incoming"],
            json!([row(1, 101, 144, Value::Null, second)])
        );
        assert_eq!(results[1]["messages"], json!([]));
        assert_eq!(results[3]["incoming"], json!([]));
    }
}

#[test]
fn an_unparseable_layer_46_message_leaves_a_hole_but_newer_layers_consume_the_number() {
    let broken = |constructor: u32| words(&[constructor, 0]);
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        add(vec![
            seq(46, 100, 0, 0, broken(0x36b091de)),
            seq(46, 101, 0, 1, text46(110, "accepted as first")),
            seq(46, 102, 0, 2, broken(0x36b091de)),
            seq(46, 103, 0, 3, text46(111, "stuck")),
        ]),
        process(),
        dump(&["state", "incoming", "outgoing"]),
    ]}));
    assert_eq!(results[0], json!({"added": [110]}));
    assert_eq!(results[1]["state"], described(steady(0, json!(1))));
    assert_eq!(
        results[1]["incoming"],
        json!([row(3, 103, 46, json!([0, 3]), text46(111, "stuck"))])
    );
    assert_eq!(results[1]["outgoing"], json!([[0, 1, "resend", 46, 4, 4]]));

    for layer in [73, 101, 144] {
        let results = run(json!({"chat": steady(0, Value::Null), "steps": [
            add(vec![
                seq(layer, 100, 0, 0, broken(0x91cc4674)),
                seq(layer, 101, 0, 1, broken(0x91cc4674)),
                seq(layer, 102, 0, 2, text73(112, "delivered")),
            ]),
            process(),
            dump(&["state", "incoming", "outgoing"]),
        ]}));
        assert_eq!(results[0], json!({"added": [112]}), "{layer}");
        assert_eq!(
            results[1]["state"],
            described(steady(0, json!(2))),
            "{layer}"
        );
        assert_eq!(results[1]["incoming"], json!([]));
        assert_eq!(results[1]["outgoing"], json!([]));
    }
}

#[test]
fn incoming_entities_are_bounded_before_storage_in_every_supported_entity_layer() {
    let max = i32::MAX;
    let offset = (max - 1) as u32;
    let common = [
        (0xfa04579d, "mention"),
        (0x6f635b0d, "hashtag"),
        (0x6cef8ac7, "command"),
        (0x6ed02538, "url"),
        (0x64e475c2, "email"),
        (0xbd610bc9, "bold"),
        (0x826f8b60, "italic"),
        (0x28a20571, "code"),
    ];
    let mut operations = Vec::new();
    let mut expected = Vec::new();
    for (index, layer) in [46, 73, 101, 144].into_iter().enumerate() {
        let (mut entities, mut rows): (Vec<_>, Vec<_>) = common
            .map(|(id, kind)| (words(&[id, offset, 2]), json!([max - 1, max, kind])))
            .into_iter()
            .unzip();
        entities.extend([
            [words(&[0x73924be0, offset, 2]), bytes(b"swift")].concat(),
            [words(&[0x76a6d327, offset, 2]), bytes(b"https://t.me")].concat(),
            words(&[0xbd610bc9, i32::MIN as u32, 3]),
            words(&[0x826f8b60, 5, i32::MIN as u32]),
            words(&[0x28a20571, 1, 2]),
            words(&[0xbb92ba95, 1, 2]),
        ]);
        rows.extend([
            json!([max - 1, max, "pre", "swift"]),
            json!([max - 1, max, "textUrl", "https://t.me"]),
            json!([0, 3, "bold"]),
            json!([5, 5, "italic"]),
            json!([1, 3, "code"]),
        ]);
        if layer >= 101 {
            entities.extend([0xbf0693d4, 0x9c4e7e8b, 0x020df5d0].map(|id| words(&[id, offset, 2])));
            rows.extend([
                json!([max - 1, max, "strike"]),
                json!([max - 1, max, "underline"]),
                json!([max - 1, max, "quote", false]),
            ]);
        }
        if layer == 144 {
            let emoji = 9_000_000_000;
            entities.extend([
                words(&[0x32ca960f, offset, 2]),
                [words(&[0xc8cf05f8, offset, 2]), long(emoji)].concat(),
            ]);
            rows.extend([
                json!([max - 1, max, "spoiler"]),
                json!([max - 1, max, "emoji", false, emoji]),
            ]);
        }
        let index = index as i32;
        let date = 100 + index;
        let guid = i64::from(layer);
        let text = "hello";
        operations.push(seq(
            layer,
            date,
            0,
            index,
            text_with_entities(layer, guid, text, &entities),
        ));
        let mut message = incoming_message(index, guid, date, text);
        message["tags"] = json!(8);
        message["attrs"] = json!([["entities", rows]]);
        expected.push(message);
    }
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        add(operations), process(), dump(&["messages", "incoming"]),
    ]}));
    assert_eq!(results[0], json!({"added": [46, 73, 101, 144]}));
    assert_eq!(results[1], json!({"messages": expected, "incoming": []}));
}

#[test]
fn autoremove_timeout_updates_state_and_peer_and_zero_clears_it() {
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        add(vec![seq(144, 100, 0, 0, service(120, ttl(30)))]),
        process(),
        dump(&["state", "peer", "messages"]),
        add(vec![seq(144, 101, 0, 1, service(121, ttl(0)))]),
        process(),
        dump(&["state", "peer", "messages"]),
    ]}));
    let mut state = described(steady(0, json!(0)));
    state["timeout"] = json!(30);
    assert_eq!(results[1]["state"], state);
    assert_eq!(results[1]["peer"], peer(2, json!(30)));
    assert_eq!(
        results[1]["messages"],
        json!([timeout_message(0, 120, 100, 30)])
    );
    assert_eq!(results[3]["state"], described(steady(0, json!(1))));
    assert_eq!(results[3]["peer"], peer(2, Value::Null));
    assert_eq!(
        results[3]["messages"],
        json!([
            timeout_message(0, 120, 100, 30),
            timeout_message(1, 121, 101, 0)
        ])
    );
}

#[test]
fn read_delete_and_clear_actions_apply_by_random_id_and_spare_screenshots() {
    let mut voice = incoming_message(0, 130, 100, "");
    voice["tags"] = json!(16);
    voice["attrs"] = json!([["consumable", false]]);
    voice["media"] = json!([[
        "file",
        10,
        500,
        "audio/ogg",
        40,
        ["secret", 500, 501, 64, 40, 2, "01*32", "02*32"],
        [],
        [["audio", true, 3, null, null, null]]
    ]]);
    let mut op_voice = seq(73, 100, 0, 0, voice73(130));
    op_voice["file"] = json!([500, 501, 64, 2, 9]);
    let results = run(json!({"chat": steady(0, Value::Null), "steps": [
        add(vec![
            op_voice,
            seq(73, 101, 0, 1, service(131, screenshot())),
            seq(73, 102, 0, 2, text73(132, "text")),
        ]),
        process(),
        dump(&["messages"]),
        add(vec![seq(73, 103, 0, 3, service(133, read(&[130, 999])))]),
        process(),
        dump(&["messages"]),
        add(vec![seq(73, 104, 0, 4, service(134, delete(&[999])))]),
        process(),
        add(vec![seq(73, 105, 0, 5, service(135, delete(&[131, 132])))]),
        process(),
        dump(&["messages"]),
        add(vec![seq(73, 106, 0, 6, service(136, flush()))]),
        process(),
        dump(&["messages", "incoming"]),
    ]}));
    let text = incoming_message(2, 132, 102, "text");

    assert_eq!(
        results[1]["messages"],
        json!([voice, screenshot_message(1, 131, 101), text])
    );
    let mut consumed = voice.clone();
    consumed["attrs"] = json!([["consumable", true]]);
    assert_eq!(
        results[3]["messages"],
        json!([consumed, screenshot_message(1, 131, 101), text])
    );
    assert_eq!(
        results[6]["messages"],
        json!([consumed, screenshot_message(1, 131, 101)])
    );
    assert_eq!(results[8], json!({"messages": [], "incoming": []}));
}
