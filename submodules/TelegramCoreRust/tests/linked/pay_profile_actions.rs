use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";
const SAVED: &str = "payments.getSavedStarGift";
const CONVERT: &str = "payments.convertStarGift";
const DELETE: &str = "payments.deleteStarGift";
const TRANSFER: &str = "payments.transferStarGift";
const TOGGLE: &str = "payments.toggleChatStarGiftNotifications";
const PRICE: &str = "payments.updateStarGiftPrice";
const UPGRADE: &str = "payments.upgradeStarGift";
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
fn get(flags: u32, collection: Option<i32>, offset: &str, limit: i32) -> Bytes {
    let mut out = [
        words(&[0xd3f89908, flags, 0xdde8a54c]),
        long(1000),
        long(2000),
    ]
    .concat();
    if let Some(collection) = collection {
        out.extend(int(collection));
    }
    out.extend([text(offset), int(limit)].concat());
    out
}

fn state(
    filter: i32,
    sorting: &str,
    gifts: &[&str],
    shown: &[&str],
    count: Value,
    data: Value,
    notifications: Value,
) -> Value {
    json!([filter, sorting, gifts, shown, count, data, notifications])
}
fn loading() -> Value {
    json!("loading")
}
fn ready(more: bool, next: Option<&str>) -> Value {
    json!([more, next])
}
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_profile_actions",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

