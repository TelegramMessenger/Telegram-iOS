#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_files";
const TEMPLATE_PACK: i64 = 1269403972611866647;

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn document() -> Rec {
    vec![
        ("d", i(2)),
        ("f", l(99)),
        ("a", l(98)),
        ("n64", l(12)),
        ("fr", d(&[7])),
        ("fn", s("a.txt")),
    ]
}
fn size_resource(spec: &str) -> Rec {
    vec![
        ("d", i(2)),
        ("i", l(100)),
        ("h", l(101)),
        ("s", s(spec)),
        ("fr", d(&[6])),
    ]
}
fn representation(progressive: &[i32]) -> Item {
    (
        "TelegramMediaImageRepresentation",
        vec![
            ("dx", i(90)),
            ("dy", i(60)),
            ("r", o("CloudDocumentSizeMediaResource", size_resource("m"))),
            ("ps", ia(progressive)),
            ("th", V::Nil),
            ("hv", b(false)),
            ("ip", b(false)),
            ("th", i(0)),
        ],
    )
}
fn thumbnail(spec: &str) -> Item {
    (
        "VideoThumbnail",
        vec![
            ("w", i(10)),
            ("h", i(20)),
            (
                "r",
                o("CloudDocumentSizeMediaResource", size_resource(spec)),
            ),
        ],
    )
}
fn attribute(fields: Rec) -> Item {
    ("TelegramMediaFileAttribute", fields)
}
fn name(value: &str) -> Item {
    attribute(vec![("t", i(0)), ("fn", s(value))])
}
fn sticker() -> Item {
    attribute(vec![
        ("t", i(1)),
        ("dt", s("x")),
        ("pr", V::Nil),
        ("mc", V::Nil),
    ])
}
fn plain(kind: i32) -> Item {
    attribute(vec![("t", i(kind))])
}
fn video(flags: i32, preload: V) -> Item {
    attribute(vec![
        ("t", i(4)),
        ("dur", real(1.5)),
        ("w", i(3)),
        ("h", i(4)),
        ("f", i(flags)),
        ("prs", preload),
        ("ct", V::Nil),
        ("vc", V::Nil),
        ("dm", V::Nil),
    ])
}
fn audio(voice: i32) -> Item {
    attribute(vec![("t", i(5)), ("iv", i(voice)), ("du", i(7))])
}
fn id_pack(id: i64) -> V {
    o(
        "StickerPackReference",
        vec![("r", i(0)), ("i", l(id)), ("h", l(6))],
    )
}
fn named_pack() -> V {
    o("StickerPackReference", vec![("r", i(1)), ("n", s("n"))])
}
fn emoji(premium: bool, single: bool, pack: V) -> Item {
    attribute(vec![
        ("t", i(10)),
        ("ip", b(premium)),
        ("sc", b(single)),
        ("dt", s("e")),
        ("pr", pack),
    ])
}
fn saved_gif() -> V {
    o("PartialMediaReference", vec![("_r", i(3))])
}
fn alternative(id: i64) -> Item {
    (
        "TelegramMediaFile",
        vec![(
            "_",
            o(
                "TelegramMediaFile",
                file(5, id, "video/mp4", V::Nil, vec![]),
            ),
        )],
    )
}

fn file(namespace: i32, id: i64, mime: &str, size: V, attributes: Vec<Item>) -> Rec {
    vec![
        ("i", media_id(namespace, id)),
        ("prf", V::Nil),
        ("r", o("CloudDocumentMediaResource", document())),
        ("pr", oa(vec![])),
        ("vr", oa(vec![])),
        ("cv", V::Nil),
        ("itd", V::Nil),
        ("mt", s(mime)),
        ("s64", size),
        ("at", oa(attributes)),
        ("arep", oa(vec![])),
    ]
}

fn full() -> Rec {
    let mut record = file(5, 1, "image/webp", l(10), vec![name("a.pkpass"), sticker()]);
    record = with(&record, "prf", saved_gif());
    record = with(&record, "pr", oa(vec![representation(&[])]));
    record = with(&record, "vr", oa(vec![thumbnail("f")]));
    record = with(&record, "itd", d(&[9, 9]));
    with(&record, "arep", oa(vec![alternative(2)]))
}

