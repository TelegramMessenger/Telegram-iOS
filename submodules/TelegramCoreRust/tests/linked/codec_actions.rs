#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{
    action, captioned, entity, json_bytes, kept, nils, peers, recode, CHANNEL, GROUP, PI,
};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_actions";

fn peer_buffer(ids: &[i64]) -> V {
    let mut out = (ids.len() as i32).to_le_bytes().to_vec();
    ids.iter()
        .for_each(|id| out.extend_from_slice(&id.to_le_bytes()));
    V::Data(out)
}

fn image() -> V {
    o("TelegramMediaImage", image_record(11))
}

#[test]
fn actions_without_payload_keep_their_raw_values_and_only_screenshots_keep_sending() {
    let raws = [6, 10, 11, 19, 20, 25, 31, 38, 69];
    let records: Vec<Rec> = raws.iter().map(|raw| action(*raw, vec![])).collect();
    let probes = kept(&records);
    for (raw, probe) in raws.iter().zip(&probes) {
        assert_eq!(probe["keepsSending"], json!(*raw == 11), "{raw}");
        assert_eq!(probe["peerIds"], json!([]), "{raw}");
        assert_eq!(probe["foreign"], json!([false, false]), "{raw}");
        assert_eq!(probe["same"], json!([true, true]), "{raw}");
    }
}

#[test]
fn unknown_raw_values_and_incomplete_records_become_the_empty_unknown_action() {
    recode(&[
        (vec![], vec![]),
        (action(0, vec![]), vec![]),
        (action(58, vec![]), vec![]),
        (action(999, vec![("title", s("x"))]), vec![]),
        (action(33, vec![("both", b(true))]), vec![]),
        (action(34, vec![]), vec![]),
        (action(70, vec![]), vec![]),
        (action(70, vec![("offer", json_bytes("{}"))]), vec![]),
        (action(71, vec![]), vec![]),
    ]);
}

#[test]
fn membership_and_migration_actions_keep_titles_and_list_their_peers() {
    let probes = kept(&[
        action(1, vec![("title", s("Group"))]),
        action(2, vec![("peerIds", peer_buffer(&[PI, CHANNEL]))]),
        action(3, vec![("peerIds", peer_buffer(&[GROUP]))]),
        action(5, vec![("title", s("Renamed"))]),
        action(7, vec![("inviter", l(PI))]),
        action(8, vec![("title", s("Super")), ("groupId", l(GROUP))]),
        action(9, vec![("channelId", l(CHANNEL))]),
        action(62, vec![("botId", l(PI))]),
        action(65, vec![("communityId", l(CHANNEL))]),
        action(65, vec![("communityId", V::Nil)]),
        action(66, vec![("communityId", l(CHANNEL))]),
        action(71, vec![("inviterId", l(PI))]),
    ]);
    assert_eq!(
        peers(&probes),
        json!([
            [],
            [[0, 5], [2, 9]],
            [[1, 7]],
            [],
            [[0, 5]],
            [[1, 7]],
            [[2, 9]],
            [[0, 5]],
            [[2, 9]],
            [],
            [[2, 9]],
            [[0, 5]]
        ])
    );
}

#[test]
fn photo_actions_keep_the_image_and_omit_the_key_without_one() {
    kept(&[
        action(4, vec![("image", image())]),
        action(4, vec![]),
        action(30, vec![("image", image())]),
        action(30, vec![]),
    ]);
}

