#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{entity, parse, unhex, CHANNEL, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_reaction_attributes";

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

fn distinct(kind: &str, base: &Rec, changes: &[Rec]) {
    let mut records = vec![base.clone(), base.clone()];
    records.extend(changes.iter().cloned());
    let out = run(kind, &records, &["same"]);
    let expected: Vec<bool> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|_| false))
        .collect();
    assert_eq!(out["same"], json!(expected), "{kind}");
}

fn builtin(value: &str) -> Rec {
    vec![("v", s(value))]
}

fn custom(id: i64) -> Rec {
    vec![("cfid", l(id))]
}

fn stars() -> Rec {
    vec![("star", l(0))]
}

#[test]
fn reactions_order_stars_before_builtin_before_custom() {
    let ordered = [stars(), builtin("a"), builtin("b"), custom(1), custom(2)];
    let against: Vec<String> = ordered.iter().map(hex).collect();
    let out = call(json!({
        "type": "reaction",
        "records": against,
        "want": ["bytes", "probe", "matrix"],
        "against": against,
    }));
    assert_eq!(out["bytes"], hexes(&ordered));
    assert_eq!(
        out["matrix"],
        json!(["10000", "01000", "00100", "00010", "00001"])
    );
    for value in 0..ordered.len() {
        let expected: Vec<[bool; 2]> = (0..ordered.len())
            .map(|other| [value < other, other < value])
            .collect();
        assert_eq!(out["probe"][value]["less"], json!(expected), "{value}");
    }
}

#[test]
fn reaction_records_prefer_text_then_stars_then_custom() {
    let all = vec![("v", s("x")), ("star", l(0)), ("cfid", l(4))];
    let star = vec![("star", l(7)), ("cfid", l(4))];
    let probe = recoded(
        "reaction",
        &[(all, builtin("x")), (star, stars()), (vec![], custom(0))],
    );
    assert_eq!(probe[1]["fromTag"], json!("stars"));
    assert_eq!(probe[2]["fromTag"], json!({"custom": 0}));
}

#[test]
fn reaction_tags_have_fixed_bytes_and_cut_long_text_at_255_bytes() {
    let long = "a".repeat(300);
    let wide = "\u{e9}".repeat(128);
    let records = [
        builtin("\u{1f44d}"),
        custom(5),
        stars(),
        builtin(&long),
        builtin(&wide),
    ];
    let out = run("reaction", &records, &["probe"]);
    let tags: Vec<&Value> = (0..records.len())
        .map(|n| &out["probe"][n]["tag"])
        .collect();
    let cut = format!("0000ff{}", "61".repeat(255));
    let split = format!("0000ff{}c3", "c3a9".repeat(127));
    assert_eq!(
        json!(tags),
        json!(["000004f09f918d", "00010500000000000000", "0002", cut, split])
    );
    let parsed: Vec<&Value> = (0..records.len())
        .map(|n| &out["probe"][n]["fromTag"])
        .collect();
    assert_eq!(
        json!(parsed),
        json!([
            {"builtin": "\u{1f44d}"},
            {"custom": 5},
            "stars",
            {"builtin": "a".repeat(255)},
            null
        ])
    );
}

#[test]
fn malformed_reaction_tags_are_rejected() {
    let cases = [
        ("", Value::Null),
        ("00", Value::Null),
        ("0102", Value::Null),
        ("00000261", Value::Null),
        ("000105000000", Value::Null),
        ("0007", Value::Null),
        ("000001ff", Value::Null),
        ("00000161", json!({"builtin": "a"})),
        ("0002ff", json!("stars")),
    ];
    for (tag, expected) in cases {
        assert_eq!(call(json!({ "tag": tag })), expected, "{tag}");
    }
}

#[test]
fn reaction_counts_read_the_old_selected_flag_as_first_choice() {
    let count = |order: V| vec![("v", s("x")), ("c", i(3)), ("cord", order)];
    let legacy = |flag: i32| vec![("v", s("x")), ("c", i(3)), ("s", i(flag))];
    let probe = recoded(
        "count",
        &[
            (count(i(2)), count(i(2))),
            (count(V::Nil), count(V::Nil)),
            (legacy(1), count(i(0))),
            (legacy(0), count(V::Nil)),
            (vec![], vec![("cfid", l(0)), ("c", i(0)), ("cord", V::Nil)]),
            (
                vec![("star", l(0))],
                vec![("star", l(0)), ("c", i(0)), ("cord", V::Nil)],
            ),
        ],
    );
    assert_eq!(probe, json!([true, false, true, false, false, false]));
    let base = count(i(2));
    distinct(
        "count",
        &base,
        &[
            count(i(3)),
            count(V::Nil),
            with(&base, "c", i(4)),
            with(&base, "v", s("y")),
        ],
    );
}

