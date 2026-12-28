use serde_json::{json, Value};

const VECTOR: u32 = 0x1cb5c415;
const PRIME: &str = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const SERVER: &str = "61ee2df340f38320cab1847bd9aa5090491438fda628ccc02e132dbfe3017672d507b6471190a3ac7117187ec62cc36138b60b37cc6ba5cd4485cd4926c97e8ba1f958c04a00343f0295075d2396fe18bbbec98e59b7e95c34aff2dc340a197752baf77a2ce0a61ecacae258ff58f9c4893d4e6dd1afbc49db1138781f20da0adabffee6f7ba86940de6d015a4d4c55ddbb1259408ab855ff36f19c1b92ca8a54a39cd9fef6d0c496ed0b04c9b013c9182393a65248365fc2d429445db45d2628fafeb572eb4f6724715296e3f84becb9c9f7cc9d95bdc4ed38abf96b91c41132a928f790ffa23cf994b02830c7437d30af9d428c5205db6ebf8a5bd206bb062";

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        words(&[254 | ((data.len() as u32) << 8)])
    };
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn hex(value: &str) -> Bytes {
    (0..value.len() / 2)
        .map(|i| u8::from_str_radix(&value[i * 2..i * 2 + 2], 16).unwrap())
        .collect()
}

fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}

fn updates(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(rows),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn account_password(g: u32, prime: &[u8], srp_b: &[u8]) -> Bytes {
    [
        words(&[0x957b50fb, 4, 0x3a912d4a]),
        blob(&[1; 8]),
        blob(&[2; 8]),
        words(&[g]),
        blob(prime),
        blob(srp_b),
        long(5150),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[4; 16]),
    ]
    .concat()
}

fn poll_update() -> Bytes {
    let question = [words(&[0x751f3146]), text("Q"), vector(&[])].concat();
    let poll = [
        words(&[0x966e2dbf]),
        long(555),
        words(&[4]),
        question,
        vector(&[]),
        long(0),
    ]
    .concat();
    let results = words(&[0xba7bb15e, 0]);
    [words(&[0xd64c522b, 1]), long(555), poll, results].concat()
}

fn send_as_peers_reply() -> Bytes {
    let chat_forbidden = [words(&[0x6592a1a7]), long(99), text("Forbidden")].concat();
    [
        words(&[0xf496b0c6]),
        vector(&[]),
        vector(&[chat_forbidden]),
        vector(&[]),
    ]
    .concat()
}

fn run(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "replies": replies, "methods": methods});
    crate::common::batch("linked-z4_engine_misc", &[input]).remove(0)
}

#[test]
fn engine_pending_story_signals_and_music_listen() {
    let out = run(
        vec![
            json!({"op": "pendingStorySignals"}),
            json!({"op": "reportMusic"}),
        ],
        json!({
            "messages.reportMusicListen": [words(&[0x997275b5]), "MUSIC_ERR"]
        }),
        &["messages.reportMusicListen"],
    );
    assert_eq!(out["trace"], json!([[0, 0, 0, 0], [true, true]]));
    assert_eq!(out["rpc"]["messages.reportMusicListen"], json!([]));
}

#[test]
fn polls_callback_password_and_misc_edges() {
    let bad_pwd = account_password(2, &[0; 4], &[0; 4]);
    let good_pwd = account_password(3, &hex(PRIME), &hex(SERVER));
    let cb_answer = [words(&[0x36585ea4, 1]), text("ok"), words(&[0])].concat();
    let out = run(
        vec![
            json!({"op": "polls"}),
            json!({"op": "callbackPassword"}),
            json!({"op": "exportLinkAndFactCheck"}),
            json!({"op": "chatListEntries"}),
            json!({"op": "sendAsPeers"}),
        ],
        json!({
            "messages.sendVote": [updates(&[poll_update()])],
            "messages.editMessage": [updates(&[])],
            "account.getPassword": [bad_pwd, good_pwd],
            "messages.getBotCallbackAnswer": [cb_answer],
            "channels.getSendAs": [send_as_peers_reply(), send_as_peers_reply()]
        }),
        &["messages.editMessage", "messages.getBotCallbackAnswer"],
    );
    assert_eq!(
        out["trace"],
        json!([
            ["anonymous:poll(multipleAnswers: true)", true],
            ["err:generic", "next:toast(\"ok\")"],
            [null, true],
            [false, true],
            [1, 1]
        ])
    );
    assert_eq!(
        out["rpc"]["messages.editMessage"].as_array().unwrap().len(),
        1
    );
    assert_eq!(
        out["rpc"]["messages.getBotCallbackAnswer"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
}
