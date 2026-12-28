use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const TOPICS: &str = "messages.getForumTopicsByID";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const MESSAGES: &str = "messages.getMessages";
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const SECRET: i64 = 3 << 32;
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
fn topic_message(chat: i64, id: u32, topic: u32, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 1 << 3, 0, id]),
        peer(chat),
        words(&[0xddb5ab75, (1 << 3) | (1 << 4), topic, date]),
        text(body),
    ]
    .concat()
}
fn forum_topic(chat: i64, id: u32, top: u32, title: &str) -> Bytes {
    [
        words(&[0xfcdad815, 0, id, 100]),
        peer(chat),
        text(title),
        words(&[5]),
        words(&[top, 2, 1, 4, 1, 1, 0]),
        peer(41),
        words(&[0x99622c0c, 0]),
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
fn no_messages() -> Bytes {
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
    crate::common::batch("linked-history_reset", &[input])
        .pop()
        .unwrap()
}
fn local(chat: i64, id: i32) -> Value {
    json!({"peer": chat, "id": id, "date": 100 + id})
}

fn rebuild_input(writes: &str) -> Value {
    let forum = CHANNEL | 64;
    let news = CHANNEL | 63;
    let team = GROUP | 72;
    let mut muted = dialog(41, 9);
    muted.flags = (1 << 7) | (1 << 3);
    muted.read = [7, 8];
    muted.unread = [2, 1, 1, 1];
    muted.mute = Some(2_000_000_000);
    muted.draft = Some(("server draft", 500));
    muted.ttl = Some(86400);
    let mut broadcast = dialog(news, 31);
    broadcast.pts = Some(100);
    broadcast.flags = 1 << 6;
    broadcast.ttl = Some(3600);
    let mut topics = dialog(forum, 11);
    topics.pts = Some(200);
    topics.flags = 1 << 6;
    let mut team_dialog = dialog(team, 7);
    team_dialog.ttl = Some(7200);
    let mut root = page(
        &[muted, broadcast, topics, team_dialog, dialog(GROUP | 73, 2)],
        &[
            message(41, 9, 900, "top"),
            message(news, 31, 800, "post"),
            topic_message(forum, 11, 5, 700, "in topic"),
            message(team, 7, 600, "team"),
        ],
        &[
            channel(news, 1 << 5),
            channel(forum, (1 << 8) | (1 << 30)),
            group(team, false),
            group(GROUP | 73, true),
        ],
        &[41, 1000],
    );
    root.dialogs.push(folder(1, 3, 12));
    root.topics = vec![forum_topic(forum, 5, 11, "Server topic")];
    let mut pin = dialog(44, 6);
    pin.flags = 1 << 2;
    let pinned = page(&[pin], &[message(44, 6, 650, "pinned")], &[], &[44]);
    let mut archived = dialog(45, 8);
    archived.unread = [1, 0, 0, 0];
    archived.read = [7, 8];
    let archive = page(&[archived], &[message(45, 8, 400, "archived")], &[], &[45]);
    json!({
        "writes": writes,
        "state": [50, 60, 70, 80],
        "peers": [1000, 41, 42, team, news, forum, SECRET | 9],
        "forums": [forum],
        "messages": [local(41, 5), local(41, 9), local(41, 20), local(42, 3), local(team, 4),
            local(news, 30), local(news, 40), {"peer": forum, "id": 10, "date": 110, "thread": 5},
            local(SECRET | 9, 2)],
        "listed": [{"peer": 41}, {"peer": 42, "pin": 0}, {"peer": team}, {"peer": news},
            {"peer": forum}, {"peer": SECRET | 9}],
        "channelStates": [[news, 90, null], [forum, 200, null]],
        "threads": [[forum, 5, "Local topic", 10]],
        "pinned": [42],
        "tags": ["👍"],
        "replies": {(DIALOGS): [root.slice(), archive.all()], (PINNED): [pinned.pinned()], (CHANNEL_MESSAGES): [no_messages()]},
        "runs": [{"pts": 300}],
        "watch": [41, 42, team, GROUP | 73, news, forum, 44, 45, SECRET | 9],
        "watchThreads": [[forum, 5]],
        "methods": [DIALOGS, PINNED, TOPICS, CHANNEL_MESSAGES],
    })
}

fn all_history() -> Value {
    json!([[1, MAX - 1]])
}
fn chat_snapshot(ids: Value, holes: Value, anchor: Value, list: Value, read: Value) -> Value {
    json!({"ids": ids, "holes": holes, "anchor": anchor, "list": list, "read": [read],
        "draft": null, "cached": {"type": "user", "spam": null, "ttl": null}, "notify": "default"})
}
fn untouched(notify: Value, list: Value) -> Value {
    json!({"ids": [], "holes": all_history(), "anchor": null, "list": list, "draft": null,
        "cached": null, "notify": notify})
}
fn archive_hole() -> Value {
    json!([[i64::from(MAX) << 32, 1, MAX - 1]])
}
fn no_counts(peers: usize) -> Value {
    json!(vec![[0, 0, 0]; peers])
}
fn empty_snapshot(holes: Value, ids: Value) -> Value {
    json!({"ids": ids, "holes": holes, "anchor": null, "list": null, "draft": null,
        "cached": null, "notify": null})
}

#[test]
fn a_reset_rebuilds_the_chat_list_holes_history_and_advances_only_pts() {
    let forum = CHANNEL | 64;
    let news = CHANNEL | 63;
    let team = GROUP | 72;
    let user_cache = |spam: Value, ttl: Value| json!({"type": "user", "spam": spam, "ttl": ttl});
    let channel_cache = |ttl: Value| json!({"type": "channel", "ttl": ttl, "asMessages": true});
    let peers = json!([
        {"ids": [5, 9], "holes": [[1, 8]], "anchor": 9, "list": [0, null, 9, 900],
            "read": [[7, 8, 9, 2, true]], "cached": user_cache(json!(true), json!(86400)),
            "draft": ["server draft", 500], "notify": 2_000_000_000},
        empty_snapshot(all_history(), json!([3])),
        {"ids": [4, 7], "holes": [[1, 6]], "anchor": 7, "list": [0, null, 7, 600],
            "read": [[7, 0, 7, 0, false]], "cached": {"type": "group", "ttl": 7200},
            "draft": null, "notify": "default"},
        {"ids": [], "holes": all_history(), "anchor": 2, "list": null,
            "read": [[2, 0, 2, 0, false]], "cached": {"type": "group", "ttl": null},
            "draft": null, "notify": "default"},
        {"ids": [30, 31, 40], "holes": all_history(), "anchor": 31, "list": [0, null, 31, 800],
            "channel": [100, 100, 31], "read": [[31, 0, 31, 0, false]], "sync": "validate",
            "cached": channel_cache(json!(3600)), "draft": null, "notify": "default"},
        {"ids": [10, 11], "holes": [[1, 10]], "anchor": null, "list": [0, null, 11, 700],
            "channel": [200, null, null], "read": [[11, 0, 11, 0, false]],
            "cached": channel_cache(json!(null)), "draft": null, "notify": "default"},
        {"ids": [6], "holes": [[1, 5]], "anchor": 6, "list": [0, 0, 6, 650],
            "read": [[6, 0, 6, 0, false]], "cached": user_cache(json!(null), json!(null)),
            "draft": null, "notify": "default"},
        {"ids": [8], "holes": [[1, 7]], "anchor": 8, "list": [1, null, 8, 400],
            "read": [[7, 8, 8, 1, false]], "cached": user_cache(json!(null), json!(null)),
            "draft": null, "notify": "default"},
        {"ids": [2], "holes": [], "anchor": null, "list": [0, null, 2, 102], "cached": null,
            "draft": null, "notify": null},
    ]);
    let observed = json!({
        "completed": true,
        "state": [300, 60, 70, 80],
        "wrote": [[news]],
        "counts": [[1, 1, 1], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0],
            [0, 0, 0], [0, 0, 0], [0, 0, 0]],
        "peers": peers,
        "threads": [{"holes": all_history(), "info": ["Server topic", 3, 10, 0], "draft": null}],
        "pinned": [44],
        "listHoles": [[[team, 7, 600]], [[i64::from(MAX) << 32, 1, MAX - 1]]],
        "pendingThreads": [[forum, 5, 1]],
        "savedTags": [[0, 1]],
    });
    let resolve_reply = [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(64),
        long(2064),
        words(&[0x1cb5c415, 1, 0xbad88395, 11]),
    ]
    .concat();
    let expected = json!({
        "runs": [observed],
        "requests": {
            (DIALOGS): [dialogs_request(0, 50), dialogs_request(1, 32)],
            (PINNED): [pinned_request()],
            (TOPICS): [],
            (CHANNEL_MESSAGES): [resolve_reply],
        },
    });
    assert_eq!(run(rebuild_input("swift")), expected);
    assert_eq!(run(rebuild_input("lean")), expected);
}

fn absent_and(present: Bytes, absent: (i64, u32)) -> Bytes {
    let empty = [words(&[0x90a6ca84, 1, absent.1]), peer(absent.0)].concat();
    [
        words(&[0x1d73e7ea]),
        vector(&[empty, present]),
        vector(&[]),
        vector(&[]),
        vector(&[user(41)]),
    ]
    .concat()
}
fn past_input(writes: &str) -> Value {
    let news = CHANNEL | 63;
    let quiet = CHANNEL | 64;
    let mut friend = dialog(41, 9);
    friend.read = [9, 4];
    friend.unread = [2, 0, 0, 0];
    let mut broadcast = dialog(news, 31);
    broadcast.pts = Some(100);
    let mut silent = dialog(quiet, 12);
    silent.pts = Some(70);
    let root = page(
        &[friend, broadcast, silent, dialog(42, 0)],
        &[
            message(41, 9, 900, "top"),
            message(news, 31, 800, "post"),
            message(quiet, 12, 700, "quiet"),
        ],
        &[channel(news, 1 << 5), channel(quiet, 1 << 5)],
        &[41, 42],
    );
    let empty = page(&[], &[], &[], &[]);
    json!({
        "writes": writes,
        "state": [400, 60, 70, 80],
        "peers": [41, 42, news, quiet],
        "messages": [local(41, 9), local(41, 20), local(41, 25), local(42, 3),
            local(news, 31), local(news, 33), local(quiet, 14)],
        "listed": [{"peer": 41}, {"peer": 42}, {"peer": news}, {"peer": quiet}],
        "channelStates": [[news, 150, null]],
        "readStates": [[41, 20, 4]],
        "push": [41],
        "replies": {(DIALOGS): [root.all()], (PINNED): [empty.pinned()],
            (MESSAGES): [absent_and(message(41, 25, 125, "local 25"), (41, 20))]},
        "runs": [{"pts": 300, "keeps": true, "register": true,
            "awaitMissing": [[41, 20], [42, 3]]}],
        "watch": [41, 42, news, quiet],
        "methods": [MESSAGES],
    })
}

#[test]
fn a_reset_behind_the_stored_pts_keeps_newer_messages_and_confirms_them_with_the_server() {
    let news = CHANNEL | 63;
    let quiet = CHANNEL | 64;
    let channel_cache = json!({"type": "channel", "ttl": null, "asMessages": "unknown"});
    let user_cache = json!({"type": "user", "spam": null, "ttl": null});
    let observed = json!({
        "completed": true,
        "state": [400, 60, 70, 80],
        "wrote": [[quiet]],
        "registered": [[[41, 9], [news, 31], [quiet, 12]]],
        "counts": [[0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0]],
        "peers": [
            {"ids": [9, 25], "holes": all_history(), "anchor": 25, "list": [0, null, 9, 900],
                "read": [[20, 4, 9, 0, false]], "sync": "pushThenSync", "cached": user_cache,
                "draft": null, "notify": "default"},
            {"ids": [], "holes": all_history(), "anchor": 3, "list": null,
                "read": [[0, 0, 0, 0, false]], "sync": "validate", "cached": user_cache,
                "draft": null, "notify": "default"},
            {"ids": [31, 33], "holes": all_history(), "anchor": null, "list": [0, null, 31, 800],
                "channel": [150, null, null], "read": [[31, 0, 31, 0, false]],
                "sync": "validate", "cached": channel_cache, "draft": null, "notify": "default"},
            {"ids": [12, 14], "holes": all_history(), "anchor": 12, "list": [0, null, 12, 700],
                "channel": [70, 70, 12], "read": [[12, 0, 12, 0, false]], "sync": "validate",
                "cached": channel_cache, "draft": null, "notify": "default"},
        ],
        "threads": [],
        "pinned": [],
        "listHoles": [[], [[i64::from(MAX) << 32, 1, MAX - 1]]],
        "pendingThreads": [],
        "savedTags": [],
    });
    let confirmation = [
        words(&[0x63c66506]),
        vector(&[
            words(&[0xa676a322, 3]),
            words(&[0xa676a322, 20]),
            words(&[0xa676a322, 25]),
        ]),
    ]
    .concat();
    let expected = json!({"runs": [observed], "requests": {(MESSAGES): [confirmation]}});
    assert_eq!(run(past_input("swift")), expected);
    assert_eq!(run(past_input("lean")), expected);
}

fn community(id: i64, collapsed: bool) -> Bytes {
    let raw = id & 0xffff_ffff;
    [
        words(&[0x65efe954, 1 << 13, u32::from(collapsed) << 20]),
        long(raw),
        long(raw + 2000),
        text("Community"),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}
fn community_dialog(id: i64) -> Bytes {
    [
        words(&[0xf78a0973, 0]),
        long(id & 0xffff_ffff),
        words(&[0x99622c0c, 4, 77]),
    ]
    .concat()
}
fn forum_bot(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3 | (1 << 14), 1 << 16]),
        long(id),
        long(id + 1000),
        text("Bot"),
        words(&[1]),
    ]
    .concat()
}
fn first_launch_input(writes: &str) -> Value {
    let forum = CHANNEL | 64;
    let folded = CHANNEL | 80;
    let open = CHANNEL | 81;
    let mut pin = dialog(46, 3);
    pin.flags = 1 << 2;
    let mut topics = dialog(forum, 12);
    topics.pts = Some(200);
    let mut root = page(
        &[pin, topics, dialog(46 + 1, 4)],
        &[
            message(46, 3, 300, "pinned"),
            topic_message(forum, 12, 9, 500, "unknown topic"),
            topic_message(forum, 11, 5, 450, "carried topic"),
            topic_message(47, 4, 2, 400, "bot topic"),
        ],
        &[
            channel(forum, (1 << 8) | (1 << 30)),
            community(folded, true),
            community(open, false),
        ],
        &[46],
    );
    root.users.push(forum_bot(47));
    root.dialogs.push(community_dialog(folded));
    root.dialogs.push(community_dialog(open));
    root.topics = vec![forum_topic(forum, 5, 11, "Carried")];
    let archive = page(
        &[dialog(48, 6)],
        &[message(48, 6, 200, "archived")],
        &[],
        &[48],
    );
    let batch = |age: f64| json!({"root": root.slice(), "archive": archive.all(), "age": age});
    let install = json!([500, 1, 2, 3]);
    let fresh = page(&[], &[], &[], &[]);
    let unchanged = [words(&[0xf0e3e596, 0])].concat();
    json!({
        "writes": writes,
        "state": null,
        "peers": [1000],
        "replies": {(DIALOGS): [fresh.all(), unchanged], (PINNED): [fresh.pinned(), fresh.pinned()]},
        "runs": [
            {"pts": 300, "requires": true},
            {"pts": 500, "install": install, "batch": batch(400.0), "register": true},
            {"pts": 500, "install": install, "batch": batch(0.0), "register": true},
            {"pts": 500, "install": install, "batch": batch(0.0), "register": true},
            {"pts": 600},
        ],
        "watch": [46, 47, 48, forum, folded, open],
        "watchThreads": [[forum, 5], [forum, 9]],
        "methods": [DIALOGS, PINNED],
    })
}

