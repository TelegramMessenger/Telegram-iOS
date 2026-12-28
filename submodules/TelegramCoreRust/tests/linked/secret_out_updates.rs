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
const ACCEPT_OWN_PUBLIC: &str = concat!(
    "4a353ebc6c75b78bcf7b27d3f621ec27d371b5547fd01945a6c6b83f4790bfd59c265d7dada691d358768fd4",
    "9dc3a66f7173d57231735f6852592c79181f35f8970d8978ecbd689309288b5377348b61db755aa9a855704d",
    "60ac5449ad931bacbc1154f92241fc7ba705d6a42ed96631b0764bc77caf9369decc1343427bd9188e63b8e4",
    "3e4e3ec4d0371bcfadb43c53b29abf74917be2e2c833925fd3ebba122bea4ada600a6db1c7cf8e298bd2e4d3",
    "ded5bea20143a9aef103d9a3daeacd8822a2f59a9efc6183f0d9e5a793716e5c9335263173d242143a0a7bf6",
    "88a6e5011bd891ef07a598eb2b824cfb6aa2f403fe7636ee969cd3c0a062bdc80f2b51b9"
);
const ACCEPT_PEER_PUBLIC: &str = concat!(
    "a763bf6f4a37c297f1580c06beefc8d1cfd348730961d44489bac4c9ef628c98dc0ba2dc25678ba4bb64fd31",
    "6205e2c8e3da9474e149b4441cfd4924c551f61854186fce5ee2ce5ba4f2ae119b9d6306171a17b80f04d9a7",
    "1699d48ea0f47802d6941646a3e4a2a32d3c29f89cf7943ab28094affdf410ea675a945e5c26feb0d6634f2f",
    "9e3749532bb3459034a5c0e95d1fd377723281db13f96fd328bd0c5bf8e4051f92da1769db1f4d822028af78",
    "5e560b2157e92d8c6329811665b0e3f471308754e29f00aa3b55a9a5786e65ff3d606a44ac6eeff7b6945e3b",
    "00fb0c92965c548c8128c2761f7b476f53423003a741c461ff1db9e4d56c3ab32dd0f4c2"
);
const ACCEPT_KEY: &str = concat!(
    "47672568c453c188d5f631cd5a8cd9d752a3b92c8332193b8c23a812990a570cfed694234b0382e744115556",
    "dd35be6fdd6c04744553a24d2930397b557e380df2cef6e4cddb3ef6e79c3047a532a85c74863457f283a1dd",
    "9a9131d642777b6cdf93859b9468ce31a82a50307c6995f5c84dbabb5efcc9775a9b66409a50e89d86b5baca",
    "d3c65d95f8a86f79d948d9a3117421c90e2d3936b626b1009d5da8b41531880bfb2d9cea80d6689c7b535244",
    "f786c5c11dd968299c7616d08e3f3e07acc95e98ec4214745361fe7a33f12c71b9005c0884f601cd14f18ab4",
    "3010a53fb22c558801b8233c5d36dee14be1a5cfdb8718b960513083d158ba9a9fdda1df"
);
const ACCEPT_FINGERPRINT: i64 = 2194720609588131292;
const ACCEPT_SHA1: &str = concat!("d2ebaf5a73a5f42d9dd5ec82dcb5ba2bc436751e");
const ACCEPT_SHA256: &str =
    concat!("7a57f49064d5aceed35ad8d4868613f13c36b72c132c5d33e2276a1260d5e3ed");
