use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn covered_set() -> Vec<u8> {
    [
        words(&[0x1cb5c415, 1, 0x77b15d1c, 0x2dd14edc, 0]),
        long(9),
        long(1009),
        blob(b"t9"),
        blob(b"s9"),
        words(&[1, 9]),
    ]
    .concat()
}

fn attached_request(reference: &[u8]) -> Vec<u8> {
    [
        words(&[0xcc5b67cc, 0x438865b, 0x1abfb575]),
        long(41),
        long(5),
        blob(reference),
    ]
    .concat()
}

#[test]
fn attached_sets_retry_only_when_the_refreshed_saved_sticker_holds_a_file_reference() {
    super::require_linked_backend();
    let not_modified = words(&[0x9e8fa6d3]);
    let inputs = vec![
        json!({"saved": [9], "attached": [covered_set()], "faved": not_modified}),
        json!({"saved": null, "attached": [], "faved": not_modified}),
    ];
    let out = crate::common::batch("linked-z8c_sticker_attached", &inputs);
    assert_eq!(
        out,
        vec![
            json!({
                "sets": [[9, 1009]],
                "attached": [attached_request(&[1]), attached_request(&[9])],
                "refreshes": 1
            }),
            json!({
                "sets": [],
                "attached": [attached_request(&[1])],
                "refreshes": 1
            }),
        ]
    );
}
