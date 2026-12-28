use serde_json::{json, Value};

type Bytes = Vec<u8>;
const ONE: &str = "payments.getResaleStarGifts";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";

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

#[derive(Default, Clone)]
struct Lot {
    slug: &'static str,
    stars: Option<i64>,
    ton: Option<i64>,
    onchain: bool,
    fixed: bool,
    mine: bool,
    owner: Option<i64>,
    host: Option<i64>,
}
fn lot(slug: &'static str) -> Lot {
    Lot {
        slug,
        ..Lot::default()
    }
}
impl Lot {
    fn wire(&self) -> Bytes {
        let mut prices = vec![];
        if let Some(amount) = self.stars {
            prices.push([words(&[0xbbb6b4a3]), long(amount), int(0)].concat());
        }
        if let Some(amount) = self.ton {
            prices.push([words(&[0x74aee3e0]), long(amount)].concat());
        }
        let mut flags = 0;
        if self.owner.is_some() {
            flags |= 1;
        }
        if !prices.is_empty() {
            flags |= 16;
        }
        if self.host.is_some() {
            flags |= 4096;
        }
        if self.onchain {
            flags |= 1 << 17;
        }
        if self.fixed {
            flags |= 1 << 19;
        }
        if self.mine {
            flags |= 1 << 21;
        }
        let peer = |id: i64| [words(&[0x59511722]), long(id)].concat();
        let mut out = [
            words(&[0xc6f3afb3, flags]),
            long(1),
            long(7),
            text("Lot"),
            text(self.slug),
            int(1),
        ]
        .concat();
        if let Some(id) = self.owner {
            out.extend(peer(id));
        }
        out.extend([vector(vec![]), int(1), int(2)].concat());
        if !prices.is_empty() {
            out.extend(vector(prices));
        }
        if let Some(id) = self.host {
            out.extend(peer(id));
        }
        out
    }
}
fn catalog_gift() -> Bytes {
    [
        words(&[0x313a9547, 0]),
        long(99),
        document(98),
        long(1),
        long(1),
    ]
    .concat()
}

fn attribute_page() -> [Bytes; 2] {
    let rarity = [words(&[0x36437737]), int(1)].concat();
    let attributes = vector(vec![
        [words(&[0xe0bff26c, 0, 0x59511722]), long(55), int(9)].concat(),
        [
            words(&[0x565251e2, 0]),
            text("M"),
            document(1),
            rarity.clone(),
        ]
        .concat(),
        [words(&[0x4e7085ea]), text("P"), document(2), rarity.clone()].concat(),
        [
            words(&[0x9f2504e4]),
            text("B"),
            int(3),
            int(0),
            int(0),
            int(0),
            int(0),
            rarity,
        ]
        .concat(),
    ]);
    let counter = |id: Bytes, count: i32| [words(&[0x2eb1b658]), id, int(count)].concat();
    let counters = vector(vec![
        counter([words(&[0x48aaae3c]), long(1)].concat(), 5),
        counter([words(&[0x4a162433]), long(2)].concat(), 6),
        counter([words(&[0x1f01c757]), int(3)].concat(), 7),
    ]);
    [attributes, counters]
}

struct Page {
    count: i32,
    gifts: Vec<Bytes>,
    next: Option<&'static str>,
    hash: Option<i64>,
    unlisted: Option<i32>,
}
impl Page {
    fn wire(&self) -> Bytes {
        let mut flags = 0;
        if self.next.is_some() {
            flags |= 1;
        }
        if self.hash.is_some() {
            flags |= 2 | 4;
        }
        if self.unlisted.is_some() {
            flags |= 8;
        }
        let mut out = [
            words(&[0x4f4956e5, flags]),
            int(self.count),
            vector(self.gifts.clone()),
        ]
        .concat();
        if let Some(next) = self.next {
            out.extend(text(next));
        }
        let [attributes, counters] = attribute_page();
        if let Some(hash) = self.hash {
            out.extend(attributes);
            out.extend(long(hash));
        }
        out.extend(vector(vec![]));
        if self.hash.is_some() {
            out.extend(counters);
        }
        if let Some(unlisted) = self.unlisted {
            out.extend(int(unlisted));
        }
        out.extend(vector(vec![]));
        out
    }
}
fn page(count: i32, lots: &[Lot]) -> Page {
    Page {
        count,
        gifts: lots.iter().map(Lot::wire).collect(),
        next: None,
        hash: None,
        unlisted: None,
    }
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_resale_released",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}
fn open(source: Value) -> Value {
    json!(["open", source, false, "date", 0, false, false])
}
fn slugs(state: &Value) -> Vec<&str> {
    state[3]
        .as_array()
        .unwrap()
        .iter()
        .map(|gift| gift[0].as_str().unwrap())
        .collect()
}
fn updates() -> Bytes {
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
fn paid() -> Bytes {
    [words(&[0x4e5f810d]), updates()].concat()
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

#[test]
fn removing_a_generic_gift_leaves_a_resale_listing_unchanged() {
    let priced = |slug| Lot {
        stars: Some(10),
        ..lot(slug)
    };
    let lots = [priced("a"), priced("b")];
    let out = run(
        json!({ (ONE): [page(2, &lots).wire()] }),
        json!([
            open(json!(99)),
            ["wait", 2],
            ["removeGeneric", catalog_gift()],
            ["wait", 3]
        ]),
    );
    assert_eq!(slugs(&out["states"][2]), vec!["a", "b"]);
    assert_eq!(out["states"][2][6], json!(2));
}

#[test]
fn a_purchase_that_answers_after_the_listing_is_released_still_completes() {
    let lots = [Lot {
        stars: Some(50),
        ..lot("a")
    }];
    let out = run(
        json!({
            (ONE): [page(1, &lots).wire()],
            (FORM): [form()],
            (SEND): [json!({"held": paid()})]
        }),
        json!([open(json!(99)), ["wait", 2], ["buyReleased", "a", 55]]),
    );
    assert_eq!(out["outcomes"], json!(["ok"]));
    assert_eq!(out["requests"][SEND].as_array().unwrap().len(), 1);
}

#[test]
fn an_original_details_attribute_offers_no_market_filter() {
    let lots = [Lot {
        stars: Some(10),
        ..lot("a")
    }];
    let listed = || {
        Page {
            hash: Some(9),
            ..page(1, &lots)
        }
        .wire()
    };
    let out = run(
        json!({ "payments.getResaleStarGiftsMerged": [listed(), listed(), listed()] }),
        json!([
            open(json!("market")),
            ["wait", 2],
            ["attributes", [["model", 1], ["model", 999]]],
            ["wait", 5]
        ]),
    );
    assert_eq!(
        out["states"][1][4],
        json!([
            ["originalInfo"],
            ["model", "M"],
            ["pattern", "P"],
            ["backdrop", "B"]
        ])
    );
    assert_eq!(out["states"][2][1], json!([["model", 1], ["model", 999]]));
    assert_eq!(out["states"][4][1], json!([["model", 1]]));
    assert_eq!(slugs(&out["states"][4]), vec!["a"]);
    assert_eq!(
        out["requests"]["payments.getResaleStarGiftsMerged"]
            .as_array()
            .unwrap()
            .len(),
        3
    );
}
