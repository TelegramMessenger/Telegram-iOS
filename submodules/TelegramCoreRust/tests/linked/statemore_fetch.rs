use serde_json::{json, Value};

type Bytes = Vec<u8>;
const FILE: &str = "upload.getFile";
const WEB: &str = "upload.getWebFile";
const WALLPAPER: &str = "account.getWallPaper";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn wallpaper_request(slug: &str) -> Bytes {
    [words(&[0xfc8ddbea, 0x72091c80]), text(slug)].concat()
}
fn wallpaper_without_file() -> Bytes {
    [words(&[0xe0804116]), long(5), words(&[0])].concat()
}
fn wallpaper_file() -> Bytes {
    let document = [
        words(&[0x8fd4c4d8, 0]),
        long(61),
        long(62),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text("image/jpeg"),
        long(150),
        words(&[2, 0x1cb5c415, 0]),
    ]
    .concat();
    [
        words(&[0xa437c3ed]),
        long(5),
        words(&[0]),
        long(6),
        text("sky"),
        document,
    ]
    .concat()
}
fn get_document(id: i64, hash: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0xbe5335be, 0, 0xbad07584]),
        long(id),
        long(hash),
        reference.to_vec(),
        text(""),
        long(0),
        words(&[131072]),
    ]
    .concat()
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_fetch", &[input]).remove(0)
}
fn step(resource: Value, events: u32) -> Value {
    json!({"resource": resource, "events": events})
}
fn remote(resource: Value, events: u32, method: &str) -> Value {
    json!({"resource": resource, "events": events, "method": method})
}
fn prefix() -> Value {
    json!(["data", 0, 0, 0, 0, false])
}

#[test]
fn local_and_placeholder_resources_answer_without_the_network() {
    let out = run(json!({
        "steps": [
            step(json!({"type":"empty"}), 1),
            step(json!({"type":"local","content":"copied","unique":false}), 2),
            step(json!({"type":"local","content":"moved","unique":true}), 2),
            step(json!({"type":"unknown"}), 0),
            step(json!({"type":"http","url":"data:text/plain,x"}), 3)
        ]
    }));
    assert_eq!(
        out["trace"],
        json!([
            [["reset"]],
            [["copy", true, false, "copied"], ["completed"]],
            [["move", "source"], ["completed"]],
            "none",
            [prefix(), ["reset"], ["error"]]
        ])
    );
}

#[test]
fn server_resources_start_with_an_empty_part_and_request_their_location() {
    let out = run(json!({
        "steps": [
            remote(json!({"type":"cloud","id":41,"hash":42,"size":null}), 1, FILE),
            remote(json!({"type":"web","url":"http://a/b","size":10,"hash":7}), 1, WEB),
            remote(json!({"type":"secret","id":51,"hash":52}), 2, FILE)
        ],
        "methods": [FILE, WEB]
    }));
    assert_eq!(
        out["trace"],
        json!([[prefix()], [prefix()], [prefix(), ["reset"]]])
    );
    let secret = [
        words(&[0xbe5335be, 0, 0xf5235d55]),
        long(51),
        long(52),
        long(0),
        words(&[4096]),
    ]
    .concat();
    assert_eq!(
        out["rpc"][FILE],
        json!([get_document(41, 42, &[0, 0, 0, 0]), secret])
    );
    let web = [
        words(&[0x24e6818d, 0xc239d686]),
        text("http://a/b"),
        long(7),
        words(&[0, 4096]),
    ]
    .concat();
    assert_eq!(out["rpc"][WEB], json!([web]));
}

#[test]
fn wallpaper_data_is_looked_up_by_slug_before_its_file_is_fetched() {
    let out = run(json!({
        "replies": {WALLPAPER: ["WALLPAPER_INVALID", wallpaper_without_file(), wallpaper_file()]},
        "steps": [
            step(json!({"type":"wallpaper","slug":"gone"}), 1),
            step(json!({"type":"wallpaper","slug":"plain"}), 1),
            remote(json!({"type":"wallpaper","slug":"sky"}), 1, FILE)
        ],
        "methods": [WALLPAPER, FILE]
    }));
    assert_eq!(out["trace"], json!([[["error"]], [["error"]], [prefix()]]));
    assert_eq!(
        out["rpc"][WALLPAPER],
        json!([
            wallpaper_request("gone"),
            wallpaper_request("plain"),
            wallpaper_request("sky")
        ])
    );
    assert_eq!(
        out["rpc"][FILE],
        json!([get_document(61, 62, &[2, 3, 7, 0])])
    );
}
