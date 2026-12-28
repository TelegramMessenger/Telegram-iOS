#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_groups";

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn nothing(keys: &[&'static str]) -> Rec {
    keys.iter().map(|key| (*key, V::Nil)).collect()
}

fn group(role: V) -> Rec {
    vec![
        ("i", l(0)),
        ("t", s("")),
        ("ph", oa(vec![])),
        ("pc", i(0)),
        ("rv", role),
        ("m", i(0)),
        ("f", i(0)),
        ("dbr", V::Nil),
        ("mr.i", V::Nil),
        ("mr.a", V::Nil),
        ("d", i(0)),
        ("v", i(0)),
    ]
}

fn creator(rank: V) -> V {
    o("TelegramGroupRole", vec![("_v", i(0)), ("rank", rank)])
}

fn admin(rights: i32, rank: V) -> V {
    o(
        "TelegramGroupRole",
        vec![
            ("_v", i(1)),
            ("r", o("TelegramChatAdminRights", vec![("f", i(rights))])),
            ("rank", rank),
        ],
    )
}

fn member() -> V {
    o("TelegramGroupRole", vec![("_v", i(2))])
}

fn banned(flags: i32) -> V {
    o(
        "TelegramChatBannedRights",
        vec![("f", i(flags)), ("d", i(9))],
    )
}

fn photo() -> V {
    oa(vec![(
        "TelegramMediaImageRepresentation",
        vec![
            ("dx", i(1)),
            ("dy", i(2)),
            (
                "r",
                o(
                    "LocalFileMediaResource",
                    vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))],
                ),
            ),
            ("ps", ia(&[])),
            ("th", V::Nil),
            ("hv", b(false)),
            ("ip", b(false)),
            ("th", i(0)),
        ],
    )])
}

fn full_group() -> Rec {
    vec![
        ("i", l(5)),
        ("t", s("g")),
        ("ph", photo()),
        ("pc", i(3)),
        ("rv", admin(1, s("boss"))),
        ("m", i(1)),
        ("f", i(16)),
        ("dbr", banned(2)),
        ("mr.i", l(8)),
        ("mr.a", l(9)),
        ("d", i(100)),
        ("v", i(2)),
    ]
}

#[test]
fn groups_upgrade_the_legacy_role_and_need_both_halves_of_a_migration() {
    let out = run(
        "group",
        &[
            vec![],
            vec![("r", i(0))],
            vec![("r", i(1))],
            vec![("mr.i", l(8))],
            full_group(),
        ],
        &["bytes"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[
            group(member()),
            group(creator(V::Nil)),
            group(member()),
            group(member()),
            full_group(),
        ])
    );
}

#[test]
fn groups_keep_every_role_through_their_flat_table() {
    let records = [
        full_group(),
        group(creator(s("c"))),
        group(creator(V::Nil)),
        group(admin(0, V::Nil)),
        group(member()),
    ];
    let out = run("group", &records, &["flat"]);
    assert_eq!(out["back"], hexes(&records));
    super::require_linked_backend();
    assert_eq!(
        tables(SUITE, "role", &[&union_without_value(0)]),
        json!(["error"])
    );
}

#[test]
fn groups_differ_by_any_single_field() {
    let base = full_group();
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "i", l(6)),
        with(&base, "t", s("h")),
        with(&base, "ph", oa(vec![])),
        with(&base, "m", i(2)),
        with(&base, "v", i(3)),
        with(&base, "pc", i(4)),
        with(&base, "rv", member()),
        with(&base, "dbr", banned(3)),
        with(&base, "mr.a", l(10)),
        with(&base, "d", i(101)),
        with(&base, "f", i(32)),
    ];
    let out = run("group", &records, &["matrix", "probe"]);
    let count = records.len();
    let expected: Vec<String> = (0..count)
        .map(|row| {
            (0..count)
                .map(|column| {
                    if row == column || (row < 2 && column < 2) {
                        '1'
                    } else {
                        '0'
                    }
                })
                .collect()
        })
        .collect();
    assert_eq!(out["matrix"], json!(expected));
    assert_eq!(out["probe"][0], json!([false, true]));
}

fn settings(flags: i32) -> V {
    let mut fields = vec![("flags", i(flags))];
    fields.extend(nothing(&[
        "requestChatTitle",
        "requestChatDate",
        "requestChatIsChannel",
        "managingBot",
        "paidMessageStars",
        "registrationDate",
        "phoneCountry",
        "nameChangeDate",
        "photoChangeDate",
    ]));
    o("PeerStatusSettings", fields)
}

fn timeout() -> V {
    o("CachedPeerAutoremoveTimeout", vec![("_v", i(0))])
}

fn group_data() -> Rec {
    let mut out = nothing(&["p", "i"]);
    out.push(("b", oa(vec![])));
    out.extend(nothing(&["pss", "pm.p", "pm.n", "pm.i", "ab"]));
    out.extend(vec![("fl", i(0)), ("hsm", b(false)), ("artv", timeout())]);
    out.extend(nothing(&[
        "invBy",
        "ph",
        "activeCall",
        "callJoinPeerId",
        "ct",
        "irp",
        "reactionSettings",
    ]));
    out
}

