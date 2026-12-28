#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_rich_text";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn assert_round_trip(kind: &str, records: &[Rec]) {
    let out = run(kind, records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(records));
}

fn assert_decodes(kind: &str, cases: &[(Rec, Rec)]) {
    let stored: Vec<Rec> = cases.iter().map(|case| case.0.clone()).collect();
    let written: Vec<Rec> = cases.iter().map(|case| case.1.clone()).collect();
    let out = run(kind, &stored, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&written));
}

fn assert_equality_follows_content(kind: &str, distinct: &[Rec]) {
    let mut records = distinct.to_vec();
    records.extend_from_slice(distinct);
    let encoded: Vec<Vec<u8>> = records.iter().map(bytes).collect();
    let expected: Vec<String> = encoded
        .iter()
        .map(|left| {
            encoded
                .iter()
                .map(|right| if left == right { '1' } else { '0' })
                .collect()
        })
        .collect();
    let out = run(kind, &records, &["matrix"]);
    assert_eq!(out["matrix"], json!(expected));
}

fn tagged(tag: i32, mut rest: Vec<(&'static str, V)>) -> Rec {
    rest.insert(0, ("r", i(tag)));
    rest
}

fn text(record: Rec) -> V {
    o("RichText", record)
}

fn plain(value: &str) -> Rec {
    tagged(1, vec![("s", s(value))])
}

fn words(value: &str) -> V {
    text(plain(value))
}

fn wrap(tag: i32, value: &str) -> Rec {
    tagged(tag, vec![("t", words(value))])
}

fn link(value: &str, url: &str, page: Option<(i32, i64)>) -> Rec {
    let (namespace, id) = match page {
        Some((namespace, id)) => (i(namespace), l(id)),
        None => (V::Nil, V::Nil),
    };
    tagged(
        7,
        vec![
            ("t", words(value)),
            ("u", s(url)),
            ("w.n", namespace),
            ("w.i", id),
        ],
    )
}

fn labelled(tag: i32, value: &str, key: &'static str, label: &str) -> Rec {
    tagged(tag, vec![("t", words(value)), (key, s(label))])
}

fn picture(id: i64, width: i32, height: i32) -> Rec {
    tagged(
        14,
        vec![
            ("i.n", i(0)),
            ("i.i", l(id)),
            ("sw", i(width)),
            ("sh", i(height)),
        ],
    )
}

fn concat(items: Vec<Rec>) -> Rec {
    tagged(
        9,
        vec![(
            "a",
            oa(items.into_iter().map(|item| ("RichText", item)).collect()),
        )],
    )
}

fn emoji(file: i64, alt: &str) -> Rec {
    tagged(17, vec![("ce.f", l(file)), ("ce.a", s(alt))])
}

fn mention(value: &str, peer: i64) -> Rec {
    tagged(26, vec![("t", words(value)), ("mn.p", l(peer))])
}

fn date(value: &str, at: i32, format: V) -> Rec {
    tagged(28, vec![("t", words(value)), ("dt", i(at)), ("df", format)])
}

fn button(label: &str, mut action: Rec, color: i32, is_link: i32) -> Rec {
    let mut record = vec![("t", words(label))];
    record.append(&mut action);
    record.push(("c", i(color)));
    record.push(("l", i(is_link)));
    record
}

fn text_button(record: Rec) -> Rec {
    tagged(29, vec![("btn", o("InstantPageButton", record))])
}

fn open_url(url: &str) -> Rec {
    vec![("v", i(1)), ("u", s(url))]
}

const WRAPPERS: [i32; 15] = [2, 3, 4, 5, 6, 10, 11, 12, 18, 19, 20, 21, 22, 23, 24];

fn every_text() -> Vec<Rec> {
    let mut all = vec![tagged(0, vec![]), plain("a")];
    all.extend(WRAPPERS.iter().map(|tag| wrap(*tag, "x")));
    all.extend([
        wrap(25, "x"),
        wrap(27, "x"),
        wrap(30, "x"),
        link("x", "u", Some((6, 7))),
        link("x", "u", None),
        labelled(8, "x", "e", "m"),
        concat(vec![plain("a"), picture(1, 2, 3), plain("b")]),
        concat(vec![]),
        labelled(13, "x", "p", "1"),
        picture(1, 2, 3),
        labelled(15, "x", "n", "top"),
        tagged(16, vec![("l", s("e=mc^2"))]),
        emoji(9, "ok"),
        mention("x", 5),
        date("x", 100, i(42)),
        date("x", 100, V::Nil),
        text_button(button("go", open_url("u"), 0, 1)),
    ]);
    all
}

#[test]
fn every_rich_text_kind_keeps_its_postbox_bytes_and_plain_text() {
    let out = run("text", &every_text(), &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&every_text()));
    let mut plain_texts = vec![""; 1];
    plain_texts.push("a");
    plain_texts.extend(["x"; 15]);
    plain_texts.extend([
        "x", "x", "x", "x", "x", "x", "ab", "", "x", "", "x", "e=mc^2", "ok", "x", "x", "x", "go",
    ]);
    assert_eq!(out["probe"], json!(plain_texts));
}

