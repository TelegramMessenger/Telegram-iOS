#[path = "codec_block_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::*;
use serde_json::json;
use wire::*;

const SUITE: &str = "linked-codec_blocks";

fn every_block() -> Vec<Rec> {
    let mut all = vec![tagged(0, vec![])];
    all.extend([1, 2, 4, 5, 6, 8, 23, 30].map(|tag| text_block(tag, "x")));
    all.extend([
        author_date("a", 100),
        heading("x", 2),
        formula("a+b"),
        preformatted("x", Some("swift")),
        preformatted("x", None),
        tagged(9, vec![]),
        anchor("top"),
        list_block(
            vec![
                text_item("a", Some("1"), Some(1)),
                text_item("b", None, Some(2)),
                blocks_item(vec![paragraph("c")], None, None),
                vec![],
            ],
            1,
        ),
        list_block(vec![blocks_item(vec![], Some("2"), Some(2))], 0),
        quote(vec![paragraph("q")], "c", None),
        quote(vec![], "c", Some(1)),
        quote(vec![paragraph("q"), tagged(9, vec![])], "c", Some(0)),
        pull_quote("q", "c"),
        image(1, "i", Some("u"), Some(7), 1),
        image(2, "i", None, None, 0),
        video(3, "v", [1, 0, 1]),
        cover(paragraph("under")),
        embed(EMBED),
        embed(Embed {
            cover: None,
            url: None,
            html: None,
            size: None,
            stretch: 0,
            scroll: 0,
            ..EMBED
        }),
        post(POST),
        post(Post {
            avatar: None,
            ..POST
        }),
        gallery(19, vec![paragraph("g")], "collage"),
        gallery(20, vec![paragraph("g")], "slides"),
        banner(None),
        banner(Some("news")),
        attachment(22, 4, "audio"),
        attachment(32, 5, "document"),
        table(
            "t",
            vec![
                cell(Some("c"), 1, [1, 1], [2, 3]),
                cell(None, 0, [2, 2], [0, 0]),
            ],
            [1, 0, 1],
        ),
        details("d", "body", 1),
        related("more", vec![article(ARTICLE), article(BARE_ARTICLE)]),
        map([1.5, -2.25], 12, [30, 40], "m"),
        button_row(1, vec![page_button("b", vec![("v", i(7))], 2, 0)]),
    ]);
    all
}

#[test]
fn every_block_kind_keeps_its_postbox_bytes() {
    assert_round_trip("block", &every_block());
}

