use serde_json::{json, Value};

const PREVIEW: &str = "messages.getWebPagePreview";
const BY_ID: &str = "messages.getMessages";
const CHANNEL_BY_ID: &str = "channels.getMessages";
const SCHEDULED: &str = "messages.getScheduledMessages";
const QUICK: &str = "messages.getQuickReplyMessages";
const POLL: &str = "messages.getPollResults";
const STICKERS: &str = "messages.getStickerSet";
const STORIES: &str = "stories.getStoriesByID";
const CALL: &str = "phone.getGroupCall";
const ME: i64 = 1000;
const USER: i64 = 5;
const OTHER: i64 = 6;
const CHANNEL: i64 = (2_i64 << 32) | 50;
const SCHEDULED_CLOUD: i32 = 3;
const DATE: i64 = 1_700_000_000;
const QUICK_CLOUD: i32 = 5;

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let methods = [
        PREVIEW,
        BY_ID,
        CHANNEL_BY_ID,
        SCHEDULED,
        QUICK,
        POLL,
        STICKERS,
        STORIES,
        CALL,
    ];
    let inputs = [json!({"steps": steps, "replies": replies, "methods": methods})];
    let actual = crate::common::batch("linked-viewing_tracker_media", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    actual["requests"].clone()
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn text(value: &str) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn preview_request(url: &str) -> Vec<u8> {
    [words(&[0x570d6f6f, 0]), text(url)].concat()
}

fn by_id(id: u32) -> Vec<u8> {
    [words(&[0x63c66506]), vector(&[words(&[0xa676a322, id])])].concat()
}

fn web_page(id: i64, url: &str) -> Vec<u8> {
    [
        words(&[0xe89c45b2, 0]),
        long(id),
        text(url),
        text(url),
        words(&[0]),
    ]
    .concat()
}

fn pending_page(id: i64) -> Vec<u8> {
    [words(&[0xb0d13e47, 0]), long(id), words(&[1_700_000_000])].concat()
}

fn api_message(id: u32, peer: Vec<u8>, page: Option<Vec<u8>>) -> Vec<u8> {
    let flags = if page.is_some() { 1 << 9 } else { 0 };
    let mut bytes = [
        words(&[0xf901a47e, flags, 0, id]),
        peer,
        words(&[1_700_000_000]),
        text("m"),
    ]
    .concat();
    if let Some(page) = page {
        bytes.extend(words(&[0xddf10c3b, 0]));
        bytes.extend(page);
    }
    bytes
}

fn peer_user(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn messages(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x1d73e7ea]),
        vector(items),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn preview(page: Option<Vec<u8>>) -> Vec<u8> {
    let media = match page {
        Some(page) => [words(&[0xddf10c3b, 0]), page].concat(),
        None => words(&[0x3ded6320]),
    };
    [words(&[0x8c9a88ac]), media, vector(&[]), vector(&[])].concat()
}

fn updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0,
    ])
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn yes(step: Value) -> (Value, Value) {
    (step, Value::Bool(true))
}

fn peers() -> (Value, Value) {
    done(json!({"op":"peers","users":[ME, USER, OTHER],"channels":[CHANNEL]}))
}

fn seed(messages: Value) -> (Value, Value) {
    done(json!({"op":"seed","messages":messages}))
}

fn with_media(peer: i64, id: i64, media: Value) -> Value {
    json!({"peer":peer,"id":id,"media":[media]})
}

fn pending(local: bool, page: i64, url: &str) -> Value {
    json!({"kind":"pending","local":local,"page":page,"url":url})
}

fn open(name: &str, peer: i64) -> (Value, Value) {
    yes(json!({"op":"open","name":name,"view":"history","peer":peer}))
}

fn close(name: &str) -> (Value, Value) {
    done(json!({"op":"close","name":name}))
}

fn requested(method: &str, count: usize) -> (Value, Value) {
    yes(json!({"op":"await","method":method,"count":count}))
}

fn after(seconds: f64, method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"idle","method":method,"seconds":seconds}),
        json!(count),
    )
}

fn row(peer: i64, id: i64, media: Value) -> (Value, Value) {
    (json!({"op":"row","peer":peer,"id":id,"until":media}), media)
}

fn row_in(namespace: i32, peer: i64, id: i64, media: Value) -> (Value, Value) {
    (
        json!({"op":"row","peer":peer,"namespace":namespace,"id":id,"until":media}),
        media,
    )
}

