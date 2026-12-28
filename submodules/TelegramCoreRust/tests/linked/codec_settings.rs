#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_settings";
const CLASSIC: i64 = 5078299559046677200;
const MODERN: i64 = 5078299559046677208;
const DEFAULT_SOUND: i64 = 5032932652722685163;

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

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

fn silent() -> Rec {
    vec![("s.v", i(0))]
}

fn system() -> Rec {
    vec![("s.v", i(3))]
}

fn cloud(id: i64) -> Rec {
    vec![("s.v", i(4)), ("s.cloud.fileId", l(id))]
}

fn bundled(kind: i32, id: i32) -> Rec {
    vec![("s.v", i(kind)), ("s.i", i(id))]
}

fn story(mute: i32, hide: i32, sound: Rec) -> V {
    o(
        "PeerStoryNotificationSettings",
        vec![
            ("m", i(mute)),
            ("hs", i(hide)),
            ("s", o("PeerMessageSound", sound)),
        ],
    )
}

fn plain_story() -> V {
    story(0, 0, system())
}

fn peer(mute: Vec<(&'static str, V)>, sound: Rec, previews: i32, stories: V) -> Rec {
    let mut out = mute;
    out.extend(sound);
    out.extend([("p.v", i(previews)), ("stor", stories)]);
    out
}

fn mute(kind: i32) -> Vec<(&'static str, V)> {
    vec![("m.v", i(kind))]
}

fn until(time: i32) -> Vec<(&'static str, V)> {
    vec![("m.v", i(1)), ("m.u", i(time))]
}

#[test]
fn peer_settings_read_every_mute_preview_and_story_value() {
    let full = peer(until(100), cloud(7), 1, story(2, 1, bundled(1, 4)));
    let upgraded = peer(until(100), cloud(7), 1, story(2, 1, cloud(MODERN + 4)));
    let out = run(
        "peer",
        &[
            vec![],
            full,
            peer(mute(2), system(), 2, plain_story()),
            peer(mute(7), silent(), 0, story(9, 0, system())),
            peer(mute(0), silent(), 0, story(0, 9, system())),
        ],
        &["bytes"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[
            peer(mute(0), silent(), 0, plain_story()),
            upgraded,
            peer(mute(2), system(), 2, plain_story()),
            peer(mute(0), silent(), 0, plain_story()),
            peer(mute(0), silent(), 0, plain_story()),
        ])
    );
}

#[test]
fn bundled_sounds_are_upgraded_to_cloud_files_on_read() {
    let cases = [
        (bundled(1, 0), MODERN),
        (bundled(1, 1), MODERN + 1),
        (bundled(1, 100), DEFAULT_SOUND),
        (bundled(1, 50), MODERN),
        (vec![("s.v", i(1))], MODERN),
        (bundled(2, 0), CLASSIC),
        (bundled(2, 7), CLASSIC + 7),
        (bundled(2, 50), MODERN),
        (vec![("s.v", i(4))], 0),
    ];
    let records: Vec<Rec> = cases
        .iter()
        .map(|x| peer(mute(2), x.0.clone(), 0, plain_story()))
        .collect();
    let expected: Vec<Rec> = cases
        .iter()
        .map(|x| peer(mute(2), cloud(x.1), 0, plain_story()))
        .collect();
    let out = run("peer", &records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&expected));
}

