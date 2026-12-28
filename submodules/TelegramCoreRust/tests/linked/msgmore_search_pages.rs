use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEARCH: &str = "messages.search";
const GLOBAL: &str = "messages.searchGlobal";
const HISTORY: &str = "messages.getHistory";
const MESSAGES: &str = "messages.getMessages";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const VECTOR: u32 = 0x1cb5c415;
const EMPTY_FILTER: u32 = 0x57e2f66c;
const MAX: u32 = 0x7ffffffe;
const FORUM: i64 = (2 << 32) + 63;
const MIGRATED: i64 = (2 << 32) + 64;
const DIRECT: i64 = (2 << 32) + 65;
const HASHLESS_CHANNEL: i64 = (2 << 32) + 66;
const OLD: i64 = (1 << 32) + 77;
const SECRET: i64 = (3 << 32) + 41;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn ada() -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(41),
        long(1041),
        text("Ada"),
    ]
    .concat()
}
fn channel_chat(id: i64, flags: u32, title: &str) -> Bytes {
    [
        words(&[0x7ad15240, flags, 0]),
        long(id),
        long(2000 + id),
        text(title),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}
fn forum_chat() -> Bytes {
    channel_chat(63, 0x40002100, "Forum")
}
fn old_chat() -> Bytes {
    [
        words(&[0x41cbf256, 0]),
        long(77),
        text("Old"),
        words(&[0x37c1011c, 6, 1, 1]),
    ]
    .concat()
}
fn message(peer: u32, peer_id: i64, id: u32, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id, peer]),
        long(peer_id),
        words(&[date]),
        text(body),
    ]
    .concat()
}
fn channel_message(channel: i64, id: u32, date: u32, body: &str) -> Bytes {
    message(0xa2a5371e, channel, id, date, body)
}
fn topic_message(topic: u32, id: u32, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 8, 0, id, 0xa2a5371e]),
        long(63),
        words(&[0xddb5ab75, 0x18, topic, date]),
        text(body),
    ]
    .concat()
}
fn page(header: &[u32], rows: &[Bytes], chats: &[Bytes]) -> Bytes {
    [
        words(header),
        vector(rows),
        vector(&[]),
        vector(chats),
        vector(&[ada()]),
    ]
    .concat()
}
fn input_channel(constructor: u32, id: i64) -> Bytes {
    [words(&[constructor]), long(id), long(2000 + id)].concat()
}
fn search(flags: u32, peer: Bytes, reaction: Bytes, offset: u32) -> Bytes {
    [
        words(&[0x29ee847a, flags]),
        peer,
        text("cat"),
        reaction,
        words(&[EMPTY_FILTER, 0, MAX, offset, 0, 2, MAX, 0, 0, 0]),
    ]
    .concat()
}
fn global_request() -> Bytes {
    [
        words(&[0x6126a43c, 0]),
        text("q"),
        words(&[EMPTY_FILTER, 0, MAX, 0, 0x7f3b18ea, 0, 2]),
    ]
    .concat()
}
fn channel(id: i64, title: &str) -> Value {
    json!({"op": "channel", "peer": id, "hash": 2000 + (id & 0xffff), "title": title})
}
fn stored(peer: i64, id: u32, date: u32, body: &str) -> Value {
    json!({"op": "message", "peer": peer, "id": id, "date": date, "text": body})
}
fn with(mut value: Value, extra: Value) -> Value {
    for (key, item) in extra.as_object().unwrap() {
        value[key] = item.clone();
    }
    value
}
fn find(peer: i64) -> Value {
    json!({"op": "search", "peer": peer, "query": "cat"})
}
fn run(replies: Value, routes: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let mut methods: Vec<String> = replies.as_object().unwrap().keys().cloned().collect();
    methods.extend(routes.as_object().unwrap().keys().cloned());
    let input =
        json!({"replies": replies, "routes": routes, "methods": methods, "actions": actions});
    crate::common::batch("linked-msgmore_search_pages", &[input]).remove(0)
}

