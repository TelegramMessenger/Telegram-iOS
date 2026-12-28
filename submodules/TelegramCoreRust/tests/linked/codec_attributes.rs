#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{entity, parse, unhex, CHANNEL, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_attributes";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

fn recoded(kind: &str, cases: &[(Rec, Rec)]) -> Value {
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Rec> = cases.iter().map(|x| x.1.clone()).collect();
    let out = run(kind, &inputs, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&expected), "{kind}");
    out["probe"].clone()
}

fn refs(peers: Value, messages: Value) -> Value {
    json!({"peers": peers, "messages": messages, "media": []})
}

fn plain() -> Value {
    refs(json!([]), json!([]))
}

fn extended(base: Value, extra: Value) -> Value {
    let mut out = base.as_object().unwrap().clone();
    out.extend(extra.as_object().unwrap().clone());
    Value::Object(out)
}

#[test]
fn scalar_attributes_keep_their_keys_and_read_missing_values_as_zero() {
    let cases: Vec<(&str, Rec, Rec)> = vec![
        ("rank", vec![("r", s("boss"))], vec![("r", s(""))]),
        ("quickReply", vec![("s", s("hi"))], vec![("s", s(""))]),
        ("reportDelivery", vec![("d", i(70))], vec![("d", i(0))]),
        (
            "scheduledRepeat",
            vec![("rp", i(86400))],
            vec![("rp", i(0))],
        ),
        ("boost", vec![("c", i(3))], vec![("c", i(0))]),
        ("channelVersion", vec![("p", i(11))], vec![("p", i(0))]),
        ("groupVersion", vec![("p", i(12))], vec![("p", i(0))]),
        (
            "session",
            vec![("t", i(100)), ("s", l(-5))],
            vec![("t", i(0)), ("s", l(0))],
        ),
        ("emojiQuery", vec![("q", s("cat"))], vec![("q", s(""))]),
        ("processing", vec![("et", i(90))], vec![("et", i(0))]),
        (
            "chatContext",
            vec![
                ("q", l(8)),
                ("i", s("r1")),
                ("v", b(true)),
                ("wurl", s("u")),
            ],
            vec![("q", l(0)), ("i", s("")), ("v", b(false)), ("wurl", V::Nil)],
        ),
        (
            "deferredId",
            vec![("i", i(40)), ("p", i(7))],
            vec![("i", i(0)), ("p", V::Nil)],
        ),
        ("requiresValidation", vec![], vec![]),
        ("validation", vec![], vec![]),
        ("nonPremium", vec![], vec![]),
    ];
    for (kind, full, empty) in cases {
        let probe = recoded(kind, &[(full.clone(), full), (vec![], empty)]);
        assert_eq!(probe, json!([plain(), plain()]), "{kind}");
    }
}

#[test]
fn quick_reply_attributes_are_equal_whatever_the_shortcut() {
    let records = [vec![("s", s("a"))], vec![("s", s("b"))]];
    let out = run("quickReply", &records, &["matrix"]);
    assert_eq!(out["matrix"], json!(["11", "11"]));
}

#[test]
fn equatable_scalar_attributes_compare_their_value() {
    let cases: [(&str, Rec, Rec); 2] = [
        ("reportDelivery", vec![("d", i(1))], vec![("d", i(2))]),
        ("scheduledRepeat", vec![("rp", i(1))], vec![("rp", i(2))]),
    ];
    for (kind, one, two) in cases {
        let out = run(kind, &[one.clone(), one, two], &["matrix"]);
        assert_eq!(out["matrix"], json!(["110", "110", "001"]), "{kind}");
    }
}

#[test]
fn guest_chat_attribute_reports_the_guest_peer() {
    let probe = recoded(
        "guest",
        &[
            (vec![("p", l(PI))], vec![("p", l(PI))]),
            (vec![("p", l(CHANNEL))], vec![("p", l(CHANNEL))]),
            (vec![], vec![("p", l(0))]),
        ],
    );
    assert_eq!(
        probe,
        json!([
            refs(json!([[0, 5]]), json!([])),
            refs(json!([[2, 9]]), json!([])),
            refs(json!([[0, 0]]), json!([]))
        ])
    );
}

