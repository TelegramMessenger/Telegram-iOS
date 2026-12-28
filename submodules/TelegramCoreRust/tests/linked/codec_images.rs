#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_images";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn recoded(kind: &str, cases: &[(Rec, Rec)]) {
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Rec> = cases.iter().map(|x| x.1.clone()).collect();
    let out = run(kind, &inputs, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&expected), "{kind}");
}

fn through_tables(kind: &str, cases: &[(Rec, Rec)]) {
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Rec> = cases.iter().map(|x| x.1.clone()).collect();
    let out = run(kind, &inputs, &["flat"]);
    assert_eq!(out["back"], hexes(&expected), "{kind}");
}

fn local(file: i64) -> Rec {
    vec![("f", l(file)), ("sr", b(true)), ("s64", l(10))]
}

fn resource(fields: Rec) -> V {
    o("LocalFileMediaResource", fields)
}

fn representation(width: i32, height: i32) -> Rec {
    vec![
        ("dx", i(width)),
        ("dy", i(height)),
        ("r", resource(local(44))),
        ("ps", ia(&[])),
        ("th", V::Nil),
        ("hv", b(false)),
        ("ip", b(false)),
        ("th", i(0)),
    ]
}

fn detailed(thumbnail: V, hint: i32) -> Rec {
    vec![
        ("dx", i(3)),
        ("dy", i(4)),
        ("r", resource(local(5))),
        ("ps", ia(&[6, 7])),
        ("th", thumbnail),
        ("hv", b(true)),
        ("ip", b(true)),
        ("th", i(hint)),
    ]
}

fn video(start: V) -> Rec {
    vec![
        ("w", i(8)),
        ("h", i(9)),
        ("r", resource(local(2))),
        ("s", start),
    ]
}

fn emoji_markup(file: i64, colors: &[i32]) -> Rec {
    vec![("f", l(file)), ("b", ia(colors))]
}

fn sticker_markup(pack: &str, file: i64) -> Rec {
    let reference = o("StickerPackReference", vec![("r", i(1)), ("n", s(pack))]);
    vec![("p", reference), ("sf", l(file)), ("b", ia(&[1]))]
}

fn reference(file_reference: V) -> Rec {
    vec![
        ("_v", i(0)),
        ("i", l(1)),
        ("h", l(2)),
        ("fr", file_reference),
    ]
}

fn image(representations: Vec<Rec>) -> Rec {
    let items = representations
        .into_iter()
        .map(|x| ("TelegramMediaImageRepresentation", x))
        .collect();
    with(&image_record(1), "r", oa(items))
}

fn full_image() -> Rec {
    let mut out = image(vec![representation(1, 2), detailed(d(&[9]), 1)]);
    for (key, value) in [
        ("vr", oa(vec![("VideoRepresentation", video(real(1.5)))])),
        ("itd", d(&[1, 2])),
        ("em", o("EmojiMarkup", emoji_markup(3, &[4]))),
        ("rf", o("TelegramMediaImageReference", reference(d(&[5])))),
        ("prf", o("PartialMediaReference", vec![("_r", i(4))])),
        ("fl", i(3)),
        (
            "vid",
            o(
                "TelegramMediaFile",
                with(&file_record(6), "r", resource(local(6))),
            ),
        ),
    ] {
        out = with(&out, key, value);
    }
    out
}