#[test]
fn every_block_kind_keeps_its_flatbuffers_bytes() {
    let all = gallery(19, every_block(), "all");
    let out = run("block", std::slice::from_ref(&all), &["flat"]);
    assert_eq!(out["back"], hexes(&[all]));
    assert_eq!(out["flat"][0], json!("0400000020efffff0800000000000015acf0ffff0800000048000000b8f0ffff080000002000000044efffff08000000000000022aefffff04000000020000006279000060efffff080000000000000246efffff0400000003000000616c6c0029000000c4100000841000004810000014100000e00f0000ac0f0000780f0000440f0000100f0000d00e0000980e0000780e0000340e0000000e0000ec0d0000cc0d0000b40c00006c0c0000f40b0000a80b0000200b0000cc0a0000340a0000bc09000040090000f408000054080000ec070000040700003006000094050000f8040000e40400000c040000980300001c03000058020000d8010000ec000000640000000400000024f0ffff0800000000000020b0f1ffff01000000040000000100000004000000faf2ffff02000000080000001400000054f0ffff080000000000000612f0ffff64f0ffff08000000000000024af0ffff04000000010000006200000044f0ffff14000000001c0e0028001c0014001000080004000e000000240000001e000000280000000c00000000000000000002c0000000000000f83f0000000040f2ffff0800000020000000ccf0ffff0800000000000002b2f0ffff040000000200000062790000e8f0ffff0800000000000002cef0ffff04000000010000006d00000004f1ffff080000000000001b90f2ffff08000000b4000000020000005000000018000000000012001c0018000800000000000000000004001200000000000080060000000000000007000000000000000400000001000000750012003c003800240020001c000c000800040012000000640000003400000000000000000000000300000000000000280000002c00000006000000000000000700000000000000000000001c0000000100000061000000010000007300000001000000740000000100000075000000ccf1ffff0800000000000002b2f1ffff04000000040000006d6f726500000000b0f1ffff10000000001a0a0010000c00080007000a000000000000010800000040000000010000000400000018f2ffff0800000000000007fef1ffff040000002cf2ffff080000000000000212f2ffff0400000004000000626f6479000000004cf2ffff080000000000000232f2ffff0400000001000000640000002cf2ffff1400000000190e0010000c0008000700000006000e000000000001010800000080000000010000000400000072f2ffff040000000200000030000000100000000c000c0000000000080004000c000000020000000200000010001c001800170010000c000800040010000000030000000200000001000000010000000000000104000000f0f2ffff0800000000000002d6f2ffff0400000001000000630000000cf3ffff0800000000000002f2f2ffff04000000010000007400000028f3ffff10000000000000210800180008000400080000001400000005000000000000000500000000000000d4f4ffff080000002000000060f3ffff080000000000000246f3ffff0400000002000000627900007cf3ffff080000000000000262f3ffff0400000008000000646f63756d656e7400000000a0f3ffff080000000000001108faffff18000000050000000000000004000000000000000000000048f5ffff0800000020000000d4f3ffff0800000000000002baf3ffff040000000200000062790000f0f3ffff0800000000000002d6f3ffff0400000005000000617564696f00000010f4ffff0800000000000017f6f3ffff3800000034004c003c0038003400000030000000000000002c00000000000000000000002800000000001c0000001400000010000c0004003400000000000000000000800000008000000080000000000000008000000000000000800000000040000000200000003c000000280000003800000002000000000000000700000000000000a4f4ffff080000000000000162f4ffff040000006e6577730000000000000000000000008cf4ffff0c000000000106000c000400060000004600000000000000e4f4ffff0800000000000017a2f4fffff4f4ffff080000000000001680f6ffff080000004c0000008cf6ffff080000002000000018f5ffff0800000000000002fef4ffff04000000020000006279000034f5ffff08000000000000021af5ffff0400000006000000736c69646573000001000000040000005cf5ffff080000000000000742f5ffff0400000070f5ffff080000000000000256f5ffff0400000001000000670000008cf5ffff080000000000001518f7ffff080000004c00000024f7ffff0800000020000000b0f5ffff080000000000000296f5ffff040000000200000062790000ccf5ffff0800000000000002b2f5ffff0400000007000000636f6c6c616765000100000004000000f4f5ffff0800000000000007daf5ffff0400000008f6ffff0800000000000002eef5ffff040000000100000067000000e8f5ffff1800000000141200280024001400000010000c000800040012000000240000006400000064000000940000000600000000000000070000000000000088000000e8f7ffff080000002000000074f6ffff08000000000000025af6ffff04000000020000006279000090f6ffff080000000000000276f6ffff0400000001000000650000000100000004000000b4f6ffff08000000000000079af6ffff04000000c8f6ffff0800000000000002aef6ffff04000000010000007000000001000000610000000100000075000000b8f6ffff18000000001412003c0038002400140010000c000800040012000000380000007800000064000000a800000000000000000000000200000000000000060000000000000007000000000000000000000088000000ccf8ffff080000002000000058f7ffff08000000000000023ef7ffff04000000020000006279000074f7ffff08000000000000025af7ffff040000000100000065000000010000000400000098f7ffff08000000000000077ef7ffff04000000acf7ffff080000000000000292f7ffff04000000010000007000000001000000610000000100000075000000d8f7ffff14000000000000130c00080000000000000004000c0000000400000078f9ffff080000002000000004f8ffff0800000000000002eaf7ffff04000000020000006279000020f8ffff080000000000000206f8ffff04000000010000006500000000f8ffff18000000001312002c00280024001c0018001700160004001200000000000000000000000800000000000000000001011400000003000000040000004c0000005000000004faffff080000002000000090f8ffff080000000000000276f8ffff040000000200000062790000acf8ffff080000000000000292f8ffff04000000010000006500000001000000680000000100000075000000d8f8ffff0800000000000012bef8ffff04000000ecf8ffff0800000000000007d2f8ffff0400000000f9ffff0800000000000002e6f8ffff0400000005000000756e646572000000e4f8ffff1400000000100e001c000c0008000700000006000e000000000001011400000005000000000000000300000000000000d4faffff080000002000000060f9ffff080000000000000246f9ffff0400000002000000627900007cf9ffff080000000000000262f9ffff04000000010000007600000098f9ffff100000000000000f08001c00080004000800000018000000000000000000000002000000000000000000000048fbffff0800000020000000d4f9ffff0800000000000002baf9ffff040000000200000062790000f0f9ffff0800000000000002d6f9ffff040000000100000069000000d0f9ffff14000000000f0e00300020001c001800080007000e0000000000000106000000000000000700000000000000180000001c000000000000000000000001000000000000000100000075000000dcfbffff080000002000000068faffff08000000000000024efaffff04000000020000006279000084faffff08000000000000026afaffff040000000100000069000000a0faffff080000000000000e2cfcffff0800000020000000b8faffff08000000000000029efaffff040000000100000063000000d4faffff0800000000000002bafaffff040000000100000071000000f0faffff080000000000000d7cffffff0000000008000000200000000cfbffff0800000000000002f2faffff04000000010000006300000002000000180000000400000034fbffff080000000000000af2faffff44fbffff08000000000000072afbffff0400000058fbffff08000000000000023efbffff04000000010000007100000074fbffff140000000000000d0c001000000008000c0007000c0000000000000108000000200000009cfbffff080000000000000282fbffff0400000001000000630000000000000080fbffff10000000000d0a000c000000040008000a0000000800000020000000dcfbffff0800000000000002c2fbffff040000000100000063000000010000000400000000fcffff0800000000000007e6fbffff0400000014fcffff0800000000000002fafbffff04000000010000007100000030fcffff080000000000000c16fcffff0400000001000000040000004cfcffff08000000000000020effffff02000000080000000c00000001000000320000000000000074fcffff100000000000000c08000c000800070008000000000000010400000004000000a8000000680000001800000004000000a8fcffff080000000000000366fcffffb8fcffff08000000000000029efcffff040000000100000004000000d4fcffff0800000000000007bafcffff04000000e8fcffff0800000000000002cefcffff040000000100000063000000c8fcffff1000000000010a000c000800000004000a000000020000000400000024fdffff08000000000000020afdffff04000000010000006200000004fdffff1000000000010a0010000c00080004000a00000001000000080000000c00000001000000310000006cfdffff080000000000000252fdffff04000000010000006100000088fdffff080000000000000b6efdffff0400000003000000746f7000a4fdffff080000000000000a62fdffffb4fdffff08000000000000089afdffff04000000c8fdffff0800000000000002aefdffff040000000100000078000000e4fdffff080000000000000870ffffff080000001000000005000000737769667400000008feffff0800000000000002eefdffff04000000010000007800000024feffff080000000000001e0afeffff0400000003000000612b620040feffff080000000000001dccffffff020000000400000058feffff08000000000000023efeffff04000000010000007800000074feffff100000000000000408000c000800040008000000640000000400000094feffff08000000000000027afeffff040000000100000061000000b0feffff080000000000001f96feffff04000000c4feffff0800000000000002aafeffff040000000100000078000000e0feffff0800000000000018c6feffff04000000f4feffff0800000000000002dafeffff04000000010000007800000010ffffff0800000000000009f6feffff0400000024ffffff08000000000000020affffff04000000010000007800000040ffffff080000000000000726ffffff0400000054ffffff08000000000000023affffff04000000010000007800000070ffffff080000000000000656ffffff0400000084ffffff08000000000000026affffff040000000100000078000000a0ffffff080000000000000586ffffff04000000b4ffffff08000000000000029affffff040000000100000078000000d0ffffff0800000000000003b6ffffff04000000e4ffffff0800000000000002caffffff04000000010000007800000008000c000b000400080000000800000000000002eeffffff04000000e0ffffff0c00000000020600080004000600000004000000010000007800000008000a000900040008000000080000000001020002000000"));
}