#[test]
fn a_pending_preview_on_screen_is_refetched_with_its_message_once_for_all_views() {
    let answer = messages(&[api_message(
        1,
        peer_user(USER),
        Some(web_page(11, "https://a.io")),
    )]);
    let requests = run(
        json!({BY_ID: [answer]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                1,
                pending(false, 11, "https://a.io")
            )])),
            open("first", USER),
            open("second", USER),
            requested(BY_ID, 1),
            row(USER, 1, json!([["page", 11, "https://a.io"]])),
            after(0.3, BY_ID, 1),
            after(0.0, PREVIEW, 0),
        ],
    );
    assert_eq!(requests[BY_ID], json!([by_id(1)]));
}

#[test]
fn a_refetched_message_without_a_preview_drops_it() {
    let answer = messages(&[api_message(1, peer_user(USER), None)]);
    run(
        json!({BY_ID: [answer]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                1,
                pending(false, 11, "https://a.io")
            )])),
            open("view", USER),
            requested(BY_ID, 1),
            row(USER, 1, json!([])),
        ],
    );
}

#[test]
fn a_preview_still_pending_is_asked_again_only_after_every_view_left() {
    let answer = messages(&[api_message(1, peer_user(USER), Some(pending_page(11)))]);
    let requests = run(
        json!({BY_ID: [answer]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                1,
                pending(false, 11, "https://a.io")
            )])),
            open("first", USER),
            open("second", USER),
            requested(BY_ID, 1),
            row(USER, 1, json!([["pending", 11, null]])),
            close("first"),
            after(0.3, BY_ID, 1),
            close("second"),
            open("third", USER),
            requested(BY_ID, 2),
        ],
    );
    assert_eq!(requests[BY_ID], json!([by_id(1), by_id(1)]));
}

#[test]
fn a_channel_message_is_refetched_through_the_channel() {
    let requests = run(
        json!({}),
        vec![
            peers(),
            seed(json!([with_media(
                CHANNEL,
                3,
                pending(false, 13, "https://c.io")
            )])),
            open("view", CHANNEL),
            requested(CHANNEL_BY_ID, 1),
            after(0.3, BY_ID, 0),
        ],
    );
    let expected = [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(50),
        long(77),
        vector(&[words(&[0xa676a322, 3])]),
    ]
    .concat();
    assert_eq!(requests[CHANNEL_BY_ID], json!([expected]));
}

#[test]
fn a_preview_composed_locally_is_requested_by_its_link_and_replaced() {
    let answer = preview(Some(web_page(90, "https://b.io")));
    let requests = run(
        json!({PREVIEW: [answer]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                2,
                pending(true, 12, "https://b.io")
            )])),
            open("view", USER),
            requested(PREVIEW, 1),
            row(USER, 2, json!([["page", 90, "https://b.io"]])),
            after(0.0, BY_ID, 0),
        ],
    );
    assert_eq!(requests[PREVIEW], json!([preview_request("https://b.io")]));
}

#[test]
fn a_local_preview_without_a_result_stays_pending() {
    run(
        json!({PREVIEW: [preview(None)]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                2,
                pending(true, 12, "https://b.io")
            )])),
            open("view", USER),
            requested(PREVIEW, 1),
            after(0.5, PREVIEW, 1),
            row(USER, 2, json!([["pending", 12, "https://b.io"]])),
        ],
    );
}

fn scheduled_hash(rows: &[(u64, i64)]) -> i64 {
    let mut acc: u64 = 0;
    for (id, date) in rows {
        for value in [*id, 0, *date as u64] {
            acc ^= acc >> 21;
            acc ^= acc << 35;
            acc ^= acc >> 4;
            acc = acc.wrapping_add(value);
        }
    }
    acc as i64
}

#[test]
fn scheduled_and_quick_reply_views_refetch_only_locally_composed_previews() {
    let quick_hash = scheduled_hash(&[(7, DATE + 1), (6, DATE)]);
    let requests = run(
        json!({}),
        vec![
            peers(),
            seed(json!([
                {"peer":USER,"namespace":SCHEDULED_CLOUD,"id":4,
                    "media":[pending(false, 14, "https://s.io")]},
                {"peer":USER,"namespace":SCHEDULED_CLOUD,"id":5,
                    "media":[pending(true, 15, "https://t.io")]},
                {"peer":ME,"namespace":QUICK_CLOUD,"id":6,"thread":9,"date":DATE,
                    "media":[pending(false, 16, "https://q.io")]},
                {"peer":ME,"namespace":QUICK_CLOUD,"id":7,"thread":9,"date":DATE + 1,
                    "media":[pending(true, 17, "https://r.io")]}
            ])),
            yes(json!({"op":"open","name":"scheduled","view":"scheduled","peer":USER})),
            requested(PREVIEW, 1),
            yes(json!({"op":"open","name":"quick","view":"quick","shortcut":9})),
            requested(PREVIEW, 2),
            after(0.5, SCHEDULED, 0),
            after(0.0, QUICK, 1),
            after(0.0, BY_ID, 0),
            row_in(
                SCHEDULED_CLOUD,
                USER,
                4,
                json!([["pending", 14, "https://s.io"]]),
            ),
            close("scheduled"),
            close("quick"),
        ],
    );
    assert_eq!(
        requests[PREVIEW],
        json!([
            preview_request("https://t.io"),
            preview_request("https://r.io")
        ])
    );
    let validation = [words(&[0x94a495c3, 0, 9]), long(quick_hash)].concat();
    assert_eq!(requests[QUICK], json!([validation]));
}

