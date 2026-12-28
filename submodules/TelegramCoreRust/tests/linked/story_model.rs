use crate::common::batch;
use serde_json::{json, Value};

const STORED_ITEM: u32 = 2_679_609_736;
const ITEM: u32 = 2_797_211_233;
const PLACEHOLDER: u32 = 760_939_481;
const PEER_STATE: u32 = 2_786_941_022;
const SUBSCRIPTIONS_STATE: u32 = 2_495_918_781;
const CONFIGURATION_STATE: u32 = 3_082_361_582;
const STEALTH_MODE_STATE: u32 = 2_263_739_741;
const PRIVACY: u32 = 361_551_060;
const VIEWS: u32 = 1_303_669_426;
const UNSUPPORTED_MEDIA: u32 = 1_232_696_171;

fn field(key: &str, kind: u8, payload: &[u8]) -> Vec<u8> {
    let mut bytes = vec![u8::try_from(key.len()).unwrap()];
    bytes.extend_from_slice(key.as_bytes());
    bytes.push(kind);
    bytes.extend_from_slice(payload);
    bytes
}

fn length(count: usize) -> [u8; 4] {
    u32::try_from(count).unwrap().to_le_bytes()
}

fn int(key: &str, number: i32) -> Vec<u8> {
    field(key, 0, &number.to_le_bytes())
}

fn wide(key: &str, number: i64) -> Vec<u8> {
    field(key, 1, &number.to_le_bytes())
}

fn flag(key: &str, set: bool) -> Vec<u8> {
    field(key, 2, &[u8::from(set)])
}

fn string(key: &str, text: &str) -> Vec<u8> {
    field(key, 4, &[&length(text.len()), text.as_bytes()].concat())
}

fn object(key: &str, hash: u32, fields: &[Vec<u8>]) -> Vec<u8> {
    let data = fields.concat();
    field(
        key,
        5,
        &[&hash.to_le_bytes()[..], &length(data.len()), &data].concat(),
    )
}

fn longs(key: &str, numbers: &[i64]) -> Vec<u8> {
    let mut payload = length(numbers.len()).to_vec();
    payload.extend(numbers.iter().flat_map(|number| number.to_le_bytes()));
    field(key, 7, &payload)
}

fn empty_list(key: &str) -> Vec<u8> {
    field(key, 6, &length(0))
}

fn data(key: &str, bytes: &[u8]) -> Vec<u8> {
    field(key, 10, &[&length(bytes.len()), bytes].concat())
}

fn blobs(key: &str, values: &[Vec<u8>]) -> Vec<u8> {
    let mut payload = length(values.len()).to_vec();
    for value in values {
        payload.extend_from_slice(&length(value.len()));
        payload.extend_from_slice(value);
    }
    field(key, 13, &payload)
}

fn unsupported_media() -> Vec<u8> {
    object("_", UNSUPPORTED_MEDIA, &[])
}

fn stored_item(extra: &[Vec<u8>]) -> Vec<u8> {
    let mut fields = vec![
        int("id", 21),
        int("timestamp", 22),
        int("expirationTimestamp", 23),
        string("text", "old"),
        empty_list("entities"),
    ];
    fields.extend_from_slice(extra);
    object("_", STORED_ITEM, &[int("d", 0), object("i", ITEM, &fields)])
}

fn sparse(alternative: &[&str]) -> Value {
    json!({
        "summary": [21, 22, 23, false, false],
        "item": {
            "id": 21, "date": 22, "expires": 23, "text": "old", "media": null,
            "alternative": alternative, "areas": 0, "entities": 0, "views": null, "privacy": null,
            "flags": [false, false, false, false, false, false, false, false, false],
            "reaction": null, "forward": null, "music": null, "author": null, "folders": null
        }
    })
}

fn forward(discriminator: i32, extra: &[Vec<u8>]) -> Vec<u8> {
    let mut fields = vec![int("discriminator", discriminator)];
    fields.extend_from_slice(extra);
    object("forwardInfo", 1, &fields)
}

fn decode(kind: &str, bytes: &[u8]) -> Value {
    json!(["decode", kind, bytes])
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-story_model", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn legacy_story_records_fill_defaults_and_accept_the_single_alternative_media_key() {
    let legacy = data("alternativeMedia", &unsupported_media());
    let trace = run(vec![
        decode("stored", &stored_item(std::slice::from_ref(&legacy))),
        decode("stored", &stored_item(&[data("alternativeMedia", &[])])),
        decode("stored", &stored_item(&[])),
        decode(
            "stored",
            &stored_item(&[
                legacy,
                blobs(
                    "alternativeMediaList",
                    &[unsupported_media(), Vec::new(), unsupported_media()],
                ),
            ]),
        ),
    ]);
    assert_eq!(trace[0], sparse(&["TelegramMediaUnsupported"]));
    assert_eq!(trace[1], sparse(&[]));
    assert_eq!(trace[2], sparse(&[]));
    assert_eq!(
        trace[3],
        sparse(&["TelegramMediaUnsupported", "TelegramMediaUnsupported"])
    );
}

