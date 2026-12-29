use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";
const PRICE: &str = "payments.updateStarGiftPrice";
const FORM: &str = "payments.getPaymentForm";
const PIN: &str = "payments.toggleStarGiftsPinnedToTop";
const PINNED: u32 = 1 << 12;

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
fn stars(amount: i64) -> Bytes {
    [words(&[0xbbb6b4a3]), long(amount), int(0)].concat()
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
    price: Option<i64>,
    sender: Option<i64>,
    referenced: bool,
    message: Option<i32>,
}
fn unique(slug: &'static str, id: i64, date: i32) -> Saved {
    Saved {
        slug: Some(slug),
        id,
        date,
        flags: 0,
        price: None,
        sender: None,
        referenced: true,
        message: None,
    }
}
fn generic(id: i64, date: i32) -> Saved {
    Saved {
        slug: None,
        ..unique("", id, date)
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
            words(&[0xc6f3afb3, u32::from(self.price.is_some()) << 4]),
            long(self.id * 100),
            long(self.id * 100 + 1),
            text("U"),
            text(slug),
            int(1),
            vector(vec![]),
            int(1),
            int(2),
        ]
        .concat();
        if let Some(price) = self.price {
            out.extend(vector(vec![stars(price)]));
        }
        out
    }
    fn wire(&self) -> Bytes {
        let message = u32::from(self.message.is_some()) << 3;
        let flags = self.flags
            | message
            | u32::from(self.sender.is_some()) << 1
            | u32::from(self.referenced) << 11;
        let mut out = words(&[0x41df43fc, flags]);
        if let Some(sender) = self.sender {
            out.extend([words(&[0x59511722]), long(sender)].concat());
        }
        out.extend(int(self.date));
        out.extend(self.gift());
        if let Some(message) = self.message {
            out.extend(int(message));
        }
        if self.referenced {
            out.extend(long(self.id));
        }
        out
    }
}

fn page(count: i32, gifts: &[Saved], next: Option<&str>) -> Bytes {
    let mut out = [
        words(&[0x95f389b1, u32::from(next.is_some())]),
        int(count),
        vector(gifts.iter().map(Saved::wire).collect()),
    ]
    .concat();
    if let Some(next) = next {
        out.extend(text(next));
    }
    out.extend([vector(vec![]), vector(vec![])].concat());
    out
}
fn get(flags: u32, collection: Option<i32>, offset: &str) -> Bytes {
    let mut out = [
        words(&[0xd3f89908, flags, 0xdde8a54c]),
        long(1000),
        long(2000),
    ]
    .concat();
    if let Some(collection) = collection {
        out.extend(int(collection));
    }
    out.extend([text(offset), int(36)].concat());
    out
}
fn chat(id: i64) -> Bytes {
    [
        words(&[0xf101aa7f, 0xdde8a54c]),
        long(1000),
        long(2000),
        long(id),
    ]
    .concat()
}
fn price_request(slug: &str, amount: i64) -> Bytes {
    [words(&[0xedbe6ccb, 0x2085c238]), text(slug), stars(amount)].concat()
}
fn no_updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(vec![]),
        vector(vec![]),
        vector(vec![]),
        int(0),
        int(0),
    ]
    .concat()
}

fn view(
    filter: i32,
    gifts: &[&str],
    shown: &[&str],
    count: Value,
    data: Value,
    notifications: Value,
) -> Value {
    json!([filter, "date", gifts, shown, count, data, notifications])
}
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_profile_edges",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}
fn done() -> Value {
    json!([false, null])
}
fn unfinished() -> Value {
    json!([true, null])
}

