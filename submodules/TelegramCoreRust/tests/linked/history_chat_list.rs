use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const MAX: i32 = i32::MAX;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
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
fn peer(id: i64) -> Bytes {
    let constructor = match id >> 32 {
        0 => 0x59511722,
        1 => 0x36c6019a,
        _ => 0xa2a5371e,
    };
    [words(&[constructor]), long(id & 0xffff_ffff)].concat()
}
fn user(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("Remote"),
    ]
    .concat()
}
fn group(id: i64, deactivated: bool) -> Bytes {
    [
        words(&[0x41cbf256, u32::from(deactivated) << 5]),
        long(id & 0xffff_ffff),
        text("Group"),
        words(&[0x37c1011c, 2, 1, 1]),
    ]
    .concat()
}
fn channel(id: i64, flags: u32) -> Bytes {
    let raw = id & 0xffff_ffff;
    [
        words(&[0x7ad15240, flags | (1 << 13), 0]),
        long(raw),
        long(raw + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}
struct Dialog {
    peer: i64,
    flags: u32,
    top: u32,
    read: [u32; 2],
    unread: [u32; 4],
    mute: Option<u32>,
    pts: Option<u32>,
    draft: Option<(&'static str, u32)>,
    ttl: Option<u32>,
}
fn dialog(peer: i64, top: u32) -> Dialog {
    Dialog {
        peer,
        flags: 0,
        top,
        read: [top, 0],
        unread: [0; 4],
        mute: None,
        pts: None,
        draft: None,
        ttl: None,
    }
}
impl Dialog {
    fn bytes(&self) -> Bytes {
        let flags = self.flags
            | u32::from(self.pts.is_some())
            | u32::from(self.draft.is_some()) << 1
            | u32::from(self.ttl.is_some()) << 5;
        let mut bytes = [words(&[0xfc89f7f3, flags]), peer(self.peer)].concat();
        bytes.extend(words(&[self.top, self.read[0], self.read[1]]));
        bytes.extend(words(&self.unread));
        match self.mute {
            Some(until) => bytes.extend(words(&[0x99622c0c, 4, until])),
            None => bytes.extend(words(&[0x99622c0c, 0])),
        }
        if let Some(pts) = self.pts {
            bytes.extend(words(&[pts]));
        }
        if let Some((draft, date)) = self.draft {
            bytes.extend([words(&[0x9cb1d4fa, 0]), text(draft), words(&[date])].concat());
        }
        if let Some(ttl) = self.ttl {
            bytes.extend(words(&[ttl]));
        }
        bytes
    }
}
fn folder(id: u32, chats: u32, messages: u32) -> Bytes {
    [
        words(&[0x71bd134c, 0, 0xff544e65, 0, id]),
        text("Archive"),
        peer(41),
        words(&[9, chats, 0, messages, 0]),
    ]
    .concat()
}
fn message(chat: i64, id: u32, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer(chat),
        words(&[date]),
        text(body),
    ]
    .concat()
}
struct Page {
    topics: Vec<Bytes>,
    dialogs: Vec<Bytes>,
    messages: Vec<Bytes>,
    chats: Vec<Bytes>,
    users: Vec<Bytes>,
}
impl Page {
    fn body(&self) -> Bytes {
        let topics = if self.topics.is_empty() {
            vec![]
        } else {
            vector(&self.topics)
        };
        [
            topics,
            vector(&self.dialogs),
            vector(&self.messages),
            vector(&self.chats),
            vector(&self.users),
        ]
        .concat()
    }
    fn flags(&self) -> u32 {
        u32::from(!self.topics.is_empty())
    }
    fn all(&self) -> Bytes {
        [words(&[0x2dfdd993, self.flags()]), self.body()].concat()
    }
    fn slice(&self) -> Bytes {
        [words(&[0xd1747044, self.flags(), 40]), self.body()].concat()
    }
    fn pinned(&self) -> Bytes {
        [
            words(&[0xa749f3e5, self.flags()]),
            self.body(),
            words(&[0xa56c2a3e, 1, 2, 3, 4, 0]),
        ]
        .concat()
    }
}
fn page(dialogs: &[Dialog], messages: &[Bytes], chats: &[Bytes], users: &[i64]) -> Page {
    Page {
        topics: vec![],
        dialogs: dialogs.iter().map(Dialog::bytes).collect(),
        messages: messages.to_vec(),
        chats: chats.to_vec(),
        users: users.iter().map(|id| user(*id)).collect(),
    }
}
fn dialogs_request(folder: u32, limit: u32) -> Bytes {
    words(&[0xa0f4cb4f, 2, folder, 0, 0, 0x7f3b18ea, limit, 0, 0])
}
fn pinned_request() -> Bytes {
    words(&[0xd6b94df2, 0])
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_chat_list", &[input])
        .pop()
        .unwrap()
}
fn local(chat: i64, id: i32) -> Value {
    json!({"peer": chat, "id": id, "date": 100 + id})
}

const SEARCH: &str = "messages.search";
const EMPTY: i64 = (MAX as i64) << 32;

fn top_hole(group: i32) -> Value {
    json!({"hole": {"group": group, "index": [EMPTY, 1, MAX - 1]}})
}

const ARCHIVE_LIMIT: u32 = 32;

fn not_modified_dialogs() -> Bytes {
    words(&[0xf0e3_e596, 0])
}

fn lower_request(offset_date: u32, offset_id: u32, user: i64, limit: u32) -> Bytes {
    [
        words(&[0xa0f4_cb4f, 2, 0, offset_date, offset_id, 0xdde8_a54c]),
        long(user),
        long(user + 1000),
        words(&[limit, 0, 0]),
    ]
    .concat()
}

fn archive_request(limit: u32) -> Bytes {
    words(&[0xa0f4_cb4f, 3, 1, 0, 0, 0x7f3b_18ea, limit, 0, 0])
}

fn call(id: u32, date: u32, flags: u32, extra: &[u32]) -> Bytes {
    [
        words(&[0x7a80_0e0a, 1 << 8, id]),
        peer(41),
        peer(41),
        words(&[date, 0x80e1_1a7f, flags]),
        long(777),
        words(extra),
    ]
    .concat()
}

fn search_request(max_date: i32, max_id: i32) -> Bytes {
    [
        words(&[0x29ee_847a, 0, 0x7f3b_18ea, 0, 0x80c9_9768, 0, 0]),
        max_date.to_le_bytes().to_vec(),
        words(&[0, 0, 100]),
        max_id.to_le_bytes().to_vec(),
        words(&[0, 0, 0]),
    ]
    .concat()
}

fn snapshot(ids: &[i32], holes: Value, anchor: Value, list: Value) -> Value {
    json!({"ids": ids, "holes": holes, "anchor": anchor, "list": list, "draft": null,
        "cached": null, "notify": "default"})
}

fn with(mut value: Value, extra: Value) -> Value {
    value
        .as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    value
}

fn user_cache(ttl: Value) -> Value {
    json!({"type": "user", "spam": null, "ttl": ttl})
}

fn channel_cache() -> Value {
    json!({"type": "channel", "ttl": null, "asMessages": "unknown"})
}

#[test]
fn the_top_page_lists_chats_and_the_archive_and_keeps_newer_messages_under_a_hole() {
    let news = CHANNEL | 63;
    let older = CHANNEL | 66;
    let mut muted = dialog(41, 9);
    muted.flags = 1 << 3;
    muted.read = [7, 8];
    muted.unread = [2, 1, 1, 1];
    muted.mute = Some(2_000_000_000);
    muted.draft = Some(("server draft", 500));
    muted.ttl = Some(86400);
    let mut broadcast = dialog(news, 31);
    broadcast.pts = Some(100);
    let mut behind = dialog(older, 12);
    behind.pts = Some(200);
    let mut root = page(
        &[muted, broadcast, behind],
        &[
            message(41, 9, 900, "top"),
            message(news, 31, 800, "post"),
            message(older, 12, 700, "old"),
        ],
        &[channel(news, 1 << 5), channel(older, 1 << 5)],
        &[41, 1000],
    );
    root.dialogs.push(folder(1, 3, 12));
    let mut pin = dialog(44, 6);
    pin.flags = 1 << 2;
    let pinned = page(&[pin], &[message(44, 6, 650, "pinned")], &[], &[44]);
    let mut archived = dialog(45, 8);
    archived.unread = [1, 0, 0, 0];
    let archive = page(&[archived], &[message(45, 8, 400, "archived")], &[], &[45]);
    for writes in ["swift", "lean"] {
        let actual = run(json!({
            "writes": writes,
            "state": [50, 60, 70, 80],
            "peers": [41, news, older],
            "messages": [local(41, 5), local(41, 9), local(41, 20), local(news, 30), local(news, 40)],
            "filled": [41, news],
            "listed": [{"peer": 41}],
            "channelStates": [[news, 90, null], [older, 500, null]],
            "replies": {(DIALOGS): [root.slice(), archive.all()], (PINNED): [pinned.pinned()]},
            "runs": [top_hole(0)],
            "watch": [41, news, older, 44, 45],
            "methods": [DIALOGS, PINNED],
        }));
        assert_eq!(
            actual["requests"],
            json!({
                (DIALOGS): [dialogs_request(0, 50), dialogs_request(1, ARCHIVE_LIMIT)],
                (PINNED): [pinned_request()],
            })
        );
        let run = &actual["runs"][0];
        assert_eq!(run["completed"], json!(true));
        assert_eq!(run["state"], json!([50, 60, 70, 80]));
        assert_eq!(run["pinned"], json!([44]));
        assert_eq!(run["listHoles"], json!([[[older, 12, 700]], []]));
        assert_eq!(
            run["counts"],
            json!([[1, 1, 1], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0]])
        );
        assert_eq!(
            run["peers"],
            json!([
                {"ids": [5, 9, 20], "holes": [[20, MAX - 1]], "anchor": null, "list": [0, null, 9, 900],
                    "read": [[7, 8, 9, 2, true]], "cached": user_cache(json!(86400)),
                    "draft": ["server draft", 500], "notify": 2_000_000_000},
                {"ids": [30, 31, 40], "holes": [[1, 30]], "anchor": 40, "list": [0, null, 31, 800],
                    "channel": [100, 100, 31], "read": [[31, 0, 31, 0, false]],
                    "cached": channel_cache(), "draft": null, "notify": "default"},
                {"ids": [12], "holes": [[1, 11]], "anchor": null, "list": [0, null, 12, 700],
                    "channel": [500, null, null], "read": [[12, 0, 12, 0, false]],
                    "cached": channel_cache(), "draft": null, "notify": "default"},
                with(snapshot(&[6], json!([[1, 5]]), json!(6), json!([0, 0, 6, 650])),
                    json!({"read": [[6, 0, 6, 0, false]], "cached": user_cache(json!(null))})),
                with(snapshot(&[8], json!([[1, 7]]), json!(8), json!([1, null, 8, 400])),
                    json!({"read": [[8, 0, 8, 1, false]], "cached": user_cache(json!(null))})),
            ])
        );
    }
}

#[test]
fn a_lower_page_asks_from_its_offset_chat_and_the_last_page_removes_the_hole() {
    let last = page(&[dialog(42, 4)], &[message(42, 4, 300, "last")], &[], &[42]);
    let first = page(
        &[dialog(41, 9)],
        &[message(41, 9, 900, "first")],
        &[],
        &[41],
    );
    let empty = page(&[], &[], &[], &[]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41],
        "replies": {(DIALOGS): [first.slice(), last.all()], (PINNED): [empty.pinned()]},
        "runs": [top_hole(0), {"hole": {"group": 0, "index": [41, 9, 900]}}],
        "watch": [42],
        "methods": [DIALOGS, PINNED],
    }));
    assert_eq!(
        actual["requests"],
        json!({
            (DIALOGS): [dialogs_request(0, 50), lower_request(900, 9, 41, 100)],
            (PINNED): [pinned_request()],
        })
    );
    assert_eq!(actual["runs"][0]["listHoles"], json!([[[41, 9, 900]], []]));
    let run = &actual["runs"][1];
    assert_eq!(run["listHoles"], json!([[], []]));
    assert_eq!(
        run["peers"][0],
        with(
            snapshot(&[4], json!([[1, 3]]), json!(4), json!([0, null, 4, 300])),
            json!({"read": [[4, 0, 4, 0, false]], "cached": user_cache(json!(null))})
        )
    );
}

