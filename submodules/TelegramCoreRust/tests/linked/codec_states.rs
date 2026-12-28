#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_states";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn channel_state() -> Rec {
    vec![
        ("isTestingEnvironment", i(1)),
        ("masterDatacenterId", i(2)),
        ("peerId", l(5)),
        (
            "state",
            o(
                "State",
                vec![("pts", i(1)), ("qts", i(2)), ("date", i(3)), ("seq", i(4))],
            ),
        ),
        (
            "invalidatedChannels",
            oa(vec![(
                "InvalidatedChannel",
                vec![("i", l(6)), ("p", i(7)), ("m", l(8))],
            )]),
        ),
    ]
}

#[test]
fn authorized_states_compare_every_part_and_describe_their_counters() {
    let base = channel_state();
    let fresh = vec![
        ("isTestingEnvironment", i(0)),
        ("masterDatacenterId", i(0)),
        ("peerId", l(0)),
        ("invalidatedChannels", oa(vec![])),
    ];
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "masterDatacenterId", i(4)),
        without(&base, &["state"]),
        vec![],
    ];
    let out = run("authorized", &records, &["bytes", "probe"]);
    let mut stored = records.clone();
    stored[4] = fresh;
    assert_eq!(out["bytes"], hexes(&stored));
    assert_eq!(
        out["probe"][0],
        json!({
            "same": [true, true, false, false, false],
            "foreign": false,
            "state": "(pts: 1, qts: 2, seq: 4, date: 3)"
        })
    );
    assert_eq!(out["probe"][3]["state"], Value::Null);
}

#[test]
fn regular_chat_states_compare_only_their_invalidated_point() {
    let records = [
        vec![("ipts", i(3))],
        vec![("ipts", i(3))],
        vec![("ipts", i(4))],
        vec![],
    ];
    let out = run("regular", &records, &["bytes", "probe"]);
    assert_eq!(
        out["bytes"],
        hexes(&[
            records[0].clone(),
            records[1].clone(),
            records[2].clone(),
            vec![("ipts", V::Nil)]
        ])
    );
    let updated = json!([hex(&vec![("ipts", i(9))]), hex(&vec![("ipts", V::Nil)])]);
    assert_eq!(
        out["probe"][0],
        json!({
            "same": [[true, true], [true, true], [false, false], [false, false]],
            "foreign": false,
            "updated": updated
        })
    );
    assert_eq!(
        out["probe"][3]["same"],
        json!([[false, false], [false, false], [false, false], [true, true]])
    );
}

#[test]
fn pending_message_actions_without_data_equal_only_their_own_kind() {
    for (kind, expected) in [
        ("consume", [true, false, false]),
        ("readReaction", [false, true, false]),
        ("sendScheduled", [false, false, true]),
    ] {
        let out = run(kind, &[vec![]], &["bytes", "probe"]);
        assert_eq!(out, json!({"bytes": [""], "probe": [expected]}), "{kind}");
    }
}

#[test]
fn expired_media_remembers_which_kind_expired() {
    let records = [
        vec![],
        vec![("d", i(2))],
        vec![("d", i(2))],
        vec![("d", i(3))],
    ];
    let out = run("expired", &records, &["bytes", "matrix", "probe"]);
    let mut stored = records.clone();
    stored[0] = vec![("d", i(0))];
    assert_eq!(out["bytes"], hexes(&stored));
    assert_eq!(out["matrix"], json!(["1000", "0110", "0110", "0001"]));
    assert_eq!(out["probe"][0], json!([true, false, true, false]));
}

