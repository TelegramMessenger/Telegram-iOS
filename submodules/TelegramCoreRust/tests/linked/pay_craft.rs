use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getCraftStarGifts";
const CRAFT: &str = "payments.craftStarGift";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(s: &str) -> Bytes {
    raw(s.as_bytes())
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn unique(slug: &str, id: i64) -> Bytes {
    [
        words(&[0xc6f3afb3, 0]),
        long(id),
        long(id + 1),
        text("U"),
        text(slug),
        int(1),
        vector(vec![]),
        int(1),
        int(2),
    ]
    .concat()
}
fn saved(flags: u32, reference: Bytes, slug: &str, id: i64) -> Bytes {
    [
        words(&[0x41df43fc, flags]),
        int(100),
        unique(slug, id),
        reference,
    ]
    .concat()
}
fn page(count: i32, gifts: Vec<Bytes>, next: Option<&str>) -> Bytes {
    let mut out = [
        words(&[0x95f389b1, u32::from(next.is_some())]),
        int(count),
        vector(gifts),
    ]
    .concat();
    if let Some(next) = next {
        out.extend(text(next));
    }
    out.extend([vector(vec![]), vector(vec![])].concat());
    out
}
fn get(offset: &str) -> Bytes {
    [words(&[0xfd05dd00]), long(5), text(offset), int(2)].concat()
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_craft",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

#[test]
fn craftable_gifts_page_remove_and_reload() {
    let out = run(
        json!({ (LIST): [
            page(3, vec![
                saved(2048, long(1), "a", 10),
                saved(8, int(7), "b", 20)
            ], Some("p2")),
            page(3, vec![saved(2048, long(3), "c", 30)], None),
            "CRAFT_FIXTURE",
            page(0, vec![saved(2048, long(4), "d", 40)], Some("p3")),
            page(1, vec![saved(2048, long(5), "e", 50), saved(2048, long(6), "f", 60)], Some("p4"))
        ]}),
        json!([
            ["open", 5, 2],
            ["wait", 2],
            ["more"],
            ["wait", 4],
            ["more"],
            ["remove", [["peer", 1000, 1], ["peer", 1000, 99]]],
            ["wait", 5],
            ["current"],
            ["reload"],
            ["wait", 7],
            ["reload"],
            ["wait", 9],
            ["remove", [["msg", 0, 1], ["msg", 0, 2], ["msg", 0, 3]]],
            ["wait", 10],
            ["reload"],
            ["wait", 12]
        ]),
    );
    let state = |gifts: &[&str], count: i32, data: Value| json!([gifts, count, data]);
    let ready = |more: bool, next: Option<&str>| json!([more, next]);
    let ab = ["a#1", "b#m0:7"];
    let abc = ["a#1", "b#m0:7", "c#3"];
    assert_eq!(
        out["states"],
        json!([
            state(&[], 0, json!("loading")),
            state(&ab, 3, ready(true, Some("p2"))),
            state(&ab, 3, json!("loading")),
            state(&abc, 3, ready(false, None)),
            state(&["b#m0:7", "c#3"], 1, ready(false, None)),
            state(&[], 1, json!("loading")),
            state(&[], 0, ready(false, None)),
            state(&[], 0, json!("loading")),
            state(&["d#4"], 1, ready(false, Some("p3"))),
            state(&["d#4"], 0, ready(false, Some("p3"))),
            state(&[], 0, json!("loading")),
            state(&["e#5", "f#6"], 2, ready(false, Some("p4")))
        ])
    );
    assert_eq!(
        out["outcomes"],
        json!([state(&["b#m0:7", "c#3"], 1, ready(false, None))])
    );
    assert_eq!(
        out["requests"][LIST],
        json!([get(""), get("p2"), get(""), get(""), get("")])
    );
}

fn crafted(saved: i64) -> Bytes {
    let action = [
        words(&[0x7e1c1187, 4 | 128]),
        unique("z", 900),
        words(&[0x59511722]),
        long(1000),
        long(saved),
    ]
    .concat();
    let message = [
        words(&[0x7a800e0a, 2]),
        int(10),
        words(&[0x59511722]),
        long(55),
        int(1234),
        action,
    ]
    .concat();
    [words(&[0x1f2b0afd]), message, int(0), int(0)].concat()
}
fn updates(items: Vec<Bytes>) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(vec![]),
        vector(vec![]),
        int(0),
        int(0),
    ]
    .concat()
}

#[test]
fn crafting_maps_errors_and_reads_the_result_message() {
    let pts = [words(&[0xa20db0e5]), vector(vec![int(1)]), int(0), int(0)].concat();
    let out = run(
        json!({
            (LIST): [page(0, vec![], None)],
            (CRAFT): [
                "STARGIFT_CRAFT_TOO_EARLY_3600",
                "STARGIFT_CRAFT_TOO_EARLY_soon",
                "STARGIFT_CRAFT_UNAVAILABLE",
                "CRAFT_FIXTURE",
                updates(vec![pts]),
                updates(vec![crafted(77)])
            ]
        }),
        json!([
            ["open", 5, 2],
            ["wait", 2],
            ["craft", []],
            ["craft", [["peer", 999, 1]]],
            ["craft", [["slug", "a"], ["peer", 1000, 1]]],
            ["craft", [["slug", "a"]]],
            ["craft", [["slug", "a"]]],
            ["craft", [["slug", "a"]]],
            ["craft", [["slug", "a"]]],
            ["craft", [["msg", 55, 4]]]
        ]),
    );
    assert_eq!(
        out["outcomes"],
        json!([
            "generic",
            "generic",
            "tooEarly 3600",
            "generic",
            "unavailable",
            "generic",
            "craftFailed",
            "z#77 ok"
        ])
    );
    let craft = |gifts: Vec<Bytes>| [words(&[0xb0f9684f]), vector(gifts)].concat();
    let slug = [words(&[0x2085c238]), text("a")].concat();
    let own = [
        words(&[0xf101aa7f, 0xdde8a54c]),
        long(1000),
        long(2000),
        long(1),
    ]
    .concat();
    let message = [words(&[0x69279795]), int(4)].concat();
    assert_eq!(
        out["requests"][CRAFT],
        json!([
            craft(vec![slug.clone(), own]),
            craft(vec![slug.clone()]),
            craft(vec![slug.clone()]),
            craft(vec![slug.clone()]),
            craft(vec![slug]),
            craft(vec![message])
        ])
    );
}

#[test]
fn crafting_skips_unrelated_messages_and_keeps_a_message_reference() {
    let new_message =
        |message: Vec<Bytes>| [words(&[0x1f2b0afd]), message.concat(), int(0), int(0)].concat();
    let empty = new_message(vec![words(&[0x90a6ca84, 0]), int(11)]);
    let contact = new_message(vec![
        words(&[0x7a800e0a, 2]),
        int(12),
        words(&[0x59511722]),
        long(55),
        int(1234),
        words(&[0xf3f25f76]),
    ]);
    let bare = new_message(vec![
        words(&[0x7a800e0a, 2]),
        int(10),
        words(&[0x59511722]),
        long(55),
        int(1234),
        words(&[0x7e1c1187, 4]),
        unique("z", 900),
    ]);
    let out = run(
        json!({
            (LIST): [page(0, vec![], None)],
            (CRAFT): [updates(vec![empty, contact]), updates(vec![bare])]
        }),
        json!([
            ["open", 5, 2],
            ["wait", 2],
            ["craft", [["slug", "a"]]],
            ["craft", [["slug", "a"]]]
        ]),
    );
    assert_eq!(out["outcomes"], json!(["craftFailed", "z#m55:10 ok"]));
}
