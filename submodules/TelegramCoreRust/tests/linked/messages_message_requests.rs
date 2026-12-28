use serde_json::{json, Value};
use std::time::{SystemTime, UNIX_EPOCH};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const ME: i64 = 1000;
const CHANNEL_RAW: i64 = 50;
const CHANNEL: i64 = (2 << 32) | CHANNEL_RAW;

const SUMMARIZE: &str = "messages.summarizeText";
const TOGGLE: &str = "messages.toggleTodoCompleted";
const APPEND: &str = "messages.appendTodoList";
const EXTENDED: &str = "messages.getExtendedMedia";
const DELIVERED: &str = "messages.reportMessagesDelivery";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    vector(&values.iter().map(|x| words(&[*x])).collect::<Vec<_>>())
}

fn peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn peer_channel(raw: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(raw), long(raw + 200)].concat()
}

fn bold(offset: u32, length: u32) -> Bytes {
    words(&[0xbd610bc9, offset, length])
}

fn text(value: &str, entities: &[Bytes]) -> Bytes {
    [words(&[0x751f3146]), string(value), vector(entities)].concat()
}

fn empty_updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1, 0]),
    ]
    .concat()
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_message_requests", inputs)
}

fn finished() -> Value {
    json!([[], "done"])
}

fn failed(error: &str) -> Value {
    json!([[], format!("error {error}")])
}

fn value() -> Value {
    json!([["value"], "done"])
}

#[test]
fn summaries_and_their_translations_are_stored_on_the_message() {
    let summary = text("short", &[bold(0, 5)]);
    let french = text("court", &[]);
    let replaced = text("shorter", &[]);
    let out = run(&[json!({
        "peers": [ANN, BOB],
        "messages": [
            {"id": [ANN, 0, 5], "text": "long story", "forwardedFrom": BOB, "summary": {"from": "en", "translated": {"de": "kurz"}}},
            {"id": [ANN, 0, 6], "text": "other story"}
        ],
        "replies": {SUMMARIZE: [french, summary, replaced, text("neu", &[])]},
        "actions": [
            {"do": "summarize", "message": [ANN, 0, 5], "language": "fr"},
            {"do": "stored", "messages": [[ANN, 0, 5]]},
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "stored", "messages": [[ANN, 0, 5]]},
            {"do": "summarize", "message": [ANN, 0, 6]},
            {"do": "stored", "messages": [[ANN, 0, 6]]},
            {"do": "summarize", "message": [ANN, 0, 6], "language": "de"},
            {"do": "stored", "messages": [[ANN, 0, 6]]}
        ],
        "methods": [SUMMARIZE]
    })]);
    let story = |attribute: Value| json!([["long story", 1, [attribute], [], BOB, ANN]]);
    let other = |attribute: Value| json!([["other story", 1, [attribute], [], null, ANN]]);
    assert_eq!(
        out[0]["trace"],
        json!([
            finished(),
            story(json!([
                "en",
                null,
                [["de", ["kurz", []]], ["fr", ["court", []]]]
            ])),
            finished(),
            story(json!([
                "en",
                ["short", [[0, 5]]],
                [["de", ["kurz", []]], ["fr", ["court", []]]]
            ])),
            finished(),
            other(json!(["", ["shorter", []], []])),
            finished(),
            other(json!(["", ["shorter", []], [["de", ["neu", []]]]]))
        ])
    );
    let request = |flags: u32, id: u32, language: Bytes| {
        [
            words(&[0xabbbd346, flags]),
            peer_user(ANN),
            words(&[id]),
            language,
        ]
        .concat()
    };
    assert_eq!(
        out[0]["requests"][SUMMARIZE],
        json!([
            request(1, 5, string("fr")),
            request(0, 5, Vec::new()),
            request(0, 6, Vec::new()),
            request(1, 6, string("de"))
        ])
    );
}

