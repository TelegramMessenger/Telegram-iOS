use serde_json::{json, Value};

type Bytes = Vec<u8>;
const ONE: &str = "payments.getResaleStarGifts";
const MERGED: &str = "payments.getResaleStarGiftsMerged";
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
fn merged(
    flags: u32,
    hash: i64,
    gifts: &[i64],
    filters: &[(&str, i64)],
    query: Option<&str>,
    offset: &str,
) -> Bytes {
    let mut out = [
        words(&[0x6d2df2ad, flags]),
        long(hash),
        vector(gifts.iter().map(|x| long(*x)).collect()),
    ]
    .concat();
    if flags & 8 != 0 {
        out.extend(ids(filters));
    }
    if let Some(query) = query {
        out.extend(text(query));
    }
    out.extend([text(offset), int(36)].concat());
    out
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
        "linked-pay_resale_market",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}
fn open(source: Value, crafting: bool, sorting: &str, currency: i32) -> Value {
    json!(["open", source, crafting, sorting, currency, false, false])
}

#[test]
fn the_market_switches_methods_and_drops_unavailable_filters() {
    let listing = Lot {
        stars: Some(10),
        ..lot("s")
    };
    let answer = |hash| {
        Page {
            hash,
            ..page(1, std::slice::from_ref(&listing))
        }
        .wire()
    };
    let out = run(
        json!({
            (MERGED): [answer(Some(9)), answer(None), "MARKET_FIXTURE", answer(None)],
            (ONE): [answer(None), answer(None), answer(Some(10)), answer(None)]
        }),
        json!([
            open(json!("market"), false, "valueDescending", 32 + 64 + 128),
            ["wait", 2],
            ["gifts", [5]],
            ["wait", 5],
            ["sorting", "date"],
            ["wait", 8],
            ["query", "gold"],
            ["query", "gold"],
            ["wait", 11],
            ["query", ""],
            ["gifts", [5]],
            ["wait", 14],
            ["attributes", [["model", 1], ["model", 4], ["backdrop", 3]]],
            ["wait", 17],
            ["gifts", [5, 6]],
            ["wait", 20]
        ]),
    );
    let reset = |state: &mut State| {
        state.gifts = vec![];
        state.count = Value::Null;
        state.attributes = false;
        state.counts = false;
    };
    let answered = |state: &mut State| {
        state.gifts = vec![stars("s", 10)];
        state.count = json!(1);
    };
    let mut state = State::new("valueDescending", 96);
    let mut states = vec![state.loading()];
    answered(&mut state);
    state.attributes = true;
    state.counts = true;
    states.push(state.ready(false, None));
    state.ids = json!([5]);
    reset(&mut state);
    states.push(state.ready(true, None));
    states.push(state.loading());
    answered(&mut state);
    states.push(state.ready(false, None));
    state.sorting = "date";
    states.push(state.ready(true, None));
    states.push(state.loading());
    states.push(state.ready(false, None));
    state.query = json!("gold");
    reset(&mut state);
    states.push(state.ready(true, None));
    states.push(state.loading());
    state.count = json!(0);
    states.push(state.ready(false, None));
    state.query = Value::Null;
    reset(&mut state);
    states.push(state.ready(true, None));
    states.push(state.loading());
    answered(&mut state);
    states.push(state.ready(false, None));
    state.filters = json!([["model", 1], ["model", 4], ["backdrop", 3]]);
    states.push(state.ready(true, None));
    states.push(state.loading());
    state.filters = json!([["model", 1], ["backdrop", 3]]);
    state.attributes = true;
    state.counts = true;
    states.push(state.ready(false, None));
    state.ids = json!([5, 6]);
    state.filters = json!([["backdrop", 3]]);
    reset(&mut state);
    states.push(state.ready(true, None));
    states.push(state.loading());
    answered(&mut state);
    states.push(state.ready(false, None));
    assert_eq!(out["states"], json!(states));
    let kept = [("model", 1), ("backdrop", 3)];
    let asked = [("model", 1), ("model", 4), ("backdrop", 3)];
    assert_eq!(
        out["requests"],
        json!({
            (MERGED): [
                merged(115, 0, &[], &[], None, ""),
                merged(115, 0, &[5], &[], None, ""),
                merged(1 | 32 | 64 | 128, 0, &[5], &[], Some("gold"), ""),
                merged(1 | 8 | 32 | 64, 0, &[5, 6], &[("backdrop", 3)], None, "")
            ],
            (ONE): [
                one(1 | 32 | 64, 0, 5, &[], ""),
                one(1 | 32 | 64, 0, 5, &[], ""),
                one(1 | 8 | 32 | 64, 0, 5, &asked, ""),
                one(1 | 8 | 32 | 64, 10, 5, &kept, "")
            ]
        })
    );
}

#[test]
fn crafting_and_catalog_filters_limit_the_request_flags() {
    let fixed = Lot {
        ton: Some(12),
        onchain: true,
        fixed: true,
        ..lot("f")
    };
    let auction = Lot {
        ton: Some(13),
        onchain: true,
        ..lot("g")
    };
    let listing = Lot {
        stars: Some(10),
        ..lot("s")
    };
    let lots = [listing, fixed, auction];
    let out = run(
        json!({(ONE): [page(3, &lots).wire(), page(3, &lots).wire()], (MERGED): [page(3, &lots).wire()]}),
        json!([
            ["open", 7, true, "number", 224, false, false],
            ["wait", 2],
            ["open", 7, false, "value", 224, true, false],
            ["wait", 4],
            ["open", "market", true, "value", 224, false, false],
            ["wait", 6]
        ]),
    );
    let mut states = vec![];
    for (sorting, gifts) in [
        ("number", vec![stars("s", 10), ton("f", 12), ton("g", 13)]),
        ("value", vec![stars("s", 10), ton("f", 12)]),
        ("value", vec![stars("s", 10), ton("f", 12), ton("g", 13)]),
    ] {
        let mut state = State::new(sorting, 96);
        states.push(state.loading());
        state.gifts = gifts;
        state.count = json!(3);
        states.push(state.ready(false, None));
    }
    assert_eq!(out["states"], json!(states));
    assert_eq!(
        out["requests"],
        json!({
            (ONE): [
                one(1 | 4 | 16 | 32 | 64, 0, 7, &[], ""),
                one(1 | 2 | 32 | 64, 0, 7, &[], "")
            ],
            (MERGED): [merged(1 | 2 | 16 | 32 | 64, 0, &[], &[], None, "")]
        })
    );
}
