#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_bots";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn recoded(kind: &str, cases: &[(Rec, Option<Rec>)]) {
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Value> = cases
        .iter()
        .map(|x| x.1.as_ref().map_or(Value::Null, |x| json!(hex(x))))
        .collect();
    let out = run(kind, &inputs, &["bytes"]);
    assert_eq!(out["bytes"], json!(expected), "{kind}");
}

fn kept(record: Rec) -> (Rec, Option<Rec>) {
    (record.clone(), Some(record))
}

fn compared(kind: &str, base: &Rec, changes: &[(Rec, bool)]) {
    let mut records = vec![base.clone(), base.clone()];
    records.extend(changes.iter().map(|x| x.0.clone()));
    let out = run(kind, &records, &["same"]);
    let expected: Vec<bool> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|x| x.1))
        .collect();
    assert_eq!(out["same"], json!(expected), "{kind}");
}

fn command(ephemeral: i32) -> Rec {
    vec![("t", s("start")), ("d", s("Start")), ("e", i(ephemeral))]
}

fn menu() -> Rec {
    vec![("v", i(1)), ("t", s("Open")), ("u", s("https://a"))]
}

fn app_settings(color: V) -> Rec {
    vec![
        ("pd", color_data(&color)),
        ("b", color.clone()),
        ("bd", color.clone()),
        ("h", color.clone()),
        ("hd", color),
    ]
}

fn color_data(color: &V) -> V {
    match color {
        V::Nil => V::Nil,
        _ => d(&[1, 2]),
    }
}

fn verifier(description: V, entities: V) -> Rec {
    vec![
        ("i", l(9)),
        ("cn", s("Co")),
        ("d", description),
        ("de", entities),
        ("md", b(true)),
    ]
}

fn video_file(id: i64) -> Rec {
    let resource = o(
        "LocalFileMediaResource",
        vec![("f", l(id)), ("sr", b(false)), ("s64", V::Nil)],
    );
    with(&file_record(id), "r", resource)
}

fn full_info() -> Rec {
    vec![
        ("d", s("About")),
        ("ph", o("TelegramMediaImage", image_record(1))),
        ("vid", o("TelegramMediaFile", video_file(2))),
        ("c", oa(vec![("BotCommand", command(1))])),
        ("b", o("BotMenuButton", menu())),
        ("pp", s("https://p")),
        ("as", o("BotAppSettings", app_settings(i(3)))),
        ("vs", o("BotVerifierSettings", verifier(s("x"), oa(vec![])))),
    ]
}

fn bare_info() -> Rec {
    vec![
        ("d", s("")),
        ("ph", V::Nil),
        ("vid", V::Nil),
        ("c", oa(vec![])),
        ("b", o("BotMenuButton", vec![("v", i(0))])),
        ("pp", V::Nil),
        ("as", V::Nil),
        ("vs", V::Nil),
    ]
}

#[test]
fn bot_info_keeps_every_part_and_defaults_the_menu_to_commands() {
    recoded("info", &[kept(full_info()), (vec![], Some(bare_info()))]);
}

#[test]
fn bot_info_equality_ignores_the_video() {
    let base = full_info();
    compared(
        "info",
        &base,
        &[
            (with(&base, "vid", V::Nil), true),
            (with(&base, "d", s("Other")), false),
            (with(&base, "c", oa(vec![])), false),
            (
                with(&base, "b", o("BotMenuButton", vec![("v", i(0))])),
                false,
            ),
            (with(&base, "ph", V::Nil), false),
            (
                with(&base, "ph", o("TelegramMediaImage", image_record(5))),
                false,
            ),
            (with(&base, "pp", V::Nil), false),
            (with(&base, "as", V::Nil), false),
            (with(&base, "vs", V::Nil), false),
        ],
    );
}

#[test]
fn bot_parts_read_missing_values_as_empty() {
    recoded(
        "command",
        &[
            kept(command(1)),
            kept(command(0)),
            (vec![], Some(vec![("t", s("")), ("d", s("")), ("e", i(0))])),
        ],
    );
    recoded(
        "menu",
        &[
            kept(menu()),
            (vec![("v", i(2))], Some(vec![("v", i(0))])),
            (
                vec![("v", i(1))],
                Some(vec![("v", i(1)), ("t", s("")), ("u", s(""))]),
            ),
        ],
    );
    recoded(
        "app",
        &[
            kept(app_settings(i(7))),
            (vec![], Some(app_settings(V::Nil))),
        ],
    );
    recoded(
        "verifier",
        &[
            kept(verifier(V::Nil, V::Nil)),
            (
                vec![],
                Some(vec![
                    ("i", l(0)),
                    ("cn", s("")),
                    ("d", V::Nil),
                    ("de", V::Nil),
                    ("md", b(false)),
                ]),
            ),
        ],
    );
}

