#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_packs";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn thumbnail() -> Rec {
    let resource = vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))];
    vec![
        ("dx", i(3)),
        ("dy", i(4)),
        ("r", o("LocalFileMediaResource", resource)),
        ("ps", ia(&[])),
        ("th", V::Nil),
        ("hv", b(false)),
        ("ip", b(false)),
        ("th", i(0)),
    ]
}

fn info() -> Rec {
    vec![
        ("i.n", i(1)),
        ("i.i", l(2)),
        ("a", l(3)),
        ("t", s("title")),
        ("s", s("short")),
        ("th", o("TelegramMediaImageRepresentation", thumbnail())),
        ("tfi", l(4)),
        ("itd", d(&[5])),
        ("h", i(6)),
        ("f", i(243)),
        ("n", i(7)),
    ]
}

fn bare_info() -> Rec {
    vec![
        ("i.n", i(0)),
        ("i.i", l(0)),
        ("a", l(0)),
        ("t", s("")),
        ("s", s("")),
        ("th", V::Nil),
        ("tfi", V::Nil),
        ("itd", V::Nil),
        ("h", i(0)),
        ("f", i(0)),
        ("n", i(0)),
    ]
}

#[test]
fn pack_descriptions_round_trip_their_record_and_table() {
    let records = [info(), bare_info()];
    let out = run("info", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    let empty_thumbnail = with(&bare_info(), "itd", d(&[]));
    let out = run("info", &[empty_thumbnail, vec![]], &["flat", "bytes"]);
    assert_eq!(out["back"], hexes(&[bare_info(), bare_info()]));
}

#[test]
fn pack_accessors_read_the_same_fields_from_an_object_and_a_table() {
    let out = run("info", &[info(), bare_info()], &["probe"]);
    let full = json!({
        "id": {"namespace": 1, "id": 2}, "accessHash": 3, "flags": 243, "title": "title",
        "shortName": "short", "hash": 6, "thumbnail": "05", "thumbnailFileId": 4, "count": 7,
        "hasThumbnail": true, "dimensions": [3, 4]
    });
    let bare = json!({
        "id": {"namespace": 0, "id": 0}, "accessHash": 0, "flags": 0, "title": "",
        "shortName": "", "hash": 0, "thumbnail": null, "thumbnailFileId": null, "count": 0,
        "hasThumbnail": false, "dimensions": null
    });
    assert_eq!(
        out["probe"],
        json!([
            {"object": full, "table": full, "parsed": [true, true], "accessors": [true, true, true, true], "copied": 51},
            {"object": bare, "table": bare, "parsed": [true, true], "accessors": [false, false, false, false], "copied": 0}
        ])
    );
}

#[test]
fn pack_descriptions_compare_everything_but_the_access_hash() {
    let base = info();
    let changes = [
        ("i.i", l(9), false),
        ("t", s("x"), false),
        ("s", s("x"), false),
        ("h", i(9), false),
        ("itd", V::Nil, false),
        ("tfi", V::Nil, false),
        ("f", i(1), false),
        ("n", i(9), false),
        ("th", V::Nil, false),
        ("a", l(9), true),
    ];
    let mut records = vec![base.clone(), base.clone()];
    records.extend(changes.iter().map(|x| with(&base, x.0, x.1.clone())));
    let out = run("info", &records, &["same"]);
    let expected: Vec<bool> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|x| x.2))
        .collect();
    assert_eq!(out["same"], json!(expected));
}

fn document(id: i64) -> Rec {
    let resource = vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))];
    with(&file_record(id), "r", o("LocalFileMediaResource", resource))
}

fn item(file: (&'static str, V), keys: &[&[u8]]) -> Rec {
    vec![("i.n", i(1)), ("i.i", l(2)), file, ("s", da(keys))]
}

fn old_item(id: i64) -> Rec {
    item(
        ("f", o("TelegramMediaFile", document(id))),
        &[b"ab", b"\xff"],
    )
}

fn field(encoded: &Value, key: &str) -> Vec<u8> {
    let hex = encoded.as_str().unwrap();
    let data: Vec<u8> = (0..hex.len())
        .step_by(2)
        .map(|x| u8::from_str_radix(&hex[x..x + 2], 16).unwrap())
        .collect();
    let mut marker = vec![key.len() as u8];
    marker.extend(key.as_bytes());
    marker.push(10);
    let start = data
        .windows(marker.len())
        .position(|x| x == marker)
        .unwrap()
        + marker.len();
    let length = i32::from_le_bytes(data[start..start + 4].try_into().unwrap()) as usize;
    data[start + 4..start + 4 + length].to_vec()
}

#[test]
fn pack_items_serialize_old_file_objects_and_keep_text_keys() {
    let out = run("item", &[old_item(8)], &["bytes", "probe"]);
    let table = field(&out["bytes"][0], "fd");
    let upgraded = item(("fd", d(&table)), &[b"ab", b"\xff"]);
    assert_eq!(out["bytes"], hexes(&[upgraded.clone()]));
    assert_eq!(
        out["probe"][0],
        json!({"keys": ["ab"], "file": [5, 8], "placeholder": false})
    );
    let out = run("item", &[upgraded.clone()], &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[upgraded.clone()]));
    assert_eq!(
        out["probe"][0],
        json!({"keys": ["ab"], "file": [5, 8], "placeholder": false})
    );
    let records = [
        upgraded.clone(),
        upgraded.clone(),
        with(&upgraded, "i.n", i(9)),
        with(&upgraded, "i.i", l(9)),
        with(&upgraded, "s", da(&[b"ab"])),
        old_item(8),
    ];
    let out = run("item", &records, &["same"]);
    assert_eq!(out["same"], json!([true, true, false, false, false, true]));
    let out = run("item", &[old_item(8), old_item(8)], &["matrix"]);
    assert_eq!(out["matrix"], json!(["10", "01"]));
}

