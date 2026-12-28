#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_themes";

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

fn differs(kind: &str, base: &Rec, changes: &[Rec]) {
    let mut records = vec![base.clone(), base.clone()];
    records.extend_from_slice(changes);
    let out = run(kind, &records, &["same"]);
    let expected: Vec<bool> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|_| false))
        .collect();
    assert_eq!(out["same"], json!(expected), "{kind}");
}

fn settings(colors: &[i32]) -> Rec {
    vec![("b", i(0)), ("m", i(1)), ("colors", ia(colors))]
}

fn full_settings() -> Rec {
    vec![
        ("b", i(1)),
        ("m", i(0)),
        ("colors", ia(&[5, -1])),
        ("i", i(40)),
        ("r", i(90)),
        ("e", s("x")),
    ]
}

fn replacement() -> Rec {
    vec![
        ("b", i(1)),
        ("m", i(1)),
        ("colors", ia(&[1])),
        ("i", i(2)),
        ("r", i(3)),
        ("e", s("z")),
    ]
}

fn nested(fields: Rec) -> V {
    o("WallpaperSettings", fields)
}

fn local() -> Rec {
    vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))]
}

fn representation(width: i32) -> Rec {
    vec![
        ("dx", i(width)),
        ("dy", i(2)),
        ("r", o("LocalFileMediaResource", local())),
        ("ps", ia(&[])),
        ("th", V::Nil),
        ("hv", b(false)),
        ("ip", b(false)),
        ("th", i(0)),
    ]
}

fn builtin(fields: Rec) -> Rec {
    vec![("v", i(0)), ("settings", nested(fields))]
}

fn color(value: i32) -> Rec {
    vec![("v", i(1)), ("c", i(value))]
}

fn gradient(id: Option<i64>, colors: &[i32], fields: Rec) -> Rec {
    let mut out = vec![("v", i(4))];
    if let Some(id) = id {
        out.push(("id", l(id)));
    }
    out.push(("colors", ia(colors)));
    out.push(("settings", nested(fields)));
    out
}

fn image(widths: &[i32], fields: Rec) -> Rec {
    let items = widths
        .iter()
        .map(|x| ("TelegramMediaImageRepresentation", representation(*x)))
        .collect();
    vec![("v", i(2)), ("i", oa(items)), ("settings", nested(fields))]
}

fn file(slug: &str, document: i64, fields: Rec) -> Rec {
    vec![
        ("v", i(3)),
        ("id", l(7)),
        ("accessHash", l(8)),
        ("isCreator", i(1)),
        ("isDefault", i(0)),
        ("isPattern", i(1)),
        ("isDark", i(0)),
        ("slug", s(slug)),
        ("file", o("TelegramMediaFile", file_record(document))),
        ("settings", nested(fields)),
    ]
}

fn emoticon(value: &str) -> Rec {
    vec![("v", i(5)), ("e", s(value))]
}

fn variants() -> Vec<Rec> {
    vec![
        builtin(full_settings()),
        color(-1),
        gradient(Some(3), &[1, 2], settings(&[])),
        image(&[1], settings(&[9])),
        file("slug", 11, full_settings()),
        emoticon("e"),
    ]
}

#[test]
fn every_wallpaper_kind_round_trips_through_its_native_record() {
    let mut records = variants();
    records.push(gradient(None, &[], settings(&[])));
    records.push(with(&image(&[], settings(&[])), "i", ia(&[])));
    let out = run("wallpaper", &records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&records));
}

#[test]
fn old_wallpaper_records_read_paired_color_keys_and_missing_files_as_white() {
    let old = |extra: Rec| {
        let mut out = vec![("b", i(0)), ("m", i(1))];
        out.extend(extra);
        out
    };
    recoded(
        "wallpaperSettings",
        &[
            (old(vec![("c", i(4)), ("bc", i(-2))]), settings(&[4, -2])),
            (old(vec![("c", i(4))]), settings(&[4])),
            (old(vec![("c", i(4)), ("colors", ia(&[8]))]), settings(&[4])),
            (full_settings(), full_settings()),
        ],
    );
    let legacy = |extra: Rec| {
        let mut out = vec![("v", i(4)), ("settings", nested(settings(&[])))];
        out.extend(extra);
        out
    };
    let mut without_file = file("slug", 11, settings(&[]));
    without_file.retain(|x| x.0 != "file");
    recoded(
        "wallpaper",
        &[
            (
                legacy(vec![("c1", i(4)), ("c2", i(5))]),
                gradient(None, &[4, 5], settings(&[])),
            ),
            (
                legacy(vec![("c1", i(4))]),
                gradient(None, &[4], settings(&[])),
            ),
            (without_file, color(0xffffff)),
        ],
    );
    let broken = [
        old(vec![]),
        vec![("m", i(1)), ("colors", ia(&[]))],
        vec![("b", i(0)), ("colors", ia(&[]))],
    ];
    let out = run("wallpaperSettings", &broken, &["bytes"]);
    assert_eq!(out["bytes"], json!([null, null, null]));
    let out = run("wallpaper", &[vec![("c", i(1))]], &["bytes"]);
    assert_eq!(out["bytes"], json!([null]));
}