#[test]
fn state_equality_looks_at_totals_rows_and_rate_while_results_look_only_at_rows() {
    let row = |id: u32| message(0x59511722, 41, id, 100 + id, "q");
    let slice =
        |count: u32, rate: u32, id: u32| page(&[0x5f206716, 1, count, rate], &[row(id)], &[]);
    let whole = page(
        &[0x1d73e7ea],
        &[row(1), row(2), row(3), row(4), row(5)],
        &[],
    );
    let find = json!({"op": "search", "query": "q"});
    let compare = |right: u32| json!({"op": "compare", "left": 0, "right": right});
    let actual = run(
        json!({(GLOBAL): [
            slice(5, 1, 1),
            slice(5, 1, 1),
            slice(7, 1, 1),
            whole,
            slice(5, 1, 2),
            slice(5, 2, 1),
            page(&[0x5f206716, 1, 5, 1], &[row(1), row(2)], &[]),
        ]}),
        json!({}),
        json!([
            find,
            find,
            find,
            find,
            find,
            find,
            find,
            compare(1),
            compare(2),
            compare(3),
            compare(4),
            compare(5),
            compare(6),
        ]),
    );
    assert_eq!(
        actual["trace"].as_array().unwrap()[7..],
        [
            json!([true, true]),
            json!([true, false]),
            json!([false, false]),
            json!([false, false]),
            json!([true, false]),
            json!([false, false]),
        ]
    );
    assert_eq!(
        actual["requests"],
        json!({(GLOBAL): vec![global_request(); 7]})
    );
}

#[test]
fn later_pages_drop_repeats_keep_topics_and_let_older_transcriptions_in_at_the_end() {
    let replies = [
        page(
            &[0x5f206716, 0, 4],
            &[
                topic_message(7, 10, 100, "cat"),
                topic_message(7, 10, 100, "cat"),
            ],
            &[forum_chat()],
        ),
        page(
            &[0xc776ba4e, 0, 1, 4],
            &[topic_message(8, 9, 90, "cat")],
            &[forum_chat()],
        ),
        page(&[0x1d73e7ea], &[], &[]),
    ];
    let mut forum = channel(FORUM, "Forum");
    forum["forum"] = json!(true);
    let actual = run(
        json!({(SEARCH): replies}),
        json!({}),
        json!([
            forum,
            with(stored(FORUM, 7, 50, "root"), json!({"thread": 7})),
            {"op": "thread", "peer": FORUM, "thread": 7, "title": "Cats"},
            {"op": "read", "peer": FORUM, "id": 7},
            with(stored(FORUM, 20, 200, ""), json!({"voice": "cat nap", "reply": 7, "thread": 7})),
            with(stored(FORUM, 21, 210, ""), json!({"voice": ""})),
            with(stored(FORUM, 22, 80, ""), json!({"voice": "cat old"})),
            find(FORUM),
            with(find(FORUM), json!({"after": 0})),
            with(find(FORUM), json!({"after": 1})),
        ]),
    );
    let topic = |id: u32, date: u32| json!([id, date, 7, "Cats", "Forum"]);
    let old = json!([22, 80, null, null, "Forum"]);
    let unknown = json!([9, 90, 8, null, "Forum"]);
    assert_eq!(
        actual["trace"],
        json!([
            {"messages": [topic(20, 200), topic(10, 100), topic(10, 100)], "read": [FORUM],
             "threads": [[10, "Cats"], [20, "Cats"]], "total": 6, "completed": false},
            {"messages": [topic(20, 200), topic(10, 100), unknown], "read": [FORUM],
             "threads": [[10, "Cats"], [20, "Cats"]], "total": 6, "completed": false},
            {"messages": [topic(20, 200), topic(10, 100), unknown, old], "read": [FORUM],
             "threads": [[10, "Cats"], [20, "Cats"]], "total": 4, "completed": true},
        ])
    );
    let request = |offset: u32| search(0, input_channel(0x27bcbbfc, 63), vec![], offset);
    assert_eq!(
        actual["requests"],
        json!({(SEARCH): [request(0), request(10), request(9)]})
    );
}

