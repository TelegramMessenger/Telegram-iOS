use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const REPLIES: &str = "messages.getReplies";
const SAVED: &str = "messages.getSavedHistory";
const SEARCH: &str = "messages.search";
const LOCATIONS: &str = "messages.getRecentLocations";
const METHODS: [&str; 5] = [HISTORY, REPLIES, SAVED, SEARCH, LOCATIONS];
const SELF: i64 = 1000;
const FRIEND: i64 = 41;
const GROUP: i64 = (1 << 32) | 72;
const NEWS: i64 = (2 << 32) | 63;
const FORUM: i64 = (2 << 32) | 64;
const DIRECT: i64 = (2 << 32) | 65;
const COMMUNITY: i64 = (2 << 32) | 66;
const HIDDEN: i64 = 55;
const MAX: i32 = i32::MAX;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    match peer >> 32 {
        0 => [words(&[0xdde8a54c]), long(raw), long(raw + 1000)].concat(),
        1 => [words(&[0x35a95cb9]), long(raw)].concat(),
        _ => [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat(),
    }
}

struct Window {
    offset: i32,
    add: i32,
    max: i32,
    min: i32,
}

impl Window {
    fn bytes(&self, limit: i32) -> Bytes {
        ints(&[self.offset, 0, self.add, limit, self.max, self.min, 0, 0])
    }
}

fn window(offset: i32, add: i32, max: i32, min: i32) -> Window {
    Window {
        offset,
        add,
        max,
        min,
    }
}

fn history(peer: i64, at: Window) -> Bytes {
    [words(&[0x4423e6c5]), input(peer), at.bytes(20)].concat()
}

fn replies(peer: i64, thread: i32, at: Window) -> Bytes {
    [
        words(&[0x22ddd30c]),
        input(peer),
        ints(&[thread]),
        at.bytes(20),
    ]
    .concat()
}

fn saved(parent: Option<i64>, peer: i64, at: Window) -> Bytes {
    let mut bytes = words(&[0x998ab009, u32::from(parent.is_some())]);
    if let Some(parent) = parent {
        bytes.extend(input(parent));
    }
    [bytes, input(peer), at.bytes(20)].concat()
}

struct Search {
    peer: i64,
    saved: Option<i64>,
    reaction: Option<&'static str>,
    thread: Option<i32>,
    filter: u32,
}

impl Search {
    fn bytes(&self, at: Window) -> Bytes {
        let flags = u32::from(self.saved.is_some()) << 2
            | u32::from(self.reaction.is_some()) << 3
            | u32::from(self.thread.is_some()) << 1;
        let mut bytes = [words(&[0x29ee847a, flags]), input(self.peer), words(&[0])].concat();
        if let Some(saved) = self.saved {
            bytes.extend(input(saved));
        }
        if let Some(reaction) = self.reaction {
            let mut emoji = vec![u8::try_from(reaction.len()).unwrap()];
            emoji.extend_from_slice(reaction.as_bytes());
            emoji.resize(emoji.len().next_multiple_of(4), 0);
            bytes.extend(vector(&[[words(&[0x1b2286b8]), emoji].concat()]));
        }
        if let Some(thread) = self.thread {
            bytes.extend(ints(&[thread]));
        }
        bytes.extend(words(&[self.filter, 0, 0]));
        bytes.extend(ints(&[at.offset, at.add, 20, at.max, at.min, 0, 0]));
        bytes
    }
}

fn search(peer: i64, filter: u32) -> Search {
    Search {
        peer,
        saved: None,
        reaction: None,
        thread: None,
        filter,
    }
}

fn empty_page() -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_fill", &[input])
        .pop()
        .unwrap()
}

fn peers() -> Value {
    json!([
        {"id": SELF, "kind": "user"},
        {"id": FRIEND, "kind": "user"},
        {"id": 42, "kind": "user"},
        {"id": HIDDEN, "kind": "user", "hash": false},
        {"id": GROUP, "kind": "group"},
        {"id": NEWS, "kind": "channel"},
        {"id": FORUM, "kind": "forum"},
        {"id": DIRECT, "kind": "monoforum"},
        {"id": COMMUNITY, "kind": "community"},

    ])
}

fn up(from: i32, to: i32) -> Value {
    json!(["range", from, to])
}

fn around(id: i32) -> Value {
    json!(["around", id])
}

struct Case {
    fill: Value,
    method: &'static str,
    request: Bytes,
    closed: [i32; 2],
}