#[test]
fn wallpaper_settings_compare_every_field() {
    let base = full_settings();
    differs(
        "wallpaperSettings",
        &base,
        &[
            with(&base, "b", i(0)),
            with(&base, "m", i(1)),
            with(&base, "colors", ia(&[5])),
            with(&base, "i", i(41)),
            with(&base, "r", i(91)),
            with(&base, "e", s("y")),
            without(&base, &["e"]),
        ],
    );
}

#[test]
fn wallpapers_compare_exactly_while_basic_equality_ignores_presentation() {
    let records = vec![
        builtin(full_settings()),
        builtin(settings(&[])),
        color(1),
        color(2),
        gradient(Some(1), &[1], settings(&[])),
        gradient(Some(2), &[1], full_settings()),
        gradient(Some(1), &[2], settings(&[])),
        image(&[1], settings(&[])),
        image(&[1], full_settings()),
        image(&[3], settings(&[])),
        file("a", 11, full_settings()),
        with(&file("a", 12, full_settings()), "id", l(9)),
        file("b", 11, full_settings()),
        file("a", 11, with(&full_settings(), "i", i(1))),
        file("a", 11, with(&full_settings(), "colors", ia(&[5]))),
        emoticon("a"),
        emoticon("b"),
    ];
    let out = run("wallpaper", &records, &["matrix", "probe"]);
    let rows = |groups: &[&[usize]]| -> Vec<String> {
        (0..records.len())
            .map(|row| {
                (0..records.len())
                    .map(|column| {
                        let same = row == column
                            || groups
                                .iter()
                                .any(|x| x.contains(&row) && x.contains(&column));
                        if same {
                            '1'
                        } else {
                            '0'
                        }
                    })
                    .collect()
            })
            .collect()
    };
    assert_eq!(out["matrix"], json!(rows(&[])));
    let basic: Vec<Value> = out["probe"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["basically"].clone())
        .collect();
    assert_eq!(
        json!(basic),
        json!(rows(&[&[0, 1], &[4, 5], &[7, 8], &[10, 11]]))
    );
}

#[test]
fn wallpaper_files_compare_flags_and_document_identity() {
    let base = file("a", 11, full_settings());
    differs(
        "wallpaper",
        &base,
        &[
            with(&base, "id", l(1)),
            with(&base, "accessHash", l(1)),
            with(&base, "isCreator", i(0)),
            with(&base, "isDefault", i(1)),
            with(&base, "isPattern", i(0)),
            with(&base, "isDark", i(1)),
            with(&base, "slug", s("b")),
            file("a", 12, full_settings()),
            file("a", 11, settings(&[])),
        ],
    );
}

#[test]
fn wallpapers_expose_and_replace_settings_except_colors_and_emoticons() {
    let records = variants();
    let out = run("wallpaper", &records, &["probe"]);
    let probes = out["probe"].as_array().unwrap();
    let field = |key: &str| json!(probes.iter().map(|x| x[key].clone()).collect::<Vec<_>>());
    assert_eq!(field("has"), json!([true, false, true, true, true, true]));
    assert_eq!(
        field("settings"),
        json!([
            hex(&full_settings()),
            null,
            hex(&settings(&[])),
            hex(&settings(&[9])),
            hex(&full_settings()),
            null
        ])
    );
    assert_eq!(
        field("updated"),
        hexes(&[
            builtin(replacement()),
            color(-1),
            gradient(Some(3), &[1, 2], replacement()),
            image(&[1], replacement()),
            file("slug", 11, replacement()),
            emoticon("e"),
        ])
    );
}

#[test]
fn emoticon_wallpapers_are_placeholder_files_carrying_the_emoticon() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"made":"emoticon","emoticons":["x"]}));
    let document = vec![
        ("i", media_id(0, 0)),
        ("prf", V::Nil),
        ("r", o("EmptyMediaResource", vec![])),
        ("pr", oa(vec![])),
        ("vr", oa(vec![])),
        ("cv", V::Nil),
        ("itd", V::Nil),
        ("mt", s("")),
        ("s64", V::Nil),
        ("at", oa(vec![])),
        ("arep", oa(vec![])),
    ];
    let expected = vec![
        ("v", i(3)),
        ("id", l(-1)),
        ("accessHash", l(-1)),
        ("isCreator", i(0)),
        ("isDefault", i(0)),
        ("isPattern", i(0)),
        ("isDark", i(0)),
        ("slug", s("")),
        ("file", o("TelegramMediaFile", document)),
        (
            "settings",
            nested(vec![
                ("b", i(0)),
                ("m", i(0)),
                ("colors", ia(&[])),
                ("e", s("x")),
            ]),
        ),
    ];
    assert_eq!(out, json!([[hex(&expected), 4294967295u32]]));
}