#[test]
fn a_first_launch_batch_installs_the_state_once_and_skips_stale_or_repeated_writes() {
    let forum = CHANNEL | 64;
    let initial_hole = json!([archive_hole(), []]);
    let snapshot = |state: Value, hole: &Value, peers: Value, threads: Value| {
        json!({"completed": true, "state": state, "counts": no_counts(6), "peers": peers,
            "threads": threads, "pinned": [], "listHoles": hole, "pendingThreads": [],
            "savedTags": [], "wrote": []})
    };
    let blank = json!(vec![untouched(json!(null), json!(null)); 6]);
    let no_info = json!({"holes": all_history(), "info": null, "draft": null});
    let no_threads = json!([no_info, no_info]);
    let registered = json!([[[46, 3], [47, 4], [48, 6], [forum, 11], [forum, 12]]]);
    let refused = snapshot(
        json!(null),
        &initial_hole,
        blank.clone(),
        no_threads.clone(),
    );
    let mut too_old = refused.clone();
    too_old["registered"] = registered.clone();

    let installed_peers = json!([
        chat_snapshot(json!([3]), json!([[1, 2]]), json!(3), json!([0, 0, 3, 300]),
            json!([3, 0, 3, 0, false])),
        chat_snapshot(json!([4]), json!([[1, 3]]), json!(4), json!([0, null, 4, 400]),
            json!([4, 0, 4, 0, false])),
        chat_snapshot(json!([6]), json!([[1, 5]]), json!(6), json!([1, null, 6, 200]),
            json!([6, 0, 6, 0, false])),
        {"ids": [11, 12], "holes": [[1, 11]], "anchor": 12, "list": [0, null, 12, 500],
            "channel": [200, null, 12], "read": [[12, 0, 12, 0, false]], "draft": null,
            "cached": {"type": "channel", "ttl": null, "asMessages": "unknown"},
            "notify": "default"},
        untouched(json!(77), json!([0, null, 0, 1])),
        untouched(json!(77), json!(null)),
    ]);
    let carried = json!({"holes": all_history(), "info": ["Carried", 4, 2, 1], "draft": null});
    let mut installed = snapshot(
        json!([500, 1, 2, 3]),
        &json!([[[47, 4, 400]], archive_hole()]),
        installed_peers,
        json!([carried, no_info]),
    );
    installed["pinned"] = json!([46]);
    installed["pendingThreads"] = json!([[47, 2, 0], [forum, 9, 0]]);
    let mut repeated = installed.clone();
    repeated["registered"] = json!([]);
    let unchanged = installed.clone();
    installed["wrote"] = json!([[forum]]);
    installed["registered"] = registered;

    let expected = json!({
        "runs": [refused, too_old, installed, repeated, unchanged],
        "requests": {
            (DIALOGS): [dialogs_request(0, 50), dialogs_request(0, 50)],
            (PINNED): [pinned_request(), pinned_request()],
        },
    });
    assert_eq!(run(first_launch_input("swift")), expected);
    assert_eq!(run(first_launch_input("lean")), expected);
}

