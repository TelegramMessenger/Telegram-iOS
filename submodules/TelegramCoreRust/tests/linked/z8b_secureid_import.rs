use crate::common::batch;
use serde_json::{json, Value};

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn text(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z8b_secureid_import", inputs)
}

#[test]
fn secureid_and_history_import_edges() {
    let inputs = vec![
        json!({
            "case": "secureid_crypto_edges"
        }),
        json!({
            "case": "upload_secureid_unreadable"
        }),
        json!({
            "case": "history_import_edges",
            "boolTrue": hex(tl(0x997275b5, &[])),
            "historyImportReply": hex(tl(0x1662af0b, &[long(777)])),
            "mediaReply": hex(tl(0x3ded6320, &[]))
        }),
    ];

    let got = run(&inputs);
    assert_eq!(
        got[0],
        json!({
            "decBadLenNil": true,
            "encBadLenNil": true,
            "encBadChecksumNil": true,
            "encValBadSecretNil": true
        })
    );
    assert_eq!(
        got[1],
        json!({
            "error": "generic"
        })
    );
    let history = &got[2];
    let file_id = |method: &str, index: usize, offset: usize| -> Vec<u8> {
        history[method][index].as_array().unwrap()[offset..offset + 8]
            .iter()
            .map(|b| b.as_u64().unwrap() as u8)
            .collect()
    };
    let head_id = file_id("parts", 0, 4);
    let photo_id = file_id("parts", 1, 4);
    assert_ne!(head_id, photo_id);
    let peer = tl(0xdde8a54c, &[long(201), long(1201)]);
    let part = |id: &[u8], data: &[u8]| {
        tl(
            0xb304a621,
            &[id.to_vec(), 0i32.to_le_bytes().to_vec(), text(data)],
        )
    };
    let input_file = |id: &[u8]| {
        tl(
            0xf52ff27f,
            &[
                id.to_vec(),
                1i32.to_le_bytes().to_vec(),
                text(b"file.jpg"),
                text(b""),
            ],
        )
    };
    assert_eq!(
        history,
        &json!({
            "checkSecretError": "generic",
            "smallOk": true,
            "smallDisposed": true,
            "smallProgress": [1, 1],
            "bigError": "generic",
            "parts": [part(&head_id, b"hello"), part(&photo_id, b"jpg")],
            "init": [tl(0x34090c3b, &[peer.clone(), input_file(&head_id), 2i32.to_le_bytes().to_vec()])],
            "media": [tl(0x2a862092, &[
                peer.clone(),
                long(777),
                text(b"small.jpg"),
                tl(0x7d8375da, &[0i32.to_le_bytes().to_vec(), input_file(&photo_id)])
            ])],
            "bigPart": tl(0xde7b673d, &[0i32.to_le_bytes().to_vec(), 60i32.to_le_bytes().to_vec()])
        })
    );
}