#[test]
fn a_timed_mute_resets_to_unmuted_and_counts_as_removed() {
    let with_mute = |m: Vec<(&'static str, V)>| peer(m, system(), 0, plain_story());
    let records = [
        with_mute(mute(0)),
        with_mute(until(100)),
        with_mute(until(i32::MAX)),
        with_mute(mute(2)),
    ];
    let out = run("peer", &records, &["probe", "matrix"]);
    assert_eq!(
        out["probe"],
        json!([
            {"behavior": null, "removed": [false, true]},
            {"behavior": [100, hex(&with_mute(mute(2)))], "removed": [true, true]},
            {"behavior": null, "removed": [true, true]},
            {"behavior": null, "removed": [false, false]}
        ])
    );
    assert_eq!(out["matrix"], json!(["1000", "0100", "0010", "0001"]));
}

#[test]
fn peer_settings_differ_by_sound_previews_and_story() {
    let base = peer(mute(2), cloud(1), 0, plain_story());
    let records = [
        base.clone(),
        base.clone(),
        peer(mute(2), cloud(2), 0, plain_story()),
        peer(mute(2), silent(), 0, plain_story()),
        peer(mute(2), system(), 0, plain_story()),
        peer(mute(2), cloud(1), 1, plain_story()),
        peer(mute(2), cloud(1), 0, story(1, 0, system())),
    ];
    let out = run("peer", &records, &["same"]);
    assert_eq!(
        out["same"],
        json!([true, true, false, false, false, false, false])
    );
}

#[test]
fn bundled_sounds_built_in_memory_are_stored_as_bundled() {
    let out = call(json!({"built": [
        ["modern", 3],
        ["classic", 5],
        ["cloud", 9],
        ["none"],
        ["default"],
    ]}));
    let sounds = [bundled(1, 3), bundled(2, 5), cloud(9), silent(), system()];
    let expected: Vec<Value> = sounds
        .iter()
        .map(|sound| {
            let coded = vec![
                ("muteState", o("PeerMuteState", mute(2))),
                ("messageSound", o("PeerMessageSound", sound.clone())),
                (
                    "displayPreviews",
                    o("PeerNotificationDisplayPreviews", vec![("p.v", i(0))]),
                ),
                ("stor", plain_story()),
            ];
            json!([
                hex(&peer(mute(2), sound.clone(), 0, plain_story())),
                hex(&coded)
            ])
        })
        .collect();
    assert_eq!(out, json!(expected));
}

#[test]
fn peer_setting_updates_replace_one_field() {
    let base = peer(mute(2), cloud(1), 0, plain_story());
    let cases = [
        (json!(50), true, until(50), 1),
        (json!("unmuted"), false, mute(2), 2),
        (json!("default"), true, mute(0), 1),
    ];
    for (value, show, muted, previews) in cases {
        let out = call(json!({"updates": {"record": hex(&base), "mute": value, "show": show}}));
        assert_eq!(
            out,
            hexes(&[
                peer(muted, cloud(1), 0, plain_story()),
                peer(mute(2), cloud(1), previews, plain_story()),
                peer(mute(2), cloud(1), 0, story(2, 1, silent())),
            ])
        );
    }
}

fn coded(stories: Option<V>) -> Rec {
    let mut out = vec![
        ("muteState", o("PeerMuteState", until(9))),
        ("messageSound", o("PeerMessageSound", cloud(3))),
        (
            "displayPreviews",
            o("PeerNotificationDisplayPreviews", vec![("p.v", i(2))]),
        ),
    ];
    if let Some(stories) = stories {
        out.push(("stor", stories));
    }
    out
}

#[test]
fn coded_peer_settings_need_everything_but_the_story() {
    recoded(
        "coded",
        &[
            kept(coded(Some(story(1, 2, cloud(4))))),
            (coded(None), Some(coded(Some(plain_story())))),
            (without(&coded(None), &["muteState"]), None),
            (without(&coded(None), &["messageSound"]), None),
            (without(&coded(None), &["displayPreviews"]), None),
        ],
    );
}

#[test]
fn coded_sounds_upgrade_bundled_ids_and_drop_a_missing_cloud_file() {
    recoded(
        "sound",
        &[
            kept(silent()),
            kept(system()),
            kept(cloud(12)),
            (bundled(1, 0), Some(cloud(MODERN))),
            (vec![("s.v", i(1))], Some(cloud(MODERN))),
            (bundled(2, 1), Some(cloud(CLASSIC + 1))),
            (vec![("s.v", i(2))], Some(cloud(CLASSIC))),
            (vec![("s.v", i(4))], Some(system())),
            (vec![], None),
        ],
    );
    let out = run(
        "sound",
        &[silent(), system(), cloud(12)],
        &["probe", "matrix"],
    );
    assert_eq!(
        out["probe"],
        json!(["none", "default", {"cloud": {"fileId": 12}}])
    );
    assert_eq!(out["matrix"], json!(["100", "010", "001"]));
}

#[test]
fn coded_mute_previews_story_and_reaction_values_reject_unknown_ones() {
    recoded(
        "mute",
        &[
            kept(mute(0)),
            kept(until(5)),
            kept(mute(2)),
            (mute(1), None),
            (vec![], None),
        ],
    );
    let previews = |x: i32| vec![("p.v", i(x))];
    recoded(
        "previews",
        &[
            kept(previews(0)),
            kept(previews(1)),
            kept(previews(2)),
            (vec![], None),
        ],
    );
    let stories = |m: i32, hs: i32| {
        vec![
            ("m", i(m)),
            ("hs", i(hs)),
            ("s", o("PeerMessageSound", system())),
        ]
    };
    recoded(
        "story",
        &[
            kept(stories(1, 2)),
            (stories(5, 0), None),
            (stories(0, 5), None),
            (without(&stories(0, 0), &["s"]), None),
        ],
    );
    let reactions = |messages: i32, stories: i32, hide: i32| {
        vec![
            ("messages", i(messages)),
            ("stories", i(stories)),
            ("hideSender", i(hide)),
            ("sound", o("PeerMessageSound", cloud(2))),
        ]
    };
    recoded(
        "reactions",
        &[
            kept(reactions(0, 2, 1)),
            (reactions(5, 0, 0), None),
            (reactions(0, 5, 0), None),
            (reactions(0, 0, 5), None),
        ],
    );
}

fn message(enabled: i32, previews: i32, sound: Rec, stories: V) -> Rec {
    let mut out = vec![("e", i(enabled)), ("p", i(previews))];
    out.extend(sound);
    out.push(("stor", stories));
    out
}

#[test]
fn coded_message_settings_default_to_disabled_and_shown_stories() {
    let full = message(1, 1, cloud(5), story(2, 1, system()));
    let shown = story(1, 2, cloud(DEFAULT_SOUND));
    let mut legacy = vec![("e", i(3))];
    legacy.extend(bundled(2, 1));
    recoded(
        "message",
        &[
            kept(full),
            (system(), Some(message(0, 0, system(), shown.clone()))),
            (legacy, Some(message(1, 0, cloud(CLASSIC + 1), shown))),
            (vec![("e", i(1))], None),
        ],
    );
}

fn reaction_default() -> V {
    o(
        "PeerReactionNotificationSettings",
        vec![
            ("messages", i(1)),
            ("stories", i(1)),
            ("hideSender", i(2)),
            ("sound", o("PeerMessageSound", system())),
        ],
    )
}

fn set(private: i32, group: i32, channel: i32, joined: i32) -> Rec {
    let chat = |enabled: i32| {
        o(
            "MessageNotificationSettings",
            message(enabled, 1, system(), plain_story()),
        )
    };
    vec![
        ("p", chat(private)),
        ("g", chat(group)),
        ("c", chat(channel)),
        ("reactionSettings", reaction_default()),
        ("contactsJoined", i(joined)),
    ]
}

#[test]
fn coded_setting_sets_default_reactions_and_need_the_joined_flag() {
    let full = set(1, 0, 1, 0);
    recoded(
        "set",
        &[
            kept(full.clone()),
            (without(&full, &["reactionSettings"]), Some(full.clone())),
            (without(&full, &["contactsJoined"]), None),
            (without(&full, &["g"]), None),
        ],
    );
}

#[test]
fn pending_global_settings_take_over_the_remote_ones() {
    let remote = o("GlobalNotificationSettingsSet", set(1, 0, 1, 1));
    let pending = o("GlobalNotificationSettingsSet", set(0, 1, 0, 1));
    let plain = vec![("r", remote.clone())];
    let waiting = vec![("s", pending), ("r", remote)];
    let channel = |group: bool| {
        if group {
            vec![("i.t", i(1))]
        } else {
            vec![]
        }
    };
    let peers = json!([
        ["user", ""],
        ["group", ""],
        ["channel", hex(&channel(false))],
        ["channel", hex(&channel(true))],
        ["secret", ""],
        ["community", ""]
    ]);
    let out = call(json!({
        "type": "global",
        "records": [hex(&plain), hex(&waiting)],
        "want": ["bytes", "probe"],
        "peers": peers,
    }));
    assert_eq!(out["bytes"], hexes(&[plain, waiting]));
    assert_eq!(
        out["probe"],
        json!([
            {"effective": hex(&set(1, 0, 1, 1)), "included": [true, false, true, false, true, false]},
            {"effective": hex(&set(0, 1, 0, 1)), "included": [false, true, false, true, false, false]}
        ])
    );
}

fn limits(values: [i32; 8]) -> Rec {
    let keys = [
        "maxGroupMemberCount",
        "maxSupergroupMemberCount",
        "maxMessageForwardBatchSize",
        "maxRecentStickerCount",
        "maxMessageEditingInterval",
        "canRemoveIncomingMessagesInPrivateChats",
        "maxMessageRevokeInterval",
        "maxMessageRevokeIntervalInPrivateChats",
    ];
    keys.into_iter().zip(values.map(i)).collect()
}

#[test]
fn coded_limits_fall_back_per_field() {
    let full = limits([1, 2, 3, 4, 5, 1, 7, 8]);
    let fallback = [200, 5000, 50, 20, 172800, 0, 172800, 172800];
    let mistyped = vec![
        ("maxGroupMemberCount", s("x")),
        ("canRemoveIncomingMessagesInPrivateChats", s("x")),
    ];
    let mut allowed = fallback;
    allowed[5] = 1;
    recoded(
        "limits",
        &[
            kept(full.clone()),
            (vec![], Some(limits(fallback))),
            (mistyped, Some(limits(allowed))),
        ],
    );
    let out = run(
        "limits",
        &[full.clone(), full, limits(fallback)],
        &["matrix"],
    );
    assert_eq!(out["matrix"], json!(["110", "110", "001"]));
}

fn logging(file: i32, console: i32, redact: i32) -> Rec {
    vec![
        ("logToFile", i(file)),
        ("logToConsole", i(console)),
        ("redactSensitiveData", i(redact)),
    ]
}

#[test]
fn coded_logging_settings_redact_unless_told_otherwise() {
    let out = run("logging", &[logging(1, 0, 0), vec![]], &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&[logging(1, 0, 0), logging(0, 0, 1)]));
    assert_eq!(
        out["probe"],
        json!([
            hexes(&[logging(0, 0, 0), logging(1, 1, 0), logging(1, 0, 1)]),
            hexes(&[logging(1, 0, 1), logging(0, 1, 1), logging(0, 0, 0)])
        ])
    );
}