#[test]
fn the_archives_top_page_excludes_pinned_from_dialogs_and_lists_them_in_the_archive() {
    let mut pin = dialog(44, 6);
    pin.flags = 1 << 2;
    let pinned = page(&[pin], &[message(44, 6, 650, "pinned")], &[], &[44]);
    let archive = page(
        &[dialog(45, 8)],
        &[message(45, 8, 400, "archived")],
        &[],
        &[45],
    );
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "replies": {(DIALOGS): [archive.slice()], (PINNED): [pinned.pinned()]},
        "runs": [top_hole(1)],
        "watch": [44, 45],
        "methods": [DIALOGS, PINNED],
    }));
    assert_eq!(
        actual["requests"],
        json!({(DIALOGS): [archive_request(100)], (PINNED): [words(&[0xd6b9_4df2, 1])]})
    );
    let run = &actual["runs"][0];
    assert_eq!(run["pinned"], json!([]));
    assert_eq!(run["listHoles"][1], json!([[45, 8, 400]]));
    assert_eq!(run["peers"][0]["list"], json!([1, 0, 6, 650]));
    assert_eq!(run["peers"][1]["list"], json!([1, null, 8, 400]));
}

#[test]
fn an_unmodified_page_removes_the_hole_and_a_frozen_pinned_request_keeps_local_pins() {
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41],
        "messages": [local(41, 5)],
        "listed": [{"peer": 41, "pin": 0}],
        "pinned": [41],
        "replies": {(DIALOGS): [not_modified_dialogs()], (PINNED): ["FROZEN_METHOD_INVALID"]},
        "runs": [top_hole(0)],
        "watch": [41],
        "methods": [DIALOGS, PINNED],
    }));
    assert_eq!(
        actual["requests"],
        json!({(DIALOGS): [dialogs_request(0, 50)], (PINNED): [pinned_request()]})
    );
    let run = &actual["runs"][0];
    assert_eq!(run["completed"], json!(true));
    assert_eq!(run["listHoles"], json!([[], []]));
    assert_eq!(run["pinned"], json!([41]));
    assert_eq!(run["peers"][0]["ids"], json!([5]));
}

