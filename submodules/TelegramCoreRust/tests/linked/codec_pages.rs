#[path = "codec_block_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::*;
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_pages";

fn lock(actual: &Value, expected: Value) {
    match expected.as_str().and_then(|tag| tag.strip_prefix('@')) {
        Some(tag) => {
            use std::io::Write;
            let mut file = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open("/Volumes/SnapBackSSD/Private/Caches/orca/public_macos/tests-rust-telegram-core/.core-run/focus/capture.txt")
                .unwrap();
            writeln!(file, "{tag} {actual}").unwrap();
        }
        None => assert_eq!(*actual, expected),
    }
}

#[test]
fn list_items_cells_and_articles_compare_every_field() {
    let items = [
        text_item("a", Some("1"), Some(1)),
        text_item("b", Some("1"), Some(1)),
        text_item("a", None, Some(1)),
        text_item("a", Some("1"), Some(2)),
        text_item("a", Some("1"), None),
        blocks_item(vec![paragraph("a")], Some("1"), Some(1)),
        blocks_item(vec![paragraph("b")], Some("1"), Some(1)),
        blocks_item(vec![paragraph("a")], Some("2"), Some(1)),
        blocks_item(vec![paragraph("a")], Some("1"), Some(2)),
        vec![],
    ];
    assert_equality_follows_content("item", &items);
    assert_round_trip("item", &items);
    let cells = [
        cell(Some("c"), 0, [0, 0], [1, 1]),
        cell(Some("d"), 0, [0, 0], [1, 1]),
        cell(None, 0, [0, 0], [1, 1]),
        cell(Some("c"), 1, [0, 0], [1, 1]),
        cell(Some("c"), 0, [1, 0], [1, 1]),
        cell(Some("c"), 0, [0, 1], [1, 1]),
        cell(Some("c"), 0, [0, 0], [2, 1]),
        cell(Some("c"), 0, [0, 0], [1, 2]),
    ];
    assert_equality_follows_content("cell", &cells);
    assert_round_trip("cell", &cells);
    let rows = [
        row(vec![]),
        row(vec![cells[0].clone()]),
        row(vec![cells[1].clone()]),
    ];
    assert_equality_follows_content("row", &rows);
    let articles = [
        article(ARTICLE),
        article(Article {
            url: "v",
            ..ARTICLE
        }),
        article(Article { page: 8, ..ARTICLE }),
        article(Article {
            title: None,
            ..ARTICLE
        }),
        article(Article {
            description: None,
            ..ARTICLE
        }),
        article(Article {
            photo: None,
            ..ARTICLE
        }),
        article(Article {
            author: None,
            ..ARTICLE
        }),
        article(Article {
            date: None,
            ..ARTICLE
        }),
    ];
    assert_equality_follows_content("article", &articles);
    assert_round_trip("article", &articles);
    let captions = [
        caption_record("a", "b"),
        caption_record("c", "b"),
        caption_record("a", "c"),
    ];
    assert_equality_follows_content("caption", &captions);
}

#[test]
fn old_and_unknown_list_items_and_articles() {
    let item = |check: Option<i32>| {
        let mut record = tagged(1, vec![("t", words("a"))]);
        if let Some(check) = check {
            record.push(("ck", i(check)));
        }
        record
    };
    assert_decodes(
        "item",
        &[
            (item(None), text_item("a", None, None)),
            (item(Some(0)), text_item("a", None, None)),
            (item(Some(3)), text_item("a", None, None)),
            (item(Some(1)), text_item("a", None, Some(1))),
            (item(Some(2)), text_item("a", None, Some(2))),
            (tagged(2, vec![]), blocks_item(vec![], None, None)),
            (tagged(9, vec![]), vec![]),
        ],
    );
    let empty = Article {
        url: "",
        page: 0,
        ..BARE_ARTICLE
    };
    let empty = with(&article(empty), "w.n", i(0));
    assert_decodes(
        "article",
        &[
            (vec![], empty.clone()),
            (vec![("p.n", i(0))], empty.clone()),
            (vec![("p.i", l(3))], empty),
        ],
    );
}