#[test]
fn a_migrated_chat_is_searched_beside_the_first_page_and_again_after_the_main_one_ends() {
    let main = page(
        &[0x5f206716, 0, 3],
        &[channel_message(64, 5, 50, "cat")],
        &[channel_chat(64, 0x2100, "New")],
    );
    let older = page(
        &[0x5f206716, 0, 3],
        &[message(0x36c6019a, 77, 400, 40, "cat")],
        &[old_chat()],
    );
    let done = page(&[0x1d73e7ea], &[], &[]);
    let reaction = [words(&[VECTOR, 1, 0x1b2286b8]), text("👍")].concat();
    let main_request =
        |offset: u32| search(8, input_channel(0x27bcbbfc, 64), reaction.clone(), offset);
    let old_request = |offset: u32| {
        search(
            8,
            [words(&[0x35a95cb9]), long(77)].concat(),
            reaction.clone(),
            offset,
        )
    };
    let routes = json!([
        [main_request(0), main],
        [main_request(5), done],
        [old_request(0), older],
        [old_request(400), "PEER_ID_INVALID"],
    ]);
    let mut migrated = channel(MIGRATED, "New");
    migrated["migrated"] = json!(OLD);
    let start = with(find(MIGRATED), json!({"reactions": ["👍"]}));
    let actual = run(
        json!({}),
        json!({(SEARCH): routes}),
        json!([
            migrated,
            start,
            with(start.clone(), json!({"after": 0})),
            with(start.clone(), json!({"after": 1})),
        ]),
    );
    let new = json!([5, 50, 1, null, "New"]);
    let old = json!([400, 40, null, null, "Old"]);
    let both =
        json!({"messages": [new, old], "read": [], "threads": [], "total": 4, "completed": false});
    assert_eq!(
        actual["trace"],
        json!([
            {"messages": [new], "read": [], "threads": [], "total": 6, "completed": false},
            both,
            both,
        ])
    );
    assert_eq!(
        actual["requests"],
        json!({(SEARCH): [main_request(0), old_request(0), main_request(5), old_request(400)]})
    );
}

#[test]
fn a_migrated_search_that_fails_is_asked_again_from_the_start() {
    let main = page(
        &[0x5f206716, 0, 3],
        &[channel_message(64, 5, 50, "cat")],
        &[channel_chat(64, 0x2100, "New")],
    );
    let main_request = |offset: u32| search(0, input_channel(0x27bcbbfc, 64), vec![], offset);
    let old_request = search(0, [words(&[0x35a95cb9]), long(77)].concat(), vec![], 0);
    let routes = json!([
        [main_request(0), main],
        [main_request(5), "TIMEOUT_TEST"],
        [old_request.clone(), "PEER_ID_INVALID"],
    ]);
    let mut migrated = channel(MIGRATED, "New");
    migrated["migrated"] = json!(OLD);
    let actual = run(
        json!({}),
        json!({(SEARCH): routes}),
        json!([
            migrated,
            find(MIGRATED),
            with(find(MIGRATED), json!({"after": 0})),
        ]),
    );
    let first = json!({"messages": [[5, 50, 1, null, "New"]], "read": [], "threads": [], "total": 3, "completed": false});
    assert_eq!(actual["trace"], json!([first, first]));
    assert_eq!(
        actual["requests"],
        json!({(SEARCH): [main_request(0), old_request.clone(), main_request(5), old_request]})
    );
}

#[test]
fn chats_without_a_server_address_and_secret_chats_answer_from_stored_transcriptions() {
    let actual = run(
        json!({}),
        json!({}),
        json!([
            {"op": "hashless", "peer": 90},
            with(stored(90, 3, 30, ""), json!({"voice": "cat"})),
            find(90),
            with(stored(SECRET, 1, 10, "cat food"), json!({})),
            with(stored(SECRET, 2, 20, ""), json!({"voice": "cat"})),
            with(stored(SECRET, 3, 30, ""), json!({"voice": ""})),
            with(stored(SECRET, 4, 40, "cat toy"), json!({})),
            find(SECRET),
            with(find(SECRET), json!({"photo": true})),
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            {"messages": [[3, 30, null, null, "Nohash"]], "read": [], "threads": [], "total": 1, "completed": true},
            {"messages": [[4, 40, null, null, null], [2, 20, null, null, null], [1, 10, null, null, null]],
             "read": [], "threads": [], "total": 3, "completed": true},
            {"messages": [], "read": [], "threads": [], "total": 0, "completed": true},
        ])
    );
}

