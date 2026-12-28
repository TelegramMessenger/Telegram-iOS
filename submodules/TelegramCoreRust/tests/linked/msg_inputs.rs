use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_inputs";

fn cat(parts: &[B]) -> B {
    parts.concat()
}
fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn y(data: &[u8]) -> B {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        vec![254, data.len() as u8, (data.len() >> 8) as u8, 0]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn t(id: u32, parts: &[B]) -> B {
    cat(&[i(id), parts.concat()])
}

fn api_user(flags: u32, id: i64, hash: Option<i64>) -> B {
    let hash_flag = if hash.is_some() { 1 } else { 0 };
    t(
        0xb1b8cc83,
        &[
            i(flags | hash_flag),
            i(0),
            l(id),
            hash.map(l).unwrap_or_default(),
        ],
    )
}
fn api_channel(flags: u32, id: i64, hash: Option<i64>) -> B {
    let hash_flag = if hash.is_some() { 1 << 13 } else { 0 };
    t(
        0x7ad15240,
        &[
            i(flags | hash_flag),
            i(0),
            l(id),
            hash.map(l).unwrap_or_default(),
            s("c"),
            t(0x37c1011c, &[]),
            i(5),
        ],
    )
}
fn community(flags: u32, id: i64, hash: Option<i64>) -> B {
    let hash_flag = if hash.is_some() { 1 << 13 } else { 0 };
    t(
        0x65efe954,
        &[
            i(flags | hash_flag),
            i(0),
            l(id),
            hash.map(l).unwrap_or_default(),
            s("m"),
            t(0x37c1011c, &[]),
            i(5),
        ],
    )
}
fn group(id: i64) -> B {
    t(
        0x41cbf256,
        &[i(0), l(id), s("g"), t(0x37c1011c, &[]), i(1), i(5), i(1)],
    )
}
const MIN: u32 = 1 << 20;
const CHANNEL_MIN: u32 = 1 << 12;
fn user_peer(value: B) -> Value {
    json!({"user": value})
}
fn chat_peer(value: B) -> Value {
    json!({"chat": value})
}

fn subjects() -> Vec<Value> {
    vec![
        user_peer(api_user(0, 11, Some(111))),
        user_peer(api_user(MIN, 12, Some(122))),
        user_peer(api_user(0, 13, None)),
        chat_peer(group(14)),
        chat_peer(api_channel(1 << 8, 15, Some(155))),
        chat_peer(api_channel(1 << 8 | CHANNEL_MIN, 16, Some(166))),
        chat_peer(api_channel(1 << 8, 17, None)),
        chat_peer(community(0, 18, Some(188))),
        chat_peer(community(CHANNEL_MIN, 19, Some(199))),
        chat_peer(community(0, 20, None)),
        json!({"secret": 21, "hash": 211}),
    ]
}

fn requests() -> Vec<Value> {
    let source = chat_peer(api_channel(1 << 8, 90, Some(900)));
    let hopeless = chat_peer(api_channel(1 << 8, 91, None));
    let mut inputs = vec![];
    for peer in subjects() {
        inputs.push(json!({"peer":peer}));
        inputs.push(json!({"peer":peer,"source":source,"message":7}));
    }
    inputs.push(
        json!({"peer":user_peer(api_user(MIN, 12, Some(122))),"source":hopeless,"message":7}),
    );
    inputs.push(json!({"peer":user_peer(api_user(0, 13, None)),"source":hopeless,"message":7}));
    inputs.push(
        json!({"peer":user_peer(api_user(0, 13, None)),"source":source,"message":7,"missing":true}),
    );
    inputs.push(json!({"peer":user_peer(api_user(0, 11, Some(111))),"account":11}));
    inputs
}

fn community_ids() -> Vec<Value> {
    vec![json!({"community": 5})]
}

fn observe(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    assert_eq!(inputs.len(), expected.len());
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), inputs.len());
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index} {}", inputs[index]);
    }
}