fn poll_request(id: u32, hash: i64) -> Vec<u8> {
    [
        words(&[0xeda3e33b]),
        input_user(USER),
        words(&[id]),
        long(hash),
    ]
    .concat()
}

#[test]
fn only_an_open_cloud_poll_on_screen_has_its_results_requested() {
    let requests = run(
        json!({POLL: [updates(), updates()]}),
        vec![
            peers(),
            seed(json!([
                with_media(USER, 1, json!({"kind":"poll","poll":31,"hash":4242})),
                with_media(USER, 2, json!({"kind":"poll","poll":32,"closed":true})),
                with_media(USER, 3, json!({"kind":"poll","poll":33,"local":true}))
            ])),
            open("view", USER),
            requested(POLL, 1),
            after(1.5, POLL, 1),
            close("view"),
            after(0.3, POLL, 1),
        ],
    );
    assert_eq!(requests[POLL], json!([poll_request(1, 4242)]));
}

#[test]
fn a_timed_poll_long_since_posted_is_not_polled_quickly_yet() {
    run(
        json!({POLL: [updates(), updates(), updates()]}),
        vec![
            peers(),
            seed(json!([{"peer":USER,"id":1,"age":1000,
                "media":[{"kind":"poll","poll":31,"timeout":3600}]}])),
            open("view", USER),
            requested(POLL, 1),
            after(2.0, POLL, 1),
        ],
    );
}

#[test]
fn a_forwarded_timed_poll_is_measured_from_the_original_date() {
    run(
        json!({POLL: [updates(), updates(), updates()]}),
        vec![
            peers(),
            seed(json!([{"peer":USER,"id":1,"age":0,"forwardedAge":5000,
                "media":[{"kind":"poll","poll":31,"timeout":3600}]}])),
            open("view", USER),
            requested(POLL, 1),
            after(2.0, POLL, 1),
        ],
    );
}

#[test]
fn a_freshly_posted_timed_poll_is_requested_every_half_second_an_hour_before_its_deadline() {
    let requests = run(
        json!({POLL: [updates(), "POLL_ERROR", updates(), updates(), updates(), updates()]}),
        vec![
            peers(),
            seed(json!([{"peer":USER,"id":1,"age":0,
                "media":[{"kind":"poll","poll":31,"timeout":3600,"hash":1}]}])),
            open("view", USER),
            requested(POLL, 4),
            close("view"),
        ],
    );
    assert_eq!(requests[POLL][0], json!(poll_request(1, 1)));
}

fn sticker_set(document: i64, size: i64) -> Vec<u8> {
    let attributes = vector(&[
        [
            words(&[0x6319d612, 0]),
            text("s"),
            words(&[0x9de7a269]),
            long(70),
            long(71),
        ]
        .concat(),
        [words(&[0x15590068]), text("a.tgs")].concat(),
    ]);
    let file = |id: i64| {
        [
            words(&[0x8fd4c4d8, 0]),
            long(id),
            long(1),
            text(""),
            words(&[1_700_000_000]),
            text("application/x-tgsticker"),
            long(size),
            words(&[2]),
            attributes.clone(),
        ]
        .concat()
    };
    let set = [
        words(&[0x2dd14edc, 0]),
        long(70),
        long(71),
        text("t"),
        text("n"),
        words(&[2, 0]),
    ]
    .concat();
    [
        words(&[0x6e153f16]),
        set,
        vector(&[]),
        vector(&[]),
        vector(&[file(document), file(999)]),
    ]
    .concat()
}

