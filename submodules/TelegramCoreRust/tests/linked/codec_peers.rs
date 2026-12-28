#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{parse, unhex, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_peers";
const COMMUNITY: i64 = (1 << 32) | 7;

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

fn representation(width: i32) -> Rec {
    let resource = vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))];
    vec![
        ("dx", i(width)),
        ("dy", i(2)),
        ("r", o("LocalFileMediaResource", resource)),
        ("ps", ia(&[])),
        ("th", V::Nil),
        ("hv", b(false)),
        ("ip", b(false)),
        ("th", i(0)),
    ]
}

fn photo(width: i32) -> V {
    oa(vec![(
        "TelegramMediaImageRepresentation",
        representation(width),
    )])
}

fn bot(flags: i32, placeholder: V) -> V {
    o("BotUserInfo", vec![("f", i(flags)), ("ip", placeholder)])
}

fn rule(platform: &str, reason: &str, text: &str) -> Rec {
    vec![("p", s(platform)), ("r", s(reason)), ("t", s(text))]
}

fn restriction(rules: Vec<Rec>) -> Rec {
    let rules = rules.into_iter().map(|x| ("RestrictionRule", x)).collect();
    vec![("rs", oa(rules))]
}

fn restricted(text: &str) -> V {
    o(
        "PeerAccessRestrictionInfo",
        restriction(vec![rule("ios", "porn", text)]),
    )
}

fn emoji(file: i64, date: Option<i32>) -> V {
    let content = vec![("discriminator", i(0)), ("fileId", l(file))];
    let mut out = vec![("content", o("Content", content))];
    if let Some(date) = date {
        out.push(("expirationDate", i(date)));
    }
    o("PeerEmojiStatus", out)
}

fn collectible_status() -> V {
    let content = vec![
        ("discriminator", i(1)),
        ("id", l(1)),
        ("fileId", l(31)),
        ("title", s("t")),
        ("slug", s("s")),
        ("patternFileId", l(32)),
        ("innerColor", i(2)),
        ("outerColor", i(3)),
        ("patternColor", i(4)),
        ("textColor", i(5)),
    ];
    o("PeerEmojiStatus", vec![("content", o("Content", content))])
}

fn usernames(name: &str) -> V {
    oa(vec![(
        "TelegramPeerUsername",
        vec![("f", i(3)), ("un", s(name))],
    )])
}

fn user() -> Rec {
    vec![
        ("i", l(PI)),
        ("ah", l(11)),
        ("aht", i(0)),
        ("fn", s("F")),
        ("ln", s("L")),
        ("un", s("u")),
        ("p", s("1")),
        ("ph", photo(1)),
        ("bi", bot(3, s("q"))),
        ("ri", restricted("x")),
        ("fl", i(7)),
        ("emjs", emoji(30, Some(9))),
        ("uns", usernames("n")),
        ("sth", b(true)),
        ("nclr", i(2)),
        ("clclr", V::Nil),
        ("bgem", l(20)),
        ("pclr", i(3)),
        ("pgem", l(21)),
        ("ssc", i(22)),
        ("vfid", l(23)),
        ("lcid", l(COMMUNITY)),
    ]
}

fn bare_user() -> Rec {
    vec![
        ("i", l(PI)),
        ("ph", oa(vec![])),
        ("bi", V::Nil),
        ("ri", V::Nil),
        ("fl", i(0)),
        ("emjs", V::Nil),
        ("uns", oa(vec![])),
        ("sth", V::Nil),
        ("clclr", V::Nil),
        ("nclr", V::Nil),
        ("bgem", V::Nil),
        ("pclr", V::Nil),
        ("pgem", V::Nil),
        ("ssc", V::Nil),
        ("vfid", V::Nil),
        ("lcid", V::Nil),
    ]
}

fn collectible_user() -> Rec {
    let color = br#"{"collectibleId":1,"giftEmojiFileId":2,"backgroundEmojiId":3,"accentColor":4,"colors":[5],"darkAccentColor":6,"darkColors":[7]}"#;
    let mut out = user();
    let at = out.iter().position(|x| x.0 == "nclr").unwrap();
    out[at] = ("clclr", d(color));
    out[at + 1] = ("nclr", V::Nil);
    out
}