#[test]
fn secret_matches_in_a_global_search_need_both_a_topic_reference_and_its_info() {
    let done = page(&[0x1d73e7ea], &[], &[]);
    let actual = run(
        json!({(GLOBAL): [done]}),
        json!({}),
        json!([
            with(stored(SECRET, 1, 10, "q one"), json!({"reply": 0})),
            with(stored(SECRET, 2, 20, "q two"), json!({"reply": 9})),
            {"op": "search", "query": "q"},
        ]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [{"messages": [[2, 20, null, null, null], [1, 10, null, null, null]], "read": [],
                       "threads": [], "total": 2, "completed": true}],
            "requests": {(GLOBAL): [global_request()]},
        })
    );
}

#[test]
fn counting_inside_a_direct_messages_topic_names_the_saved_peer() {
    let mut direct = channel(DIRECT, "Direct");
    direct["monoforum"] = json!(true);
    let actual = run(
        json!({(SEARCH): [words(&[0x74535f21, 12])]}),
        json!({}),
        json!([direct, {"op": "count", "peer": DIRECT, "thread": 41}]),
    );
    let request = [
        words(&[0x29ee847a, 4]),
        input_channel(0x27bcbbfc, 65),
        text("cat"),
        words(&[0xdde8a54c]),
        long(41),
        long(1041),
        words(&[EMPTY_FILTER, 0, 0, 0, 0, 1, 0, 0, 0, 0]),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({"trace": [12], "requests": {(SEARCH): [request]}})
    );
}

#[test]
fn single_message_loads_render_server_chats_and_give_up_without_an_address() {
    let reply = |id: u32| {
        page(
            &[0xc776ba4e, 0, 1, 1],
            &[topic_message(7, id, 100, "cat")],
            &[forum_chat()],
        )
    };
    let mut forum = channel(FORUM, "Forum");
    forum["forum"] = json!(true);
    let actual = run(
        json!({(CHANNEL_MESSAGES): [reply(11), reply(12)], (MESSAGES): []}),
        json!({}),
        json!([
            {"op": "channel", "peer": HASHLESS_CHANNEL, "title": "Lost"},
            {"op": "download", "peer": HASHLESS_CHANNEL, "id": 5},
            forum,
            {"op": "download", "peer": FORUM, "id": 11},
            {"op": "fetch", "peer": FORUM, "from": FORUM, "id": 12},
            {"op": "fetch", "peer": SECRET, "from": 41, "id": 13},
        ]),
    );
    let get = |id: u32| {
        [
            words(&[0xad8c9a23]),
            input_channel(0xf35aec28, 63),
            words(&[VECTOR, 1, 0xa676a322, id]),
        ]
        .concat()
    };
    assert_eq!(
        actual,
        json!({
            "trace": [
                [],
                [[11, 100, 7, null, "Forum"]],
                [12, 100, 7, null, "Forum"],
                null,
            ],
            "requests": {(CHANNEL_MESSAGES): [get(11), get(12)], (MESSAGES): []},
        })
    );
}

#[test]
fn a_time_lookup_in_a_migrated_chat_falls_back_to_the_old_history() {
    let history = |peer: Bytes| {
        [
            words(&[0x4423e6c5]),
            peer,
            words(&[0, 1000, u32::MAX, 1, 0, 0, 0, 0]),
        ]
        .concat()
    };
    let new_request = history(input_channel(0x27bcbbfc, 64));
    let old_request = history([words(&[0x35a95cb9]), long(77)].concat());
    let routes = json!([
        [new_request.clone(), page(&[0x1d73e7ea], &[], &[])],
        [
            old_request.clone(),
            page(&[0x1d73e7ea], &[message(0x36c6019a, 77, 400, 40, "x")], &[])
        ],
    ]);
    let mut migrated = channel(MIGRATED, "New");
    migrated["migrated"] = json!(OLD);
    let actual = run(
        json!({}),
        json!({(HISTORY): routes}),
        json!([migrated, {"op": "byTime", "peer": MIGRATED, "date": 1000}]),
    );
    assert_eq!(
        actual,
        json!({"trace": [[OLD, 400]], "requests": {(HISTORY): [new_request, old_request]}})
    );
}