#[test]
fn the_cache_restores_senders_and_insertion_lands_after_pinned_gifts() {
    let pinned = || {
        [
            Saved {
                flags: PINNED,
                sender: Some(55),
                ..generic(3, 30)
            },
            Saved {
                flags: PINNED,
                ..unique("a", 1, 20)
            },
        ]
    };
    let out = run(
        json!({ (LIST): [
            page(2, &pinned(), None),
            page(2, &pinned(), None),
            page(1, &[unique("b", 2, 15)], None)
        ]}),
        json!([
            ["open", 1000, 1, 63, "date", 36],
            ["wait", 2],
            ["open", 1000, 1, 63, "date", 36],
            ["wait", 5],
            ["stash", 0],
            ["insert", true],
            ["wait", 6],
            ["cache"],
            ["stash", 0],
            ["open", 1000, 2, 47, "date", 36],
            ["wait", 8],
            ["insert", true],
            ["wait", 9],
            ["cache"]
        ]),
    );
    let both = ["g300#3*<55", "a#1*"];
    let extended = ["g300#3*<55", "a#1*", "g300#3*<55"];
    let empty = view(63, &[], &[], json!(null), json!("loading"), json!(null));
    let listed =
        |gifts: &[&str], count: i32| view(63, gifts, gifts, json!(count), done(), json!(null));
    let cached = view(63, &both, &both, json!(2), json!("loading"), json!(null));
    assert_eq!(
        out["states"],
        json!([
            empty,
            listed(&both, 2),
            empty,
            cached,
            listed(&both, 2),
            listed(&extended, 2),
            view(47, &[], &[], json!(null), unfinished(), json!(null)),
            view(47, &[], &["b#2"], json!(1), done(), json!(null)),
            view(47, &["g300#3*<55"], &["b#2"], json!(1), done(), json!(null))
        ])
    );
    let rewritten = ["g300#3*", "a#1*", "g300#3*<55"];
    assert_eq!(
        out["outcomes"],
        json!([[3, null, rewritten], [1, null, ["g300#3*<55"]]])
    );
    assert_eq!(
        out["requests"][LIST],
        json!([
            get(64, Some(1), ""),
            get(64, Some(1), ""),
            get(66, Some(2), "")
        ])
    );
}

#[test]
fn pinning_drops_unreferenced_gifts_to_the_date_order_and_edits_match_by_gift() {
    let all = [
        Saved {
            referenced: false,
            ..unique("n", 2, 30)
        },
        generic(3, 20),
        unique("a", 1, 10),
    ];
    let out = run(
        json!({
            (LIST): [page(3, &all, None)],
            (PIN): [json!({ "held": words(&[0x997275b5]) })],
            (PRICE): [no_updates()]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["pinned", [["peer", 1]]],
            ["requests", PIN, 1],
            ["price", ["slug", "zz"], [7, 0], 300],
            ["local", 1, ["slug", "zz"], [9, 0], false],
            ["remove", 2],
            ["wait", 6]
        ]),
    );
    let listed =
        |gifts: &[&str], count: i32| view(63, gifts, gifts, json!(count), done(), json!(null));
    assert_eq!(
        out["states"],
        json!([
            view(63, &[], &[], json!(null), json!("loading"), json!(null)),
            listed(&["n#-", "g300#3", "a#1"], 3),
            listed(&["a#1*", "n#-", "g300#3"], 3),
            listed(&["a#1*", "n#-", "g300#3"], 3),
            listed(&["a#1*", "n#-$9/0", "g300#3"], 3),
            listed(&["a#1*", "n#-$9/0"], 2)
        ])
    );
    assert_eq!(out["outcomes"], json!(["ok"]));
    let pinned = [
        words(&[0x1513e7b0, 0xdde8a54c]),
        long(1000),
        long(2000),
        vector(vec![chat(1)]),
    ]
    .concat();
    assert_eq!(out["requests"][PIN], json!([pinned]));
    assert_eq!(out["requests"][PRICE], json!([price_request("zz", 7)]));
}