#[test]
fn stored_files_round_trip_through_postbox_and_flat_tables() {
    let out = run("file", &[full()], &["bytes", "flat", "fields"]);
    assert_eq!(out["bytes"], hexes(&[full()]));
    assert_eq!(out["back"], hexes(&[full()]));
    let fields = &out["fields"][0];
    assert_eq!(out["backFields"][0], *fields);
    assert_eq!(fields["fileId"], json!([5, 1]));
    assert_eq!(fields["partialReference"], "savedGif");
    assert_eq!(fields["immediateThumbnailData"], "0909");
    assert_eq!(fields["mimeType"], "image/webp");
    assert_eq!(fields["size"], 10);
    assert_eq!(fields["videoCover"], Value::Null);
    assert_eq!(
        fields["attributes"],
        json!([{"FileName":{"fileName":"a.pkpass"}},{"Sticker":{"displayText":"x","packReference":null,"maskData":null}}])
    );
    assert_eq!(
        fields["alternativeRepresentations"][0]["fileId"],
        json!([5, 2])
    );
    assert_eq!(fields["previewRepresentations"][0]["typeHint"], "generic");
    assert_eq!(
        fields["videoThumbnails"][0]["dimensions"],
        json!({"width":10,"height":20})
    );
}

#[test]
fn legacy_and_minimal_file_records_take_defaults() {
    let old = vec![("i", media_id(5, 4)), ("s", i(-1))];
    let new = with(
        &with(
            &file(5, 4, "", l(-1), vec![]),
            "r",
            o("EmptyMediaResource", vec![]),
        ),
        "prf",
        V::Nil,
    );
    let bare = vec![("i", media_id(5, 4))];
    let out = run("file", &[old, bare], &["bytes", "fields"]);
    assert_eq!(
        out["bytes"],
        hexes(&[new.clone(), with(&new, "s64", V::Nil)])
    );
    assert_eq!(out["fields"][1]["size"], Value::Null);
    assert_eq!(out["fields"][1]["mimeType"], "");
    assert_eq!(out["fields"][1]["resource"], json!({}));
}

#[test]
fn flat_file_tables_keep_every_optional_part() {
    let mut record = file(8, -3, "video/webm", V::Nil, vec![]);
    record = with(
        &record,
        "r",
        o(
            "LocalFileMediaResource",
            vec![("f", l(1)), ("sr", b(false)), ("s64", V::Nil)],
        ),
    );
    let out = run("file", std::slice::from_ref(&record), &["flat"]);
    assert_eq!(out["back"], hexes(&[record.clone()]));
    let empty_data = with(&record, "itd", d(&[]));
    let out = run("file", &[empty_data], &["flat"]);
    assert_eq!(out["back"], hexes(&[record]));
}

#[test]
fn codable_files_wrap_the_postbox_root_object_and_reject_other_objects() {
    let wrapped = |kind: &'static str, fields: Rec| -> Rec {
        vec![("data", d(&bytes(&vec![("_", o(kind, fields))])))]
    };
    let records = [
        wrapped("TelegramMediaFile", full()),
        wrapped("EmptyMediaResource", vec![]),
    ];
    let out = run("fileJson", &records, &["bytes"]);
    assert_eq!(out["bytes"], json!([hex(&records[0]), null]));
}

fn probe(record: Rec) -> Value {
    let out = run("file", &[record], &["probe"]);
    let probe = out["probe"][0].clone();
    assert_eq!(probe["table"], probe["verified"]);
    probe
}

fn facts(record: Rec) -> (Value, Value) {
    let probe = probe(record);
    assert_eq!(probe["wrapped"], probe["table"]);
    (probe["file"].clone(), probe["wrapped"].clone())
}

fn flags(record: Rec) -> (Value, Value) {
    let (file, accessor) = facts(record);
    (file["flags"].clone(), accessor["flags"].clone())
}

