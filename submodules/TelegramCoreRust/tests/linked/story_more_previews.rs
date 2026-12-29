use serde_json::{json, Value};

type Bytes = Vec<u8>;
const INFO: &str = "bots.getPreviewInfo";
const MEDIAS: &str = "bots.getPreviewMedias";
const REORDER: &str = "bots.reorderPreviewMedias";
const PEER: &str = "stories.getPeerStories";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn photo(id: i64) -> Bytes {
    let size = [words(&[0x75c78e60]), text("x"), words(&[640, 480, 5])].concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 1),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn geo() -> Bytes {
    [
        words(&[0x56e0d474, 0xb2a2f663, 0]),
        double(2.0),
        double(1.0),
        long(0),
    ]
    .concat()
}

fn preview(date: u32, media: Bytes) -> Bytes {
    [words(&[0x23e91ba3, date]), media].concat()
}

fn preview_info(items: &[Bytes]) -> Bytes {
    [words(&[0x0ca71d64]), vector(items), vector(&[])].concat()
}

fn input_media_photo(id: i64) -> Bytes {
    [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 1),
        vec![1, 1, 0, 0],
    ]
    .concat()
}

fn reorder_request(bot: i64, language: &str, ids: &[i64]) -> Bytes {
    let media: Vec<Bytes> = ids
        .iter()
        .flat_map(|id| [input_media_photo(*id), input_media_photo(*id)])
        .collect();
    [
        words(&[0xb627f3aa, 0xf21158c6]),
        long(bot),
        long(bot + 1000),
        text(language),
        vector(&media),
    ]
    .concat()
}

fn story(id: u32) -> Bytes {
    [words(&[0x53a1f8f1, 0, id, 7000, 2_100_000_000]), photo(900)].concat()
}

fn skipped(id: u32) -> Bytes {
    words(&[0xffadc913, 0, id, 7000, 2_100_000_000])
}

fn peer_stories(items: &[Bytes]) -> Bytes {
    [
        words(&[0xcae68768, 0x9a35e999, 0, 0x59511722]),
        long(41),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn truth() -> Bytes {
    words(&[0x997275b5])
}

fn run(actions: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-story_more_previews", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn reordering_cached_previews_keeps_unnamed_and_skips_media_without_ids() {
    let output = run(json!([
        ["users", [41]],
        ["cache", 41, [70, "geo", 71, 72]],
        ["context", "main", 41, null],
        ["items", "main", 3],
        ["route", REORDER, truth()],
        ["reorder", "main", [72, "geo", 70]],
        ["sent", REORDER, 1],
        ["cached", 41],
    ]));
    assert_eq!(
        output[0],
        json!([[1, 70, false], [2, 71, false], [3, 72, false]])
    );
    assert_eq!(output[1], json!([reorder_request(41, "", &[72, 70])]));
    assert_eq!(output[2], json!([[72, 70, 71]]));
}

#[test]
fn reordering_without_cached_previews_or_a_known_bot_changes_nothing() {
    let output = run(json!([
        ["users", [41, 42]],
        ["route", REORDER, truth()],
        ["route", MEDIAS, vector(&[])],
        ["context", "bare", 41, null],
        ["reorder", "bare", [70]],
        ["sent", REORDER, 1],
        ["cached", 41],
        ["cache", 42, null],
        ["context", "empty", 42, null],
        ["reorder", "empty", [70]],
        ["sent", REORDER, 2],
        ["cached", 42],
        ["context", "unknown", 55, null],
        ["reorder", "unknown", [70]],
        ["reorder", "bare", [71]],
        ["sent", REORDER, 3],
    ]));
    assert_eq!(output[0], json!([reorder_request(41, "", &[70])]));
    assert_eq!(output[1], Value::Null);
    assert_eq!(output[2].as_array().unwrap().len(), 2);
    assert_eq!(output[3], json!([null]));
    assert_eq!(
        output[4],
        json!([
            reorder_request(41, "", &[70]),
            reorder_request(42, "", &[70]),
            reorder_request(41, "", &[71])
        ])
    );
}

#[test]
fn a_language_preview_skips_media_without_ids_and_shares_ids_between_copies() {
    let reply = preview_info(&[
        preview(10, photo(70)),
        preview(11, geo()),
        preview(12, photo(70)),
        preview(13, photo(71)),
    ]);
    let output = run(json!([
        ["users", [41]],
        ["enqueue", INFO, [reply]],
        ["context", "de", 41, "de"],
        ["items", "de", 3],
        ["pending", [[41, "de", 5, 80]]],
        ["items", "de", 4],
        ["pending", [[41, "de", 5, 80], [41, "de", 6, 81]]],
        ["items", "de", 5],
        ["route", REORDER, truth()],
        ["reorder", "de", [71, 70, "geo"]],
        ["sent", REORDER, 1],
        ["items", "de", 4],
    ]));
    assert_eq!(
        output[0],
        json!([[1, 70, false], [1, 70, false], [2, 71, false]])
    );
    assert_eq!(
        output[1],
        json!([
            [3, 80, true],
            [1, 70, false],
            [1, 70, false],
            [2, 71, false]
        ])
    );
    assert_eq!(
        output[2],
        json!([
            [4, 81, true],
            [3, 80, true],
            [1, 70, false],
            [1, 70, false],
            [2, 71, false]
        ])
    );
    assert_eq!(output[3], json!([reorder_request(41, "de", &[71, 70])]));
    assert_eq!(
        output[4],
        json!([[4, 81, true], [3, 80, true], [2, 71, false], [1, 70, false]])
    );
}

#[test]
fn a_peer_poll_retries_a_transient_failure_and_keeps_the_stored_story_behind_a_skipped_one() {
    let output = run(json!([
        ["users", [41]],
        ["tap", 41],
        [
            "enqueue",
            PEER,
            [[500, "INTERNAL"], peer_stories(&[story(9)])]
        ],
        ["poll", 41, true],
        ["logged"],
        ["enqueue", PEER, [peer_stories(&[skipped(9), skipped(10)])]],
        ["expiring", 41],
        ["expiringItems", 2],
        ["sent", PEER, 3],
    ]));
    assert_eq!(output[0], json!(true));
    assert_eq!(
        output[1],
        json!(["stories.getPeerStories 41: 500 INTERNAL, failure 1; asked again in 0.2 s"])
    );
    assert_eq!(output[2], json!([[9, "item"], [10, "placeholder"]]));
    assert_eq!(output[3].as_array().unwrap().len(), 3);
}