#[test]
fn flat_page_buttons_turn_keyboard_only_actions_into_disabled() {
    let mut buttons: Vec<Rec> = actions()
        .into_iter()
        .map(|action| page_button("b", action, -1, 0))
        .collect();
    buttons.push(page_button("b", vec![("v", i(9)), ("isq", V::Nil)], 2, 1));
    let row = button_row(0, buttons.clone());
    let out = run("block", std::slice::from_ref(&row), &["flat"]);
    assert_eq!(out["flat"][0], json!("040000002cfcffff0800000000000020defbffff040000000f000000e8030000900300003c03000000030000c40200006c02000030020000f4010000a80100006c01000024010000d80000009000000054000000100000000c00140010000c00080007000c00000000000001020000000800000014000000a0fcffff080000000000000a6afcffffb0fcffff080000000000000262fcffff040000000100000062000000a8fcffff0800000014000000d8fcffff080000000000000aa2fcffffe8fcffff08000000000000029afcffff040000000100000062000000e0fcffff080000002000000010fdffff0800000000000009c2fcffff0400000001000000630000002cfdffff0800000000000002defcffff04000000010000006200000024fdffff080000002400000054fdffff0800000000000003c0fdffff0000000104000000010000007500000074fdffff080000000000000226fdffff0400000001000000620000006cfdffff080000002000000054fdffff0c000000000806000c000400060000000500000000000000b8fdffff08000000000000026afdffff040000000100000062000000b0fdffff0800000014000000e0fdffff080000000000000aaafdfffff0fdffff0800000000000002a2fdffff040000000100000062000000e8fdffff080000002400000018feffff080000000000000200feffff0300000004000000010000007500000038feffff0800000000000002eafdffff04000000010000006200000030feffff080000001400000060feffff08000000000000062afeffff70feffff080000000000000222feffff04000000010000006200000068feffff080000001400000098feffff080000000000000562feffffa8feffff08000000000000025afeffff040000000100000062000000a0feffff080000003000000088feffff1000000000070a0010000c000b0004000a0000000500000000000001040000000100000071000000fcfeffff0800000000000002aefeffff040000000100000062000000f4feffff080000001400000024ffffff080000000000000aeefeffff34ffffff0800000000000002e6feffff0400000001000000620000002cffffff08000000140000005cffffff080000000000000a26ffffff6cffffff08000000000000021effffff04000000010000006200000064ffffff080000002c00000094ffffff100000000000000408000c00080007000800000000000001040000000200000001020000bcffffff08000000000000026effffff040000000100000062000000b4ffffff0800000028000000e4ffffff080000000000000196ffffff04000000010000007500000008000c000b000400080000000800000000000002baffffff04000000010000006200000008000c000800040008000000080000001c000000f0ffffff08000000000a02000200000008000a0009000400080000000c000000000206000800040006000000040000000100000062000000"));
    for (index, color, is_link) in [(0, -1, 0), (3, -1, 0), (4, -1, 0), (9, -1, 0), (14, 2, 1)] {
        buttons[index] = page_button("b", vec![("v", i(14))], color, is_link);
    }
    assert_eq!(out["back"], hexes(&[button_row(0, buttons)]));
}