fn option(transaction: Option<&str>, product: Option<&str>) -> Rec {
    let mut out = vec![
        ("isCurrent", b(true)),
        ("months", i(12)),
        ("currency", s("USD")),
        ("amount", l(999)),
        ("botUrl", s("u")),
    ];
    if let Some(value) = transaction {
        out.push(("transactionId", s(value)));
    }
    out.push(("availableForUpgrade", b(false)));
    if let Some(value) = product {
        out.push(("storeProductId", s(value)));
    }
    out
}

fn wrapped_file(id: i64) -> Rec {
    let root = vec![("_", o("TelegramMediaFile", video_file(id)))];
    vec![("data", d(&bytes(&root)))]
}

fn premium(videos: V, options: Vec<Rec>) -> Rec {
    vec![
        ("status", s("ok")),
        ("statusEntities", ia(&[])),
        ("videos", videos),
        (
            "premiumProductOptions",
            oa(options
                .into_iter()
                .map(|x| ("PremiumProductOption", x))
                .collect()),
        ),
    ]
}

#[test]
fn premium_promo_stores_videos_as_key_value_pairs() {
    let videos = oa(vec![(
        "DictionaryPair",
        vec![
            ("k", s("gifts")),
            ("v", o("TelegramMediaFile", wrapped_file(3))),
        ],
    )]);
    let full = premium(videos, vec![option(Some("t"), Some("p"))]);
    let out = run("premium", &[full.clone()], &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[full.clone()]));
    assert_eq!(out["probe"], json!([["gifts"]]));
    recoded(
        "premium",
        &[
            (without(&full, &["status"]), None),
            (without(&full, &["videos"]), None),
            (without(&full, &["premiumProductOptions"]), None),
        ],
    );
    recoded(
        "option",
        &[
            kept(option(None, None)),
            kept(option(Some("t"), Some("p"))),
            (without(&option(None, None), &["months"]), None),
        ],
    );
    super::require_linked_backend();
    let empty = vec![
        ("status", s("")),
        ("statusEntities", ia(&[])),
        ("videos", ia(&[])),
        ("premiumProductOptions", ia(&[])),
    ];
    assert_eq!(
        crate::common::invoke(SUITE, json!({"defaultPremium": true})),
        json!(hex(&empty))
    );
}

fn text(out: &mut Vec<u8>, value: &[u8]) {
    out.extend_from_slice(&(value.len() as i32).to_le_bytes());
    out.extend_from_slice(value);
}

fn entry(flags: u8, parts: &[&[u8]]) -> Vec<u8> {
    let mut out = vec![flags];
    for part in parts {
        text(&mut out, part);
    }
    out
}

fn localization(version: i32, entries: &[Vec<u8>]) -> Rec {
    vec![
        ("v", i(version)),
        ("c", i(entries.len() as i32)),
        ("d", d(&entries.concat())),
    ]
}

#[test]
fn localization_entries_are_packed_with_a_flag_byte_per_plural_form() {
    let entries = [
        entry(0, &[b"k", b"v"]),
        entry(63, &[b"all", b"0", b"1", b"2", b"3", b"4", b"o"]),
        entry(1, &[b"other", b"o"]),
        entry(5, &[b"one", b"1", b"o"]),
    ];
    let full = localization(8, &entries);
    let out = run("localization", &[full.clone(), vec![]], &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[full, localization(0, &[])]));
    assert_eq!(out["probe"][0]["version"], json!(8));
    assert_eq!(out["probe"][0]["keys"], json!(["k", "all", "other", "one"]));
    assert_eq!(
        out["probe"][0]["entries"],
        json!([
            {"string": {"key": "k", "value": "v"}},
            {"pluralizedString": {"key": "all", "zero": "0", "one": "1", "two": "2", "few": "3", "many": "4", "other": "o"}},
            {"pluralizedString": {"key": "other", "zero": null, "one": null, "two": null, "few": null, "many": null, "other": "o"}},
            {"pluralizedString": {"key": "one", "zero": null, "one": "1", "two": null, "few": null, "many": null, "other": "o"}}
        ])
    );
}

#[test]
fn localization_skips_entries_that_are_not_text() {
    let entries = [
        entry(0, &[b"\xff", b"v"]),
        entry(0, &[b"k", b"\xff"]),
        entry(1, &[b"p", b"\xff"]),
        entry(0, &[b"good", b"v"]),
    ];
    recoded(
        "localization",
        &[(
            localization(1, &entries),
            Some(localization(1, &entries[3..])),
        )],
    );
}