#[test]
fn every_rich_text_kind_keeps_its_flatbuffers_bytes() {
    let all = concat(every_text());
    let out = run("text", std::slice::from_ref(&all), &["flat"]);
    assert_eq!(out["back"], hexes(&[all]));
    assert_eq!(out["flat"][0], json!("080000000000000084f8ffff080000000000000a62f8ffff0400000022000000b0070000840700004807000014070000e0060000ac060000780600004406000010060000dc050000a805000074050000400500000c050000d8040000a4040000700400003c04000008040000d40300007803000030030000f00200005c0200004002000000020000d0010000900100006c01000038010000f0000000ac000000740000000400000024f9ffff080000000000001e02f9ffff100000000c00140010000c00080007000c0000000000000100000000080000002000000058f9ffff080000000000000136f9ffff04000000010000007500000074f9ffff080000000000000252f9ffff0400000002000000676f000090f9ffff080000000000001d70fdffff6400000004000000a8f9ffff080000000000000286f9ffff04000000010000007800000080f9ffff10000000001d0a0010000c00080004000a0000002a0000006400000004000000e8f9ffff0800000000000002c6f9ffff04000000010000007800000004faffff100000000000001b080014001000040008000000050000000000000000000000040000002cfaffff08000000000000020afaffff04000000010000007800000048faffff100000000000001208001400080004000800000010000000090000000000000000000000020000006f6b000078faffff080000000000001156faffff0400000006000000653d6d635e32000098faffff080000000000001078feffff080000000c00000003000000746f7000b8faffff080000000000000296faffff040000000100000078000000d4faffff080000000000000f40ffffff0200000003000000000000000000000001000000000000000000000000fbffff080000000000000ee0feffff080000000c000000010000003100000020fbffff0800000000000002fefaffff0400000001000000780000003cfbffff080000000000000a1afbffff040000000000000054fbffff080000000000000a32fbffff04000000030000005c000000240000000400000078fbffff080000000000000256fbffff04000000010000006200000094fbffff100000000000000f080020000c0004000800000002000000030000000000000000000000010000000000000000000000c8fbffff0800000000000002a6fbffff040000000100000061000000e4fbffff0800000000000009c4ffffff080000000c000000010000006d00000004fcffff0800000000000002e2fbffff04000000010000007800000020fcffff100000000000000808000c000800040008000000080000000c000000010000007500000048fcffff080000000000000226fcffff04000000010000007800000020fcffff1000000000080a0020001c00180004000a0000000600000000000000070000000000000000000000080000000c0000000100000075000000a0fcffff08000000000000027efcffff040000000100000078000000bcfcffff080000000000001f9afcffff04000000d0fcffff0800000000000002aefcffff040000000100000078000000ecfcffff080000000000001ccafcffff0400000000fdffff0800000000000002defcffff0400000001000000780000001cfdffff080000000000001afafcffff0400000030fdffff08000000000000020efdffff0400000001000000780000004cfdffff08000000000000192afdffff0400000060fdffff08000000000000023efdffff0400000001000000780000007cfdffff08000000000000185afdffff0400000090fdffff08000000000000026efdffff040000000100000078000000acfdffff08000000000000178afdffff04000000c0fdffff08000000000000029efdffff040000000100000078000000dcfdffff0800000000000016bafdffff04000000f0fdffff0800000000000002cefdffff0400000001000000780000000cfeffff0800000000000015eafdffff0400000020feffff0800000000000002fefdffff0400000001000000780000003cfeffff08000000000000141afeffff0400000050feffff08000000000000022efeffff0400000001000000780000006cfeffff08000000000000134afeffff0400000080feffff08000000000000025efeffff0400000001000000780000009cfeffff080000000000000d7afeffff04000000b0feffff08000000000000028efeffff040000000100000078000000ccfeffff080000000000000caafeffff04000000e0feffff0800000000000002befeffff040000000100000078000000fcfeffff080000000000000bdafeffff0400000010ffffff0800000000000002eefeffff0400000001000000780000002cffffff08000000000000070affffff0400000040ffffff08000000000000021effffff0400000001000000780000005cffffff08000000000000063affffff0400000070ffffff08000000000000024effffff0400000001000000780000008cffffff08000000000000056affffff04000000a0ffffff08000000000000027effffff040000000100000078000000bcffffff08000000000000049affffff04000000d0ffffff0800000000000002aeffffff040000000100000078000000ecffffff0800000000000003caffffff0c00000008000c000b000400080000000800000000000002e6ffffff040000000100000078000000e0ffffff0c00000000020600080004000600000004000000010000006100000008000a000900040008000000080000000001020002000000"));
}