#[test]
fn folders_changed_and_messages_deleted_while_the_page_is_in_flight_stay_as_they_are() {
    let root = page(
        &[dialog(41, 9), dialog(42, 8), dialog(43, 7)],
        &[
            message(41, 9, 900, "one"),
            message(42, 8, 800, "two"),
            message(43, 7, 700, "three"),
        ],
        &[],
        &[41, 42, 43],
    );
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41, 42, 43],
        "messages": [local(41, 9), local(42, 8), local(43, 5), local(43, 7)],
        "listed": [{"peer": 41}, {"peer": 42}, {"peer": 43}],
        "replies": {(PINNED): [page(&[], &[], &[], &[]).pinned()]},
        "runs": [{"hole": {"group": 0, "index": [EMPTY, 1, MAX - 1]}, "hold": {
            "method": DIALOGS,
            "reply": root.all(),
            "during": [{"move": [41, 1]}, {"folder": [42, 1]}, {"delete": [43, 7]}],
        }}],
        "watch": [41, 42, 43],
        "methods": [DIALOGS],
    }));
    let run = &actual["runs"][0];
    assert_eq!(run["completed"], json!(true));
    assert_eq!(run["peers"][0]["list"], json!([1, null, 9, 900]));
    assert_eq!(run["peers"][1]["list"], json!([1, null, 8, 800]));
    assert_eq!(run["peers"][2]["list"], json!([0, null, 5, 105]));
    assert_eq!(run["peers"][2]["ids"], json!([5]));
}