#[test]
fn coded_reactions_need_a_value_and_omit_an_absent_order() {
    let records = [builtin("x"), custom(8), stars(), vec![]];
    let out = run("reactionCodable", &records, &["bytes"]);
    assert_eq!(
        out["bytes"],
        json!([hex(&builtin("x")), hex(&custom(8)), hex(&stars()), null])
    );
    let coded = |key: &'static str, value: V, order: Option<i32>| {
        let mut out = vec![(key, value), ("c", i(3))];
        if let Some(order) = order {
            out.push(("cord", i(order)));
        }
        out
    };
    let legacy = |flag: i32| vec![("v", s("x")), ("c", i(3)), ("s", i(flag))];
    let records = [
        coded("v", s("x"), Some(2)),
        coded("cfid", l(8), None),
        coded("star", l(0), Some(0)),
        legacy(1),
        legacy(0),
        vec![("v", s("x"))],
        vec![("c", i(1))],
    ];
    let out = run("countCodable", &records, &["bytes"]);
    assert_eq!(
        out["bytes"],
        json!([
            hex(&records[0]),
            hex(&records[1]),
            hex(&records[2]),
            hex(&coded("v", s("x"), Some(0))),
            hex(&coded("v", s("x"), None)),
            null,
            null
        ])
    );
}

fn counted(value: Rec, count: i32, order: V) -> (&'static str, Rec) {
    let mut out = value;
    out.extend([("c", i(count)), ("cord", order)]);
    ("MessageReaction", out)
}

fn recent(value: Rec, unseen: i32, peer: i64, timestamp: V) -> (&'static str, Rec) {
    let mut out = value;
    out.extend([
        ("l", i(1)),
        ("u", i(unseen)),
        ("my", i(1)),
        ("p", l(peer)),
        ("ts", timestamp),
    ]);
    ("RecentPeer", out)
}

fn top(peer: V, count: i32) -> (&'static str, Rec) {
    (
        "TopPeer",
        vec![
            ("p", peer),
            ("c", i(count)),
            ("t", b(true)),
            ("m", b(true)),
            ("anon", b(true)),
        ],
    )
}

fn reactions(unseen: i32) -> Rec {
    vec![
        ("vl", b(false)),
        ("tg", b(true)),
        (
            "r",
            oa(vec![
                counted(custom(10), 1, V::Nil),
                counted(builtin("x"), 2, i(0)),
                counted(custom(10), 4, V::Nil),
                counted(stars(), 5, V::Nil),
                counted(custom(9), 6, V::Nil),
            ]),
        ),
        (
            "rp",
            oa(vec![
                recent(custom(10), 0, CHANNEL, i(50)),
                recent(builtin("x"), unseen, PI, V::Nil),
                recent(stars(), 0, CHANNEL, V::Nil),
            ]),
        ),
        ("tp", oa(vec![top(l(PI), 7), top(V::Nil, 8)])),
    ]
}

#[test]
fn reaction_attribute_lists_recent_peers_and_distinct_custom_files() {
    let empty = vec![
        ("vl", b(true)),
        ("tg", b(false)),
        ("r", oa(vec![])),
        ("rp", oa(vec![])),
        ("tp", oa(vec![])),
    ];
    let probe = recoded(
        "attribute",
        &[(reactions(1), reactions(1)), (vec![], empty.clone())],
    );
    assert_eq!(
        probe,
        json!([
            {
                "peers": [[2, 9], [0, 5], [2, 9]],
                "media": [[5, 10], [5, 9]],
                "unseen": true,
                "seen": hex(&reactions(0))
            },
            {"peers": [], "media": [], "unseen": false, "seen": hex(&empty)}
        ])
    );
    let base = reactions(1);
    distinct(
        "attribute",
        &base,
        &[
            with(&base, "vl", b(true)),
            with(&base, "tg", b(false)),
            with(&base, "r", oa(vec![])),
            reactions(0),
            with(&base, "tp", oa(vec![top(l(PI), 7)])),
        ],
    );
}

fn pending(value: Rec, sender: V) -> (&'static str, Rec) {
    (
        "PendingReaction",
        vec![("val", o("Reaction", value)), ("sa", sender)],
    )
}

