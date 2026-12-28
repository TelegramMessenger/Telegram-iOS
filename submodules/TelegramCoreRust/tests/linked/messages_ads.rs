use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ROOM: i64 = (2 << 32) | 40;
const NEWS: i64 = (2 << 32) | 50;

const GET: &str = "messages.getSponsoredMessages";
const VIEW: &str = "messages.viewSponsoredMessage";
const CLICK: &str = "messages.clickSponsoredMessage";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn blob(s: &[u8]) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(s: &str) -> Bytes {
    blob(s.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn plain_ad() -> Bytes {
    [
        words(&[0x7dbf8673, 0]),
        blob(&[1]),
        text("https://plain"),
        text("Plain"),
        text("body"),
        text("Open"),
    ]
    .concat()
}

fn rich_ad() -> Bytes {
    [
        words(&[
            0x7dbf8673,
            (1 << 1) | (1 << 5) | (1 << 7) | (1 << 8) | (1 << 12) | (1 << 15),
        ]),
        blob(&[2, 3]),
        text("https://rich"),
        text("Rich"),
        text("deal"),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
        text("Join"),
        text("Who"),
        text("More"),
        words(&[4, 11]),
    ]
    .concat()
}

fn answer(flags: u32, values: &[u32], ads: &[Bytes]) -> Bytes {
    [
        words(&[0x9aa4ce9f, flags]),
        words(values),
        vector(ads),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn full_answer() -> Bytes {
    answer(1 | 2 | 4, &[4, 10, 20], &[rich_ad(), plain_ad()])
}

fn empty_answer() -> Bytes {
    words(&[0x1839490f])
}

fn ad(title: &str, body: &str, details: Value, entities: Value) -> Value {
    let mut value = json!({
        "id": [ROOM, 1, 0],
        "author": [(2i64 << 32) | 1, title],
        "text": body,
        "timestamp": 2147483646,
        "ad": details
    });
    if !entities.is_null() {
        value["entities"] = entities;
    }
    value
}

fn plain_value() -> Value {
    ad(
        "Plain",
        "body",
        json!([
            [1],
            false,
            "https://plain",
            "Open",
            null,
            null,
            false,
            null,
            null
        ]),
        Value::Null,
    )
}

fn rich_value() -> Value {
    ad(
        "Rich",
        "deal",
        json!([
            [2, 3],
            true,
            "https://rich",
            "Join",
            "Who",
            "More",
            true,
            4,
            11
        ]),
        json!([[0, 2]]),
    )
}

fn input_channel() -> Bytes {
    [
        words(&[0x27bcbbfc]),
        40i64.to_le_bytes().to_vec(),
        240i64.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn get(message: Option<i32>) -> Bytes {
    let mut data = words(&[0x3d6ce850, message.map_or(0, |_| 1)]);
    data.extend(input_channel());
    if let Some(id) = message {
        data.extend(id.to_le_bytes());
    }
    data
}

fn open(name: &str, peer: i64, manual: bool) -> Value {
    json!({"do": "open", "context": name, "peer": peer, "manual": manual})
}

fn emissions(name: &str, count: i32) -> Value {
    json!({"do": "emissions", "context": name, "count": count})
}

fn requests(method: &str, count: i32) -> Value {
    json!({"do": "requests", "method": method, "count": count})
}

fn settle() -> Value {
    json!({"do": "settle"})
}

fn on(name: &str, action: &str, ad: &[u8]) -> Value {
    json!({"do": action, "context": name, "ad": ad})
}

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_ads", &inputs)
}

fn case(seeds: Value, actions: Vec<Value>, replies: Value) -> Value {
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    json!({
        "peers": [ROOM, NEWS], "seeds": seeds, "actions": actions, "replies": replies,
        "methods": methods
    })
}

fn state(interval: Value, ads: &[Value], start: Value, between: Value) -> Value {
    json!([interval, ads, start, between])
}

fn blank() -> Value {
    state(Value::Null, &[], Value::Null, Value::Null)
}

fn fetched() -> Value {
    state(
        json!(4),
        &[rich_value(), plain_value()],
        json!(10),
        json!(20),
    )
}

fn cached(ads: &[Value]) -> Value {
    state(json!(4), ads, Value::Null, Value::Null)
}

#[test]
fn fetched_ads_are_published_and_cached_without_their_delays() {
    let output = run(vec![case(
        json!([]),
        vec![
            open("first", ROOM, false),
            emissions("first", 2),
            json!({"do": "activate", "context": "first"}),
            settle(),
            open("again", ROOM, true),
            emissions("again", 1),
            settle(),
        ],
        json!({GET: [full_answer()]}),
    )]);
    assert_eq!(
        output,
        vec![json!({
            "states": {
                "first": [blank(), fetched()],
                "again": [cached(&[rich_value(), plain_value()])]
            },
            "requests": {GET: [get(None)]}
        })]
    );
}

#[test]
fn an_empty_or_failed_answer_leaves_the_cached_ads_published() {
    let output = run(vec![case(
        json!([]),
        vec![
            open("first", ROOM, false),
            emissions("first", 2),
            open("empty", ROOM, false),
            requests(GET, 2),
            settle(),
            open("failed", ROOM, false),
            requests(GET, 3),
            settle(),
        ],
        json!({GET: [full_answer(), empty_answer(), "CHANNEL_PRIVATE"]}),
    )]);
    let stale = cached(&[rich_value(), plain_value()]);
    assert_eq!(
        output,
        vec![json!({
            "states": {"first": [blank(), fetched()], "empty": [stale], "failed": [stale]},
            "requests": {GET: [get(None), get(None), get(None)]}
        })]
    );
}

#[test]
fn a_cache_older_than_five_minutes_is_ignored() {
    let seeded = |timestamp: i32| {
        case(
            json!([{"peer": ROOM, "timestamp": timestamp, "interval": 7}]),
            vec![open("a", ROOM, true), emissions("a", 1), settle()],
            json!({GET: []}),
        )
    };
    let unknown = case(
        json!([]),
        vec![open("a", 99, false), emissions("a", 1), settle()],
        json!({GET: []}),
    );
    let output = run(vec![seeded(0), seeded(2147483647), unknown]);
    let only = |value: Value| json!({"states": {"a": [value]}, "requests": {GET: []}});
    assert_eq!(
        output,
        vec![
            only(blank()),
            only(state(json!(7), &[], Value::Null, Value::Null)),
            only(blank())
        ]
    );
}

#[test]
fn ads_for_one_message_skip_the_cache_and_stay_silent_when_empty() {
    let bound =
        |name: &str| json!({"do": "open", "context": name, "peer": ROOM, "message": [ROOM, 0, 5]});
    let output = run(vec![case(
        json!([]),
        vec![
            bound("empty"),
            requests(GET, 1),
            settle(),
            bound("filled"),
            emissions("filled", 1),
            open("channel", ROOM, true),
            emissions("channel", 1),
            settle(),
        ],
        json!({GET: [empty_answer(), answer(0, &[], &[plain_ad()])]}),
    )]);
    assert_eq!(
        output,
        vec![json!({
            "states": {
                "empty": [],
                "filled": [state(Value::Null, &[plain_value()], Value::Null, Value::Null)],
                "channel": [blank()]
            },
            "requests": {GET: [get(Some(5)), get(Some(5))]}
        })]
    );
}

#[test]
fn removing_an_ad_updates_the_cache_but_not_ads_published_from_it() {
    let output = run(vec![case(
        json!([]),
        vec![
            open("first", ROOM, false),
            emissions("first", 2),
            on("first", "remove", &[2, 3]),
            emissions("first", 3),
            on("first", "remove", &[9]),
            settle(),
            open("cached", ROOM, true),
            emissions("cached", 1),
            on("cached", "remove", &[1]),
            settle(),
            open("after", ROOM, true),
            emissions("after", 1),
            open("uncached", NEWS, true),
            emissions("uncached", 1),
            on("uncached", "remove", &[1]),
            settle(),
            json!({"do": "activate", "context": "cached"}),
            emissions("cached", 2),
            settle(),
        ],
        json!({GET: [full_answer(), answer(1, &[3], &[plain_ad()])]}),
    )]);
    assert_eq!(
        output,
        vec![json!({
            "states": {
                "first": [
                    blank(),
                    fetched(),
                    state(json!(4), &[plain_value()], json!(10), json!(20))
                ],
                "cached": [
                    cached(&[plain_value()]),
                    state(json!(3), &[plain_value()], Value::Null, Value::Null)
                ],
                "after": [cached(&[])],
                "uncached": [blank()]
            },
            "requests": {GET: [get(None), get(None)]}
        })]
    );
}

#[test]
fn views_and_clicks_send_the_ad_identifier_and_ignore_errors() {
    let click = |who: &str, action: &str, media: bool, fullscreen: bool| json!({"do": action, "context": who, "ad": [7], "media": media, "fullscreen": fullscreen});
    let output = run(vec![case(
        json!([]),
        vec![
            open("a", ROOM, true),
            on("a", "seen", &[5, 6]),
            requests(VIEW, 1),
            settle(),
            on("a", "seen", &[5, 6]),
            requests(VIEW, 2),
            on("", "engineSeen", &[8]),
            requests(VIEW, 3),
            click("a", "click", false, false),
            requests(CLICK, 1),
            click("a", "click", true, false),
            requests(CLICK, 2),
            click("", "engineClick", false, true),
            requests(CLICK, 3),
            click("", "engineClick", true, true),
            requests(CLICK, 4),
            settle(),
        ],
        json!({
            VIEW: [words(&[0x997275b5]), "AD_EXPIRED", "AD_EXPIRED"],
            CLICK: ["AD_EXPIRED", words(&[0x997275b5]), "AD_EXPIRED", words(&[0xbc799737])]
        }),
    )]);
    let view = |ad: &[u8]| [words(&[0x269e3643]), blob(ad)].concat();
    let clicked = |flags: u32| [words(&[0x8235057e, flags]), blob(&[7])].concat();
    assert_eq!(
        output,
        vec![json!({
            "states": {"a": [blank()]},
            "requests": {
                VIEW: [view(&[5, 6]), view(&[5, 6]), view(&[8])],
                CLICK: [clicked(0), clicked(1), clicked(2), clicked(3)]
            }
        })]
    );
}

#[test]
fn an_answer_with_only_delays_and_no_ads_is_still_published() {
    let delayed = |flags: u32, value: u32| {
        case(
            json!([]),
            vec![open("a", ROOM, false), emissions("a", 2), settle()],
            json!({GET: [answer(flags, &[value], &[])]}),
        )
    };
    let output = run(vec![delayed(2, 10), delayed(4, 20)]);
    let published = |start: Value, between: Value| {
        json!({
            "states": {"a": [blank(), state(Value::Null, &[], start, between)]},
            "requests": {GET: [get(None)]}
        })
    };
    assert_eq!(
        output,
        vec![
            published(json!(10), Value::Null),
            published(Value::Null, json!(20))
        ]
    );
}