#[test]
fn paid_stars_store_the_amount_as_json_and_compare_both_fields() {
    let amount = |value: &str| vec![("s", d(value.as_bytes())), ("ps", b(true))];
    let base = amount(r#"{"value":12,"nanos":5}"#);
    let records = [
        base.clone(),
        base.clone(),
        amount(r#"{"value":13,"nanos":5}"#),
        amount(r#"{"value":12,"nanos":6}"#),
        with(&base, "ps", b(false)),
        vec![],
    ];
    let out = run("paidStars", &records, &["bytes", "matrix"]);
    let shape = |value: i64, nanos: i32, postpone: bool| {
        json!([
            ["s", 10, {"json": {"value": value, "nanos": nanos}}],
            ["ps", 2, postpone]
        ])
    };
    let parsed: Vec<Value> = (0..records.len())
        .map(|n| parse(&unhex(&out["bytes"][n])))
        .collect();
    assert_eq!(
        parsed,
        [
            shape(12, 5, true),
            shape(12, 5, true),
            shape(13, 5, true),
            shape(12, 6, true),
            shape(12, 5, false),
            shape(0, 0, false)
        ]
    );
    assert_eq!(
        out["matrix"],
        json!(["110000", "110000", "001000", "000100", "000010", "000001"])
    );
}

#[test]
fn derived_data_keeps_entries_by_name() {
    let entry = |name: &str, data: &[u8]| {
        (
            ("String", vec![("k", s(name))]),
            ("EntryData", vec![("d", d(data))]),
        )
    };
    let one = vec![("d", od(vec![entry("a", &[1, 2])]))];
    let probe = recoded(
        "derived",
        &[(one.clone(), one), (vec![], vec![("d", od(vec![]))])],
    );
    assert_eq!(
        probe,
        json!([
            extended(plain(), json!({"data": [["a", "0102"]]})),
            extended(plain(), json!({"data": []}))
        ])
    );
    let two = vec![("d", od(vec![entry("b", &[3]), entry("a", &[])]))];
    let out = run("derived", &[two], &["probe"]);
    assert_eq!(out["probe"][0]["data"], json!([["a", ""], ["b", "03"]]));
}

#[test]
fn embedded_stickers_keep_their_files() {
    let files = vec![("files", oa(vec![("TelegramMediaFile", file_record(7))]))];
    let probe = recoded(
        "embeddedStickers",
        &[
            (files.clone(), files),
            (vec![], vec![("files", oa(vec![]))]),
        ],
    );
    assert_eq!(probe, json!([plain(), plain()]));
}

#[test]
fn restricted_content_keeps_rules_and_defaults_platform_to_all() {
    let rule = |fields: Rec| ("RestrictionRule", fields);
    let full = vec![(
        "rs",
        oa(vec![rule(vec![
            ("p", s("ios")),
            ("r", s("porn")),
            ("t", s("no")),
        ])]),
    )];
    let bare = vec![("rs", oa(vec![rule(vec![])]))];
    let filled = vec![(
        "rs",
        oa(vec![rule(vec![
            ("p", s("all")),
            ("r", s("")),
            ("t", s("")),
        ])]),
    )];
    recoded(
        "restricted",
        &[
            (full.clone(), full),
            (bare, filled),
            (vec![], vec![("rs", oa(vec![]))]),
        ],
    );
}

fn anchored(receiver: i64, anchor: bool) -> Rec {
    let mut out = vec![("r", l(receiver)), ("w", b(true))];
    if anchor {
        out.extend([("a.p", l(PI)), ("a.n", i(8)), ("a.i", i(3))]);
    } else {
        out.extend([("a.p", V::Nil), ("a.n", V::Nil), ("a.i", V::Nil)]);
    }
    out.push(("nf", b(true)));
    out
}

#[test]
fn ephemeral_attribute_needs_the_whole_anchor_and_skips_a_zero_receiver() {
    let partial = vec![
        ("r", l(0)),
        ("w", b(true)),
        ("a.p", l(PI)),
        ("a.n", i(8)),
        ("nf", b(true)),
    ];
    let empty = vec![
        ("r", l(0)),
        ("w", b(false)),
        ("a.p", V::Nil),
        ("a.n", V::Nil),
        ("a.i", V::Nil),
        ("nf", b(false)),
    ];
    let probe = recoded(
        "ephemeral",
        &[
            (anchored(77, true), anchored(77, true)),
            (partial, anchored(0, false)),
            (vec![], empty),
        ],
    );
    assert_eq!(
        probe,
        json!([refs(json!([[0, 77]]), json!([])), plain(), plain()])
    );
}

fn replacement(state: i32, receiver: i64) -> Rec {
    vec![
        ("s", i(state)),
        ("m.p", l(PI)),
        ("m.n", i(8)),
        ("m.i", i(4)),
        ("r", l(receiver)),
    ]
}

#[test]
fn ephemeral_replacement_links_the_message_only_while_active() {
    let empty = vec![
        ("s", i(0)),
        ("m.p", l(0)),
        ("m.n", i(8)),
        ("m.i", i(0)),
        ("r", l(0)),
    ];
    let probe = recoded(
        "ephemeralReplacement",
        &[
            (replacement(0, 77), replacement(0, 77)),
            (replacement(1, 0), replacement(1, 0)),
            (replacement(9, 0), replacement(0, 0)),
            (vec![], empty),
        ],
    );
    let linked = json!([[[0, 5], 8, 4]]);
    assert_eq!(
        probe,
        json!([
            refs(json!([[0, 77]]), linked.clone()),
            plain(),
            refs(json!([]), linked),
            refs(json!([]), json!([[[0, 0], 8, 0]]))
        ])
    );
}

fn outgoing(state: i32) -> Rec {
    vec![("b", l(PI)), ("r", l(99)), ("s", i(state)), ("w", b(true))]
}

#[test]
fn ephemeral_outgoing_attribute_can_be_marked_failed() {
    let probe = recoded(
        "ephemeralOutgoing",
        &[
            (outgoing(0), outgoing(0)),
            (outgoing(1), outgoing(1)),
            (outgoing(5), outgoing(0)),
        ],
    );
    let expected = extended(
        refs(json!([[0, 5]]), json!([])),
        json!({"failed": hex(&outgoing(1))}),
    );
    assert_eq!(probe, json!([expected, expected, expected]));
}

#[test]
fn outgoing_content_flags_can_be_cleared() {
    let flags = |raw: i32| vec![("f", i(raw))];
    let probe = recoded(
        "contentInfo",
        &[
            (flags(1), flags(1)),
            (flags(2), flags(2)),
            (vec![], flags(0)),
        ],
    );
    let shape = |disabled: bool| {
        extended(
            plain(),
            json!({"disabled": disabled, "cleared": hex(&flags(0))}),
        )
    };
    assert_eq!(probe, json!([shape(true), shape(false), shape(false)]));
}

fn sent(flags: i32, ack: i32, code: Option<&str>, partial: bool) -> Rec {
    let mut out = vec![
        ("u", l(31)),
        ("f", i(flags)),
        ("ack", i(ack)),
        ("cid", l(6)),
    ];
    if let Some(code) = code {
        out.push(("sendErrorCode", s(code)));
    }
    let sets = [
        1i32.to_le_bytes().to_vec(),
        3i32.to_le_bytes().to_vec(),
        44i64.to_le_bytes().to_vec(),
    ]
    .concat();
    out.push(("bubbleUpEmojiOrStickersets", d(&sets)));
    out.push((
        "partialReference",
        if partial {
            o("PartialMediaReference", vec![("_r", i(3))])
        } else {
            V::Nil
        },
    ));
    out
}

#[test]
fn outgoing_message_info_copies_keep_every_other_field() {
    let coded = sent(1, 0, Some("FLOOD"), true);
    let quiet = sent(0, 0, None, false);
    let empty = vec![
        ("u", l(0)),
        ("f", i(0)),
        ("ack", i(0)),
        ("cid", V::Nil),
        ("bubbleUpEmojiOrStickersets", d(&[0, 0, 0, 0])),
        ("partialReference", V::Nil),
    ];
    let unknown = with(
        &quiet,
        "partialReference",
        o("PartialMediaReference", vec![("_r", i(40))]),
    );
    let probe = recoded(
        "messageInfo",
        &[
            (coded.clone(), coded),
            (quiet.clone(), quiet.clone()),
            (vec![], empty),
            (unknown, quiet),
        ],
    );
    assert_eq!(probe[0]["transformed"], json!(true));
    assert_eq!(probe[1]["transformed"], json!(false));
    assert_eq!(
        probe[0]["updated"],
        hexes(&[
            sent(0, 0, Some("FLOOD"), true),
            sent(1, 0, Some("E"), true),
            sent(1, 1, Some("FLOOD"), true),
        ])
    );
}

#[test]
fn schedule_info_updates_time_and_drops_the_repeat_period() {
    let schedule = |time: i32, repeat: V| vec![("t", i(time)), ("rp", repeat)];
    let probe = recoded(
        "schedule",
        &[
            (schedule(500, i(7)), schedule(500, i(7))),
            (vec![], schedule(0, V::Nil)),
        ],
    );
    assert_eq!(
        probe[0]["updated"],
        hexes(&[schedule(0x7ffffffe, i(7)), schedule(500, V::Nil)])
    );
    assert_eq!(
        probe[1]["updated"],
        hexes(&[schedule(0x7ffffffe, V::Nil), schedule(0, V::Nil)])
    );
}

fn transcription(rated: bool, error: V, times: Option<(&[i32], &[i32])>) -> Rec {
    let mut out = vec![
        ("id", l(12)),
        ("text", s("hello")),
        ("isPending", b(true)),
        ("didRate", b(rated)),
        ("error", error),
    ];
    if let Some((offsets, milliseconds)) = times {
        out.push(("timestampOffsets", ia(offsets)));
        out.push(("timestampMilliseconds", ia(milliseconds)));
    }
    out
}

#[test]
fn transcription_timestamps_pair_up_and_unknown_errors_are_dropped() {
    let times: Option<(&[i32], &[i32])> = Some((&[0, 5], &[10, 20]));
    let uneven = transcription(false, i(7), Some((&[0, 5, 9], &[10, 20])));
    let full = transcription(false, i(1), times);
    let empty = vec![
        ("id", l(0)),
        ("text", s("")),
        ("isPending", b(false)),
        ("didRate", b(false)),
        ("error", V::Nil),
    ];
    let probe = recoded(
        "audio",
        &[
            (full.clone(), full),
            (uneven, transcription(false, V::Nil, times)),
            (vec![], empty),
        ],
    );
    assert_eq!(
        probe[0]["rated"],
        json!(hex(&transcription(true, i(1), times)))
    );
    assert_eq!(probe[0]["merged"], Value::Null);
}

#[test]
fn transcription_merge_keeps_the_new_text_and_any_rating() {
    let fresh = transcription(false, i(0), None);
    let old = |rated: bool| vec![("id", l(1)), ("text", s("old")), ("didRate", b(rated))];
    for (rated, expected) in [(false, false), (true, true)] {
        let out = call(json!({
            "type": "audio",
            "records": [hex(&fresh)],
            "want": ["probe"],
            "previous": hex(&old(rated)),
        }));
        assert_eq!(
            out["probe"][0]["merged"],
            json!(hex(&transcription(expected, i(0), None)))
        );
    }
}

#[test]
fn transcriptions_differ_by_any_field() {
    let base = transcription(false, i(0), Some((&[0], &[10])));
    let records = [
        base.clone(),
        with(&base, "id", l(13)),
        with(&base, "text", s("x")),
        with(&base, "isPending", b(false)),
        with(&base, "didRate", b(true)),
        with(&base, "error", i(1)),
        with(&base, "timestampMilliseconds", ia(&[11])),
        base.clone(),
    ];
    let out = run("audio", &records, &["same"]);
    assert_eq!(
        out["same"],
        json!([true, false, false, false, false, false, false, true])
    );
}

#[test]
fn text_entity_attributes_compare_their_entities() {
    let full = vec![("entities", oa(vec![entity()]))];
    let none = vec![("entities", oa(vec![]))];
    let records = [full.clone(), full, none];
    let out = run("textEntities", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["matrix"], json!(["110", "110", "001"]));
}

#[test]
fn inline_bot_attributes_report_the_bot_when_known() {
    let bot = |peer: V, title: V| vec![("i", peer), ("t", title)];
    for kind in ["inlineBot", "businessBot"] {
        let full = bot(l(PI), s("Bot"));
        let probe = recoded(kind, &[(full.clone(), full), (vec![], bot(V::Nil, V::Nil))]);
        assert_eq!(
            probe,
            json!([refs(json!([[0, 5]]), json!([])), plain()]),
            "{kind}"
        );
    }
}

#[test]
fn source_reference_packs_namespace_and_id_into_one_value() {
    let source = |namespaced: i64, peer: i64| vec![("i", l(namespaced)), ("p", l(peer))];
    let probe = recoded(
        "sourceReference",
        &[
            (
                source((21 << 32) | 3, CHANNEL),
                source((21 << 32) | 3, CHANNEL),
            ),
            (vec![], source(0, 0)),
        ],
    );
    assert_eq!(
        probe,
        json!([
            refs(json!([[2, 9]]), json!([])),
            refs(json!([[0, 0]]), json!([]))
        ])
    );
}

#[test]
fn source_author_info_reports_the_original_author_when_known() {
    let author = |peer: V, name: V, date: V, outgoing: bool| {
        vec![
            ("oa", peer),
            ("oan", name),
            ("od", date),
            ("oout", b(outgoing)),
        ]
    };
    let full = author(l(PI), s("Ann"), i(60), true);
    let probe = recoded(
        "sourceAuthor",
        &[
            (full.clone(), full),
            (vec![], author(V::Nil, V::Nil, V::Nil, false)),
        ],
    );
    assert_eq!(probe, json!([refs(json!([[0, 5]]), json!([])), plain()]));
}

fn padded(text: &str) -> Vec<u8> {
    let mut out = vec![text.len() as u8];
    out.extend_from_slice(text.as_bytes());
    out.resize(out.len().div_ceil(4) * 4, 0);
    out
}

fn forward_header(flags: i32, author: Option<(u32, i64)>, name: Option<&str>) -> String {
    let mut out = 0x4e4df4bbu32.to_le_bytes().to_vec();
    out.extend_from_slice(&flags.to_le_bytes());
    if let Some((constructor, id)) = author {
        out.extend_from_slice(&constructor.to_le_bytes());
        out.extend_from_slice(&id.to_le_bytes());
    }
    if let Some(name) = name {
        out.extend_from_slice(&padded(name));
    }
    out.extend_from_slice(&100i32.to_le_bytes());
    hex_of(&out)
}

#[test]
fn quoted_reply_takes_author_from_the_forward_header() {
    let quoted = |peer: V, name: V, is_quote: bool| {
        vec![
            ("p", peer),
            ("a", name),
            ("qu", V::Nil),
            ("iq", b(is_quote)),
        ]
    };
    let cases = [
        (
            forward_header(33, Some((0x59511722, 5)), Some("Ann")),
            true,
            quoted(l(PI), s("Ann"), true),
        ),
        (
            forward_header(1, Some((0xa2a5371e, 9)), None),
            false,
            quoted(l(CHANNEL), V::Nil, false),
        ),
        (
            forward_header(0, None, None),
            false,
            quoted(V::Nil, V::Nil, false),
        ),
    ];
    for (header, is_quote, expected) in cases {
        let out = call(json!({"header": header, "isQuote": is_quote}));
        assert_eq!(out, json!(hex(&expected)));
    }
    let probe = recoded("quotedReply", &[(vec![], quoted(V::Nil, V::Nil, true))]);
    assert_eq!(probe, json!([plain()]));
}

#[test]
fn pending_reaction_actions_match_their_own_kind() {
    let out = call(json!({
        "type": "updateReactions",
        "records": [""],
        "want": ["bytes", "probe"],
        "other": 9,
    }));
    assert_eq!(out["bytes"], json!([""]));
    assert_eq!(out["probe"], json!([{"equal": [true, false]}]));
    let action = vec![("id", l(9))];
    for (other, matches) in [(9, true), (8, false)] {
        let out = call(json!({
            "type": "sendStars",
            "records": [hex(&action), ""],
            "want": ["bytes", "probe"],
            "other": other,
        }));
        assert_eq!(out["bytes"], hexes(&[action.clone(), vec![("id", l(0))]]));
        assert_eq!(
            out["probe"],
            json!([{"equal": [false, matches]}, {"equal": [false, false]}])
        );
    }
}

#[test]
fn account_attributes_read_unknown_environments_as_production() {
    let environment = |value: i32| vec![("environment", i(value))];
    let records = [
        environment(1),
        environment(0),
        environment(9),
        vec![("environment", s("x"))],
        vec![],
    ];
    let out = run("environment", &records, &["bytes", "matrix"]);
    let expected = [1, 0, 0, 0, 0].map(environment);
    assert_eq!(out["bytes"], hexes(&expected));
    assert_eq!(
        out["matrix"],
        json!(["10000", "01111", "01111", "01111", "01111"])
    );
    let records = [vec![], vec![("x", i(1))]];
    let out = run("loggedOut", &records, &["bytes", "same"]);
    assert_eq!(out["bytes"], json!(["", ""]));
    assert_eq!(out["same"], json!([true, true]));
}