#[test]
fn timer_game_and_call_actions_normalise_missing_and_invalid_values() {
    let call = |reason: V, duration: V, video: i32| {
        action(
            14,
            vec![
                ("i", l(7)),
                ("dr", reason),
                ("d", duration),
                ("vc", i(video)),
            ],
        )
    };
    recode(&[
        (
            action(12, vec![("t", i(3600)), ("src", l(PI))]),
            action(12, vec![("t", i(3600)), ("src", l(PI))]),
        ),
        (
            action(12, vec![]),
            action(12, vec![("t", i(0)), ("src", V::Nil)]),
        ),
        (
            action(13, vec![("i", l(77)), ("s", i(12))]),
            action(13, vec![("i", l(77)), ("s", i(12))]),
        ),
        (call(i(3), i(65), 1), call(i(3), i(65), 1)),
        (call(i(9), V::Nil, 5), call(V::Nil, i(0), 1)),
        (action(14, vec![]), {
            let mut out = call(V::Nil, i(0), 0);
            out[1] = ("i", l(0));
            out
        }),
        (
            action(
                48,
                vec![
                    ("cid", l(8)),
                    ("dur", i(30)),
                    ("flags", i(5)),
                    ("part", la(&[PI, GROUP])),
                ],
            ),
            action(
                48,
                vec![
                    ("cid", l(8)),
                    ("dur", i(30)),
                    ("flags", i(5)),
                    ("part", la(&[PI, GROUP])),
                ],
            ),
        ),
        (
            action(48, vec![]),
            action(
                48,
                vec![
                    ("cid", l(0)),
                    ("dur", V::Nil),
                    ("flags", i(0)),
                    ("part", la(&[])),
                ],
            ),
        ),
    ]);
}

#[test]
fn group_call_actions_keep_schedule_and_read_the_legacy_single_invitee() {
    let call = vec![("callId", l(3)), ("accessHash", l(4))];
    let scheduled = [
        call.clone(),
        vec![("scheduleDate", i(100)), ("duration", i(20))],
    ]
    .concat();
    let unscheduled = [call.clone(), nils(&["scheduleDate", "duration"])].concat();
    let invited = [call.clone(), vec![("peerIds", la(&[PI, CHANNEL]))]].concat();
    let probes = recode(&[
        (action(22, scheduled.clone()), action(22, scheduled)),
        (action(22, call.clone()), action(22, unscheduled)),
        (action(23, invited.clone()), action(23, invited.clone())),
        (
            action(23, [invited.clone(), vec![("peerId", l(GROUP))]].concat()),
            action(23, [call.clone(), vec![("peerIds", la(&[GROUP]))]].concat()),
        ),
    ]);
    assert_eq!(peers(&probes), json!([[], [], [[0, 5], [2, 9]], [[1, 7]]]));
}

#[test]
fn chat_theme_is_stored_as_a_nested_record_and_reads_the_legacy_emoji() {
    let theme = |emoji: &str| {
        let inner = bytes(&vec![("type", i(0)), ("emoticon", s(emoji))]);
        action(24, vec![("chatTheme", d(&inner))])
    };
    recode(&[
        (theme("x"), theme("x")),
        (action(24, vec![("emoji", s("y"))]), theme("y")),
        (action(24, vec![("emoji", s(""))]), theme("")),
        (action(24, vec![]), theme("")),
        (
            action(24, vec![("chatTheme", d(&[1, 2, 3])), ("emoji", s("z"))]),
            theme("z"),
        ),
    ]);
}

#[test]
fn chat_wallpaper_actions_round_trip_the_nested_wallpaper() {
    super::require_linked_backend();
    let wallpaper = || {
        (
            "wallpaper",
            o(
                "TelegramWallpaperNativeCodable",
                vec![("v", i(1)), ("c", i(7))],
            ),
        )
    };
    let both = action(33, vec![wallpaper(), ("both", b(true))]);
    let same = action(34, vec![wallpaper()]);
    let made = crate::common::invoke(SUITE, json!({"made":1}));
    assert_eq!(made, json!([hex(&both), hex(&same)]));
    kept(&[
        both,
        same,
        action(33, vec![wallpaper(), ("both", b(false))]),
    ]);
}

