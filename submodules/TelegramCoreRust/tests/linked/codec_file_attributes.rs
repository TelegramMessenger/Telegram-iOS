#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_file_attributes";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn pack(kind: i32) -> Rec {
    vec![("r", i(kind))]
}
fn id_pack() -> Rec {
    vec![("r", i(0)), ("i", l(5)), ("h", l(6))]
}
fn named_pack(name: &str) -> Rec {
    vec![("r", i(1)), ("n", s(name))]
}
fn dice_pack(emoji: &str) -> Rec {
    vec![("r", i(3)), ("e", s(emoji))]
}
fn mask() -> Rec {
    vec![
        ("n", i(2)),
        ("x", real(0.5)),
        ("y", real(-1.25)),
        ("z", real(2.0)),
    ]
}

#[test]
fn pack_references_round_trip_through_postbox_and_flat_tables() {
    for (record, fields, table) in [
        (id_pack(), json!({"id":{"id":5,"accessHash":6}}), "100000000000000008000c000b000400080000001000000000000001080014000c0004000800000006000000000000000500000000000000"),
        (named_pack("ab"), json!({"name":"ab"}), "0c00000008000a0009000400080000000c000000000206000800040006000000040000000200000061620000"),
        (pack(2), json!("animatedEmoji"), "0c00000008000a000900040008000000080000000003020002000000"),
        (dice_pack("🎯"), json!({"dice":"🎯"}), "0c00000008000a0009000400080000000c0000000004060008000400060000000400000004000000f09f8eaf00000000"),
        (pack(4), json!("animatedEmojiAnimations"), "0c00000008000a000900040008000000080000000005020002000000"),
        (pack(5), json!("premiumGifts"), "0c00000008000a000900040008000000080000000006020002000000"),
    ] {
        let out = run("pack", std::slice::from_ref(&record), &["fields", "bytes", "flat"]);
        assert_eq!(out["fields"], json!([fields]));
        assert_eq!(out["backFields"], json!([fields]));
        assert_eq!(out["bytes"], hexes(std::slice::from_ref(&record)));
        assert_eq!(out["back"], hexes(&[record]));
        assert_eq!(out["flat"], json!([table]));
    }
}

#[test]
fn ton_gift_packs_are_written_with_the_tag_that_reads_back_as_channel_status() {
    let out = run("pack", &[pack(7)], &["fields", "bytes", "flat"]);
    assert_eq!(out["fields"], json!(["tonGifts"]));
    assert_eq!(out["bytes"], hexes(&[pack(6)]));
    assert_eq!(
        out["flat"],
        json!(["0c00000008000a00090004000800000008000000000b020002000000"])
    );
    assert_eq!(out["backFields"], json!(["tonGifts"]));
    let out = run("pack", &[pack(6)], &["fields"]);
    assert_eq!(out["fields"], json!(["iconChannelStatusEmoji"]));
}

#[test]
fn pack_references_are_equal_only_to_the_same_case_and_payload() {
    let records = [
        id_pack(),
        with(&id_pack(), "i", l(7)),
        with(&id_pack(), "h", l(7)),
        named_pack("ab"),
    ];
    let out = run("pack", &records, &["same"]);
    assert_eq!(out["same"], json!([true, false, false, false]));
    for (first, second) in [
        (named_pack("ab"), named_pack("c")),
        (dice_pack("🎯"), dice_pack("🎲")),
        (pack(2), pack(4)),
        (pack(4), pack(5)),
        (pack(5), pack(2)),
        (pack(7), pack(2)),
        (pack(6), pack(2)),
    ] {
        let records = [first.clone(), second, first];
        let out = run("pack", &records, &["same"]);
        assert_eq!(out["same"], json!([true, false, true]));
    }
    let tables: Vec<String> = [3, 5, 6, 7, 8, 9, 10, 11].map(union_without_value).to_vec();
    let out = crate::common::invoke(SUITE, json!({ "packMatrix": tables }));
    assert_eq!(
        out,
        json!({
            "names":["animatedEmoji","animatedEmojiAnimations","premiumGifts","emojiGenericAnimations","iconStatusEmoji","iconTopicEmoji","iconChannelStatusEmoji","tonGifts"],
            "matrix":["10000000","01000000","00100000","00010000","00001000","00000100","00000010","00000001"]
        })
    );
    let out = tables_of(
        "pack",
        &[
            EMPTY_TABLE,
            &union_without_value(0),
            &union_without_value(99),
        ],
    );
    assert_eq!(out, json!(["error", "error", "error"]));
}