fn reactions(discriminant: i32, extra: Vec<(&'static str, V)>) -> V {
    let mut allowed = vec![("_d", i(discriminant))];
    if discriminant == 1 {
        allowed.push(("r", oa(vec![("Reaction", vec![("v", s("a"))])])));
    }
    let mut fields = vec![("allowedReactions", o("PeerAllowedReactions", allowed))];
    fields.extend(extra);
    o("PeerReactionSettings", fields)
}

#[test]
fn cached_group_data_upgrades_old_settings_themes_and_reactions() {
    let theme = bytes(&vec![("type", i(0)), ("emoticon", s("x"))]);
    let out = run(
        "data",
        &[
            vec![],
            vec![("pcs", i(10))],
            vec![("te", s("x"))],
            vec![("allowedReactions", sa(&["a"]))],
            vec![(
                "allowedReactionSet",
                o("PeerAllowedReactions", vec![("_d", i(2))]),
            )],
        ],
        &["bytes"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[
            group_data(),
            with(&group_data(), "pss", settings(10)),
            with(&group_data(), "ct", d(&theme)),
            with(&group_data(), "reactionSettings", reactions(1, vec![])),
            with(&group_data(), "reactionSettings", reactions(2, vec![])),
        ])
    );
}

fn call_record(id: i64) -> V {
    o(
        "ActiveCall",
        vec![
            ("id", l(id)),
            ("accessHash", l(2)),
            ("title", V::Nil),
            ("scheduleTimestamp", V::Nil),
            ("subscribed", b(false)),
            ("isStream", V::Nil),
        ],
    )
}

fn participant(kind: i32, id: i64, by: i64, time: i32, rank: V) -> Rec {
    let mut out = vec![("v", i(kind)), ("i", l(id))];
    if kind != 1 {
        out.extend(vec![("b", l(by)), ("t", i(time))]);
    }
    out.push(("r", rank));
    out
}

fn participants(members: Vec<Rec>, version: i32) -> Rec {
    let members = members
        .into_iter()
        .map(|x| ("GroupParticipant", x))
        .collect();
    vec![("p", oa(members)), ("v", i(version))]
}

#[test]
fn cached_group_data_loses_the_inviter_from_its_peers_after_a_reload() {
    let record = vec![
        (
            "p",
            o(
                "CachedGroupParticipants",
                participants(vec![participant(1, 1, 0, 0, V::Nil)], 1),
            ),
        ),
        ("pm.p", l(5)),
        ("pm.n", i(0)),
        ("pm.i", i(9)),
        ("invBy", l(7)),
    ];
    let out = run("data", &[record], &["probe"]);
    assert_eq!(
        out["probe"],
        json!([{
            "peers": [[0, 1]],
            "messages": [[[0, 5], 0, 9]],
            "group": true,
            "other": false
        }])
    );
}

#[test]
fn cached_group_data_compares_its_call_reactions_and_fields() {
    let base = with(
        &with(&group_data(), "activeCall", call_record(1)),
        "reactionSettings",
        reactions(
            1,
            vec![("maxReactionCount", i(3)), ("starsAllowed", b(true))],
        ),
    );
    let records = [
        base.clone(),
        base.clone(),
        with(&base, "activeCall", call_record(3)),
        with(&base, "callJoinPeerId", l(4)),
        with(
            &base,
            "reactionSettings",
            reactions(
                2,
                vec![("maxReactionCount", i(3)), ("starsAllowed", b(true))],
            ),
        ),
        with(
            &base,
            "reactionSettings",
            reactions(
                1,
                vec![("maxReactionCount", i(4)), ("starsAllowed", b(true))],
            ),
        ),
        with(
            &base,
            "reactionSettings",
            reactions(
                1,
                vec![("maxReactionCount", i(3)), ("starsAllowed", b(false))],
            ),
        ),
        with(&base, "ab", s("a")),
        with(&base, "hsm", b(true)),
    ];
    let out = run("data", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["matrix"],
        json!([
            "110000000",
            "110000000",
            "001000000",
            "000100000",
            "000010000",
            "000001000",
            "000000100",
            "000000010",
            "000000001"
        ])
    );
}

#[test]
fn api_chat_reactions_drop_empty_entries() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"api":true}));
    let allowed = |discriminant: i32, extra: Vec<(&'static str, V)>| {
        let mut fields = vec![("_d", i(discriminant))];
        fields.extend(extra);
        hex(&fields)
    };
    let list = oa(vec![
        ("Reaction", vec![("v", s("a"))]),
        ("Reaction", vec![("cfid", l(5))]),
        ("Reaction", vec![("star", l(0))]),
    ]);
    assert_eq!(
        out,
        json!([
            allowed(1, vec![("r", list)]),
            allowed(0, vec![]),
            allowed(2, vec![])
        ])
    );
}

