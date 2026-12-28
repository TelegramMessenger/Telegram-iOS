use crate::common::batch;
use serde_json::{json, Value};

const TARGET: i64 = 1301;
const SECRET: i64 = (3 << 32) + 40;
const TEXT: &str = "messages.sendEncrypted";
const FILE: &str = "messages.sendEncryptedFile";
const PART: &str = "upload.saveFilePart";

fn w(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn data(value: &[u8]) -> Vec<u8> {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn unhex(value: &Value) -> Vec<u8> {
    let value = value.as_str().unwrap();
    (0..value.len())
        .step_by(2)
        .map(|index| u8::from_str_radix(&value[index..index + 2], 16).unwrap())
        .collect()
}

fn blank(bytes: &mut [u8], start: usize, length: usize) {
    bytes[start..start + length].fill(0);
}

fn masked(row: &Value) -> Value {
    let mut head = unhex(&row["head"]);
    let mut plain = unhex(&row["plain"]);
    let mut tail = unhex(&row["tail"]);
    let random_id = head.len() - 8;
    blank(&mut head, random_id, 8);
    let layered = plain.starts_with(&w(&[0x1be31789]));
    if layered {
        blank(&mut plain, 5, 15);
        blank(&mut plain, 40, 8);
    } else {
        blank(&mut plain, 4, 8);
        blank(&mut plain, 13, 15);
    }
    if !tail.is_empty() {
        let after_keys = if layered { 4 } else { 0 };
        let iv = plain.len() - after_keys - 36;
        blank(&mut plain, iv - 36 + 1, 32);
        blank(&mut plain, iv + 1, 32);
        blank(&mut tail, 4, 8);
        let fingerprint = tail.len() - 4;
        blank(&mut tail, fingerprint, 4);
    }
    json!({"head":hex(&head),"mode":row["mode"],"plain":hex(&plain),"tail":hex(&tail)})
}

fn sent(actual: &Value, method: &str) -> Vec<Value> {
    let mut rows = actual["secret"][method]
        .as_array()
        .unwrap()
        .iter()
        .map(masked)
        .collect::<Vec<_>>();
    rows.dedup();
    rows
}

fn pair() -> Value {
    json!([
        {"kind":"text","text":"hi","entities":[{"from":0,"through":2}]},
        {"kind":"image","resource":301,"text":"pic","silent":true}
    ])
}

fn run(secret: Value, messages: Value) -> Value {
    super::require_linked_backend();
    let text_sent = w(&[0x560f8935, 7300]);
    let file_sent = w(&[0x9493ff32, 7301, 0xc21f497e]);
    let input = json!({
        "users":[1000,TARGET],
        "resources":[{"file":301,"bytes":[1,3,5]}],
        "secrets":[secret],
        "actions":[{"op":"batch","peer":SECRET,"thread":null,"messages":messages}],
        "replies":{
            (TEXT):[text_sent.clone(), text_sent],
            (FILE):[file_sent.clone(), file_sent],
            (PART):[w(&[0x997275b5])]
        },
        "methods":["messages.sendMessage","messages.sendMedia","messages.uploadMedia"]
    });
    let actual = batch("linked-sendmore_secret", &[input]).pop().unwrap();
    assert_eq!(
        actual["payloads"],
        json!({"messages.sendMessage":[],"messages.sendMedia":[],"messages.uploadMedia":[]})
    );
    actual
}

fn peer_head(constructor: u32, flags: u32) -> Vec<u8> {
    [
        w(&[constructor, flags, 0xf141b5e1, 40]),
        4007_i64.to_le_bytes().to_vec(),
        vec![0; 8],
    ]
    .concat()
}

fn uploaded_file_tail() -> Vec<u8> {
    [w(&[0x64bd0306]), vec![0; 8], w(&[1, 0, 0])].concat()
}

fn record(head: Vec<u8>, mode: &str, plain: Vec<u8>, tail: Vec<u8>) -> Value {
    json!({"head":hex(&head),"mode":mode,"plain":hex(&plain),"tail":hex(&tail)})
}

fn uploaded() -> Value {
    json!([{"completed":true,"values":[["progress",0.5],["done"]],"error":null}])
}

#[test]
fn a_current_secret_chat_sends_entities_and_the_timer_but_loses_the_photo_caption() {
    let layered = |sequence: u32, message: Vec<u8>| {
        [
            w(&[0x1be31789]),
            data(&[0; 15]),
            w(&[144, 0, sequence]),
            message,
        ]
        .concat()
    };
    let text = [
        w(&[0x91cc4674, 0x80, 0, 0, 20]),
        data(b"hi"),
        w(&[0x1cb5c415, 1, 0xbd610bc9, 0, 2]),
    ]
    .concat();
    let photo = [
        w(&[0x91cc4674, 0x220, 0, 0, 20]),
        data(b""),
        w(&[0xf1fa8d78]),
        data(b""),
        w(&[90, 90, 10, 20, 3]),
        data(&[0; 32]),
        data(&[0; 32]),
        data(b""),
    ]
    .concat();
    let actual = run(
        json!({"id":40,"user":TARGET,"state":"sequence","layer":144,"timeout":20}),
        pair(),
    );
    assert_eq!(actual["trace"], uploaded());
    assert_eq!(
        sent(&actual, TEXT),
        vec![record(
            peer_head(0x44fa7a15, 0),
            "v2",
            layered(1, text),
            Vec::new()
        )]
    );
    assert_eq!(
        sent(&actual, FILE),
        vec![record(
            peer_head(0x5559481d, 1),
            "v2",
            layered(3, photo),
            uploaded_file_tail()
        )]
    );
}

#[test]
fn a_basic_layer_secret_chat_sends_the_old_encoding_without_entities_or_captions() {
    let header = || [w(&[0x1f814f1f, 0, 0]), data(&[0; 15])].concat();
    let text = [header(), data(b"hi"), w(&[0x089f5c4a])].concat();
    let photo = [
        header(),
        data(b""),
        w(&[0x32798a8c]),
        data(b""),
        w(&[90, 90, 10, 20, 3]),
        data(&[0; 32]),
        data(&[0; 32]),
    ]
    .concat();
    let actual = run(json!({"id":40,"user":TARGET,"state":"basic"}), pair());
    assert_eq!(actual["trace"], uploaded());
    assert_eq!(
        sent(&actual, TEXT),
        vec![record(peer_head(0x44fa7a15, 0), "v1", text, Vec::new())]
    );
    assert_eq!(
        sent(&actual, FILE),
        vec![record(
            peer_head(0x5559481d, 1),
            "v1",
            photo,
            uploaded_file_tail()
        )]
    );
}

#[test]
fn a_location_shared_into_a_secret_chat_is_encrypted_as_a_geo_point() {
    let message = [
        w(&[0x1be31789]),
        data(&[0; 15]),
        w(&[144, 0, 1]),
        w(&[0x91cc4674, 0x200, 0, 0, 0]),
        data(b""),
        w(&[0x35480a59]),
        1.25_f64.to_le_bytes().to_vec(),
        2.5_f64.to_le_bytes().to_vec(),
    ]
    .concat();
    let actual = run(
        json!({"id":40,"user":TARGET,"state":"sequence","layer":144}),
        json!([{"kind":"map","map":{"latitude":1.25,"longitude":2.5}}]),
    );
    assert_eq!(
        actual["trace"],
        json!([{"completed":true,"values":[["done"]],"error":null}])
    );
    assert_eq!(
        sent(&actual, TEXT),
        vec![record(peer_head(0x44fa7a15, 0), "v2", message, Vec::new())]
    );
    assert_eq!(sent(&actual, FILE), Vec::<Value>::new());
}
