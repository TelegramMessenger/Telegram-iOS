use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const SEARCH: &str = "messages.search";
const CONFIRM: &str = "channels.getMessages";
const METHODS: [&str; 3] = [HISTORY, SEARCH, CONFIRM];
const NEWS: i64 = (2 << 32) | 63;
const QUIET: i64 = (2 << 32) | 67;
const HIDDEN: i64 = (2 << 32) | 68;
const URL: u32 = 1 << 3;
const PHOTO_FILTER: u32 = 0x7ef0dd87;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn combine(acc: &mut u64, value: u64) {
    *acc ^= *acc >> 21;
    *acc ^= *acc << 35;
    *acc ^= *acc >> 4;
    *acc = acc.wrapping_add(value);
}

fn hash(newest_first: &[(i32, i32, bool)]) -> u64 {
    let mut acc = 0;
    for (id, date, pinned) in newest_first {
        combine(&mut acc, u64::try_from(*id).unwrap());
        if *pinned {
            combine(&mut acc, 1);
        }
        combine(&mut acc, u64::try_from(*date).unwrap());
    }
    acc
}

fn plain_hash(ids: &[i32]) -> u64 {
    let entries: Vec<_> = ids.iter().rev().map(|id| (*id, 100 + id, false)).collect();
    hash(&entries)
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat()
}

fn history(peer: i64, ids: &[i32], hash: u64) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x4423e6c5]),
        input(peer),
        ints(&[last + 1, 0, 0, count, last + 1, first - 1]),
        hash.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn search(peer: i64, filter: u32, ids: &[i32], hash: u64) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x29ee847a, 0]),
        input(peer),
        words(&[0, filter, 0, 0]),
        ints(&[last + 1, 0, count, last + 1, first - 1]),
        hash.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn confirm(peer: i64, ids: &[i32]) -> Bytes {
    let raw = peer & 0xffff_ffff;
    let ids: Vec<_> = ids
        .iter()
        .map(|id| [words(&[0xa676a322]), ints(&[*id])].concat())
        .collect();
    [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(raw),
        long(raw + 2000),
        vector(&ids),
    ]
    .concat()
}

fn peer_bytes(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id & 0xffff_ffff)].concat()
}

#[derive(Default, Clone, Copy)]
struct Message {
    id: i32,
    edited: Option<i32>,
    link: bool,
}

impl Message {
    fn bytes(&self, chat: i64) -> Bytes {
        let flags = u32::from(self.link) << 7 | u32::from(self.edited.is_some()) << 15;
        let mut bytes = [
            words(&[0xf901a47e, flags, 0]),
            ints(&[self.id]),
            peer_bytes(chat),
            ints(&[100 + self.id]),
            text(&format!("m{}", self.id)),
        ]
        .concat();
        if self.link {
            bytes.extend(vector(&[[words(&[0x6ed02538]), ints(&[0, 1])].concat()]));
        }
        if let Some(edited) = self.edited {
            bytes.extend(ints(&[edited]));
        }
        bytes
    }
}

fn message(id: i32) -> Message {
    Message {
        id,
        ..Message::default()
    }
}

fn gone(chat: i64, id: i32) -> Bytes {
    [words(&[0x90a6ca84, 1]), ints(&[id]), peer_bytes(chat)].concat()
}

fn answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn channel_answer(pts: i32, chat: i64, messages: &[Message]) -> Bytes {
    let messages: Vec<_> = messages.iter().map(|m| m.bytes(chat)).collect();
    [
        words(&[0xc776ba4e, 0]),
        ints(&[pts, 50]),
        vector(&messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn not_modified() -> Bytes {
    words(&[0x74535f21, 3])
}

fn peers() -> Value {
    json!([
        {"id": NEWS, "kind": "channel"},
        {"id": QUIET, "kind": "channel"},
        {"id": HIDDEN, "kind": "channel", "hash": false},
    ])
}

fn post(chat: i64, id: i32, pts: Option<i32>) -> Value {
    let mut value = json!({"peer": chat, "id": id, "date": 100 + id});
    if let Some(pts) = pts {
        value["pts"] = json!(pts);
    }
    value
}

fn view(id: i32, chat: i64) -> Value {
    json!({"view": {"view": id, "peer": chat}})
}

fn awaiting(mut step: Value, key: &str, value: Value) -> Value {
    step[key] = value;
    step
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_validation", &[input])
        .pop()
        .unwrap()
}

fn stored(id: i32, pts: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": pts})
}

fn with(mut value: Value, extra: Value) -> Value {
    value
        .as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    value
}

#[test]
fn posts_older_than_the_invalidation_are_revalidated_in_runs_and_stamped() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [
            post(NEWS, 5, Some(10)),
            with(post(NEWS, 6, Some(3)), json!({"live": true})),
            with(post(NEWS, 7, None), json!({"forwarded": true})),
            post(NEWS, 8, Some(12)),
            post(NEWS, 9, Some(9)),
        ],
        "replies": {(HISTORY): [
            channel_answer(20, NEWS, &[message(7), Message { edited: Some(500), ..message(6) }]),
            not_modified(),
        ]},
        "methods": METHODS,
        "steps": [
            awaiting(view(1, NEWS), "awaitPts", json!([[NEWS, 6, 20], [NEWS, 7, 20], [NEWS, 9, 30]])),
            view(1, NEWS),
        ],
        "watch": [NEWS],
    }));
    assert_eq!(
        actual,
        json!({
            "steps": [
                {"entries": [5, 6, 7, 8, 9], "requests": {(HISTORY): [
                    history(NEWS, &[6, 7], plain_hash(&[6, 7])),
                    history(NEWS, &[9], plain_hash(&[9])),
                ]}},
                {"entries": [5, 6, 7, 8, 9], "requests": {}},
            ],
            "peers": [[
                stored(5, 10),
                {"id": 6, "text": "m6", "pts": 20,  "edited": 500, "live": true, "thread": 1, "version": 1},
                {"id": 7, "text": "local 7", "pts": 20, "forwarded": [9, "s"], "version": 1},
                stored(8, 12),
                {"id": 9, "text": "local 9", "pts": 30, "version": 1},
            ]],
        })
    );
}