#[test]
fn static_sticker_size_boundary_and_animated_stickers() {
    let base = |size: V| file(5, 1, "image/webp", size, vec![sticker()]);
    for (size, expected) in [
        (l(307199), json!(["sticker", "staticSticker"])),
        (l(307200), json!(["sticker"])),
        (V::Nil, json!(["sticker", "staticSticker"])),
    ] {
        assert_eq!(flags(base(size)), (expected.clone(), expected));
    }
    let attributes = vec![sticker(), plain(3), name("m.tgs")];
    let animated = file(5, 1, "application/x-tgsticker", l(1), attributes.clone());
    let (file_facts, accessor) = facts(animated);
    let expected = json!(["sticker", "animated", "animatedSticker"]);
    assert_eq!(file_facts["flags"], expected);
    assert_eq!(accessor["flags"], expected);
    assert_eq!(accessor["dimensions"], json!([512, 512]));
    assert_eq!(accessor["display"], "x");
    assert_eq!(accessor["name"], "m.tgs");
    assert_eq!(accessor["alt"], Value::Null);
    assert_eq!(accessor["thumbnail"], Value::Null);

    let secret = file(10, 1, "application/x-tgsticker", l(1), attributes);
    let (file_facts, accessor) = facts(secret);
    assert_eq!(file_facts["flags"], json!([]));
    assert_eq!(accessor["flags"], json!([]));
    assert_eq!(accessor["dimensions"], Value::Null);
}

#[test]
fn video_and_audio_attributes_decide_music_voice_round_and_preload() {
    let round = file(
        5,
        1,
        "video/mp4",
        l(1),
        vec![video(1, i(128)), audio(1), audio(0), video(0, V::Nil)],
    );
    let (file_facts, accessor) = facts(round);
    let expected = json!(["video", "instantVideo", "voice"]);
    assert_eq!(file_facts["flags"], expected);
    assert_eq!(accessor["flags"], expected);
    assert_eq!(file_facts["preload"], 128);
    assert_eq!(accessor["preload"], 128);
    assert_eq!(accessor["dimensions"], json!([3, 4]));

    let late_voice = file(5, 1, "audio/ogg", l(1), vec![audio(0), audio(1)]);
    let both = probe(late_voice);
    assert_eq!(both["file"]["flags"], json!(["music", "voice"]));
    assert_eq!(both["wrapped"]["flags"], json!(["music", "voice"]));
    assert_eq!(both["table"]["flags"], json!(["music"]));

    let ordinary = file(
        5,
        1,
        "video/mp4",
        l(1),
        vec![video(2, V::Nil), video(1, i(9))],
    );
    let (file_facts, accessor) = facts(ordinary);
    assert_eq!(file_facts["flags"], json!(["video"]));
    assert_eq!(accessor["preload"], Value::Null);
    assert_eq!(file_facts["preload"], Value::Null);

    let music = file(5, 1, "audio/mpeg", l(1), vec![audio(0)]);
    assert_eq!(flags(music), (json!(["music"]), json!(["music"])));
    let nothing = file(5, 1, "audio/mpeg", l(1), vec![plain(7), plain(8)]);
    let (file_facts, accessor) = facts(nothing);
    assert_eq!(file_facts["flags"], json!([]));
    assert_eq!(file_facts["name"], Value::Null);
    assert_eq!(file_facts["text"], Value::Null);
    assert_eq!(accessor["display"], Value::Null);
    assert_eq!(accessor["preload"], Value::Null);
    assert_eq!(accessor["dimensions"], Value::Null);
}