fn check_requests(cases: Vec<Case>) {
    let script: Vec<Bytes> = vec![empty_page(); cases.len()];
    let replies: serde_json::Map<String, Value> = METHODS
        .iter()
        .map(|method| ((*method).to_owned(), json!(script)))
        .collect();
    let fills: Vec<_> = cases.iter().map(|case| case.fill.clone()).collect();
    let actual = run(
        json!({"peers": peers(), "replies": replies, "methods": METHODS,
        "fills": fills}),
    );
    let results = actual["fills"].as_array().unwrap();
    assert_eq!(results.len(), cases.len());
    for (index, (case, result)) in cases.iter().zip(results).enumerate() {
        let range = json!([case.closed]);
        assert_eq!(
            result,
            &json!({
                "result": {"removed": range, "strict": [], "peer": null, "thread": null, "ids": []},
                "requests": {(case.method): [case.request]},
            }),
            "case {index}: {}",
            case.fill
        );
    }
}

fn fill(peer: i64, direction: Value) -> Value {
    json!({"peer": peer, "direction": direction, "count": 20})
}

fn with(mut fill: Value, key: &str, value: Value) -> Value {
    fill[key] = value;
    fill
}

#[test]
fn plain_and_thread_fills_bound_their_requests_by_direction() {
    let case = |fill, method, request, closed| Case {
        fill,
        method,
        request,
        closed,
    };
    let thread = |peer, direction| with(fill(peer, direction), "thread", json!(5));
    let saved_thread = |peer, direction| with(fill(peer, direction), "thread", json!(42));
    let from_channel =
        |direction| json!({"fromChannel": [NEWS, 7], "direction": direction, "count": 20});
    check_requests(vec![
        case(
            fill(FRIEND, up(10, 30)),
            HISTORY,
            history(FRIEND, window(9, -20, 31, 9)),
            [10, 30],
        ),
        case(
            fill(GROUP, up(1, MAX)),
            HISTORY,
            history(GROUP, window(1, -20, MAX, 0)),
            [1, MAX - 1],
        ),
        case(
            fill(NEWS, up(30, 10)),
            HISTORY,
            history(NEWS, window(31, 0, 31, 10)),
            [10, 30],
        ),
        case(
            fill(NEWS, up(MAX, 1)),
            HISTORY,
            history(NEWS, window(MAX, 0, MAX, 0)),
            [1, MAX - 1],
        ),
        case(
            fill(FRIEND, around(15)),
            HISTORY,
            history(FRIEND, window(15, -10, MAX, 0)),
            [1, MAX - 1],
        ),
        case(
            thread(FORUM, up(10, 30)),
            REPLIES,
            replies(FORUM, 5, window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            thread(FORUM, up(30, 10)),
            REPLIES,
            replies(FORUM, 5, window(31, 0, 31, 10)),
            [10, 30],
        ),
        case(
            thread(FORUM, around(15)),
            REPLIES,
            replies(FORUM, 5, window(15, -10, MAX, 1)),
            [1, MAX - 1],
        ),
        case(
            from_channel(up(1, MAX)),
            REPLIES,
            replies(NEWS, 7, window(1, -20, MAX, 0)),
            [1, MAX - 1],
        ),
        case(
            saved_thread(SELF, up(10, 30)),
            SAVED,
            saved(None, 42, window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            saved_thread(DIRECT, up(30, 10)),
            SAVED,
            saved(Some(DIRECT), 42, window(31, 0, 31, 10)),
            [10, 30],
        ),
        case(
            saved_thread(DIRECT, around(15)),
            SAVED,
            saved(Some(DIRECT), 42, window(15, -10, MAX, 1)),
            [1, MAX - 1],
        ),
    ]);
}

#[test]
fn tag_reaction_and_location_fills_carry_their_filters_and_thread_scopes() {
    let case = |fill, request: Bytes, closed| Case {
        fill,
        method: SEARCH,
        request,
        closed,
    };
    let tag = |fill: Value, raw: u32| with(fill, "space", json!(["tag", raw]));
    let reaction =
        |fill: Value, regular: Value| with(fill, "space", json!(["reaction", "👍", regular]));
    let in_thread = |fill: Value, thread: i64| with(fill, "thread", json!(thread));
    let filters: [(u32, u32); 12] = [
        (1 << 0, 0x56e9f0e4),
        (1 << 1, 0x9eddf188),
        (1 << 2, 0x3751b49e),
        (1 << 3, 0x7ef0dd87),
        (1 << 4, 0x7a7c17a4),
        (1 << 7, 0xffc86587),
        (1 << 8, 0x9609a51c),
        (1 << 9, 0x9fc00e65),
        (1 << 10, 0x1bb00451),
        (1 << 12, 0x50f5c392),
        (1 << 13, 0xb549da53),
        (1 << 14, 0xfa2bc90a),
    ];
    let mut cases: Vec<Case> = filters
        .iter()
        .map(|(raw, filter)| {
            case(
                tag(fill(NEWS, around(15)), *raw),
                search(NEWS, *filter).bytes(window(15, -10, MAX, 1)),
                [1, MAX - 1],
            )
        })
        .collect();
    let scoped = |peer, saved, reaction, thread, filter| Search {
        peer,
        saved,
        reaction,
        thread,
        filter,
    };
    cases.extend([
        case(
            tag(fill(FRIEND, up(10, 30)), 1 << 8),
            search(FRIEND, 0x9609a51c).bytes(window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            tag(fill(FRIEND, up(30, 10)), 1 << 9),
            search(FRIEND, 0x9fc00e65).bytes(window(31, 0, 31, 10)),
            [10, 30],
        ),
        case(
            tag(in_thread(fill(FORUM, up(10, 30)), 5), 1 << 1),
            scoped(FORUM, None, None, Some(5), 0x9eddf188).bytes(window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            tag(in_thread(fill(DIRECT, up(10, 30)), 42), 1 << 1),
            scoped(DIRECT, Some(42), None, None, 0x9eddf188).bytes(window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            reaction(fill(SELF, up(10, 30)), json!(null)),
            scoped(SELF, None, Some("👍"), None, 0x57e2f66c).bytes(window(9, -20, 30, 9)),
            [10, 30],
        ),
        case(
            reaction(fill(SELF, up(30, 10)), json!(1 << 8)),
            scoped(SELF, None, Some("👍"), None, 0x9609a51c).bytes(window(31, 0, 31, 10)),
            [10, 30],
        ),
        case(
            reaction(in_thread(fill(SELF, around(15)), 42), json!(null)),
            scoped(SELF, Some(42), Some("👍"), None, 0x57e2f66c).bytes(window(15, -10, MAX, 1)),
            [1, MAX - 1],
        ),
        case(
            reaction(in_thread(fill(FORUM, around(15)), 5), json!(null)),
            scoped(FORUM, None, Some("👍"), Some(5), 0x57e2f66c).bytes(window(15, -10, MAX, 1)),
            [1, MAX - 1],
        ),
        Case {
            fill: tag(fill(FRIEND, up(10, 30)), 1 << 6),
            method: LOCATIONS,
            request: [words(&[0x702a40e0]), input(FRIEND), ints(&[20, 0, 0])].concat(),
            closed: [1, MAX - 1],
        },
    ]);
    check_requests(cases);
}

#[test]
fn oversized_counts_are_clamped_and_unreachable_peers_answer_empty_without_requests() {
    let nothing = json!({"removed": [], "strict": [], "peer": null, "thread": null, "ids": []});
    let closed =
        json!({"removed": [[10, 30]], "strict": [], "peer": null, "thread": null, "ids": []});
    let actual = run(json!({
        "peers": peers(),
        "replies": {(HISTORY): [empty_page()]},
        "methods": METHODS,
        "fills": [
            {"peer": 99, "direction": up(10, 30), "count": 20},
            {"peer": (3_i64 << 32) | 9, "direction": up(10, 30), "count": 20},
            {"peer": COMMUNITY, "direction": up(10, 30), "count": 20},
            {"peer": FRIEND, "direction": up(10, 30), "count": 500},
        ],
        "watch": [COMMUNITY, FRIEND, NEWS],
    }));
    let mut clamped = history(FRIEND, window(9, -100, 31, 9));
    let limit = clamped.len() - 20;
    clamped[limit..limit + 4].copy_from_slice(&100_i32.to_le_bytes());
    let holes = json!([[1, 9], [31, MAX - 1]]);
    assert_eq!(
        actual,
        json!({
            "fills": [
                {"result": nothing, "requests": {}},
                {"result": nothing, "requests": {}},
                {"result": closed, "requests": {}},
                {"result": closed, "requests": {(HISTORY): [clamped]}},
            ],
            "peers": [
                {"rows": [], "holes": holes, "anchor": null},
                {"rows": [], "holes": holes, "anchor": null},
                {"rows": [], "holes": [[1, MAX - 1]], "anchor": null},
            ],
        })
    );
}
