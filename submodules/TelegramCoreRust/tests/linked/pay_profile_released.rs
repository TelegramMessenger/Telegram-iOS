use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";
const DELETE: &str = "payments.deleteStarGift";
const WITHDRAW: &str = "payments.withdrawStarGift";
const UPGRADE: &str = "payments.upgradeStarGift";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";
const CHANNEL: i64 = 8589934669;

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
fn document(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        raw(&[1]),
        int(100),
        text("image/webp"),
        long(10),
        int(4),
        vector(vec![]),
    ]
    .concat()
}

struct Saved {
    slug: Option<&'static str>,
    id: i64,
    date: i32,
    flags: u32,
    price: Option<Bytes>,
    original: bool,
}
fn unique(slug: &'static str, id: i64, date: i32) -> Saved {
    Saved {
        slug: Some(slug),
        id,
        date,
        flags: 0,
        price: None,
        original: false,
    }
}
fn generic(id: i64, date: i32) -> Saved {
    Saved {
        slug: None,
        id,
        date,
        flags: 0,
        price: None,
        original: false,
    }
}
impl Saved {
    fn gift(&self) -> Bytes {
        let Some(slug) = self.slug else {
            return [
                words(&[0x313a9547, 0]),
                long(self.id * 100),
                document(self.id),
                long(5),
                long(4),
            ]
            .concat();
        };
        let mut out = [
            words(&[0xc6f3afb3, if self.price.is_some() { 16 } else { 0 }]),
            long(self.id * 100),
            long(self.id * 100 + 1),
            text("U"),
            text(slug),
            int(1),
            vector(if self.original {
                vec![[words(&[0xe0bff26c, 0, 0x59511722]), long(55), int(9)].concat()]
            } else {
                vec![]
            }),
            int(1),
            int(2),
        ]
        .concat();
        if let Some(price) = &self.price {
            out.extend(vector(vec![price.clone()]));
        }
        out
    }
    fn wire(&self) -> Bytes {
        [
            words(&[0x41df43fc, self.flags | 2048]),
            int(self.date),
            self.gift(),
            long(self.id),
        ]
        .concat()
    }
}

fn page(count: i32, gifts: &[Saved], next: Option<&str>, notifications: Option<bool>) -> Bytes {
    let mut flags = 0;
    if next.is_some() {
        flags |= 1;
    }
    if notifications.is_some() {
        flags |= 2;
    }
    let mut out = [words(&[0x95f389b1, flags]), int(count)].concat();
    if let Some(on) = notifications {
        out.extend(words(&[if on { 0x997275b5 } else { 0xbc799737 }]));
    }
    out.extend(vector(gifts.iter().map(Saved::wire).collect()));
    if let Some(next) = next {
        out.extend(text(next));
    }
    out.extend([vector(vec![]), vector(vec![])].concat());
    out
}
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_profile_released",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}
fn yes() -> Bytes {
    words(&[0x997275b5])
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
fn paid() -> Bytes {
    [words(&[0x4e5f810d]), updates(vec![])].concat()
}
fn form() -> Bytes {
    [
        words(&[0xb425cfe1]),
        long(600),
        words(&[0x049ee584, 0]),
        text("XTR"),
        vector(vec![[words(&[0xcb296bf8]), text("p"), long(25)].concat()]),
    ]
    .concat()
}
fn held(bytes: Bytes) -> Value {
    json!({ "held": bytes })
}
fn price(amount: i64) -> Bytes {
    [words(&[0xbbb6b4a3]), long(amount), int(0)].concat()
}

fn unique_message(saved: i64) -> Bytes {
    let gift = unique("z", 9, 0).gift();
    let action = [
        words(&[0x7e1c1187, 4 | 128]),
        gift,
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

#[test]
fn requests_that_answer_after_the_context_is_released_still_complete() {
    let gifts = [
        Saved {
            price: Some(price(50)),
            ..unique("a", 1, 30)
        },
        unique("b", 2, 20),
    ];
    let listed = || page(2, &gifts, None, None);
    let open = json!(["open", 1000, null, 63, "date", 36]);
    let out = run(
        json!({
            (LIST): [listed(), listed(), listed()],
            (WITHDRAW): [held(yes())],
            (FORM): [form()],
            (SEND): [held(paid())],
            (UPGRADE): [held(updates(vec![unique_message(90)]))]
        }),
        json!([
            ["token", [1]],
            open,
            ["wait", 2],
            ["released", "withdraw", ["slug", "a"], false],
            open,
            ["wait", 4],
            ["released", "buy", "a", 55],
            open,
            ["wait", 6],
            ["released", "upgrade", ["peer", 2]]
        ]),
    );
    assert_eq!(out["outcomes"], json!(["ok", "ok", "ok"]));
    assert_eq!(out["requests"][WITHDRAW].as_array().unwrap().len(), 1);
    assert_eq!(out["requests"][SEND].as_array().unwrap().len(), 1);
    assert_eq!(out["requests"][UPGRADE].as_array().unwrap().len(), 1);
}

#[test]
fn removing_a_gift_from_an_uncached_listing_writes_no_cache() {
    let gifts = [unique("a", 1, 30), unique("b", 2, 20)];
    let out = run(
        json!({ (LIST): [page(2, &gifts, None, None)] }),
        json!([
            ["open", 1000, null, 63, "value", 36],
            ["wait", 2],
            ["removeRefs", [["slug", "a"]]],
            ["wait", 3],
            ["cache"]
        ]),
    );
    assert_eq!(out["states"][2][3], json!(["b#2"]));
    assert_eq!(out["states"][2][4], json!(1));
    assert_eq!(out["outcomes"], json!([null]));
}

#[test]
fn deleting_a_channel_gift_lowers_the_cached_channel_count() {
    let gifts = [generic(1, 30), generic(2, 20)];
    let out = run(
        json!({
            (LIST): [page(2, &gifts, None, None)],
            (DELETE): [yes()]
        }),
        json!([
            ["seedChannel", CHANNEL, 3],
            ["open", CHANNEL, null, 63, "date", 36],
            ["wait", 2],
            ["delete", ["peer", 1]],
            ["channelCount", CHANNEL, 2]
        ]),
    );
    assert_eq!(out["outcomes"], json!([2]));
    let channel = [words(&[0x27bcbbfc]), long(77), long(5)].concat();
    let request = [words(&[0x3cdaf8aa, 0xf101aa7f]), channel, long(1)].concat();
    assert_eq!(out["requests"][DELETE], json!([request]));
}

#[test]
fn a_saved_gift_that_cannot_be_read_is_left_out_of_the_listing() {
    let readable = generic(1, 30).wire();
    let broken = [
        words(&[0x41df43fc, 2048]),
        int(20),
        words(&[0x313a9547, 0]),
        long(200),
        words(&[0x36f8c871]),
        long(2),
        long(5),
        long(4),
        long(2),
    ]
    .concat();
    let listed = [
        words(&[0x95f389b1, 0]),
        int(2),
        vector(vec![broken, readable]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat();
    let out = run(
        json!({ (LIST): [listed] }),
        json!([["open", 1000, null, 63, "date", 36], ["wait", 2]]),
    );
    assert_eq!(out["states"][1][2], json!(["g100#1"]));
    assert_eq!(out["states"][1][4], json!(2));
}
