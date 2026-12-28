use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PRIME: &str = concat!(
    "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d2",
    "2530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc97465129693284",
    "54f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a69581",
    "1051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d",
    "169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850c",
    "e929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b"
);
const OLD_FINGERPRINT: i64 = 5;
const CONFIG: &str = "messages.getDhConfig";
const REQUEST: &str = "messages.requestEncryption";
const SERVICE: &str = "messages.sendEncryptedService";
const DISCARD: &str = "messages.discardEncryption";
const SPAM: &str = "messages.reportEncryptedSpam";
const SUCCESSOR: &str = "messages.getFutureChatCreatorAfterLeave";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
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
fn seed(start: u8) -> String {
    hex(&(0..256)
        .map(|i| (i as u32 * 7 + start as u32) as u8)
        .collect::<Vec<_>>())
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn snapshot(output: &Value, step: usize) -> &Value {
    assert_eq!(output["steps"][step]["settled"], true);
    &output["steps"][step]["snapshot"]
}
fn ok(data: Bytes) -> Value {
    json!({"ok":hex(&data)})
}
fn error(value: &str) -> Value {
    json!({"error":value})
}
fn config() -> Value {
    ok([
        words(&[0x2c22_1edd, 3]),
        tl_bytes(&raw(PRIME)),
        words(&[9]),
        tl_bytes(&[]),
    ]
    .concat())
}
fn waiting() -> Value {
    ok([
        words(&[0x66b2_5953, 7]),
        long(4007),
        words(&[100]),
        long(1000),
        long(77),
    ]
    .concat())
}
fn yes() -> Value {
    ok(words(&[0x9972_75b5]))
}
fn sent(date: u32) -> Value {
    ok(words(&[0x560f_8935, date]))
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-secret_out_lifecycle", inputs)
}
fn input(chat: Value, actions: Vec<Value>, replies: Value) -> Value {
    json!({"account":true,"chat":chat,"users":[77],"actions":actions,"replies":replies})
}
fn chat(state: &str, layer: i32, timeout: Value) -> Value {
    json!({"state":state,"role":"creator","layer":layer,"local":144,"remote":144,"baseIn":0,"baseOut":0,
        "rekey":null,"timeout":timeout,"keys":[[OLD_FINGERPRINT, seed(3), 0, 0]]})
}
fn modmul(a: &[u64; 32], b: &[u64; 32], n: &[u64; 32], inverse: u64) -> [u64; 32] {
    let mut t = [0u64; 34];
    for &limb in a {
        let mut carry = 0u128;
        for j in 0..32 {
            let x = t[j] as u128 + limb as u128 * b[j] as u128 + carry;
            t[j] = x as u64;
            carry = x >> 64;
        }
        let x = t[32] as u128 + carry;
        t[32] = x as u64;
        t[33] = (x >> 64) as u64;
        let m = t[0].wrapping_mul(inverse);
        let mut carry = (t[0] as u128 + m as u128 * n[0] as u128) >> 64;
        for j in 1..32 {
            let x = t[j] as u128 + m as u128 * n[j] as u128 + carry;
            t[j - 1] = x as u64;
            carry = x >> 64;
        }
        let x = t[32] as u128 + carry;
        t[31] = x as u64;
        t[32] = t[33] + (x >> 64) as u64;
        t[33] = 0;
    }
    let mut out = [0u64; 32];
    let mut borrow = false;
    for j in 0..32 {
        let (x, first) = t[j].overflowing_sub(n[j]);
        let (x, second) = x.overflowing_sub(borrow as u64);
        out[j] = x;
        borrow = first || second;
    }
    if t[32] == 0 && borrow {
        out.copy_from_slice(&t[..32]);
    }
    out
}
fn limbs(data: &[u8]) -> [u64; 32] {
    let mut out = [0u64; 32];
    for (i, chunk) in data.rchunks(8).enumerate() {
        out[i] = chunk.iter().fold(0, |x, byte| x << 8 | *byte as u64);
    }
    out
}
fn power_of_three(exponent: &[u8]) -> Bytes {
    let n = limbs(&raw(PRIME));
    let mut inverse = 1u64;
    for _ in 0..6 {
        inverse = inverse.wrapping_mul(2u64.wrapping_sub(n[0].wrapping_mul(inverse)));
    }
    let inverse = inverse.wrapping_neg();
    let mut r = [0u64; 32];
    r[0] = 1;
    let double = |x: &[u64; 32]| {
        let mut out = *x;
        let mut carry = 0;
        for limb in out.iter_mut() {
            let next = *limb >> 63;
            *limb = *limb << 1 | carry;
            carry = next;
        }
        let over = carry == 1 || out.iter().rev().cmp(n.iter().rev()).is_ge();
        if over {
            let mut borrow = false;
            for j in 0..32 {
                let (x, first) = out[j].overflowing_sub(n[j]);
                let (x, second) = x.overflowing_sub(borrow as u64);
                out[j] = x;
                borrow = first || second;
            }
        }
        out
    };
    for _ in 0..2048 {
        r = double(&r);
    }
    let one = r;
    let mut square = r;
    for _ in 0..2048 {
        square = double(&square);
    }
    let mut three = [0u64; 32];
    three[0] = 3;
    let base = modmul(&three, &square, &n, inverse);
    let mut value = one;
    for byte in exponent {
        for bit in (0..8).rev() {
            value = modmul(&value, &value, &n, inverse);
            if byte >> bit & 1 == 1 {
                value = modmul(&value, &base, &n, inverse);
            }
        }
    }
    let mut unit = [0u64; 32];
    unit[0] = 1;
    let value = modmul(&value, &unit, &n, inverse);
    value.iter().rev().flat_map(|x| x.to_be_bytes()).collect()
}

fn provider_bytes(field: &[u8]) -> &[u8] {
    let first = field.iter().position(|byte| *byte != 0).unwrap_or(field.len());
    &field[first..]
}

fn create(peer: i64) -> Value {
    json!({"do":"create","peer":peer})
}

#[test]
fn creating_a_secret_chat_sends_the_public_value_of_the_stored_secret() {
    let output = run(&[input(
        Value::Null,
        vec![create(77)],
        json!({CONFIG:[config()],REQUEST:[waiting()]}),
    )])
    .remove(0);
    assert_eq!(output["steps"][0]["result"], json!({"chat":[3,7]}));
    let value = snapshot(&output, 0);
    let secret = value["state"]["exchange"][2].as_str().unwrap().to_string();
    assert_eq!(secret.len(), 512);
    assert_eq!(
        value["state"],
        json!({"kind":"requested","role":0,"timeout":null,"keys":[],"digest":null,
        "exchange":[3, PRIME, secret]})
    );
    assert_eq!(value["peer"], json!([1, 0, 4007, 100, 77, null]));
    assert_eq!(value["inclusion"], json!([0, null, 100]));
    assert_eq!(value["log"], json!([]));
    let payload = output["requests"][1]["payload"]
        .as_str()
        .unwrap()
        .to_string();
    let random_id = payload[48..56].to_string();
    let public = power_of_three(&raw(&secret));
    let request = [
        words(&[0xf64d_af43, 0xf211_58c6]),
        long(77),
        long(1077),
        raw(&random_id),
        tl_bytes(provider_bytes(&public)),
    ]
    .concat();
    assert_eq!(
        output["requests"],
        json!([{"method":CONFIG,"payload":hex(&words(&[0x26cf_8950, 0, 0]))},{"method":REQUEST,"payload":hex(&request)}])
    );
}

#[test]
fn refused_creations_report_limit_premium_and_generic_errors_without_storing_a_chat() {
    let refused = |text: &str| {
        input(
            Value::Null,
            vec![create(77)],
            json!({CONFIG:[config()],REQUEST:[error(text)]}),
        )
    };
    let outputs = run(&[
        refused("FLOOD_WAIT_3"),
        refused("PRIVACY_PREMIUM_REQUIRED"),
        refused("USER_ID_INVALID"),
        input(Value::Null, vec![create(555)], json!({})),
    ]);
    let results = [
        json!({"error":"limit"}),
        json!({"error":"premium","peer":77}),
        json!({"error":"generic"}),
        json!({"error":"generic"}),
    ];
    for (output, result) in outputs.iter().zip(results) {
        assert_eq!(output["steps"][0]["result"], result);
        assert_eq!(snapshot(output, 0)["state"], Value::Null);
        assert_eq!(snapshot(output, 0)["peer"], Value::Null);
    }
    assert_eq!(outputs[0]["requests"].as_array().unwrap().len(), 2);
    assert_eq!(outputs[3]["requests"], json!([]));
}

fn autoremove(value: Value, wait: i32) -> Value {
    json!({"do":"autoremove","value":value,"await":wait})
}
fn mask_service(output: &mut Value) -> Vec<Value> {
    output["requests"]
        .as_array_mut()
        .unwrap()
        .iter_mut()
        .map(|request| {
            assert_eq!(request["method"], SERVICE);
            assert_eq!(request["fingerprint"], OLD_FINGERPRINT);
            let head = request["head"].as_str().unwrap();
            let random_id = head[40..].to_string();
            let plain = request["plain"].as_str().unwrap();
            assert_eq!(&plain[..10], "8917e31b0f");
            assert_eq!(&plain[72..88], random_id);
            json!([&head[..40], &plain[40..72], &plain[88..]])
        })
        .collect()
}
fn service(layer: u32, out_seq: u32, action: Bytes) -> Value {
    let mut head = words(&[0x32d4_39a4, 0xf141_b5e1, 7]);
    head.extend(long(4007));
    json!([
        hex(&head),
        hex(&words(&[layer, 0, out_seq, 0x7316_4160])),
        hex(&action)
    ])
}

#[test]
fn changing_the_timer_sends_one_service_message_per_new_value() {
    let replies = json!({SERVICE:[sent(500), sent(600)]});
    let mut output = run(&[input(
        chat("sequence", 144, Value::Null),
        vec![
            autoremove(json!(30), 1),
            autoremove(json!(30), 1),
            autoremove(Value::Null, 2),
        ],
        replies,
    )])
    .remove(0);
    let ttl = |seconds| words(&[0xa173_3aec, seconds]);
    assert_eq!(
        mask_service(&mut output),
        vec![service(144, 1, ttl(30)), service(144, 3, ttl(0))]
    );
    for (step, timer) in [(0, json!(30)), (1, json!(30)), (2, Value::Null)] {
        let value = snapshot(&output, step);
        assert_eq!(value["state"]["timeout"], timer, "step {step}");
        assert_eq!(
            value["peer"],
            json!([2, 0, 4007, 1, 77, timer]),
            "step {step}"
        );
    }
    let first = json!([1, [], "timeout 30", "", 1000]);
    assert_eq!(snapshot(&output, 0)["messages"], json!([first]));
    assert_eq!(snapshot(&output, 1)["messages"], json!([first]));
    assert_eq!(
        snapshot(&output, 2)["messages"],
        json!([first, [1, [], "timeout 0", "", 1000]])
    );
    assert_eq!(
        snapshot(&output, 2)["log"],
        json!([
            [0, false, true, "timeout", 144, 30, 1],
            [1, false, true, "timeout", 144, 0, 2]
        ])
    );
}

#[test]
fn screenshots_are_announced_only_on_active_chats_and_timers_only_on_secret_chats() {
    let screenshot = |wait| json!({"do":"screenshot","await":wait});
    let mut cloud = input(
        Value::Null,
        vec![autoremove(json!(30), 0), screenshot(0)],
        json!({}),
    );
    cloud["target"] = json!(["user", 77]);
    let outputs = run(&[
        input(
            chat("sequence", 101, Value::Null),
            vec![screenshot(1)],
            json!({SERVICE:[sent(500)]}),
        ),
        input(
            chat("accepting", 0, Value::Null),
            vec![screenshot(0)],
            json!({}),
        ),
        input(
            chat("terminated", 0, Value::Null),
            vec![screenshot(0)],
            json!({}),
        ),
        input(
            Value::Null,
            vec![screenshot(0), autoremove(json!(5), 0)],
            json!({}),
        ),
        cloud,
    ]);
    let mut active = outputs[0].clone();
    let action = [words(&[0x8ac1_f475, 0x1cb5_c415, 0])].concat();
    assert_eq!(mask_service(&mut active), vec![service(101, 1, action)]);
    assert_eq!(
        snapshot(&active, 0)["messages"],
        json!([[1, [], "screenshot", "", 1000]])
    );
    assert_eq!(
        snapshot(&active, 0)["log"],
        json!([[0, false, true, "screenshot", 101, [], 1]])
    );
    for output in &outputs[1..] {
        assert_eq!(output["requests"], json!([]));
        for step in output["steps"].as_array().unwrap() {
            assert_eq!(step["snapshot"]["messages"], json!([]));
            assert_eq!(step["snapshot"]["log"], json!([]));
        }
    }
}

fn discard(flags: u32) -> Value {
    json!({"method":DISCARD,"payload":hex(&words(&[0xf393_aea0, flags, 7]))})
}
fn decorated(mut value: Value) -> Value {
    value["decorated"] = json!(true);
    value
}
fn gone(peer: Value, state: Value) -> Value {
    json!({"state":state,"peer":peer,"log":[],"cloud":[],"inclusion":null,"read":[],"messages":[],
        "interface":false,"recent":false,"filters":["all",[2,[77],[78]]]})
}

#[test]
fn removing_a_secret_chat_discards_it_and_drops_every_local_trace() {
    let dead = json!({"kind":"terminated","role":0,"timeout":null,"digest":null,
        "keys":[[OLD_FINGERPRINT, seed(3), 0, 1]]});
    let remove = |spam: bool, global: bool, wait: i32| json!({"do":"remove","spam":spam,"global":global,"await":wait});
    let replies = || json!({DISCARD:[yes()],SPAM:[yes()]});
    let outputs = run(&[
        decorated(input(
            chat("sequence", 144, Value::Null),
            vec![remove(true, true, 2)],
            replies(),
        )),
        decorated(input(
            chat("sequence", 144, Value::Null),
            vec![remove(false, false, 1)],
            replies(),
        )),
        decorated(input(
            chat("sequence", 144, Value::Null),
            vec![json!({"do":"removeAsync","spam":false,"await":1})],
            replies(),
        )),
        decorated(input(
            chat("terminated", 0, Value::Null),
            vec![remove(true, true, 0)],
            replies(),
        )),
    ]);
    for output in &outputs[..3] {
        assert_eq!(
            snapshot(output, 0),
            &gone(json!([0, 0, 4007, 1, 77, null]), dead.clone())
        );
    }
    let spam = [words(&[0x4b0c_8c0f, 0xf141_b5e1, 7]), long(4007)].concat();
    assert_eq!(
        outputs[0]["requests"],
        json!([discard(1), {"method":SPAM,"payload":hex(&spam)}])
    );
    assert_eq!(outputs[1]["requests"], json!([discard(0)]));
    assert_eq!(outputs[2]["requests"], json!([discard(0)]));
    let mut untouched = dead;
    untouched["keys"][0][3] = json!(0);
    assert_eq!(
        snapshot(&outputs[3], 0),
        &gone(json!([0, 0, 4007, 1, 77, null]), untouched)
    );
    assert_eq!(outputs[3]["requests"], json!([]));
}

#[test]
fn removing_a_cloud_chat_queues_the_server_removal_and_keeps_only_channel_history() {
    let remove = json!({"do":"remove","spam":true,"global":false,"immediate":true});
    let targets = [("user", 0i64), ("group", 1), ("channel", 2)];
    let inputs: Vec<_> = targets
        .iter()
        .map(|(kind, _)| {
            let mut value = decorated(input(Value::Null, vec![remove.clone()], json!({})));
            value["target"] = json!([kind, 88]);
            value
        })
        .collect();
    let outputs = run(&inputs);
    for (output, (kind, namespace)) in outputs.iter().zip(targets) {
        let id = namespace << 32 | 88;
        let value = &output["steps"][0]["immediate"];
        let history = if kind == "channel" {
            json!([[0, [], "text", "old", 77]])
        } else {
            json!([])
        };
        assert_eq!(value["cloud"], json!([[id, true, false, 1]]), "{kind}");
        assert_eq!(value["messages"], history, "{kind}");
        assert_eq!(value["inclusion"], Value::Null, "{kind}");
        assert_eq!(value["recent"], false, "{kind}");
        assert_eq!(value["interface"], false, "{kind}");
        assert_eq!(value["filters"], json!(["all", [2, [77], [78]]]), "{kind}");
        assert_eq!(output["requests"], json!([]), "{kind}");
    }
}

#[test]
fn the_future_creator_lookup_returns_the_server_user_and_swallows_errors() {
    let ask = json!({"do":"successor"});
    let with_reply = |reply: Value, peer: i64| {
        let mut value = input(Value::Null, vec![ask.clone()], json!({SUCCESSOR:[reply]}));
        value["target"] = json!(["user", peer]);
        value
    };
    let user = ok([words(&[0xd3bc_4b7a]), long(91)].concat());
    let outputs = run(&[
        with_reply(user.clone(), 77),
        with_reply(error("CHANNEL_INVALID"), 77),
        with_reply(user, 555),
    ]);
    let request = [words(&[0x3b7d_0ea6, 0xdde8_a54c]), long(77), long(1077)].concat();
    let asked = json!([{"method":SUCCESSOR,"payload":hex(&request)}]);
    assert_eq!(outputs[0]["steps"][0]["result"], 91);
    assert_eq!(outputs[1]["steps"][0]["result"], Value::Null);
    assert_eq!(outputs[2]["steps"][0]["result"], Value::Null);
    assert_eq!(outputs[0]["requests"], asked);
    assert_eq!(outputs[1]["requests"], asked);
    assert_eq!(outputs[2]["requests"], json!([]));
}