#[test]
fn block_equality_follows_every_stored_field() {
    let mut records = every_block();
    records.extend([1, 2, 4, 5, 6, 8, 23, 30].map(|tag| text_block(tag, "y")));
    records.extend([
        author_date("b", 100),
        author_date("a", 101),
        heading("y", 2),
        heading("x", 4),
        formula("a-b"),
        preformatted("y", Some("swift")),
        preformatted("x", Some("rust")),
        anchor("end"),
        list_block(vec![text_item("a", Some("1"), Some(1))], 1),
        list_block(vec![text_item("a", Some("1"), Some(1))], 0),
        quote(vec![paragraph("z")], "c", None),
        quote(vec![paragraph("q")], "d", None),
        quote(vec![paragraph("q")], "c", Some(0)),
        pull_quote("r", "c"),
        pull_quote("q", "d"),
        image(9, "i", Some("u"), Some(7), 1),
        image(1, "j", Some("u"), Some(7), 1),
        image(1, "i", Some("v"), Some(7), 1),
        image(1, "i", Some("u"), Some(8), 1),
        image(1, "i", Some("u"), Some(7), 0),
        video(9, "v", [1, 0, 1]),
        video(3, "w", [1, 0, 1]),
        video(3, "v", [0, 0, 1]),
        video(3, "v", [1, 1, 1]),
        video(3, "v", [1, 0, 0]),
        cover(paragraph("over")),
        embed(Embed {
            cover: Some(9),
            ..EMBED
        }),
        embed(Embed {
            url: Some("v"),
            ..EMBED
        }),
        embed(Embed {
            html: Some("i"),
            ..EMBED
        }),
        embed(Embed {
            size: Some((3, 5)),
            ..EMBED
        }),
        embed(Embed { text: "f", ..EMBED }),
        embed(Embed {
            stretch: 0,
            ..EMBED
        }),
        embed(Embed { scroll: 0, ..EMBED }),
        post(Post {
            avatar: Some(3),
            ..POST
        }),
        post(Post { url: "v", ..POST }),
        post(Post { page: 8, ..POST }),
        post(Post {
            author: "b",
            ..POST
        }),
        post(Post { date: 101, ..POST }),
        post(Post { body: "r", ..POST }),
        post(Post { text: "f", ..POST }),
        gallery(19, vec![paragraph("h")], "collage"),
        gallery(19, vec![paragraph("g")], "other"),
        gallery(20, vec![paragraph("h")], "slides"),
        gallery(20, vec![paragraph("g")], "other"),
        banner(Some("other")),
        attachment(22, 9, "audio"),
        attachment(22, 4, "other"),
        attachment(32, 9, "document"),
        attachment(32, 5, "other"),
        table("u", vec![], [1, 0, 1]),
        table("t", vec![], [1, 0, 1]),
        table("t", vec![], [0, 0, 1]),
        table("t", vec![], [1, 1, 1]),
        table("t", vec![], [1, 0, 0]),
        details("e", "body", 1),
        details("d", "other", 1),
        details("d", "body", 0),
        related("less", vec![article(ARTICLE), article(BARE_ARTICLE)]),
        related("more", vec![article(ARTICLE)]),
        map([1.0, -2.25], 12, [30, 40], "m"),
        map([1.5, -2.0], 12, [30, 40], "m"),
        map([1.5, -2.25], 13, [30, 40], "m"),
        map([1.5, -2.25], 12, [31, 40], "m"),
        map([1.5, -2.25], 12, [30, 40], "n"),
        button_row(2, vec![page_button("b", vec![("v", i(7))], 2, 0)]),
        button_row(1, vec![page_button("c", vec![("v", i(7))], 2, 0)]),
    ]);
    assert_equality_follows_content("block", &records);
}