fn tables_of(kind: &str, inputs: &[&str]) -> Value {
    wire::tables(SUITE, kind, inputs)
}

#[test]
fn builtin_only_packs_encode_their_own_flat_member() {
    super::require_linked_backend();
    for (member, table) in [
        (
            7,
            "0c00000008000a000900040008000000080000000007020002000000",
        ),
        (
            8,
            "0c00000008000a000900040008000000080000000008020002000000",
        ),
        (
            9,
            "0c00000008000a000900040008000000080000000009020002000000",
        ),
        (
            10,
            "0c00000008000a00090004000800000008000000000a020002000000",
        ),
    ] {
        let input = union_without_value(member);
        let out = tables_of("packFlat", &[&input]);
        assert_eq!(out[0]["bytes"], table);
    }
}

#[test]
fn codable_pack_references_use_the_same_tags_and_default_dice() {
    let records = [
        id_pack(),
        named_pack("ab"),
        pack(2),
        dice_pack("🎯"),
        pack(4),
        pack(5),
    ];
    let out = run("packJson", &records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&records));
    let out = run("packJson", &[pack(3), pack(6), pack(7)], &["fields"]);
    assert_eq!(
        out["fields"],
        json!([{"dice":"🎲"},"iconChannelStatusEmoji","tonGifts"])
    );
    let out = run("pack", &[pack(3)], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[dice_pack("🎲")]));
    let empty = vec![];
    let out = run("pack", &[empty], &["bytes"]);
    assert_eq!(
        out["bytes"],
        hexes(&[vec![("r", i(0)), ("i", l(0)), ("h", l(0))]])
    );
}

#[test]
fn mask_coordinates_are_narrowed_to_single_precision() {
    let narrow = vec![
        ("n", i(1)),
        ("x", real(0.1)),
        ("y", real(0.2)),
        ("z", real(0.3)),
    ];
    let out = run("mask", &[narrow, vec![], mask()], &["bytes"]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            vec![
                ("n", i(1)),
                ("x", real(0.1f32 as f64)),
                ("y", real(0.2f32 as f64)),
                ("z", real(0.3f32 as f64)),
            ],
            vec![
                ("n", i(0)),
                ("x", real(0.0)),
                ("y", real(0.0)),
                ("z", real(0.0)),
            ],
            mask(),
        ])
    );
    let records = [
        mask(),
        with(&mask(), "n", i(3)),
        with(&mask(), "x", real(1.0)),
        with(&mask(), "y", real(1.0)),
        with(&mask(), "z", real(1.0)),
    ];
    let out = run("mask", &records, &["same"]);
    assert_eq!(out["same"], json!([true, false, false, false, false]));
}

fn video_attribute(metadata: V) -> Rec {
    vec![
        ("t", i(4)),
        ("dur", real(1.5)),
        ("w", i(3)),
        ("h", i(4)),
        ("f", i(1)),
        ("prs", V::Nil),
        ("ct", V::Nil),
        ("vc", V::Nil),
        ("dm", metadata),
    ]
}