#[test]
fn defaults_are_stored_with_these_values() {
    let out = call(json!({"defaults": true}));
    let chat = message(1, 1, cloud(DEFAULT_SOUND), plain_story());
    let all = vec![
        ("p", o("MessageNotificationSettings", chat.clone())),
        ("g", o("MessageNotificationSettings", chat.clone())),
        ("c", o("MessageNotificationSettings", chat.clone())),
        ("reactionSettings", reaction_default()),
        ("contactsJoined", i(1)),
    ];
    let V::Object(_, story_fields) = plain_story() else {
        unreachable!()
    };
    let V::Object(_, reaction_fields) = reaction_default() else {
        unreachable!()
    };
    let expected = [
        ("peer", peer(mute(2), system(), 0, plain_story())),
        ("message", chat),
        ("set", all.clone()),
        (
            "global",
            vec![("r", o("GlobalNotificationSettingsSet", all))],
        ),
        (
            "limits",
            limits([200, 200000, 50, 20, 172800, 0, 172800, 172800]),
        ),
        ("logging", logging(0, 0, 1)),
        ("story", story_fields),
        ("reactions", reaction_fields),
        ("sound", cloud(DEFAULT_SOUND)),
    ];
    for (name, record) in expected {
        assert_eq!(out[name], json!(hex(&record)), "{name}");
    }
    assert_eq!(out["forever"], json!(i32::MAX));
}

#[test]
fn legacy_sound_numbers_split_into_classic_and_modern() {
    let out = call(json!({"legacySounds": [CLASSIC, MODERN, MODERN + 11, DEFAULT_SOUND, 1]}));
    assert_eq!(
        out,
        json!([
            [[0, "classic"], "classic"],
            [[0, "modern"], "modern"],
            [[11, "modern"], "modern"],
            [[100, "modern"], "modern"],
            [null, null]
        ])
    );
}