#[test]
fn images_round_trip_their_native_record_and_flat_table() {
    let records = [full_image(), image_record(2)];
    let out = run("image", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    let empty_thumbnail = with(&image_record(2), "itd", d(&[]));
    through_tables("image", &[(empty_thumbnail.clone(), image_record(2))]);
    recoded("image", &[(empty_thumbnail.clone(), empty_thumbnail)]);
    recoded("image", &[(vec![("i", media_id(0, 2))], image_record(2))]);
}

#[test]
fn representations_keep_both_values_stored_under_the_shared_thumbnail_key() {
    let records = [
        representation(1, 2),
        detailed(d(&[9]), 1),
        detailed(V::Nil, 2),
    ];
    let out = run("representation", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    through_tables(
        "representation",
        &[(detailed(d(&[]), 0), detailed(V::Nil, 0))],
    );
    let mut bare = representation(0, 0);
    bare[2] = ("r", o("EmptyMediaResource", vec![]));
    recoded(
        "representation",
        &[
            (vec![], bare.clone()),
            (with(&bare, "r", o("WallpaperSettings", vec![])), bare),
        ],
    );
    let mut unknown = representation(1, 2);
    unknown[7] = ("th", i(3));
    recoded("representation", &[(unknown, representation(1, 2))]);
}

#[test]
fn representations_compare_loosely_by_operator_and_fully_semantically() {
    let base = detailed(d(&[9]), 1);
    let mut retyped = base.clone();
    retyped[7] = ("th", i(2));
    let mut unthumbed = base.clone();
    unthumbed[4] = ("th", V::Nil);
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "dx", i(1)),
        with(&base, "dy", i(1)),
        with(&base, "r", resource(local(6))),
        with(&base, "r", resource(with(&local(5), "s64", l(11)))),
        with(&base, "ps", ia(&[6])),
        unthumbed,
        with(&base, "hv", b(false)),
        with(&base, "ip", b(false)),
        retyped,
    ];
    let out = run("representation", &records, &["same", "probe"]);
    assert_eq!(
        out["same"],
        json!([true, true, false, false, false, false, true, true, true, true, true])
    );
    assert_eq!(out["probe"][0]["semantic"], json!("11000100000"));
    assert_eq!(out["probe"][0]["text"], json!("(3x4)"));
}

#[test]
fn video_representations_round_start_times_to_single_precision() {
    let records = [video(real(1.5)), video(V::Nil)];
    let out = run("video", &records, &["bytes", "flat", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    assert_eq!(out["probe"], json!([true, true]));
    let rounded = video(real(0.1f32 as f64));
    recoded("video", &[(video(real(0.1)), rounded.clone())]);
    through_tables(
        "video",
        &[
            (video(real(-1.0)), video(V::Nil)),
            (video(real(0.0)), video(real(0.0))),
        ],
    );
    let base = video(real(1.5));
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "w", i(1)),
        with(&base, "h", i(1)),
        with(&base, "r", resource(local(3))),
        with(&base, "s", real(2.0)),
    ];
    let out = run("video", &records, &["same"]);
    assert_eq!(out["same"], json!([true, true, false, false, false, false]));
}

#[test]
fn emoji_markup_is_an_emoji_or_a_sticker_from_a_pack() {
    let records = [
        emoji_markup(3, &[1, 2]),
        emoji_markup(3, &[]),
        sticker_markup("a", 4),
    ];
    let out = run("markup", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    let out = run(
        "markup",
        &[
            emoji_markup(3, &[1]),
            emoji_markup(3, &[1]),
            emoji_markup(4, &[1]),
            emoji_markup(3, &[2]),
            sticker_markup("a", 3),
        ],
        &["same"],
    );
    assert_eq!(out["same"], json!([true, true, false, false, false]));
    let out = run(
        "markup",
        &[
            sticker_markup("a", 4),
            sticker_markup("a", 4),
            sticker_markup("b", 4),
            sticker_markup("a", 5),
        ],
        &["same"],
    );
    assert_eq!(out["same"], json!([true, true, false, false]));
    let missing = [union_without_value(1), union_without_value(2)];
    assert_eq!(
        tables(SUITE, "markup", &[EMPTY_TABLE, &missing[0], &missing[1]]),
        json!(["error", {
            "bytes": hex(&emoji_markup(0, &[])),
            "fields": {"backgroundColors": [], "content": {"emoji": {"fileId": 0}}}
        }, "error"])
    );
}

#[test]
fn cloud_image_references_round_trip_and_drop_empty_file_references_in_tables() {
    let records = [reference(d(&[5])), reference(V::Nil)];
    let out = run("reference", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    through_tables("reference", &[(reference(d(&[])), reference(V::Nil))]);
    let base = reference(d(&[5]));
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "i", l(9)),
        with(&base, "h", l(9)),
        with(&base, "fr", V::Nil),
    ];
    let out = run("reference", &records, &["same"]);
    assert_eq!(out["same"], json!([true, true, false, false, false]));
    recoded(
        "reference",
        &[(
            vec![],
            with(&with(&reference(V::Nil), "i", l(0)), "h", l(0)),
        )],
    );
}

