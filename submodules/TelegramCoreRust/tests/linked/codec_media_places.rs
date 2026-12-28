#[path = "codec_media_records.rs"]
mod media;
#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use media::*;
use records::{entity, PI};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_media_places";

fn invoice(photo: V, media: V, period: V, receipt: [V; 3]) -> Rec {
    let [peer, namespace, id] = receipt;
    vec![
        ("t", s("title")),
        ("d", s("desc")),
        ("c", s("USD")),
        ("ta", l(100)),
        ("sp", s("start")),
        ("f", i(3)),
        ("p", photo),
        ("m", media),
        ("sp", period),
        ("r.p", peer),
        ("r.n", namespace),
        ("r.i", id),
        ("vrs", i(1)),
    ]
}

fn none() -> [V; 3] {
    [V::Nil, V::Nil, V::Nil]
}

#[test]
fn invoices_store_start_parameter_and_period_under_one_key_with_two_types() {
    let photo = o(
        "TelegramMediaWebFile",
        web_file("a", "image/jpeg", 1, vec![]),
    );
    let media = o("TelegramExtendedMedia", full(image(1)));
    let complete = invoice(photo, media, i(30), [l(PI), i(0), i(7)]);
    let bare = invoice(V::Nil, V::Nil, V::Nil, none());
    let probes = kept("invoice", &[complete.clone(), bare.clone()]);
    assert_eq!(picked(&probes[0]), facts(Value::Null, json!([]), false));
    recoded(
        "invoice",
        &[
            (with(&bare, "r.p", l(PI)), bare.clone()),
            (without(&bare, &["vrs", "f"]), {
                with(&with(&bare, "vrs", i(0)), "f", i(0))
            }),
        ],
    );
    let other_photo = o(
        "TelegramMediaWebFile",
        web_file("bb", "image/png", 2, vec![]),
    );
    let mut period = complete.clone();
    period[8] = ("sp", i(31));
    let mut start = complete.clone();
    start[4] = ("sp", s("other"));
    let out = run(
        "invoice",
        &[
            complete.clone(),
            with(&complete, "p", other_photo),
            with(&complete, "p", V::Nil),
            start,
            period,
            with(&complete, "t", s("x")),
            with(&complete, "d", s("x")),
            with(&complete, "c", s("EUR")),
            with(&complete, "ta", l(1)),
            with(&complete, "r.i", i(8)),
            with(&complete, "f", i(1)),
            with(&complete, "m", V::Nil),
            with(&complete, "vrs", i(2)),
        ],
        &["matrix"],
    );
    let first: String = out["matrix"][0].as_str().unwrap().into();
    assert_eq!(first, "1110000000000");
    let replaced = invoice(
        V::Nil,
        o("TelegramExtendedMedia", full(image(2))),
        V::Nil,
        none(),
    );
    assert_eq!(
        made(json!({"made":"invoice","records":[hex(&bare), hex(&full(image(2)))]})),
        json!(hex(&replaced))
    );
}

fn address(state: Option<&str>, city: Option<&str>, street: Option<&str>) -> Rec {
    let mut out = vec![("gp_co", s("UA"))];
    out.extend(state.map(|x| ("gp_sta", s(x))));
    out.extend(city.map(|x| ("gp_ci", s(x))));
    out.extend(street.map(|x| ("gp_str", s(x))));
    out
}

fn venue(title: &str, address: V, provider: V, id: V, kind: V) -> Rec {
    vec![
        ("ti", s(title)),
        ("ad", address),
        ("pr", provider),
        ("id", id),
        ("ty", kind),
    ]
}

#[test]
fn venues_ignore_the_title_and_addresses_omit_missing_parts() {
    let full_address = address(Some("s"), Some("c"), Some("st"));
    kept(
        "address",
        &[full_address.clone(), address(None, None, None)],
    );
    equality(
        "address",
        &full_address,
        &[
            ("gp_co", s("x")),
            ("gp_sta", s("x")),
            ("gp_ci", s("x")),
            ("gp_str", s("x")),
        ],
        &[],
    );
    let place = venue("a", s("b"), s("c"), s("d"), s("e"));
    kept(
        "venue",
        &[place.clone(), venue("", V::Nil, V::Nil, V::Nil, V::Nil)],
    );
    equality(
        "venue",
        &place,
        &[
            ("ti", s("other title")),
            ("ad", s("x")),
            ("pr", s("x")),
            ("id", s("x")),
            ("ty", s("x")),
        ],
        &["ti"],
    );
}

