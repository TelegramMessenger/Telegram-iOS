use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "payments.getSavedStarGifts";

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
        "linked-pay_profile",
        &[json!({"replies":replies,"actions":actions})],
    )
    .remove(0)
}

#[test]
fn pages_are_appended_and_only_the_first_page_is_cached() {
    let first = [
        Saved {
            flags: 4096,
            price: Some([words(&[0xbbb6b4a3]), long(50), int(0)].concat()),
            ..unique("a", 1, 30)
        },
        generic(2, 50),
    ];
    let second = [Saved {
        flags: 32,
        ..unique("b", 3, 40)
    }];
    let third = [unique("c", 4, 5)];
    let out = run(
        json!({(LIST): [
            page(4, &first, Some("n"), Some(true)),
            page(4, &second, None, None),
            page(1, &third, None, Some(false))
        ]}),
        json!([
            ["open", 1000, null, 63, "date", 2],
            ["wait", 2],
            ["cache"],
            ["more"],
            ["wait", 4],
            ["more"],
            ["cache"],
            ["open", 1000, null, 63, "date", 2],
            ["wait", 7],
            ["cache"]
        ]),
    );
    let head = ["a#1*$50/0", "g200#2"];
    let all = ["a#1*$50/0", "g200#2", "b#3~"];
    let on = json!(true);
    assert_eq!(
        out["states"],
        json!([
            state(63, "date", &[], &[], Value::Null, loading(), Value::Null),
            state(
                63,
                "date",
                &head,
                &head,
                json!(4),
                ready(true, Some("n")),
                on.clone()
            ),
            state(63, "date", &head, &head, json!(4), loading(), on.clone()),
            state(
                63,
                "date",
                &all,
                &all,
                json!(4),
                ready(false, None),
                Value::Null
            ),
            state(63, "date", &[], &[], Value::Null, loading(), Value::Null),
            state(63, "date", &head, &head, json!(4), loading(), on.clone()),
            state(
                63,
                "date",
                &["c#4"],
                &["c#4"],
                json!(1),
                ready(false, None),
                json!(false)
            )
        ])
    );
    assert_eq!(
        out["outcomes"],
        json!([[4, true, head], [4, true, head], [1, false, ["c#4"]]])
    );
    assert_eq!(
        out["requests"],
        json!({(LIST): [get(0, None, "", 2), get(0, None, "n", 2), get(0, None, "", 2)]})
    );
}