#[test]
fn malformed_item_files_become_blank_local_placeholders() {
    let broken = [
        item(("fd", d(&[1, 2, 3])), &[]),
        item(("f", V::Nil), &[]),
        vec![("i.n", i(1)), ("i.i", l(2)), ("s", da(&[]))],
    ];
    let out = run("item", &broken, &["bytes", "probe", "matrix"]);
    let placeholder = item(("fd", d(&field(&out["bytes"][0], "fd"))), &[]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            placeholder.clone(),
            placeholder.clone(),
            placeholder.clone()
        ])
    );
    let probe = json!({"keys": [], "file": [8, 2], "placeholder": true});
    assert_eq!(out["probe"], json!([probe, probe, probe]));
    assert_eq!(out["matrix"], json!(["111", "111", "111"]));
    let again = run("item", &[placeholder.clone()], &["bytes", "probe"]);
    assert_eq!(again["bytes"], hexes(&[placeholder]));
    assert_eq!(again["probe"][0], probe);
}

fn raw(kind: &'static str, record: Rec) -> (&'static str, Rec) {
    (kind, record)
}

fn serialized_item() -> Rec {
    let out = run("item", &[old_item(8)], &["bytes"]);
    item(("fd", d(&field(&out["bytes"][0], "fd"))), &[b"ab", b"\xff"])
}

fn serialized_info(key: &str) -> Vec<u8> {
    let records = [vec![
        ("i", o("StickerPackCollectionInfo", info())),
        ("t", ia(&[])),
        ("u", i(0)),
    ]];
    let out = run("featured", &records, &["bytes"]);
    field(&out["bytes"][0], key)
}

#[test]
fn featured_packs_upgrade_their_description_and_drop_malformed_items() {
    let table = serialized_info("infd");
    let good = serialized_item();
    let old = vec![
        ("i", o("StickerPackCollectionInfo", info())),
        (
            "t",
            oa(vec![
                raw("StickerPackItem", item(("fd", d(&[1])), &[])),
                raw("StickerPackItem", old_item(8)),
                raw("StickerPackItem", item(("f", V::Nil), &[])),
            ]),
        ),
        ("u", i(5)),
    ];
    let upgraded = vec![
        ("infd", d(&table)),
        ("t", oa(vec![raw("StickerPackItem", good)])),
        ("u", i(1)),
    ];
    let read = with(&upgraded, "u", i(0));
    let out = run(
        "featured",
        &[old.clone(), upgraded.clone(), read.clone()],
        &["bytes", "probe"],
    );
    assert_eq!(out["bytes"], hexes(&[upgraded.clone(), upgraded, read]));
    let probe = |unread: bool| json!({"info": {"namespace": 1, "id": 2}, "items": [[5, 8]], "unread": unread});
    assert_eq!(
        out["probe"],
        json!([probe(true), probe(true), probe(false)])
    );
    let out = run(
        "featured",
        &[
            without(&old, &["i"]),
            without(&old, &["t"]),
            without(&old, &["u"]),
        ],
        &["bytes"],
    );
    assert_eq!(out["bytes"], json!([null, null, null]));
}

#[test]
fn cached_packs_keep_an_optional_description_and_every_item() {
    let table = serialized_info("infd");
    let good = serialized_item();
    let items = |list: Vec<Rec>| {
        oa(list
            .into_iter()
            .map(|x| raw("StickerPackItem", x))
            .collect())
    };
    let old = vec![
        ("in", o("StickerPackCollectionInfo", info())),
        ("it", items(vec![old_item(8)])),
        ("h", i(4)),
    ];
    let upgraded = vec![("ind", d(&table)), ("it", items(vec![good])), ("h", i(4))];
    let none = vec![("in", V::Nil), ("it", ia(&[])), ("h", i(5))];
    let out = run(
        "cached",
        &[old, upgraded.clone(), none.clone()],
        &["bytes", "probe"],
    );
    assert_eq!(out["bytes"], hexes(&[upgraded.clone(), upgraded, none]));
    let full = json!({"info": {"namespace": 1, "id": 2}, "items": [[5, 8]], "hash": 4});
    assert_eq!(
        out["probe"],
        json!([full, full, {"info": null, "items": [], "hash": 5}])
    );
    let broken = vec![("it", items(vec![item(("fd", d(&[1])), &[])])), ("h", i(1))];
    let out = run("cached", &[broken], &["probe"]);
    assert_eq!(
        out["probe"][0],
        json!({"info": null, "items": [[8, 2]], "hash": 1})
    );
}

#[test]
fn pack_keys_are_little_endian_ids_and_big_endian_cache_keys() {
    let out = call(json!({"made":"keys","id":-2,"raw":"0300000000000000"}));
    assert_eq!(
        out,
        json!([
            "feffffffffffffff",
            -2,
            3,
            "00000001fffffffffffffffe",
            "6162"
        ])
    );
}

#[test]
fn packs_built_in_code_encode_like_upgraded_records() {
    let good = serialized_item();
    let table = serialized_info("infd");
    let out = call(json!({"made":"rebuilt","records":[hex(&old_item(8)), hex(&info())]}));
    let items = oa(vec![raw("StickerPackItem", good.clone())]);
    assert_eq!(
        out,
        json!({
            "item": hex(&good),
            "fromTable": hex(&good),
            "broken": true,
            "featured": hex(&vec![("infd", d(&table)), ("t", items.clone()), ("u", i(1))]),
            "cached": hex(&vec![("ind", d(&table)), ("it", items), ("h", i(4))]),
            "empty": hex(&vec![("in", V::Nil), ("it", ia(&[])), ("h", i(5))])
        })
    );
}