#[test]
fn pending_reactions_collect_each_peer_and_file_once() {
    let full = vec![
        ("ap", l(PI)),
        (
            "reac",
            oa(vec![
                pending(custom(10), l(CHANNEL)),
                pending(builtin("x"), V::Nil),
                pending(custom(10), l(PI)),
                pending(stars(), l(CHANNEL)),
            ]),
        ),
        ("l", i(1)),
        ("used", i(1)),
        ("itag", b(true)),
    ];
    let empty = vec![
        ("ap", V::Nil),
        ("reac", oa(vec![])),
        ("l", i(0)),
        ("used", i(0)),
        ("itag", b(false)),
    ];
    let probe = recoded("pending", &[(full.clone(), full), (vec![], empty)]);
    assert_eq!(
        probe,
        json!([
            {"peers": [[0, 5], [2, 9]], "media": [[5, 10]]},
            {"peers": [], "media": []}
        ])
    );
}

fn privacy(fields: Rec) -> V {
    o("TelegramPaidReactionPrivacy", fields)
}

#[test]
fn pending_stars_upgrade_the_old_anonymous_flag_to_a_privacy() {
    let stored = |peer: V, count: i32, kind: Rec| {
        vec![("ap", peer), ("cnt", i(count)), ("priv", privacy(kind))]
    };
    let by_default = || vec![("d", V::Nil)];
    let anonymous = || vec![("a", V::Nil)];
    let channel = stored(l(PI), 25, vec![("p", l(CHANNEL))]);
    let probe = recoded(
        "pendingStars",
        &[
            (channel.clone(), channel),
            (
                stored(V::Nil, 2, anonymous()),
                stored(V::Nil, 2, anonymous()),
            ),
            (vec![("anon", b(true))], stored(V::Nil, 1, anonymous())),
            (vec![("anon", b(false))], stored(V::Nil, 1, by_default())),
            (vec![], stored(V::Nil, 1, by_default())),
            (
                vec![("priv", privacy(vec![])), ("anon", b(true))],
                stored(V::Nil, 1, anonymous()),
            ),
        ],
    );
    assert_eq!(probe, json!([[[0, 5]], [], [], [], [], []]));
}

fn fact(content: Rec, hash: i64) -> Rec {
    vec![("content", o("Content", content)), ("hash", l(hash))]
}

fn loaded(text: &str, country: &str) -> Rec {
    vec![
        ("_v", i(1)),
        ("text", s(text)),
        ("entities", oa(vec![entity()])),
        ("country", s(country)),
    ]
}

#[test]
fn fact_checks_are_pending_until_their_text_is_loaded() {
    let pending = fact(vec![("_v", i(0))], 7);
    let full = fact(loaded("t", "AE"), 7);
    let bare = fact(vec![("_v", i(1))], 0);
    let filled = fact(
        vec![
            ("_v", i(1)),
            ("text", s("")),
            ("entities", oa(vec![])),
            ("country", s("")),
        ],
        0,
    );
    let out = run(
        "factCheck",
        &[pending.clone(), full.clone(), bare, fact(vec![], 7)],
        &["bytes"],
    );
    assert_eq!(
        out["bytes"],
        hexes(&[pending.clone(), full.clone(), filled, pending.clone()])
    );
    distinct(
        "factCheck",
        &full,
        &[
            pending,
            fact(loaded("u", "AE"), 7),
            fact(loaded("t", "US"), 7),
            fact(loaded("t", "AE"), 8),
        ],
    );
}

fn captioned_text(text: &str) -> Rec {
    vec![("text", s(text)), ("entities", oa(vec![entity()]))]
}

fn translated(entries: Vec<(&str, &str)>) -> V {
    od(entries
        .into_iter()
        .map(|(lang, text)| {
            (
                ("String", vec![("k", s(lang))]),
                ("Summary", captioned_text(text)),
            )
        })
        .collect())
}

fn summary(from: &str, text: Option<&str>, entries: Vec<(&str, &str)>) -> Rec {
    let summary = match text {
        Some(text) => o("Summary", captioned_text(text)),
        None => V::Nil,
    };
    vec![("fl", s(from)), ("s", summary), ("t", translated(entries))]
}

#[test]
fn summaries_are_looked_up_by_language() {
    let full = summary("en", Some("short"), vec![("de", "kurz")]);
    let none = summary("en", None, vec![]);
    let probe = recoded(
        "summary",
        &[
            (full.clone(), full.clone()),
            (none.clone(), none),
            (vec![], summary("", None, vec![])),
        ],
    );
    assert_eq!(
        probe,
        json!([
            [
                hex(&captioned_text("short")),
                hex(&captioned_text("kurz")),
                null
            ],
            [null, null, null],
            [null, null, null]
        ])
    );
    distinct(
        "summary",
        &full,
        &[
            summary("fr", Some("short"), vec![("de", "kurz")]),
            summary("en", Some("long"), vec![("de", "kurz")]),
            summary("en", None, vec![("de", "kurz")]),
            summary("en", Some("short"), vec![("de", "lang")]),
            summary("en", Some("short"), vec![]),
        ],
    );
}

