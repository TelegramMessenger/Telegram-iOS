use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const SEARCH: &str = "messages.search";
const CONFIRM: &str = "channels.getMessages";
const METHODS: [&str; 6] = [HISTORY, SEARCH, CONFIRM, REPLIES, SCHEDULED, QUICK];
const NEWS: i64 = (2 << 32) | 63;
const QUIET: i64 = (2 << 32) | 67;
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
    crate::common::batch("linked-history_validation_core", &[input])
        .pop()
        .unwrap()
}

fn with(mut value: Value, extra: Value) -> Value {
    value
        .as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    value
}

const REPLIES: &str = "messages.getReplies";
const SCHEDULED: &str = "messages.getScheduledHistory";
const QUICK: &str = "messages.getQuickReplyMessages";
const SELF: i64 = 1000;

const PHOTO: u32 = 1 << 8;
const PHOTOS_FILTER: u32 = 0x9609a51c;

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

fn replies(peer: i64, thread: i32, ids: &[i32], hash: u64) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x22ddd30c]),
        input(peer),
        ints(&[thread, last, 0, -1, count, last + 1, first - 1]),
        hash.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn requests(step: &Value, method: &str) -> Vec<Bytes> {
    let mut sent: Vec<Bytes> =
        serde_json::from_value(step["requests"][method].clone()).unwrap_or_default();
    sent.sort();
    sent
}

fn sorted(mut expected: Vec<Bytes>) -> Vec<Bytes> {
    expected.sort();
    expected
}

fn methods(step: &Value) -> Vec<String> {
    let mut names: Vec<_> = step["requests"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect();
    names.sort();
    names
}

fn stamped(id: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": 20, "version": 1})
}

#[test]
fn a_channel_view_hands_its_stale_runs_to_the_history_machine() {
    let posts: Vec<_> = [1, 2, 3, 4, 5]
        .iter()
        .map(|id| post(NEWS, *id, (*id == 3).then_some(10)))
        .collect();
    let low = history(NEWS, &[1, 2], plain_hash(&[1, 2]));
    let high = history(NEWS, &[4, 5], plain_hash(&[4, 5]));
    let edited = Message {
        edited: Some(7),
        ..message(5)
    };
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10]],
        "messages": posts,
        "routes": {
            HISTORY: [
                [low, channel_answer(20, NEWS, &[message(2)])],
                [high, channel_answer(20, NEWS, &[edited, message(4)])],
            ],
            CONFIRM: [[confirm(NEWS, &[1]), answer(&[gone(NEWS, 1)])]],
        },
        "methods": METHODS,
        "steps": [
            awaiting(
                awaiting(
                    awaiting(
                        awaiting(view(1, NEWS), "await", json!({HISTORY: 2, CONFIRM: 1})),
                        "awaitGone", json!([[NEWS, 1]]),
                    ),
                    "awaitPts", json!([[NEWS, 2, 20], [NEWS, 4, 20], [NEWS, 5, 20]]),
                ),
                "quiet", json!(1.0),
            ),
            awaiting(view(1, NEWS), "quiet", json!(0.5)),
        ],
        "watch": [NEWS],
    }));
    let steps = &actual["steps"];
    assert_eq!(steps[0]["entries"], json!([1, 2, 3, 4, 5]));
    assert_eq!(methods(&steps[0]), [CONFIRM, HISTORY]);
    assert_eq!(requests(&steps[0], HISTORY), sorted(vec![low, high]));
    assert_eq!(requests(&steps[0], CONFIRM), [confirm(NEWS, &[1])]);
    assert_eq!(steps[1], json!({"entries": [2, 3, 4, 5], "requests": {}}));
    assert_eq!(
        actual["peers"],
        json!([[
            stamped(2),
            {"id": 3, "text": "local 3", "pts": 10},
            stamped(4),
            {"id": 5, "text": "m5", "pts": 20, "edited": 7, "thread": 1, "version": 1},
        ]])
    );
}