fn yes() -> Bytes {
    words(&[0x997275b5])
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
fn slug(name: &str) -> Bytes {
    [words(&[0x2085c238]), text(name)].concat()
}
fn friend() -> Bytes {
    [words(&[0xdde8a54c]), long(55), long(1055)].concat()
}
fn call(method: u32, argument: Bytes) -> Bytes {
    [words(&[method]), argument].concat()
}
fn transfer(id: i64) -> Bytes {
    [words(&[0x7f18176a]), chat(id), friend()].concat()
}
fn peer(id: i64) -> Value {
    json!(["peer", id])
}
fn no_updates() -> Bytes {
    updates(vec![])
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
fn paid(items: Vec<Bytes>) -> Bytes {
    [words(&[0x4e5f810d]), updates(items)].concat()
}
fn form(id: i64) -> Bytes {
    [
        words(&[0xb425cfe1]),
        long(id),
        words(&[0x049ee584, 0]),
        text("XTR"),
        vector(vec![[words(&[0xcb296bf8]), text("p"), long(25)].concat()]),
    ]
    .concat()
}
fn form_request(invoice: Bytes) -> Bytes {
    [words(&[0x37148dbb, 0]), invoice].concat()
}
fn send_request(id: i64, invoice: Bytes) -> Bytes {
    [words(&[0x7998c914]), long(id), invoice].concat()
}
fn stars_price(amount: i64) -> Bytes {
    [words(&[0xbbb6b4a3]), long(amount), int(0)].concat()
}
fn ton_price(amount: i64) -> Bytes {
    [words(&[0x74aee3e0]), long(amount)].concat()
}
fn listed(codes: &[&str], count: i32, notifications: bool) -> Value {
    state(
        63,
        "date",
        codes,
        codes,
        json!(count),
        ready(false, None),
        json!(notifications),
    )
}
fn start() -> Value {
    state(63, "date", &[], &[], Value::Null, loading(), Value::Null)
}

#[test]
fn actions_remove_gifts_optimistically_and_apply_prices() {
    let gifts = [
        Saved {
            price: Some(stars_price(50)),
            original: true,
            ..unique("a", 1, 70)
        },
        generic(2, 60),
        Saved {
            price: Some(ton_price(9)),
            ..unique("b", 3, 50)
        },
        unique("c", 4, 40),
        unique("d", 5, 30),
        unique("e", 6, 20),
        unique("f", 7, 10),
    ];
    let out = run(
        json!({
            (LIST): [page(7, &gifts, None, Some(false))],
            (CONVERT): [yes()],
            (DELETE): [yes()],
            (TRANSFER): [no_updates(), "USER_DISALLOWED_STARGIFTS", no_updates(), "TRANSFER_FIXTURE"],
            (TOGGLE): [yes()],
            (PRICE): [no_updates(), "PRICE_FIXTURE", no_updates(), no_updates()],
            (FORM): ["NO_PAYMENT_NEEDED", form(601), form(602), form(604), form(603), "USER_DISALLOWED_STARGIFTS", "FORM_FIXTURE"],
            (SEND): [paid(vec![]), paid(vec![]), "SEND_FIXTURE"]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["convert", peer(2)],
            ["requests", CONVERT, 1],
            ["delete", peer(4)],
            ["requests", DELETE, 1],
            ["transfer", true, peer(5), 55],
            ["transfer", true, peer(6), 55],
            ["transfer", false, peer(7), 55],
            ["toggle", true],
            ["requests", TOGGLE, 1],
            ["price", peer(1), [70, 1], null],
            ["price", peer(1), [71, 0], null],
            ["price", peer(1), null, null],
            ["price", ["slug", "zz"], [8, 0], 300],
            ["drop", peer(1)],
            ["local", 0, peer(1), [5, 0], false],
            ["cache"],
            ["local", 0, peer(1), [6, 0], true],
            ["cache"],
            ["buy", "b", 55, null],
            ["buy", "b", 55, [25, 0]],
            ["wait", 15],
            ["transfer", false, peer(1), 55],
            ["transfer", false, peer(99), 55],
            ["transfer", false, peer(98), 55],
            ["transfer", true, peer(97), 55]
        ]),
    );
    let all = ["a#1$50/0i", "g200#2", "b#3$9/1", "c#4", "d#5", "e#6", "f#7"];
    let ab = ["a#1$70/1ti", "b#3$9/1"];
    let states = json!([
        start(),
        listed(&all, 7, false),
        listed(
            &["a#1$50/0i", "b#3$9/1", "c#4", "d#5", "e#6", "f#7"],
            6,
            false
        ),
        listed(&["a#1$50/0i", "b#3$9/1", "d#5", "e#6", "f#7"], 5, false),
        listed(&["a#1$50/0i", "b#3$9/1", "e#6", "f#7"], 4, false),
        listed(&["a#1$50/0i", "b#3$9/1", "f#7"], 3, false),
        listed(&["a#1$50/0i", "b#3$9/1"], 2, false),
        listed(&["a#1$50/0i", "b#3$9/1"], 2, true),
        listed(&ab, 2, true),
        listed(&["a#1i", "b#3$9/1"], 2, true),
        listed(&["a#1i", "b#3$8/0"], 2, true),
        listed(&["a#1", "b#3$8/0"], 2, true),
        listed(&["a#1$5/0", "b#3$8/0"], 2, true),
        listed(&["a#1$6/0", "b#3$8/0"], 2, true)
    ]);
    let actual = out["states"].as_array().unwrap();
    assert_eq!(actual[..14], states.as_array().unwrap()[..]);
    assert_eq!(
        actual[14..],
        [
            listed(&["a#1$6/0"], 1, true),
            listed(&[], 0, true),
            listed(&[], 0, true),
            listed(&[], 0, true),
            listed(&[], 0, true)
        ]
    );
    assert_eq!(
        out["outcomes"],
        json!([
            "ok",
            "disallowedStarGift",
            "ok",
            "ok",
            "generic",
            "ok",
            "ok",
            "ok",
            [7, false, all],
            [
                7,
                false,
                ["a#1$6/0", "g200#2", "b#3$9/1", "c#4", "d#5", "e#6", "f#7"]
            ],
            "priceChanged 25 0",
            "ok",
            "generic",
            "disallowedStarGift",
            "generic",
            "generic"
        ])
    );
    let price = |gift: Bytes, amount: Bytes| [words(&[0xedbe6ccb]), gift, amount].concat();
    let moved = |id: i64| [words(&[0x4a5f5bd9]), chat(id), friend()].concat();
    let drop = [words(&[0x0923d8d1]), chat(1)].concat();
    let resale = [words(&[0xe9b0c658, 0]), text("b"), friend()].concat();
    assert_eq!(
        out["requests"],
        json!({
            (LIST): [get(0, None, "", 36)],
            (CONVERT): [call(0x74bf076b, chat(2))],
            (DELETE): [call(0x3cdaf8aa, chat(4))],
            (TRANSFER): [transfer(5), transfer(6), transfer(7), transfer(97)],
            (TOGGLE): [call(0x60eaefa1, [words(&[1, 0xdde8a54c]), long(1000), long(2000)].concat())],
            (PRICE): [
                price(chat(1), ton_price(70)),
                price(chat(1), stars_price(71)),
                price(chat(1), stars_price(0)),
                price(slug("zz"), stars_price(8))
            ],
            (FORM): [
                form_request(moved(7)),
                form_request(drop.clone()),
                form_request(resale.clone()),
                form_request(resale.clone()),
                form_request(moved(1)),
                form_request(moved(99)),
                form_request(moved(98))
            ],
            (SEND): [send_request(601, drop), send_request(604, resale), send_request(603, moved(1))]
        })
    );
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
fn upgrades_replace_the_gift_and_recover_an_already_upgraded_one() {
    let gifts = [
        generic(2, 60),
        generic(3, 50),
        generic(4, 40),
        generic(5, 30),
    ];
    let found = |gifts: &[Saved]| page(gifts.len() as i32, gifts, None, None);
    let out = run(
        json!({
            (LIST): [page(4, &gifts, None, None)],
            (UPGRADE): [
                updates(vec![unique_message(90)]),
                "STARGIFT_ALREADY_UPGRADED",
                "UPGRADE_FIXTURE",
                "STARGIFT_ALREADY_UPGRADED",
                "STARGIFT_ALREADY_UPGRADED",
                no_updates()
            ],
            (SAVED): [
                found(&[generic(3, 1), unique("y", 3, 45)]),
                "SAVED_FIXTURE",
                found(&[generic(5, 1)]),
                "SAVED_FIXTURE"
            ],
            (SEND): [paid(vec![unique_message(91)]), paid(vec![]), "STARGIFT_ALREADY_UPGRADED", "SEND_FIXTURE"]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["upgrade", null, peer(2), true],
            ["upgrade", null, peer(3), false],
            ["upgrade", null, peer(4), false],
            ["upgrade", null, peer(4), false],
            ["upgrade", null, peer(5), false],
            ["upgrade", null, peer(5), false],
            ["upgrade", 701, peer(4), true],
            ["upgrade", 702, peer(5), false],
            ["upgrade", 703, peer(5), false],
            ["upgrade", 704, peer(5), false],
            ["cache"]
        ]),
    );
    let shown = |codes: &[&str]| {
        state(
            63,
            "date",
            codes,
            codes,
            json!(4),
            ready(false, None),
            Value::Null,
        )
    };
    assert_eq!(
        out["states"],
        json!([
            start(),
            shown(&["g200#2", "g300#3", "g400#4", "g500#5"]),
            shown(&["z#90", "g300#3", "g400#4", "g500#5"]),
            shown(&["z#90", "y#3", "g400#4", "g500#5"]),
            shown(&["z#90", "y#3", "z#91", "g500#5"])
        ])
    );
    assert_eq!(
        out["outcomes"],
        json!([
            "z#90 ok",
            "y#3 ok",
            "generic",
            "alreadyUpgraded",
            "alreadyUpgraded",
            "generic",
            "z#91 ok",
            "generic",
            "alreadyUpgraded",
            "generic",
            [4, null, ["g200#2", "g300#3", "g400#4", "g500#5"]]
        ])
    );
    let upgrade = |flags: u32, id: i64| [words(&[0xaed6e4f5, flags]), chat(id)].concat();
    let looked = |id: i64| [words(&[0xb455a106]), vector(vec![chat(id)])].concat();
    let invoice = |flags: u32, id: i64| [words(&[0x4d818d5d, flags]), chat(id)].concat();
    assert_eq!(
        out["requests"],
        json!({
            (LIST): [get(0, None, "", 36)],
            (UPGRADE): [upgrade(1, 2), upgrade(0, 3), upgrade(0, 4), upgrade(0, 4), upgrade(0, 5), upgrade(0, 5)],
            (SAVED): [looked(3), looked(4), looked(5), looked(5)],
            (SEND): [
                send_request(701, invoice(1, 4)),
                send_request(702, invoice(0, 5)),
                send_request(703, invoice(0, 5)),
                send_request(704, invoice(0, 5))
            ]
        })
    );
}