#[test]
fn references_encode_their_record_as_data_but_cannot_be_read_back_from_it() {
    let out = run("reference", &[reference(d(&[5]))], &["probe"]);
    let root = vec![("_", o("TelegramMediaImageReference", reference(d(&[5]))))];
    assert_eq!(
        out["probe"][0],
        json!(hex(&vec![("data", d(&bytes(&root)))]))
    );
}

#[test]
fn images_and_references_nest_their_record_as_data_in_codable_form() {
    let wrap =
        |kind: &'static str, record: Rec| vec![("data", d(&bytes(&vec![("_", o(kind, record))])))];
    let image = wrap("TelegramMediaImage", full_image());
    recoded("codableImage", &[(image.clone(), image)]);
    let foreign = wrap("TelegramMediaFile", file_record(1));
    let out = run("codableImage", &[foreign.clone(), vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([null, null]));
    let cloud = wrap("TelegramMediaImageReference", reference(d(&[5])));
    let out = run("codableReference", &[cloud, foreign, vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([null, null, null]));
}

#[test]
fn images_compare_content_but_not_their_cloud_reference() {
    let base = full_image();
    let changes: Vec<(Rec, bool, bool)> = vec![
        (base.clone(), true, true),
        (with(&base, "i", media_id(0, 2)), false, false),
        (with(&base, "r", oa(vec![])), false, false),
        (
            with(
                &base,
                "r",
                oa(vec![
                    ("TelegramMediaImageRepresentation", representation(1, 2)),
                    ("TelegramMediaImageRepresentation", detailed(V::Nil, 1)),
                ]),
            ),
            true,
            false,
        ),
        (with(&base, "vr", oa(vec![])), false, false),
        (
            with(
                &base,
                "vr",
                oa(vec![("VideoRepresentation", video(real(2.0)))]),
            ),
            false,
            true,
        ),
        (with(&base, "itd", V::Nil), false, true),
        (with(&base, "em", V::Nil), false, true),
        (with(&base, "rf", V::Nil), true, true),
        (with(&base, "prf", V::Nil), false, false),
        (with(&base, "fl", i(1)), false, false),
        (with(&base, "vid", V::Nil), false, false),
    ];
    let mut records = vec![base];
    records.extend(changes.iter().map(|x| x.0.clone()));
    let out = run("image", &records, &["same"]);
    let mut expected = vec![json!([true, true])];
    expected.extend(changes.iter().map(|x| json!([x.1, x.2])));
    assert_eq!(out["same"], json!(expected));
    let out = run("image", &[image_record(1), full_image()], &["same"]);
    assert_eq!(out["same"], json!([[true, true], [false, false]]));
}

#[test]
fn display_size_selection_only_ever_grows_from_the_first_representation() {
    let sized = |widths: &[i32]| image(widths.iter().map(|x| representation(*x, *x)).collect());
    let records = [
        sized(&[1000, 100]),
        sized(&[100, 1000, 500]),
        sized(&[100, 50, 300]),
        image(vec![representation(100, 100), representation(200, 90)]),
        sized(&[]),
    ];
    let out = call(json!({
        "type": "image",
        "records": records.iter().map(hex).collect::<Vec<_>>(),
        "want": ["probe"],
        "sizes": [[60, 60], [400, 400], [2000, 2000]]
    }));
    let display: Vec<Value> = out["probe"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["display"].clone())
        .collect();
    assert_eq!(
        json!(display),
        json!([
            ["(1000x1000)", "(1000x1000)", "(1000x1000)"],
            ["(100x100)", "(1000x1000)", "(1000x1000)"],
            ["(100x100)", "(300x300)", "(300x300)"],
            ["(100x100)", "(100x100)", "(100x100)"],
            [null, null, null]
        ])
    );
}

#[test]
fn replacing_the_partial_reference_keeps_the_rest_but_drops_emoji_markup() {
    let out = run("image", &[full_image()], &["probe"]);
    let cleared = with(&with(&full_image(), "em", V::Nil), "prf", V::Nil);
    let saved = with(
        &cleared,
        "prf",
        o("PartialMediaReference", vec![("_r", i(3))]),
    );
    assert_eq!(
        out["probe"][0],
        json!({
            "display": [],
            "saved": hex(&saved),
            "cleared": hex(&cleared),
            "id": [0, 1],
            "peers": 0,
            "operator": true,
            "foreign": [false, false]
        })
    );
}
