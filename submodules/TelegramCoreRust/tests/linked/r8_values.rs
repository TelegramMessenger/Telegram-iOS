use serde_json::{json, Value};

const SUITE: &str = "linked-r8_values";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

#[test]
fn a_stored_image_reference_reads_back_only_once_its_decoder_is_registered() {
    let out = run(json!({
        "kind": "reference",
        "stored": "AV8FYuK8OikAAAACX3YAAAAAAAFpAQcAAAAAAAAAAWgBCQAAAAAAAAACZnIKAwAAAAECAw=="
    }));
    assert_eq!(
        out,
        json!({"before": "generic", "after": [7, 9, [1, 2, 3]]})
    );
}

#[test]
fn an_account_whose_own_peer_is_a_group_stores_the_sizes_made_for_the_new_photo() {
    let updates = |photo: u32| {
        [
            words(&[
                0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 1, 0x41cbf256, 1, 2000, 0,
            ]),
            vec![1, b'G', 0, 0],
            words(&[0x1c6e1c11, 0, photo, 0, 2, 2, 1, 1, 7200, 1]),
        ]
        .concat()
    };
    let user_full = words(&[
        0x3b6d152e, 0x12c774ad, 0, 0, 1000, 0, 0x2441c84b, 0, 0x99622c0c, 0, 0, 0x1cb5c415, 0,
        0x1cb5c415, 0,
    ]);
    let out = run(json!({
        "kind": "groupPhoto",
        "updates": [updates(501), updates(502)],
        "userFull": user_full
    }));
    let call = |file: u32, byte: u8| json!({"mapped": [[file, [80, 640]]], "complete": [80, 640], "small": [byte, byte]});
    let request = words(&[0x35ddd674, 2000, 0]);
    assert_eq!(
        out,
        json!({
            "calls": [call(8101, 1), call(8102, 2)],
            "requests": [request, request],
            "ownFull": 2
        })
    );
}
