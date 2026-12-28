use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const OK: &str = "=b5757299";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = (value.len() as u32).to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn unhex(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions": actions, "replies": replies})];
    batch("linked-secureid_files", &inputs).pop().unwrap()
}

#[test]
fn an_uploaded_document_is_padded_encrypted_and_can_be_read_back() {
    let plain = "0102030405";
    let output = observe(
        vec![json!(["upload", 1, plain, CONTEXT_SECRET, 10])],
        json!({"upload.saveFilePart": [OK]}),
    );
    let events = &output["trace"][0];
    assert_eq!(events[0], json!(["progress", 1]));
    assert_eq!(events[2], json!("done"));
    assert_eq!(events.as_array().unwrap().len(), 3);
    let result = &events[1];
    let text = |i: usize| result[i].as_str().unwrap().to_string();
    let (data, hash, secret) = (text(4), text(5), text(6));
    assert_eq!(result[0], json!("result"));
    assert_eq!(result[2], json!(1));
    assert_eq!(result[3], json!(""));
    let data_bytes = unhex(&data);
    assert_eq!(data_bytes.len() % 16, 0);
    assert!((32..=254).contains(&(data_bytes.len() - 5)));
    assert_eq!(hash.len(), 64);
    assert_eq!(secret.len(), 64);
    let requests: Vec<Bytes> = serde_json::from_value(output["requests"].clone()).unwrap();
    let id = result[1].as_i64().unwrap();
    assert_eq!(
        requests,
        vec![[
            words(&[0xb304a621]),
            id.to_le_bytes().to_vec(),
            words(&[0]),
            blob(&data_bytes),
        ]
        .concat()]
    );
    let mut damaged = data_bytes.clone();
    damaged[0] ^= 1;
    let opened = observe(
        vec![
            json!(["decrypt", data, hash, secret, CONTEXT_SECRET]),
            json!(["decrypt", data, hash, secret, OTHER_SECRET]),
            json!(["decrypt", hex(&damaged), hash, secret, CONTEXT_SECRET]),
        ],
        json!({}),
    );
    assert_eq!(opened["trace"], json!([plain, null, null]));
}

#[test]
fn an_upload_waits_for_the_data_and_reports_a_rejected_part() {
    let output = observe(
        vec![
            json!(["upload", 2, null, CONTEXT_SECRET, 1]),
            json!(["upload", 3, "01", CONTEXT_SECRET, 10]),
        ],
        json!({"upload.saveFilePart": ["FILE_PART_INVALID"]}),
    );
    assert_eq!(
        output["trace"],
        json!([["pending"], [["error", "generic"]]])
    );
    assert_eq!(output["requests"].as_array().unwrap().len(), 1);
}

#[test]
fn a_document_over_ten_mebibytes_is_uploaded_and_then_rejected() {
    let output = observe(
        vec![json!([
            "uploadSize",
            4,
            10 * 1024 * 1024 + 1,
            CONTEXT_SECRET
        ])],
        json!({"upload.saveBigFilePart": vec![OK; 21]}),
    );
    assert_eq!(output["trace"], json!([[["error", "generic"], 21]]));
}

#[test]
fn a_document_is_rejected_unless_secret_data_hash_and_padding_all_match() {
    let open = |data: &str, hash: &str, secret: &str, context: &str| {
        json!(["decrypt", data, hash, secret, context])
    };
    let short = &GOOD.secret[..62];
    let ragged = &GOOD.data[..GOOD.data.len() - 2];
    let output = observe(
        vec![
            open(GOOD.data, GOOD.hash, GOOD.secret, CONTEXT_SECRET),
            open(GOOD.data, GOOD.hash, short, CONTEXT_SECRET),
            open(GOOD.data, GOOD.hash, GOOD.secret, OTHER_SECRET),
            open(ragged, GOOD.hash, GOOD.secret, CONTEXT_SECRET),
            open(OVERPADDED.data, GOOD.hash, GOOD.secret, CONTEXT_SECRET),
            open(
                OVERPADDED.data,
                OVERPADDED.hash,
                OVERPADDED.secret,
                CONTEXT_SECRET,
            ),
        ],
        json!({}),
    );
    assert_eq!(
        output["trace"],
        json!([GOOD_PLAIN, null, null, null, null, null])
    );
}

#[test]
fn a_secure_file_resource_describes_its_location_and_decrypts_with_the_access_context() {
    let resource = |context: &str| {
        json!([
            "resource",
            77,
            88,
            5_000_000_000_i64,
            4,
            600,
            GOOD.hash,
            GOOD.secret,
            GOOD.data,
            context
        ])
    };
    let output = observe(
        vec![resource(CONTEXT_SECRET), resource(OTHER_SECRET)],
        json!({}),
    );
    let location = hex(&[
        words(&[0xcbc7ee28]),
        77_i64.to_le_bytes().to_vec(),
        88_i64.to_le_bytes().to_vec(),
    ]
    .concat());
    let expected = |plain: Value| {
        json!([
            "telegram-secure-file-77",
            4,
            5_000_000_000_i64,
            true,
            false,
            false,
            location,
            null,
            plain
        ])
    };
    assert_eq!(
        output["trace"],
        json!([expected(json!(GOOD_PLAIN)), expected(json!(null))])
    );
}

struct Sealed {
    data: &'static str,
    hash: &'static str,
    secret: &'static str,
}

const CONTEXT_SECRET: &str = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1ffd";
const OTHER_SECRET: &str = "0303030303030303030303030303030303030303030303030303030303030392";
const GOOD_PLAIN: &str = "70617373706f7274207363616e";
const GOOD: Sealed = Sealed {
    data: "326dadbc3f7247aa7d3313a1f998c34990da767a312aad8c16beb217c474001296c103434a151b3dca5da74df4e22554",
    hash: "fd1de96c358dd246f7e685d117f7b7121d32e4604948c0cde249f7fda84b1bcd",
    secret: "6ea5f1fb2ad55126f2ce85c7bfc5f34e0671d5c24e1aab3e14b0fd13ed6469df",
};
const OVERPADDED: Sealed = Sealed {
    data: "8d05fa780fcd8f3335c7bed87186414a",
    hash: "9bf60ada1ebda63b700a56170f3c9485e2bd9287f73fb4ef4b0be8584a2abcab",
    secret: "c2f714af5ca8804f8375afd126bdaad201c0f0c573e386247d5c8427bab8c601",
};