fn stale_input(writes: &str) -> Value {
    let root = page(&[dialog(41, 9)], &[message(41, 9, 900, "top")], &[], &[41]);
    let pinned = page(&[], &[], &[], &[]);
    json!({
        "writes": writes,
        "state": [50, 60, 70, 80],
        "peers": [],
        "replies": {(DIALOGS): [root.all(), root.all(), root.all()],
            (PINNED): [pinned.pinned(), pinned.pinned(), pinned.pinned()]},
        "runs": [{"pts": 300}],
        "staleDelays": [0.0, 0.01],
        "watch": [41],
        "methods": [DIALOGS, PINNED],
    })
}

#[test]
fn answers_older_than_the_deletion_record_are_fetched_again_until_fresh() {
    let observed = json!({
        "completed": true,
        "state": [300, 60, 70, 80],
        "wrote": [[]],
        "counts": no_counts(1),
        "peers": [chat_snapshot(json!([9]), json!([[1, 8]]), json!(9), json!([0, null, 9, 900]),
            json!([9, 0, 9, 0, false]))],
        "threads": [],
        "pinned": [],
        "listHoles": [[], archive_hole()],
        "pendingThreads": [],
        "savedTags": [],
    });
    let expected = json!({
        "runs": [observed],
        "requests": {
            (DIALOGS): vec![dialogs_request(0, 50); 3],
            (PINNED): vec![pinned_request(); 3],
        },
    });
    assert_eq!(run(stale_input("swift")), expected);
    assert_eq!(run(stale_input("lean")), expected);
}