fn page(blocks: Vec<Rec>) -> Rec {
    vec![
        (
            "b",
            oa(blocks
                .into_iter()
                .map(|x| ("InstantPageBlock", x))
                .collect()),
        ),
        ("i", d(&0i32.to_le_bytes())),
        ("m", oa(vec![])),
        ("c", i(1)),
        ("r", i(0)),
        ("url", s("")),
        ("v", V::Nil),
    ]
}

fn paragraph(text: Rec) -> Rec {
    vec![("r", i(6)), ("t", o("RichText", text))]
}

fn plain(value: &str) -> Rec {
    vec![("r", i(1)), ("s", s(value))]
}

fn said(value: &str) -> Rec {
    paragraph(plain(value))
}

fn mention(user: i64) -> Rec {
    paragraph(vec![
        ("r", i(26)),
        ("t", o("RichText", plain("m"))),
        ("mn.p", l(user)),
    ])
}

fn emoji(file: i64) -> Rec {
    paragraph(vec![("r", i(17)), ("ce.f", l(file)), ("ce.a", s("e"))])
}

fn extra(text: &str) -> V {
    o("Additional", captioned_text(text))
}

#[test]
fn translations_keep_extra_texts_solution_and_page() {
    let full = vec![
        ("text", s("hallo")),
        ("entities", oa(vec![entity()])),
        ("toLang", s("de")),
        ("additional", oa(vec![("Additional", captioned_text("ja"))])),
        ("pollSolution", extra("weil")),
        ("ipage", o("InstantPage", page(vec![said("a")]))),
    ];
    let empty = vec![
        ("text", s("")),
        ("entities", oa(vec![])),
        ("toLang", s("")),
        ("additional", oa(vec![])),
        ("pollSolution", V::Nil),
        ("ipage", V::Nil),
    ];
    let out = run("translation", &[full.clone(), vec![]], &["bytes"]);
    assert_eq!(out["bytes"], hexes(&[full.clone(), empty]));
    distinct(
        "translation",
        &full,
        &[
            with(&full, "text", s("x")),
            with(&full, "entities", oa(vec![])),
            with(&full, "toLang", s("fr")),
            with(&full, "additional", oa(vec![])),
            with(&full, "pollSolution", extra("x")),
            with(&full, "pollSolution", V::Nil),
            with(&full, "ipage", o("InstantPage", page(vec![said("b")]))),
            with(&full, "ipage", V::Nil),
        ],
    );
}

#[test]
fn rich_text_messages_reference_users_and_emoji_of_both_pages() {
    let short = page(vec![mention(5), emoji(100)]);
    let long = page(vec![mention(6), mention(5), emoji(101), emoji(100)]);
    let stored = |full: V| {
        vec![
            ("instantPage", o("InstantPage", short.clone())),
            ("fullInstantPage", full),
        ]
    };
    let with_full = stored(o("InstantPage", long));
    let alone = stored(V::Nil);
    let probe = recoded(
        "richText",
        &[
            (with_full.clone(), with_full.clone()),
            (alone.clone(), alone.clone()),
        ],
    );
    assert_eq!(
        probe,
        json!([
            {"peers": [[0, 5], [0, 6]], "media": [[5, 100], [5, 101]]},
            {"peers": [[0, 5]], "media": [[5, 100]]}
        ])
    );
    distinct(
        "richText",
        &with_full,
        &[
            alone,
            with(
                &with_full,
                "instantPage",
                o("InstantPage", page(vec![said("x")])),
            ),
        ],
    );
}

struct Tl(Vec<u8>);

impl Tl {
    fn new(constructor: u32) -> Tl {
        Tl(constructor.to_le_bytes().to_vec())
    }