#[test]
fn a_page_older_than_the_deletion_record_writes_nothing_and_is_asked_again() {
    let root = page(&[dialog(41, 9)], &[message(41, 9, 900, "one")], &[], &[41]);
    let empty = page(&[], &[], &[], &[]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "staleDelays": [0.05],
        "replies": {
            (DIALOGS): [root.all(), root.all()],
            (PINNED): [empty.pinned(), empty.pinned()],
        },
        "runs": [top_hole(0)],
        "watch": [41],
        "methods": [DIALOGS, PINNED],
    }));
    assert_eq!(
        actual["requests"],
        json!({
            (DIALOGS): [dialogs_request(0, 50), dialogs_request(0, 50)],
            (PINNED): [pinned_request(), pinned_request()],
        })
    );
    let run = &actual["runs"][0];
    assert_eq!(run["completed"], json!(true));
    assert_eq!(run["peers"][0]["ids"], json!([9]));
    assert_eq!(run["listHoles"], json!([[], []]));
}

#[test]
fn a_call_list_hole_stores_the_found_calls_and_moves_below_the_oldest() {
    let found = [
        words(&[0x5f20_6716, 0, 12]),
        vector(&[call(8, 800, 1, &[0x85e4_2301]), call(6, 600, 2, &[30])]),
        vector(&[]),
        vector(&[]),
        vector(&[user(41)]),
    ]
    .concat();
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41],
        "replies": {(SEARCH): [found, words(&[0x7453_5f21, 0])]},
        "runs": [{"calls": "upper"}, {"calls": [40, 6, 600]}],
        "watch": [41],
        "watchCalls": true,
        "methods": [SEARCH],
    }));
    assert_eq!(
        actual["requests"],
        json!({(SEARCH): [search_request(MAX, MAX), search_request(600, 6)]})
    );
    let messages = [
        json!(["message", 41, 6, 600, 1]),
        json!(["message", 41, 8, 800, 3]),
    ];
    assert_eq!(
        actual["runs"][0]["calls"],
        json!([["hole", 40, 6, 600], messages[0], messages[1]])
    );
    assert_eq!(actual["runs"][0]["peers"][0]["ids"], json!([6, 8]));
    assert_eq!(actual["runs"][1]["calls"], json!(messages));
}