const SHORT_ACCEPT_PEER_PUBLIC: &str = concat!(
    "9f5d6653670a89792be65f2d703116dc347ccd82a230fa63b3ed9a41dbf71d66853969f6c6f7cc6a89175157",
    "33e109ae2114ddeb8bbcdd5bbb626586d981a77d7e8b0133d07ed154976fc76b7fc4495ae14b128369daf234",
    "63e09a67b88892460b2ea02cce3982322aeffe6165777c3e4e09891d7ca1f50e5d28e285bad278b249dccf0e",
    "b401044743ff2b29fba23a1a099d45ad30d5bf16b6172cb4a7e6122609195d6efbdec59213177d391b4613d8",
    "3cf4051f9346d2c069638865c47d88ccd2680c2463ad7436dea24dd42a5009866f6d9b9e807a547164a75683",
    "16bb5f27940dbfc14ab8224f0165642c22a3609704a29b932e966b10255b78a499c3d78e"
);
const SHORT_ACCEPT_KEY: &str = concat!(
    "0003d2ebeec2a95c9775629ad7be03c34d61652fc3376bfa9718d58f2ecfa6222a19d764c6f839979302504c",
    "a21d9339e6ebaa101a40e6ad3fb0d2eb9cafa76ae8ed5b05746c4028e2aae2855b5052e1f7f41acffcb4ab92",
    "4422b86d93fe9229f9e24cd6ca981db8bb484eb9d0981a75ca1ddfe357c4a63ae94fd9f172d4ba6cb52308a9",
    "b8e258d40f5841f66613e927295786fc97c2e421c7e3fc2bd1f825d86a432fcec20f7e4a1612955a8edb46f1",
    "f956f17bfcec96da9ed15d2259dfaeb4f418350dc3408fb274885a73916c2fc052c3e5a9168d5ff0b36862df",
    "445e623e9ba60555ebd8622a7e33f83a35275899ef16d5f0c5fd064747d9331fbd79512d"
);
const SHORT_ACCEPT_FINGERPRINT: i64 = -280883126959372474;
const SHORT_ACCEPT_SHA1: &str = concat!("98313374c80afd0ced3fb9eb46872fc2481a1afc");
const SHORT_ACCEPT_SHA256: &str =
    concat!("df7389fe02e3717bf622e20992d2412f87052b5f6e186a5b256d93cfd1bc1223");
