use serde_json::{json, Value};

#[path = "codec_wire.rs"]
mod codec_wire;
use codec_wire::*;

const SUITE: &str = "linked-codec_operations";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn made(specs: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, json!({ "made": specs }))
}

fn mark_all(thread: V, max_id: i32, counter: V) -> Rec {
    vec![
        ("threadId", thread),
        ("maxId", i(max_id)),
        ("counterVersion", counter),
    ]
}

#[test]
fn mark_all_unseen_operations_keep_nil_slots_and_default_the_max_id() {
    let full = mark_all(l(7), 9, i(3));
    let bare = mark_all(V::Nil, 5, V::Nil);
    let records = [
        full.clone(),
        bare.clone(),
        vec![],
        vec![("threadId", i(7)), ("counterVersion", l(3))],
    ];
    let normalized = hexes(&[
        full.clone(),
        bare.clone(),
        mark_all(V::Nil, -2147483647, V::Nil),
        mark_all(V::Nil, -2147483647, V::Nil),
    ]);
    for kind in ["mentions", "reactions"] {
        let out = run(kind, &records, &["bytes", "fields"]);
        assert_eq!(out["bytes"], normalized, "{kind}");
        assert_eq!(
            out["fields"],
            json!([
                {"threadId":7,"maxId":9,"counterVersion":3},
                {"threadId":null,"maxId":5,"counterVersion":null},
                {"threadId":null,"maxId":-2147483647,"counterVersion":null},
                {"threadId":null,"maxId":-2147483647,"counterVersion":null}
            ]),
            "{kind}"
        );
    }
    assert_eq!(
        made(json!([
            ["mentions", 7, 9, 3],
            ["mentions", null, 5, null],
            ["reactions", 7, 9, 3],
            ["reactions", null, 5]
        ])),
        json!([hex(&full), hex(&bare), hex(&full), hex(&bare)])
    );
}

fn reference(file: i64) -> Rec {
    vec![
        ("_r", i(0)),
        ("m", o("TelegramMediaFile", file_record(file))),
    ]
}

fn content(kind: &'static str, fields: Rec) -> Rec {
    vec![("c", o(kind, fields))]
}

fn added(kind: &'static str, id: i64, hash: i64, file: V) -> Rec {
    content(
        kind,
        vec![("r", i(0)), ("i", l(id)), ("h", l(hash)), ("fr", file)],
    )
}

fn removed(kind: &'static str, id: i64, hash: i64) -> Rec {
    content(kind, vec![("r", i(1)), ("i", l(id)), ("h", l(hash))])
}

fn plain(kind: &'static str, raw: i32) -> Rec {
    content(kind, vec![("r", i(raw))])
}

fn stored_reference(file: i64) -> V {
    o("MediaReference<TelegramMediaFile>", reference(file))
}

#[test]
fn recently_used_media_operations_store_their_case_and_file_reference() {
    let kind = "SynchronizeRecentlyUsedMediaOperationContent";
    let records = [
        added(kind, 11, 12, stored_reference(7)),
        added(kind, 11, 12, V::Nil),
        removed(kind, 13, 14),
        plain(kind, 2),
        plain(kind, 3),
        content(kind, vec![]),
        added(
            kind,
            1,
            2,
            o("MediaReference<TelegramMediaFile>", vec![("_r", i(0))]),
        ),
    ];
    let out = run("recent", &records, &["bytes"]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            records[0].clone(),
            records[1].clone(),
            records[2].clone(),
            records[3].clone(),
            records[4].clone(),
            added(kind, 0, 0, V::Nil),
            added(kind, 1, 2, V::Nil),
        ])
    );
    let out = run("recent", &records[1..5], &["fields"]);
    assert_eq!(
        out["fields"],
        json!([
            {"content":{"add":{"id":11,"accessHash":12,"fileReference":null}}},
            {"content":{"remove":{"id":13,"accessHash":14}}},
            {"content":"clear"},
            {"content":"sync"}
        ])
    );
    assert_eq!(
        made(json!([
            ["recent", "add", 11, 12, hex(&reference(7))],
            ["recent", "add", 11, 12, null],
            ["recent", "remove", 13, 14],
            ["recent", "clear"],
            ["recent", "sync"]
        ])),
        hexes(&records[0..5])
    );
}

