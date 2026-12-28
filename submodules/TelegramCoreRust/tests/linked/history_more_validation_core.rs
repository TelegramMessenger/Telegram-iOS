use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const SEARCH: &str = "messages.search";
const CONFIRM: &str = "channels.getMessages";
const METHODS: [&str; 6] = [HISTORY, SEARCH, CONFIRM, REPLIES, SCHEDULED, QUICK];
const NEWS: i64 = (2 << 32) | 63;
const QUIET: i64 = (2 << 32) | 67;
const URL: u32 = 1 << 3;
const URL_FILTER: u32 = 0x7ef0_dd87;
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
    crate::common::batch("linked-history_more_validation_core", &[input])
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

fn requests(step: &Value, method: &str) -> Vec<Bytes> {
    let mut sent: Vec<Bytes> =
        serde_json::from_value(step["requests"][method].clone()).unwrap_or_default();
    sent.sort();
    sent
}

fn stamped(id: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": 20, "version": 1})
}

fn unique(actual: &Value, method: &str) -> Vec<Bytes> {
    let mut sent = Vec::new();
    for step in actual["steps"].as_array().unwrap() {
        for request in requests(step, method) {
            if !sent.contains(&request) {
                sent.push(request);
            }
        }
    }
    sent
}

fn slice_answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x5f20_6716, 0]),
        ints(&[9]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn edited(chat: i64, id: i32, date: i32) -> Bytes {
    Message {
        id,
        edited: Some(date),
        link: false,
    }
    .bytes(chat)
}

fn plain(chat: i64, id: i32) -> Bytes {
    message(id).bytes(chat)
}

fn linked(chat: i64, id: i32) -> Bytes {
    Message {
        id,
        edited: None,
        link: true,
    }
    .bytes(chat)
}

fn kept(id: i32, pts: i32, version: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": pts, "version": version})
}

fn asked(ids: &[i32]) -> Bytes {
    history(NEWS, ids, plain_hash(ids))
}

fn news(ids: &[i32], input: Value) -> Value {
    let posts: Vec<_> = ids.iter().map(|id| post(NEWS, *id, None)).collect();
    run(with(
        json!({
            "core": true,
            "peers": peers(),
            "states": [[NEWS, 20, 10]],
            "messages": posts,
            "methods": METHODS,
            "watch": [NEWS],
        }),
        input,
    ))
}

#[test]
fn a_tagged_thread_view_searches_its_topic_for_the_tagged_member_only() {
    let member = |id: i32, tags: u32| {
        with(
            post(NEWS, id, None),
            json!({"tags": tags, "group": 77, "thread": 7}),
        )
    };
    let search = [
        words(&[0x29ee_847a, 2]),
        input(NEWS),
        words(&[0]),
        ints(&[7]),
        words(&[URL_FILTER, 0, 0]),
        ints(&[9, 0, 1, 9, 7]),
        plain_hash(&[8]).to_le_bytes().to_vec(),
    ]
    .concat();
    let actual = run(json!({
        "core": true,
        "peers": peers(),
        "states": [[NEWS, 20, 10]],
        "messages": [member(8, URL), member(9, 0)],
        "routes": {SEARCH: [[search, answer(&[linked(NEWS, 8)])]]},
        "methods": METHODS,
        "steps": [
            {
                "view": {"view": 1, "peer": NEWS, "thread": 7, "tag": URL, "grouped": true},
                "awaitRows": [[NEWS, 8, 1]],
            },
            {"drop": 1},
        ],
        "watch": [NEWS],
    }));
    assert_eq!(actual["steps"][0]["entries"], json!([8, 9]));
    assert_eq!(unique(&actual, SEARCH), vec![search]);
    let rows = actual["peers"][0].as_array().unwrap();
    assert_eq!(rows[1]["text"], json!("local 9"));
    assert_eq!(rows[1]["version"], Value::Null);
}

#[test]
fn a_page_is_written_over_stored_posts_by_edit_date_and_adds_unseen_ones() {
    let request = asked(&[1, 2, 3]);
    let page = slice_answer(&[
        edited(NEWS, 1, 500),
        plain(NEWS, 2),
        edited(NEWS, 3, 400),
        plain(NEWS, 4),
    ]);
    let hash = hash(&[(3, 400, false), (2, 102, false), (1, 400, false)]);
    let request_with_edits = history(NEWS, &[1, 2, 3], hash);
    let actual = news(
        &[1, 2, 3],
        json!({
            "messages": [
                with(post(NEWS, 1, None), json!({"edited": 400, "live": true})),
                with(post(NEWS, 2, None), json!({"forwarded": true})),
                with(post(NEWS, 3, None), json!({"edited": 400})),
            ],
            "routes": {HISTORY: [[request_with_edits, page], [request, page]]},
            "steps": [
                {
                    "view": {"view": 1, "peer": NEWS},
                    "awaitRows": [[NEWS, 1, 1], [NEWS, 2, 1], [NEWS, 3, 1], [NEWS, 4, 0]],
                },
                {"drop": 1},
            ],
        }),
    );
    assert_eq!(unique(&actual, HISTORY), vec![request_with_edits]);
    let rows = actual["peers"][0].as_array().unwrap();
    assert_eq!(
        rows[0],
        json!({"id": 1, "text": "m1", "edited": 500, "live": true, "thread": 1, "version": 1})
    );
    assert_eq!(
        rows[1],
        json!({"id": 2, "text": "local 2", "forwarded": [9, "s"], "version": 1})
    );
    assert_eq!(
        rows[2],
        json!({"id": 3, "text": "local 3", "edited": 400, "version": 1})
    );
    assert_eq!(rows[3], json!({"id": 4, "text": "m4", "thread": 1}));
}

fn confirmation(reply: Value, wait: Value) -> (Vec<Bytes>, Vec<Bytes>, Value) {
    let page = channel_answer(20, NEWS, &[message(3), message(2)]);
    let mut step = view(1, NEWS);
    step.as_object_mut()
        .unwrap()
        .extend(wait.as_object().unwrap().clone());
    let actual = news(
        &[1, 2, 3],
        json!({
            "replies": {HISTORY: [page], CONFIRM: [reply]},
            "steps": [step, {"drop": 1}],
        }),
    );
    (
        unique(&actual, HISTORY),
        unique(&actual, CONFIRM),
        actual["peers"][0].clone(),
    )
}

#[test]
fn a_post_the_page_leaves_out_is_written_from_the_confirmation_and_stamped() {
    let found = Message {
        edited: Some(450),
        ..message(1)
    };
    let (history, confirmed, rows) = confirmation(
        json!(channel_answer(21, NEWS, &[found])),
        json!({"awaitRows": [[NEWS, 1, 2], [NEWS, 2, 1], [NEWS, 3, 1]]}),
    );
    assert_eq!(history, vec![asked(&[1, 2, 3])]);
    assert_eq!(confirmed, vec![confirm(NEWS, &[1])]);
    assert_eq!(
        rows,
        json!([
            {"id": 1, "text": "m1", "edited": 450, "pts": 20, "thread": 1, "version": 2},
            kept(2, 20, 1),
            kept(3, 20, 1),
        ])
    );
}

#[test]
fn a_confirmation_that_reports_the_post_gone_deletes_it() {
    let (_, confirmed, rows) = confirmation(
        json!(slice_answer(&[gone(NEWS, 1)])),
        json!({"awaitGone": [[NEWS, 1]]}),
    );
    assert_eq!(confirmed, vec![confirm(NEWS, &[1])]);
    assert_eq!(rows, json!([kept(2, 20, 1), kept(3, 20, 1)]));
}

#[test]
fn an_unmodified_confirmation_leaves_the_left_out_post_as_it_was() {
    let (_, confirmed, rows) = confirmation(
        json!(not_modified()),
        json!({"awaitRows": [[NEWS, 2, 1], [NEWS, 3, 1]]}),
    );
    assert_eq!(confirmed, vec![confirm(NEWS, &[1])]);
    assert_eq!(
        rows,
        json!([{"id": 1, "text": "local 1"}, kept(2, 20, 1), kept(3, 20, 1)])
    );
}

#[test]
fn a_failed_confirmation_deletes_nothing() {
    let (_, confirmed, rows) = confirmation(
        json!("CHANNEL_PRIVATE"),
        json!({"await": {CONFIRM: 1}, "quiet": 0.6}),
    );
    assert_eq!(confirmed, vec![confirm(NEWS, &[1])]);
    assert_eq!(rows[0], json!({"id": 1, "text": "local 1"}));
}

#[test]
fn a_post_the_confirmation_returns_without_the_tag_loses_only_the_tag() {
    let tagged = |id: i32| with(post(NEWS, id, None), json!({"tags": URL}));
    let actual = news(
        &[],
        json!({
            "messages": [tagged(1), tagged(2)],
            "replies": {
                SEARCH: [channel_answer(20, NEWS, &[Message { id: 2, edited: None, link: true }])],
                CONFIRM: [answer(&[plain(NEWS, 1)])],
            },
            "steps": [
                {
                    "view": {"view": 1, "peer": NEWS, "tag": URL},
                    "awaitRows": [[NEWS, 1, 1], [NEWS, 2, 1]],
                },
                {"drop": 1},
            ],
        }),
    );
    assert_eq!(unique(&actual, CONFIRM), vec![confirm(NEWS, &[1])]);
    let rows = actual["peers"][0].as_array().unwrap();
    assert_eq!(rows[0], kept(1, 20, 1));
    assert_eq!(
        rows[1],
        json!({"id": 2, "text": "local 2", "pts": 20, "tags": URL, "version": 1})
    );
}

#[test]
fn an_unmodified_page_stamps_forwarded_posts_without_losing_the_header() {
    let actual = news(
        &[],
        json!({
            "messages": [with(post(NEWS, 1, None), json!({"forwarded": true}))],
            "replies": {HISTORY: [not_modified()]},
            "steps": [
                {"view": {"view": 1, "peer": NEWS}, "awaitRows": [[NEWS, 1, 1]]},
                {"drop": 1},
            ],
        }),
    );
    assert_eq!(unique(&actual, HISTORY), vec![asked(&[1])]);
    assert_eq!(
        actual["peers"],
        json!([[{"id": 1, "text": "local 1", "pts": 20, "forwarded": [9, "s"], "version": 1}]])
    );
}

#[test]
fn a_batch_of_a_chat_that_is_not_stored_is_never_sent() {
    let actual = run(json!({
        "core": true,
        "peers": [{"id": NEWS, "kind": "channel"}],
        "states": [[NEWS, 20, 10], [QUIET, 20, 10]],
        "messages": [post(QUIET, 1, None), post(NEWS, 1, None)],
        "replies": {HISTORY: [not_modified()]},
        "methods": METHODS,
        "steps": [
            view(1, QUIET),
            {"view": {"view": 2, "peer": NEWS}, "awaitRows": [[NEWS, 1, 1]]},
        ],
        "watch": [QUIET],
    }));
    assert_eq!(unique(&actual, HISTORY), vec![asked(&[1])]);
    assert_eq!(actual["peers"], json!([[{"id": 1, "text": "local 1"}]]));
}

#[test]
fn a_failed_page_request_is_asked_again_by_the_machine() {
    let actual = news(
        &[1],
        json!({
            "replies": {HISTORY: ["CHANNEL_PRIVATE", not_modified()]},
            "steps": [{"view": {"view": 1, "peer": NEWS}, "awaitRows": [[NEWS, 1, 1]]}],
        }),
    );
    assert_eq!(
        requests(&actual["steps"][0], HISTORY),
        vec![asked(&[1]), asked(&[1])]
    );
    assert_eq!(actual["peers"], json!([[kept(1, 20, 1)]]));
}

#[test]
fn a_hole_added_over_the_run_while_asked_drops_the_page_and_asks_again() {
    let actual = news(
        &[1, 2],
        json!({
            "steps": [{
                "view": {"view": 1, "peer": NEWS},
                "hold": {
                    "method": HISTORY,
                    "reply": channel_answer(20, NEWS, &[Message { id: 1, edited: Some(9), link: false }, message(2)]),
                    "then": [not_modified()],
                    "during": [{"hole": [NEWS, 1, 2]}],
                },
                "awaitRows": [[NEWS, 1, 1], [NEWS, 2, 1]],
            }],
        }),
    );
    assert_eq!(
        requests(&actual["steps"][0], HISTORY),
        vec![asked(&[1, 2]), asked(&[1, 2])]
    );
    assert_eq!(actual["peers"], json!([[kept(1, 20, 1), kept(2, 20, 1)]]));
}

#[test]
fn a_page_overtaken_by_another_process_is_dropped_and_asked_again() {
    let actual = news(
        &[1, 2],
        json!({
            "steps": [{
                "view": {"view": 1, "peer": NEWS},
                "hold": {
                    "method": HISTORY,
                    "reply": channel_answer(20, NEWS, &[message(2), message(1)]),
                    "then": [channel_answer(21, NEWS, &[message(1)])],
                    "during": [{"external": [{"delete": [NEWS, 2]}, {"state": [NEWS, 21, 10]}]}],
                },
                "awaitRows": [[NEWS, 1, 1]],
            }],
        }),
    );
    assert_eq!(
        actual["steps"][0]["requests"][HISTORY],
        json!([asked(&[1, 2]), history(NEWS, &[1, 2], plain_hash(&[1]))])
    );
    assert_eq!(actual["peers"], json!([[kept(1, 21, 1)]]));
}

#[test]
fn a_page_older_than_the_deletion_record_is_not_written() {
    let stale = Message {
        edited: Some(9),
        ..message(1)
    };
    let actual = news(
        &[1],
        json!({
            "replies": {HISTORY: [channel_answer(20, NEWS, &[stale]), not_modified()]},
            "steps": [
                {
                    "view": {"view": 1, "peer": NEWS},
                    "stale": true,
                    "await": {HISTORY: 1},
                    "quiet": 1.5,
                },
                {"awaitRows": [[NEWS, 1, 1]]},
            ],
        }),
    );
    assert_eq!(unique(&actual, HISTORY), vec![asked(&[1])]);
    assert_eq!(actual["peers"], json!([[kept(1, 20, 1)]]));
}