#[test]
fn forward_origin_defaults_to_unmodified_and_unknown_discriminators_drop_the_record() {
    let trace = run(vec![
        decode(
            "stored",
            &stored_item(&[forward(0, &[wide("authorPeerId", 7), int("storyId", 4)])]),
        ),
        decode(
            "stored",
            &stored_item(&[forward(1, &[string("authorName", "Ada")])]),
        ),
        decode("stored", &stored_item(&[forward(2, &[])])),
        decode("stored", &object("_", STORED_ITEM, &[int("d", 2)])),
        decode(
            "stored",
            &object(
                "_",
                STORED_ITEM,
                &[
                    int("d", 1),
                    object(
                        "p",
                        PLACEHOLDER,
                        &[
                            int("id", 3),
                            int("timestamp", 4),
                            int("expirationTimestamp", 5),
                        ],
                    ),
                ],
            ),
        ),
    ]);
    let mut known = sparse(&[]);
    known["item"]["forward"] = json!(["known", 7, 4, false]);
    assert_eq!(trace[0], known);
    let mut unknown = sparse(&[]);
    unknown["item"]["forward"] = json!(["unknown", "Ada", false]);
    assert_eq!(trace[1], unknown);
    assert_eq!(trace[2], json!(null));
    assert_eq!(trace[3], json!(null));
    assert_eq!(
        trace[4],
        json!({"summary": [3, 4, 5, false, false], "placeholder": [3, 4, 5, false, false]})
    );
}

#[test]
fn view_counters_and_privacy_records_apply_their_own_defaults() {
    let views = |fields: &[Vec<u8>]| decode("views", &object("_", VIEWS, fields));
    let base = |seen: i32, peers: &[i64]| vec![int("seenCount", seen), longs("seenPeerIds", peers)];
    let with = |mut fields: Vec<Vec<u8>>, extra: Vec<u8>| {
        fields.push(extra);
        fields
    };
    let trace = run(vec![
        views(&base(0, &[])),
        views(&with(base(0, &[]), flag("hasList", false))),
        views(&with(base(1, &[]), flag("hasList", false))),
        views(&with(
            with(base(0, &[]), int("reactedCount", 1)),
            flag("hasList", false),
        )),
        views(&with(
            with(base(0, &[]), int("forwardCount", 1)),
            flag("hasList", false),
        )),
        views(&with(base(0, &[7]), flag("hasList", false))),
        decode(
            "privacy",
            &object("_", PRIVACY, &[int("base", 9), longs("addPeers", &[7])]),
        ),
        decode(
            "privacy",
            &object("_", PRIVACY, &[int("base", 2), longs("addPeers", &[])]),
        ),
    ]);
    assert_eq!(
        trace,
        [
            json!([0, 0, 0, [], 0, true, false]),
            json!([0, 0, 0, [], 0, false, true]),
            json!([1, 0, 0, [], 0, false, false]),
            json!([0, 1, 0, [], 0, false, false]),
            json!([0, 0, 1, [], 0, false, false]),
            json!([0, 0, 0, [7], 0, false, false]),
            json!([3, [7]]),
            json!([2, []]),
        ]
    );
}

#[test]
fn small_story_records_are_stored_with_fixed_bytes() {
    let trace = run(vec![
        json!(["encode", {"kind": "placeholder"}]),
        json!(["encode", {"kind": "peerState", "maxReadId": 5}]),
        json!(["encode", {"kind": "subscriptions", "refreshId": -1}]),
        json!(["encode", {"kind": "stealth", "cooldown": 9}]),
        json!(["encode", {"kind": "privacy"}]),
        json!(["encode", {"kind": "views"}]),
    ]);
    let placeholder = object(
        "_",
        STORED_ITEM,
        &[
            int("d", 1),
            object(
                "p",
                PLACEHOLDER,
                &[
                    int("id", 3),
                    int("timestamp", 4),
                    int("expirationTimestamp", 5),
                    flag("clf", true),
                    flag("liv", false),
                ],
            ),
        ],
    );
    assert_eq!(
        trace[0],
        json!({"bytes": placeholder, "decoded": {"summary": [3, 4, 5, true, false], "placeholder": [3, 4, 5, true, false]}})
    );
    assert_eq!(
        trace[1],
        json!({"bytes": object("_", PEER_STATE, &[int("rid", 5)]), "decoded": 5})
    );
    let subscriptions = object(
        "_",
        SUBSCRIPTIONS_STATE,
        &[
            string("opaqueState", "ab"),
            wide("refreshId", -1),
            flag("hasMore", true),
        ],
    );
    assert_eq!(
        trace[2],
        json!({"bytes": subscriptions, "decoded": ["ab", -1, true]})
    );
    let stealth = object(
        "_",
        CONFIGURATION_STATE,
        &[object(
            "stealthModeState",
            STEALTH_MODE_STATE,
            &[int("cooldownUntilTimestamp", 9)],
        )],
    );
    assert_eq!(trace[3], json!({"bytes": stealth, "decoded": [null, 9]}));
    let privacy = object("_", PRIVACY, &[int("base", 2), longs("addPeers", &[7, 8])]);
    assert_eq!(trace[4], json!({"bytes": privacy, "decoded": [2, [7, 8]]}));
    let views = object(
        "_",
        VIEWS,
        &[
            int("seenCount", i32::MAX),
            int("reactedCount", 2),
            int("forwardCount", 3),
            longs("seenPeerIds", &[7]),
            empty_list("reactions"),
            flag("hasList", false),
        ],
    );
    assert_eq!(
        trace[5],
        json!({"bytes": views, "decoded": [i32::MAX, 2, 3, [7], 0, false, false]})
    );
}