#[test]
fn filters_and_sorting_use_a_separate_list_with_their_own_request_flags() {
    let price = || Some([words(&[0x74aee3e0]), long(7)].concat());
    let pair = [
        Saved {
            flags: 4096,
            ..unique("a", 1, 30)
        },
        unique("b", 2, 20),
    ];
    let ton = [Saved {
        price: price(),
        ..unique("t", 3, 10)
    }];
    let colored = [unique("p", 4, 10)];
    let dated = [unique("q", 5, 10)];
    let plain = [unique("d", 6, 10)];
    let valued = [unique("v", 7, 10)];
    let out = run(
        json!({(LIST): [
            page(2, &pair, None, None),
            page(1, &ton, None, None),
            page(1, &colored, None, None),
            page(1, &dated, None, None),
            page(1, &plain, None, None),
            page(1, &valued, None, None),
            "PROFILE_FIXTURE"
        ]}),
        json!([
            ["open", 1000, 7, 24, "value", 36],
            ["wait", 2],
            ["filter", 191],
            ["filter", 191],
            ["wait", 5],
            ["filter", 64],
            ["wait", 8],
            ["sorting", "date"],
            ["sorting", "date"],
            ["wait", 11],
            ["filter", 63],
            ["wait", 14],
            ["cache"],
            ["sorting", "value"],
            ["wait", 17],
            ["reload"],
            ["wait", 18]
        ]),
    );
    let a = "a#1*";
    let pair = [a, "b#2"];
    let ton = ["t#3$7/1"];
    let none: [&str; 0] = [];
    let shown = |filter, sorting, shown: &[&str], count: i32, data| {
        state(
            filter,
            sorting,
            &none,
            shown,
            json!(count),
            data,
            Value::Null,
        )
    };
    let done = ready(false, None);
    let fresh = ready(true, None);
    let plain = |sorting, data| state(63, sorting, &["d#6"], &["d#6"], json!(1), data, Value::Null);
    assert_eq!(
        out["states"],
        json!([
            state(
                24,
                "value",
                &none,
                &none,
                Value::Null,
                fresh.clone(),
                Value::Null
            ),
            shown(24, "value", &pair, 2, done.clone()),
            shown(191, "value", &pair, 2, fresh.clone()),
            shown(191, "value", &pair, 2, loading()),
            shown(191, "value", &ton, 1, done.clone()),
            shown(64, "value", &ton, 1, fresh.clone()),
            shown(64, "value", &ton, 1, loading()),
            shown(64, "value", &["p#4"], 1, done.clone()),
            shown(64, "date", &["p#4"], 1, fresh.clone()),
            shown(64, "date", &["p#4"], 1, loading()),
            shown(64, "date", &["q#5"], 1, done.clone()),
            state(63, "date", &none, &none, Value::Null, fresh, Value::Null),
            state(
                63,
                "date",
                &none,
                &none,
                Value::Null,
                loading(),
                Value::Null
            ),
            plain("date", done.clone()),
            plain("value", done.clone()),
            plain("value", done.clone()),
            shown_with(&["d#6"], &["v#7"], done.clone()),
            shown_with(&[], &[], done)
        ])
    );
    assert_eq!(out["outcomes"], json!([[1, null, ["d#6"]]]));
    assert_eq!(
        out["requests"],
        json!({(LIST): [
            get(64 + 32 + 1 + 4 + 128 + 256, Some(7), "", 36),
            get(64 + 32 + 4096, Some(7), "", 36),
            get(64 + 32 + 512, Some(7), "", 36),
            get(64 + 512, Some(7), "", 36),
            get(64, Some(7), "", 36),
            get(64 + 32, Some(7), "", 36),
            get(64 + 32, Some(7), "", 36)
        ]})
    );
}

fn shown_with(gifts: &[&str], shown: &[&str], data: Value) -> Value {
    let count = json!(shown.len());
    state(63, "value", gifts, shown, count, data, Value::Null)
}

#[test]
fn a_filter_change_abandons_the_unfiltered_load_and_restores_it_later() {
    let filtered = [unique("h", 1, 10)];
    let plain = [unique("d", 2, 10)];
    let out = run(
        json!({(LIST): [
            {"held": page(1, &plain, None, None)},
            page(1, &filtered, None, None),
            page(1, &plain, None, None)
        ]}),
        json!([
            ["open", 1000, null, 63, "date", 36],
            ["requests", LIST, 1],
            ["filter", 16],
            ["wait", 4],
            ["filter", 63],
            ["wait", 7]
        ]),
    );
    let none: [&str; 0] = [];
    let empty = |filter, data| state(filter, "date", &none, &none, Value::Null, data, Value::Null);
    assert_eq!(
        out["states"],
        json!([
            empty(63, loading()),
            empty(16, loading()),
            empty(16, ready(true, None)),
            state(
                16,
                "date",
                &none,
                &["h#1"],
                json!(1),
                ready(false, None),
                Value::Null
            ),
            empty(63, ready(true, None)),
            empty(63, loading()),
            state(
                63,
                "date",
                &["d#2"],
                &["d#2"],
                json!(1),
                ready(false, None),
                Value::Null
            )
        ])
    );
    assert_eq!(
        out["requests"],
        json!({(LIST): [get(0, None, "", 36), get(1 + 4 + 16 + 128 + 256, None, "", 36), get(0, None, "", 36)]})
    );
}