#[test]
fn rich_text_equality_follows_every_stored_field() {
    let mut records = every_text();
    records.extend(WRAPPERS.iter().map(|tag| wrap(*tag, "y")));
    records.extend([
        wrap(25, "y"),
        wrap(27, "y"),
        wrap(30, "y"),
        plain("b"),
        link("y", "u", Some((6, 7))),
        link("x", "v", Some((6, 7))),
        link("x", "u", Some((6, 8))),
        labelled(8, "y", "e", "m"),
        labelled(8, "x", "e", "n"),
        concat(vec![plain("a")]),
        labelled(13, "y", "p", "1"),
        labelled(13, "x", "p", "2"),
        picture(2, 2, 3),
        picture(1, 4, 3),
        labelled(15, "y", "n", "top"),
        labelled(15, "x", "n", "end"),
        tagged(16, vec![("l", s("a"))]),
        emoji(8, "ok"),
        emoji(9, "no"),
        mention("y", 5),
        mention("x", 6),
        date("y", 100, i(42)),
        date("x", 101, i(42)),
        date("x", 100, i(1)),
        text_button(button("go", open_url("v"), 0, 1)),
    ]);
    assert_equality_follows_content("text", &records);
}

#[test]
fn rich_text_decodes_missing_and_unknown_fields() {
    let inner = || ("t", words("x"));
    assert_decodes(
        "text",
        &[
            (vec![], tagged(0, vec![])),
            (tagged(99, vec![]), tagged(0, vec![])),
            (vec![("r", l(1)), ("s", s("a"))], tagged(0, vec![])),
            (tagged(1, vec![]), plain("")),
            (tagged(7, vec![inner(), ("w.n", i(6))]), link("x", "", None)),
            (tagged(7, vec![inner(), ("w.i", l(7))]), link("x", "", None)),
            (tagged(8, vec![inner()]), labelled(8, "x", "e", "")),
            (tagged(9, vec![]), concat(vec![])),
            (tagged(13, vec![inner()]), labelled(13, "x", "p", "")),
            (tagged(14, vec![]), picture(0, 0, 0)),
            (tagged(15, vec![inner()]), labelled(15, "x", "n", "")),
            (tagged(16, vec![]), tagged(16, vec![("l", s(""))])),
            (tagged(17, vec![]), emoji(0, "")),
            (tagged(26, vec![inner()]), mention("x", 0)),
            (tagged(28, vec![inner()]), date("x", 0, V::Nil)),
            (date("x", 1, i(63)), date("x", 1, i(1))),
            (date("x", 1, i(62)), date("x", 1, i(42))),
            (date("x", 1, i(0)), date("x", 1, i(0))),
        ],
    );
}

#[test]
fn unknown_flat_rich_text_kinds_are_empty() {
    super::require_linked_backend();
    let unknown = union_without_value(99);
    let out = tables(SUITE, "text", &[EMPTY_TABLE, &unknown]);
    let empty = hex(&tagged(0, vec![]));
    assert_eq!(out[0]["bytes"], empty.as_str());
    assert_eq!(out[1]["bytes"], empty.as_str());
}