#[test]
fn text_and_bot_access_actions_keep_optional_fields_and_clamp_unknown_secure_values() {
    recode(&[
        (
            action(16, vec![("text", s("hello")), ("ent", oa(vec![entity()]))]),
            action(16, vec![("text", s("hello")), ("ent", oa(vec![entity()]))]),
        ),
        (
            action(17, vec![("do", s("example.org"))]),
            action(17, vec![("do", s("example.org"))]),
        ),
        (
            action(18, vec![("ty", ia(&[1, 12, 13, -1, 9]))]),
            action(18, vec![("ty", ia(&[1, 12, 0, 0, 9]))]),
        ),
        (
            action(26, vec![("t", s("data"))]),
            action(26, vec![("t", s("data"))]),
        ),
        (
            action(35, vec![("app", s("app")), ("atp", i(1))]),
            action(35, vec![("app", s("app")), ("atp", i(1))]),
        ),
        (
            action(35, vec![("atp", i(2))]),
            action(35, nils(&["app", "atp"])),
        ),
        (
            action(35, vec![("atp", i(0))]),
            action(35, vec![("app", V::Nil), ("atp", i(0))]),
        ),
    ]);
}

#[test]
fn proximity_and_requested_peer_actions_fall_back_to_the_legacy_single_peer() {
    let near = vec![("fromId", l(PI)), ("toId", l(GROUP)), ("dst", i(150))];
    let requested = |ids: &[i64]| action(32, vec![("b", i(4)), ("pis", la(ids))]);
    let probes = recode(&[
        (action(21, near.clone()), action(21, near)),
        (requested(&[PI, CHANNEL]), requested(&[PI, CHANNEL])),
        (
            action(32, vec![("b", i(4)), ("pi", l(GROUP))]),
            requested(&[GROUP]),
        ),
        (action(32, vec![("b", i(4))]), requested(&[0])),
    ]);
    assert_eq!(
        peers(&probes),
        json!([[[0, 5], [1, 7]], [[0, 5], [2, 9]], [[1, 7]], [[0, 0]]])
    );
}

#[test]
fn forum_topic_actions_keep_each_edit_component() {
    let component = |fields: Rec| ("ForumTopicEditComponent", fields);
    let edits = vec![
        component(vec![("_t", i(0)), ("title", s("New"))]),
        component(vec![("_t", i(1)), ("fileId", l(91))]),
        component(vec![("_t", i(1)), ("fileId", V::Nil)]),
        component(vec![("_t", i(2)), ("isClosed", b(true))]),
        component(vec![("_t", i(3)), ("isHidden", b(true))]),
    ];
    let created = vec![("title", s("Topic")), ("iconColor", i(0x6fb9f0))];
    kept(&[
        action(28, [created.clone(), vec![("iconFileId", l(92))]].concat()),
        action(28, [created, nils(&["iconFileId"])].concat()),
        action(29, vec![("components", oa(edits))]),
    ]);
}

#[test]
fn payment_actions_keep_amounts_and_write_missing_values_as_nil() {
    let sent = vec![("currency", s("USD")), ("ta", l(500))];
    let flags = vec![("isRecurringInit", b(true)), ("isRecurringUsed", b(true))];
    let refunded = vec![("pi", l(PI)), ("currency", s("XTR")), ("amount", l(9))];
    let transaction = vec![("transactionId", s("tx"))];
    let probes = kept(&[
        action(
            15,
            [
                sent.clone(),
                vec![("invoiceSlug", s("slug"))],
                flags.clone(),
            ]
            .concat(),
        ),
        action(15, [sent, nils(&["invoiceSlug"]), flags].concat()),
        action(
            41,
            [
                refunded.clone(),
                vec![("payload", d(&[1, 2]))],
                transaction.clone(),
            ]
            .concat(),
        ),
        action(41, [refunded, nils(&["payload"]), transaction].concat()),
        action(37, vec![("stars", l(1000))]),
        action(37, vec![("stars", V::Nil)]),
        action(
            39,
            vec![("winners", i(3)), ("unclaimed", i(1)), ("stars", b(true))],
        ),
        action(40, vec![("boosts", i(4))]),
        action(46, vec![("count", i(2)), ("stars", l(20))]),
        action(47, vec![("stars", l(30)), ("brmsg", b(true))]),
        action(
            49,
            vec![("completed", ia(&[1, 2])), ("incompleted", ia(&[3]))],
        ),
    ]);
    assert_eq!(probes[2]["peerIds"], json!([[0, 5]]));
    assert_eq!(probes[6]["peerIds"], json!([]));
}

