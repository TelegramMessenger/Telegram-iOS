#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{parse, unhex, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_webpages";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn differs(kind: &str, base: &Rec, changes: &[Rec]) {
    let mut records = vec![base.clone(), base.clone()];
    records.extend_from_slice(changes);
    let out = run(kind, &records, &["same"]);
    let pair = |x: bool| {
        if kind == "webpage" {
            json!([x, x])
        } else {
            json!(x)
        }
    };
    let expected: Vec<Value> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|_| false))
        .map(pair)
        .collect();
    assert_eq!(out["same"], json!(expected), "{kind}");
}

fn gift(id: i64) -> V {
    let mut inner = vec![
        ("id", l(id)),
        ("title", V::Nil),
        ("file", o("TelegramMediaFile", file_record(12))),
        ("price", l(50)),
        ("convertStars", l(25)),
        ("availability", V::Nil),
        ("soldOut", V::Nil),
        ("flags", i(0)),
    ];
    inner.extend(
        [
            "upgradeStars",
            "releasedBy",
            "perUserLimit",
            "lockedUntilDate",
            "auctionSlug",
            "auctionGiftsPerRound",
            "auctionStartDate",
            "upgradeVariantsCount",
            "background",
        ]
        .map(|x| (x, V::Nil)),
    );
    o(
        "StarGift",
        vec![("type", i(0)), ("value", o("Gift", inner))],
    )
}

fn files(ids: &[i64]) -> V {
    oa(ids
        .iter()
        .map(|x| ("TelegramMediaFile", file_record(*x)))
        .collect())
}

fn theme_settings(accent: i32) -> V {
    o(
        "TelegramThemeSettings",
        vec![
            ("baseTheme", i(1)),
            ("accent", i(accent)),
            ("outgoingAccent", V::Nil),
            ("messageColors", ia(&[])),
            ("animateMessageColors", i(0)),
        ],
    )
}

fn attribute(kind: i32, name: &'static str, fields: Rec) -> Rec {
    vec![("r", i(kind)), ("a", o(name, fields))]
}

fn theme(ids: &[i64], settings: V) -> Rec {
    attribute(
        1,
        "TelegraMediaWebpageThemeAttribute",
        vec![("files", files(ids)), ("settings", settings)],
    )
}

fn pack(flags: i32, ids: &[i64]) -> Rec {
    attribute(
        2,
        "TelegramMediaWebpageStickerPackAttribute",
        vec![("flags", i(flags)), ("files", files(ids))],
    )
}

fn star_gift(id: i64) -> Rec {
    attribute(
        3,
        "TelegramMediaWebpageStarGiftAttribute",
        vec![("gift", gift(id))],
    )
}

fn collection(ids: &[i64]) -> Rec {
    attribute(
        4,
        "TelegramMediaWebpageGiftCollectionAttribute",
        vec![("files", files(ids))],
    )
}

fn auction(id: i64, end: i32) -> Rec {
    attribute(
        5,
        "TelegramMediaWebpageGiftAuctionAttribute",
        vec![("gift", gift(id)), ("endDate", i(end))],
    )
}

fn style(emoji: i64) -> Rec {
    attribute(
        6,
        "TelegramMediaWebpageAITextStyleAttribute",
        vec![("eid", l(emoji))],
    )
}

fn every_attribute() -> Vec<Rec> {
    vec![
        vec![("r", i(0))],
        theme(&[1], theme_settings(2)),
        pack(3, &[1, 2]),
        star_gift(41),
        collection(&[3]),
        auction(41, 9),
        style(77),
    ]
}

#[test]
fn page_attributes_round_trip_every_kind_and_read_unknown_kinds_as_unsupported() {
    let mut records = every_attribute();
    records.push(theme(&[], V::Nil));
    let out = run("attribute", &records, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["probe"], json!([[], [], [], [], [], [], [[5, 77]], []]));
    let out = run(
        "attribute",
        &[vec![], vec![("r", i(7))], vec![("r", i(-1))]],
        &["bytes"],
    );
    let unsupported = vec![("r", i(0))];
    assert_eq!(
        out["bytes"],
        hexes(&[unsupported.clone(), unsupported.clone(), unsupported])
    );
}

#[test]
fn page_attributes_compare_their_payload() {
    let base = theme(&[1], theme_settings(2));
    differs(
        "attribute",
        &base,
        &[
            theme(&[1], theme_settings(3)),
            theme(&[1], V::Nil),
            theme(&[2], theme_settings(2)),
            theme(&[1, 2], theme_settings(2)),
            vec![("r", i(0))],
        ],
    );
    differs(
        "attribute",
        &pack(1, &[1]),
        &[pack(2, &[1]), pack(1, &[2]), pack(1, &[])],
    );
    differs("attribute", &star_gift(41), &[star_gift(42)]);
    differs(
        "attribute",
        &collection(&[1]),
        &[collection(&[2]), collection(&[1, 2])],
    );
    differs(
        "attribute",
        &auction(41, 9),
        &[auction(42, 9), auction(41, 8)],
    );
    differs("attribute", &style(1), &[style(2)]);
}