#[test]
fn saved_sticker_and_gif_operations_number_sync_as_two() {
    for (codec, kind) in [
        ("stickers", "SynchronizeSavedStickersOperationContent"),
        ("gifs", "SynchronizeSavedGifsOperationContent"),
    ] {
        let records = [
            added(kind, 21, 22, stored_reference(8)),
            added(kind, 21, 22, V::Nil),
            removed(kind, 23, 24),
            plain(kind, 2),
            content(kind, vec![]),
        ];
        let out = run(codec, &records, &["bytes"]);
        assert_eq!(
            out["bytes"],
            hexes(&[
                records[0].clone(),
                records[1].clone(),
                records[2].clone(),
                records[3].clone(),
                added(kind, 0, 0, V::Nil),
            ]),
            "{codec}"
        );
        let out = run(codec, &records[1..4], &["fields"]);
        assert_eq!(
            out["fields"],
            json!([
                {"content":{"add":{"id":21,"accessHash":22,"fileReference":null}}},
                {"content":{"remove":{"id":23,"accessHash":24}}},
                {"content":"sync"}
            ]),
            "{codec}"
        );
        assert_eq!(
            made(json!([
                [codec, "add", 21, 22, hex(&reference(8))],
                [codec, "add", 21, 22, null],
                [codec, "remove", 23, 24],
                [codec, "sync"]
            ])),
            hexes(&records[0..4]),
            "{codec}"
        );
    }
}

fn channel(pts: i32, invalidated: V, synchronized: V) -> Rec {
    vec![
        ("pts", i(pts)),
        ("ipts", invalidated),
        ("sumi", synchronized),
    ]
}

#[test]
fn channel_state_updates_one_field_at_a_time_and_compares_all_three() {
    let full = channel(5, i(6), i(7));
    let empty = channel(0, V::Nil, V::Nil);
    let out = run(
        "channel",
        &[full.clone(), vec![]],
        &["bytes", "probe", "matrix"],
    );
    assert_eq!(out["bytes"], hexes(&[full, empty]));
    assert_eq!(out["matrix"], json!(["10", "01"]));
    assert_eq!(
        out["probe"],
        json!([
            [
                "(pts: 5, invalidatedPts: Optional(6), synchronizedUntilMessageId: Optional(7)",
                [
                    hex(&channel(100, i(6), i(7))),
                    hex(&channel(5, i(101), i(7))),
                    hex(&channel(5, i(6), i(102))),
                    hex(&channel(5, V::Nil, i(7))),
                    hex(&channel(5, i(6), V::Nil))
                ],
                [false, false, false, false, false],
                true,
                false
            ],
            [
                "(pts: 0, invalidatedPts: nil, synchronizedUntilMessageId: nil",
                [
                    hex(&channel(100, V::Nil, V::Nil)),
                    hex(&channel(0, i(101), V::Nil)),
                    hex(&channel(0, V::Nil, i(102))),
                    hex(&channel(0, V::Nil, V::Nil)),
                    hex(&channel(0, V::Nil, V::Nil))
                ],
                [false, false, false, true, true],
                true,
                false
            ]
        ])
    );
}

fn keywords(namespace: i32, id: i64, code: &str, input: &str, version: i32, time: i32) -> Rec {
    vec![
        ("i.n", i(namespace)),
        ("i.i", l(id)),
        ("lc", s(code)),
        ("ilc", s(input)),
        ("v", i(version)),
        ("t", i(time)),
    ]
}

#[test]
fn keyword_collections_are_identified_by_the_input_language_hash() {
    let base = keywords(2, 9, "en", "de", 3, 4);
    let records = [
        base.clone(),
        base.clone(),
        keywords(1, 9, "en", "de", 3, 4),
        keywords(2, 8, "en", "de", 3, 4),
        keywords(2, 9, "fr", "de", 3, 4),
        keywords(2, 9, "en", "fr", 3, 4),
        keywords(2, 9, "en", "de", 5, 4),
        keywords(2, 9, "en", "de", 3, 5),
        vec![],
    ];
    let out = run("keywords", &records, &["bytes", "same"]);
    assert_eq!(
        out["same"],
        json!([true, true, false, false, false, false, false, false, false])
    );
    let mut stored = records.to_vec();
    stored[8] = keywords(0, 0, "", "", 0, 0);
    assert_eq!(out["bytes"], hexes(&stored));
    let german = type_hash("de") as i64;
    let chinese = type_hash("zh-hans") as i64;
    assert_eq!(
        made(json!([
            ["keywords", "en", "de", 3, 4],
            ["keywords", "zh", "zh-hans", 1, 2]
        ])),
        json!([
            [2, german, hex(&keywords(2, german, "en", "de", 3, 4))],
            [
                2,
                chinese,
                hex(&keywords(2, chinese, "zh", "zh-hans", 1, 2))
            ]
        ])
    );
}

struct Secure {
    file: i64,
    hash: i64,
    size: i64,
    datacenter: i32,
    time: i32,
    digest: &'static [u8],
    secret: &'static [u8],
}

fn secure(value: Secure) -> Rec {
    vec![
        ("f", l(value.file)),
        ("a", l(value.hash)),
        ("n64", l(value.size)),
        ("d", i(value.datacenter)),
        ("t", i(value.time)),
        ("h", d(value.digest)),
        ("s", d(value.secret)),
    ]
}

fn secure_base() -> Secure {
    Secure {
        file: 11,
        hash: 12,
        size: 13,
        datacenter: 2,
        time: 3,
        digest: &[1, 2],
        secret: &[3],
    }
}

