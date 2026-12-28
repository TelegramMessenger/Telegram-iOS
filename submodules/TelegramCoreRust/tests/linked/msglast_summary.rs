use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const UNKNOWN: i64 = 99;
const SUMMARIZE: &str = "messages.summarizeText";
const EXTENDED: &str = "messages.getExtendedMedia";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn bold(offset: u32, length: u32) -> Bytes {
    words(&[0xbd610bc9, offset, length])
}

fn italic(offset: u32, length: u32) -> Bytes {
    words(&[0x826f8b60, offset, length])
}

fn text(value: &str, entities: &[Bytes]) -> Bytes {
    [words(&[0x751f3146]), string(value), vector(entities)].concat()
}

fn request(peer_id: i64, message: u32, language: Option<&str>) -> Bytes {
    [
        words(&[0xabbbd346, u32::from(language.is_some())]),
        peer(peer_id),
        words(&[message]),
        language.map(string).unwrap_or_default(),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-msglast_summary", &[input]).remove(0)
}

#[test]
fn summaries_and_translations_accumulate_on_the_stored_message() {
    let summarize = |message: u32, language: Value| json!({"do": "summarize", "message": [ANN, message], "lang": language});
    let observed = run(json!({
        "users": [ANN],
        "messages": [
            {"id": [ANN, 1], "text": "long story", "silent": true},
            {"id": [ANN, 2], "text": "old", "summary": ["en", "before", "it", "prima"]},
        ],
        "replies": {SUMMARIZE: [
            text("short", &[bold(0, 5)]),
            text("kurz", &[italic(1, 2)]),
            text("shorter", &[]),
            text("court", &[]),
            text("again", &[]),
            text("nobody", &[]),
        ]},
        "methods": [SUMMARIZE],
        "actions": [
            summarize(1, json!(null)),
            summarize(1, json!("de")),
            summarize(1, json!(null)),
            summarize(1, json!("fr")),
            summarize(2, json!("it")),
            summarize(3, json!(null)),
        ],
    }));
    let short = json!(["short", [[0, 5, "Bold"]]]);
    let german = json!(["de", ["kurz", [[1, 3, "Italic"]]]]);
    let shorter = json!(["shorter", []]);
    let shown = |attributes: Value| json!(["long story", null, 100, true, attributes]);
    let muted = "NotificationInfoMessageAttribute";
    assert_eq!(
        observed["trace"],
        json!([
            ["completed", shown(json!([muted, ["", short, []]]))],
            ["completed", shown(json!([muted, ["", short, [german]]]))],
            ["completed", shown(json!([muted, ["", shorter, [german]]]))],
            [
                "completed",
                shown(json!([
                    muted,
                    ["", shorter, [german, ["fr", ["court", []]]]]
                ]))
            ],
            [
                "completed",
                [
                    "old",
                    null,
                    100,
                    true,
                    [["en", ["before", []], [["it", ["again", []]]]]]
                ]
            ],
            ["completed", null],
        ])
    );
    assert_eq!(
        observed["requests"][SUMMARIZE],
        json!([
            request(ANN, 1, None),
            request(ANN, 1, Some("de")),
            request(ANN, 1, None),
            request(ANN, 1, Some("fr")),
            request(ANN, 2, Some("it")),
            request(ANN, 3, None),
        ])
    );
}

#[test]
fn summary_refusals_map_to_distinct_errors_and_an_unknown_peer_never_finishes() {
    let summarize = json!({"do": "summarize", "message": [ANN, 1], "lang": "xx"});
    let observed = run(json!({
        "users": [ANN],
        "messages": [{"id": [ANN, 1], "text": "body"}],
        "replies": {SUMMARIZE: [
            "FLOOD_WAIT_30",
            "MSG_ID_INVALID",
            "TO_LANG_INVALID",
            "SUMMARY_FLOOD_PREMIUM",
            "INTERNAL",
        ]},
        "methods": [SUMMARIZE],
        "actions": [
            summarize,
            summarize,
            summarize,
            summarize,
            summarize,
            {"do": "summarize", "message": [UNKNOWN, 1], "lang": null, "pending": true},
        ],
    }));
    let untouched = json!(["body", null, 100, true, []]);
    assert_eq!(
        observed["trace"],
        json!([
            ["limitExceeded", untouched],
            ["invalidMessageId", untouched],
            ["invalidLanguage", untouched],
            ["limitExceededPremium", untouched],
            ["generic", untouched],
            ["pending", null],
        ])
    );
    assert_eq!(
        observed["requests"][SUMMARIZE],
        json!(vec![request(ANN, 1, Some("xx")); 5])
    );
}

#[test]
fn extended_media_is_requested_per_known_peer_and_returned_updates_are_applied() {
    let renamed = [
        words(&[0xa7848924]),
        long(ANN),
        string("Ann"),
        string(""),
        vector(&[[words(&[0xb4073647, 1 << 1]), string("ann_media")].concat()]),
    ]
    .concat();
    let updates = [
        words(&[0x74ae4240]),
        vector(&[renamed]),
        vector(&[]),
        vector(&[]),
        words(&[1001, 0]),
    ]
    .concat();
    let call = |peer_id: i64, ids: &[u32]| {
        let ids = ids.iter().map(|id| words(&[*id])).collect::<Vec<_>>();
        [words(&[0x84f80814]), peer(peer_id), vector(&ids)].concat()
    };
    let observed = run(json!({
        "users": [ANN, BOB],
        "updating": true,
        "replies": {"updates.getDifference": [words(&[0x5d75a138, 1, 0])]},
        "routes": {EXTENDED: [
            [peer(ANN), updates],
            [peer(BOB), "PEER_ID_INVALID"],
        ]},
        "methods": [EXTENDED],
        "actions": [
            {"do": "extended", "messages": []},
            {"do": "extended", "messages": [[UNKNOWN, 3]]},
            {"do": "extended", "messages": [[ANN, 7], [BOB, 8], [ANN, 9], [UNKNOWN, 1]]},
            {"do": "awaitUsernames", "peer": ANN},
        ],
    }));
    assert_eq!(
        observed["trace"],
        json!(["completed", "completed", "completed", ["ann_media"],])
    );
    let mut requests: Vec<Bytes> =
        serde_json::from_value(observed["requests"][EXTENDED].clone()).unwrap();
    requests.sort();
    assert_eq!(requests, vec![call(ANN, &[7, 9]), call(BOB, &[8])]);
}

#[test]
fn time_zone_lists_compare_every_item_field_and_the_hash() {
    let base = || json!([[["Asia/Dubai", "Dubai", 14400], ["UTC", "Zero", 0]], 7]);
    let other = |items: Value, hash: i32| json!([items, hash]);
    let observed = {
        super::require_linked_backend();
        crate::common::batch(
            "linked-msglast_summary",
            &[json!({"zones": [
                [base(), base()],
                [base(), other(json!([["Asia/Dubai", "Dubai", 14400], ["UTC", "Zero", 0]]), 8)],
                [base(), other(json!([["Asia/Dubai", "Dubai", 14400]]), 7)],
                [base(), other(json!([["Asia/Muscat", "Dubai", 14400], ["UTC", "Zero", 0]]), 7)],
                [base(), other(json!([["Asia/Dubai", "Muscat", 14400], ["UTC", "Zero", 0]]), 7)],
                [base(), other(json!([["Asia/Dubai", "Dubai", 14400], ["UTC", "Zero", 60]]), 7)],
                [other(json!([]), 0), other(json!([]), 0)],
            ]})],
        )
        .remove(0)
    };
    assert_eq!(
        observed,
        json!([
            [true, true, true],
            [false, true, true],
            [false, true, true],
            [false, true, true],
            [false, true, true],
            [false, true, true],
            [true, true, true],
        ])
    );
}