#[test]
fn left_out_posts_are_deleted_only_when_the_confirmation_finds_them_gone() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, 10]],
        "messages": [
            post(NEWS, 6, Some(1)),
            post(NEWS, 7, Some(1)),
            post(QUIET, 6, Some(1)),
            post(QUIET, 7, Some(1)),
        ],
        "replies": {
            (HISTORY): [
                channel_answer(20, NEWS, &[message(7)]),
                channel_answer(20, QUIET, &[message(7)]),
                channel_answer(21, QUIET, &[]),
            ],
            (CONFIRM): [
                answer(&[gone(NEWS, 6)]),
                "CHANNEL_PRIVATE",
                channel_answer(22, QUIET, &[message(6)]),
            ],
        },
        "methods": METHODS,
        "steps": [
            awaiting(view(1, NEWS), "awaitGone", json!([[NEWS, 6]])),
            awaiting(
                awaiting(view(2, QUIET), "awaitPts", json!([[QUIET, 7, 20]])),
                "quiet", json!(0.2),
            ),
            view(2, QUIET),
            awaiting(
                awaiting(json!({"quiet": 1.2}), "ignored", json!(null)),
                "view", json!(null),
            ),
            awaiting(
                awaiting(view(2, QUIET), "await", json!({(CONFIRM): 3})),
                "quiet", json!(0.3),
            ),
        ],
        "watch": [NEWS, QUIET],
    }));
    let steps = actual["steps"].as_array().unwrap();
    assert_eq!(
        steps
            .iter()
            .map(|step| step["requests"].clone())
            .collect::<Vec<_>>(),
        vec![
            json!({(HISTORY): [history(NEWS, &[6, 7], plain_hash(&[6, 7]))],
                (CONFIRM): [confirm(NEWS, &[6])]}),
            json!({(HISTORY): [history(QUIET, &[6, 7], plain_hash(&[6, 7]))],
                (CONFIRM): [confirm(QUIET, &[6])]}),
            json!({}),
            json!({}),
            json!({(HISTORY): [history(QUIET, &[6], plain_hash(&[6]))],
                (CONFIRM): [confirm(QUIET, &[6])]}),
        ]
    );
    assert_eq!(
        actual["peers"],
        json!([
            [{"id": 7, "text": "local 7", "pts": 20, "version": 1}],
            [stored(6, 1), {"id": 7, "text": "local 7", "pts": 20, "version": 1}],
        ])
    );
}

#[test]
fn tagged_views_search_their_filter_and_untag_instead_of_deleting() {
    let tagged = |id| with(post(NEWS, id, Some(1)), json!({"tags": URL}));
    let tag_view = |id: i32| json!({"view": {"view": id, "peer": NEWS, "tag": URL}});
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [tagged(6), tagged(7), tagged(8), post(NEWS, 9, Some(1))],
        "replies": {
            (SEARCH): [channel_answer(20, NEWS, &[Message { link: true, ..message(8) }])],
            (CONFIRM): [answer(&[gone(NEWS, 6), message(7).bytes(NEWS)])],
        },
        "methods": METHODS,
        "steps": [awaiting(tag_view(1), "awaitPts", json!([[NEWS, 6, 30], [NEWS, 7, 30], [NEWS, 8, 20]]))],
        "watch": [NEWS],
    }));
    let requests = &actual["steps"][0]["requests"];
    assert_eq!(actual["steps"][0]["entries"], json!([6, 7, 8]));
    assert_eq!(
        requests[SEARCH],
        json!([search(
            NEWS,
            PHOTO_FILTER,
            &[6, 7, 8],
            plain_hash(&[6, 7, 8])
        )])
    );
    let confirmed = requests[CONFIRM].as_array().unwrap();
    assert_eq!(confirmed.len(), 1);
    assert!([confirm(NEWS, &[6, 7]), confirm(NEWS, &[7, 6])]
        .iter()
        .any(|expected| confirmed[0] == json!(expected)));
    assert_eq!(
        actual["peers"],
        json!([[
            {"id": 6, "text": "local 6", "pts": 30, "version": 1},
            {"id": 7, "text": "local 7", "pts": 30, "version": 1},
            {"id": 8, "text": "local 8", "pts": 20, "tags": URL, "version": 1},
            stored(9, 1),
        ]])
    );
}