#[test]
fn full_items_round_trip_except_the_ownership_flag_equality() {
    let trace = run(vec![
        json!(["roundTrip", "base"]),
        json!(["roundTrip", "my"]),
        json!(["roundTrip", "noMedia"]),
        json!(["roundTrip", "noMusic"]),
    ]);
    let value = json!({
        "summary": [11, 100, 200, false, false],
        "item": {
            "id": 11, "date": 100, "expires": 200, "text": "caption", "media": "TelegramMediaImage",
            "alternative": ["TelegramMediaFile"], "areas": 1, "entities": 1,
            "views": [8, 1, 2, [7], [["a", 4]], true], "privacy": [1, [7]],
            "flags": [false, false, false, false, false, false, false, false, false],
            "reaction": "a", "forward": ["unknown", "Ada", false], "music": 5, "author": 7,
            "folders": [1, 2]
        }
    });
    assert_eq!(trace[0], json!({"equal": true, "value": value}));
    let mut owned = value.clone();
    owned["item"]["flags"][8] = json!(true);
    assert_eq!(trace[1], json!({"equal": true, "value": owned}));
    let mut without_media = value.clone();
    without_media["item"]["media"] = json!(null);
    assert_eq!(trace[2], json!({"equal": true, "value": without_media}));
    let mut without_music = value;
    without_music["item"]["music"] = json!(null);
    assert_eq!(trace[3], json!({"equal": true, "value": without_music}));
}

#[test]
fn story_equality_looks_at_every_field_but_ownership() {
    let variants = [
        "base",
        "id",
        "timestamp",
        "expiration",
        "media",
        "noMedia",
        "noMediaBoth",
        "alternative",
        "areas",
        "text",
        "entities",
        "views",
        "privacy",
        "pinned",
        "expired",
        "public",
        "closeFriends",
        "contacts",
        "selected",
        "protected",
        "edited",
        "my",
        "reaction",
        "forward",
        "music",
        "noMusic",
        "noMusicBoth",
        "author",
        "folders",
    ];
    let trace = run(vec![json!(["items", variants])]);
    let expected: Vec<Value> = variants
        .iter()
        .map(|name| {
            json!([
                name,
                matches!(*name, "base" | "noMediaBoth" | "my" | "noMusicBoth")
            ])
        })
        .collect();
    assert_eq!(trace[0], json!(expected));
}

#[test]
fn placeholders_states_and_feed_values_compare_their_fields() {
    let variants = [
        "base",
        "peer",
        "unseen",
        "unseenCloseFriends",
        "live",
        "pending",
        "count",
        "unseenCount",
        "last",
    ];
    let trace = run(vec![
        json!([
            "placeholders",
            [
                [1, 2, 3, false, false],
                [1, 2, 3, false, false],
                [9, 2, 3, false, false],
                [1, 9, 3, false, false],
                [1, 2, 9, false, false],
                [1, 2, 3, true, false],
                [1, 2, 3, false, true]
            ]
        ]),
        json!(["states"]),
        json!(["subscriptionItems", variants]),
        json!(["subscriptions"]),
        json!(["forwardPeers"]),
    ]);
    assert_eq!(
        trace[0],
        json!({
            "equal": [true, true, false, false, false, false, false],
            "mixed": false,
            "stored": [
                {"summary": [1, 2, 3, false, false], "placeholder": [1, 2, 3, false, false]},
                {"summary": [1, 2, 3, false, false], "placeholder": [1, 2, 3, false, false]},
                {"summary": [9, 2, 3, false, false], "placeholder": [9, 2, 3, false, false]},
                {"summary": [1, 9, 3, false, false], "placeholder": [1, 9, 3, false, false]},
                {"summary": [1, 2, 9, false, false], "placeholder": [1, 2, 9, false, false]},
                {"summary": [1, 2, 3, true, false], "placeholder": [1, 2, 3, true, false]},
                {"summary": [1, 2, 3, false, true], "placeholder": [1, 2, 3, false, true]}
            ]
        })
    );
    assert_eq!(
        trace[1],
        json!([[true, true, false], [true, true, false, false, false]])
    );
    let items: Vec<Value> = variants
        .iter()
        .map(|name| json!([name, matches!(*name, "base" | "pending")]))
        .collect();
    assert_eq!(trace[2], json!({"same": true, "items": items}));
    assert_eq!(trace[3], json!([true, true, false, false, false, false]));
    assert_eq!(
        trace[4],
        json!([["known", 7, 4, true], null, ["unknown", "Ada", false]])
    );
}