#[test]
fn a_page_sets_timers_view_modes_and_states_for_channels_it_meets_first() {
    let small = GROUP | 72;
    let news = CHANNEL | 63;
    let forum = CHANNEL | 64;
    let mut timed = dialog(small, 5);
    timed.ttl = Some(3600);
    let mut fresh = dialog(news, 31);
    fresh.pts = Some(100);
    let mut threaded = dialog(forum, 0);
    threaded.flags = 1 << 6;
    threaded.pts = Some(50);
    threaded.ttl = Some(60);
    let root = page(
        &[timed, fresh, threaded],
        &[
            message(small, 5, 900, "group"),
            message(news, 31, 800, "post"),
        ],
        &[
            group(small, false),
            channel(news, 1 << 5),
            channel(forum, 1 << 8 | 1 << 30),
        ],
        &[],
    );
    for writes in ["swift", "lean"] {
        let actual = run(json!({
            "writes": writes,
            "state": [50, 60, 70, 80],
            "replies": {(DIALOGS): [root.all()], (PINNED): [page(&[], &[], &[], &[]).pinned()]},
            "runs": [top_hole(0)],
            "watch": [small, news, forum],
        }));
        let peers = &actual["runs"][0]["peers"];
        assert_eq!(
            peers[0],
            with(
                snapshot(&[5], json!([[1, 4]]), json!(5), json!([0, null, 5, 900])),
                json!({"read": [[5, 0, 5, 0, false]], "cached": {"type": "group", "ttl": 3600}})
            )
        );
        assert_eq!(
            peers[1],
            with(
                snapshot(
                    &[31],
                    json!([[1, 30]]),
                    json!(31),
                    json!([0, null, 31, 800])
                ),
                json!({"channel": [100, null, 31], "read": [[31, 0, 31, 0, false]],
                    "cached": channel_cache()})
            )
        );
        assert_eq!(
            peers[2],
            with(
                snapshot(
                    &[],
                    json!([[1, MAX - 1]]),
                    json!(null),
                    json!([0, null, 0, 1])
                ),
                json!({"channel": [50, null, null], "read": [[0, 0, 0, 0, false]],
                    "cached": {"type": "channel", "ttl": 60, "asMessages": true}})
            )
        );
    }
}