#[test]
fn secure_file_resources_widen_old_sizes_and_compare_the_whole_reference() {
    let base = secure(secure_base());
    let changed = [
        Secure {
            file: 99,
            ..secure_base()
        },
        Secure {
            hash: 99,
            ..secure_base()
        },
        Secure {
            size: 99,
            ..secure_base()
        },
        Secure {
            datacenter: 9,
            ..secure_base()
        },
        Secure {
            time: 9,
            ..secure_base()
        },
        Secure {
            digest: &[9],
            ..secure_base()
        },
        Secure {
            secret: &[9],
            ..secure_base()
        },
    ];
    let mut records = vec![base.clone(), base.clone()];
    records.extend(changed.into_iter().map(secure));
    let out = run("secure", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["same"],
        json!([true, true, false, false, false, false, false, false, false])
    );
    let old = with(&without(&base, &["n64"]), "n", i(-5));
    let both = with(&base, "n", i(-5));
    let out = run(
        "secure",
        &[base.clone(), old, both, vec![]],
        &["bytes", "probe"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[
            base.clone(),
            secure(Secure {
                size: -5,
                ..secure_base()
            }),
            base,
            secure(Secure {
                file: 0,
                hash: 0,
                size: 0,
                datacenter: 0,
                time: 0,
                digest: &[],
                secret: &[],
            }),
        ])
    );
    let id = "telegram-secure-file-11";
    let zero = "telegram-secure-file-0";
    assert_eq!(
        out["probe"],
        json!([
            [id, 2, 13, id, true, false],
            [id, 2, -5, id, true, false],
            [id, 2, 13, id, true, false],
            [zero, 0, 0, zero, true, false]
        ])
    );
}

fn preset(disabled: i32, sizes: [i64; 3], preload: i32, less_data: i32, bitrate: i32) -> Rec {
    vec![
        ("disabled", i(disabled)),
        ("photoSizeMax64", l(sizes[0])),
        ("videoSizeMax64", l(sizes[1])),
        ("fileSizeMax64", l(sizes[2])),
        ("preloadLargeVideo", i(preload)),
        ("lessDataForPhoneCalls", i(less_data)),
        ("videoUploadMaxbitrate", i(bitrate)),
    ]
}

fn autodownload(low: Rec, medium: Rec, high: Rec) -> Rec {
    vec![
        ("lowPreset", o("AutodownloadPresetSettings", low)),
        ("mediumPreset", o("AutodownloadPresetSettings", medium)),
        ("highPreset", o("AutodownloadPresetSettings", high)),
    ]
}

fn default_presets() -> [Rec; 3] {
    [
        preset(0, [1048576, 0, 0], 0, 1, 0),
        preset(0, [1048576, 2621440, 1048576], 0, 0, 0),
        preset(0, [1048576, 10485760, 3145728], 0, 0, 0),
    ]
}

#[test]
fn autodownload_presets_prefer_wide_sizes_and_read_flags_as_nonzero() {
    let old = vec![
        ("disabled", i(1)),
        ("photoSizeMax", i(100)),
        ("videoSizeMax", i(200)),
        ("fileSizeMax", i(300)),
        ("preloadLargeVideo", i(2)),
        ("lessDataForPhoneCalls", i(-1)),
        ("videoUploadMaxbitrate", i(9)),
    ];
    let mut both = preset(0, [1, 2, 3], 0, 0, 4);
    both.extend([
        ("photoSizeMax", i(100)),
        ("videoSizeMax", i(200)),
        ("fileSizeMax", i(300)),
    ]);
    let out = run("preset", &[old, both, vec![]], &["bytes", "fields"]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            preset(1, [100, 200, 300], 1, 1, 9),
            preset(0, [1, 2, 3], 0, 0, 4),
            preset(0, [0, 0, 0], 0, 0, 0),
        ])
    );
    assert_eq!(
        out["fields"][0],
        json!({"disabled":true,"photoSizeMax":100,"videoSizeMax":200,"fileSizeMax":300,
            "preloadLargeVideo":true,"lessDataForPhoneCalls":true,"videoUploadMaxbitrate":9})
    );
}

#[test]
fn autodownload_settings_fill_each_unreadable_preset_from_the_defaults() {
    let [low, medium, high] = default_presets();
    let custom = preset(1, [5, 6, 7], 1, 0, 8);
    let records = [
        autodownload(custom.clone(), custom.clone(), custom.clone()),
        vec![],
        vec![
            ("lowPreset", i(1)),
            (
                "mediumPreset",
                o("AutodownloadPresetSettings", custom.clone()),
            ),
        ],
    ];
    let out = run("autodownload", &records, &["bytes"]);
    let defaults = autodownload(low.clone(), medium, high.clone());
    assert_eq!(
        out["bytes"],
        hexes(&[
            records[0].clone(),
            defaults.clone(),
            autodownload(low, custom, high),
        ])
    );
    assert_eq!(made(json!([["defaults"]])), json!([hex(&defaults)]));
}