fn linked(peer: i64, visible: V, history: bool) -> (&'static str, Rec) {
    (
        "CommunityLinkedPeer",
        vec![("p", l(peer)), ("v", visible), ("cvh", b(history))],
    )
}

fn community() -> Rec {
    vec![
        ("a", s("c")),
        ("ph", o("TelegramMediaImage", image_record(1))),
        (
            "lp",
            oa(vec![linked(5, b(true), false), linked(6, V::Nil, true)]),
        ),
        ("ac", i(1)),
        ("kc", i(2)),
        ("pr", i(3)),
        ("pss", settings(1)),
    ]
}

#[test]
fn cached_community_data_marks_absent_fields_and_updates_one_at_a_time() {
    let empty = vec![
        ("a", V::Nil),
        ("ph", V::Nil),
        ("lp", oa(vec![])),
        ("ac", V::Nil),
        ("kc", V::Nil),
        ("pr", V::Nil),
        ("pss", V::Nil),
    ];
    let full = community();
    let out = run(
        "community",
        &[vec![], full.clone()],
        &["bytes", "matrix", "probe"],
    );
    assert_eq!(out["bytes"], hexes(&[empty, full.clone()]));
    assert_eq!(out["matrix"], json!(["10", "01"]));
    let updated: Vec<Value> = [
        with(&full, "a", s("n")),
        with(&full, "ph", V::Nil),
        with(&full, "lp", oa(vec![])),
        with(&full, "ac", i(11)),
        with(&full, "kc", i(12)),
        with(&full, "pr", i(13)),
        with(&full, "pss", V::Nil),
    ]
    .iter()
    .map(|x| json!([hex(x), false]))
    .chain([json!([false, [[0, 5], [0, 6]]])])
    .collect();
    assert_eq!(out["probe"][1], json!(updated));
}

#[test]
fn group_participants_report_their_inviter_and_rank() {
    let records = [
        participant(0, 1, 2, 3, s("m")),
        participant(1, 4, 0, 0, V::Nil),
        participant(2, 5, 6, 7, V::Nil),
        participant(7, 8, 0, 0, V::Nil),
    ];
    let out = run("participant", &records, &["bytes", "probe"]);
    let stored = [
        records[0].clone(),
        records[1].clone(),
        records[2].clone(),
        participant(0, 8, 0, 0, V::Nil),
    ];
    assert_eq!(out["bytes"], hexes(&stored));
    let facts = |index: usize, id: i64, by: i64, rank: Value| {
        json!([
            [0, id],
            [0, by],
            rank,
            hex(&with(&stored[index], "r", s("n"))),
            hex(&with(&stored[index], "r", V::Nil))
        ])
    };
    assert_eq!(
        out["probe"],
        json!([
            facts(0, 1, 2, json!("m")),
            facts(1, 4, 4, Value::Null),
            facts(2, 5, 6, Value::Null),
            facts(3, 8, 0, Value::Null)
        ])
    );
}

#[test]
fn participant_lists_compare_their_version_and_members() {
    let base = participants(vec![participant(0, 1, 2, 3, V::Nil)], 3);
    let records = [
        base.clone(),
        base.clone(),
        participants(vec![participant(0, 1, 2, 3, V::Nil)], 4),
        participants(vec![participant(2, 1, 2, 3, V::Nil)], 3),
        participants(vec![], 3),
    ];
    let out = run("participants", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["matrix"],
        json!(["11000", "11000", "00100", "00010", "00001"])
    );
}

fn invitation(link: &str, title: Option<&str>, revoked: bool) -> Rec {
    let mut out = vec![("t", i(0)), ("l", s(link))];
    if let Some(title) = title {
        out.push(("title", s(title)));
    }
    out.extend(vec![
        ("permanent", b(true)),
        ("requestApproval", b(false)),
        ("revoked", b(revoked)),
        ("adminId", l(9)),
        ("date", i(100)),
    ]);
    out
}

#[test]
fn invitations_compare_every_part_and_revoke_only_links() {
    let public = vec![("t", i(1))];
    let records = [
        invitation("u", None, false),
        invitation("u", None, false),
        invitation("u", None, true),
        invitation("u", Some("x"), false),
        public.clone(),
        public.clone(),
    ];
    let out = run("invitation", &records, &["bytes", "matrix", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["matrix"],
        json!(["110000", "110000", "001000", "000100", "000011", "000011"])
    );
    assert_eq!(out["probe"][0], hex(&records[2]).as_str());
    assert_eq!(out["probe"][4], hex(&public).as_str());
}

#[test]
fn imported_device_contacts_compare_names_and_local_identifiers() {
    let contact = |first: &str, last: &str, ids: &[&str]| {
        vec![("f", s(first)), ("l", s(last)), ("dis", sa(ids))]
    };
    let records = [
        contact("a", "b", &["1"]),
        contact("a", "b", &["1"]),
        contact("c", "b", &["1"]),
        contact("a", "c", &["1"]),
        contact("a", "b", &["2"]),
    ];
    let out = run("contact", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["matrix"],
        json!(["11000", "11000", "00100", "00010", "00001"])
    );
}