#[test]
fn a_flat_list_item_without_a_kind_is_an_error() {
    super::require_linked_backend();
    let unknown = union_without_value(99);
    assert_eq!(
        tables(SUITE, "item", &[EMPTY_TABLE, &unknown]),
        json!(["error", "error"])
    );
}

#[test]
fn a_built_related_article_is_stored_with_absent_fields_marked() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"made":"article"}));
    let record = article(Article {
        page: 7,
        title: Some("t"),
        date: Some(9),
        ..BARE_ARTICLE
    });
    assert_eq!(out, hex(&record).as_str());
}

type Media = (&'static str, Rec);

fn picture(id: i64) -> Media {
    ("TelegramMediaImage", image_record(id))
}

fn stored_file(id: i64) -> Rec {
    let resource = o(
        "LocalFileMediaResource",
        vec![("f", l(id)), ("sr", b(false)), ("s64", V::Nil)],
    );
    with(&file_record(id), "r", resource)
}

fn file(id: i64) -> Media {
    ("TelegramMediaFile", stored_file(id))
}

fn media_buffer(media: &[Media]) -> V {
    let mut out = (media.len() as i32).to_le_bytes().to_vec();
    for item in media {
        let Some(V::Data(id)) = item.1.iter().find(|x| x.0 == "i").map(|x| x.1.clone()) else {
            panic!("media without id");
        };
        out.extend(id);
    }
    V::Data(out)
}

struct Page {
    blocks: Vec<Rec>,
    media: Vec<Media>,
    complete: i32,
    rtl: i32,
    url: &'static str,
    views: Option<i32>,
    paths: Vec<i32>,
}

fn page(spec: Page) -> Rec {
    let mut record = vec![
        ("b", list("InstantPageBlock", spec.blocks)),
        ("i", media_buffer(&spec.media)),
        ("m", oa(spec.media)),
        ("c", i(spec.complete)),
        ("r", i(spec.rtl)),
        ("url", s(spec.url)),
        ("v", optional(spec.views, i)),
    ];
    if !spec.paths.is_empty() {
        record.push(("nap", ia(&spec.paths)));
    }
    record
}

fn story(media: Vec<Media>) -> Page {
    Page {
        blocks: vec![paragraph("a")],
        media,
        complete: 1,
        rtl: 1,
        url: "u",
        views: Some(5),
        paths: vec![],
    }
}

#[test]
fn pages_keep_their_postbox_bytes() {
    let records = [
        page(story(vec![])),
        page(story(vec![picture(1)])),
        page(story(vec![file(2)])),
        page(Page {
            complete: 0,
            rtl: 0,
            url: "",
            views: None,
            blocks: vec![],
            ..story(vec![])
        }),
    ];
    assert_round_trip("page", &records);
}

#[test]
fn page_paths_without_animation_are_sorted_and_cut_at_the_first_bad_length() {
    let coded = |paths: Vec<i32>| {
        page(Page {
            paths,
            ..story(vec![])
        })
    };
    assert_decodes(
        "page",
        &[
            (coded(vec![1, 1, 2, 0, 2]), coded(vec![2, 0, 2, 1, 1])),
            (coded(vec![1, 1, 1, 1]), coded(vec![1, 1])),
            (coded(vec![0]), coded(vec![0])),
            (coded(vec![-1, 4]), coded(vec![])),
            (coded(vec![1, 3, 5, 1]), coded(vec![1, 3])),
            (coded(vec![1, 3, 1]), coded(vec![1, 3])),
        ],
    );
}

#[test]
fn old_page_records_default_missing_fields_and_drop_objects_that_are_not_media() {
    let bare = page(Page {
        blocks: vec![],
        complete: 0,
        rtl: 0,
        url: "",
        views: None,
        ..story(vec![])
    });
    let stored = vec![("i", media_buffer(&[]))];
    let resource = vec![
        ("i", media_buffer(&[picture(1)])),
        ("m", oa(vec![("EmptyMediaResource", vec![])])),
    ];
    assert_decodes("page", &[(stored, bare.clone()), (resource, bare)]);
}

#[test]
fn page_equality_ignores_paths_without_animation() {
    let mut records = vec![
        page(story(vec![file(2)])),
        page(Page {
            paths: vec![1, 0],
            ..story(vec![file(2)])
        }),
        page(story(vec![(
            "TelegramMediaFile",
            with(&stored_file(2), "mt", s("c/d")),
        )])),
        page(story(vec![file(3)])),
        page(story(vec![])),
        page(Page {
            blocks: vec![paragraph("b")],
            ..story(vec![file(2)])
        }),
        page(Page {
            complete: 0,
            ..story(vec![file(2)])
        }),
        page(Page {
            rtl: 0,
            ..story(vec![file(2)])
        }),
        page(Page {
            url: "v",
            ..story(vec![file(2)])
        }),
        page(Page {
            views: None,
            ..story(vec![file(2)])
        }),
    ];
    records.push(records[0].clone());
    let classes: Vec<Vec<u8>> = records
        .iter()
        .map(|record| bytes(&without(record, &["nap"])))
        .collect();
    let expected: Vec<String> = classes
        .iter()
        .map(|left| {
            classes
                .iter()
                .map(|right| if left == right { '1' } else { '0' })
                .collect()
        })
        .collect();
    let out = run("page", &records, &["matrix"]);
    assert_eq!(out["matrix"], json!(expected));
}

#[test]
fn page_table_views_report_the_same_facts_as_parsed_pages() {
    super::require_linked_backend();
    let subject = page(story(vec![file(2), picture(1)]));
    let ask = |other: Rec| {
        crate::common::invoke(
            SUITE,
            json!({"type":"page","records":[hex(&subject)],"want":["probe"],"other":hex(&other)}),
        )["probe"][0]
            .clone()
    };
    let out = ask(subject.clone());
    let facts = json!({"isComplete":true,"views":5,"url":"u","rtl":true,
        "media":[[[0,1],true],[[5,2],true]]});
    assert_eq!(out["wrapped"], facts);
    assert_eq!(out["table"], facts);
    assert_eq!(out["mediaIds"], json!([[0, 1], [5, 2]]));
    assert_eq!(out["parsedSame"], json!([true, true]));
    assert_eq!(out["equal"], json!([true, true, true, true, true]));
    let moved = page(Page {
        paths: vec![1, 0],
        ..story(vec![file(2), picture(1)])
    });
    assert_eq!(ask(moved)["equal"], json!([true, false, true, true, true]));
    let renamed = page(Page {
        url: "v",
        ..story(vec![file(2), picture(1)])
    });
    assert_eq!(
        ask(renamed)["equal"],
        json!([false, false, false, false, false])
    );
    let subject = page(Page {
        complete: 0,
        rtl: 0,
        url: "",
        views: None,
        ..story(vec![])
    });
    let out = crate::common::invoke(
        SUITE,
        json!({"type":"page","records":[hex(&subject)],"want":["probe"]}),
    );
    let facts = json!({"isComplete":false,"views":null,"url":"","rtl":false,"media":[]});
    assert_eq!(out["probe"][0]["wrapped"], facts);
    assert_eq!(out["probe"][0]["table"], facts);
    assert_eq!(out["probe"][0]["allMedia"], json!([]));
}

#[test]
fn page_plain_text_joins_paragraphs_code_and_quotes() {
    let blocks = vec![
        paragraph("a"),
        text_block(4, "header"),
        preformatted("b", None),
        quote(
            vec![paragraph("c"), text_block(1, "title"), paragraph("")],
            "caption",
            None,
        ),
        paragraph(""),
        tagged(9, vec![]),
    ];
    let out = run(
        "page",
        &[page(Page {
            blocks,
            ..story(vec![])
        })],
        &["probe"],
    );
    assert_eq!(out["probe"][0]["plainText"], "a\nb\nc");
}

#[test]
fn page_media_follow_block_order_and_skip_quotes_and_later_list_items() {
    let media = vec![
        picture(1),
        picture(2),
        file(3),
        file(4),
        file(5),
        file(6),
        picture(8),
        file(9),
        picture(10),
        picture(11),
        picture(12),
        picture(13),
    ];
    let shown = |id: i64| image(id, "i", None, None, 0);
    let collage = |tag: i32, item: Rec| gallery(tag, vec![item], "g");
    let inside = |blocks: Vec<Rec>| blocks_item(blocks, None, None);
    let blocks = vec![
        shown(1),
        video(3, "v", [0, 0, 0]),
        attachment(22, 4, "a"),
        attachment(32, 5, "d"),
        collage(19, shown(2)),
        collage(20, video(6, "v", [0, 0, 0])),
        cover(shown(8)),
        tagged(
            25,
            vec![
                ("t", words("d")),
                ("b", list("InstantPageBlock", vec![attachment(22, 9, "a")])),
                ("o", i(0)),
            ],
        ),
        list_block(
            vec![
                text_item("t", None, None),
                inside(vec![shown(10)]),
                inside(vec![shown(11)]),
            ],
            1,
        ),
        list_block(vec![text_item("t", None, None), vec![]], 1),
        quote(vec![shown(12)], "c", None),
        post(POST),
        shown(99),
        video(99, "v", [0, 0, 0]),
        attachment(22, 99, "a"),
    ];
    let out = run(
        "page",
        &[page(Page {
            blocks,
            ..story(media)
        })],
        &["probe"],
    );
    assert_eq!(
        out["probe"][0]["allMedia"],
        json!([
            [0, 1],
            [5, 3],
            [5, 4],
            [5, 5],
            [0, 2],
            [5, 6],
            [0, 8],
            [5, 9],
            [0, 10]
        ])
    );
}

#[test]
fn flat_pages_sort_media_and_mark_absent_views() {
    let records = [
        page(story(vec![file(2), picture(1)])),
        page(story(vec![picture(1), file(2)])),
    ];
    let out = run("page", &records, &["flat"]);
    assert_eq!(out["flat"][0], json!("180000000000000010001800140010000f000e0008000400100000000500000010000000000001011000000008010000010000007500000002000000ac0000000400000008ffffff08000000000000015effffff2000000000001a0034002400000020001c0018000000000014000c00080004001a00000030000000300000000000000000000080280000002c0000002c0000002c00000005000000000000000200000000000000000000000000000003000000612f6200000000000000000084ffffff1000000000000007080014000c000400080000000000000000000080020000000000000090ffffff0c000000000206000a000400060000001000000000000a0020000c00080004000a0000001c0000001c00000000000000000000000100000000000000000000000000000000000000010000000c00000008000c000b000400080000000800000000000007e6ffffff0c00000008000a0009000400080000000c000000000206000800040006000000040000000100000061000000"));
    assert_eq!(out["flat"][0], out["flat"][1]);
    let absent = page(Page {
        views: None,
        paths: vec![1, 4],
        ..story(vec![picture(1)])
    });
    let out = run("page", std::slice::from_ref(&absent), &["flat"]);
    assert_eq!(out["flat"][0], json!("18000000000012001c0018001400130012000c00080004001200000018000000000000801c000000000001011c0000006c0000000200000001000000040000000100000075000000010000000400000090ffffff0c000000000206000a000400060000001000000000000a0020000c00080004000a0000001c0000001c00000000000000000000000100000000000000000000000000000000000000010000000c00000008000c000b000400080000000800000000000007e6ffffff0c00000008000a0009000400080000000c000000000206000800040006000000040000000100000061000000"));
    assert_eq!(out["back"], hexes(&[absent]));
}