#[test]
fn filtered_pages_append_and_price_and_buy_search_the_filtered_list() {
    let unreferenced = Saved {
        referenced: false,
        message: Some(8),
        ..generic(3, 30)
    };
    let priced = |slug, id, date| Saved {
        price: Some(7),
        ..unique(slug, id, date)
    };
    let form = [
        words(&[0xb425cfe1]),
        long(601),
        words(&[0x049ee584, 0]),
        text("XTR"),
        vector(vec![[words(&[0xcb296bf8]), text("p"), long(25)].concat()]),
    ]
    .concat();
    let out = run(
        json!({
            (LIST): [
                page(3, &[unreferenced, priced("a", 1, 20)], Some("o1")),
                page(3, &[priced("b", 2, 10)], None)
            ],
            (PRICE): [no_updates()],
            (FORM): [form]
        }),
        json!([
            ["open", 1000, null, 47, "date", 36],
            ["wait", 2],
            ["more"],
            ["wait", 4],
            ["price", ["slug", "zz"], [9, 0], 300],
            ["buy", "b", 55, null]
        ]),
    );
    let first = ["g300#-", "a#1$7/0"];
    let all = ["g300#-", "a#1$7/0", "b#2$7/0"];
    let shown = |gifts: &[&str], data: Value| view(47, &[], gifts, json!(3), data, json!(null));
    assert_eq!(
        out["states"],
        json!([
            view(47, &[], &[], json!(null), unfinished(), json!(null)),
            shown(&first, json!([true, "o1"])),
            shown(&first, json!("loading")),
            shown(&all, done()),
            shown(&all, done())
        ])
    );
    assert_eq!(out["outcomes"], json!(["ok", "priceChanged 25 0"]));
    assert_eq!(
        out["requests"][LIST],
        json!([get(2, None, ""), get(2, None, "o1")])
    );
    assert_eq!(out["requests"][PRICE], json!([price_request("zz", 9)]));
}

#[test]
fn a_confirmed_edit_during_a_filtered_load_is_applied_to_the_response() {
    let all = || [unique("a", 1, 30), unique("b", 2, 15)];
    let out = run(
        json!({ (LIST): [
            page(2, &all(), None),
            json!({ "held": page(2, &all(), None) })
        ]}),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["filter", 47],
            ["wait", 4],
            ["local", 0, ["peer", 1], [9, 0], true],
            ["wait", 5],
            ["release"],
            ["wait", 6],
            ["cache"]
        ]),
    );
    let before = ["a#1", "b#2"];
    let after = ["a#1$9/0", "b#2"];
    let listed =
        |filter: i32, gifts: &[&str]| view(filter, gifts, gifts, json!(2), done(), json!(null));
    assert_eq!(
        out["states"],
        json!([
            view(63, &[], &[], json!(null), json!("loading"), json!(null)),
            listed(63, &before),
            listed(47, &before),
            listed(47, &before),
            listed(47, &after),
            listed(47, &after)
        ])
    );
    assert_eq!(out["outcomes"], json!([[2, null, after]]));
    assert_eq!(
        out["requests"][LIST],
        json!([get(0, None, ""), get(2, None, "")])
    );
}

#[test]
fn an_upgrade_without_a_gift_message_fails_and_an_upgraded_gift_is_fetched_by_message() {
    const UPGRADE: &str = "payments.upgradeStarGift";
    const SAVED: &str = "payments.getSavedStarGift";
    let new_message =
        |message: Vec<Bytes>| [words(&[0x1f2b0afd]), message.concat(), int(0), int(0)].concat();
    let unrelated = [
        words(&[0x74ae4240]),
        vector(vec![
            [words(&[0xa20db0e5]), vector(vec![int(1)]), int(0), int(0)].concat(),
            new_message(vec![words(&[0x90a6ca84, 0]), int(11)]),
            new_message(vec![
                words(&[0x7a800e0a, 2]),
                int(12),
                words(&[0x59511722]),
                long(55),
                int(1234),
                words(&[0xf3f25f76]),
            ]),
        ]),
        vector(vec![]),
        vector(vec![]),
        int(0),
        int(0),
    ]
    .concat();
    let out = run(
        json!({
            (LIST): [page(1, &[generic(3, 30)], None)],
            (UPGRADE): [unrelated, "STARGIFT_ALREADY_UPGRADED"],
            (SAVED): [page(1, &[unique("a", 1, 20)], None)]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["upgrade", null, ["msg", 4], false],
            ["upgrade", null, ["msg", 4], true]
        ]),
    );
    assert_eq!(out["outcomes"], json!(["generic", "a#1 ok"]));
    let message = [words(&[0x69279795]), int(4)].concat();
    let upgrade = |flags: u32| [words(&[0xaed6e4f5, flags]), message.clone()].concat();
    assert_eq!(out["requests"][UPGRADE], json!([upgrade(0), upgrade(1)]));
    let fetch = [words(&[0xb455a106]), vector(vec![message.clone()])].concat();
    assert_eq!(out["requests"][SAVED], json!([fetch]));
}