fn attributes() -> Vec<(Rec, &'static str)> {
    vec![
        (vec![("t", i(0)), ("fn", s("a.tgs"))], "0c00000008000a0009000400080000000c0000000001060008000400060000000400000005000000612e746773000000"),
        (
            vec![("t", i(1)), ("dt", s("x")), ("pr", o("StickerPackReference", id_pack())), ("mc", o("StickerMaskCoords", mask()))],
            "0c00000008000a0009000400080000001000000000020a0010000c00080004000a0000001800000030000000540000000c00140010000c00080004000c000000000000400000a0bf0000003f0200000008000c000b000400080000001000000000000001080014000c00040008000000060000000000000005000000000000000100000078000000",
        ),
        (vec![("t", i(1)), ("dt", s("x")), ("pr", V::Nil), ("mc", V::Nil)], "0c00000008000a0009000400080000000c000000000206000800040006000000040000000100000078000000"),
        (vec![("t", i(2)), ("w", i(3)), ("h", i(4))], "0c00000008000c000b00040008000000100000000000000308000c0008000400080000000400000003000000"),
        (vec![("t", i(3))], "0c00000008000a000900040008000000080000000004020002000000"),
        (
            vec![("t", i(4)), ("dur", real(1.5)), ("w", i(3)), ("h", i(4)), ("f", i(11)), ("prs", i(128)), ("ct", real(2.5)), ("vc", s("av1")), ("dm", V::Nil)],
            "0c00000008000a000900040008000000180000000005120020001c001800140010000c0008000400120000001c00000000002040800000000b00000004000000030000000000c03f0300000061763100",
        ),
        (
            vec![("t", i(4)), ("dur", real(0.0)), ("w", i(0)), ("h", i(0)), ("f", i(0)), ("prs", V::Nil), ("ct", V::Nil), ("vc", V::Nil), ("dm", V::Nil)],
            "0c00000008000a000900040008000000080000000005020002000000",
        ),
        (
            vec![("t", i(5)), ("iv", i(1)), ("du", i(7)), ("ti", s("T")), ("pe", s("P")), ("wf", d(&[1, 2, 3]))],
            "0c00000008000a0009000400080000001400000000060e001800170010000c00080004000e00000014000000180000001c0000000700000000000001030000000102030001000000500000000100000054000000",
        ),
        (vec![("t", i(5)), ("iv", i(0)), ("du", i(0))], "0c00000008000a000900040008000000080000000006020002000000"),
        (vec![("t", i(6))], "0c00000008000a000900040008000000080000000007020002000000"),
        (vec![("t", i(7))], "0c00000008000a000900040008000000080000000008020002000000"),
        (vec![("t", i(8))], "0c00000008000a000900040008000000080000000009020002000000"),
        (vec![("t", i(9))], "0c00000008000a00090004000800000008000000000a020002000000"),
        (
            vec![("t", i(10)), ("ip", b(false)), ("sc", b(true)), ("dt", s("e")), ("pr", o("StickerPackReference", id_pack()))],
            "0800000000000000d8ffffff140000000000000b0c00100000000f00080004000c00000014000000380000000000000108000c000b000400080000001000000000000001080014000c00040008000000060000000000000005000000000000000100000065000000",
        ),
        (
            vec![("t", i(10)), ("ip", b(true)), ("sc", b(false)), ("dt", s("")), ("pr", V::Nil)],
            "0c00000008000a00090004000800000010000000000b0a000c000b00000004000a00000008000000000000010000000000000000",
        ),
    ]
}

#[test]
fn file_attributes_round_trip_through_postbox_and_byte_exact_flat_tables() {
    for (record, table) in attributes() {
        let out = run(
            "attribute",
            std::slice::from_ref(&record),
            &["bytes", "flat"],
        );
        assert_eq!(out["bytes"], hexes(std::slice::from_ref(&record)));
        assert_eq!(out["back"], hexes(std::slice::from_ref(&record)), "{table}");
        assert_eq!(out["flat"], json!([table]));
        let parsed = crate::common::invoke(SUITE, json!({"attributeData":[table]}));
        assert_eq!(parsed, hexes(&[record]));
    }
}

