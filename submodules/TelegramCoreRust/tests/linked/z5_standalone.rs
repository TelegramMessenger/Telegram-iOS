use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TARGET: i64 = 1501;
const SEND: &str = "messages.sendMessage";
const UPLOAD: &str = "messages.uploadMedia";
const PART: &str = "upload.saveFilePart";

fn w(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Bytes {
    data(value.as_bytes())
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(records: &[Bytes]) -> Bytes {
    join(&[w(&[0x1cb5c415, records.len() as u32]), records.concat()])
}

fn user_peer(id: i64) -> Bytes {
    join(&[w(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn empty_updates() -> Bytes {
    join(&[
        w(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[7200, 0]),
    ])
}

fn accepted() -> Bytes {
    w(&[0x997275b5])
}

fn photo_reply(id: i64) -> Bytes {
    let size = join(&[w(&[0x75c78e60]), text("m"), w(&[10, 20, 3])]);
    join(&[
        w(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 500),
        data(&[1, 2, 3]),
        w(&[7200]),
        vector(&[size]),
        w(&[2]),
    ])
}

fn empty_photo_reply(id: i64) -> Bytes {
    join(&[w(&[0xe216eb63, 1, 0x2331b22d]), long(id)])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-z5_standalone", &[input]).pop().unwrap()
}

#[test]
fn standalone_enqueue_ignores_acknowledgement_and_completes_on_result() {
    let expected_send = join(&[
        w(&[0xfef48f62, 128]),
        user_peer(TARGET),
        text("ack"),
        long(0),
    ]);
    let mut actual = run(json!({
        "users": [1000, TARGET],
        "replies": {
            (SEND): [empty_updates()]
        },
        "actions": [
            {"op": "ackBatch", "peer": TARGET, "text": "ack"}
        ],
        "methods": [SEND]
    }));
    let offset = expected_send.len() - 8;
    actual["payloads"][SEND][0].as_array_mut().unwrap()[offset..offset + 8].fill(json!(0));
    assert_eq!(
        actual,
        json!({
            "trace": [
                {"completed": true, "values": [["done"]], "error": null, "acknowledged": [SEND]}
            ],
            "payloads": {
                (SEND): [expected_send]
            }
        })
    );
}

#[test]
fn standalone_uploaded_image_fails_on_photo_empty_reply() {
    let actual = run(json!({
        "users": [1000, TARGET],
        "replies": {
            (PART): [accepted()],
            (UPLOAD): [empty_photo_reply(44)]
        },
        "actions": [
            {"op": "uploadStandaloneImage", "peer": TARGET, "bytes": [9, 8, 7]}
        ],
        "methods": [UPLOAD]
    }));
    assert_eq!(
        actual["trace"],
        json!([
            {"completed": false, "values": [["progress", 1]], "error": "generic"}
        ])
    );
    assert_eq!(actual["payloads"][UPLOAD].as_array().unwrap().len(), 1);
}

#[test]
fn upload_media_to_cloud_reuploads_when_cached_entry_is_not_cloud_image() {
    let actual = run(json!({
        "users": [1000, TARGET],
        "replies": {
            (PART): [accepted()],
            (UPLOAD): [photo_reply(707)]
        },
        "actions": [
            {"op": "uploadToCloud", "peer": TARGET, "fileId": 81, "bytes": [4, 5, 6], "seedNonCloudCache": true}
        ],
        "methods": [PART, UPLOAD]
    }));
    assert_eq!(
        actual["trace"],
        json!([
            {"completed": true, "values": [["progress", 1], ["done", 707, 1207]], "error": null}
        ])
    );
    assert_eq!(actual["payloads"][PART].as_array().unwrap().len(), 1);
    assert_eq!(actual["payloads"][UPLOAD].as_array().unwrap().len(), 1);
}

#[test]
fn upload_media_to_cloud_skips_cache_for_secret_chat_peer() {
    let actual = run(json!({
        "users": [1000, TARGET],
        "replies": {
            (PART): [accepted()]
        },
        "actions": [
            {"op": "uploadToCloud", "secret": 51, "fileId": 82, "bytes": [4, 5, 6]}
        ],
        "methods": [PART, UPLOAD]
    }));
    assert_eq!(
        actual["trace"],
        json!([
            {"completed": false, "values": [["progress", 1]], "error": "generic"}
        ])
    );
    assert_eq!(actual["payloads"][PART].as_array().unwrap().len(), 1);
    assert_eq!(actual["payloads"][UPLOAD].as_array().unwrap().len(), 0);
}
