use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";
const SAVE: &str = "payments.saveStarGift";
const PIN: &str = "payments.toggleStarGiftsPinnedToTop";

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
}
fn unique(slug: &'static str, id: i64, date: i32) -> Saved {
    Saved {
        slug: Some(slug),
        id,
        date,
        flags: 0,
        price: None,
    }
}
fn generic(id: i64, date: i32) -> Saved {
    Saved {
        slug: None,
        id,
        date,
        flags: 0,
        price: None,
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
            vector(vec![]),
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
        "linked-pay_profile_pins",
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
fn save(unsave: u32, id: i64) -> Bytes {
    [words(&[0x2a2a697c, unsave]), chat(id)].concat()
}
fn pinned(ids: &[i64]) -> Bytes {
    [
        words(&[0x1513e7b0, 0xdde8a54c]),
        long(1000),
        long(2000),
        vector(ids.iter().map(|id| chat(*id)).collect()),
    ]
    .concat()
}
fn peer(id: i64) -> Value {
    json!(["peer", id])
}
fn lineup(order: &[&str], pins: &[i64], hidden: &[i64]) -> Vec<Saved> {
    order
        .iter()
        .map(|slug| {
            let (slug, id, date) = match *slug {
                "a" => ("a", 1, 30),
                "b" => ("b", 2, 50),
                "c" => ("c", 3, 40),
                "d" => ("d", 4, 20),
                "e" => ("e", 5, 60),
                _ => ("f", 6, 5),
            };
            let mut gift = unique(slug, id, date);
            if pins.contains(&id) {
                gift.flags |= 4096;
            }
            if hidden.contains(&id) {
                gift.flags |= 32;
            }
            gift
        })
        .collect()
}
fn listed(codes: &[&str]) -> Value {
    state(
        63,
        "date",
        codes,
        codes,
        json!(5),
        ready(false, None),
        Value::Null,
    )
}

#[test]
fn pinning_reorders_by_date_saves_hidden_gifts_and_reloads() {
    let order = ["a", "b", "c", "d", "e"];
    let out = run(
        json!({
            (LIST): [
                page(5, &lineup(&order, &[1], &[3]), None, None),
                page(5, &lineup(&["c", "a", "e", "b", "d"], &[3, 1], &[]), None, None),
                page(5, &lineup(&["c", "e", "b", "a", "f"], &[3], &[6]), None, None),
                page(5, &lineup(&["f", "e", "c", "b", "a"], &[6, 5], &[2]), None, None)
            ],
            (SAVE): [yes(), yes()],
            (PIN): [yes(), "PIN_FIXTURE", yes()]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["pin", peer(3), true],
            ["wait", 4],
            ["pin", peer(1), false],
            ["wait", 6],
            ["pinned", [peer(6), peer(5), peer(99)]],
            ["wait", 8]
        ]),
    );
    assert_eq!(
        out["states"],
        json!([
            state(63, "date", &[], &[], Value::Null, loading(), Value::Null),
            listed(&["a#1*", "b#2", "c#3~", "d#4", "e#5"]),
            listed(&["a#1*", "c#3*", "e#5", "b#2", "d#4"]),
            listed(&["c#3*", "a#1*", "e#5", "b#2", "d#4"]),
            listed(&["c#3*", "e#5", "b#2", "a#1", "d#4"]),
            listed(&["c#3*", "e#5", "b#2", "a#1", "f#6~"]),
            listed(&["f#6*", "e#5*", "b#2", "c#3", "a#1"]),
            listed(&["f#6*", "e#5*", "c#3", "b#2~", "a#1"])
        ])
    );
    assert_eq!(
        out["requests"],
        json!({
            (LIST): vec![get(0, None, "", 36); 4],
            (SAVE): [save(0, 3), save(0, 6)],
            (PIN): [pinned(&[1, 3]), pinned(&[3]), pinned(&[6, 5])]
        })
    );
}

#[test]
fn hiding_reordering_inserting_and_removing_rewrite_the_cache() {
    let out = run(
        json!({
            (LIST): [page(5, &lineup(&["a", "c", "b", "d", "e"], &[1, 3], &[4]), None, Some(true))],
            (SAVE): [yes(), "SAVE_FIXTURE", yes()]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["save", peer(1), false],
            ["requests", SAVE, 1],
            ["save", peer(2), false],
            ["requests", SAVE, 2],
            ["save", peer(4), true],
            ["requests", SAVE, 3],
            ["reorder", [peer(3), peer(4), peer(99), peer(2)]],
            ["cache"],
            ["stash", 1],
            ["stash", 3],
            ["insert", true],
            ["cache"],
            ["stash", 0],
            ["insert", false],
            ["removeRefs", [peer(4), ["slug", "e"], ["slug", "zz"]]],
            ["cache"]
        ]),
    );
    let on = json!(true);
    let listed = |codes: &[&str], count: i32| {
        state(
            63,
            "date",
            codes,
            codes,
            json!(count),
            ready(false, None),
            on.clone(),
        )
    };
    let reordered = ["c#3*", "d#4", "b#2~", "e#5", "a#1~"];
    let inserted = ["c#3*", "d#4", "e#5", "d#4", "b#2~", "e#5", "a#1~"];
    let top = ["c#3*", "c#3*", "d#4", "e#5", "d#4", "b#2~", "e#5", "a#1~"];
    let trimmed = ["c#3*", "c#3*", "b#2~", "a#1~"];
    assert_eq!(
        out["states"],
        json!([
            state(63, "date", &[], &[], Value::Null, loading(), Value::Null),
            listed(&["a#1*", "c#3*", "b#2", "d#4~", "e#5"], 5),
            listed(&["c#3*", "e#5", "b#2", "a#1~", "d#4~"], 5),
            listed(&["c#3*", "e#5", "b#2~", "a#1~", "d#4~"], 5),
            listed(&["c#3*", "e#5", "b#2~", "a#1~", "d#4"], 5),
            listed(&reordered, 5),
            listed(&inserted, 5),
            listed(&top, 5),
            listed(&trimmed, 4)
        ])
    );
    assert_eq!(
        out["outcomes"],
        json!([
            [5, null, reordered],
            [7, null, inserted],
            [4, null, trimmed]
        ])
    );
    assert_eq!(
        out["requests"],
        json!({
            (LIST): [get(0, None, "", 36)],
            (SAVE): [save(1, 1), save(1, 2), save(0, 4)]
        })
    );
}
