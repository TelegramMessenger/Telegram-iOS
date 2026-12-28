#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_reply_markup";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn made(kind: &str, records: &[Rec]) -> Value {
    call(json!({"made": kind, "records": records.iter().map(hex).collect::<Vec<_>>()}))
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

fn rights(flags: i32) -> V {
    o("TelegramChatAdminRights", vec![("f", i(flags))])
}

fn peer_type(discriminator: i32, key: &'static str, name: &'static str, fields: Rec) -> Rec {
    vec![("d", i(discriminator)), (key, o(name, fields))]
}

fn user(bot: Option<bool>, premium: Option<bool>) -> Rec {
    let fields = [("b", bot), ("p", premium)]
        .into_iter()
        .filter_map(|(key, value)| value.map(|x| (key, b(x))))
        .collect();
    peer_type(0, "u", "User", fields)
}

fn group(optional: bool) -> Rec {
    let mut fields = vec![("cr", b(true))];
    if optional {
        fields.extend([("un", b(false)), ("fo", b(true))]);
    }
    fields.push(("bo", b(true)));
    if optional {
        fields.extend([("ur", rights(1)), ("br", rights(2))]);
    }
    peer_type(1, "g", "Group", fields)
}

fn channel(optional: bool) -> Rec {
    let mut fields = vec![("cr", b(false))];
    if optional {
        fields.extend([("un", b(true)), ("ur", rights(3)), ("br", rights(4))]);
    }
    peer_type(2, "c", "Channel", fields)
}

fn create_bot(optional: bool) -> Rec {
    let fields = if optional {
        vec![("sn", s("name")), ("su", s("user_bot"))]
    } else {
        vec![]
    };
    peer_type(3, "cb", "CreateBot", fields)
}

fn every_peer_type() -> Vec<Rec> {
    vec![
        user(None, None),
        user(Some(true), Some(false)),
        group(false),
        group(true),
        channel(false),
        channel(true),
        create_bot(false),
        create_bot(true),
    ]
}

#[test]
fn requested_peer_types_round_trip_with_only_present_filters() {
    let records = every_peer_type();
    let out = run("peerType", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    let identity: Vec<String> = (0..records.len())
        .map(|row| {
            (0..records.len())
                .map(|column| if row == column { '1' } else { '0' })
                .collect()
        })
        .collect();
    assert_eq!(out["matrix"], json!(identity));
    assert_eq!(made("peerTypes", &records), hexes(&records));
    let broken = [
        vec![],
        vec![("d", i(0))],
        peer_type(1, "g", "Group", vec![("cr", b(true))]),
        peer_type(2, "c", "Channel", vec![]),
    ];
    let out = run("peerType", &broken, &["bytes"]);
    assert_eq!(out["bytes"], json!([null, null, null, null]));
}

fn action(kind: i32, fields: Rec) -> Rec {
    let mut out = vec![("v", i(kind))];
    out.extend(fields);
    out
}

fn requested(kind: Rec) -> V {
    o("ReplyMarkupButtonRequestPeerType", kind)
}

fn every_action() -> Vec<Rec> {
    vec![
        action(0, vec![]),
        action(1, vec![("u", s("https://a"))]),
        action(2, vec![("p", i(1)), ("d", d(&[1, 2]))]),
        action(3, vec![]),
        action(4, vec![]),
        action(5, vec![("s", i(1)), ("q", s("x")), ("pt", i(5))]),
        action(6, vec![]),
        action(7, vec![]),
        action(8, vec![("u", s("a")), ("b", i(9))]),
        action(9, vec![("isq", i(1))]),
        action(9, vec![("isq", i(0))]),
        action(9, vec![("isq", V::Nil)]),
        action(10, vec![("peerId", l(5))]),
        action(11, vec![("u", s("a")), ("s", i(1))]),
        action(
            12,
            vec![("b", i(4)), ("pt", requested(channel(true))), ("q", i(3))],
        ),
        action(13, vec![("p", s("copy"))]),
        action(14, vec![]),
    ]
}

#[test]
fn every_button_action_round_trips_under_its_discriminator() {
    let records = every_action();
    let out = run("action", &records, &["bytes", "matrix"]);
    assert_eq!(out["bytes"], hexes(&records));
    let identity: Vec<String> = (0..records.len())
        .map(|row| {
            (0..records.len())
                .map(|column| if row == column { '1' } else { '0' })
                .collect()
        })
        .collect();
    assert_eq!(out["matrix"], json!(identity));
}

#[test]
fn old_button_actions_default_missing_values_and_unknown_kinds_become_text() {
    let text = action(0, vec![]);
    recoded(
        "action",
        &[
            (vec![], text.clone()),
            (action(99, vec![]), text),
            (action(1, vec![]), action(1, vec![("u", s(""))])),
            (
                action(2, vec![]),
                action(2, vec![("p", i(0)), ("d", d(&[]))]),
            ),
            (
                action(2, vec![("p", i(7)), ("d", d(&[1]))]),
                action(2, vec![("p", i(1)), ("d", d(&[1]))]),
            ),
            (
                action(5, vec![]),
                action(5, vec![("s", i(0)), ("q", s("")), ("pt", i(0))]),
            ),
            (action(9, vec![]), action(9, vec![("isq", V::Nil)])),
            (
                action(9, vec![("isq", i(5))]),
                action(9, vec![("isq", i(1))]),
            ),
            (
                action(12, vec![]),
                action(
                    12,
                    vec![
                        ("b", i(0)),
                        ("pt", requested(user(None, None))),
                        ("q", i(1)),
                    ],
                ),
            ),
        ],
    );
}

#[test]
fn inline_switch_peer_masks_expand_to_requested_types_in_fixed_order() {
    let switch = |mask: i32| action(5, vec![("s", i(0)), ("q", s("")), ("pt", i(mask))]);
    let out = run(
        "action",
        &[switch(0), switch(15), switch(10), switch(16)],
        &["probe"],
    );
    let plain_channel = peer_type(2, "c", "Channel", vec![("cr", b(false))]);
    let plain_group = peer_type(1, "g", "Group", vec![("cr", b(false)), ("bo", b(false))]);
    assert_eq!(
        out["probe"],
        json!([
            null,
            hexes(&[
                user(Some(false), None),
                user(Some(true), None),
                plain_channel,
                plain_group.clone()
            ]),
            hexes(&[user(Some(true), None), plain_group]),
            []
        ])
    );
}

fn style(color: i32, icon: V) -> Rec {
    vec![("c", i(color)), ("i", icon)]
}

fn button(title: &str, forwarded: V, action: Rec, appearance: V) -> Rec {
    let mut out = vec![(".t", s(title)), (".tf", forwarded)];
    out.extend(action);
    out.push((".stl", appearance));
    out
}

fn styled(color: i32, icon: V) -> V {
    o("Style", style(color, icon))
}

fn link(url: &str) -> Rec {
    action(1, vec![("u", s(url))])
}

#[test]
fn buttons_keep_the_forwarded_title_but_leave_it_out_of_equality() {
    let base = button("t", s("f"), link("a"), styled(1, l(4)));
    let plain = button("t", V::Nil, link("a"), V::Nil);
    let records = [base.clone(), plain.clone()];
    let out = run("button", &records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&records));
    compared(
        "button",
        &base,
        &[
            (button("x", s("f"), link("a"), styled(1, l(4))), false),
            (button("t", s("g"), link("a"), styled(1, l(4))), true),
            (button("t", V::Nil, link("a"), styled(1, l(4))), true),
            (button("t", s("f"), link("b"), styled(1, l(4))), false),
            (button("t", s("f"), link("a"), styled(2, l(4))), false),
            (button("t", s("f"), link("a"), styled(1, l(5))), false),
            (button("t", s("f"), link("a"), V::Nil), false),
        ],
    );
    recoded(
        "button",
        &[
            (vec![], button("", V::Nil, action(0, vec![]), V::Nil)),
            (
                button("t", V::Nil, link("a"), o("Style", vec![])),
                button("t", V::Nil, link("a"), styled(-1, V::Nil)),
            ),
            (
                button("t", V::Nil, link("a"), styled(3, V::Nil)),
                button("t", V::Nil, link("a"), styled(-1, V::Nil)),
            ),
        ],
    );
}