#[test]
fn file_attributes_compare_case_and_payload() {
    let records: Vec<Rec> = attributes().into_iter().map(|x| x.0).collect();
    let out = run("attribute", &records, &["same", "fields"]);
    let mut expected = vec![false; records.len()];
    expected[0] = true;
    assert_eq!(out["same"], json!(expected));
    assert_eq!(out["fields"][4], "Animated");
    assert_eq!(out["fields"][9], "HasLinkedStickers");
    assert_eq!(
        out["fields"][5],
        json!({"Video":{"duration":1.5,"size":{"width":3,"height":4},"flags":{"rawValue":11},"preloadSize":128,"coverTime":2.5,"videoCodec":"av1","displayMetadata":null}})
    );
    assert_eq!(
        out["fields"][7],
        json!({"Audio":{"isVoice":true,"duration":7,"title":"T","performer":"P","waveform":"010203"}})
    );
    assert_eq!(
        out["fields"][13],
        json!({"CustomEmoji":{"isPremium":false,"isSingleColor":true,"alt":"e","packReference":{"id":{"id":5,"accessHash":6}}}})
    );
}

#[test]
fn legacy_video_and_custom_emoji_records_take_defaults() {
    let old_video = vec![("t", i(4)), ("du", i(3))];
    let narrow = vec![("t", i(4)), ("dur", real(0.1)), ("ct", real(0.1))];
    let emoji = vec![("t", i(10))];
    let defaulted = |duration: f64, cover: V| {
        vec![
            ("t", i(4)),
            ("dur", real(duration)),
            ("w", i(0)),
            ("h", i(0)),
            ("f", i(0)),
            ("prs", V::Nil),
            ("ct", cover),
            ("vc", V::Nil),
            ("dm", V::Nil),
        ]
    };
    let narrowed = 0.1f32 as f64;
    let out = run("attribute", &[old_video, narrow, emoji, vec![]], &["bytes"]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            defaulted(3.0, V::Nil),
            defaulted(narrowed, real(narrowed)),
            vec![
                ("t", i(10)),
                ("ip", b(true)),
                ("sc", b(false)),
                ("dt", s("")),
                ("pr", V::Nil),
            ],
            vec![("t", i(0)), ("fn", s(""))],
        ])
    );
    let empty_tables = [
        EMPTY_TABLE,
        &union_without_value(0),
        &union_without_value(99),
    ];
    let out = tables_of("attribute", &empty_tables);
    assert_eq!(out, json!(["error", "error", "error"]));
    let out = crate::common::invoke(SUITE, json!({ "attributeData": [] }));
    assert_eq!(out, json!([]));
}

fn event(pts: i64, instant: bool, mut extra: Rec) -> Item {
    let mut record = vec![("p", l(pts)), ("i", b(instant))];
    record.append(&mut extra);
    ("Event", record)
}

fn events() -> Vec<Item> {
    let rect = |extra: Rec| {
        let mut record = vec![
            ("k", i(0)),
            ("x", i(1)),
            ("y", i(2)),
            ("w", i(3)),
            ("h", i(4)),
        ];
        record.extend(extra);
        record
    };
    vec![
        event(
            7,
            true,
            rect(vec![("sx", i(5)), ("sy", i(6)), ("sw", i(7)), ("sh", i(8))]),
        ),
        event(7, true, rect(vec![])),
        event(
            7,
            true,
            vec![("k", i(1)), ("sw", b(true)), ("pp", b(false))],
        ),
        event(7, true, vec![("k", i(2)), ("s", i(3))]),
        event(7, true, vec![("k", i(3)), ("mx", i(10)), ("my", i(11))]),
        event(7, true, vec![("k", i(4)), ("l", b(true)), ("b", b(false))]),
    ]
}

fn metadata(events: Vec<Item>) -> Rec {
    vec![("e", oa(events))]
}