#[test]
fn custom_emoji_flags_follow_colour_pack_and_mime_type() {
    let base = |mime: &str, attribute: Item| file(5, 1, mime, l(1), vec![attribute]);
    let single = base("image/webp", emoji(true, true, id_pack(5)));
    let (_, accessor) = facts(single.clone());
    let expected = json!([
        "staticEmoji",
        "customEmoji",
        "templateEmoji",
        "premiumEmoji"
    ]);
    assert_eq!(flags(single), (expected.clone(), expected));
    assert_eq!(accessor["alt"], "e");

    let webm = base("video/webm", emoji(false, false, id_pack(TEMPLATE_PACK)));
    let (file_facts, accessor) = facts(webm);
    assert_eq!(
        file_facts["flags"],
        json!(["videoSticker", "customEmoji", "templateEmoji", "videoEmoji"])
    );
    assert_eq!(accessor["flags"], file_facts["flags"]);

    for hardcoded in [773947703670341676, 2964141614563343] {
        let record = base("image/png", emoji(false, false, id_pack(hardcoded)));
        assert_eq!(
            flags(record),
            (
                json!(["customEmoji"]),
                json!(["customEmoji", "hardcodedTemplate"])
            )
        );
    }
    for pack in [named_pack(), id_pack(7), V::Nil] {
        let record = base("image/png", emoji(false, false, pack));
        assert_eq!(
            flags(record),
            (json!(["customEmoji"]), json!(["customEmoji"]))
        );
    }
    let nameless = probe(base("image/png", emoji(false, true, V::Nil)));
    assert_eq!(nameless["file"]["flags"], json!(["customEmoji"]));
    assert_eq!(nameless["wrapped"]["flags"], json!(["customEmoji"]));
    assert_eq!(
        nameless["table"]["flags"],
        json!(["customEmoji", "templateEmoji"])
    );
}

#[test]
fn only_the_first_packed_emoji_attribute_decides_templates_outside_accessors() {
    let record = file(
        5,
        1,
        "image/png",
        l(1),
        vec![
            emoji(false, false, named_pack()),
            emoji(false, true, named_pack()),
        ],
    );
    let probe = probe(record);
    assert_eq!(probe["file"]["flags"], json!(["customEmoji"]));
    assert_eq!(probe["wrapped"]["flags"], json!(["customEmoji"]));
    assert_eq!(
        probe["table"]["flags"],
        json!(["customEmoji", "templateEmoji"])
    );
}

#[test]
fn passes_stickers_in_webm_premium_effects_and_hints() {
    for (mime, size, attributes, expected) in [
        (
            "application/vnd.apple.pkpass",
            l(1048576),
            vec![],
            json!(["displayablePass", "pass"]),
        ),
        (
            "application/vnd.apple.pkpass",
            l(1048577),
            vec![],
            json!(["pass"]),
        ),
        (
            "text/plain",
            V::Nil,
            vec![name("X.PKPASS")],
            json!(["displayablePass", "pass"]),
        ),
    ] {
        let (file_facts, accessor) = facts(file(5, 1, mime, size, attributes));
        assert_eq!(file_facts["flags"], expected);
        assert_eq!(accessor["flags"], json!([]));
    }
    let webm = file(5, 1, "video/webm", l(10), vec![sticker()]);
    let expected = json!(["sticker", "staticSticker", "videoSticker"]);
    assert_eq!(flags(webm), (expected.clone(), expected));
    let hints = file(
        5,
        1,
        "image/png",
        l(10),
        vec![
            plain(9),
            plain(6),
            attribute(vec![("t", i(2)), ("w", i(30)), ("h", i(40))]),
            name("one"),
            name("two"),
        ],
    );
    let (file_facts, accessor) = facts(hints);
    let expected = json!(["noPremium", "linkedStickers"]);
    assert_eq!(file_facts["flags"], expected);
    assert_eq!(accessor["flags"], expected);
    assert_eq!(file_facts["name"], "one");
    assert_eq!(file_facts["text"], "one two");
    assert_eq!(accessor["name"], "one");
    assert_eq!(accessor["dimensions"], json!([30, 40]));

    for (spec, expected, effect) in [
        (
            "f",
            json!(["premiumSticker"]),
            json!("telegram-cloud-document-size-2-100-f"),
        ),
        ("v", json!([]), json!(null)),
    ] {
        let record = with(
            &file(5, 1, "image/png", l(10), vec![]),
            "vr",
            oa(vec![thumbnail(spec)]),
        );
        let (file_facts, accessor) = facts(record);
        assert_eq!(file_facts["flags"], expected);
        assert_eq!(accessor["flags"], expected);
        assert_eq!(file_facts["effect"], effect);
        assert_eq!(accessor["effect"], effect);
    }
}