fn moved_input(writes: &str) -> Value {
    let forum = CHANNEL | 64;
    let quiet = CHANNEL | 65;
    let mut topics = dialog(forum, 11);
    topics.pts = Some(200);
    let mut broadcast = dialog(quiet, 8);
    broadcast.pts = Some(70);
    let mut root = page(
        &[topics, broadcast, dialog(41, 30), dialog(42, 12)],
        &[
            topic_message(forum, 11, 5, 700, "in topic"),
            message(quiet, 8, 600, "old post"),
            message(41, 30, 900, "deleted in flight"),
            message(42, 12, 800, "kept"),
        ],
        &[channel(forum, (1 << 8) | (1 << 30)), channel(quiet, 1 << 5)],
        &[41, 42],
    );
    root.topics = vec![forum_topic(forum, 5, 11, "Server topic")];
    let empty = page(&[], &[], &[], &[]);
    json!({
        "writes": writes,
        "state": [50, 60, 70, 80],
        "peers": [41, 42, forum, quiet],
        "forums": [forum],
        "messages": [local(41, 10), local(41, 30), {"peer": forum, "id": 10, "date": 110, "thread": 5},
            local(quiet, 8)],
        "listed": [{"peer": 41}, {"peer": forum}, {"peer": quiet}],
        "channelStates": [[forum, 100, null], [quiet, 70, null]],
        "threads": [[forum, 5, "Local topic", 10]],
        "anchors": [[quiet, 20]],
        "delete": [[41, 30]],
        "replies": {(DIALOGS): [root.all()], (PINNED): [empty.pinned()],
            (CHANNEL_MESSAGES): [no_messages()]},
        "runs": [{"pts": 40}],
        "watch": [41, 42, forum, quiet],
        "watchThreads": [[forum, 5]],
    })
}