#[test]
fn display_metadata_keeps_every_event_kind() {
    let out = run("display", &[metadata(events())], &["bytes", "fields"]);
    assert_eq!(out["bytes"], hexes(&[metadata(events())]));
    let event = |data: Value| json!({"pts":7,"isInstant":true,"data":data});
    let primary = json!({"x":1,"y":2,"w":3,"h":4});
    assert_eq!(
        out["fields"][0]["events"],
        json!([
            event(json!({"trackMap":{"primary":primary,"secondary":{"x":5,"y":6,"w":7,"h":8}}})),
            event(json!({"trackMap":{"primary":primary,"secondary":null}})),
            event(json!({"layout":{"swapped":true,"pip":false}})),
            event(json!({"shape":"squircle"})),
            event(json!({"pipMove":{"x":10,"y":11}})),
            event(json!({"pipCorner":{"left":true,"bottom":false}})),
        ])
    );
    let video = video_attribute(o("TelegramMediaVideoDisplayMetadata", metadata(events())));
    let out = run(
        "attribute",
        std::slice::from_ref(&video),
        &["bytes", "flat"],
    );
    assert_eq!(out["bytes"], hexes(std::slice::from_ref(&video)));
    assert_eq!(out["back"], hexes(&[video]));
}

#[test]
fn an_unknown_event_or_an_empty_list_drops_display_metadata() {
    for unknown in [
        event(1, false, vec![("k", i(5))]),
        event(1, false, vec![]),
        event(1, false, vec![("k", i(2)), ("s", i(4))]),
        event(1, false, vec![("k", i(2))]),
    ] {
        let mut list = events();
        list.push(unknown);
        let out = run("display", &[metadata(list)], &["bytes"]);
        assert_eq!(out["bytes"], hexes(&[metadata(vec![])]));
    }
    let out = run("display", &[vec![]], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[metadata(vec![])]));
    let empty = video_attribute(o("TelegramMediaVideoDisplayMetadata", metadata(vec![])));
    let out = run("attribute", &[empty], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[video_attribute(V::Nil)]));
}

#[test]
fn flat_display_events_with_unknown_kind_shape_or_missing_rectangle_drop_metadata() {
    let layout = event(
        0x1122334455,
        false,
        vec![("k", i(1)), ("sw", b(true)), ("pp", b(true))],
    );
    let shape = event(0x1122334455, false, vec![("k", i(2)), ("s", i(3))]);
    let video =
        |item: Item| video_attribute(o("TelegramMediaVideoDisplayMetadata", metadata(vec![item])));
    let layout_table = "100000000000000008000c000b000400080000001c0000000000000514001800140010000c000800000000000000040014000000140000000100000004000000030000000000c03f01000000180000000000120014000c000000080000000000070006001200000000000101010000005544332211000000";
    let shape_table = "100000000000000008000c000b000400080000001c0000000000000514001800140010000c000800000000000000040014000000140000000100000004000000030000000000c03f0100000018000000140014000c0000000800000000000000000004001400000003000000020000005544332211000000";
    for (item, table) in [(layout, layout_table), (shape, shape_table)] {
        let record = video(item);
        let out = run("attribute", std::slice::from_ref(&record), &["flat"]);
        assert_eq!(out["flat"], json!([table]));
        assert_eq!(out["back"], hexes(&[record]));
    }
    let unknown_kind = layout_table.replace(
        "0101010000005544332211000000",
        "0101090000005544332211000000",
    );
    let no_rectangle = layout_table.replace(
        "0101010000005544332211000000",
        "0101000000005544332211000000",
    );
    let unknown_shape = shape_table.replace(
        "03000000020000005544332211000000",
        "09000000020000005544332211000000",
    );
    let out = tables_of("attribute", &[&unknown_kind, &no_rectangle, &unknown_shape]);
    let dropped = hex(&video_attribute(V::Nil));
    for index in 0..3 {
        assert_eq!(out[index]["bytes"], dropped, "{index}");
    }
}