fn channel_call(chat: i64, id: u32, date: u32) -> Bytes {
    [
        words(&[0x7a80_0e0a, 1 << 8, id]),
        peer(41),
        peer(chat),
        words(&[date, 0x80e1_1a7f, 2]),
        long(777),
        words(&[30]),
    ]
    .concat()
}

#[test]
fn every_shape_of_a_call_search_answer_is_stored_including_a_forums_calls() {
    let forum = CHANNEL | 64;
    let first = [
        words(&[0x1d73_e7ea]),
        vector(&[call(8, 800, 2, &[30])]),
        vector(&[]),
        vector(&[]),
        vector(&[user(41)]),
    ]
    .concat();
    let second = [
        words(&[0xc776_ba4e, 0, 100, 1]),
        vector(&[channel_call(forum, 6, 600)]),
        vector(&[]),
        vector(&[channel(forum, 1 << 8 | 1 << 30)]),
        vector(&[user(41)]),
    ]
    .concat();
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41],
        "replies": {(SEARCH): [first, second]},
        "runs": [{"calls": "upper"}, {"calls": [40, 8, 800]}],
        "watch": [forum],
        "watchCalls": true,
        "methods": [SEARCH],
    }));
    assert_eq!(
        actual["requests"],
        json!({(SEARCH): [search_request(MAX, MAX), search_request(800, 8)]})
    );
    assert_eq!(
        actual["runs"][0]["calls"],
        json!([["hole", 40, 8, 800], ["message", 41, 8, 800, 1]])
    );
    assert_eq!(
        actual["runs"][1]["calls"],
        json!([
            ["hole", forum - 1, 6, 600],
            ["message", forum, 6, 600, 1],
            ["message", 41, 8, 800, 1],
        ])
    );
}

#[test]
fn a_dialogs_spam_mark_follows_the_latest_page() {
    let mut marked = dialog(42, 4);
    marked.flags = 1 << 7;
    let first = page(&[marked], &[message(42, 4, 300, "spam")], &[], &[42]);
    let second = page(&[dialog(42, 4)], &[message(42, 4, 300, "spam")], &[], &[42]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "replies": {(DIALOGS): [first.slice(), second.all()], (PINNED): [page(&[], &[], &[], &[]).pinned()]},
        "runs": [top_hole(0), {"hole": {"group": 0, "index": [42, 4, 300]}}],
        "watch": [42],
    }));
    let spam: Vec<_> = actual["runs"]
        .as_array()
        .unwrap()
        .iter()
        .map(|run| run["peers"][0]["cached"]["spam"].clone())
        .collect();
    assert_eq!(spam, vec![json!(true), json!(false)]);
}