    fn int(mut self, value: i32) -> Tl {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    fn long(mut self, value: i64) -> Tl {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    fn text(mut self, value: &str) -> Tl {
        let start = self.0.len();
        self.0.push(value.len() as u8);
        self.0.extend_from_slice(value.as_bytes());
        while (self.0.len() - start) % 4 != 0 {
            self.0.push(0);
        }
        self
    }

    fn list(mut self, items: Vec<Tl>) -> Tl {
        self = self.int(0x1cb5c415).int(items.len() as i32);
        for item in items {
            self.0.extend(item.0);
        }
        self
    }

    fn item(mut self, item: Tl) -> Tl {
        self.0.extend(item.0);
        self
    }
}

fn api_paragraph(text: &str) -> Tl {
    Tl::new(0x467a0766).item(Tl::new(0x744694e0).text(text))
}

fn api_message(flags: i32, blocks: Vec<Tl>, photos: Vec<Tl>, documents: Vec<Tl>) -> String {
    let message = Tl::new(0xbaf39d8b)
        .int(flags)
        .list(blocks)
        .list(photos)
        .list(documents);
    hex_of(&message.0)
}

fn input_message(flags: i32, texts: &[&str], users: Option<&[i64]>) -> String {
    let mut message = Tl::new(0xe4c449fc)
        .int(flags)
        .list(texts.iter().map(|x| api_paragraph(x)).collect());
    if let Some(users) = users {
        message = message.list(
            users
                .iter()
                .map(|x| Tl::new(0xf21158c6).long(*x).long(7))
                .collect(),
        );
    }
    hex_of(&message.0)
}

#[test]
fn api_rich_messages_splice_groups_and_mark_blocks_without_animation() {
    let quiet = Tl::new(0x3382fa83)
        .int(3)
        .text("g")
        .list(vec![api_paragraph("b"), api_paragraph("c")]);
    let loud = Tl::new(0x3382fa83).int(0).list(vec![api_paragraph("d")]);
    let hollow = Tl::new(0x3382fa83).int(2).list(vec![]);
    let message = api_message(
        0,
        vec![api_paragraph("a"), quiet, loud, hollow],
        vec![],
        vec![],
    );
    let out = call(json!({"richMessage": message, "users": []}));
    let mut spliced = page(vec![said("a"), said("b"), said("c"), said("d")]);
    spliced.push(("nap", ia(&[1, 1, 1, 2])));
    let attribute = vec![
        ("instantPage", o("InstantPage", spliced)),
        ("fullInstantPage", V::Nil),
    ];
    assert_eq!(out["attribute"], json!(hex(&attribute)));
    assert_eq!(out["draft"], json!(hex(&attribute)));
    assert_eq!(
        out["groups"],
        json!([
            {"id": "g", "noAnimate": true, "blockRange": "1..<3"},
            {"id": null, "noAnimate": false, "blockRange": "3..<4"}
        ])
    );
    assert_eq!(
        out["input"],
        json!(input_message(0, &["a", "b", "c", "d"], None))
    );
}

#[test]
fn api_rich_messages_keep_direction_completeness_and_users() {
    let message = api_message(3, vec![api_paragraph("a")], vec![], vec![]);
    let out = call(json!({"richMessage": message, "users": [5, 6]}));
    let mut partial = page(vec![said("a")]);
    partial = with(&partial, "c", i(0));
    partial = with(&partial, "r", i(1));
    let attribute = vec![
        ("instantPage", o("InstantPage", partial)),
        ("fullInstantPage", V::Nil),
    ];
    assert_eq!(out["attribute"], json!(hex(&attribute)));
    assert_eq!(out["groups"], json!([]));
    assert_eq!(
        out["input"],
        json!(input_message(17, &["a"], Some(&[5, 6])))
    );
}

#[test]
fn api_rich_messages_keep_their_photos_and_documents() {
    let photo = Tl::new(0xfb197a65)
        .int(0)
        .long(70)
        .long(1)
        .text("")
        .int(100)
        .list(vec![])
        .int(2);
    let document = Tl::new(0x8fd4c4d8)
        .int(0)
        .long(71)
        .long(1)
        .text("")
        .int(100)
        .text("a/b")
        .long(10)
        .int(2)
        .list(vec![]);
    let cases = [
        (vec![photo], vec![], 0i32, 70i64, "TelegramMediaImage"),
        (vec![], vec![document], 5, 71, "TelegramMediaFile"),
    ];
    for (photos, documents, namespace, id, kind) in cases {
        let message = api_message(0, vec![api_paragraph("a")], photos, documents);
        let out = call(json!({"richMessage": message, "users": []}));
        let stored = parse(&unhex(&out["attribute"]));
        let fields = &stored[0][2][1];
        let listed = [
            1i32.to_le_bytes().to_vec(),
            namespace.to_le_bytes().to_vec(),
            id.to_le_bytes().to_vec(),
        ]
        .concat();
        assert_eq!(fields[1], json!(["i", 10, hex_of(&listed)]), "{kind}");
        assert_eq!(fields[2][2].as_array().unwrap().len(), 1, "{kind}");
        assert_eq!(fields[2][2][0][0], json!(type_hash(kind)), "{kind}");
    }
}