#[test]
fn gift_purchases_read_legacy_months_and_drop_half_present_pairs() {
    let head = || vec![("currency", s("USD")), ("amount", l(999))];
    let crypto = || vec![("cryptoCurrency", s("TON")), ("cryptoAmount", l(5))];
    let no_crypto = || nils(&["cryptoCurrency", "cryptoAmount"]);
    let premium = |days: i32, crypto: Rec, text: Rec| {
        action(27, [head(), vec![("days", i(days))], crypto, text].concat())
    };
    recode(&[
        (
            premium(90, crypto(), captioned(true)),
            premium(90, crypto(), captioned(true)),
        ),
        (
            action(
                27,
                [
                    head(),
                    vec![
                        ("months", i(3)),
                        ("cryptoCurrency", s("TON")),
                        ("text", s("t")),
                    ],
                ]
                .concat(),
            ),
            premium(90, no_crypto(), captioned(false)),
        ),
        (
            action(
                27,
                [
                    head(),
                    vec![("days", i(7)), ("months", i(3)), ("cryptoAmount", l(5))],
                ]
                .concat(),
            ),
            premium(7, no_crypto(), captioned(false)),
        ),
    ]);

    let tail = |transaction: V| vec![("transactionId", transaction)];
    let stars = |crypto: Rec, transaction: V| {
        action(
            42,
            [head(), vec![("count", l(100))], crypto, tail(transaction)].concat(),
        )
    };
    let ton =
        |crypto: Rec, transaction: V| action(52, [head(), crypto, tail(transaction)].concat());
    let half = || vec![("cryptoCurrency", s("TON"))];
    recode(&[
        (stars(crypto(), s("tx")), stars(crypto(), s("tx"))),
        (stars(half(), V::Nil), stars(no_crypto(), V::Nil)),
        (ton(crypto(), s("tx")), ton(crypto(), s("tx"))),
        (ton(half(), V::Nil), ton(no_crypto(), V::Nil)),
    ]);
}