const OLD_FINGERPRINT: i64 = 5;
const DISCARD: &str = "messages.discardEncryption";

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
fn head(constructor: u32) -> Bytes {
    [words(&[constructor, 7]), long(4007), words(&[100])].concat()
}
fn waiting(admin: i64) -> Bytes {
    [head(0x66b2_5953), long(admin), long(77)].concat()
}
fn requested(folder: Option<u32>, participant: i64) -> Bytes {
    let mut out = words(&[0x48f1_d94c, folder.is_some() as u32]);
    if let Some(folder) = folder {
        out.extend(words(&[folder]));
    }
    out.extend(words(&[7]));
    out.extend(long(4007));
    out.extend(words(&[100]));
    out.extend(long(77));
    out.extend(long(participant));
    out.extend(tl_bytes(&raw(ACCEPT_PEER_PUBLIC)));
    out
}
fn completed(admin: i64, value: &str, fingerprint: i64) -> Bytes {
    [
        head(0x61f0_d4c7),
        long(admin),
        long(77),
        tl_bytes(&raw(value)),
        long(fingerprint),
    ]
    .concat()
}
fn discarded(flags: u32) -> Bytes {
    words(&[0x1e1c_7c45, flags, 7])
}
fn update(chat: Bytes) -> Value {
    json!({"do":"update","chat":hex(&chat)})
}
fn request_data() -> Value {
    json!({"g":3,"p":PRIME,"a":seed(11)})
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn input(chat: Value, actions: Vec<Value>) -> Value {
    json!({"chat":chat,"users":[77],"actions":actions})
}
fn chat(state: &str, role: &str) -> Value {
    json!({"state":state,"role":role,"keys":[],"timeout":null,"p":PRIME,"a":seed(11)})
}
fn sequence(layer: i32, local: Value, remote: Value, keys: Value) -> Value {
    json!({"state":"sequence","role":"creator","layer":layer,"local":local,"remote":remote,"keys":keys,
        "baseIn":0,"baseOut":0,"rekey":null,"timeout":null})
}
fn old_key(uses: i32) -> Value {
    json!([[OLD_FINGERPRINT, seed(3), 0, uses]])
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-secret_out_updates", inputs)
}
fn nothing() -> Value {
    json!({"state":null,"peer":null,"log":[],"cloud":[],"inclusion":null,"read":[],"messages":[],
        "interface":false,"recent":false})
}
fn expect(fields: Value) -> Value {
    let mut out = nothing();
    for (key, value) in fields.as_object().unwrap() {
        out[key] = value.clone();
    }
    if !out["peer"].is_null() && fields.get("inclusion").is_none() {
        out["inclusion"] = json!([0, null, out["peer"][3]]);
    }
    out
}
fn snapshot(output: &Value, step: usize) -> &Value {
    assert_eq!(output["steps"][step]["settled"], true);
    &output["steps"][step]["snapshot"]
}
fn empty_reads() -> Value {
    json!([[1, 0, false], [2, 0, false]])
}
fn phase(kind: &str, role: i32) -> Value {
    json!({"kind":kind,"role":role,"timeout":null,"keys":[],"digest":null})
}
fn requested_state() -> Value {
    with(
        phase("requested", 0),
        "exchange",
        json!([3, PRIME, seed(11)]),
    )
}
fn sequenced(layer: Value, base: Value, rekey: Value, keys: Value) -> Value {
    json!({"kind":"sequence","role":0,"timeout":null,"layer":layer,"base":base,"rekey":rekey,
        "keys":keys,"digest":null})
}
fn key_after(uses: i32) -> Value {
    json!([[OLD_FINGERPRINT, seed(3), 0, uses]])
}

#[test]
fn a_waiting_chat_is_created_only_for_the_requesting_admin_with_request_data() {
    let create = || with(update(waiting(1000)), "request", request_data());
    let outputs = run(&[
        input(Value::Null, vec![create(), create()]),
        input(Value::Null, vec![update(waiting(1000))]),
        input(
            Value::Null,
            vec![with(update(waiting(999)), "request", request_data())],
        ),
    ]);
    let created = expect(
        json!({"state":requested_state(),"peer":[1,0,4007,100,77,null],"read":empty_reads()}),
    );
    assert_eq!(snapshot(&outputs[0], 0), &created);
    assert_eq!(snapshot(&outputs[0], 1), &created);
    assert_eq!(snapshot(&outputs[1], 0), &nothing());
    assert_eq!(snapshot(&outputs[2], 0), &nothing());
    for output in &outputs {
        assert_eq!(output["requests"], json!([]));
    }
}

#[test]
fn an_incoming_request_queues_the_accept_and_files_archived_folders() {
    let offer = |folder| update(requested(folder, 1000));
    let mut disabled = input(Value::Null, vec![offer(None)]);
    disabled["acceptOnThisDevice"] = json!(false);
    let mut enabled = input(Value::Null, vec![offer(Some(1))]);
    enabled["acceptOnThisDevice"] = json!(true);
    let outputs = run(&[
        input(Value::Null, vec![offer(None), offer(Some(1))]),
        enabled,
        disabled,
        input(Value::Null, vec![update(requested(None, 999))]),
    ]);
    let accepted = expect(
        json!({"state":phase("accepting", 1),"peer":[1,1,4007,100,77,null],
        "log":[[0,true,false,"accept",ACCEPT_PEER_PUBLIC,4007,256]],"read":empty_reads()}),
    );
    assert_eq!(snapshot(&outputs[0], 0), &accepted);
    assert_eq!(snapshot(&outputs[0], 1), &accepted);
    assert_eq!(
        snapshot(&outputs[1], 0),
        &with(accepted, "inclusion", json!([1, null, 100]))
    );
    assert_eq!(snapshot(&outputs[2], 0), &nothing());
    assert_eq!(snapshot(&outputs[3], 0), &nothing());
}

#[test]
fn a_completed_handshake_activates_the_chat_from_the_next_log_indices_and_reports_layer() {
    let mut value = input(
        chat("requested", "creator"),
        vec![update(completed(
            1000,
            ACCEPT_PEER_PUBLIC,
            ACCEPT_FINGERPRINT,
        ))],
    );
    value["queued"] = json!(2);
    let output = run(&[value]).remove(0);
    let state = json!({"kind":"sequence","role":0,"timeout":null,"layer":[73,144,null],"base":[0,2,null],
        "rekey":null,"keys":[[ACCEPT_FINGERPRINT,ACCEPT_KEY,null,1]],"digest":[ACCEPT_SHA1,ACCEPT_SHA256]});
    assert_eq!(
        snapshot(&output, 0),
        &expect(json!({"state":state,"peer":[2,0,4007,1,77,null],
            "log":[[0,false,false,"noop"],[1,false,false,"noop"],[2,true,false,"report",73,144]]}))
    );
}

#[test]
fn a_short_shared_key_is_left_padded_before_the_fingerprint_is_checked() {
    let value = input(
        chat("requested", "creator"),
        vec![update(completed(
            1000,
            SHORT_ACCEPT_PEER_PUBLIC,
            SHORT_ACCEPT_FINGERPRINT,
        ))],
    );
    let output = run(&[value]).remove(0);
    let state = &snapshot(&output, 0)["state"];
    assert!(SHORT_ACCEPT_KEY.starts_with("00"));
    assert_eq!(
        state["keys"],
        json!([[SHORT_ACCEPT_FINGERPRINT, SHORT_ACCEPT_KEY, null, 1]])
    );
    assert_eq!(
        state["digest"],
        json!([SHORT_ACCEPT_SHA1, SHORT_ACCEPT_SHA256])
    );
}

#[test]
fn a_wrong_fingerprint_terminates_and_an_unsafe_value_leaves_the_peer_in_handshake() {
    let reply = |admin, value: &str, print| update(completed(admin, value, print));
    let outputs = run(&[
        input(
            chat("requested", "creator"),
            vec![reply(1000, ACCEPT_PEER_PUBLIC, ACCEPT_FINGERPRINT + 1)],
        ),
        input(
            chat("requested", "creator"),
            vec![reply(1000, "01", ACCEPT_FINGERPRINT)],
        ),
        input(
            chat("requested", "creator"),
            vec![reply(77, ACCEPT_PEER_PUBLIC, ACCEPT_FINGERPRINT)],
        ),
        input(
            chat("accepting", "participant"),
            vec![reply(1000, ACCEPT_PEER_PUBLIC, ACCEPT_FINGERPRINT)],
        ),
        input(
            Value::Null,
            vec![reply(1000, ACCEPT_PEER_PUBLIC, ACCEPT_FINGERPRINT)],
        ),
    ]);
    assert_eq!(
        snapshot(&outputs[0], 0),
        &expect(
            json!({"state":phase("terminated", 0),"peer":[0,0,4007,1,77,null],
            "log":[[0,true,false,"terminate",false,false]]})
        )
    );
    assert_eq!(
        snapshot(&outputs[1], 0),
        &expect(json!({"state":phase("terminated", 0),"peer":[1,0,4007,1,77,null]}))
    );
    assert_eq!(
        snapshot(&outputs[2], 0),
        &expect(json!({"state":requested_state(),"peer":[1,0,4007,1,77,null]}))
    );
    assert_eq!(
        snapshot(&outputs[3], 0),
        &expect(json!({"state":phase("accepting", 1),"peer":[1,1,4007,1,77,null]}))
    );
    assert_eq!(snapshot(&outputs[4], 0), &nothing());
}

#[test]
fn a_discarded_chat_stops_sending_and_clears_history_only_when_asked() {
    let decorated = |action: Value| {
        let mut value = input(
            sequence(144, Value::Null, Value::Null, old_key(0)),
            vec![action],
        );
        value["decorated"] = json!(true);
        value["actions"] = json!([{"do":"add"}, value["actions"][0]]);
        value
    };
    let outputs = run(&[
        decorated(update(discarded(0))),
        decorated(update(discarded(1))),
        decorated(update(words(&[0xab7e_c0a0, 7]))),
        input(Value::Null, vec![update(discarded(1))]),
    ]);
    let filters = json!(["all", [2, [12884901895i64, 77], [78, 12884901895i64]]]);
    let message = json!([[1, [], "text", "old", 77]]);
    let state = |kind: Value| {
        if kind == "terminated" {
            with(phase("terminated", 0), "keys", key_after(1))
        } else {
            sequenced(
                json!([144, null, null]),
                json!([0, 0, null]),
                Value::Null,
                key_after(1),
            )
        }
    };
    let base = |peer: i32, kind: &str| {
        expect(
            json!({"state":state(json!(kind)),"peer":[peer,0,4007,1,77,null],"inclusion":[0,null,1],
            "messages":message,"interface":true,"recent":true,"filters":filters}),
        )
    };
    assert_eq!(snapshot(&outputs[0], 1), &base(0, "terminated"));
    let mut removed = base(0, "terminated");
    removed["inclusion"] = Value::Null;
    removed["messages"] = json!([]);
    removed["recent"] = json!(false);
    assert_eq!(snapshot(&outputs[1], 1), &removed);
    assert_eq!(
        snapshot(&outputs[2], 1),
        &with(
            base(2, "sequence"),
            "log",
            json!([[0, true, false, "noop"]])
        )
    );
    assert_eq!(snapshot(&outputs[3], 0), &nothing());
}

#[test]
fn terminating_queues_one_discard_and_a_worn_key_also_queues_a_rekey_on_the_dead_chat() {
    let terminate = |history: bool| json!({"do":"terminate","history":history});
    let outputs = run(&[
        input(
            sequence(144, Value::Null, Value::Null, old_key(0)),
            vec![terminate(true), terminate(false)],
        ),
        input(
            sequence(144, Value::Null, Value::Null, old_key(99)),
            vec![terminate(false)],
        ),
        input(chat("accepting", "participant"), vec![terminate(false)]),
        input(chat("terminated", "creator"), vec![terminate(true)]),
    ]);
    let dead = |uses: i32| with(phase("terminated", 0), "keys", key_after(uses));
    let first = expect(
        json!({"state":dead(1),"peer":[0,0,4007,1,77,null],"log":[[0,true,false,"terminate",false,true]]}),
    );
    assert_eq!(snapshot(&outputs[0], 0), &first);
    assert_eq!(snapshot(&outputs[0], 1), &first);
    assert_eq!(
        snapshot(&outputs[1], 0),
        &expect(json!({"state":dead(100),"peer":[0,0,4007,1,77,null],
            "log":[[0,true,false,"terminate",false,false],[1,true,false,"requestKey",144,false,256]]}))
    );
    assert_eq!(
        snapshot(&outputs[2], 0),
        &expect(
            json!({"state":phase("terminated", 1),"peer":[0,1,4007,1,77,null],
            "log":[[0,true,false,"terminate",false,false]]})
        )
    );
    assert_eq!(
        snapshot(&outputs[3], 0),
        &expect(
            json!({"state":phase("terminated", 0),"peer":[0,0,4007,1,77,null],"inclusion":null})
        )
    );
}

#[test]
fn a_key_used_a_hundred_times_starts_one_rekey_session() {
    let add = || json!({"do":"add"});
    let outputs = run(&[
        input(
            sequence(144, Value::Null, Value::Null, old_key(99)),
            vec![add(), add()],
        ),
        input(
            sequence(144, Value::Null, Value::Null, old_key(98)),
            vec![add()],
        ),
        input(
            with(
                chat("basic", "creator"),
                "keys",
                json!([[OLD_FINGERPRINT, seed(3), null, 99]]),
            ),
            vec![add()],
        ),
    ]);
    let state = |rekey: Value, uses: i32| {
        sequenced(
            json!([144, null, null]),
            json!([0, 0, null]),
            rekey,
            key_after(uses),
        )
    };
    let peer = json!([2, 0, 4007, 1, 77, null]);
    let started = json!([
        [0, true, false, "noop"],
        [1, true, false, "requestKey", 144, true, 256]
    ]);
    assert_eq!(
        snapshot(&outputs[0], 0),
        &expect(json!({"state":state(json!("requesting"), 100),"peer":peer,"log":started}))
    );
    let mut again = started.as_array().unwrap().clone();
    again.push(json!([2, true, false, "noop"]));
    assert_eq!(
        snapshot(&outputs[0], 1),
        &expect(json!({"state":state(json!("requesting"), 101),"peer":peer,"log":again}))
    );
    assert_eq!(
        snapshot(&outputs[1], 0),
        &expect(json!({"state":state(Value::Null, 99),"peer":peer,"log":[[0,true,false,"noop"]]}))
    );
    let basic = with(
        phase("basic", 0),
        "keys",
        json!([[OLD_FINGERPRINT, seed(3), null, 99]]),
    );
    assert_eq!(
        snapshot(&outputs[2], 0),
        &expect(json!({"state":basic,"peer":peer,"log":[[0,true,false,"noop"]]}))
    );
}

#[test]
fn key_usage_is_counted_against_the_incoming_index_instead_of_the_outgoing_one() {
    let keys = json!([[11, seed(1), 0, 0], [12, seed(2), 3, 0]]);
    let mut value = input(
        sequence(144, Value::Null, Value::Null, keys),
        vec![json!({"do":"add"})],
    );
    value["chat"]["baseOut"] = json!(4);
    value["queued"] = json!(4);
    let output = run(&[value]).remove(0);
    assert_eq!(
        snapshot(&output, 0)["state"],
        sequenced(
            json!([144, null, null]),
            json!([0, 4, null]),
            Value::Null,
            json!([[11, seed(1), 0, 0], [12, seed(2), 3, 1]])
        )
    );
}

#[test]
fn opening_a_chat_negotiates_the_layer_and_clears_the_unread_mark() {
    let check = |chat: Value| {
        let mut value = input(chat, vec![json!({"do":"check"})]);
        value["unread"] = json!(true);
        value
    };
    let ready = |layer, local: Value, remote: Value| sequence(layer, local, remote, old_key(0));
    let cases = [
        (ready(73, Value::Null, Value::Null), [73, 144, 0], Some(73)),
        (ready(73, json!(144), json!(101)), [101, 144, 101], None),
        (ready(46, Value::Null, json!(46)), [46, 144, 46], Some(46)),
        (
            ready(73, Value::Null, json!(200)),
            [144, 144, 200],
            Some(144),
        ),
        (ready(73, json!(144), json!(73)), [73, 144, 73], None),
        (ready(101, json!(144), json!(144)), [144, 144, 144], None),
        (ready(144, Value::Null, json!(101)), [144, 0, 101], None),
    ];
    let mut inputs: Vec<_> = cases
        .iter()
        .map(|(chat, _, _)| check(chat.clone()))
        .collect();
    inputs.push(check(chat("basic", "creator")));
    inputs.push(check(chat("terminated", "creator")));
    inputs.push(check(Value::Null));
    let outputs = run(&inputs);
    let optional = |x: i32| if x == 0 { Value::Null } else { json!(x) };
    let read = json!([[2, 0, false]]);
    for (output, (_, layer, report)) in outputs.iter().zip(&cases) {
        let uses = report.is_some() as i32;
        let log = report.map_or(json!([]), |layer| {
            json!([[0, true, false, "report", layer, 144]])
        });
        let state = sequenced(
            json!([layer[0], optional(layer[1]), optional(layer[2])]),
            json!([0, 0, null]),
            Value::Null,
            key_after(uses),
        );
        assert_eq!(
            snapshot(output, 0),
            &expect(json!({"state":state,"peer":[2,0,4007,1,77,null],"log":log,"read":read}))
        );
    }
    assert_eq!(
        snapshot(&outputs[7], 0),
        &expect(json!({"state":phase("basic", 0),"peer":[2,0,4007,1,77,null],"read":read}))
    );
    assert_eq!(
        snapshot(&outputs[8], 0),
        &expect(
            json!({"state":phase("terminated", 0),"peer":[0,0,4007,1,77,null],"inclusion":null,"read":read})
        )
    );
    assert_eq!(snapshot(&outputs[9], 0), &expect(json!({"read":read})));
}