#[test]
fn more_than_sixty_four_posts_are_validated_in_blocks() {
    let posts: Vec<_> = (1..=70).map(|id| post(NEWS, id, Some(1))).collect();
    let first: Vec<i32> = (1..=64).collect();
    let second: Vec<i32> = (65..=70).collect();
    let pinned: Vec<_> = first
        .iter()
        .rev()
        .map(|id| (*id, 100 + id, false))
        .collect();
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": posts,
        "replies": {(HISTORY): [not_modified(), not_modified()]},
        "methods": METHODS,
        "steps": [awaiting(view(1, NEWS), "awaitPts", json!([[NEWS, 1, 30], [NEWS, 70, 30]]))],
    }));
    assert_eq!(
        actual["steps"][0]["requests"],
        json!({(HISTORY): [
            history(NEWS, &first, hash(&pinned)),
            history(NEWS, &second, plain_hash(&second)),
        ]})
    );
}

#[test]
fn an_edited_pinned_post_hashes_its_edit_date_and_pin() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [with(post(NEWS, 6, Some(1)), json!({"edited": 400, "tags": 1 << 10}))],
        "replies": {(HISTORY): [not_modified()]},
        "methods": METHODS,
        "steps": [awaiting(view(1, NEWS), "awaitPts", json!([[NEWS, 6, 30]]))],
    }));
    assert_eq!(
        actual["steps"][0]["requests"],
        json!({(HISTORY): [history(NEWS, &[6], hash(&[(6, 400, true)]))]})
    );
}

#[test]
fn answers_too_old_to_store_or_failed_write_nothing() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, 10]],
        "messages": [post(NEWS, 6, Some(1)), post(QUIET, 6, Some(1))],
        "replies": {(HISTORY): [
            channel_answer(20, NEWS, &[Message { edited: Some(500), ..message(6) }]),
            "CHANNEL_PRIVATE",
        ]},
        "methods": METHODS,
        "steps": [
            awaiting(
                awaiting(
                    awaiting(view(1, NEWS), "stale", json!(true)),
                    "await", json!({(HISTORY): 1}),
                ),
                "quiet", json!(1.5),
            ),
            awaiting(
                awaiting(view(2, QUIET), "await", json!({(HISTORY): 2})),
                "quiet", json!(0.3),
            ),
        ],
        "watch": [NEWS, QUIET],
    }));
    assert_eq!(actual["peers"], json!([[stored(6, 1)], [stored(6, 1)]]));
    assert_eq!(
        actual["steps"][1]["requests"],
        json!({(HISTORY): [history(QUIET, &[6], plain_hash(&[6]))]})
    );
}

#[test]
fn a_post_deleted_while_the_answer_is_on_its_way_stays_deleted() {
    let mut held = view(1, NEWS);
    held["hold"] = json!({
        "method": HISTORY,
        "reply": channel_answer(20, NEWS, &[message(6), message(7)]),
        "during": [{"delete": [NEWS, 6]}],
    });
    held["awaitPts"] = json!([[NEWS, 7, 20]]);
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [post(NEWS, 6, Some(1)), post(NEWS, 7, Some(1))],
        "methods": METHODS,
        "steps": [held],
        "watch": [NEWS],
    }));
    assert_eq!(
        actual["peers"],
        json!([[{"id": 7, "text": "local 7", "pts": 20, "version": 1}]])
    );
}

#[test]
fn views_with_nothing_to_validate_send_no_request() {
    let plain = |id: i32, chat: i64, extra: Value| json!({"view": with(json!({"view": id, "peer": chat}), extra)});
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, null], [HIDDEN, 30, 10]],
        "messages": [
            with(post(NEWS, 6, Some(1)), json!({"tags": 1 << 6})),
            post(QUIET, 6, Some(1)),
            post(HIDDEN, 6, Some(1)),
        ],
        "methods": METHODS,
        "steps": [
            plain(1, NEWS, json!({"custom": true})),
            plain(2, NEWS, json!({"tag": 1 << 6})),
            plain(3, NEWS, json!({"tag": (1 << 3) | (1 << 8)})),
            plain(4, QUIET, json!({})),
            {"drop": 4},
            awaiting(view(5, HIDDEN), "quiet", json!(0.3)),
        ],
        "watch": [NEWS, QUIET, HIDDEN],
    }));
    assert_eq!(
        actual["steps"]
            .as_array()
            .unwrap()
            .iter()
            .map(|step| step["requests"].clone())
            .collect::<Vec<_>>(),
        vec![json!({}); 6]
    );
    assert_eq!(
        actual["peers"],
        json!([
            [with(stored(6, 1), json!({"tags": 1 << 6}))],
            [stored(6, 1)],
            [stored(6, 1)],
        ])
    );
}