fn pending(url: V) -> Rec {
    vec![
        ("i", media_id(6, 1)),
        ("ct", i(0)),
        ("pendingDate", i(100)),
        ("pendingUrl", url),
    ]
}

fn story() -> V {
    o(
        "TelegramMediaStory",
        vec![("pid", l(PI)), ("sid", i(3)), ("mns", b(false))],
    )
}

fn attributes(list: Vec<Rec>) -> V {
    oa(list
        .into_iter()
        .map(|x| ("TelegramMediaWebpageAttribute", x))
        .collect())
}

const OPTIONAL: [&str; 14] = [
    "ty", "ws", "ti", "tx", "eu", "et", "esw", "esh", "du", "au", "lbd", "im", "fi", "stry",
];

fn bare() -> Rec {
    let nil = |key| (key, V::Nil);
    vec![
        ("i", media_id(6, 1)),
        ("ct", i(1)),
        ("u", s("")),
        ("d", s("")),
        ("ha", i(0)),
        nil("ty"),
        nil("ws"),
        nil("ti"),
        nil("tx"),
        nil("eu"),
        nil("et"),
        nil("esw"),
        nil("esh"),
        nil("du"),
        nil("au"),
        nil("lbd"),
        ("isvc", b(false)),
        nil("im"),
        nil("fi"),
        nil("stry"),
        ("attr", oa(vec![])),
        nil("ipd"),
    ]
}

fn loaded() -> Rec {
    let mut out = bare();
    for (key, value) in [
        ("u", s("https://u")),
        ("d", s("u")),
        ("ha", i(5)),
        ("ty", s("photo")),
        ("ws", s("site")),
        ("ti", s("title")),
        ("tx", s("text")),
        ("eu", s("https://e")),
        ("et", s("video/mp4")),
        ("esw", i(10)),
        ("esh", i(20)),
        ("du", i(30)),
        ("au", s("author")),
        ("lbd", b(true)),
        ("isvc", b(true)),
        ("im", o("TelegramMediaImage", image_record(2))),
        ("fi", o("TelegramMediaFile", file_record(3))),
        ("stry", story()),
        ("attr", attributes(vec![style(77), collection(&[3])])),
    ] {
        out = with(&out, key, value);
    }
    out
}

