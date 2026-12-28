use serde_json::{json, Value};

type Bytes = Vec<u8>;
const ONE: &str = "payments.getResaleStarGifts";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";
const PRICE: &str = "payments.updateStarGiftPrice";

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

fn ids(filters: &[(&str, i64)]) -> Bytes {
    vector(
        filters
            .iter()
            .map(|(kind, id)| match *kind {
                "model" => [words(&[0x48aaae3c]), long(*id)].concat(),
                "pattern" => [words(&[0x4a162433]), long(*id)].concat(),
                _ => [words(&[0x1f01c757]), int(*id as i32)].concat(),
            })
            .collect(),
    )
}
fn one(flags: u32, hash: i64, gift: i64, filters: &[(&str, i64)], offset: &str) -> Bytes {
    let mut out = [words(&[0x7a5fa236, flags]), long(hash), long(gift)].concat();
    if flags & 8 != 0 {
        out.extend(ids(filters));
    }
    out.extend([text(offset), int(36)].concat());
    out
}
fn invoice(flags: u32, slug: &str, message: Option<&str>) -> Bytes {
    let mut out = [
        words(&[0xe9b0c658, flags]),
        text(slug),
        words(&[0xdde8a54c]),
        long(55),
        long(1055),
    ]
    .concat();
    if let Some(message) = message {
        out.extend([words(&[0x751f3146]), text(message), vector(vec![])].concat());
    }
    out
}
fn form(id: i64, currency: &str, amount: i64) -> Bytes {
    [
        words(&[0xb425cfe1]),
        long(id),
        words(&[0x049ee584, 0]),
        text(currency),
        vector(vec![
            [words(&[0xcb296bf8]), text("p"), long(amount)].concat()
        ]),
    ]
    .concat()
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
fn paid() -> Bytes {
    [words(&[0x4e5f810d]), no_updates()].concat()
}

fn priced(slug: &str, prices: &[(i64, i64)], ton_only: bool) -> Value {
    let prices: Vec<Value> = prices.iter().map(|(a, c)| json!([a, 0, c])).collect();
    json!([slug, prices, ton_only])
}
fn stars(slug: &str, amount: i64) -> Value {
    priced(slug, &[(amount, 0)], false)
}
fn ton(slug: &str, amount: i64) -> Value {
    priced(slug, &[(amount, 1)], false)
}

#[derive(Clone)]
struct State {
    sorting: &'static str,
    filters: Value,
    currency: i32,
    gifts: Vec<Value>,
    attributes: bool,
    counts: bool,
    count: Value,
    unlisted: Value,
    data: Value,
    ids: Value,
    query: Value,
}
impl State {
    fn new(sorting: &'static str, currency: i32) -> State {
        State {
            sorting,
            filters: json!([]),
            currency,
            gifts: vec![],
            attributes: false,
            counts: false,
            count: Value::Null,
            unlisted: Value::Null,
            data: json!("loading"),
            ids: json!([]),
            query: Value::Null,
        }
    }
    fn json(&self) -> Value {
        let attributes = if self.attributes {
            json!([["model", "M"], ["pattern", "P"], ["backdrop", "B"]])
        } else {
            json!([])
        };
        let counts = if self.counts {
            json!([["backdrop", 3, 7], ["model", 1, 5], ["pattern", 2, 6]])
        } else {
            json!([])
        };
        json!([
            self.sorting,
            self.filters,
            self.currency,
            self.gifts,
            attributes,
            counts,
            self.count,
            self.unlisted,
            self.data,
            self.ids,
            self.query,
            self.currency == 32
        ])
    }
    fn loading(&mut self) -> Value {
        self.data = json!("loading");
        self.json()
    }
    fn ready(&mut self, more: bool, next: Option<&str>) -> Value {
        self.data = json!([more, next]);
        self.json()
    }
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_resale",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}
fn open(source: Value, crafting: bool, sorting: &str, currency: i32) -> Value {
    json!(["open", source, crafting, sorting, currency, false, false])
}

#[test]
fn a_collection_pages_filters_own_lots_and_updates_listings() {
    let own = |slug| Lot {
        stars: Some(1),
        ..lot(slug)
    };
    let a = Lot {
        stars: Some(100),
        owner: Some(55),
        ..lot("a")
    };
    let b = Lot {
        ton: Some(20),
        onchain: true,
        fixed: true,
        ..lot("b")
    };
    let first = Page {
        next: Some("p2"),
        hash: Some(77),
        unlisted: Some(3),
        ..page(
            10,
            &[
                Lot {
                    mine: true,
                    ..own("m")
                },
                Lot {
                    owner: Some(1000),
                    ..own("o")
                },
                Lot {
                    host: Some(1000),
                    ..own("h")
                },
                a.clone(),
                Lot {
                    stars: Some(0),
                    ..lot("z")
                },
                lot("n"),
                b,
                Lot {
                    stars: Some(5),
                    onchain: true,
                    ..lot("c")
                },
            ],
        )
    };
    let mut first_wire = first;
    first_wire.gifts.push(catalog_gift());
    let empty = Page {
        next: Some("p3"),
        unlisted: Some(4),
        ..page(10, &[lot("x")])
    };
    let last = Page {
        next: Some("p2"),
        ..page(
            10,
            &[Lot {
                stars: Some(7),
                ..lot("d")
            }],
        )
    };
    let again = page(
        2,
        &[
            a,
            Lot {
                stars: Some(8),
                ..lot("e")
            },
        ],
    );
    let out = run(
        json!({
            (ONE): [first_wire.wire(), empty.wire(), last.wire(), again.wire()],
            (FORM): [form(501, "XTR", 9), form(502, "TON", 30), form(503, "XTR", 100)],
            (SEND): [paid()],
            (PRICE): [no_updates(), "STARGIFT_RESELL_TOO_EARLY_77", "STARGIFT_RESELL_TOO_EARLY_x", "PRICE_FIXTURE", no_updates()]
        }),
        json!([
            ["open", 7, false, "value", 0, false, true],
            ["wait", 2],
            ["more"],
            ["wait", 4],
            ["more"],
            ["buy", "b", 55, null, true, null],
            ["buy", "d", 55, [8, 0], true, null],
            ["buy", "d", 55, [29, 1], false, "hi"],
            ["buy", "a", 55, null, true, null],
            ["wait", 5],
            ["resell", "d", [5, 1]],
            ["wait", 6],
            ["resell", "d", [6, 0]],
            ["resell", "d", [6, 0]],
            ["resell", "d", null],
            ["resell", "d", null],
            ["wait", 7],
            ["remove", "b"],
            ["wait", 8],
            ["reload"],
            ["wait", 9],
            ["current"]
        ]),
    );
    let mut state = State::new("value", 0);
    let mut states = vec![state.loading()];
    state.attributes = true;
    state.counts = true;
    state.gifts = vec![stars("a", 100), ton("b", 20)];
    state.count = json!(10);
    state.unlisted = json!(3);
    states.push(state.ready(true, Some("p2")));
    states.push(state.loading());
    state.gifts.push(stars("d", 7));
    state.unlisted = json!(4);
    states.push(state.ready(false, Some("p2")));
    state.gifts.remove(0);
    state.count = json!(9);
    states.push(state.json());
    state.gifts[1] = priced("d", &[(5, 1)], true);
    states.push(state.json());
    state.gifts.remove(1);
    states.push(state.json());
    state.gifts = vec![];
    state.count = json!(8);
    states.push(state.json());
    state.gifts = vec![stars("e", 8)];
    state.count = json!(2);
    state.unlisted = Value::Null;
    states.push(state.ready(false, None));
    assert_eq!(out["states"], json!(states));
    assert_eq!(
        out["outcomes"],
        json!([
            "generic",
            "priceChanged(TelegramCore.CurrencyAmount(amount: 9, currency: TelegramCore.CurrencyAmount.Currency.stars))",
            "priceChanged(TelegramCore.CurrencyAmount(amount: 30, currency: TelegramCore.CurrencyAmount.Currency.ton))",
            "ok",
            "ok",
            "starGiftResellTooEarly(77)",
            "generic",
            "generic",
            "ok",
            [stars("e", 8)]
        ])
    );
    let price = |amount: Bytes| [words(&[0xedbe6ccb, 0x2085c238]), text("d"), amount].concat();
    let asked = |invoice: Bytes| [words(&[0x37148dbb, 0]), invoice].concat();
    let sent = [words(&[0x7998c914]), long(503), invoice(0, "a", None)].concat();
    let stars_price = |n: i64| [words(&[0xbbb6b4a3]), long(n), int(0)].concat();
    assert_eq!(
        out["requests"],
        json!({
            (ONE): [one(3, 0, 7, &[], ""), one(3, 77, 7, &[], "p2"), one(3, 77, 7, &[], "p3"), one(3, 77, 7, &[], "")],
            (FORM): [
                asked(invoice(0, "d", None)),
                asked(invoice(1 | 2 | 4, "d", Some("hi"))),
                asked(invoice(0, "a", None))
            ],
            (SEND): [sent],
            (PRICE): [
                price([words(&[0x74aee3e0]), long(5)].concat()),
                price(stars_price(6)),
                price(stars_price(6)),
                price(stars_price(0)),
                price(stars_price(0))
            ]
        })
    );
}

#[test]
fn currency_sorting_and_attribute_filters_restart_the_list() {
    let lots = [
        Lot {
            stars: Some(10),
            ..lot("s")
        },
        Lot {
            ton: Some(11),
            ..lot("t")
        },
        Lot {
            ton: Some(12),
            onchain: true,
            fixed: true,
            ..lot("f")
        },
        Lot {
            ton: Some(13),
            onchain: true,
            ..lot("g")
        },
    ];
    let full = |hash| Page {
        hash,
        ..page(4, &lots)
    };
    let out = run(
        json!({(ONE): [
            full(Some(5)).wire(), full(None).wire(), full(None).wire(), full(Some(6)).wire(), full(None).wire(), "RESALE_FIXTURE"
        ]}),
        json!([
            open(json!(7), false, "date", 1024),
            ["wait", 2],
            ["currency", 128],
            ["currency", 128],
            ["wait", 4],
            ["currency", 32],
            ["wait", 6],
            ["sorting", "number"],
            ["sorting", "number"],
            ["wait", 9],
            [
                "attributes",
                [["model", 1], ["pattern", 2], ["backdrop", 3]]
            ],
            [
                "attributes",
                [["model", 1], ["pattern", 2], ["backdrop", 3]]
            ],
            ["wait", 12],
            ["sorting", "value"],
            ["wait", 15]
        ]),
    );
    let all = vec![stars("s", 10), ton("t", 11), ton("f", 12), ton("g", 13)];
    let mut state = State::new("date", 0);
    let mut states = vec![state.loading()];
    state.gifts = all.clone();
    state.count = json!(4);
    state.attributes = true;
    state.counts = true;
    states.push(state.ready(false, None));
    state.currency = 128;
    state.gifts = vec![];
    state.count = Value::Null;
    state.counts = false;
    states.push(state.loading());
    state.gifts = vec![ton("f", 12), ton("g", 13)];
    state.count = json!(4);
    states.push(state.ready(false, None));
    state.currency = 32;
    state.gifts = vec![];
    state.count = Value::Null;
    states.push(state.loading());
    state.gifts = vec![stars("s", 10), ton("t", 11)];
    state.count = json!(4);
    states.push(state.ready(false, None));
    state.sorting = "number";
    states.push(state.ready(true, None));
    states.push(state.loading());
    state.counts = true;
    states.push(state.ready(false, None));
    state.filters = json!([["model", 1], ["pattern", 2], ["backdrop", 3]]);
    states.push(state.ready(true, None));
    states.push(state.loading());
    states.push(state.ready(false, None));
    state.sorting = "value";
    states.push(state.ready(true, None));
    states.push(state.loading());
    state.gifts = vec![];
    state.count = json!(0);
    states.push(state.ready(false, None));
    assert_eq!(out["states"], json!(states));
    let filters = [("model", 1), ("pattern", 2), ("backdrop", 3)];
    assert_eq!(
        out["requests"],
        json!({(ONE): [
            one(1, 0, 7, &[], ""),
            one(1 | 128, 0, 7, &[], ""),
            one(1 | 32, 0, 7, &[], ""),
            one(1 | 4 | 32, 0, 7, &[], ""),
            one(1 | 4 | 8 | 32, 6, 7, &filters, ""),
            one(1 | 2 | 8 | 32, 6, 7, &filters, "")
        ]})
    );
}
