use serde_json::{json, Value};

type Bytes = Vec<u8>;

const BACKDROPS: &str = "messages.getShareThemeBackdrops";
const FILE: &str = "upload.getFile";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn gift_theme(sticker: Bytes) -> Bytes {
    join(&[
        words(&[0xebece66d, 0x313a9547, 0]),
        long(77),
        sticker,
        long(250),
        long(200),
    ])
}
fn document() -> Bytes {
    join(&[
        words(&[0x8fd4c4d8, 0]),
        long(5),
        long(6),
        raw(&[1, 2]),
        words(&[100]),
        raw(b"application/x-tgsticker"),
        long(2048),
        words(&[4]),
        vector(&[join(&[words(&[0x15590068]), raw(b"s.tgs")])]),
    ])
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-peersmore_share",
        &[json!({"replies": replies, "actions": actions})],
    )
    .remove(0)
}

#[test]
fn a_gift_share_theme_needs_a_usable_gift_and_widget_pages_need_a_packed_payload() {
    let page: Bytes = vec![
        31, 139, 8, 0, 0, 0, 0, 0, 0, 255, 179, 41, 176, 203, 200, 180, 209, 47, 176, 3, 0, 101,
        210, 55, 109, 9, 0, 0, 0,
    ];
    let out = run(
        json!({}),
        json!([
            ["theme", gift_theme(document())],
            ["theme", gift_theme(join(&[words(&[0x36f8c871]), long(5)]))],
            ["html", page],
            ["html", [1, 2, 3]]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([["generic", 77, 250], null, "<p>hi</p>", null])
    );
}

#[test]
fn preloading_a_generic_gift_theme_fetches_no_files_and_failed_fetches_do_not_stop_it() {
    let backdrops = join(&[words(&[0xaaeadce0, 1]), vector(&[])]);
    let out = run(
        json!({
            (BACKDROPS): [backdrops],
            (FILE): ["FILE_ID_INVALID", "FILE_ID_INVALID", "FILE_ID_INVALID", "FILE_ID_INVALID"]
        }),
        json!([
            ["store", 31, gift_theme(document())],
            ["preload", 31],
            ["waitRequests", BACKDROPS, 1],
            ["store", 31, 901],
            ["waitRequests", FILE, 1],
            ["store", 31, 902],
            ["waitRequests", FILE, 2]
        ]),
    );
    assert_eq!(out["results"], json!([true, true, true]));
    assert_eq!(out["requests"][BACKDROPS], json!(1));
}

#[test]
fn widget_updates_skip_users_without_cached_data_or_without_a_widget() {
    let replace = join(&[words(&[0x8ecbfbed, 0]), long(81)]);
    let data =
        |bot: i64, value: &str| join(&[words(&[0xe8c61aa8]), long(bot), raw(value.as_bytes())]);
    let out = run(
        json!({}),
        json!([
            ["seedWidgets", 82, 83],
            ["updates", [replace, data(82, "lost"), data(83, "kept")]],
            ["widgets", [81, 82, 83]]
        ]),
    );
    assert_eq!(out["results"], json!([[null, "none", "kept"]]));
}
