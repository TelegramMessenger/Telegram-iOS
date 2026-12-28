#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_recent_items";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn ids(list: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, json!({"made":"ids","ids":list}))
}

fn document(id: i64) -> Rec {
    let resource = vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))];
    with(&file_record(id), "r", o("LocalFileMediaResource", resource))
}

fn old_media(id: i64) -> Rec {
    vec![("m", o("TelegramMediaFile", document(id)))]
}

fn serialized(encoded: &Value) -> Vec<u8> {
    let hex = encoded.as_str().unwrap();
    let data: Vec<u8> = (0..hex.len())
        .step_by(2)
        .map(|x| u8::from_str_radix(&hex[x..x + 2], 16).unwrap())
        .collect();
    assert_eq!(&data[..4], b"\x02md\x0a");
    let length = i32::from_le_bytes(data[4..8].try_into().unwrap()) as usize;
    assert_eq!(data.len(), 8 + length);
    data[8..].to_vec()
}

fn upgraded(kind: &str) -> Vec<Rec> {
    let out = run(kind, &[old_media(1), old_media(2)], &["bytes"]);
    (0..2)
        .map(|x| vec![("md", d(&serialized(&out["bytes"][x])))])
        .collect()
}

#[test]
fn recent_media_rewrites_old_file_records_as_serialized_tables() {
    let tables = upgraded("media");
    assert_ne!(hex(&tables[0]), hex(&tables[1]));
    let records = [
        tables[0].clone(),
        tables[1].clone(),
        old_media(1),
        old_media(2),
    ];
    let out = run("media", &records, &["bytes", "probe", "matrix"]);
    let expected = [
        tables[0].clone(),
        tables[1].clone(),
        tables[0].clone(),
        tables[1].clone(),
    ];
    assert_eq!(out["bytes"], hexes(&expected));
    assert_eq!(out["probe"], json!([[5, 1], [5, 2], [5, 1], [5, 2]]));
    assert_eq!(out["matrix"], json!(["1010", "0101", "1010", "0101"]));
    let mut both = tables[0].clone();
    both.extend(old_media(2));
    let out = run("media", &[both, vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([hex(&tables[0]), null]));
}

#[test]
fn recent_emoji_are_a_file_or_a_text() {
    let text = |x: &str| vec![("s", s(x))];
    let records = [old_media(1), text("a")];
    let out = run("emoji", &records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&records));
    let mut both = old_media(1);
    both.extend(text("a"));
    let out = run("emoji", &[both, vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([hex(&old_media(1)), null]));
    let records = [
        old_media(1),
        old_media(1),
        old_media(2),
        text("a"),
        text("b"),
    ];
    let out = run("emoji", &records, &["matrix"]);
    assert_eq!(
        out["matrix"],
        json!(["11000", "11000", "00100", "00010", "00001"])
    );
}

#[test]
fn recent_reactions_prefer_the_file_then_stars_then_text() {
    let tables = upgraded("reaction");
    let stars = vec![("star", l(0))];
    let text = |x: &str| vec![("s", s(x))];
    let mut table_first = tables[0].clone();
    table_first.extend(old_media(2));
    table_first.extend(stars.clone());
    let mut file_next = old_media(2);
    file_next.extend(stars.clone());
    file_next.extend(text("a"));
    let mut star_next = vec![("star", l(9))];
    star_next.extend(text("a"));
    let records = [
        tables[0].clone(),
        old_media(2),
        stars.clone(),
        text("hi"),
        table_first,
        file_next,
        star_next,
        vec![],
    ];
    let out = run("reaction", &records, &["bytes", "probe"]);
    assert_eq!(
        out["bytes"],
        json!([
            hex(&tables[0]),
            hex(&tables[1]),
            hex(&stars),
            hex(&text("hi")),
            hex(&tables[0]),
            hex(&tables[1]),
            hex(&stars),
            null
        ])
    );
    let custom = |id: i64| {
        let mut raw = vec![0u8];
        raw.extend(5i32.to_le_bytes());
        raw.extend(id.to_le_bytes());
        json!([hex_of(&raw), {"custom": [5, id]}])
    };
    assert_eq!(
        out["probe"],
        json!([
            custom(1),
            custom(2),
            ["02", "stars"],
            ["0102006869", {"builtin": "hi"}],
            custom(1),
            custom(2),
            ["02", "stars"],
            null
        ])
    );
    let records = [
        tables[0].clone(),
        old_media(1),
        old_media(2),
        stars.clone(),
        stars,
        text("a"),
        text("b"),
    ];
    let out = run("reaction", &records, &["matrix"]);
    assert_eq!(
        out["matrix"],
        json!(["1100000", "1100000", "0010000", "0001100", "0001100", "0000010", "0000001"])
    );
}

#[test]
fn recent_item_keys_pack_identifiers_little_endian() {
    let media = |kind: Option<u8>| {
        let mut raw: Vec<u8> = kind.into_iter().collect();
        raw.extend(5i32.to_le_bytes());
        raw.extend((-2i64).to_le_bytes());
        hex_of(&raw)
    };
    let text = "0103006869f0";
    let out = ids(json!([
        {"kind":"media","media":[5,-2]},
        {"kind":"media","raw":media(None)},
        {"kind":"emoji","media":[5,-2]},
        {"kind":"emoji","raw":media(Some(0))},
        {"kind":"emoji","text":"hé"},
        {"kind":"emoji","raw":"010300 68c3a9".replace(' ', "")},
        {"kind":"emoji","raw":"0101 00ff".replace(' ', "")},
        {"kind":"reaction","media":[5,-2]},
        {"kind":"reaction","raw":media(Some(0))},
        {"kind":"reaction","text":""},
        {"kind":"reaction","raw":text},
        {"kind":"reaction","raw":"010100ff"},
        {"kind":"reaction"},
        {"kind":"reaction","raw":"02"},
        {"kind":"gift","id":-3},
        {"kind":"gift","raw":"fdffffffffffffff"}
    ]));
    let id = json!([5, -2]);
    assert_eq!(
        out,
        json!([
            [media(None), id],
            [media(None), id],
            [media(Some(0)), {"media": id}],
            [media(Some(0)), {"media": id}],
            ["01030068c3a9", {"text": "hé"}],
            ["01030068c3a9", {"text": "hé"}],
            ["010100ff", {"text": "."}],
            [media(Some(0)), {"custom": id}],
            [media(Some(0)), {"custom": id}],
            ["010000", {"builtin": ""}],
            [text, {"builtin": "."}],
            ["010100ff", {"builtin": "."}],
            ["02", "stars"],
            ["02", "stars"],
            ["fdffffffffffffff", -3],
            ["fdffffffffffffff", -3]
        ])
    );
}

fn unique(id: i64, resell: bool) -> Rec {
    let mut inner = vec![
        ("id", l(id)),
        ("giftId", l(2)),
        ("title", s("t")),
        ("number", i(3)),
        ("slug", s("s")),
        ("ownerName", s("o")),
        ("attributes", ia(&[])),
        (
            "availability",
            o("Availability", vec![("issued", i(1)), ("total", i(2))]),
        ),
    ];
    if resell {
        inner.push(("resellAmounts", ia(&[])));
    }
    inner.push(("resellForTonOnly", b(false)));
    inner.push(("flags", i(0)));
    vec![("g", o("UniqueGift", inner))]
}

#[test]
fn recent_star_gifts_nest_the_collectible() {
    let records = [unique(1, true), unique(1, false), unique(7, true)];
    let out = run("gift", &records, &["bytes", "probe", "matrix"]);
    assert_eq!(
        out["bytes"],
        hexes(&[unique(1, true), unique(1, true), unique(7, true)])
    );
    assert_eq!(out["probe"], json!([1, 1, 7]));
    assert_eq!(out["matrix"], json!(["110", "110", "001"]));
    let out = run("gift", &[vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([null]));
}

#[test]
fn recent_items_built_in_code_encode_like_decoded_ones() {
    super::require_linked_backend();
    let rebuilt = |kind: &str, records: &[Rec]| {
        let out = crate::common::invoke(
            SUITE,
            json!({"made":"rebuilt","type":kind,"records":records.iter().map(hex).collect::<Vec<_>>()}),
        );
        assert_eq!(out, hexes(records), "{kind}");
    };
    rebuilt("emoji", &[old_media(1), vec![("s", s("a"))]]);
    rebuilt("gift", &[unique(1, true)]);
}