#[test]
fn users_round_trip_their_record_and_table() {
    let mut public = user();
    public[2] = ("aht", i(1));
    let records = [user(), bare_user(), public];
    let out = run("user", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    let out = run("user", &[collectible_user()], &["bytes", "flat"]);
    let expected = parse(&bytes(&collectible_user()));
    assert_eq!(parse(&unhex(&out["bytes"][0])), expected);
    assert_eq!(parse(&unhex(&out["back"][0])), expected);
}

#[test]
fn old_user_records_drop_zero_access_hashes_and_unknown_fields() {
    let mut zero = bare_user();
    zero.insert(1, ("ah", l(0)));
    zero.insert(2, ("aht", i(1)));
    let mut other = bare_user();
    other.insert(1, ("ah", l(4)));
    other.insert(2, ("aht", i(9)));
    let mut generic = other.clone();
    generic[2] = ("aht", i(1));
    let empty = with(&bare_user(), "i", l(0));
    recoded(
        "user",
        &[
            (vec![("i", l(PI))], bare_user()),
            (zero, bare_user()),
            (other, generic),
            (vec![], empty),
        ],
    );
}

#[test]
fn users_compare_every_field_except_the_legacy_username() {
    let base = user();
    let changes = [
        ("i", l(PI + 1), false),
        ("ah", l(12), false),
        ("aht", i(1), false),
        ("fn", s("x"), false),
        ("ln", s("x"), false),
        ("un", s("x"), true),
        ("p", s("2"), false),
        ("ph", photo(9), false),
        ("ph", oa(vec![]), false),
        ("bi", bot(1, s("q")), false),
        ("bi", bot(3, V::Nil), false),
        ("ri", restricted("y"), false),
        ("fl", i(6), false),
        ("emjs", emoji(30, None), false),
        ("uns", usernames("m"), false),
        ("sth", b(false), false),
        ("nclr", i(1), false),
        ("bgem", l(1), false),
        ("pclr", i(1), false),
        ("pgem", l(1), false),
        ("ssc", i(1), false),
        ("vfid", l(1), false),
        ("lcid", V::Nil, false),
    ];
    let changes: Vec<(Rec, bool)> = changes
        .into_iter()
        .map(|x| (with(&base, x.0, x.1), x.2))
        .collect();
    compared("user", &base, &changes);
}

#[test]
fn users_derive_names_media_and_expiry() {
    let named = |first: Option<&str>, last: Option<&str>, phone: Option<&str>| {
        let mut out = bare_user();
        for (key, value) in [("fn", first), ("ln", last), ("p", phone)] {
            if let Some(value) = value {
                out.insert(1, (key, s(value)));
            }
        }
        out
    };
    let mut legacy_name = bare_user();
    legacy_name.insert(1, ("un", s("old")));
    let mut empty_name = bare_user();
    empty_name.insert(1, ("un", s("")));
    let records = [
        user(),
        named(Some("F"), None, Some("1")),
        named(None, Some("L"), Some("1")),
        named(None, None, Some("1")),
        named(None, None, Some("")),
        with(&legacy_name, "emjs", collectible_status()),
        with(&empty_name, "emjs", emoji(30, Some(-5))),
    ];
    let out = run("user", &records, &["probe"]);
    let probes = out["probe"].as_array().unwrap();
    let field = |key: &str| json!(probes.iter().map(|x| x[key].clone()).collect::<Vec<_>>());
    assert_eq!(
        field("names"),
        json!([
            ["F L", "F"],
            ["F", "F"],
            ["L", "L"],
            ["1", "1"],
            ["", ""],
            ["", ""],
            ["", ""]
        ])
    );
    let index = |first: &str, last: &str, names: Value, phone: Value| json!({"personName": {"first": first, "last": last, "addressNames": names, "phoneNumber": phone}});
    assert_eq!(
        field("index"),
        json!([
            index("F", "L", json!(["n"]), json!("1")),
            index("F", "", json!([]), json!("1")),
            index("", "L", json!([]), json!("1")),
            index("", "", json!([]), json!("1")),
            index("", "", json!([]), json!("")),
            index("", "", json!(["old"]), Value::Null),
            index("", "", json!([]), Value::Null),
        ])
    );
    assert_eq!(
        field("media"),
        json!([
            [[5, 30], [5, 20], [5, 21]],
            null,
            null,
            null,
            null,
            [[5, 31], [5, 32]],
            [[5, 30]]
        ])
    );
    assert_eq!(
        field("timeout"),
        json!([9, null, null, null, null, null, 0])
    );
    assert_eq!(probes[0]["related"], json!([null, null, [1, 7]]));
    assert_eq!(probes[1]["related"], json!([null, null, null]));
    assert_eq!(field("self"), json!(vec![true; 7]));
}

#[test]
fn user_updates_replace_one_field_and_keep_the_rest() {
    let base = user();
    let community = (1i64 << 32) | 77;
    let cases: Vec<(&str, Value, Rec)> = vec![
        ("username", json!("v"), with(&base, "un", s("v"))),
        ("username", Value::Null, without(&base, &["un"])),
        (
            "usernames",
            json!([hex(&vec![("f", i(3)), ("un", s("m"))])]),
            with(&base, "uns", usernames("m")),
        ),
        (
            "names",
            json!(["A", null]),
            without(&with(&base, "fn", s("A")), &["ln"]),
        ),
        ("phone", json!("9"), with(&base, "p", s("9"))),
        ("phone", Value::Null, without(&base, &["p"])),
        (
            "community",
            json!(community),
            with(&base, "lcid", l(community)),
        ),
        ("community", Value::Null, with(&base, "lcid", V::Nil)),
        (
            "photo",
            json!([hex(&representation(8))]),
            with(&base, "ph", photo(8)),
        ),
        ("status", json!(33), with(&base, "emjs", emoji(33, None))),
        ("status", Value::Null, with(&base, "emjs", V::Nil)),
        ("flags", json!(4), with(&base, "fl", i(4))),
        ("storiesHidden", Value::Null, with(&base, "sth", V::Nil)),
        ("nameColor", json!(5), with(&base, "nclr", i(5))),
        ("background", Value::Null, with(&base, "bgem", V::Nil)),
        ("profileColor", Value::Null, with(&base, "pclr", V::Nil)),
        ("profileColor", json!(6), with(&base, "pclr", i(6))),
        ("profileBackground", json!(99), with(&base, "pgem", l(99))),
    ];
    let updates: Vec<Value> = cases
        .iter()
        .map(|x| json!({"field": x.0, "value": x.1}))
        .collect();
    let out = call(json!({
        "type": "user",
        "records": [hex(&base)],
        "want": ["probe"],
        "updates": updates
    }));
    for (index, case) in cases.iter().enumerate() {
        assert_eq!(
            out["probe"][0]["updated"][index],
            json!(hex(&case.2)),
            "{} {}",
            case.0,
            case.1
        );
    }
}

fn admin(rights: i32) -> V {
    o("TelegramChatAdminRights", vec![("f", i(rights))])
}

fn banned(flags: i32) -> V {
    o(
        "TelegramChatBannedRights",
        vec![("f", i(flags)), ("d", i(5))],
    )
}

fn community() -> Rec {
    vec![
        ("i", l(COMMUNITY)),
        ("ah", l(11)),
        ("aht", i(1)),
        ("t", s("title")),
        ("ph", photo(1)),
        ("d", i(100)),
        ("ps", i(2)),
        ("fl", i(2)),
        ("cid", b(false)),
        ("ar", admin(1)),
        ("dbr", banned(1 << 10)),
    ]
}

fn bare_community() -> Rec {
    vec![
        ("i", l(0)),
        ("ah", V::Nil),
        ("t", s("")),
        ("ph", oa(vec![])),
        ("d", i(0)),
        ("ps", i(0)),
        ("fl", i(0)),
        ("cid", V::Nil),
        ("ar", V::Nil),
        ("dbr", V::Nil),
    ]
}

#[test]
fn communities_round_trip_and_keep_a_zero_access_hash() {
    let mut zero = community();
    zero[1] = ("ah", l(0));
    zero[2] = ("aht", i(0));
    let records = [community(), bare_community(), zero];
    let out = run("community", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    recoded(
        "community",
        &[
            (vec![], bare_community()),
            (
                with(&community(), "ps", i(7)),
                with(&community(), "ps", i(0)),
            ),
            (with(&community(), "aht", i(3)), community()),
        ],
    );
}

#[test]
fn communities_compare_every_field() {
    let base = community();
    let changes: Vec<(Rec, bool)> = [
        ("i", l(1)),
        ("ah", l(12)),
        ("aht", i(0)),
        ("t", s("x")),
        ("ph", photo(2)),
        ("d", i(1)),
        ("ps", i(1)),
        ("fl", i(1)),
        ("cid", b(true)),
        ("ar", admin(2)),
        ("dbr", banned(1)),
        ("ar", V::Nil),
        ("dbr", V::Nil),
    ]
    .into_iter()
    .map(|x| (with(&base, x.0, x.1), false))
    .collect();
    compared("community", &base, &changes);
}

#[test]
fn community_permissions_follow_creator_admin_and_default_rights() {
    let with_rights = |flags: i32, rights: V, restrictions: V| {
        with(
            &with(&with(&community(), "fl", i(flags)), "ar", rights),
            "dbr",
            restrictions,
        )
    };
    let all_admin = (1 << 0) | (1 << 4) | (1 << 9) | (1 << 19);
    let all_banned = (1 << 10) | (1 << 28);
    let records = [
        with_rights(0, V::Nil, V::Nil),
        with_rights(0, V::Nil, banned(all_banned)),
        with_rights(0, admin(all_admin), banned(all_banned)),
        with_rights(0, admin(0), V::Nil),
        with_rights(1, V::Nil, banned(all_banned)),
        with_rights(0, admin(1 << 4), banned(all_banned)),
    ];
    let out = run("community", &records, &["probe"]);
    let allowed: Vec<Value> = out["probe"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["allowed"].clone())
        .collect();
    assert_eq!(
        json!(allowed),
        json!(["11001100", "01000100", "11111111", "11001100", "11111111", "01110100"])
    );
}

#[test]
fn communities_are_indexed_by_title_and_copy_single_fields() {
    let out = run("community", &[community()], &["probe"]);
    let probe = &out["probe"][0];
    assert_eq!(
        probe["index"],
        json!({"title": {"title": "title", "addressNames": []}})
    );
    assert_eq!(probe["related"], json!([null, null, null, null]));
    assert_eq!(
        probe["collapsed"],
        json!(hex(&with(&community(), "cid", b(true))))
    );
    assert_eq!(
        probe["banned"],
        json!(hex(&with(&community(), "dbr", V::Nil)))
    );
}

#[test]
fn presence_statuses_order_by_recency_and_read_unknown_values_as_none() {
    let presence = |value: i32, extra: Option<(&'static str, V)>| {
        let mut out = vec![("v", i(value))];
        out.extend(extra);
        out.push(("la", i(4)));
        out
    };
    let records = [
        presence(0, None),
        presence(1, Some(("t", i(5)))),
        presence(1, Some(("t", i(9)))),
        presence(2, Some(("h", b(false)))),
        presence(3, Some(("h", b(false)))),
        presence(4, Some(("h", b(true)))),
    ];
    let out = run("presence", &records, &["bytes", "probe", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(
        out["probe"],
        json!(["011111", "001000", "000000", "011000", "011100", "011110"])
    );
    assert_eq!(
        out["matrix"],
        json!(["100000", "010000", "001000", "000100", "000010", "000001"])
    );
    let base = records[3].clone();
    compared(
        "presence",
        &base,
        &[
            (with(&base, "h", b(true)), false),
            (with(&base, "la", i(5)), false),
        ],
    );
    let zero = |value: i32| vec![("v", i(value)), ("la", i(0))];
    let hidden = |value: i32| vec![("v", i(value)), ("h", b(false)), ("la", i(0))];
    recoded(
        "presence",
        &[
            (vec![], zero(0)),
            (vec![("v", i(7))], zero(0)),
            (
                vec![("v", i(1))],
                vec![("v", i(1)), ("t", i(0)), ("la", i(0))],
            ),
            (vec![("v", i(2))], hidden(2)),
            (vec![("v", i(3))], hidden(3)),
            (vec![("v", i(4))], hidden(4)),
        ],
    );
}

#[test]
fn restrictions_read_the_legacy_single_reason_and_default_the_platform() {
    let records = [
        restriction(vec![rule("ios", "porn", "x"), rule("all", "", "")]),
        restriction(vec![]),
    ];
    let out = run("restriction", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
    recoded(
        "restriction",
        &[
            (
                vec![("rsn", s("why"))],
                restriction(vec![rule("all", "", "why")]),
            ),
            (
                restriction(vec![vec![]]),
                restriction(vec![rule("all", "", "")]),
            ),
        ],
    );
    let base = restriction(vec![rule("ios", "porn", "x")]);
    compared(
        "restriction",
        &base,
        &[
            (restriction(vec![rule("mac", "porn", "x")]), false),
            (restriction(vec![rule("ios", "spam", "x")]), false),
            (restriction(vec![rule("ios", "porn", "y")]), false),
            (restriction(vec![]), false),
        ],
    );
}

#[test]
fn verifications_keep_the_bot_icon_and_description() {
    let record = vec![
        ("botId", o("PeerId", vec![("iv", l(PI))])),
        ("iconFileId", l(4)),
        ("description", s("d")),
        ("descriptionEntities", ia(&[])),
    ];
    let out = run("verification", &[record.clone()], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[record.clone()]));
    compared(
        "verification",
        &record,
        &[
            (
                with(&record, "botId", o("PeerId", vec![("iv", l(9))])),
                false,
            ),
            (with(&record, "iconFileId", l(9)), false),
            (with(&record, "description", s("x")), false),
        ],
    );
    assert_eq!(
        call(json!({"made":"verification","record":hex(&record)})),
        json!([hex(&record), true])
    );
}

#[test]
fn flag_sets_start_empty_and_rules_can_name_only_a_platform() {
    assert_eq!(
        call(json!({"made":"defaults"})),
        json!({"flags": [0, 0, 0, 0, 8192], "rule": hex(&rule("ios", "", ""))})
    );
}
