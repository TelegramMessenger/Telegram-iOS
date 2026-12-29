use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";
const PRICE: &str = "payments.updateStarGiftPrice";
const UPGRADE: &str = "payments.upgradeStarGift";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";
const PIN: &str = "payments.toggleStarGiftsPinnedToTop";
const SAVE: &str = "payments.saveStarGift";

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
    color: bool,
}
fn unique(slug: &'static str, id: i64, date: i32) -> Saved {
    Saved {
        slug: Some(slug),
        id,
        date,
        flags: 0,
        price: None,
        color: false,
    }
}
fn generic(id: i64, date: i32) -> Saved {
    Saved {
        slug: None,
        id,
        date,
        flags: 0,
        price: None,
        color: false,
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
        let flags = u32::from(self.price.is_some()) << 4 | u32::from(self.color) << 11;
        let mut out = [
            words(&[0xc6f3afb3, flags]),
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
        if self.color {
            out.extend(words(&[0xb9c0639a, 0]));
            out.extend([long(1), long(2), long(3), int(4), vector(vec![int(5)])].concat());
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
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-pay_profile_filtered",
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

fn colored(price: bool) -> Saved {
    Saved {
        price: price.then(|| [words(&[0xbbb6b4a3]), long(50), int(0)].concat()),
        color: true,
        ..unique("a", 1, 30)
    }
}
fn unsaved() -> Saved {
    Saved {
        flags: 32,
        ..unique("c", 4, 10)
    }
}
fn view(
    filter: i32,
    gifts: &[&str],
    shown: &[&str],
    count: Value,
    data: Value,
    notifications: Value,
) -> Value {
    state(filter, "date", gifts, shown, count, data, notifications)
}

#[test]
fn a_filtered_list_shows_cached_matches_and_edits_both_lists() {
    let all = [colored(true), generic(3, 20), unique("b", 2, 15), unsaved()];
    let matching = [colored(true), unique("b", 2, 15), unsaved()];
    let held = |value: Bytes| json!({ "held": value });
    let out = run(
        json!({
            (LIST): [
                page(4, &all, None, Some(false)),
                page(3, &matching, None, Some(false))
            ],
            (PIN): [held(yes()), held(yes()), held(yes())],
            (SAVE): [yes(), yes()],
            (PRICE): [no_updates(), no_updates()],
            (FORM): [form(601), "DROP_FIXTURE"],
            (SEND): [paid(vec![])],
            (UPGRADE): [updates(vec![unique_message(2)])]
        }),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["open", 1000, null, 56, "date", 36],
            ["wait", 5],
            ["pin", ["peer", 4], true],
            ["requests", PIN, 1],
            ["pin", ["peer", 1], true],
            ["requests", PIN, 2],
            ["pin", ["peer", 4], false],
            ["requests", PIN, 3],
            ["save", ["peer", 2], false],
            ["requests", SAVE, 2],
            ["price", ["peer", 1], null, null],
            ["price", ["slug", "zz"], [7, 1], 200],
            ["buy", "a", 55, null],
            ["wait", 12],
            ["upgrade", null, ["peer", 2], false],
            ["drop", ["peer", 4]],
            ["removeRefs", [["slug", "c"]]],
            ["remove", 0],
            ["cache"]
        ]),
    );
    let full = ["a#1$50/0", "g300#3", "b#2", "c#4~"];
    let start = ["a#1$50/0", "b#2", "c#4~"];
    let unfinished = json!([true, null]);
    let done = json!([false, null]);
    let listed = |gifts: &[&str], count: i32| {
        view(56, gifts, gifts, json!(count), done.clone(), json!(false))
    };
    assert_eq!(
        out["states"],
        json!([
            view(63, &[], &[], json!(null), json!("loading"), json!(null)),
            view(63, &full, &full, json!(4), done.clone(), json!(false)),
            view(56, &[], &[], json!(null), unfinished.clone(), json!(null)),
            view(56, &start, &start, json!(4), unfinished, json!(false)),
            listed(&start, 3),
            listed(&["c#4*", "a#1$50/0", "b#2"], 3),
            listed(&["c#4*", "a#1*$50/0", "b#2"], 3),
            listed(&["a#1*$50/0", "b#2", "c#4"], 3),
            listed(&["a#1*$50/0", "b#2~", "c#4"], 3),
            listed(&["a#1*", "b#2~", "c#4"], 3),
            listed(&["a#1*", "b#2~$7/1t", "c#4"], 3),
            listed(&["b#2~$7/1t", "c#4"], 3),
            listed(&["z#2", "c#4"], 3),
            listed(&["z#2", "c#4"], 3),
            listed(&["z#2"], 2),
            listed(&[], 2)
        ])
    );
    assert_eq!(
        out["outcomes"],
        json!([
            "ok",
            "ok",
            "ok",
            "z#2 ok",
            "generic",
            [3, null, ["a#1$50/0", "g300#3", "b#2"]]
        ])
    );
    let pinned = |ids: &[i64]| {
        [
            words(&[0x1513e7b0, 0xdde8a54c]),
            long(1000),
            long(2000),
            vector(ids.iter().map(|id| chat(*id)).collect()),
        ]
        .concat()
    };
    let save = |unsave: u32, id: i64| [words(&[0x2a2a697c, unsave]), chat(id)].concat();
    let price = |gift: Bytes, amount: Bytes| [words(&[0xedbe6ccb]), gift, amount].concat();
    assert_eq!(
        out["requests"][LIST],
        json!([get(0, None, "", 36), get(388, None, "", 36)])
    );
    assert_eq!(
        out["requests"][PIN],
        json!([pinned(&[4]), pinned(&[4, 1]), pinned(&[1])])
    );
    assert_eq!(out["requests"][SAVE], json!([save(0, 4), save(1, 2)]));
    assert_eq!(
        out["requests"][PRICE],
        json!([
            price(chat(1), [words(&[0xbbb6b4a3]), long(0), int(0)].concat()),
            price(slug("zz"), [words(&[0x74aee3e0]), long(7)].concat())
        ])
    );
}

#[test]
fn a_color_filter_reads_the_cache_and_a_confirmed_edit_survives_a_late_response() {
    let all = [colored(true), generic(3, 20), unique("b", 2, 15)];
    let out = run(
        json!({ (LIST): [
            page(3, &all, None, Some(true)),
            page(1, &[colored(true)], None, Some(true)),
            json!({ "held": page(3, &all, None, Some(true)) })
        ]}),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["wait", 2],
            ["open", 1000, null, 64, "date", 36],
            ["wait", 5],
            ["open", 1000, null, 63, "date", 36],
            ["wait", 7],
            ["local", 0, ["peer", 1], [9, 0], true],
            ["wait", 8],
            ["release"],
            ["wait", 9],
            ["cache"]
        ]),
    );
    let full = ["a#1$50/0", "g300#3", "b#2"];
    let corrected = ["a#1$9/0", "g300#3", "b#2"];
    let done = json!([false, null]);
    let unfinished = json!([true, null]);
    let empty = |filter: i32, data: Value| view(filter, &[], &[], json!(null), data, json!(null));
    let shown = |filter: i32, gifts: &[&str], count: i32, data: &Value| {
        view(
            filter,
            gifts,
            gifts,
            json!(count),
            data.clone(),
            json!(true),
        )
    };
    assert_eq!(
        out["states"],
        json!([
            empty(63, json!("loading")),
            shown(63, &full, 3, &done),
            empty(64, unfinished.clone()),
            shown(64, &["a#1$50/0"], 3, &unfinished),
            shown(64, &["a#1$50/0"], 1, &done),
            empty(63, json!("loading")),
            shown(63, &full, 3, &json!("loading")),
            shown(63, &corrected, 3, &json!("loading")),
            shown(63, &corrected, 3, &done)
        ])
    );
    assert_eq!(out["outcomes"], json!([[3, true, corrected]]));
    assert_eq!(
        out["requests"][LIST],
        json!([
            get(0, None, "", 36),
            get(512, None, "", 36),
            get(0, None, "", 36)
        ])
    );
}