fn theme_settings(base: i32, outgoing: V, colors: &[i32], wallpaper: Option<Rec>) -> Rec {
    let mut out = vec![
        ("baseTheme", i(base)),
        ("accent", i(-3)),
        ("outgoingAccent", outgoing),
        ("messageColors", ia(colors)),
        ("animateMessageColors", i(1)),
    ];
    if let Some(wallpaper) = wallpaper {
        out.push(("wallpaper", o("TelegramWallpaperNativeCodable", wallpaper)));
    }
    out
}

#[test]
fn theme_settings_read_legacy_message_color_pairs_and_unknown_base_themes() {
    let complete = theme_settings(2, i(6), &[7, 8, 9], Some(color(3)));
    let bare = theme_settings(0, V::Nil, &[], None);
    let old = |extra: Rec| {
        let mut out = vec![("baseTheme", i(9)), ("accent", i(-3))];
        out.extend(extra);
        out
    };
    let read = |colors: &[i32]| {
        with(
            &theme_settings(0, V::Nil, colors, None),
            "animateMessageColors",
            i(0),
        )
    };
    recoded(
        "themeSettings",
        &[
            (complete.clone(), complete.clone()),
            (bare.clone(), bare.clone()),
            (old(vec![]), read(&[])),
            (
                old(vec![("topMessage", i(1)), ("bottomMessage", i(2))]),
                read(&[1, 2]),
            ),
            (old(vec![("topMessage", i(1))]), read(&[])),
            (
                old(vec![
                    ("messageColors", ia(&[])),
                    ("topMessage", i(1)),
                    ("bottomMessage", i(2)),
                ]),
                read(&[1, 2]),
            ),
        ],
    );
    differs(
        "themeSettings",
        &complete,
        &[
            with(&complete, "baseTheme", i(3)),
            with(&complete, "accent", i(1)),
            with(&complete, "outgoingAccent", V::Nil),
            with(&complete, "messageColors", ia(&[7])),
            with(&complete, "animateMessageColors", i(0)),
            theme_settings(2, i(6), &[7, 8, 9], Some(color(4))),
        ],
    );
}

fn theme(document: V, items: Option<Vec<Rec>>) -> Rec {
    let mut out = vec![
        ("id", l(1)),
        ("accessHash", l(2)),
        ("slug", s("s")),
        ("emoticon", s("e")),
        ("title", s("t")),
        ("file", document),
    ];
    if let Some(items) = items {
        let items = items
            .into_iter()
            .map(|x| ("TelegramThemeSettings", x))
            .collect();
        out.push(("settingsArray", oa(items)));
    }
    out.extend([
        ("isCreator", i(1)),
        ("isDefault", i(0)),
        ("installCount", i(5)),
    ]);
    out
}

fn document(id: i64) -> V {
    o("TelegramMediaFile", file_record(id))
}

#[test]
fn themes_move_the_legacy_single_settings_record_into_the_list() {
    let one = theme_settings(1, V::Nil, &[1], None);
    let two = theme_settings(2, V::Nil, &[2], None);
    let complete = theme(document(3), Some(vec![one.clone(), two.clone()]));
    let bare = without(&theme(V::Nil, None), &["emoticon", "installCount"]);
    let mut legacy = theme(V::Nil, None);
    legacy.push(("settings", o("TelegramThemeSettings", one.clone())));
    let mut preferred = theme(V::Nil, Some(vec![two.clone()]));
    preferred.push(("settings", o("TelegramThemeSettings", one.clone())));
    recoded(
        "theme",
        &[
            (complete.clone(), complete.clone()),
            (bare.clone(), bare.clone()),
            (legacy, theme(V::Nil, Some(vec![one]))),
            (preferred, theme(V::Nil, Some(vec![two.clone()]))),
        ],
    );
    differs(
        "theme",
        &complete,
        &[
            with(&complete, "id", l(9)),
            with(&complete, "accessHash", l(9)),
            with(&complete, "slug", s("x")),
            with(&complete, "emoticon", s("x")),
            with(&complete, "title", s("x")),
            with(&complete, "file", document(4)),
            with(&complete, "file", V::Nil),
            theme(document(3), Some(vec![two])),
            with(&complete, "isCreator", i(0)),
            with(&complete, "isDefault", i(1)),
            with(&complete, "installCount", i(6)),
        ],
    );
}

#[test]
fn empty_settings_lists_and_image_lists_are_stored_as_integer_arrays_and_read_back() {
    let mut empty_theme = theme(V::Nil, None);
    empty_theme.insert(6, ("settingsArray", ia(&[])));
    recoded("theme", &[(empty_theme.clone(), empty_theme)]);
    let empty_image = with(&image(&[], settings(&[])), "i", ia(&[]));
    recoded("wallpaper", &[(empty_image.clone(), empty_image)]);
}