#[test]
fn contact_media_omits_an_absent_peer_and_compares_every_field() {
    let full = vec![
        ("n.f", s("a")),
        ("n.l", s("b")),
        ("pn", s("1")),
        ("p", l(5)),
        ("vc", s("v")),
    ];
    let records = [
        full.clone(),
        full.clone(),
        with(&full, "n.f", s("c")),
        with(&full, "n.l", s("c")),
        with(&full, "pn", s("2")),
        without(&full, &["p"]),
        with(&full, "vc", V::Nil),
        vec![],
    ];
    let out = run("contactMedia", &records, &["bytes", "matrix", "probe"]);
    let mut stored = records.clone();
    stored[7] = vec![
        ("n.f", s("")),
        ("n.l", s("")),
        ("pn", s("")),
        ("vc", V::Nil),
    ];
    assert_eq!(out["bytes"], hexes(&stored));
    assert_eq!(
        out["matrix"],
        json!([
            "11000000", "11000000", "00100000", "00010000", "00001000", "00000100", "00000010",
            "00000001"
        ])
    );
    assert_eq!(out["probe"][0], json!([true, false, true, false]));
}

#[test]
fn unsupported_media_is_empty_and_always_equal_to_itself() {
    let out = run(
        "unsupported",
        &[vec![], vec![]],
        &["bytes", "matrix", "probe"],
    );
    assert_eq!(
        out,
        json!({
            "bytes": ["", ""],
            "matrix": ["11", "11"],
            "probe": [[true, false, true, false], [true, false, true, false]]
        })
    );
}

fn local_resource() -> V {
    o(
        "LocalFileMediaResource",
        vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))],
    )
}

fn sticker(file: i64, names: &[&str]) -> Rec {
    let file = with(&file_record(file), "r", local_resource());
    vec![("f", o("TelegramMediaFile", file)), ("sr", sa(names))]
}

#[test]
fn legacy_saved_stickers_never_equal_each_other_until_stored_again() {
    let records = [sticker(7, &["a"]), sticker(7, &["a"]), sticker(7, &["b"])];
    let out = run("sticker", &records, &["matrix", "probe"]);
    assert_eq!(out["matrix"], json!(["100", "010", "001"]));
    assert_eq!(
        out["probe"][0],
        json!({"id": [5, 7], "reread": [5, 7], "stable": true, "same": true})
    );
}

#[test]
fn saved_stickers_without_a_readable_file_fail_to_decode() {
    let records = [
        vec![("fd", d(&[1, 2, 3])), ("sr", sa(&["a"]))],
        vec![("sr", sa(&["a"]))],
    ];
    let out = run("sticker", &records, &["fields"]);
    assert_eq!(out["fields"], json!([null, null]));
}

#[test]
fn files_keep_a_video_cover_and_accept_records_without_alternatives() {
    let plain = with(&file_record(7), "r", local_resource());
    let covered = with(&plain, "cv", o("TelegramMediaImage", image_record(1)));
    let out = run(
        "file",
        &[covered.clone(), without(&plain, &["arep"])],
        &["bytes", "flat"],
    );
    assert_eq!(out["bytes"], hexes(&[covered.clone(), plain.clone()]));
    assert_eq!(out["back"], hexes(&[covered, plain]));
}

#[test]
fn links_mentions_and_addresses_are_hidden_from_suspicious_peers() {
    let kinds: Vec<i32> = (0..=20).chain([i32::MAX]).collect();
    let records: Vec<Rec> = kinds
        .iter()
        .map(|kind| vec![("start", i(0)), ("end", i(1)), ("_rawValue", i(*kind))])
        .collect();
    let out = run("entity", &records, &["probe"]);
    let shown: Vec<bool> = kinds
        .iter()
        .map(|kind| ![1, 2, 4, 5, 10, 11, 16, 20].contains(kind))
        .collect();
    assert_eq!(out["probe"], json!(shown));
}

#[test]
fn a_peer_is_suspicious_when_it_can_be_reported_or_blocked() {
    let records: Vec<Rec> = [0, 2, 8, 10, 4]
        .iter()
        .map(|flags| vec![("flags", i(*flags))])
        .collect();
    let out = run("status", &records, &["probe"]);
    assert_eq!(
        out["probe"],
        json!([
            [false, false],
            [true, false],
            [true, false],
            [true, false],
            [false, false]
        ])
    );
}