#[test]
fn old_block_records_are_rewritten_in_the_current_layout() {
    let legacy_list = |mut extra: Vec<(&'static str, V)>| {
        extra.insert(0, ("l", list("RichText", vec![plain("a"), plain("b")])));
        tagged(11, extra)
    };
    let upgraded = vec![text_item("a", None, None), text_item("b", None, None)];
    let with_legacy_caption = |record: Rec| {
        record
            .into_iter()
            .map(|(key, value)| match key {
                "mc" => ("c", words("old")),
                _ => (key, value),
            })
            .collect::<Rec>()
    };
    let bare_caption = |record: Rec| {
        with(
            &record,
            "mc",
            o(
                "InstantPageCaption",
                vec![("t", words("old")), ("c", o("RichText", tagged(0, vec![])))],
            ),
        )
    };
    let legacy_quote = |collapsed: Option<i32>| {
        let mut record = tagged(12, vec![("c", words("c")), ("t", words("q"))]);
        if let Some(collapsed) = collapsed {
            record.push(("qcol", i(collapsed)));
        }
        record
    };
    let picture = image(1, "i", None, None, 0);
    let place = map([1.0, 2.0], 3, [4, 5], "m");
    assert_decodes(
        "block",
        &[
            (legacy_list(vec![]), list_block(upgraded.clone(), 1)),
            (legacy_list(vec![("o", i(0))]), list_block(upgraded, 0)),
            (tagged(11, vec![]), list_block(vec![], 1)),
            (with_legacy_caption(picture.clone()), bare_caption(picture)),
            (with_legacy_caption(place.clone()), bare_caption(place)),
            (legacy_quote(None), quote(vec![paragraph("q")], "c", None)),
            (
                legacy_quote(Some(2)),
                quote(vec![paragraph("q")], "c", Some(1)),
            ),
            (tagged(28, vec![("t", words("x"))]), heading("x", 3)),
            (tagged(7, vec![("t", words("x"))]), preformatted("x", None)),
            (tagged(31, vec![]), button_row(0, vec![])),
            (button_row(9, vec![]), button_row(0, vec![])),
            (tagged(99, vec![]), tagged(0, vec![])),
            (vec![], tagged(0, vec![])),
        ],
    );
    let zero_page = with(&with(&post(POST), "w.n", i(0)), "w.i", l(0));
    assert_decodes(
        "block",
        &[(without(&post(POST), &["w.n", "w.i"]), zero_page)],
    );
}

