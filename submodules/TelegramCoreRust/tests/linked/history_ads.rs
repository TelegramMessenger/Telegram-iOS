use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ADS: &str = "messages.getSponsoredMessages";
const SEEN: &str = "messages.viewSponsoredMessage";
const CLICK: &str = "messages.clickSponsoredMessage";
const NEWS: i64 = (2 << 32) | 63;
const SPONSOR: i64 = (2 << 32) | 1;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(data: &[u8]) -> Bytes {
    let mut bytes = vec![u8::try_from(data.len()).unwrap()];
    bytes.extend_from_slice(data);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5_c415, u32::try_from(items.len()).unwrap()]);
    bytes.extend(items.iter().flatten().copied());
    bytes
}

fn plain(id: u8, title: &str) -> Bytes {
    [
        words(&[0x7dbf_8673, 0]),
        blob(&[id]),
        text("https://plain"),
        text(title),
        text("body"),
        text("Open"),
    ]
    .concat()
}

fn rich() -> Bytes {
    [
        words(&[
            0x7dbf_8673,
            (1 << 1) | (1 << 5) | (1 << 7) | (1 << 8) | (1 << 12) | (1 << 13) | (1 << 15),
        ]),
        blob(&[2, 3]),
        text("https://rich"),
        text("Rich"),
        text("deal"),
        vector(&[words(&[0xbd61_0bc9, 0, 2])]),
        words(&[0xb54b_5acf, 3, 5, 9, 0]),
        text("Join"),
        text("Who"),
        text("More"),
        words(&[4, 11]),
    ]
    .concat()
}

fn photo() -> Bytes {
    [
        words(&[0xfb19_7a65, 0]),
        long(500),
        long(600),
        text("ref"),
        words(&[700]),
        vector(&[[words(&[0x75c7_8e60]), text("m"), words(&[320, 240, 1000])].concat()]),
        words(&[2]),
    ]
    .concat()
}

fn pictured(with_media: bool) -> Bytes {
    let media = if with_media {
        [
            words(&[0x7032_2949]),
            text("555"),
            text("Ann"),
            text("Lee"),
            text(""),
            long(0),
        ]
        .concat()
    } else {
        Vec::new()
    };
    [
        words(&[0x7dbf_8673, (1 << 6) | (u32::from(with_media) << 14)]),
        blob(&[if with_media { 4 } else { 5 }]),
        text("https://pic"),
        text("Pic"),
        text("look"),
        photo(),
        media,
        text("See"),
    ]
    .concat()
}

fn answer(interval: Option<u32>, delays: Option<(u32, u32)>, ads: &[Bytes]) -> Bytes {
    let flags = u32::from(interval.is_some()) | if delays.is_some() { 6 } else { 0 };
    let mut bytes = words(&[0x9aa4_ce9f, flags]);
    if let Some(interval) = interval {
        bytes.extend(words(&[interval]));
    }
    if let Some((start, between)) = delays {
        bytes.extend(words(&[start, between]));
    }
    bytes.extend(vector(ads));
    bytes.extend(vector(&[]));
    bytes.extend(vector(&[]));
    bytes
}

fn empty_answer() -> Bytes {
    words(&[0x1839_490f])
}

fn peer(id: i64) -> Bytes {
    let raw = id & 0xffff_ffff;
    [words(&[0x27bc_bbfc]), long(raw), long(raw + 2000)].concat()
}

fn request() -> Bytes {
    [words(&[0x3d6c_e850, 0]), peer(NEWS)].concat()
}

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-history_ads",
        &[json!({"channels": [NEWS], "actions": actions})],
    )
    .pop()
    .unwrap()
}

fn open(name: &str) -> Value {
    json!(["open", name, NEWS, null, false])
}

fn held(name: &str) -> Value {
    json!(["open", name, NEWS, null, true])
}

#[allow(clippy::too_many_arguments)]
fn shown(
    text: &str,
    title: &str,
    color: u32,
    emoji: Value,
    attribute: Value,
    entities: Value,
    media: Value,
) -> Value {
    json!([
        [NEWS, 1, 0],
        i32::MAX - 1,
        4,
        text,
        [SPONSOR, title, color, emoji],
        [SPONSOR, NEWS],
        attribute,
        entities,
        media,
    ])
}