#[test]
fn moved_channels_lose_their_topics_and_tops_deleted_in_flight_stay_deleted() {
    let forum = CHANNEL | 64;
    let channel_cache = json!({"type": "channel", "ttl": null, "asMessages": "unknown"});
    let observed = json!({
        "completed": true,
        "state": [40, 60, 70, 80],
        "wrote": [[forum]],
        "counts": no_counts(4),
        "peers": [
            chat_snapshot(json!([10]), all_history(), json!(30), json!([0, null, 10, 110]),
                json!([30, 0, 30, 0, false])),
            chat_snapshot(json!([12]), json!([[1, 11]]), json!(12), json!([0, null, 12, 800]),
                json!([12, 0, 12, 0, false])),
            {"ids": [10, 11], "holes": [[1, 10]], "anchor": 11, "list": [0, null, 11, 700],
                "channel": [200, 200, 11], "read": [[11, 0, 11, 0, false]], "draft": null,
                "cached": channel_cache, "notify": "default"},
            {"ids": [8], "holes": [[1, 7]], "anchor": 8, "list": [0, null, 8, 600],
                "channel": [70, null, 8], "read": [[8, 0, 8, 0, false]], "draft": null,
                "cached": channel_cache, "notify": "default"},
        ],
        "threads": [{"holes": all_history(), "info": null, "draft": null}],
        "pinned": [],
        "listHoles": [[], archive_hole()],
        "pendingThreads": [],
        "savedTags": [],
    });
    let expected = json!({"runs": [observed], "requests": {}});
    assert_eq!(run(moved_input("swift")), expected);
    assert_eq!(run(moved_input("lean")), expected);
}