#[test]
fn input_peers_follow_access_hash_kind_and_source_message() {
    observe(
        requests(),
        vec![
            json!({"bare":["4ca5e8dd0b000000000000006f00000000000000",null,"c65811f20b000000000000006f00000000000000"],"channel":null,"dialog":"b7feaafc4ca5e8dd0b000000000000006f00000000000000","forced":"4ca5e8dd0b000000000000006f00000000000000","peer":"4ca5e8dd0b000000000000006f00000000000000","reference":["u11","4ca5e8dd0b000000000000006f00000000000000","c65811f20b000000000000006f00000000000000",null],"secret":null,"selfOr":"4ca5e8dd0b000000000000006f00000000000000","user":"c65811f20b000000000000006f00000000000000"}),
            json!({"channel":null,"peer":"4ca5e8dd0b000000000000006f00000000000000","user":"c65811f20b000000000000006f00000000000000"}),
            json!({"bare":["4ca5e8dd0c000000000000007a00000000000000",null,"c65811f20c000000000000007a00000000000000"],"channel":null,"dialog":"b7feaafc4ca5e8dd0c000000000000007a00000000000000","forced":"4ca5e8dd0c000000000000007a00000000000000","peer":"4ca5e8dd0c000000000000007a00000000000000","reference":["u12","4ca5e8dd0c000000000000007a00000000000000","c65811f20c000000000000007a00000000000000",null],"secret":null,"selfOr":"4ca5e8dd0c000000000000007a00000000000000","user":"c65811f20c000000000000007a00000000000000"}),
            json!({"channel":null,"peer":"1c0a7ba8fcbbbc275a000000000000008403000000000000070000000c00000000000000","user":"e248a41dfcbbbc275a000000000000008403000000000000070000000c00000000000000"}),
            json!({"bare":[null,null,null],"channel":null,"dialog":null,"forced":"4ca5e8dd0d000000000000000000000000000000","peer":null,"reference":null,"secret":null,"selfOr":null,"user":null}),
            json!({"channel":null,"peer":"1c0a7ba8fcbbbc275a000000000000008403000000000000070000000d00000000000000","user":"e248a41dfcbbbc275a000000000000008403000000000000070000000d00000000000000"}),
            json!({"bare":["b95ca9350e00000000000000",null,null],"channel":null,"dialog":"b7feaafcb95ca9350e00000000000000","forced":"b95ca9350e00000000000000","peer":"b95ca9350e00000000000000","reference":["g14","b95ca9350e00000000000000",null,null],"secret":null,"selfOr":"b95ca9350e00000000000000","user":null}),
            json!({"channel":null,"peer":"b95ca9350e00000000000000","user":null}),
            json!({"bare":["fcbbbc270f000000000000009b00000000000000","28ec5af30f000000000000009b00000000000000",null],"channel":"28ec5af30f000000000000009b00000000000000","dialog":"b7feaafcfcbbbc270f000000000000009b00000000000000","forced":"fcbbbc270f000000000000009b00000000000000","peer":"fcbbbc270f000000000000009b00000000000000","reference":["c15","fcbbbc270f000000000000009b00000000000000",null,"28ec5af30f000000000000009b00000000000000"],"secret":null,"selfOr":"fcbbbc270f000000000000009b00000000000000","user":null}),
            json!({"channel":"28ec5af30f000000000000009b00000000000000","peer":"fcbbbc270f000000000000009b00000000000000","user":null}),
            json!({"bare":["fcbbbc271000000000000000a600000000000000","28ec5af31000000000000000a600000000000000",null],"channel":"28ec5af31000000000000000a600000000000000","dialog":"b7feaafcfcbbbc271000000000000000a600000000000000","forced":"fcbbbc271000000000000000a600000000000000","peer":"fcbbbc271000000000000000a600000000000000","reference":["c16","fcbbbc271000000000000000a600000000000000",null,"28ec5af31000000000000000a600000000000000"],"secret":null,"selfOr":"fcbbbc271000000000000000a600000000000000","user":null}),
            json!({"channel":"9d4f935bfcbbbc275a000000000000008403000000000000070000001000000000000000","peer":"40082abdfcbbbc275a000000000000008403000000000000070000001000000000000000","user":null}),
            json!({"bare":[null,null,null],"channel":null,"dialog":null,"forced":null,"peer":null,"reference":null,"secret":null,"selfOr":null,"user":null}),
            json!({"channel":"9d4f935bfcbbbc275a000000000000008403000000000000070000001100000000000000","peer":"40082abdfcbbbc275a000000000000008403000000000000070000001100000000000000","user":null}),
            json!({"bare":["fcbbbc271200000000000000bc00000000000000","28ec5af31200000000000000bc00000000000000",null],"channel":"28ec5af31200000000000000bc00000000000000","dialog":"c472ef6928ec5af31200000000000000bc00000000000000","forced":"fcbbbc271200000000000000bc00000000000000","peer":"fcbbbc271200000000000000bc00000000000000","reference":["c18","fcbbbc271200000000000000bc00000000000000",null,"28ec5af31200000000000000bc00000000000000"],"secret":null,"selfOr":"fcbbbc271200000000000000bc00000000000000","user":null}),
            json!({"channel":"28ec5af31200000000000000bc00000000000000","peer":"fcbbbc271200000000000000bc00000000000000","user":null}),
            json!({"bare":["fcbbbc271300000000000000c700000000000000","28ec5af31300000000000000c700000000000000",null],"channel":"28ec5af31300000000000000c700000000000000","dialog":"c472ef6928ec5af31300000000000000c700000000000000","forced":"fcbbbc271300000000000000c700000000000000","peer":"fcbbbc271300000000000000c700000000000000","reference":["c19","fcbbbc271300000000000000c700000000000000",null,"28ec5af31300000000000000c700000000000000"],"secret":null,"selfOr":"fcbbbc271300000000000000c700000000000000","user":null}),
            json!({"channel":"9d4f935bfcbbbc275a000000000000008403000000000000070000001300000000000000","peer":"40082abdfcbbbc275a000000000000008403000000000000070000001300000000000000","user":null}),
            json!({"bare":[null,null,null],"channel":null,"dialog":null,"forced":null,"peer":null,"reference":null,"secret":null,"selfOr":null,"user":null}),
            json!({"channel":"9d4f935bfcbbbc275a000000000000008403000000000000070000001400000000000000","peer":"40082abdfcbbbc275a000000000000008403000000000000070000001400000000000000","user":null}),
            json!({"bare":[null,null,null],"channel":null,"dialog":null,"forced":null,"peer":null,"reference":null,"secret":"e1b541f115000000d300000000000000","selfOr":null,"user":null}),
            json!({"channel":null,"peer":null,"user":null}),
            json!({"channel":null,"peer":"4ca5e8dd0c000000000000007a00000000000000","user":"c65811f20c000000000000007a00000000000000"}),
            json!({"channel":null,"peer":null,"user":null}),
            json!({"channel":null,"peer":null,"user":null}),
            json!({"bare":["4ca5e8dd0b000000000000006f00000000000000",null,"c65811f20b000000000000006f00000000000000"],"channel":null,"dialog":"b7feaafc4ca5e8dd0b000000000000006f00000000000000","forced":"4ca5e8dd0b000000000000006f00000000000000","peer":"4ca5e8dd0b000000000000006f00000000000000","reference":["u11","4ca5e8dd0b000000000000006f00000000000000","c65811f20b000000000000006f00000000000000",null],"secret":null,"selfOr":"c97ea07d","user":"c65811f20b000000000000006f00000000000000"}),
        ],
    );
}

#[test]
fn community_ids_live_in_the_channel_namespace() {
    observe(community_ids(), vec![json!("c5")]);
}