#[test]
fn accessor_equality_compares_objects_by_identity_and_tables_by_bytes() {
    let out = run("file", &[full()], &["probe"]);
    let probe = &out["probe"][0];
    assert_eq!(
        probe["accessorSame"],
        json!([true, false, true, true, true])
    );
    assert_eq!(probe["parsed"], hex(&full()));
    assert_eq!(probe["parsedWrapped"], true);
    assert_eq!(probe["foreign"], json!([false, false]));
}

#[test]
fn equality_distinguishes_exact_and_semantic_differences() {
    let base = full();
    let cover = o(
        "TelegramMediaImage",
        vec![
            ("i", media_id(0, 1)),
            ("r", oa(vec![])),
            ("vr", oa(vec![])),
            ("fl", i(0)),
        ],
    );
    let records = [
        base.clone(),
        with(&base, "i", media_id(5, 9)),
        with(&base, "prf", V::Nil),
        with(
            &base,
            "r",
            o(
                "CloudDocumentMediaResource",
                with(&document(), "fr", d(&[1])),
            ),
        ),
        with(&base, "pr", oa(vec![representation(&[1])])),
        with(&base, "pr", oa(vec![])),
        with(&base, "cv", cover),
        with(&base, "itd", d(&[1])),
        with(&base, "s64", l(11)),
        with(&base, "mt", s("image/png")),
        with(&base, "at", oa(vec![sticker()])),
        with(&base, "arep", oa(vec![alternative(3)])),
        with(&base, "arep", oa(vec![])),
        with(&base, "vr", oa(vec![])),
        with(
            &base,
            "r",
            o("CloudDocumentMediaResource", with(&document(), "f", l(1))),
        ),
    ];
    let out = run("file", &records, &["same"]);
    assert_eq!(
        out["same"],
        json!([
            [true, true],
            [false, false],
            [false, false],
            [false, true],
            [true, false],
            [false, false],
            [false, true],
            [false, false],
            [false, false],
            [false, false],
            [false, true],
            [false, false],
            [false, false],
            [true, false],
            [false, false]
        ])
    );
}

#[test]
fn copies_replace_exactly_one_part() {
    let base = full();
    let out = run("updates", std::slice::from_ref(&base), &["probe"]);
    let expected = [
        base.clone(),
        with(&base, "r", o("EmptyMediaResource", vec![])),
        with(&base, "s64", l(5)),
        with(&base, "s64", V::Nil),
        with(&base, "pr", oa(vec![])),
        with(&base, "at", oa(vec![plain(3)])),
        with(&base, "cv", V::Nil),
        with(&base, "itd", V::Nil),
    ];
    assert_eq!(out["probe"][0], hexes(&expected));
}

#[test]
fn video_thumbnails_round_trip_and_compare_dimensions_and_resource() {
    let base = thumbnail("f").1;
    let records = [
        base.clone(),
        with(&base, "w", i(11)),
        with(
            &base,
            "r",
            o("CloudDocumentSizeMediaResource", size_resource("v")),
        ),
    ];
    let out = run("thumbnail", &records, &["bytes", "same", "flat", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    assert_eq!(out["same"], json!([true, false, false]));
    assert_eq!(out["probe"], json!([true, true, true]));
}

#[test]
fn stored_file_bytes_are_verified_before_reading() {
    let out = run("file", &[full()], &["flat"]);
    let good = out["flat"][0].as_str().unwrap().to_owned();
    let result = crate::common::invoke(SUITE, json!({"verify":[good, "ffffffff", "0000", ""]}));
    assert_eq!(
        result,
        json!([[[5, 1], [5, 1]], [null, null], [null, null], [null, null]])
    );
}