#[test]
fn a_batch_still_in_flight_is_kept_and_only_new_posts_form_another() {
    let first = history(NEWS, &[1, 2], plain_hash(&[1, 2]));
    let next = history(NEWS, &[3], plain_hash(&[3]));
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10]],
        "messages": [post(NEWS, 1, None), post(NEWS, 2, None)],
        "routes": {HISTORY: [[next, channel_answer(20, NEWS, &[message(3)])]]},
        "methods": METHODS,
        "steps": [
            awaiting(awaiting(view(1, NEWS), "hold", json!({
                "method": HISTORY,
                "reply": channel_answer(20, NEWS, &[message(2), message(1)]),
                "during": [{"store": post(NEWS, 3, None)}, view(1, NEWS)],
            })), "awaitPts", json!([[NEWS, 3, 20]])),
        ],
        "watch": [NEWS],
    }));
    assert_eq!(
        actual["steps"],
        json!([{"entries": [1, 2], "requests": {HISTORY: [first, next]}}])
    );
    assert_eq!(
        actual["peers"],
        json!([[stamped(1), stamped(2), stamped(3)]])
    );
}

#[test]
fn a_dropped_view_forgets_its_batches_and_cuts_the_run_afresh() {
    let first = history(NEWS, &[1, 2], plain_hash(&[1, 2]));
    let whole = history(NEWS, &[1, 2, 3], plain_hash(&[1, 2, 3]));
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10]],
        "messages": [post(NEWS, 1, None), post(NEWS, 2, None)],
        "routes": {HISTORY: [[whole, channel_answer(20, NEWS, &[message(3), message(2), message(1)])]]},
        "methods": METHODS,
        "steps": [
            awaiting(awaiting(view(1, NEWS), "hold", json!({
                "method": HISTORY,
                "reply": channel_answer(20, NEWS, &[message(2), message(1)]),
                "during": [{"drop": 1}, {"store": post(NEWS, 3, None)}, view(1, NEWS)],
            })), "awaitPts", json!([[NEWS, 3, 20]])),
            {"drop": 2},
            {"drop": 1},
        ],
        "watch": [NEWS],
    }));
    assert_eq!(
        actual["steps"],
        json!([
            {"entries": [1, 2], "requests": {HISTORY: [first, whole]}},
            {"requests": {}},
            {"requests": {}},
        ])
    );
    assert_eq!(
        actual["peers"],
        json!([[
            with(stamped(1), json!({"version": 2})),
            with(stamped(2), json!({"version": 2})),
            stamped(3),
        ]])
    );
}

#[test]
fn runs_longer_than_sixty_four_posts_are_cut_into_blocks_for_the_machine() {
    let posts: Vec<_> = (1..=70).map(|id| post(NEWS, id, None)).collect();
    let low: Vec<i32> = (1..=64).collect();
    let high: Vec<i32> = (65..=70).collect();
    let low_request = history(NEWS, &low, plain_hash(&low));
    let high_request = history(NEWS, &high, plain_hash(&high));
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10]],
        "messages": posts,
        "routes": {HISTORY: [
            [low_request, not_modified()],
            [high_request, not_modified()],
        ]},
        "methods": METHODS,
        "steps": [
            awaiting(
                awaiting(
                    awaiting(view(1, NEWS), "await", json!({HISTORY: 2})),
                    "awaitPts", json!([[NEWS, 1, 20], [NEWS, 70, 20]]),
                ),
                "quiet", json!(1.0),
            ),
        ],
        "watch": [NEWS],
    }));
    assert_eq!(methods(&actual["steps"][0]), [HISTORY]);
    assert_eq!(
        requests(&actual["steps"][0], HISTORY),
        sorted(vec![low_request, high_request])
    );
    let expected: Vec<_> = (1..=70).map(stamped).collect();
    assert_eq!(actual["peers"], json!([expected]));
}