#[test]
fn animated_stickers_on_screen_are_refreshed_from_their_set_once() {
    let ids = || json!([{"peer":USER,"id":1}, {"peer":USER,"id":2}, {"peer":USER,"id":3}]);
    let requests = run(
        json!({STICKERS: [sticker_set(501, 9)]}),
        vec![
            peers(),
            seed(json!([
                with_media(USER, 1, json!({"kind":"sticker","file":501,"set":70})),
                with_media(USER, 2, json!({"kind":"sticker","file":502,"named":true})),
                {"peer":USER,"id":3},
                with_media(USER, 4, json!({"kind":"sticker","file":504,"named":true}))
            ])),
            done(json!({"op":"stickers","ids":ids()})),
            requested(STICKERS, 1),
            row(USER, 1, json!([["file", 501, 9]])),
            row(USER, 2, json!([["file", 502, 1]])),
            done(json!({"op":"stickers","ids":ids()})),
            done(json!({"op":"stickers","ids":[{"peer":USER,"id":4}]})),
            after(0.5, STICKERS, 1),
        ],
    );
    let expected = [
        words(&[0xc8a0ec74, 0x9de7a269]),
        long(70),
        long(71),
        words(&[0]),
    ]
    .concat();
    assert_eq!(requests[STICKERS], json!([expected]));
}

#[test]
fn a_sticker_set_that_fails_leaves_the_stored_files() {
    run(
        json!({STICKERS: ["STICKERSET_INVALID"]}),
        vec![
            peers(),
            seed(json!([with_media(
                USER,
                1,
                json!({"kind":"sticker","file":501,"set":70})
            )])),
            done(json!({"op":"stickers","ids":[{"peer":USER,"id":1}]})),
            requested(STICKERS, 1),
            after(0.5, STICKERS, 1),
            row(USER, 1, json!([["file", 501, 1]])),
        ],
    );
}

#[test]
fn stories_shown_by_messages_are_requested_together_at_most_once_a_minute() {
    let ids = || {
        json!([
            {"peer":USER,"id":1},
            {"peer":USER,"id":2},
            {"peer":USER,"id":3},
            {"peer":USER,"id":4}
        ])
    };
    let requests = run(
        json!({}),
        vec![
            peers(),
            seed(json!([
                with_media(USER, 1, json!({"kind":"story","peer":OTHER,"story":7})),
                {"peer":USER,"id":2,"replyStory":{"peer":OTHER,"story":8}},
                with_media(USER, 3, json!({"kind":"storyPage","page":19,"peer":OTHER,"story":9})),
                {"peer":USER,"id":4}
            ])),
            done(json!({"op":"stories","ids":ids()})),
            requested(STORIES, 1),
            done(json!({"op":"stories","ids":ids()})),
            done(json!({"op":"stories","ids":[{"peer":USER,"id":4}]})),
            after(0.5, STORIES, 1),
        ],
    );
    let body: Vec<u8> = serde_json::from_value(requests[STORIES][0].clone()).unwrap();
    let head = [
        words(&[0x5774ca74]),
        input_user(OTHER),
        words(&[0x1cb5c415, 3]),
    ]
    .concat();
    assert_eq!(body[..head.len()], head);
    let mut stories: Vec<u32> = body[head.len()..]
        .chunks(4)
        .map(|x| u32::from_le_bytes(x.try_into().unwrap()))
        .collect();
    stories.sort();
    assert_eq!(stories, vec![7, 8, 9]);
}

#[test]
fn a_private_conference_call_message_takes_the_finished_duration() {
    let answer = [
        words(&[0x9e727aad, 0x7780bcb4]),
        long(80),
        long(81),
        words(&[33]),
        vector(&[]),
        text(""),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let ids = || json!([{"peer":USER,"id":4}, {"peer":USER,"id":5}]);
    let requests = run(
        json!({CALL: [answer]}),
        vec![
            peers(),
            seed(json!([
                with_media(USER, 4, json!({"kind":"conference","call":80})),
                {"peer":USER,"id":5},
                with_media(CHANNEL, 6, json!({"kind":"conference","call":82,"duration":12}))
            ])),
            done(json!({"op":"calls","ids":ids()})),
            requested(CALL, 1),
            row(USER, 4, json!([["conference", 80, 33]])),
            done(json!({"op":"calls","ids":ids()})),
            done(json!({"op":"calls","ids":[{"peer":CHANNEL,"id":6}]})),
            row(CHANNEL, 6, json!([["conference", 82, null]])),
            after(0.3, CALL, 1),
        ],
    );
    assert_eq!(
        requests[CALL],
        json!([words(&[0x041845db, 0x8c10603f, 4, 4])])
    );
}
