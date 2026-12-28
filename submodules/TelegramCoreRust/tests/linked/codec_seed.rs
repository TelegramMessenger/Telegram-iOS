#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::entity;
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_seed";
const CHANNEL: i64 = (2 << 32) | 9;

fn ask(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn calls(calls: Value) -> Value {
    ask(json!({ "calls": calls }))
}

fn user() -> String {
    root("TelegramUser", vec![("i", l(5))])
}

fn bot(flags: i32) -> String {
    let info = o("BotUserInfo", vec![("f", i(flags)), ("ip", V::Nil)]);
    root("TelegramUser", vec![("i", l(6)), ("bi", info)])
}

fn group() -> String {
    root("TelegramGroup", vec![("i", l((1 << 32) | 6))])
}

fn secret() -> String {
    root("TelegramSecretChat", vec![("i", l((3 << 32) | 4))])
}

fn community() -> String {
    root("TelegramCommunity", vec![("i", l((2 << 32) | 8))])
}

fn channel(kind: i32, flags: i32) -> String {
    root(
        "TelegramChannel",
        vec![("i", l(CHANNEL)), ("i.t", i(kind)), ("fl", i(flags))],
    )
}

#[test]
fn the_seed_declares_history_holes_tags_and_namespaces() {
    let out = calls(json!([
        ["shape"],
        ["threadHoles", 0, null],
        ["threadHoles", 1, 5],
        ["threadHoles", 2, 2147483645],
        ["threadHoles", 2, 2147483646],
        ["threadHoles", 3, null]
    ]));
    assert_eq!(
        out,
        json!([
            {"tags":[3, 1950],
             "namespaces":[[3], [0, 1, 2], [0], [0, 1, 2], [0, 1, 2], [0, 1, 2]],
             "globalIds":[[0, 0], [1, 0]],
             "hole":[2147483646, 2147483646],
             "counters":[0, 0]},
            [0],
            [0],
            [0],
            null,
            null
        ])
    );
}

#[test]
fn peers_are_counted_by_kind_and_contact_state() {
    let cases = [
        (user(), false, 16),
        (user(), true, 8),
        (bot(0), true, 128),
        (group(), true, 32),
        (secret(), true, 8),
        (secret(), false, 16),
        (channel(0, 0), true, 256),
        (channel(1, 0), true, 32),
        (community(), true, 16),
    ];
    let input: Vec<Value> = cases
        .iter()
        .map(|x| json!(["counterTags", x.0, x.1]))
        .collect();
    let expected: Vec<i32> = cases.iter().map(|x| x.2).collect();
    assert_eq!(calls(json!(input)), json!(expected));
}

#[test]
fn only_forums_bot_forums_and_managed_direct_chats_count_by_thread() {
    let forum = 1 << 11;
    let tabs = forum | (1 << 14);
    let direct = 1 << 13;
    let cases = [
        (channel(1, forum), None, [true, false]),
        (channel(1, tabs), None, [false, false]),
        (channel(1, direct), Some(channel(0, 2)), [true, true]),
        (channel(1, direct), Some(channel(0, 0)), [false, false]),
        (channel(1, direct), Some(user()), [false, false]),
        (channel(1, direct), None, [false, false]),
        (channel(1, 0), None, [false, false]),
        (bot(1 << 8), None, [true, false]),
        (bot(1 << 7), None, [false, false]),
        (user(), None, [false, false]),
        (group(), None, [false, false]),
    ];
    let input: Vec<Value> = cases
        .iter()
        .map(|x| json!(["threadBased", x.0, x.1]))
        .collect();
    let expected: Vec<[bool; 2]> = cases.iter().map(|x| x.2).collect();
    assert_eq!(calls(json!(input)), json!(expected));
}

#[test]
fn cached_peers_supply_their_timer_and_forum_presentation() {
    let out = calls(json!([
        ["autoremove", ["user", 30]],
        ["autoremove", ["user", null]],
        ["autoremove", ["user", "unknown"]],
        ["autoremove", ["group", 40]],
        ["autoremove", ["group", "unknown"]],
        ["autoremove", ["channel", 50]],
        ["autoremove", ["channel", "unknown"]],
        ["asChat", ["channel", "unknown", true]],
        ["asChat", ["channel", "unknown", false]],
        ["asChat", ["channel", "unknown"]],
        ["asChat", ["user", 30]],
        ["upgrade", ["toChannel"]],
        ["upgrade", ["fromGroup"]],
        ["upgrade", ["dice", "created", "toChannel"]],
        ["upgrade", ["dice", "created"]],
        ["upgrade", []],
        ["threadIndex", 5],
        ["threadIndex", (1i64 << 32) | 5],
        ["threadInfo", ["T", 5, 3, true]],
        ["threadInfo", ["U", null, 4, false]],
        ["threadInfo", null]
    ]));
    assert_eq!(
        out,
        json!([
            30,
            null,
            null,
            40,
            null,
            50,
            null,
            true,
            false,
            false,
            false,
            true,
            true,
            true,
            false,
            false,
            ["", 0, false, null, 0],
            null,
            ["T", 5, 3, true],
            ["U", null, 4, false],
            null
        ])
    );
}

fn page(text: &str) -> Rec {
    let plain = o("RichText", vec![("r", i(1)), ("s", s(text))]);
    let blocks = if text.is_empty() {
        vec![]
    } else {
        vec![("InstantPageBlock", vec![("r", i(6)), ("t", plain)])]
    };
    vec![
        ("b", oa(blocks)),
        ("i", d(&0i32.to_le_bytes())),
        ("m", oa(vec![])),
        ("c", i(1)),
        ("r", i(0)),
        ("url", s("")),
        ("v", V::Nil),
    ]
}

fn rich(text: &str, full: Option<&str>) -> String {
    let full = match full {
        Some(full) => o("InstantPage", page(full)),
        None => V::Nil,
    };
    root(
        "RichTextMessageAttribute",
        vec![
            ("instantPage", o("InstantPage", page(text))),
            ("fullInstantPage", full),
        ],
    )
}

fn translation_record(text: &str) -> Rec {
    vec![
        ("text", s(text)),
        ("entities", oa(vec![])),
        ("toLang", s("de")),
        ("additional", oa(vec![])),
        ("pollSolution", V::Nil),
        ("ipage", V::Nil),
    ]
}

fn translation(record: Rec) -> String {
    root("TranslationMessageAttribute", record)
}

fn entities() -> String {
    root(
        "TextEntitiesMessageAttribute",
        vec![("entities", oa(vec![entity()]))],
    )
}

fn audio(id: i64, rated: bool) -> String {
    root(
        "AudioTranscriptionMessageAttribute",
        vec![
            ("id", l(id)),
            ("text", s("a")),
            ("isPending", b(false)),
            ("didRate", b(rated)),
            ("error", V::Nil),
        ],
    )
}

fn derived(value: u8) -> String {
    let entry = (
        ("String", vec![("k", s("x"))]),
        ("EntryData", vec![("d", d(&[value]))]),
    );
    root("DerivedDataMessageAttribute", vec![("d", od(vec![entry]))])
}

fn replacement(message: i32) -> String {
    root(
        "EphemeralReplacementMessageAttribute",
        vec![
            ("s", i(0)),
            ("m.p", l(5)),
            ("m.n", i(0)),
            ("m.i", i(message)),
            ("r", l(7)),
        ],
    )
}

fn merged(cases: &[(Vec<String>, &str, Vec<String>, &str, Vec<String>)]) {
    let input: Vec<Value> = cases
        .iter()
        .map(|x| json!(["merge", x.0, x.1, x.2, x.3]))
        .collect();
    let out = calls(json!(input));
    for (index, case) in cases.iter().enumerate() {
        assert_eq!(out[index], json!(case.4), "case {index}");
    }
}

#[test]
fn a_translation_survives_only_an_unchanged_text() {
    let kept = translation(translation_record("t"));
    let other = translation(translation_record("u"));
    let additional = translation(with(
        &translation_record("t"),
        "additional",
        oa(vec![(
            "Additional",
            vec![("text", s("x")), ("entities", oa(vec![]))],
        )]),
    ));
    let poll = translation(with(
        &translation_record("t"),
        "pollSolution",
        o(
            "Additional",
            vec![("text", s("x")), ("entities", oa(vec![]))],
        ),
    ));
    let blank = translation(translation_record(""));
    let same = translation(translation_record("a"));
    merged(&[
        (
            vec![],
            "a",
            vec![audio(1, false)],
            "a",
            vec![audio(1, false)],
        ),
        (vec![kept.clone()], "a", vec![], "a", vec![kept.clone()]),
        (vec![same.clone()], "a", vec![], "a", vec![same]),
        (vec![kept.clone()], "a", vec![], "b", vec![]),
        (
            vec![kept.clone()],
            "a",
            vec![other.clone()],
            "a",
            vec![other],
        ),
        (vec![additional], "a", vec![], "a", vec![]),
        (vec![poll], "a", vec![], "a", vec![]),
        (vec![blank], "a", vec![], "a", vec![]),
        (vec![kept.clone()], "", vec![], "", vec![]),
        (vec![kept.clone(), entities()], "a", vec![], "a", vec![]),
        (
            vec![kept.clone(), entities()],
            "a",
            vec![entities()],
            "a",
            vec![entities(), kept],
        ),
    ]);
}

#[test]
fn a_rich_translation_is_kept_with_its_unchanged_page() {
    let translated = |text: &str| {
        translation(with(
            &translation_record(""),
            "ipage",
            o("InstantPage", page(text)),
        ))
    };
    let page_a = rich("a", None);
    merged(&[
        (
            vec![translated("x"), page_a.clone()],
            "",
            vec![page_a.clone()],
            "",
            vec![page_a.clone(), translated("x")],
        ),
        (
            vec![translated(""), page_a.clone()],
            "",
            vec![page_a.clone()],
            "",
            vec![page_a.clone()],
        ),
        (
            vec![translated("x"), page_a.clone()],
            "",
            vec![],
            "",
            vec![],
        ),
        (
            vec![translated("x"), page_a.clone()],
            "",
            vec![rich("b", None)],
            "",
            vec![rich("b", None)],
        ),
        (
            vec![translated("x")],
            "",
            vec![page_a.clone()],
            "",
            vec![page_a],
        ),
    ]);
}

#[test]
fn local_transcription_derived_data_full_page_and_replacement_survive_updates() {
    let full = rich("a", Some("b"));
    let short = rich("a", None);
    let changed = rich("c", None);
    let newer_full = rich("a", Some("d"));
    merged(&[
        (
            vec![audio(1, true)],
            "",
            vec![derived(2), audio(2, false)],
            "",
            vec![derived(2), audio(2, true)],
        ),
        (
            vec![audio(1, false)],
            "",
            vec![audio(2, false)],
            "",
            vec![audio(2, false)],
        ),
        (vec![audio(1, false)], "", vec![], "", vec![audio(1, false)]),
        (vec![derived(1)], "", vec![], "", vec![derived(1)]),
        (vec![derived(1)], "", vec![derived(2)], "", vec![derived(2)]),
        (
            vec![full.clone()],
            "",
            vec![short.clone()],
            "",
            vec![full.clone()],
        ),
        (
            vec![full.clone()],
            "",
            vec![changed.clone()],
            "",
            vec![changed],
        ),
        (
            vec![full.clone()],
            "",
            vec![newer_full.clone()],
            "",
            vec![newer_full],
        ),
        (vec![full], "", vec![], "", vec![]),
        (
            vec![short.clone()],
            "",
            vec![short.clone()],
            "",
            vec![short],
        ),
        (vec![replacement(1)], "", vec![], "", vec![replacement(1)]),
        (
            vec![replacement(1)],
            "",
            vec![replacement(2)],
            "",
            vec![replacement(2)],
        ),
        (
            vec![replacement(1), derived(1), audio(1, false)],
            "",
            vec![],
            "",
            vec![audio(1, false), derived(1), replacement(1)],
        ),
    ]);
}

#[test]
fn chosen_tag_reactions_become_sorted_custom_tags() {
    let thumbs = "000004f09f918d";
    let custom = "00010700000000000000";
    let stars = "0002";
    let chosen = json!([
        ["stars", true],
        [7, true],
        ["👍", true],
        ["a", false],
        ["👍", true]
    ]);
    let out = calls(json!([
        ["customTags", [["stored", true, chosen]]],
        ["customTags", [["stored", false, chosen]]],
        ["customTags", [["stored", true, [["a", false]]]]],
        ["customTags", [["stored", true, []]]],
        ["customTags", [["pending", true, [["👍"]]]]],
        ["customTags", [["pending", false, [["👍"]]]]],
        ["customTags", []]
    ]));
    assert_eq!(
        out,
        json!([[thumbs, custom, stars], [], [], [], [thumbs], [], []])
    );
}

#[test]
fn stored_global_settings_decide_which_chats_count() {
    let chat = |enabled: i32| {
        let story = o(
            "PeerStoryNotificationSettings",
            vec![
                ("m", i(0)),
                ("hs", i(0)),
                ("s", o("PeerMessageSound", vec![("s.v", i(3))])),
            ],
        );
        o(
            "MessageNotificationSettings",
            vec![
                ("e", i(enabled)),
                ("p", i(1)),
                ("s.v", i(3)),
                ("stor", story),
            ],
        )
    };
    let set = o(
        "GlobalNotificationSettingsSet",
        vec![
            ("p", chat(1)),
            ("g", chat(0)),
            ("c", chat(1)),
            ("contactsJoined", i(1)),
        ],
    );
    let out = ask(json!({
        "peers": [user(), secret(), group(), channel(0, 0), channel(1, 0), community()],
        "settings": root("GlobalNotificationSettings", vec![("r", set)])
    }));
    assert_eq!(
        out,
        json!([
            true,
            [true, true, false, true, false, false],
            [true, true, true, true, true, false]
        ])
    );
}

#[test]
fn a_standalone_transaction_writes_an_account_that_is_not_open() {
    assert_eq!(
        ask(json!({"standalone":true})),
        json!(["0102", "0102", "error"])
    );
}

#[test]
fn counters_are_kept_for_chats_forum_topics_and_monoforum_threads() {
    let forum = channel(1, 1 << 11);
    let direct = channel(0, 1 << 13);
    let plain = channel(1, 0);
    let out = calls(json!([
        ["keptKinds", (3i64 << 32) | 1, null, null],
        ["keptKinds", 5, null, null],
        ["keptKinds", CHANNEL, null, 4],
        ["keptKinds", CHANNEL, forum, 4],
        ["keptKinds", CHANNEL, direct, 4],
        ["keptKinds", CHANNEL, plain, 4]
    ]));
    assert_eq!(out, json!([0, 7, 0, 7, 2, 0]));
}

#[test]
fn a_locally_read_mention_is_kept_out_as_pending() {
    let mention = |consumed: i32, pending: i32| {
        root(
            "ConsumablePersonalMentionMessageAttribute",
            vec![("c", i(consumed)), ("p", i(pending))],
        )
    };
    let unread = json!([mention(0, 0), mention(1, 0), mention(0, 1)]);
    let out = calls(json!([["keptOut", 1, unread], ["keptOut", 6, unread]]));
    assert_eq!(
        out,
        json!([[mention(0, 1), mention(1, 0), mention(0, 1)], unread])
    );
}