fn shown_plain(id: u8, title: &str) -> Value {
    shown(
        "body",
        title,
        5,
        json!(null),
        json!([
            [id],
            false,
            "https://plain",
            "Open",
            null,
            null,
            false,
            false,
            null,
            null
        ]),
        json!(null),
        json!([]),
    )
}

fn shown_rich() -> Value {
    shown(
        "deal",
        "Rich",
        5,
        json!(9),
        json!([
            [2, 3],
            true,
            "https://rich",
            "Join",
            "Who",
            "More",
            true,
            false,
            4,
            11
        ]),
        json!([[0, 2]]),
        json!([]),
    )
}

fn shown_pictured(with_media: bool) -> Value {
    let media = if with_media {
        json!([["contact", "Ann", "Lee", "555"]])
    } else {
        json!([["image", 500, [[320, 240]]]])
    };
    shown(
        "look",
        "Pic",
        5,
        json!(null),
        json!([
            [if with_media { 4 } else { 5 }],
            false,
            "https://pic",
            "See",
            null,
            null,
            false,
            with_media,
            null,
            null
        ]),
        json!(null),
        media,
    )
}

fn everything() -> Value {
    json!([
        shown_plain(1, "Plain"),
        shown_rich(),
        shown_pictured(true),
        shown_pictured(false),
    ])
}

fn all_ads() -> [Bytes; 4] {
    [plain(1, "Plain"), rich(), pictured(true), pictured(false)]
}

#[test]
fn an_answer_is_shown_as_sponsor_posts_and_a_fresh_cache_replays_them_without_asking() {
    let actual = run(json!([
        [
            "enqueue",
            ADS,
            [answer(Some(7), Some((11, 19)), &all_ads())]
        ],
        open("first"),
        ["awaitStates", "first", 2],
        ["states", "first"],
        held("second"),
        ["awaitStates", "second", 1],
        ["settle"],
        ["states", "second"],
        ["requests", ADS],
    ]));
    assert_eq!(
        actual[0],
        json!([[null, null, null, []], [7, 11, 19, everything()]])
    );
    assert_eq!(actual[1], json!([[7, null, null, everything()]]));
    assert_eq!(actual[2], json!([request()]));
}

#[test]
fn an_empty_answer_leaves_the_cached_ads_on_screen_and_in_the_cache() {
    let actual = run(json!([
        [
            "enqueue",
            ADS,
            [
                answer(Some(7), None, &[plain(1, "Old")]),
                empty_answer(),
                answer(None, None, &[]),
            ]
        ],
        open("first"),
        ["awaitStates", "first", 2],
        open("second"),
        ["awaitRequests", ADS, 2],
        ["settle"],
        ["states", "second"],
        open("third"),
        ["awaitRequests", ADS, 3],
        ["settle"],
        ["states", "third"],
        held("fourth"),
        ["awaitStates", "fourth", 1],
        ["settle"],
        ["states", "fourth"],
    ]));
    let cached = json!([[7, null, null, [shown_plain(1, "Old")]]]);
    assert_eq!(actual[0], cached);
    assert_eq!(actual[1], cached);
    assert_eq!(actual[2], json!([[null, null, null, []]]));
}

#[test]
fn a_removed_ad_leaves_the_state_and_the_cache() {
    let actual = run(json!([
        [
            "enqueue",
            ADS,
            [answer(Some(7), None, &[plain(1, "One"), plain(2, "Two")])]
        ],
        open("first"),
        ["awaitStates", "first", 2],
        ["states", "first"],
        ["remove", "first", [9]],
        ["remove", "first", [1]],
        ["awaitStates", "first", 1],
        ["settle"],
        ["states", "first"],
        held("second"),
        ["awaitStates", "second", 1],
        ["remove", "second", [2]],
        ["settle"],
        ["states", "second"],
        held("third"),
        ["awaitStates", "third", 1],
        ["settle"],
        ["states", "third"],
    ]));
    let two = shown_plain(2, "Two");
    assert_eq!(actual[1], json!([[7, null, null, [two]]]));
    assert_eq!(actual[2], json!([[7, null, null, [two]]]));
    assert_eq!(actual[3], json!([[7, null, null, []]]));
}