fn map(optional: bool) -> Rec {
    let pick = |value: V| if optional { value } else { V::Nil };
    vec![
        ("la", real(1.5)),
        ("lo", real(-2.25)),
        ("hdg", pick(i(90))),
        ("acc", pick(real(3.5))),
        (
            "ve",
            pick(o("MapVenue", venue("t", V::Nil, V::Nil, V::Nil, V::Nil))),
        ),
        (
            "adr",
            pick(o("MapGeoAddress", address(None, Some("c"), None))),
        ),
        ("bt", pick(i(0x7fffffff))),
        ("pnr", pick(i(50))),
    ]
}

#[test]
fn maps_keep_the_address_but_leave_it_out_of_equality() {
    let probes = kept("map", &[map(true), map(false)]);
    assert_eq!(picked(&probes[0]), facts(Value::Null, json!([]), false));
    equality(
        "map",
        &map(true),
        &[
            ("la", real(1.0)),
            ("lo", real(1.0)),
            ("hdg", V::Nil),
            ("acc", real(1.0)),
            ("ve", V::Nil),
            ("adr", V::Nil),
            ("bt", i(60)),
            ("pnr", V::Nil),
        ],
        &["adr"],
    );
}

fn task(text: &str, id: i32) -> Rec {
    vec![("t", s(text)), ("et", oa(vec![entity()])), ("i", i(id))]
}

fn completion(id: i32, date: i32, peer: i64) -> Rec {
    vec![("i", i(id)), ("d", i(date)), ("p", l(peer))]
}

fn todo(flags: i32, items: Vec<Rec>, completions: Vec<Rec>) -> Rec {
    vec![
        ("f", i(flags)),
        ("t", s("list")),
        ("te", oa(vec![])),
        ("is", oa(items.into_iter().map(|x| ("Item", x)).collect())),
        (
            "cs",
            oa(completions.into_iter().map(|x| ("Completion", x)).collect()),
        ),
    ]
}

#[test]
fn todo_lists_name_everyone_who_completed_an_item() {
    let list = todo(
        3,
        vec![task("a", 1), task("b", 2)],
        vec![completion(1, 10, PI), completion(2, 11, 6)],
    );
    let probes = kept("todo", &[list.clone(), todo(0, vec![], vec![])]);
    assert_eq!(
        picked(&probes[0]),
        facts(Value::Null, json!([[0, 5], [0, 6]]), false)
    );
    kept("task", &[task("a", 1)]);
    kept("completion", &[completion(1, 10, PI)]);
    equality(
        "task",
        &task("a", 1),
        &[("t", s("x")), ("et", oa(vec![])), ("i", i(2))],
        &[],
    );
    equality(
        "completion",
        &completion(1, 10, PI),
        &[("i", i(2)), ("d", i(1)), ("p", l(1))],
        &[],
    );
    equality(
        "todo",
        &list,
        &[
            ("f", i(1)),
            ("t", s("x")),
            ("te", oa(vec![entity()])),
            ("is", oa(vec![])),
            ("cs", oa(vec![])),
        ],
        &[],
    );
    let other = todo(1, vec![task("c", 3)], vec![completion(3, 12, 7)]);
    assert_eq!(
        made(json!({"made":"todo","records":[hex(&list), hex(&other)]})),
        json!([
            hex(&todo(
                3,
                vec![task("c", 3)],
                vec![completion(1, 10, PI), completion(2, 11, 6)]
            )),
            hex(&todo(
                3,
                vec![task("a", 1), task("b", 2)],
                vec![completion(3, 12, 7)]
            ))
        ])
    );
}

fn zlib(text: &[u8]) -> Vec<u8> {
    let mut out = vec![0x78, 0x01, 0x01];
    out.extend_from_slice(&(text.len() as u16).to_le_bytes());
    out.extend_from_slice(&(!(text.len() as u16)).to_le_bytes());
    out.extend_from_slice(text);
    let (a, b) = text.iter().fold((1u32, 0u32), |(a, b), x| {
        let a = (a + *x as u32) % 65521;
        (a, (b + a) % 65521)
    });
    out.extend_from_slice(&(b << 16 | a).to_be_bytes());
    out
}

