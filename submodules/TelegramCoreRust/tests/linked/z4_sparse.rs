use serde_json::{json, Value};

const USER: i64 = 41;
const CHANNEL: i64 = (2 << 32) + 63;
const GROUP: i64 = (1 << 32) + 72;
const PHOTOS: u32 = 1;
const CALENDAR: &str = "messages.getSearchResultsCalendar";
const POSITIONS: &str = "messages.getSearchResultsPositions";
const SEARCH: &str = "messages.search";
const MAX: i32 = i32::MAX - 1;
type Bytes = Vec<u8>;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn vector(records: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn user_input() -> Bytes {
    [words(&[0xdde8a54c]), long(41), long(1041)].concat()
}

fn channel_input() -> Bytes {
    [words(&[0x27bcbbfc]), long(63), long(2063)].concat()
}

fn group_input() -> Bytes {
    [words(&[0x35a95cb9]), long(72)].concat()
}

fn photo_for(peer: Bytes, id: u32, date: u32) -> Bytes {
    [
        words(&[0xf901a47e, 512, 0, id]),
        peer,
        words(&[date, 0x63697003, 0xe216eb63, 1, 0xfb197a65, 0]),
        long(i64::from(id)),
        long(433),
        words(&[0, date]),
        vector(&[words(&[0x75c78e60, 0x7801, 640, 480, 7000])]),
        words(&[2]),
    ]
    .concat()
}

fn photo(id: u32, date: u32) -> Bytes {
    photo_for([words(&[0x59511722]), long(USER)].concat(), id, date)
}

fn search_page(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn positions(count: u32, rows: &[(u32, u32, u32)]) -> Bytes {
    let rows: Vec<_> = rows
        .iter()
        .map(|&(id, date, offset)| words(&[0x7f648b67, id, date, offset]))
        .collect();
    [words(&[0x53b22baf, count]), vector(&rows)].concat()
}

fn contiguous() -> Bytes {
    let rows: Vec<_> = (0..100)
        .map(|offset| (1000 - offset, 5000 - offset, offset))
        .collect();
    positions(100, &rows)
}

fn positions_request(peer: Bytes) -> Bytes {
    [words(&[0x9c7f2f10, 0]), peer, words(&[0x56e9f0e4, 0, 1000])].concat()
}

fn search_request(peer: Bytes, low: i32, high: i32) -> Bytes {
    let above = (high + 1) as u32;
    [
        words(&[0x29ee847a, 0]),
        peer,
        words(&[
            0,
            0x56e9f0e4,
            0,
            0,
            above,
            0,
            100,
            above,
            (low - 1) as u32,
            0,
            0,
        ]),
    ]
    .concat()
}

fn calendar_request(peer: Bytes) -> Bytes {
    [words(&[0x6aa3f6bd, 0]), peer, words(&[0x56e9f0e4, 0, 0])].concat()
}

fn calendar_page(day: u32, id: u32) -> Bytes {
    [
        words(&[0x147ee23c, 0, 27, 10, 1]),
        vector(&[words(&[0xc9b0539f, day, id, id, 1])]),
        vector(&[photo(id, day)]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn held(gate: &str, data: Bytes) -> Value {
    json!({"gate": gate, "data": data})
}

fn row(peer: i64, id: i32, date: i32, text: &str) -> Value {
    json!({"peer": peer, "id": id, "date": date, "text": text})
}

fn list(peer: i64, focus: Value) -> Value {
    json!({"op": "list", "peer": peer, "tags": PHOTOS, "focus": focus})
}

fn state(when: Value) -> Value {
    json!({"op": "state", "when": when})
}

fn fill(name: &str, peer: i64, id: i32) -> Value {
    json!({"op": "fill", "name": name, "peer": peer, "id": id})
}

fn completed(name: &str, count: u32) -> Value {
    json!({"op": "completed", "name": name, "count": count})
}

fn completions(name: &str) -> Value {
    json!({"op": "completions", "name": name})
}

fn requested(method: &str, count: u32) -> Value {
    json!({"op": "requested", "method": method, "count": count})
}

fn release(gate: &str) -> Value {
    json!({"op": "release", "gate": gate})
}

fn listing(total: u32, items: Value) -> Value {
    json!({"total": total, "loading": false, "items": items})
}

fn scenario(close: &[i64], actions: Vec<Value>, replies: Value) -> Value {
    json!({
        "channel": CHANNEL,
        "group": GROUP,
        "close": close,
        "actions": actions,
        "replies": replies,
        "routes": {},
        "methods": [SEARCH]
    })
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z4_sparse", &[input]).remove(0)
}

#[test]
fn focus_fills_older_anchor_and_deletions_skip_ranges() {
    let out = run(scenario(
        &[USER],
        vec![
            list(USER, json!([60, 600])),
            state(json!({"total": 152, "items": 5})),
            json!({"op": "delete", "peer": USER, "ids": [20]}),
            state(json!({"total": 151})),
        ],
        json!({
            (POSITIONS): [positions(200, &[(100, 1000, 10), (50, 500, 150)])],
            (SEARCH): [search_page(&[photo(50, 500), photo(20, 200)])]
        }),
    ));
    assert_eq!(
        out["rpc"],
        json!({(SEARCH): [search_request(user_input(), 1, 50)]})
    );
    assert_eq!(
        out["trace"],
        json!([
            listing(
                152,
                json!([
                    [0, 50, "pic"],
                    [1, 20, "pic"],
                    [10, 100],
                    [150, 50, "pic"],
                    [151, 20, "pic"]
                ])
            ),
            listing(151, json!([[0, 50, "pic"], [10, 100], [150, 50, "pic"]]))
        ])
    );
}

#[test]
fn fill_bounds_stop_at_ninety_one_anchors_loaded_messages_and_wide_gaps() {
    let out = run(scenario(
        &[USER],
        vec![
            list(USER, Value::Null),
            state(json!({"total": 100})),
            fill("top", USER, 1000),
            completed("top", 1),
            state(json!({"total": 9})),
            list(USER, Value::Null),
            state(json!({"total": 100})),
            fill("bottom", USER, 901),
            completed("bottom", 1),
            state(json!({"total": 9})),
            list(USER, Value::Null),
            state(json!({"total": 151})),
            fill("gap", USER, 1000),
            completed("gap", 1),
            list(USER, Value::Null),
            state(json!({"total": 100})),
            fill("top2", USER, 1000),
            completed("top2", 1),
            fill("above", USER, 909),
            completed("above", 1),
            json!({"op": "delete", "peer": USER, "ids": [1000, 910]}),
            list(USER, Value::Null),
            state(json!({"total": 100})),
            fill("bot2", USER, 901),
            completed("bot2", 1),
            fill("below", USER, 992),
            completed("below", 1),
        ],
        json!({
            (POSITIONS): [
                contiguous(),
                contiguous(),
                positions(151, &[(1000, 5000, 0), (500, 4000, 150)]),
                contiguous(),
                contiguous()
            ],
            "messages.getMessages": [
                search_page(&[photo(910, 4910)]),
                search_page(&[photo(991, 4991)])
            ],
            (SEARCH): [
                search_page(&[]),
                search_page(&[]),
                search_page(&[]),
                search_page(&[photo(1000, 5000), photo(910, 4910)]),
                search_page(&[]),
                search_page(&[photo(991, 4991), photo(901, 4901)]),
                search_page(&[])
            ]
        }),
    ));
    assert_eq!(
        out["rpc"],
        json!({(SEARCH): [
            search_request(user_input(), 910, 1000),
            search_request(user_input(), 901, 991),
            search_request(user_input(), 1000, 1000),
            search_request(user_input(), 910, 1000),
            search_request(user_input(), 1, 910),
            search_request(user_input(), 901, 991),
            search_request(user_input(), 991, MAX)
        ]})
    );
}

#[test]
fn early_concurrent_failed_and_unmigrated_fills_complete_cleanly() {
    let mut input = scenario(
        &[USER, CHANNEL, GROUP],
        vec![
            list(USER, Value::Null),
            requested(POSITIONS, 1),
            fill("early", USER, 60),
            completed("early", 1),
            release("positions"),
            state(json!({"total": 2})),
            fill("first", USER, 60),
            requested(SEARCH, 1),
            fill("second", USER, 60),
            completed("second", 1),
            completions("first"),
            release("search"),
            completed("first", 1),
            list(CHANNEL, Value::Null),
            state(json!({"total": 2})),
            fill("legacy", GROUP, 40),
            requested(SEARCH, 2),
            completions("legacy"),
            json!({"op": "unmigrate"}),
            completed("legacy", 1),
            state(json!({"total": 0})),
        ],
        json!({
            (SEARCH): [
                held("search", search_page(&[photo(60, 600), photo(30, 300)])),
                held("legacy_search", search_page(&[]))
            ]
        }),
    );
    input["migrated"] = json!(true);
    input["routes"] = json!({(POSITIONS): [
        {"request": positions_request(user_input()), "reply": held("positions", positions(2, &[(60, 600, 0), (30, 300, 1)]))},
        {"request": positions_request(channel_input()), "reply": positions(0, &[])},
        {"request": positions_request(group_input()), "reply": positions(2, &[(40, 400, 0), (30, 300, 1)])}
    ]});
    let out = run(input);
    assert_eq!(
        out["trace"],
        json!([
            1,
            listing(2, json!([[0, 60], [1, 30]])),
            1,
            0,
            1,
            listing(2, json!([[0, 40], [1, 30]])),
            0,
            1,
            listing(0, json!([]))
        ])
    );
}

#[test]
fn top_section_edits_and_swaps_republish() {
    let mut input = scenario(
        &[USER],
        vec![
            json!({"op": "store", "rows": [row(USER, 20, 200, "old"), row(USER, 10, 100, "kept")]}),
            list(USER, Value::Null),
            state(json!({"items": 2})),
            json!({"op": "edit", "peer": USER, "id": 20, "text": "edited"}),
            state(json!({"text": "edited"})),
            json!({"op": "swap", "peer": USER, "id": 10, "row": row(USER, 15, 150, "swapped")}),
            state(json!({"message": 15})),
        ],
        json!({(POSITIONS): [positions(0, &[])]}),
    );
    input["methods"] = json!([POSITIONS]);
    let out = run(input);
    assert_eq!(
        out["trace"],
        json!([
            listing(2, json!([[0, 20, "old"], [1, 10, "kept"]])),
            listing(2, json!([[0, 20, "edited"], [1, 10, "kept"]])),
            listing(2, json!([[0, 20, "edited"], [1, 15, "swapped"]]))
        ])
    );
}

#[test]
fn unknown_peer_and_unsupported_tag_skip_positions() {
    let mut input = scenario(
        &[USER, 42],
        vec![
            list(42, Value::Null),
            state(json!({"total": 0})),
            json!({"op": "list", "peer": USER, "tags": 3, "focus": null}),
            state(json!({"anyLoading": true})),
        ],
        json!({}),
    );
    input["methods"] = json!([POSITIONS]);
    let out = run(input);
    assert_eq!(out["rpc"], json!({(POSITIONS): []}));
    assert_eq!(
        out["trace"],
        json!([
            listing(0, json!([])),
            {"total": 0, "loading": false, "items": []}
        ])
    );
}

#[test]
fn lean_core_keeps_placeholders_when_fill_closes_nothing() {
    let mut core_input = scenario(
        &[USER],
        vec![
            list(USER, Value::Null),
            state(json!({"total": 2})),
            fill("failed", USER, 60),
            completed("failed", 1),
            state(json!({"anyLoading": true})),
            fill("again", USER, 60),
            completions("again"),
            json!({"op": "historyPause", "millis": 20000}),
            requested(SEARCH, 2),
            completions("failed"),
            completions("again"),
            release("retry"),
            completed("again", 1),
            state(json!({"anyLoading": true})),
            completions("failed"),
            completions("again"),
        ],
        json!({
            "updates.getDifference": [words(&[0x5d75a138, 7200, 0])],
            (POSITIONS): [positions(2, &[(60, 600, 0), (30, 300, 1)])],
            (SEARCH): ["CHANNEL_PRIVATE", held("retry", words(&[0x74535f21, 0]))]
        }),
    );
    core_input["core"] = json!(true);
    core_input["methods"] = json!([SEARCH, POSITIONS]);
    let core_out = run(core_input);
    let query = search_request(user_input(), 1, 60);
    assert_eq!(
        core_out["rpc"],
        json!({(SEARCH): [query, query], (POSITIONS): [positions_request(user_input())]})
    );
    let kept = listing(2, json!([[0, 60], [1, 30]]));
    assert_eq!(
        core_out["trace"],
        json!([kept, 1, kept, 0, [1, 20000, 1], 0, 1, 0, 1, listing(0, json!([])), 1, 1])
    );
}

#[test]
fn non_core_failed_fill_completes_with_empty_result() {
    let non_core = scenario(
        &[USER],
        vec![
            list(USER, Value::Null),
            state(json!({"total": 1})),
            fill("err", USER, 60),
            completed("err", 1),
            state(json!({"total": 0})),
        ],
        json!({
            (POSITIONS): [positions(1, &[(60, 600, 0)])],
            (SEARCH): ["CHANNEL_PRIVATE"]
        }),
    );
    let nc_out = run(non_core);
    assert_eq!(
        nc_out["trace"],
        json!([listing(1, json!([[0, 60]])), 1, listing(0, json!([]))])
    );
}

#[test]
fn stale_calendar_answer_retries_and_loads_fresh_page() {
    let mut input = scenario(
        &[USER],
        vec![
            json!({"op": "stale"}),
            json!({"op": "calendar", "peer": USER}),
            json!({"op": "days"}),
        ],
        json!({(CALENDAR): [calendar_page(1000, 7), calendar_page(2000, 9)]}),
    );
    input["methods"] = json!([CALENDAR]);
    let out = run(input);
    assert_eq!(
        out["rpc"],
        json!({(CALENDAR): [calendar_request(user_input()), calendar_request(user_input())]})
    );
    assert_eq!(out["trace"], json!([[[2000, 1, 9]]]));
}

#[test]
fn unfilled_top_history_publishes_an_empty_loading_list() {
    let mut input = scenario(
        &[],
        vec![
            list(USER, Value::Null),
            state(json!({"loading": true, "total": 0})),
        ],
        json!({(POSITIONS): [positions(2, &[(60, 600, 0), (30, 300, 1)])]}),
    );
    input["hole"] = json!([USER]);
    let out = run(input);
    assert_eq!(
        out["trace"],
        json!([{"total": 0, "loading": true, "items": []}])
    );
}