#[test]
fn pages_round_trip_pending_and_loaded_content() {
    let records = [pending(s("u")), pending(V::Nil), loaded(), bare()];
    let out = run("webpage", &records, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    let probe = |url: Value, media: Value, stories: Value, peers: Value| {
        json!({
            "url": url, "id": [6, 1], "mediaIds": media, "storyIds": stories, "peerIds": peers,
            "updates": true, "operator": true, "foreign": [false, false], "page": null
        })
    };
    assert_eq!(
        out["probe"],
        json!([
            probe(json!("u"), json!([]), json!([]), json!([])),
            probe(Value::Null, json!([]), json!([]), json!([])),
            probe(
                json!("https://u"),
                json!([[5, 77]]),
                json!([[[0, 5], 3]]),
                json!([[0, 5]])
            ),
            probe(json!(""), json!([]), json!([]), json!([])),
        ])
    );
}

#[test]
fn old_page_records_default_missing_fields_and_move_legacy_theme_files() {
    let head = vec![("i", media_id(6, 1))];
    let mut content = head.clone();
    content.push(("ct", i(1)));
    let mut themed = content.clone();
    themed.push(("fis", files(&[4])));
    let mut both = content.clone();
    both.push(("attr", attributes(vec![style(1)])));
    both.push(("fis", files(&[])));
    let mut half = content.clone();
    half.push(("esw", i(10)));
    let out = run("webpage", &[head, content, themed, both, half], &["bytes"]);
    let waiting = vec![
        ("i", media_id(6, 1)),
        ("ct", i(0)),
        ("pendingDate", i(0)),
        ("pendingUrl", V::Nil),
    ];
    assert_eq!(
        out["bytes"],
        hexes(&[
            waiting,
            bare(),
            with(&bare(), "attr", attributes(vec![theme(&[4], V::Nil)])),
            with(
                &bare(),
                "attr",
                attributes(vec![style(1), theme(&[], V::Nil)])
            ),
            bare(),
        ])
    );
}

#[test]
fn pages_compare_identity_content_and_every_loaded_field() {
    let base = loaded();
    let mut changes = vec![
        with(&base, "i", media_id(6, 2)),
        with(&base, "u", s("x")),
        with(&base, "d", s("x")),
        with(&base, "ha", i(6)),
        with(&base, "ty", s("x")),
        with(&base, "ws", s("x")),
        with(&base, "ti", s("x")),
        with(&base, "tx", s("x")),
        with(&base, "eu", s("x")),
        with(&base, "et", s("x")),
        with(&base, "esw", i(1)),
        with(&base, "du", i(1)),
        with(&base, "au", s("x")),
        with(&base, "lbd", b(false)),
        with(&base, "isvc", b(false)),
        with(&base, "im", o("TelegramMediaImage", image_record(9))),
        with(&base, "fi", o("TelegramMediaFile", file_record(9))),
        with(
            &base,
            "stry",
            o(
                "TelegramMediaStory",
                vec![("pid", l(PI)), ("sid", i(4)), ("mns", b(false))],
            ),
        ),
        with(&base, "attr", attributes(vec![style(77)])),
        with(&base, "attr", attributes(vec![style(78), collection(&[3])])),
        pending(s("https://u")),
    ];
    changes.extend(
        OPTIONAL
            .iter()
            .filter(|x| **x != "esh")
            .map(|key| with(&base, key, V::Nil)),
    );
    differs("webpage", &base, &changes);
    let waiting = pending(s("u"));
    differs(
        "webpage",
        &waiting,
        &[
            with(&waiting, "pendingDate", i(1)),
            with(&waiting, "pendingUrl", s("x")),
            with(&waiting, "pendingUrl", V::Nil),
            with(&waiting, "i", media_id(6, 2)),
            bare(),
        ],
    );
}

fn legacy_page(url: &str) -> Rec {
    vec![
        ("b", oa(vec![])),
        ("i", d(&[])),
        ("m", oa(vec![])),
        ("c", i(1)),
        ("r", i(0)),
        ("url", s(url)),
        ("v", i(7)),
    ]
}

fn with_legacy_page(url: &str) -> Rec {
    let mut out = without(&bare(), &["ipd"]);
    out.push(("ip", o("InstantPage", legacy_page(url))));
    out
}

fn stored_page(encoded: &Value) -> Vec<u8> {
    let record = unhex(encoded);
    let marker = b"\x03ipd\x0a";
    let start = record
        .windows(marker.len())
        .position(|x| x == marker)
        .expect("serialized page")
        + marker.len();
    let length = i32::from_le_bytes(record[start..start + 4].try_into().unwrap()) as usize;
    assert_eq!(record.len(), start + 4 + length);
    record[start + 4..].to_vec()
}

#[test]
fn legacy_instant_pages_are_rewritten_as_serialized_tables() {
    let inputs = [with_legacy_page("a"), with_legacy_page("b")];
    let out = run("webpage", &inputs, &["bytes", "probe", "matrix"]);
    let page = |url: &str| json!({"url": url, "blocks": 0, "complete": true, "views": 7});
    assert_eq!(out["probe"][0]["page"], page("a"));
    assert_eq!(out["probe"][1]["page"], page("b"));
    assert_eq!(out["matrix"], json!(["10", "01"]));
    let first = stored_page(&out["bytes"][0]);
    let second = stored_page(&out["bytes"][1]);
    assert_ne!(first, second);
    let upgraded = [
        with(&bare(), "ipd", d(&first)),
        with(&bare(), "ipd", d(&second)),
    ];
    assert_eq!(parse(&unhex(&out["bytes"][0])), parse(&bytes(&upgraded[0])));
    let again = run("webpage", &upgraded, &["bytes", "probe", "matrix"]);
    assert_eq!(again["bytes"], hexes(&upgraded));
    assert_eq!(again["probe"][0]["page"], page("a"));
    assert_eq!(again["matrix"], json!(["10", "01"]));
    let mixed = [
        upgraded[0].clone(),
        with_legacy_page("a"),
        with_legacy_page("b"),
        bare(),
    ];
    let out = run("webpage", &mixed, &["matrix"]);
    assert_eq!(out["matrix"], json!(["1100", "1100", "0010", "0001"]));
}

#[test]
fn pages_built_in_code_encode_like_decoded_pages() {
    let records = [pending(s("u")), loaded()];
    let out = call(json!({
        "made": "rebuilt",
        "records": records.iter().map(hex).collect::<Vec<_>>()
    }));
    assert_eq!(out, hexes(&records));
    let built = call(json!({
        "made": "rebuilt",
        "records": [hex(&bare())],
        "page": hex(&legacy_page("a"))
    }));
    let decoded = run("webpage", &[with_legacy_page("a")], &["bytes"]);
    assert_eq!(built, decoded["bytes"]);
}

#[test]
fn attributes_built_in_code_encode_like_decoded_ones() {
    let records = every_attribute();
    let out = call(json!({
        "made": "attributes",
        "records": records.iter().map(hex).collect::<Vec<_>>()
    }));
    assert_eq!(out, json!({"bytes": hexes(&records), "flags": [0, 1, 2]}));
}

#[test]
fn page_equality_starts_with_the_page_identity() {
    let records = [loaded(), loaded(), with(&loaded(), "i", media_id(6, 2))];
    let out = call(json!({
        "made": "operator",
        "records": records.iter().map(hex).collect::<Vec<_>>()
    }));
    assert_eq!(out, json!([true, true, false]));
}