fn gzip(text: &[u8]) -> Vec<u8> {
    let mut out = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 0x01];
    out.extend_from_slice(&(text.len() as u16).to_le_bytes());
    out.extend_from_slice(&(!(text.len() as u16)).to_le_bytes());
    out.extend_from_slice(text);
    let crc = !text.iter().fold(u32::MAX, |crc, x| {
        (0..8).fold(crc ^ *x as u32, |crc, _| {
            crc >> 1 ^ (0xedb88320 & (crc & 1).wrapping_neg())
        })
    });
    out.extend_from_slice(&crc.to_le_bytes());
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out
}

fn widget(payload: &[u8], inverted: bool, flags: i32, shared: bool) -> Rec {
    let mut out = vec![
        ("w", i(300)),
        ("h", i(0)),
        ("p", d(payload)),
        ("im", i(inverted as i32)),
        ("f", i(flags)),
    ];
    if shared {
        out.extend([
            ("cd", d(b"chat")),
            ("pd", d(b"public")),
            ("ph", l(-5)),
            ("wi", l(9)),
        ]);
    }
    out
}

#[test]
fn widgets_inflate_zlib_or_gzip_payloads_and_forward_as_copies() {
    let page = zlib(b"<b>hi</b>");
    let complete = widget(&page, false, 6, true);
    let probes = kept("widget", &[complete.clone(), widget(&page, true, 1, false)]);
    assert_eq!(probes[0]["html"], json!("<b>hi</b>"));
    assert_eq!(
        probes[0]["forwarded"],
        json!(hex(&vec![
            ("w", i(300)),
            ("h", i(0)),
            ("p", d(&page)),
            ("im", i(0)),
            ("f", i(1)),
            ("pd", d(b"public")),
            ("ph", l(-5)),
            ("wi", l(9)),
        ]))
    );
    assert_eq!(
        probes[0]["inverted"],
        json!(hex(&widget(&page, true, 6, true)))
    );

    let mut truncated = page.clone();
    truncated.truncate(8);
    let payloads: Vec<Vec<u8>> = vec![
        gzip(b"zip"),
        vec![0x78],
        vec![1, 2, 3],
        truncated,
        zlib(&[0xff, 0xfe]),
    ];
    let records: Vec<Rec> = payloads
        .iter()
        .map(|x| widget(x, false, 0, false))
        .collect();
    let probes = kept("widget", &records);
    let pages: Vec<Value> = probes.iter().map(|x| x["html"].clone()).collect();
    assert_eq!(json!(pages), json!(["zip", null, null, null, null]));

    equality(
        "widget",
        &complete,
        &[
            ("w", i(1)),
            ("h", i(1)),
            ("p", d(&[1])),
            ("im", i(1)),
            ("f", i(7)),
            ("f", i(4)),
            ("f", i(2)),
            ("cd", d(b"x")),
            ("pd", d(b"x")),
            ("ph", l(1)),
            ("wi", l(1)),
        ],
        &[],
    );
    recoded(
        "widget",
        &[(
            vec![],
            vec![
                ("w", i(0)),
                ("h", i(0)),
                ("p", d(&[])),
                ("im", i(0)),
                ("f", i(0)),
            ],
        )],
    );
}

#[test]
fn widgets_built_from_html_compress_it_with_zlib_at_level_nine() {
    let out = made(json!({"made":"html","records":[],"texts":["<p>page</p>", ""]}));
    assert_eq!(
        out,
        json!([
            {"header": "78da", "html": "<p>page</p>", "size": [3, 4]},
            {"header": "78da", "html": "", "size": [3, 4]}
        ])
    );
}

#[test]
fn places_and_invoices_built_in_code_encode_and_compare_like_decoded_ones() {
    let paid_invoice = |receipt: i32| invoice(V::Nil, V::Nil, i(30), [l(PI), i(0), i(receipt)]);
    rebuilt("invoice", paid_invoice(1), paid_invoice(2), false);
    rebuilt(
        "address",
        address(Some("s"), None, None),
        address(None, None, None),
        false,
    );
    rebuilt("map", map(true), map(false), false);
    let out = rebuilt(
        "completion",
        completion(1, 2, PI),
        completion(1, 2, PI),
        true,
    );
    assert_eq!(out[3], json!(0));
    let page = zlib(b"x");
    rebuilt(
        "widget",
        widget(&page, true, 7, true),
        widget(&page, false, 7, true),
        false,
    );
}