const LEGACY_QUOTE: &str = "0c00000008000c0004000800080000000d0000000c00000008000c000400080008000000100000002000000008000c000400080008000000020000002000000008000c000400080008000000020000001c000000060008000400000008000000140000000600080004000000080000000c00000001000000710000000100000063000000";
const TEXTLESS_QUOTE: &str = "0c00000008000c0004000800080000000d0000000c0000000800080000000400080000000c00000008000c000400080008000000020000000c000000060008000400000008000000040000000100000063000000";

#[test]
fn a_flat_quote_with_only_legacy_text_becomes_a_paragraph() {
    super::require_linked_backend();
    let out = tables(SUITE, "block", &[LEGACY_QUOTE, TEXTLESS_QUOTE]);
    let upgraded = quote(vec![paragraph("q")], "c", None);
    assert_eq!(out[0]["bytes"], hex(&upgraded).as_str());
    assert_eq!(out[1]["bytes"], hex(&quote(vec![], "c", None)).as_str());
}

#[test]
fn a_flat_block_without_a_kind_is_an_error() {
    super::require_linked_backend();
    let unknown = union_without_value(99);
    assert_eq!(
        tables(SUITE, "block", &[EMPTY_TABLE, &unknown]),
        json!(["error", "error"])
    );
}

#[test]
fn a_built_post_embed_without_a_webpage_keeps_it_absent() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"made":"post"}));
    let record = post(Post {
        avatar: None,
        url: "u",
        page: 0,
        author: "a",
        date: 1,
        body: "",
        text: "",
    });
    let record = with(&record, "w.n", V::Nil);
    let record = with(&record, "w.i", V::Nil);
    let record = with(&record, "b", oa(vec![]));
    let empty = |key: &'static str| (key, o("RichText", tagged(0, vec![])));
    let record = with(
        &record,
        "mc",
        o("InstantPageCaption", vec![empty("t"), empty("c")]),
    );
    assert_eq!(out, hex(&record).as_str());
}