fn actions() -> Vec<Rec> {
    let v = |tag: i32| ("v", i(tag));
    vec![
        vec![v(0)],
        open_url("u"),
        vec![v(2), ("p", i(1)), ("d", d(&[1, 2]))],
        vec![v(3)],
        vec![v(4)],
        vec![v(5), ("s", i(1)), ("q", s("q")), ("pt", i(5))],
        vec![v(6)],
        vec![v(7)],
        vec![v(8), ("u", s("u")), ("b", i(3))],
        vec![v(9), ("isq", i(1))],
        vec![v(10), ("peerId", l(5))],
        vec![v(11), ("u", s("u")), ("s", i(1))],
        vec![v(13), ("p", s("c"))],
        vec![v(14)],
    ]
}

fn all_buttons() -> Vec<Rec> {
    actions()
        .into_iter()
        .map(|action| button("b", action, -1, 0))
        .collect()
}

#[test]
fn page_buttons_keep_every_action_in_postbox() {
    assert_round_trip("button", &all_buttons());
    let colored: Vec<Rec> = [0, 1, 2]
        .iter()
        .map(|color| button("b", open_url("u"), *color, 1))
        .collect();
    assert_round_trip("button", &colored);
    let mut distinct = all_buttons();
    distinct.extend(colored);
    distinct.extend([
        button("c", open_url("u"), -1, 0),
        button("b", open_url("v"), -1, 0),
        button("b", open_url("u"), -1, 1),
    ]);
    assert_equality_follows_content("button", &distinct);
}

#[test]
fn page_buttons_decode_missing_and_unknown_fields() {
    let bare = |action: Rec| {
        let mut record = vec![("t", words("b"))];
        record.extend(action);
        record
    };
    let stored = |action: Rec| button("b", action, -1, 0);
    let v = |tag: i32| ("v", i(tag));
    assert_decodes(
        "button",
        &[
            (bare(vec![]), stored(vec![v(0)])),
            (bare(vec![v(99)]), stored(vec![v(0)])),
            (bare(vec![v(1)]), stored(open_url(""))),
            (
                bare(vec![v(2)]),
                stored(vec![v(2), ("p", i(0)), ("d", d(&[]))]),
            ),
            (
                bare(vec![v(5)]),
                stored(vec![v(5), ("s", i(0)), ("q", s("")), ("pt", i(0))]),
            ),
            (
                bare(vec![v(8)]),
                stored(vec![v(8), ("u", s("")), ("b", i(0))]),
            ),
            (bare(vec![v(9)]), stored(vec![v(9), ("isq", V::Nil)])),
            (
                bare(vec![v(9), ("isq", i(0))]),
                stored(vec![v(9), ("isq", i(0))]),
            ),
            (bare(vec![v(10)]), stored(vec![v(10), ("peerId", l(0))])),
            (
                bare(vec![v(11)]),
                stored(vec![v(11), ("u", s("")), ("s", i(0))]),
            ),
            (bare(vec![v(13)]), stored(vec![v(13), ("p", s(""))])),
            (
                button("b", vec![v(0)], 7, 2),
                button("b", vec![v(0)], -1, 1),
            ),
        ],
    );
    let out = run("button", &[bare(vec![v(12)])], &["bytes"]);
    assert_eq!(out["bytes"][0], json!("017405d70f10f90f0000000172000100000001730401000000620176000c0000000162000000000002707405c7ae8e8912000000016400000000000175056080ccc90000000001710001000000016300ffffffff016c0000000000"));
}

#[test]
fn a_flat_page_button_without_an_action_kind_is_an_error() {
    let out = run(
        "button",
        &[button("b", vec![("v", i(14))], -1, 0)],
        &["flat"],
    );
    assert_eq!(out["flat"][0], json!("0c00000008000c000800040008000000080000001c000000f0ffffff08000000000a02000200000008000a0009000400080000000c000000000206000800040006000000040000000100000062000000"));
    let stored = out["flat"][0].as_str().unwrap();
    assert_eq!(&stored[66..68], "0a");
    let typeless = format!("{}00{}", &stored[..66], &stored[68..]);
    let unknown = format!("{}63{}", &stored[..66], &stored[68..]);
    assert_eq!(
        tables(SUITE, "button", &[&typeless, &unknown]),
        json!(["error", "error"])
    );
}

#[test]
fn a_page_button_built_from_parts_is_not_a_link_by_default() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"made":"go"}));
    assert_eq!(out, hex(&button("go", vec![("v", i(7))], -1, 0)).as_str());
}