#[test]
fn views_and_clicks_are_reported_with_the_ads_id() {
    let done = words(&[0x9972_75b5]);
    let actual = run(json!([
        ["enqueue", SEEN, [done, "FAILED"]],
        ["enqueue", CLICK, [done, done, done, "FAILED"]],
        held("ads"),
        ["seen", "ads", [1, 2]],
        ["awaitRequests", SEEN, 1],
        ["seen", "ads", [3]],
        ["awaitRequests", SEEN, 2],
        ["click", "ads", [1, 2], false, false],
        ["awaitRequests", CLICK, 1],
        ["click", "ads", [1, 2], true, false],
        ["awaitRequests", CLICK, 2],
        ["click", "ads", [1, 2], false, true],
        ["awaitRequests", CLICK, 3],
        ["click", "ads", [1, 2], true, true],
        ["awaitRequests", CLICK, 4],
        ["settle"],
        ["requests", SEEN],
        ["requests", CLICK],
    ]));
    let view = |id: &[u8]| [words(&[0x269e_3643]), blob(id)].concat();
    let click = |flags: u32| [words(&[0x8235_057e, flags]), blob(&[1, 2])].concat();
    assert_eq!(actual[0], json!([view(&[1, 2]), view(&[3])]));
    assert_eq!(actual[1], json!([click(0), click(1), click(2), click(3)]));
}

#[test]
fn ads_for_one_message_name_it_and_are_not_cached() {
    let actual = run(json!([
        ["enqueue", ADS, [answer(None, None, &[plain(1, "Here")])]],
        ["open", "message", NEWS, 98, false],
        ["awaitStates", "message", 1],
        ["settle"],
        ["states", "message"],
        held("channel"),
        ["awaitStates", "channel", 1],
        ["settle"],
        ["states", "channel"],
        ["requests", ADS],
    ]));
    assert_eq!(
        actual[0],
        json!([[null, null, null, [shown_plain(1, "Here")]]])
    );
    assert_eq!(actual[1], json!([[null, null, null, []]]));
    let named = [words(&[0x3d6c_e850, 1]), peer(NEWS), words(&[98])].concat();
    assert_eq!(actual[2], json!([named]));
}

#[test]
fn a_refused_request_or_an_unknown_chat_shows_nothing() {
    let actual = run(json!([
        ["enqueue", ADS, ["CHANNEL_PRIVATE"]],
        open("refused"),
        ["awaitRequests", ADS, 1],
        ["settle"],
        ["states", "refused"],
        ["open", "unknown", NEWS + 1, null, false],
        ["settle"],
        ["states", "unknown"],
        ["requests", ADS],
    ]));
    let nothing = json!([[null, null, null, []]]);
    assert_eq!(actual[0], nothing);
    assert_eq!(actual[1], nothing);
    assert_eq!(actual[2], json!([request()]));
}

fn collectible() -> Bytes {
    [
        words(&[0x7dbf_8673, 1 << 13]),
        blob(&[6]),
        text("https://plain"),
        text("Gift"),
        text("body"),
        words(&[0xb9c0_639a, 0]),
        long(1),
        long(2),
        long(3),
        words(&[4]),
        vector(&[]),
        text("Open"),
    ]
    .concat()
}

#[test]
fn a_held_context_asks_once_when_activated_and_publishes_delays_without_ads() {
    let actual = run(json!([
        ["enqueue", ADS, [answer(None, Some((11, 19)), &[])]],
        held("ads"),
        ["awaitStates", "ads", 1],
        ["settle"],
        ["states", "ads"],
        ["requests", ADS],
        ["activate", "ads"],
        ["activate", "ads"],
        ["awaitStates", "ads", 1],
        ["settle"],
        ["states", "ads"],
        ["requests", ADS],
    ]));
    assert_eq!(actual[0], json!([[null, null, null, []]]));
    assert_eq!(actual[1], json!([]));
    assert_eq!(actual[2], json!([[null, 11, 19, []]]));
    assert_eq!(actual[3], json!([request()]));
}

#[test]
fn a_collectible_colour_leaves_the_sponsor_blue() {
    let actual = run(json!([
        ["enqueue", ADS, [answer(None, None, &[collectible()])]],
        open("ads"),
        ["awaitStates", "ads", 2],
        ["states", "ads"],
    ]));
    assert_eq!(
        actual[0],
        json!([
            [null, null, null, []],
            [null, null, null, [shown_plain(6, "Gift")]],
        ])
    );
}