fn row(buttons: Vec<Rec>) -> Rec {
    let buttons = buttons
        .into_iter()
        .map(|x| ("ReplyMarkupButton", x))
        .collect();
    vec![("b", oa(buttons))]
}

fn markup(rows: Vec<Rec>, flags: i32, placeholder: V) -> Rec {
    let rows = rows.into_iter().map(|x| ("ReplyMarkupRow", x)).collect();
    vec![("r", oa(rows)), ("f", i(flags)), ("pl", placeholder)]
}

fn iconed(icon: i64) -> Rec {
    button("t", V::Nil, action(0, vec![]), styled(0, l(icon)))
}

fn sample() -> Rec {
    markup(
        vec![
            row(vec![
                iconed(2),
                iconed(1),
                button("p", s("q"), link("a"), V::Nil),
            ]),
            row(vec![iconed(2), iconed(3)]),
        ],
        63,
        s("type"),
    )
}

#[test]
fn keyboards_list_each_icon_once_in_button_order() {
    let empty = markup(vec![], 0, V::Nil);
    let records = [sample(), empty.clone()];
    let out = run("attribute", &records, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(&records));
    assert_eq!(out["probe"], json!([[[5, 2], [5, 1], [5, 3]], []]));
    recoded("attribute", &[(vec![], empty)]);
    assert_eq!(made("attribute", &[sample()]), hexes(&[sample()]));
}

#[test]
fn keyboards_and_rows_compare_flags_placeholder_and_buttons_in_order() {
    let base = sample();
    compared(
        "attribute",
        &base,
        &[
            (with(&base, "f", i(62)), false),
            (with(&base, "pl", s("x")), false),
            (with(&base, "pl", V::Nil), false),
            (with(&base, "r", oa(vec![])), false),
        ],
    );
    compared(
        "row",
        &row(vec![iconed(1), iconed(2)]),
        &[
            (row(vec![iconed(2), iconed(1)]), false),
            (row(vec![iconed(1)]), false),
        ],
    );
}

#[test]
fn server_button_styles_pick_one_color_by_flag_precedence() {
    let tl = |flags: u32, icon: Option<i64>| {
        let mut data = 0x4fdd3430u32.to_le_bytes().to_vec();
        data.extend(flags.to_le_bytes());
        if let Some(icon) = icon {
            data.extend(icon.to_le_bytes());
        }
        hex_of(&data)
    };
    let out = call(json!({"made":"styles","records":[
        tl(0, None),
        tl(1, None),
        tl(2, None),
        tl(4, None),
        tl(7, None),
        tl(6, None),
        tl(8, Some(12))
    ]}));
    assert_eq!(
        out,
        hexes(&[
            style(-1, V::Nil),
            style(0, V::Nil),
            style(1, V::Nil),
            style(2, V::Nil),
            style(0, V::Nil),
            style(1, V::Nil),
            style(-1, l(12)),
        ])
    );
}

#[test]
fn keyboard_flag_bits_are_stable() {
    assert_eq!(
        call(json!({"made":"flags"})),
        json!([[0, 1, 2, 4, 8, 16, 32], 0])
    );
}