#[test]
fn thread_and_tagged_views_key_their_batches_by_thread_and_filter() {
    let thread_post = |id: i32| with(post(NEWS, id, None), json!({"thread": 7}));
    let photo = |id: i32| with(post(QUIET, id, None), json!({"tags": PHOTO}));
    let thread_request = replies(NEWS, 7, &[8, 9], plain_hash(&[8, 9]));
    let photo_request = search(QUIET, PHOTOS_FILTER, &[2, 4], plain_hash(&[2, 4]));
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10], [QUIET, 20, 10]],
        "messages": [
            thread_post(8), thread_post(9),
            photo(2), post(QUIET, 3, None), photo(4),
        ],
        "methods": METHODS,
        "steps": [
            awaiting(
                json!({"view": {"view": 1, "peer": NEWS, "thread": 7}}),
                "await",
                json!({REPLIES: 1}),
            ),
            awaiting(
                json!({"view": {"view": 2, "peer": QUIET, "tag": PHOTO}}),
                "await",
                json!({SEARCH: 1}),
            ),
        ],
    }));
    assert_eq!(
        actual["steps"],
        json!([
            {"entries": [8, 9], "requests": {REPLIES: [thread_request]}},
            {"entries": [2, 4], "requests": {SEARCH: [photo_request]}},
        ])
    );
}

#[test]
fn the_core_path_leaves_scheduled_views_to_the_old_path_whose_minute_covers_quick_replies() {
    let entry = |id: i32, space: &str, extra: Value| {
        with(
            json!({"peer": SELF, "id": id, "date": 500 + id, "space": space}),
            extra,
        )
    };
    let actual = run(json!({
        "core": true,
        "peers": [{"id": SELF, "kind": "user"}],
        "messages": [
            entry(1, "scheduled", json!({})),
            entry(1, "quick", json!({"thread": 7})),
            {"peer": SELF, "id": 2, "date": 502},
        ],
        "replies": {(SCHEDULED): [not_modified()], QUICK: [not_modified()]},
        "methods": METHODS,
        "steps": [
            awaiting(json!({"view": {"view": 1, "peer": SELF, "space": "scheduled"}}), "await", json!({SCHEDULED: 1})),
            awaiting(json!({"view": {"view": 2, "peer": SELF, "space": "quick", "thread": 7}}), "quiet", json!(0.5)),
            awaiting(view(3, SELF), "quiet", json!(0.3)),
        ],
    }));
    assert_eq!(methods(&actual["steps"][0]), [SCHEDULED]);
    assert_eq!(actual["steps"][1], json!({"entries": [1], "requests": {}}));
    assert_eq!(actual["steps"][2], json!({"entries": [2], "requests": {}}));
}

#[test]
fn channel_views_with_nothing_to_validate_are_not_handed_over() {
    let plain = |id: i32, chat: i64, extra: Value| json!({"view": with(json!({"view": id, "peer": chat}), extra)});
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, null]],
        "messages": [
            with(post(NEWS, 6, Some(1)), json!({"tags": 1 << 6})),
            post(QUIET, 6, Some(1)),
        ],
        "methods": METHODS,
        "steps": [
            plain(1, NEWS, json!({"custom": true})),
            plain(2, NEWS, json!({"tag": 1 << 6})),
            plain(3, NEWS, json!({"loading": 6})),
            plain(4, QUIET, json!({})),
            {"drop": 4, "quiet": 0.5},
        ],
        "watch": [NEWS, QUIET],
    }));
    let sent: Vec<_> = actual["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|step| step["requests"].clone())
        .collect();
    assert_eq!(sent, vec![json!({}); 5]);
    assert_eq!(
        actual["peers"],
        json!([
            [{"id": 6, "text": "local 6", "pts": 1, "tags": 1 << 6}],
            [{"id": 6, "text": "local 6", "pts": 1}],
        ])
    );
}
