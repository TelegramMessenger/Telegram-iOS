#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{parse, unhex};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_channels";
const CHANNEL: i64 = (2 << 32) | 9;
const DIRECT: i64 = (2 << 32) | 10;
const COMMUNITY: i64 = (2 << 32) | 11;
const GROUP_RIGHTS: i32 = 1429177;
const FORUM_RIGHTS: i32 = 1437369;
const BROADCAST_RIGHTS: i32 = 1296959;

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn representation(width: i32) -> V {
    let resource = vec![("f", l(44)), ("sr", b(true)), ("s64", l(10))];
    oa(vec![(
        "TelegramMediaImageRepresentation",
        vec![
            ("dx", i(width)),
            ("dy", i(2)),
            ("r", o("LocalFileMediaResource", resource)),
            ("ps", ia(&[])),
            ("th", V::Nil),
            ("hv", b(false)),
            ("ip", b(false)),
            ("th", i(0)),
        ],
    )])
}

fn restricted(text: &str) -> V {
    let rule = vec![("p", s("ios")), ("r", s("porn")), ("t", s(text))];
    o(
        "PeerAccessRestrictionInfo",
        vec![("rs", oa(vec![("RestrictionRule", rule)]))],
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

fn username(name: &str) -> Rec {
    vec![("f", i(3)), ("un", s(name))]
}

fn usernames(name: &str) -> V {
    oa(vec![("TelegramPeerUsername", username(name))])
}

fn admin(rights: i32) -> Rec {
    vec![("f", i(rights))]
}

fn banned(flags: i32, until: i32) -> Rec {
    vec![("f", i(flags)), ("d", i(until))]
}

fn banned_value(flags: i32, until: i32) -> V {
    o("TelegramChatBannedRights", banned(flags, until))
}

fn full() -> Rec {
    vec![
        ("i", l(CHANNEL)),
        ("ah", l(11)),
        ("aht", i(0)),
        ("t", s("t")),
        ("un", s("u")),
        ("ph", representation(1)),
        ("d", i(100)),
        ("v", i(2)),
        ("ps", i(1)),
        ("i.t", i(1)),
        ("i.f", i(1)),
        ("fl", i(8192)),
        ("ri", restricted("x")),
        ("ar", o("TelegramChatAdminRights", admin(5))),
        ("br", banned_value(4, 6)),
        ("dbr", banned_value(8, 0)),
        ("uns", usernames("n")),
        ("sth", b(true)),
        ("nclr", i(2)),
        ("bgem", l(20)),
        ("pclr", i(3)),
        ("pgem", l(21)),
        ("emjs", emoji(30, Some(9))),
        ("abl", i(4)),
        ("sud", i(500)),
        ("vfid", l(23)),
        ("sendPaidMessageStars", V::Nil),
        ("lmid", l(DIRECT)),
        ("lcid", l(COMMUNITY)),
    ]
}

fn bare(id: i64) -> Rec {
    vec![
        ("i", l(id)),
        ("ah", V::Nil),
        ("t", s("")),
        ("un", V::Nil),
        ("ph", oa(vec![])),
        ("d", i(0)),
        ("v", i(0)),
        ("ps", i(0)),
        ("i.t", i(0)),
        ("i.f", i(0)),
        ("fl", i(0)),
        ("ri", V::Nil),
        ("ar", V::Nil),
        ("br", V::Nil),
        ("dbr", V::Nil),
        ("uns", oa(vec![])),
        ("sth", V::Nil),
        ("nclr", V::Nil),
        ("bgem", V::Nil),
        ("pclr", V::Nil),
        ("pgem", V::Nil),
        ("emjs", V::Nil),
        ("abl", V::Nil),
        ("sud", V::Nil),
        ("vfid", V::Nil),
        ("sendPaidMessageStars", V::Nil),
        ("lmid", V::Nil),
        ("lcid", V::Nil),
    ]
}

#[test]
fn channels_round_trip_their_record_and_table() {
    let mut public = full();
    public[2] = ("aht", i(1));
    let records = [full(), bare(CHANNEL), public];
    let out = run("channel", &records, &["bytes", "flat"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["back"], hexes(&records));
}

#[test]
fn old_channel_records_default_missing_fields_and_normalize_enums() {
    let mut zero = bare(CHANNEL);
    zero[1] = ("ah", l(0));
    zero.insert(2, ("aht", i(0)));
    let mut unknown = bare(CHANNEL);
    unknown[1] = ("ah", l(4));
    unknown.insert(2, ("aht", i(9)));
    unknown[8] = ("ps", i(7));
    unknown[9] = ("i.t", i(5));
    let mut normal = unknown.clone();
    normal[2] = ("aht", i(1));
    normal[8] = ("ps", i(1));
    normal[9] = ("i.t", i(1));
    let out = run(
        "channel",
        &[vec![("i", l(CHANNEL))], zero.clone(), unknown, vec![]],
        &["bytes"],
    );
    assert_eq!(out["bytes"], hexes(&[bare(CHANNEL), zero, normal, bare(0)]));
}

#[test]
fn channels_compare_every_field() {
    let base = full();
    let changes = [
        ("i", l(CHANNEL + 1)),
        ("ah", l(12)),
        ("aht", i(1)),
        ("t", s("x")),
        ("un", s("x")),
        ("ph", representation(9)),
        ("d", i(1)),
        ("v", i(1)),
        ("ps", i(2)),
        ("i.t", i(0)),
        ("i.f", i(0)),
        ("fl", i(0)),
        ("ri", restricted("y")),
        ("ar", o("TelegramChatAdminRights", admin(6))),
        ("br", banned_value(4, 7)),
        ("br", V::Nil),
        ("dbr", banned_value(9, 0)),
        ("uns", usernames("m")),
        ("sth", b(false)),
        ("nclr", i(1)),
        ("bgem", l(1)),
        ("pclr", i(1)),
        ("pgem", l(1)),
        ("emjs", emoji(30, None)),
        ("abl", i(1)),
        ("sud", i(1)),
        ("vfid", l(1)),
        ("sendPaidMessageStars", d(br#"{"value":1,"nanos":0}"#)),
        ("lmid", V::Nil),
        ("lcid", V::Nil),
    ];
    let mut records = vec![base.clone(), base.clone()];
    records.extend(changes.into_iter().map(|x| with(&base, x.0, x.1)));
    let out = run("channel", &records, &["same"]);
    let mut expected = vec![false; records.len()];
    expected[..2].fill(true);
    assert_eq!(out["same"], json!(expected));
    let broadcast = with(&base, "i.t", i(0));
    let records = [
        broadcast.clone(),
        broadcast.clone(),
        with(&broadcast, "i.f", i(0)),
        base,
    ];
    let out = run("channel", &records, &["matrix"]);
    assert_eq!(out["matrix"], json!(["1100", "1100", "0010", "0001"]));
}

#[test]
fn channels_derive_related_peers_names_media_expiry_and_admin_rights() {
    let mut forum = with(&full(), "fl", i(2048));
    forum = with(&forum, "uns", oa(vec![]));
    forum = with(&forum, "emjs", collectible_status());
    let mut broadcast = with(&full(), "fl", i(0));
    for (key, value) in [
        ("i.t", i(0)),
        ("uns", oa(vec![])),
        ("un", s("")),
        ("emjs", emoji(30, Some(-5))),
        ("lmid", V::Nil),
    ] {
        broadcast = with(&broadcast, key, value);
    }
    let records = [full(), forum, broadcast, bare(CHANNEL)];
    let out = run("channel", &records, &["probe"]);
    let direct = json!([2, 10]);
    let community = json!([2, 11]);
    let title = |title: &str, names: Value| json!({"title":{"title":title,"addressNames":names}});
    let probe = |related: Value, index: Value, media: Value, timeout: Value, rights: i32| {
        json!({"related":related,"index":index,"media":media,"timeout":timeout,
            "rights":rights,"updated":[]})
    };
    assert_eq!(
        out["probe"],
        json!([
            probe(
                json!([direct, direct, community, null]),
                title("t", json!(["n"])),
                json!([[5, 30], [5, 20], [5, 21]]),
                json!(9),
                GROUP_RIGHTS
            ),
            probe(
                json!([null, direct, community, null]),
                title("t", json!(["u"])),
                json!([[5, 31], [5, 32], [5, 20], [5, 21]]),
                Value::Null,
                FORUM_RIGHTS
            ),
            probe(
                json!([null, null, community, null]),
                title("t", json!([])),
                json!([[5, 30], [5, 20], [5, 21]]),
                json!(0),
                BROADCAST_RIGHTS
            ),
            probe(
                json!([null, null, null, null]),
                title("", json!([])),
                Value::Null,
                Value::Null,
                BROADCAST_RIGHTS
            )
        ])
    );
}

#[test]
fn channel_updates_replace_exactly_one_field() {
    super::require_linked_backend();
    let base = full();
    let cases: Vec<(&str, Value, Vec<(&'static str, V)>)> = vec![
        ("username", json!("x"), vec![("un", s("x"))]),
        ("username", Value::Null, vec![("un", V::Nil)]),
        (
            "usernames",
            json!([hex(&username("m"))]),
            vec![("uns", usernames("m"))],
        ),
        (
            "defaultRights",
            json!(hex(&banned(1, 2))),
            vec![("dbr", banned_value(1, 2))],
        ),
        ("defaultRights", Value::Null, vec![("dbr", V::Nil)]),
        ("flags", json!(3), vec![("fl", i(3))]),
        ("info", json!(0), vec![("i.t", i(0)), ("i.f", i(2))]),
        ("info", json!(1), vec![("i.t", i(1)), ("i.f", i(1))]),
        ("community", json!(DIRECT), vec![("lcid", l(DIRECT))]),
        ("community", Value::Null, vec![("lcid", V::Nil)]),
        ("stars", Value::Null, vec![]),
        ("storiesHidden", json!(false), vec![("sth", b(false))]),
        ("storiesHidden", Value::Null, vec![("sth", V::Nil)]),
        ("nameColor", json!(5), vec![("nclr", i(5))]),
        ("nameColor", Value::Null, vec![("nclr", V::Nil)]),
        ("background", json!(1), vec![("bgem", l(1))]),
        ("profileColor", json!(6), vec![("pclr", i(6))]),
        ("profileColor", Value::Null, vec![("pclr", V::Nil)]),
        ("profileBackground", json!(2), vec![("pgem", l(2))]),
        ("status", json!(40), vec![("emjs", emoji(40, None))]),
        ("status", Value::Null, vec![("emjs", V::Nil)]),
        ("boost", json!(8), vec![("abl", i(8))]),
        ("subscription", json!(9), vec![("sud", i(9))]),
        ("verification", json!(10), vec![("vfid", l(10))]),
        ("verification", Value::Null, vec![("vfid", V::Nil)]),
    ];
    let updates: Vec<Value> = cases.iter().map(|x| json!([x.0, x.1])).collect();
    let out = crate::common::invoke(
        SUITE,
        json!({"type":"channel","records":[hex(&base)],"want":["probe"],"updates":updates}),
    );
    let expected: Vec<String> = cases
        .iter()
        .map(|case| {
            hex(&case
                .2
                .iter()
                .fold(base.clone(), |record, x| with(&record, x.0, x.1.clone())))
        })
        .collect();
    assert_eq!(out["probe"][0]["updated"], json!(expected));
    let out = crate::common::invoke(
        SUITE,
        json!({"type":"channel","records":[hex(&base)],"want":["probe"],"updates":[["stars", 7]]}),
    );
    let priced = with(
        &base,
        "sendPaidMessageStars",
        d(br#"{"value":7,"nanos":0}"#),
    );
    assert_eq!(
        parse(&unhex(&out["probe"][0]["updated"][0])),
        parse(&bytes(&priced))
    );
    let out = run("channel", &[priced.clone()], &["bytes", "flat"]);
    assert_eq!(parse(&unhex(&out["bytes"][0])), parse(&bytes(&priced)));
    assert_eq!(parse(&unhex(&out["back"][0])), parse(&bytes(&priced)));
}

#[test]
fn chat_rights_store_their_bits() {
    let records = [admin(5), admin(-1), vec![]];
    let out = run("admin", &records, &["bytes", "flat", "matrix"]);
    let stored = hexes(&[admin(5), admin(-1), admin(0)]);
    assert_eq!(out["bytes"], stored);
    assert_eq!(out["back"], stored);
    assert_eq!(out["matrix"], json!(["100", "010", "001"]));
    let out = run("adminCodable", &records, &["bytes", "fields"]);
    assert_eq!(out["bytes"], json!([hex(&admin(5)), hex(&admin(-1)), null]));
    assert_eq!(
        out["fields"],
        json!([{"rights":{"rawValue":5}}, {"rights":{"rawValue":-1}}, null])
    );
    let records = [banned(4, 6), banned(4, 7), banned(5, 6), vec![]];
    let out = run("banned", &records, &["bytes", "flat", "matrix"]);
    let stored = hexes(&[banned(4, 6), banned(4, 7), banned(5, 6), banned(0, 0)]);
    assert_eq!(out["bytes"], stored);
    assert_eq!(out["back"], stored);
    assert_eq!(out["matrix"], json!(["1000", "0100", "0010", "0001"]));
}

#[test]
fn admin_right_sets_differ_by_chat_kind() {
    super::require_linked_backend();
    let out = crate::common::invoke(SUITE, json!({"counted":[0, GROUP_RIGHTS, -1, 5]}));
    assert_eq!(
        out,
        json!({
            "sets":[1961663, 1305279, 524817, GROUP_RIGHTS, BROADCAST_RIGHTS, 0],
            "peers":[524817, GROUP_RIGHTS],
            "counts":[0, 13, 31, 2],
            "defaults":[0, 0, 0, 0]
        })
    );
}