#[test]
fn a_cloud_sound_without_a_file_falls_back_to_the_default_sound() {
    let story = o(
        "PeerStoryNotificationSettings",
        vec![
            ("m", i(1)),
            ("hs", i(2)),
            (
                "s",
                o(
                    "PeerMessageSound",
                    vec![("s.v", i(4)), ("s.cloud.fileId", l(5032932652722685163))],
                ),
            ),
        ],
    );
    let out = run(
        "message",
        &[
            vec![("s.v", i(4))],
            vec![("s.v", i(4)), ("s.cloud.fileId", l(7))],
        ],
        &["bytes"],
    );
    let head = vec![("e", i(0)), ("p", i(0))];
    let fallback = [head.clone(), vec![("s.v", i(3)), ("stor", story.clone())]].concat();
    let cloud = [
        head,
        vec![("s.v", i(4)), ("s.cloud.fileId", l(7)), ("stor", story)],
    ]
    .concat();
    assert_eq!(out["bytes"], hexes(&[fallback, cloud]));
}

#[test]
fn changelog_and_privacy_settings_default_what_is_missing() {
    let versions = vec![("checkedVersion", s("1")), ("previousVersion", s("2"))];
    let out = run("changelog", &[vec![], versions.clone()], &["bytes"]);
    let empty = vec![("checkedVersion", s("")), ("previousVersion", s(""))];
    assert_eq!(out["bytes"], hexes(&[empty, versions]));

    let previews = |value: V| vec![("enableSecretChatWebpagePreviews", value)];
    let out = run(
        "privacy",
        &[vec![], previews(i(5)), previews(i(0))],
        &["bytes", "probe"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[previews(V::Nil), previews(i(1)), previews(i(0))])
    );
    assert_eq!(
        out["probe"][0],
        json!([hex(&previews(i(1))), hex(&previews(i(0)))])
    );
}

#[test]
fn logging_settings_redact_unless_told_otherwise() {
    let logging = |file: i32, console: i32, redact: i32| {
        vec![
            ("logToFile", i(file)),
            ("logToConsole", i(console)),
            ("redactSensitiveData", i(redact)),
        ]
    };
    let out = run("logging", &[vec![]], &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[logging(0, 0, 1)]));
    assert_eq!(
        out["probe"][0],
        json!([
            hex(&logging(1, 0, 1)),
            hex(&logging(0, 1, 1)),
            hex(&logging(0, 0, 0))
        ])
    );
}

#[test]
fn remote_storage_requires_its_datacenter() {
    let storage = |id: i32| vec![("webDocumentsHostDatacenterId", i(id))];
    let out = run(
        "storage",
        &[storage(4), storage(4), storage(5), vec![]],
        &["matrix", "bytes"],
    );
    assert_eq!(out["matrix"], json!(["110-", "110-", "001-", "----"]));
    assert_eq!(out["bytes"][0], hex(&storage(4)).as_str());
    assert_eq!(out["bytes"][3], Value::Null);
}

fn color() -> Vec<u8> {
    bytes(&vec![("v", i(1)), ("c", i(-1))])
}

fn emoticon() -> Vec<u8> {
    bytes(&vec![("v", i(5)), ("e", s("x"))])
}

fn wallpapers(items: &[&[u8]]) -> Rec {
    vec![("wallpapers", da(items))]
}

#[test]
fn wallpaper_lists_nest_each_wallpaper_as_data() {
    let both = wallpapers(&[&color(), &emoticon()]);
    let out = run("wallpapers", &[both.clone(), vec![]], &["bytes"]);
    assert_eq!(out["bytes"], json!([hex(&both), null]));
}

#[test]
fn updating_wallpapers_appends_to_the_stored_list() {
    let out = call(json!({"added":[hex_of(&color()), hex_of(&emoticon())]}));
    assert_eq!(
        out,
        json!([
            root("WallpapersState", wallpapers(&[&color()])),
            root("WallpapersState", wallpapers(&[&color(), &emoticon()]))
        ])
    );
}