#[test]
fn summary_refusals_are_classified_and_an_unknown_chat_never_answers() {
    let out = run(&[json!({
        "peers": [ANN],
        "replies": {SUMMARIZE: [
            "FLOOD_WAIT_3",
            "MSG_ID_INVALID",
            "TO_LANG_INVALID",
            "SUMMARY_FLOOD_PREMIUM",
            "INPUT_TEXT_TOO_LONG"
        ]},
        "actions": [
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "summarize", "message": [ANN, 0, 5]},
            {"do": "summarize", "message": [90, 0, 5], "pending": true}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            failed("limitExceeded"),
            failed("invalidMessageId"),
            failed("invalidLanguage"),
            failed("limitExceededPremium"),
            failed("generic"),
            [[], "pending"]
        ])
    );
}

#[test]
fn todo_completions_are_applied_before_the_server_answers() {
    let out = run(&[json!({
        "peers": [ANN, CHANNEL],
        "sendAs": [CHANNEL, BOB],
        "messages": [
            {"id": [ANN, 0, 5], "todo": {"title": "list", "items": [1, 2], "completed": [[1, 100, ANN]]}},
            {"id": [CHANNEL, 0, 6], "todo": {"title": "shared", "items": [1]}},
            {"id": [ANN, 0, 7], "text": "no list", "image": true}
        ],
        "replies": {TOGGLE: [empty_updates(), empty_updates(), "TODO_NOT_MODIFIED", empty_updates()]},
        "actions": [
            {"do": "complete", "message": [ANN, 0, 5], "completed": [2], "incompleted": [1]},
            {"do": "stored", "messages": [[ANN, 0, 5]]},
            {"do": "complete", "message": [CHANNEL, 0, 6], "completed": [1], "incompleted": []},
            {"do": "stored", "messages": [[CHANNEL, 0, 6]]},
            {"do": "complete", "message": [ANN, 0, 7], "completed": [1], "incompleted": []},
            {"do": "stored", "messages": [[ANN, 0, 7]]},
            {"do": "complete", "message": [ANN, 0, 8], "completed": [], "incompleted": [1]},
            {"do": "complete", "message": [90, 0, 5], "completed": [1], "incompleted": []}
        ],
        "methods": [TOGGLE]
    })]);
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64;
    let mut trace = out[0]["trace"].clone();
    for step in [1, 3] {
        let date = &mut trace[step][0][3][0][3][0][1];
        assert!((now - date.as_i64().unwrap()).abs() < 300);
        *date = json!("now");
    }
    assert_eq!(
        trace,
        json!([
            finished(),
            [[
                "",
                0,
                [],
                [[
                    "todo",
                    "list",
                    [[1, "item 1", []], [2, "item 2", []]],
                    [[2, "now", ME]]
                ]],
                null,
                ANN
            ]],
            finished(),
            [[
                "",
                0,
                [],
                [["todo", "shared", [[1, "item 1", []]], [[1, "now", BOB]]]],
                null,
                null
            ]],
            failed("generic"),
            [["no list", 0, [], [], null, ANN]],
            finished(),
            finished()
        ])
    );
    let request = |peer: Bytes, id: u32, completed: &[u32], incompleted: &[u32]| {
        [
            words(&[0xd3e03124]),
            peer,
            words(&[id]),
            ints(completed),
            ints(incompleted),
        ]
        .concat()
    };
    assert_eq!(
        out[0]["requests"][TOGGLE],
        json!([
            request(peer_user(ANN), 5, &[2], &[1]),
            request(peer_channel(CHANNEL_RAW), 6, &[1], &[]),
            request(peer_user(ANN), 7, &[1], &[]),
            request(peer_user(ANN), 8, &[], &[1])
        ])
    );
}

#[test]
fn appended_todo_items_are_stored_and_sent() {
    let out = run(&[json!({
        "peers": [ANN],
        "messages": [
            {"id": [ANN, 0, 5], "todo": {"title": "list", "items": [1]}},
            {"id": [ANN, 0, 7], "text": "no list", "image": true}
        ],
        "replies": {APPEND: [empty_updates(), "TODO_ITEM_DUPLICATE"]},
        "actions": [
            {"do": "append", "message": [ANN, 0, 5], "items": [{"id": 2, "text": "second", "bold": [[0, 3]]}]},
            {"do": "stored", "messages": [[ANN, 0, 5]]},
            {"do": "append", "message": [ANN, 0, 7], "items": []},
            {"do": "stored", "messages": [[ANN, 0, 7]]},
            {"do": "append", "message": [90, 0, 5], "items": []}
        ],
        "methods": [APPEND]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            finished(),
            [[
                "",
                0,
                [],
                [[
                    "todo",
                    "list",
                    [[1, "item 1", []], [2, "second", [[0, 3]]]],
                    []
                ]],
                null,
                ANN
            ]],
            failed("generic"),
            [["no list", 0, [], [], null, ANN]],
            finished()
        ])
    );
    let item = [words(&[0xcba9a52f, 2]), text("second", &[bold(0, 3)])].concat();
    let request = |id: u32, items: &[Bytes]| {
        [
            words(&[0x21a61057]),
            peer_user(ANN),
            words(&[id]),
            vector(items),
        ]
        .concat()
    };
    assert_eq!(
        out[0]["requests"][APPEND],
        json!([request(5, &[item]), request(7, &[])])
    );
}

#[test]
fn extended_media_is_refreshed_once_per_known_chat() {
    let out = run(&[json!({
        "peers": [ANN, BOB],
        "replies": {EXTENDED: [empty_updates(), "PEER_ID_INVALID", empty_updates(), empty_updates()]},
        "actions": [
            {"do": "extended", "messages": [[ANN, 0, 5], [ANN, 0, 6]]},
            {"do": "extended", "messages": [[ANN, 0, 7]]},
            {"do": "extended", "messages": [[90, 0, 5]]},
            {"do": "extended", "messages": []},
            {"do": "extended", "messages": [[ANN, 0, 8], [BOB, 0, 9]]}
        ],
        "methods": [EXTENDED]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([finished(), finished(), finished(), finished(), finished()])
    );
    let request =
        |peer: i64, ids: &[u32]| [words(&[0x84f80814]), peer_user(peer), ints(ids)].concat();
    let mut sent: Vec<Bytes> =
        serde_json::from_value(out[0]["requests"][EXTENDED].clone()).unwrap();
    sent[2..].sort();
    assert_eq!(
        sent,
        vec![
            request(ANN, &[5, 6]),
            request(ANN, &[7]),
            request(ANN, &[8]),
            request(BOB, &[9])
        ]
    );
}

#[test]
fn delivery_reports_complete_without_a_result_once_anything_is_reported() {
    let out = run(&[json!({
        "peers": [ANN, BOB],
        "replies": {DELIVERED: [words(&[0x997275b5]), "PEER_ID_INVALID", words(&[0x997275b5]), words(&[0x997275b5])]},
        "actions": [
            {"do": "delivered", "messages": [[ANN, 0, 5], [ANN, 0, 6]], "push": true},
            {"do": "delivered", "messages": [[ANN, 0, 7]]},
            {"do": "delivered", "messages": [[90, 0, 5]]},
            {"do": "delivered", "messages": []},
            {"do": "delivered", "messages": [[ANN, 0, 8], [BOB, 0, 9]]}
        ],
        "methods": [DELIVERED]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            finished(),
            finished(),
            finished(),
            [[true], "done"],
            finished()
        ])
    );
    let request = |flags: u32, peer: i64, ids: &[u32]| {
        [words(&[0x5a6d7395, flags]), peer_user(peer), ints(ids)].concat()
    };
    let mut sent: Vec<Bytes> =
        serde_json::from_value(out[0]["requests"][DELIVERED].clone()).unwrap();
    sent[2..].sort();
    assert_eq!(
        sent,
        vec![
            request(1, ANN, &[5, 6]),
            request(0, ANN, &[7]),
            request(0, ANN, &[8]),
            request(0, BOB, &[9])
        ]
    );
}

#[test]
fn notification_links_keep_the_newest_two_hundred_fifty_six() {
    let out = run(&[json!({
        "actions": [
            {"do": "recall", "identifiers": ["a"]},
            {"do": "remember", "links": [
                ["a", [ANN, 0, 1]],
                ["b", [ANN, 3, 2]],
                ["", [ANN, 0, 9]],
                ["a", [BOB, 0, 3]]
            ]},
            {"do": "recall", "identifiers": ["a", "b", "", "c"]},
            {"do": "rememberMany", "count": 255},
            {"do": "recall", "identifiers": ["b", "a", "bulk0", "bulk254"]},
            {"do": "remember", "links": [["c", [ANN, 0, 4]]]},
            {"do": "recall", "identifiers": ["a", "bulk0", "c"]}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [null],
            4,
            [[BOB, 0, 3], [ANN, 3, 2], null, null],
            255,
            [null, [BOB, 0, 3], [ANN, 0, 0], [ANN, 0, 254]],
            1,
            [null, [ANN, 0, 0], [ANN, 0, 4]]
        ])
    );
}

#[test]
fn local_widget_posts_become_tagged_messages_one_second_apart() {
    let posts = json!([
        {"html": "<b>hi</b>", "width": 320, "height": 0, "caption": "cap", "photos": [{"png": "png1", "width": 10, "height": 20}]},
        {"html": "<i>x</i>", "width": 300, "height": 200, "caption": "two", "plain": true}
    ]);
    let out = run(&[json!({
        "peers": [ME, ANN],
        "actions": [
            {"do": "widgets", "peer": ME, "posts": posts},
            {"do": "widgets", "peer": ANN, "posts": [{"html": "<i>x</i>", "width": 1, "height": 2, "caption": "", "plain": true}]},
            {"do": "widgets", "peer": 30, "posts": []}
        ]
    })]);
    let first = [
        120, 218, 179, 73, 178, 203, 200, 180, 209, 79, 178, 3, 0, 13, 227, 2, 185,
    ];
    let second = [
        120, 218, 179, 201, 180, 171, 176, 209, 207, 180, 3, 0, 11, 32, 2, 110,
    ];
    let rich = json!(["widget", 320, 0, first, true, true, true, "chat", "public"]);
    let plain = json!(["widget", 300, 200, second, false, false, false, null, null]);
    let small = json!(["widget", 1, 2, second, false, false, false, null, null]);
    let photo = json!(["image", 7, 10, 20, 4, "png1"]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [
                3,
                [
                    true,
                    [
                        [1, 0, "cap", ME, false, 0, 0, ME, ["invert"], rich],
                        [1, 1, "", ME, false, 257, 0, ME, [], photo],
                        [1, 2, "two", ME, false, 0, 0, ME, [], plain]
                    ]
                ]
            ],
            [1, [true, [[1, 0, "", null, false, 0, 0, ME, [], small]]]],
            [0, [false, []]]
        ])
    );
}
