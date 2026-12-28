use crate::common::batch;
use serde_json::{json, Value};

const INFO: &str = "bots.getPreviewInfo";
const ADD: &str = "bots.addPreviewMedia";
const REORDER: &str = "bots.reorderPreviewMedias";
const DELETE: &str = "bots.deletePreviewMedia";
const TRUE: u32 = 0x997275b5;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(number: i64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(records.len()).unwrap()]);
    bytes.extend(records.iter().flatten().copied());
    bytes
}

fn tl_bytes(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn tl_string(text: &str) -> Vec<u8> {
    tl_bytes(text.as_bytes())
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn photo_media(id: i64) -> Vec<u8> {
    let size = [
        words(&[0x75c78e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(412),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn record(date: u32, media: Vec<u8>) -> Vec<u8> {
    [words(&[0x23e91ba3, date]), media].concat()
}

fn info(records: &[Vec<u8>], languages: &[&str]) -> Vec<u8> {
    [
        words(&[0x0ca71d64]),
        vector(records),
        vector(
            &languages
                .iter()
                .map(|code| tl_string(code))
                .collect::<Vec<_>>(),
        ),
    ]
    .concat()
}

fn input_photo(id: i64) -> Vec<u8> {
    [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 1),
        tl_bytes(&[1]),
    ]
    .concat()
}

fn input_document(id: i64, reference: &[u8]) -> Vec<u8> {
    [
        words(&[0xa8763ab5, 0, 0x1abfb575]),
        long(id),
        long(id + 1),
        tl_bytes(reference),
    ]
    .concat()
}

fn media_request(method: u32, language: &str, media: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[method]),
        input_user(70),
        tl_string(language),
        vector(media),
    ]
    .concat()
}

fn reorder(language: &str, media: &[Vec<u8>]) -> Vec<u8> {
    media_request(0xb627f3aa, language, media)
}

fn delete(language: &str, media: &[Vec<u8>]) -> Vec<u8> {
    media_request(0x2d0135b3, language, media)
}

fn info_request(language: &str) -> Vec<u8> {
    [words(&[0x423ab3ad]), input_user(70), tl_string(language)].concat()
}

fn photo(id: i64) -> Value {
    json!({"kind": "photo", "id": id})
}

fn cached(row: Value, date: i32) -> Value {
    let mut row = row;
    row["date"] = json!(date);
    row
}

fn pending(stable: i32, media: i64, bot: Option<i64>, language: Option<&str>) -> Value {
    json!({"stableId": stable, "media": media, "bot": bot, "language": language})
}

fn item(id: i32, media: i64, date: i32, waiting: bool) -> Value {
    json!([id, media, date, waiting, true])
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    let inputs = [json!({"actions": actions})];
    let outputs = batch("linked-story_previews", &inputs);
    outputs[0].as_array().unwrap().clone()
}

fn listed(items: Vec<Value>, languages: Value) -> Value {
    let total = items.len();
    json!({"items": items, "total": total, "more": false, "cached": true, "hasCache": true,
        "loading": false, "languages": languages, "peer": [70, 1070]})
}

fn waiting(more: bool, peer: Value) -> Value {
    json!({"items": [], "total": 0, "more": more, "cached": false, "hasCache": false,
        "loading": true, "languages": [], "peer": peer})
}

#[test]
fn default_previews_merge_cached_media_with_pending_uploads_and_reorder_the_cache() {
    super::require_linked_backend();
    let spanish = json!([["es", "Spanish"]]);
    let trace = run(vec![
        json!(["users", [70, 71]]),
        json!(["locales", [["es", "Spanish"], ["fr", "French"]]]),
        json!(["context", "list", 70, null, false]),
        json!(["state", "list", {"peer": true}]),
        json!([
            "cache",
            70,
            [
                cached(photo(5), 50),
                cached(json!({"kind": "plain", "id": 6}), 60)
            ],
            ["xx", "es"]
        ]),
        json!(["state", "list", {"media": [5, 6]}]),
        json!([
            "pending",
            [
                pending(1, 101, Some(70), None),
                pending(2, 102, Some(70), Some("es")),
                pending(3, 103, Some(71), None),
                pending(4, 104, None, None),
                pending(5, 105, Some(70), None)
            ]
        ]),
        json!(["state", "list", {"media": [105, 101, 5, 6]}]),
        json!(["loadMore", "list"]),
        json!(["enqueue", REORDER, [words(&[TRUE])]]),
        json!(["reorder", "list", [
            {"kind": "plain", "id": 6},
            {"kind": "document", "id": 7},
            {"kind": "unsupported"},
            photo(5)
        ]]),
        json!(["state", "list", {"media": [105, 101, 6, 5]}]),
        json!(["sent", REORDER, 1]),
        json!(["cached", 70]),
        json!(["pending", []]),
        json!(["state", "list", {"media": [6, 5]}]),
        json!(["payloads", REORDER]),
        json!(["payloads", INFO]),
    ]);
    assert_eq!(trace[0], Value::Null);
    assert_eq!(trace[1], waiting(false, json!([70, 1070])));
    assert_eq!(
        trace[2],
        listed(
            vec![item(1, 5, 50, false), item(2, 6, 60, false)],
            spanish.clone()
        )
    );
    assert_eq!(
        trace[3],
        listed(
            vec![
                item(3, 105, 0, true),
                item(7, 101, 0, true),
                item(1, 5, 50, false),
                item(2, 6, 60, false)
            ],
            spanish.clone()
        )
    );
    assert_eq!(trace[4], json!(false));
    assert_eq!(
        trace[5],
        listed(
            vec![
                item(3, 105, 0, true),
                item(7, 101, 0, true),
                item(2, 6, 60, false),
                item(1, 5, 50, false)
            ],
            spanish.clone()
        )
    );
    assert_eq!(trace[6], json!(["sent", 1]));
    assert_eq!(
        trace[7],
        json!({"items": [[6, 60], [5, 50]], "languages": ["xx", "es"]})
    );
    assert_eq!(
        trace[8],
        listed(vec![item(2, 6, 60, false), item(1, 5, 50, false)], spanish)
    );
    assert_eq!(
        trace[9],
        json!([reorder(
            "",
            &[input_document(7, &[]), input_photo(5), input_photo(5)]
        )])
    );
    assert_eq!(trace[10], json!([]));
}

#[test]
fn uploaded_pending_previews_are_hidden_while_the_cache_holds_their_server_media() {
    super::require_linked_backend();
    let trace = run(vec![
        json!(["users", [70]]),
        json!(["cache", 70, [cached(photo(5), 50)], []]),
        json!(["context", "list", 70, null, false]),
        json!(["state", "list", {"media": [5]}]),
        json!(["enqueue", ADD, [record(1000, photo_media(301))]]),
        json!(["upload", 70, null, 9]),
        json!(["state", "list", {"media": [301, 5]}]),
        json!([
            "pending",
            [
                pending(9, 109, Some(70), None),
                pending(10, 110, Some(70), None)
            ]
        ]),
        json!(["state", "list", {"media": [110, 301, 5]}]),
        json!(["cache", 70, [cached(photo(5), 50)], []]),
        json!(["state", "list", {"media": [110, 109, 5]}]),
    ]);
    assert_eq!(trace[2], json!(true));
    assert_eq!(
        trace[3],
        listed(
            vec![item(2, 301, 1000, false), item(1, 5, 50, false)],
            json!([])
        )
    );
    assert_eq!(
        trace[4],
        listed(
            vec![
                item(3, 110, 0, true),
                item(2, 301, 1000, false),
                item(1, 5, 50, false)
            ],
            json!([])
        )
    );
    assert_eq!(
        trace[5],
        listed(
            vec![
                item(3, 110, 0, true),
                item(4, 109, 0, true),
                item(1, 5, 50, false)
            ],
            json!([])
        )
    );
}

#[test]
fn localized_previews_load_once_then_follow_pending_uploads_events_and_reorders() {
    super::require_linked_backend();
    let records = [
        record(100, photo_media(51)),
        record(110, words(&[0x3ded6320])),
        record(120, photo_media(52)),
    ];
    let trace = run(vec![
        json!(["users", [70, 71]]),
        json!(["hold", INFO, "info", info(&records, &["fr"])]),
        json!(["context", "es", 70, "es", false]),
        json!(["state", "es", {"peer": true}]),
        json!(["release", "info"]),
        json!(["state", "es", {"media": [51, 52]}]),
        json!(["cached", 70]),
        json!([
            "pending",
            [
                pending(30, 160, Some(70), Some("es")),
                pending(31, 161, Some(70), None),
                pending(32, 162, None, None)
            ]
        ]),
        json!(["state", "es", {"media": [160, 51, 52]}]),
        json!([
            "events",
            [
                ["added", 71, "es", 53, 130],
                ["added", 70, "fr", 54, 130],
                ["added", 70, "es", 52, 140],
                ["added", 70, "es", 53, 150],
                ["deleted", 70, "fr", [51]]
            ]
        ]),
        json!(["state", "es", {"media": [160, 53, 51, 52]}]),
        json!([
            "events",
            [["deleted", 71, "es", [53]], ["deleted", 70, "es", [51]]]
        ]),
        json!(["state", "es", {"media": [160, 53, 52]}]),
        json!(["enqueue", REORDER, [words(&[TRUE])]]),
        json!(["reorder", "es", [photo(52), photo(999), {"kind": "unsupported"}, photo(53)]]),
        json!(["state", "es", {"media": [160, 52, 53]}]),
        json!(["sent", REORDER, 1]),
        json!(["enqueue", REORDER, [words(&[TRUE])]]),
        json!(["reorder", "es", [photo(53)]]),
        json!(["state", "es", {"media": [160, 53, 52]}]),
        json!(["sent", REORDER, 2]),
        json!(["enqueue", REORDER, [words(&[TRUE])]]),
        json!(["reorder", "es", [photo(53), photo(52)]]),
        json!(["sent", REORDER, 3]),
        json!(["state", "es", {"media": [160, 53, 52]}]),
        json!(["payloads", INFO]),
        json!(["payloads", REORDER]),
    ]);
    assert_eq!(trace[0], json!("es"));
    assert_eq!(trace[1], waiting(true, json!([70, 1070])));
    assert_eq!(
        trace[2],
        listed(
            vec![item(1, 51, 100, false), item(2, 52, 120, false)],
            json!([])
        )
    );
    assert_eq!(trace[3], Value::Null);
    let local = item(5, 160, 0, true);
    assert_eq!(
        trace[4],
        listed(
            vec![
                local.clone(),
                item(1, 51, 100, false),
                item(2, 52, 120, false)
            ],
            json!([])
        )
    );
    assert_eq!(
        trace[5],
        listed(
            vec![
                local.clone(),
                item(6, 53, 150, false),
                item(1, 51, 100, false),
                item(2, 52, 140, false)
            ],
            json!([])
        )
    );
    assert_eq!(
        trace[6],
        listed(
            vec![
                local.clone(),
                item(6, 53, 150, false),
                item(2, 52, 140, false)
            ],
            json!([])
        )
    );
    let swapped = listed(
        vec![
            local.clone(),
            item(2, 52, 140, false),
            item(6, 53, 150, false),
        ],
        json!([]),
    );
    let restored = listed(
        vec![local, item(6, 53, 150, false), item(2, 52, 140, false)],
        json!([]),
    );
    assert_eq!(trace[7], swapped);
    assert_eq!(trace[8], json!(["sent", 1]));
    assert_eq!(trace[9], restored);
    assert_eq!(trace[10], json!(["sent", 2]));
    assert_eq!(trace[11], json!(["sent", 3]));
    assert_eq!(trace[12], restored);
    assert_eq!(trace[13], json!([info_request("es")]));
    assert_eq!(
        trace[14],
        json!([
            reorder(
                "es",
                &[
                    input_photo(52),
                    input_photo(52),
                    input_photo(999),
                    input_photo(999),
                    input_photo(53),
                    input_photo(53)
                ]
            ),
            reorder("es", &[input_photo(53), input_photo(53)]),
            reorder(
                "es",
                &[
                    input_photo(53),
                    input_photo(53),
                    input_photo(52),
                    input_photo(52)
                ]
            )
        ])
    );
}

#[test]
fn a_localized_upload_replaces_its_pending_entry_until_the_server_media_is_removed() {
    super::require_linked_backend();
    let trace = run(vec![
        json!(["users", [70]]),
        json!([
            "enqueue",
            INFO,
            [info(&[record(100, photo_media(51))], &[])]
        ]),
        json!(["context", "es", 70, "es", false]),
        json!(["state", "es", {"media": [51]}]),
        json!(["enqueue", ADD, [record(1000, photo_media(302))]]),
        json!(["upload", 70, "es", 20]),
        json!(["state", "es", {"media": [302, 51]}]),
        json!([
            "pending",
            [
                pending(20, 120, Some(70), Some("es")),
                pending(21, 121, Some(70), Some("es"))
            ]
        ]),
        json!(["state", "es", {"media": [121, 302, 51]}]),
        json!(["events", [["deleted", 70, "es", [302]]]]),
        json!(["state", "es", {"media": [121, 120, 51]}]),
    ]);
    assert_eq!(trace[2], json!(true));
    assert_eq!(
        trace[3],
        listed(
            vec![item(2, 302, 1000, false), item(1, 51, 100, false)],
            json!([])
        )
    );
    assert_eq!(
        trace[4],
        listed(
            vec![
                item(3, 121, 0, true),
                item(2, 302, 1000, false),
                item(1, 51, 100, false)
            ],
            json!([])
        )
    );
    assert_eq!(
        trace[5],
        listed(
            vec![
                item(3, 121, 0, true),
                item(4, 120, 0, true),
                item(1, 51, 100, false)
            ],
            json!([])
        )
    );
}

#[test]
fn localized_previews_stay_loading_without_an_answer_and_trust_an_assumed_empty_list() {
    super::require_linked_backend();
    let trace = run(vec![
        json!(["users", [70]]),
        json!(["enqueue", INFO, ["BOT_INVALID"]]),
        json!(["context", "failed", 70, "es", false]),
        json!(["state", "failed", {"more": false, "peer": true}]),
        json!(["hold", INFO, "held", info(&[], &[])]),
        json!(["context", "assumed", 70, "fr", true]),
        json!(["state", "assumed", {"peer": true}]),
        json!(["release", "held"]),
        json!(["state", "assumed", {"more": false}]),
        json!(["context", "unknown", 99, "es", false]),
        json!(["state", "unknown", {"loading": true}]),
        json!(["sent", INFO, 2]),
        json!(["payloads", INFO]),
    ]);
    assert_eq!(trace[1], waiting(false, json!([70, 1070])));
    assert_eq!(
        trace[3],
        json!({"items": [], "total": 0, "more": true, "cached": true, "hasCache": true,
            "loading": false, "languages": [], "peer": [70, 1070]})
    );
    assert_eq!(trace[4], listed(vec![], json!([])));
    assert_eq!(trace[6], waiting(true, Value::Null));
    assert_eq!(trace[7], json!(["sent", 2]));
    assert_eq!(trace[8], json!([info_request("es"), info_request("fr")]));
}

#[test]
fn deleting_previews_updates_the_cache_and_sends_the_same_media_to_the_server() {
    super::require_linked_backend();
    let document = json!({"kind": "document", "id": 6, "reference": [3, 4]});
    let cache = json!([
        cached(photo(5), 50),
        cached(document.clone(), 60),
        cached(json!({"kind": "plain", "id": 7}), 70)
    ]);
    let trace = run(vec![
        json!(["users", [70, 71]]),
        json!(["cache", 70, cache, ["es", "fr"]]),
        json!(["enqueue", DELETE, [words(&[TRUE]), "BOT_INVALID"]]),
        json!(["delete", 70, null, [photo(5), document]]),
        json!(["cached", 70]),
        json!(["delete", 70, "es", [photo(7)]]),
        json!(["cached", 70]),
        json!(["enqueue", DELETE, [words(&[TRUE])]]),
        json!(["deleteLanguage", 70, "es", [photo(8), {"kind": "document", "id": 9}]]),
        json!(["cached", 70]),
        json!(["delete", 99, null, [photo(5)]]),
        json!(["deleteLanguage", 99, "es", [photo(5)]]),
        json!(["enqueue", DELETE, [words(&[TRUE]), words(&[TRUE])]]),
        json!(["delete", 71, null, []]),
        json!(["deleteLanguage", 71, "es", []]),
        json!(["cached", 71]),
        json!(["payloads", DELETE]),
    ]);
    let remaining = json!({"items": [[7, 70]], "languages": ["es", "fr"]});
    assert_eq!(trace[0], json!(true));
    assert_eq!(trace[1], remaining);
    assert_eq!(trace[2], json!(true));
    assert_eq!(trace[3], remaining);
    assert_eq!(trace[4], json!(true));
    assert_eq!(trace[5], json!({"items": [[7, 70]], "languages": ["fr"]}));
    assert_eq!(trace[10], Value::Null);
    let empty = |language: &str| {
        [
            words(&[0x2d0135b3]),
            input_user(71),
            tl_string(language),
            vector(&[]),
        ]
        .concat()
    };
    assert_eq!(
        trace[11],
        json!([
            delete(
                "",
                &[input_photo(5), input_photo(5), input_document(6, &[3, 4])]
            ),
            delete("es", &[input_photo(7), input_photo(7)]),
            delete(
                "es",
                &[input_photo(8), input_photo(8), input_document(9, &[])]
            ),
            empty(""),
            empty("es")
        ])
    );
}