#[test]
fn localizations_compare_entries_and_not_versions() {
    let base = localization(1, &[entry(0, &[b"k", b"v"])]);
    compared(
        "localization",
        &base,
        &[
            (localization(2, &[entry(0, &[b"k", b"v"])]), true),
            (localization(1, &[entry(0, &[b"k", b"w"])]), false),
            (localization(1, &[]), false),
        ],
    );
}

fn component(code: &str, name: &str, version: i32, plural: Option<&str>) -> Rec {
    let mut out = vec![
        ("lc", s(code)),
        ("localizedName", s(name)),
        (
            "loc",
            o(
                "Localization",
                localization(version, &[entry(0, &[b"k", code.as_bytes()])]),
            ),
        ),
    ];
    if let Some(value) = plural {
        out.push(("cpl", s(value)));
    }
    out
}

#[test]
fn localization_components_need_their_strings() {
    let full = component("de", "Deutsch", 1, Some("de"));
    let empty_name = component("de", "", 1, None);
    recoded(
        "component",
        &[
            kept(full.clone()),
            (
                without(&empty_name, &["localizedName"]),
                Some(empty_name.clone()),
            ),
            (without(&full, &["loc"]), None),
        ],
    );
    compared(
        "component",
        &full,
        &[
            (component("fr", "Deutsch", 1, Some("de")), false),
            (component("de", "German", 1, Some("de")), false),
            (component("de", "Deutsch", 2, Some("de")), true),
            (component("de", "Deutsch", 1, None), false),
        ],
    );
}

#[test]
fn old_localization_settings_become_a_primary_component() {
    let primary = o("LocalizationComponent", component("de", "D", 1, None));
    let secondary = o("LocalizationComponent", component("fr", "F", 1, None));
    let both = vec![
        ("primaryComponent", primary.clone()),
        ("secondaryComponent", secondary),
    ];
    let single = vec![("primaryComponent", primary.clone())];
    let old = without(&component("de", "", 1, None), &["localizedName"]);
    let upgraded = vec![(
        "primaryComponent",
        o("LocalizationComponent", component("de", "", 1, None)),
    )];
    recoded(
        "localizationSettings",
        &[
            kept(both.clone()),
            kept(single.clone()),
            (old, Some(upgraded)),
            (vec![("lc", s("de"))], None),
            (vec![], None),
        ],
    );
    compared(
        "localizationSettings",
        &both,
        &[
            (single, false),
            (
                with(
                    &both,
                    "primaryComponent",
                    o("LocalizationComponent", component("es", "D", 1, None)),
                ),
                false,
            ),
        ],
    );
}

fn language(base: Option<&str>) -> Rec {
    let optional = |value: Option<&str>| value.map_or(V::Nil, s);
    vec![
        ("lc", s("de")),
        ("nlc", optional(base)),
        ("cpc", optional(base)),
        ("t", s("German")),
        ("lt", s("Deutsch")),
        ("of", i(1)),
        ("tsc", i(10)),
        ("lsc", i(9)),
        ("platformUrl", s("u")),
    ]
}

fn blank_language() -> Rec {
    vec![
        ("lc", s("")),
        ("nlc", V::Nil),
        ("cpc", V::Nil),
        ("t", s("")),
        ("lt", s("")),
        ("of", i(0)),
        ("tsc", i(0)),
        ("lsc", i(0)),
        ("platformUrl", s("")),
    ]
}

#[test]
fn language_descriptions_store_absent_codes_differently_in_each_coder() {
    recoded(
        "language",
        &[
            kept(language(Some("nl"))),
            kept(language(None)),
            (vec![], Some(blank_language())),
        ],
    );
    let coded = |base: Option<&str>| {
        let mut out = language(base);
        if base.is_none() {
            out = without(&out, &["nlc", "cpc"]);
        }
        out
    };
    recoded(
        "codedLanguage",
        &[
            kept(coded(Some("nl"))),
            kept(coded(None)),
            (
                vec![("nlc", i(1))],
                Some(without(&blank_language(), &["nlc", "cpc"])),
            ),
        ],
    );
    let base = language(Some("nl"));
    let changes = [
        ("lc", s("x")),
        ("nlc", V::Nil),
        ("cpc", V::Nil),
        ("t", s("x")),
        ("lt", s("x")),
        ("of", i(0)),
        ("tsc", i(1)),
        ("lsc", i(1)),
        ("platformUrl", s("x")),
    ]
    .map(|(key, value)| (with(&base, key, value), false));
    compared("language", &base, &changes);
}
