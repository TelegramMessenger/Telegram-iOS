use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SERVICE: &str = "messages.sendEncryptedService";
const PEER: i64 = 7;
const FINGERPRINT: i64 = 0x1122_3344_5566_7788;
const VECTOR: u32 = 0x1cb5_c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn tl_bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let n = data.len();
        vec![254, n as u8, (n >> 8) as u8, (n >> 16) as u8]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}
fn vector(ids: &[i64]) -> Bytes {
    let mut out = words(&[VECTOR, ids.len() as u32]);
    for id in ids {
        out.extend(long(*id));
    }
    out
}
fn chat(role: &str, layer: i32, keys: Value) -> Value {
    json!({"peer":true,"chatState":true,"role":role,"state":"sequence","layer":layer,
        "baseIn":0,"baseOut":0,"top":null,"keys":keys})
}
fn keys() -> Value {
    json!([[FINGERPRINT, 3, 0, 0]])
}
fn basic(role: &str) -> Value {
    json!({"peer":true,"chatState":true,"role":role,"state":"basic","keys":[[FINGERPRINT, 3, null, 0]]})
}
fn op(name: &str, layer: i32, action: i64) -> Value {
    json!({"op":name,"layer":layer,"action":action,"delivered":false})
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn message(gid: i64, time: i32, text: &str) -> Value {
    json!({"gid":gid,"time":time,"text":text,"forward":false})
}
fn input(chat: Value, ops: Value, messages: Value, replies: Vec<Value>) -> Value {
    json!({"chat":chat,"ops":ops,"messages":messages,"stuck":false,
        "replies":{SERVICE:replies}})
}
fn sent_at(date: u32) -> Value {
    json!({"ok":hex(&words(&[0x560f_8935, date]))})
}
fn failed(error: &str) -> Value {
    json!({"error":error})
}
fn head(random_id: i64) -> String {
    let mut out = words(&[0x32d4_39a4, 0xf141_b5e1, PEER as u32]);
    out.extend(long(4007));
    out.extend(long(random_id));
    hex(&out)
}
fn blank(value: &mut Value, offset: usize, length: usize) {
    let text = value.as_str().unwrap();
    assert!(
        text.len() >= 2 * (offset + length),
        "short plaintext {text}"
    );
    let mut out = text[..2 * offset].to_string();
    out.push_str(&"00".repeat(length));
    out.push_str(&text[2 * (offset + length)..]);
    *value = json!(out);
}
fn service(action_id: i64, action: &[u8]) -> Bytes {
    [words(&[0x7316_4160]), long(action_id), action.to_vec()].concat()
}
fn layered(layer: i32, in_seq: i32, out_seq: i32, body: Bytes) -> String {
    hex(&[
        words(&[0x1be3_1789]),
        tl_bytes(&[0; 15]),
        words(&[layer as u32, in_seq as u32, out_seq as u32]),
        body,
    ]
    .concat())
}
fn layer8(action_id: i64, action: &[u8]) -> String {
    hex(&[
        words(&[0xaa48_327d]),
        long(action_id),
        tl_bytes(&[0; 15]),
        action.to_vec(),
    ]
    .concat())
}
fn sent(random_id: i64, mode: &str, plain: String) -> Value {
    json!({"method":SERVICE,"head":head(random_id),"fingerprint":FINGERPRINT,"tail":"",
        "mode":mode,"plain":plain})
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-secret_out_actions", inputs)
}
fn mask(output: &mut Value) {
    for item in output["sent"].as_array_mut().unwrap() {
        let plain = item["plain"].as_str().unwrap();
        if plain.starts_with("8917e31b") {
            blank(&mut item["plain"], 5, 15);
        } else if plain.starts_with("7d3248aa") {
            blank(&mut item["plain"], 13, 15);
        }
    }
}
fn actions(layer: i32) -> Vec<(Value, Bytes)> {
    let ids = [9_007_199_254_740_993_i64, -5];
    let gids = json!(ids);
    let session = -77_i64;
    vec![
        (
            with(op("delete", layer, 101), "ids", gids.clone()),
            [words(&[0x6561_4304]), vector(&ids)].concat(),
        ),
        (
            with(
                with(op("screenshot", layer, 102), "ids", gids.clone()),
                "message",
                json!(0),
            ),
            [words(&[0x8ac1_f475]), vector(&ids)].concat(),
        ),
        (op("clear", layer, 103), words(&[0x6719_e45c])),
        (
            with(
                with(op("resend", layer, 104), "from", json!(3)),
                "to",
                json!(11),
            ),
            words(&[0x5111_10b0, 3, 11]),
        ),
        (
            with(op("report", layer, 105), "support", json!(144)),
            words(&[0xf304_8883, 144]),
        ),
        (
            with(
                with(op("commit", layer, 106), "session", json!(session)),
                "fingerprint",
                json!(-9),
            ),
            [words(&[0xec2e_0b9b]), long(session), long(-9)].concat(),
        ),
        (
            with(op("abort", layer, 107), "session", json!(session)),
            [words(&[0xdd05_ec6b]), long(session)].concat(),
        ),
        (op("noop", layer, 108), words(&[0xa82f_dd63])),
        (
            with(op("read", layer, 109), "ids", gids),
            [words(&[0x0c4f_40be]), vector(&ids)].concat(),
        ),
        (
            with(
                with(op("ttl", layer, 110), "timeout", json!(86400)),
                "message",
                json!(1),
            ),
            words(&[0xa173_3aec, 86400]),
        ),
    ]
}

#[test]
fn every_sequenced_service_action_serializes_in_log_order_for_each_layer_and_role() {
    let cases = [
        (46, "creator", "v1"),
        (73, "participant", "v2"),
        (101, "creator", "v2"),
        (144, "participant", "v2"),
    ];
    let inputs: Vec<_> = cases
        .iter()
        .map(|(layer, role, _)| {
            let ops: Vec<_> = actions(*layer).into_iter().map(|x| x.0).collect();
            input(
                with(chat(role, *layer, keys()), "top", json!(4)),
                json!(ops),
                json!([message(501, 1000, "shot"), message(502, 1001, "timer")]),
                (0..10).map(|i| sent_at(2000 + i)).collect(),
            )
        })
        .collect();
    for (output, (layer, role, mode)) in run(&inputs).iter_mut().zip(cases) {
        mask(output);
        let creator = role == "creator";
        let in_seq = 10 + i32::from(!creator);
        let expected: Vec<_> = actions(layer)
            .iter()
            .enumerate()
            .map(|(index, (_, action))| {
                let out_seq = index as i32 * 2 + i32::from(creator);
                let id = 101 + index as i64;
                sent(
                    id,
                    mode,
                    layered(layer, in_seq, out_seq, service(id, action)),
                )
            })
            .collect();
        let names = [
            "delete",
            "screenshot",
            "clear",
            "resend",
            "report",
            "commit",
            "abort",
            "noop",
            "read",
            "ttl",
        ];
        let log: Vec<_> = names
            .iter()
            .enumerate()
            .map(|(index, name)| json!([index, false, false, true, name]))
            .collect();
        assert_eq!(
            output,
            &json!({"completed":true,"sent":expected,"log":log,"messages":[
                {"flags":[],"time":2001,"text":"shot","countdown":null,"forward":null},
                {"flags":[],"time":2009,"text":"timer","countdown":null,"forward":null}]}),
            "layer {layer}"
        );
    }
}

#[test]
fn basic_layer_actions_use_the_indefinite_key_first_protocol_and_leave_no_log() {
    let ids = [33_i64];
    let cases = vec![
        (
            with(op("delete", 8, 201), "ids", json!(ids)),
            [words(&[0x6561_4304]), vector(&ids)].concat(),
        ),
        (
            with(
                with(op("screenshot", 8, 202), "ids", json!(ids)),
                "message",
                json!(0),
            ),
            [words(&[0x8ac1_f475]), vector(&ids)].concat(),
        ),
        (op("clear", 8, 203), words(&[0x6719_e45c])),
        (
            with(op("report", 8, 204), "support", json!(101)),
            words(&[0xf304_8883, 101]),
        ),
        (
            with(op("read", 8, 205), "ids", json!(ids)),
            [words(&[0x0c4f_40be]), vector(&ids)].concat(),
        ),
        (
            with(
                with(op("ttl", 8, 206), "timeout", json!(5)),
                "message",
                json!(0),
            ),
            words(&[0xa173_3aec, 5]),
        ),
    ];
    let ops: Vec<_> = cases.iter().map(|x| x.0.clone()).collect();
    let inputs = [input(
        basic("creator"),
        json!(ops),
        json!([message(601, 1000, "basic")]),
        (0..6).map(|i| sent_at(3000 + i)).collect(),
    )];
    let mut output = run(&inputs).remove(0);
    mask(&mut output);
    let expected: Vec<_> = cases
        .iter()
        .enumerate()
        .map(|(index, (_, action))| {
            let id = 201 + index as i64;
            sent(id, "v1", layer8(id, action))
        })
        .collect();
    assert_eq!(
        output,
        json!({"completed":true,"sent":expected,"log":[],"messages":[
            {"flags":[],"time":3005,"text":"basic","countdown":null,"forward":null}]})
    );
}

#[test]
fn rejected_actions_are_dropped_and_fail_the_linked_message_keeping_forward_information() {
    let ttl = |action| {
        with(
            with(op("ttl", 144, action), "timeout", json!(9)),
            "message",
            json!(0),
        )
    };
    let read = |action| with(op("read", 144, action), "ids", json!([]));
    let forwarded = json!({"gid":701,"time":1000,"text":"f","forward":true,"autoremove":30});
    let chat = with(chat("creator", 144, keys()), "readUpTo", json!(9000));
    let inputs = [
        input(
            chat.clone(),
            json!([ttl(1), read(2)]),
            json!([forwarded.clone()]),
            vec![failed("ENCRYPTION_DECLINED"), failed("CHAT_ID_INVALID")],
        ),
        input(
            chat.clone(),
            json!([ttl(3)]),
            json!([forwarded.clone()]),
            vec![sent_at(4000)],
        ),
        input(
            chat,
            json!([ttl(4)]),
            json!([forwarded]),
            vec![json!({"ok":hex(&words(&[0x9493_ff32, 4100, 0xc21f_497e]))})],
        ),
    ];
    let mut outputs = run(&inputs);
    outputs.iter_mut().for_each(mask);
    let body = |id: i64, index: i32, action: Bytes| {
        sent(
            id,
            "v2",
            layered(144, 0, index * 2 + 1, service(id, &action)),
        )
    };
    let timer = words(&[0xa173_3aec, 9]);
    let empty_read = [words(&[0x0c4f_40be]), vector(&[])].concat();
    let forward = json!([77, 5, "sig"]);
    assert_eq!(
        outputs,
        vec![
            json!({"completed":true,"sent":[body(1, 0, timer.clone()), body(2, 1, empty_read)],"log":[],
                "messages":[{"flags":["failed"],"time":1000,"text":"f","countdown":null,"forward":forward}]}),
            json!({"completed":true,"sent":[body(3, 0, timer.clone())],"log":[[0,false,false,true,"ttl"]],
                "messages":[{"flags":[],"time":4000,"text":"f","countdown":4000,"forward":forward}]}),
            json!({"completed":true,"sent":[body(4, 0, timer)],"log":[[0,false,false,true,"ttl"]],
                "messages":[{"flags":[],"time":4100,"text":"f","countdown":4100,"forward":forward}]}),
        ]
    );
}

#[test]
fn delivered_operations_are_resent_under_a_fresh_transport_random_id() {
    let inputs = [input(
        chat("creator", 101, keys()),
        json!([with(op("noop", 101, 301), "delivered", json!(true))]),
        json!([]),
        vec![sent_at(1)],
    )];
    let mut output = run(&inputs).remove(0);
    mask(&mut output);
    let actual = output["sent"][0]["head"].as_str().unwrap().to_string();
    let prefix = head(301);
    assert_eq!(&actual[..40], &prefix[..40]);
    assert_ne!(actual, prefix);
    output["sent"][0]["head"] = json!(prefix);
    assert_eq!(
        output,
        json!({"completed":true,"sent":[sent(301, "v2", layered(101, 0, 1, service(301, &words(&[0xa82f_dd63]))))],
            "log":[[0,false,false,true,"noop"]],"messages":[]})
    );
}

#[test]
fn sequence_numbers_count_from_the_outgoing_base_and_operations_below_it_are_removed() {
    let ops = json!([op("noop", 73, 1), op("noop", 73, 2), op("noop", 73, 3)]);
    let chat = with(
        with(
            chat("participant", 73, json!([[FINGERPRINT, 3, null, 0]])),
            "baseOut",
            json!(2),
        ),
        "top",
        json!(0),
    );
    let inputs = [input(chat, ops, json!([]), (0..3).map(sent_at).collect())];
    let mut output = run(&inputs).remove(0);
    mask(&mut output);
    let noop = words(&[0xa82f_dd63]);
    let expected: Vec<_> = [(1, -4), (2, -2), (3, 0)]
        .iter()
        .map(|(id, out_seq)| sent(*id, "v2", layered(73, 3, *out_seq, service(*id, &noop))))
        .collect();
    assert_eq!(
        output,
        json!({"completed":true,"sent":expected,"log":[[2,false,false,true,"noop"]],"messages":[]})
    );
}

#[test]
fn newest_key_whose_range_covers_the_canonical_index_encrypts_and_falls_back_to_indefinite() {
    let ring = json!([
        [1, 10, null, 0],
        [2, 20, 1, 0],
        [3, 30, 3, 0],
        [4, 40, 2, 0]
    ]);
    let ops: Vec<_> = (0..5).map(|i| op("noop", 144, 400 + i)).collect();
    let inputs = [input(
        chat("creator", 144, ring),
        json!(ops),
        json!([]),
        (0..5).map(sent_at).collect(),
    )];
    let output = run(&inputs).remove(0);
    let used: Vec<_> = output["sent"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| json!([x["fingerprint"], x["mode"]]))
        .collect();
    assert_eq!(
        used,
        vec![
            json!([1, "v2"]),
            json!([2, "v2"]),
            json!([4, "v2"]),
            json!([3, "v2"]),
            json!([3, "v2"])
        ]
    );
}

#[test]
fn chats_without_a_usable_key_drop_operations_without_sending() {
    let ttl = |layer| {
        with(
            with(op("ttl", layer, 1), "timeout", json!(9)),
            "message",
            json!(0),
        )
    };
    let failed_message =
        json!([{"flags":["failed"],"time":1000,"text":"k","countdown":null,"forward":null}]);
    let states = [
        with(basic("creator"), "keys", json!([[FINGERPRINT, 3, 0, 0]])),
        chat("creator", 144, json!([[FINGERPRINT, 3, 5, 0]])),
        with(basic("creator"), "state", json!("terminated")),
        with(basic("creator"), "state", json!("handshake")),
    ];
    let inputs: Vec<_> = states
        .into_iter()
        .map(|state| {
            input(
                state,
                json!([ttl(144)]),
                json!([message(801, 1000, "k")]),
                vec![],
            )
        })
        .collect();
    for output in run(&inputs) {
        assert_eq!(
            output,
            json!({"completed":true,"sent":[],"log":[],"messages":failed_message})
        );
    }
}

#[test]
fn a_missing_peer_or_chat_state_keeps_the_taken_operation_in_the_queue() {
    let inputs: Vec<_> = ["peer", "chatState"]
        .iter()
        .map(|missing| {
            let state = with(basic("creator"), missing, json!(false));
            with(
                input(state, json!([op("clear", 8, 1)]), json!([]), vec![]),
                "stuck",
                json!(true),
            )
        })
        .collect();
    for output in run(&inputs) {
        assert_eq!(
            output,
            json!({"completed":false,"sent":[],"log":[[0,true,false,false,"clear"]],"messages":[]})
        );
    }
}

#[test]
fn an_operation_already_taken_before_a_restart_is_sent_without_being_taken_again() {
    let outputs = run(&[input(
        chat("creator", 144, keys()),
        json!([with(op("clear", 144, 103), "mutable", json!(false))]),
        json!([]),
        vec![sent_at(1)],
    )]);
    let mut output = outputs.into_iter().next().unwrap();
    mask(&mut output);
    assert_eq!(output["completed"], true);
    assert_eq!(
        output["sent"],
        json!([sent(
            103,
            "v2",
            layered(144, 0, 1, service(103, &words(&[0x6719_e45c])))
        )])
    );
    assert_eq!(output["log"], json!([[0, false, false, true, "clear"]]));
}
