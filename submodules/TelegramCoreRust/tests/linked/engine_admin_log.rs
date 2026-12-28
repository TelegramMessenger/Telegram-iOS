use serde_json::{json, Value};

type Bytes = Vec<u8>;
const ALL_EVENTS: u32 = 0xbffff;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn event(id: i64, date: u32, action: Bytes) -> Bytes {
    [
        words(&[0x1fad68cd]),
        long(id),
        words(&[date]),
        long(5),
        action,
    ]
    .concat()
}
fn title(prev: &str, new: &str) -> Bytes {
    [words(&[0xe6dfb825]), text(prev), text(new)].concat()
}
fn signatures(on: bool) -> Bytes {
    words(&[0x26ae0971, if on { 0x997275b5 } else { 0xbc799737 }])
}
fn user_wire(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("u"),
    ]
    .concat()
}
fn results(events: &[Bytes]) -> Bytes {
    [
        words(&[0xed8af74d]),
        vector(events),
        vector(&[]),
        vector(&[user_wire(5)]),
    ]
    .concat()
}
fn request(query: &str, events: u32, admins: Option<&[i64]>, max_id: i64) -> Bytes {
    let mut data = [
        words(&[0x33ddf480, if admins.is_some() { 3 } else { 1 }]),
        words(&[0xf35aec28]),
        long(6),
        long(66),
        text(query),
        words(&[0xea107ae4, events]),
    ]
    .concat();
    if let Some(ids) = admins {
        let users: Vec<_> = ids
            .iter()
            .map(|id| [words(&[0xf21158c6]), long(*id), long(id + 1000)].concat())
            .collect();
        data.extend(vector(&users));
    }
    data.extend([long(max_id), long(i64::MIN), words(&[100])].concat());
    data
}

fn row(id: i64, date: u32, stable: u32, action: Value) -> Value {
    json!([
        id,
        date,
        stable,
        stable + 1,
        [0, 5],
        action,
        [[0, 5], [2, 6]]
    ])
}

fn run(replies: Vec<Value>, actions: Value, trace: Value, requests: Vec<Bytes>) {
    super::require_linked_backend();
    let input = json!({
        "peer": [2, 6],
        "peers": [[[2, 6], 66], [[0, 5], 1005], [[0, 7], 1007]],
        "replies": replies,
        "actions": actions
    });
    assert_eq!(
        crate::common::batch("linked-engine_admin_log", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn paging_loads_older_events_in_date_order_with_stable_row_ids() {
    let first = results(&[
        event(30, 300, title("b", "c")),
        event(20, 200, title("a", "b")),
        event(21, 200, signatures(true)),
    ]);
    let older = results(&[
        event(20, 200, title("a", "b")),
        event(10, 100, signatures(false)),
    ]);
    let empty = results(&[]);
    let e10 = row(10, 100, 7, json!(["signatures", false]));
    let e20 = row(20, 200, 1, json!(["title", "a", "b"]));
    let e21 = row(21, 200, 3, json!(["signatures", true]));
    let e30 = row(30, 300, 5, json!(["title", "b", "c"]));
    let page = json!([e20, e21, e30]);
    let full = json!([e10, e20, e21, e30]);
    run(
        vec![json!(first), json!(older), json!(empty)],
        json!([
            ["subscribe"],
            ["load", 1],
            ["load", 1],
            ["load", 1],
            ["subscribe"]
        ]),
        json!([
            [[[], true, "initial", false]],
            [[page, true, "load", true]],
            [[full, true, "load", true]],
            [[full, false, "load", true]],
            [[full, false, "initial", true]]
        ]),
        vec![
            request("", ALL_EVENTS, None, i64::MAX),
            request("", ALL_EVENTS, None, 20),
            request("", ALL_EVENTS, None, 10),
        ],
    );
}

#[test]
fn changing_the_filter_reloads_from_the_newest_event_and_keeps_row_ids() {
    let first = results(&[
        event(20, 200, title("a", "b")),
        event(30, 300, title("b", "c")),
    ]);
    let filtered = results(&[
        event(40, 400, signatures(true)),
        event(30, 300, title("b", "c")),
    ]);
    let again = results(&[event(30, 300, title("b", "c"))]);
    let e20 = row(20, 200, 1, json!(["title", "a", "b"]));
    let e30 = row(30, 300, 3, json!(["title", "b", "c"]));
    let e40 = row(40, 400, 5, json!(["signatures", true]));
    run(
        vec![json!(first), json!(filtered), json!(again)],
        json!([
            ["subscribe"],
            ["load", 1],
            ["filter", ["q", 3, [[0, 5], [0, 7]]], 2],
            ["filter", ["q", 3, [[0, 5], [0, 7]]], 0],
            ["reload", 1]
        ]),
        json!([
            [[[], true, "initial", false]],
            [[[e20, e30], true, "load", true]],
            [
                [[e20, e30], false, "load", false],
                [[e30, e40], true, "load", true]
            ],
            [],
            [[[e30], true, "load", true]]
        ]),
        vec![
            request("", ALL_EVENTS, None, i64::MAX),
            request("q", 3, Some(&[5, 7]), i64::MAX),
            request("q", 3, Some(&[5, 7]), i64::MAX),
        ],
    );
}

#[test]
fn a_failed_page_blocks_further_paging_until_the_filter_changes() {
    let page = results(&[event(20, 200, title("a", "b"))]);
    run(
        vec![json!("CHAT_ADMIN_REQUIRED"), json!(page)],
        json!([
            ["subscribe"],
            ["load", 0],
            ["pause"],
            ["load", 0],
            ["pause"],
            ["filter", ["", null, null], 2]
        ]),
        json!([
            [[[], true, "initial", false]],
            [],
            [],
            [],
            [],
            [
                [[], false, "load", false],
                [
                    [row(20, 200, 1, json!(["title", "a", "b"]))],
                    true,
                    "load",
                    true
                ]
            ]
        ]),
        vec![
            request("", ALL_EVENTS, None, i64::MAX),
            request("", ALL_EVENTS, None, i64::MAX),
        ],
    );
}

#[test]
fn filters_compare_queries_events_and_admins_and_released_logs_stay_silent() {
    let empty = json!([null, null, null]);
    run(
        vec![],
        json!([
            ["compare", empty, empty],
            ["compare", ["a", null, null], empty],
            ["compare", empty, [null, 1, null]],
            ["compare", [null, null, [[0, 5]]], [null, null, [[0, 7]]]],
            ["compare", [null, null, [[0, 5]]], empty],
            ["compare", [null, null, [[0, 5]]], [null, null, [[0, 5]]]],
            ["subscribe"],
            ["unsubscribe"],
            ["release"]
        ]),
        json!([
            [true, true, true],
            [false, false, true],
            [false, true, false],
            [false, false, false],
            [false, false, true],
            [true, false, false],
            [[[], true, "initial", false]],
            0
        ]),
        vec![],
    );
}