#[test]
fn codable_payload_actions_fall_back_to_their_documented_defaults() {
    let coded =
        |raw: i32, key: &'static str, text: &str| action(raw, vec![(key, json_bytes(text))]);
    let stars = r#"{"a":{"value":7,"nanos":3},"c":1}"#;
    let probes = recode(&[
        (coded(53, "amt", stars), coded(53, "amt", stars)),
        (
            action(53, vec![]),
            coded(53, "amt", r#"{"a":{"value":0,"nanos":0},"c":0}"#),
        ),
        (
            coded(54, "s", r#"{"iui":false}"#),
            coded(54, "s", r#"{"iui":false}"#),
        ),
        (coded(54, "s", "{}"), coded(54, "s", r#"{"iui":true}"#)),
        (
            coded(55, "birthday", r#"{"day":2,"month":3,"year":1999}"#),
            coded(55, "birthday", r#"{"day":2,"month":3,"year":1999}"#),
        ),
        (
            action(55, vec![]),
            coded(55, "birthday", r#"{"day":1,"month":1}"#),
        ),
        (
            coded(59, "d", r#"{"k":1,"t":5}"#),
            coded(59, "d", r#"{"k":1,"t":5}"#),
        ),
        (
            coded(59, "d", r#"{"k":9,"t":5}"#),
            coded(59, "d", r#"{"k":0,"t":5}"#),
        ),
        (action(59, vec![]), coded(59, "d", r#"{"k":0,"t":0}"#)),
    ]);
    assert_eq!(probes[6]["peerIds"], json!([[0, 5]]));
    assert_eq!(probes[8]["peerIds"], json!([[0, 0]]));
}

#[test]
fn protection_transfer_and_wallet_actions_round_trip() {
    let transfer = |comment: V, provider: V| {
        action(
            67,
            vec![
                ("commentEncrypted", b(true)),
                ("amount", l(1_000_000_000)),
                ("peerAddress", s("addr")),
                ("transactionId", s("tx")),
                ("comment", comment),
                ("onrampProviderName", provider),
            ],
        )
    };
    let connect = |name: V, topic: V, trace: V| {
        vec![
            ("dappName", name),
            ("_rawValue", i(68)),
            ("flags", i(2)),
            ("sessionId", l(33)),
            ("expires", i(44)),
            ("topic", topic),
            ("traceId", trace),
        ]
    };
    kept(&[
        action(60, vec![("previousValue", b(true)), ("newValue", b(false))]),
        action(
            61,
            vec![
                ("hasExpired", b(true)),
                ("previousValue", b(false)),
                ("newValue", b(true)),
            ],
        ),
        transfer(s("memo"), s("ramp")),
        transfer(V::Nil, V::Nil),
        connect(s("dapp"), s("topic"), s("trace")),
        connect(V::Nil, V::Nil, V::Nil),
    ]);
}

#[test]
fn todo_and_poll_option_actions_nest_their_items() {
    let task = (
        "Item",
        vec![("t", s("task")), ("et", oa(vec![entity()])), ("i", i(2))],
    );
    let option = |date: V, author: V| {
        o(
            "TelegramMediaPollOption",
            vec![
                ("t", s("yes")),
                ("et", oa(vec![])),
                ("i", d(&[9])),
                ("md", V::Nil),
                ("d", date),
                ("ab", author),
            ],
        )
    };
    kept(&[
        action(50, vec![("tasks", oa(vec![task]))]),
        action(63, vec![("option", option(i(5), l(PI)))]),
        action(64, vec![("option", option(V::Nil, V::Nil))]),
    ]);
}

#[test]
fn suggested_post_approval_states_round_trip_and_default_to_a_generic_rejection() {
    let status = |fields: Rec| action(51, vec![("st", o("SuggestedPostApprovalStatus", fields))]);
    let amount = || json_bytes(r#"{"a":{"value":15,"nanos":0},"c":0}"#);
    let approved = |date: V, amount: V| status(vec![("_t", i(0)), ("ts", date), ("amt", amount)]);
    let generic = |comment: V| status(vec![("_t", i(1)), ("rs", i(0)), ("com", comment)]);
    let low = |amount: V| {
        status(vec![
            ("_t", i(1)),
            ("rs", i(1)),
            ("lowbal.val", amount),
            ("com", V::Nil),
        ])
    };
    recode(&[
        (approved(i(100), amount()), approved(i(100), amount())),
        (status(vec![]), approved(V::Nil, V::Nil)),
        (generic(s("no")), generic(s("no"))),
        (low(amount()), low(amount())),
        (
            status(vec![("_t", i(1)), ("rs", i(1))]),
            low(json_bytes(r#"{"a":{"value":0,"nanos":0},"c":0}"#)),
        ),
        (action(51, vec![]), generic(V::Nil)),
    ]);
}

#[test]
fn actions_compare_by_payload() {
    super::require_linked_backend();
    let records = [
        action(1, vec![("title", s("a"))]),
        action(1, vec![("title", s("b"))]),
        action(5, vec![("title", s("a"))]),
        action(14, vec![("i", l(1)), ("d", V::Nil)]),
        action(14, vec![("i", l(1)), ("d", i(0)), ("vc", i(0))]),
        action(16, vec![("text", s("a")), ("ent", oa(vec![]))]),
        action(16, vec![("text", s("a")), ("ent", oa(vec![entity()]))]),
        action(23, vec![("peerId", l(PI))]),
        action(23, vec![("peerIds", la(&[PI]))]),
    ];
    let out = observe(SUITE, "action", &records, &["matrix"]);
    assert_eq!(
        out["matrix"],
        json!([
            "100000000",
            "010000000",
            "001000000",
            "000110000",
            "000110000",
            "000001000",
            "000000100",
            "000000011",
            "000000011"
        ])
    );
}

#[test]
fn custom_text_attributes_are_never_stored_and_compare_equal_to_each_other() {
    super::require_linked_backend();
    let made = crate::common::invoke(SUITE, json!({"made":"attributes"}));
    let stored = hex(&action(16, vec![("text", s("a")), ("ent", oa(vec![]))]));
    assert_eq!(
        made,
        json!({
            "equal": [true, false, true],
            "bytes": [stored, stored],
            "bidFlags": [1, 2, 4, 8]
        })
    );
}
