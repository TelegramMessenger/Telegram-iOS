use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const SAVED_DIALOGS: &str = "messages.getSavedDialogsByID";
const CHANNEL: i64 = 2 << 32;
const MAX: i32 = i32::MAX;
const DIRECT: i64 = CHANNEL | 65;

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
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_more_chat_list", &[input])
        .pop()
        .unwrap()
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

fn monoforum(id: i64) -> Bytes {
    let raw = id & 0xffff_ffff;
    [
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 1 << 17]),
        long(raw),
        long(raw + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}

fn saved_message(chat: i64, saved: i64, id: u32, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 1 << 28, 0, id]),
        peer(chat),
        peer(saved),
        words(&[date]),
        text(body),
    ]
    .concat()
}

fn saved_dialogs() -> Bytes {
    let dialog = [
        words(&[0x64407ea7, 1 << 1]),
        peer(42),
        words(&[11, 7, 3, 2, 0, 0x9cb1d4fa, 0]),
        text("topic draft"),
        words(&[600]),
    ]
    .concat();
    [
        words(&[0xf83ae221]),
        vector(&[dialog]),
        vector(&[]),
        vector(&[]),
        vector(&[user(42)]),
    ]
    .concat()
}

fn saved_dialogs_request() -> Bytes {
    [
        words(&[0x6f6f9c96, 2, 0x27bcbbfc]),
        long(65),
        long(2065),
        vector(&[[words(&[0xdde8a54c]), long(42), long(1042)].concat()]),
    ]
    .concat()
}

fn threaded_input(run: Value) -> Value {
    let news = CHANNEL | 63;
    let mut direct = dialog(DIRECT, 11);
    direct.pts = Some(100);
    let mut friend = dialog(41, 9);
    friend.flags = 1 << 6;
    let mut broadcast = dialog(news, 31);
    broadcast.flags = 1 << 6;
    broadcast.pts = Some(70);
    let root = page(
        &[direct, friend, broadcast],
        &[
            saved_message(DIRECT, 42, 11, 700, "to the channel"),
            message(41, 9, 600, "top"),
            message(news, 31, 500, "post"),
        ],
        &[monoforum(DIRECT), channel(news, 1 << 5)],
        &[41, 42],
    );
    let empty = page(&[], &[], &[], &[]);
    json!({
        "state": [50, 60, 70, 80],
        "replies": {(DIALOGS): [root.all()], (PINNED): [empty.pinned()],
            (SAVED_DIALOGS): [saved_dialogs()]},
        "runs": [run],
        "watch": [41, news, DIRECT],
        "watchThreads": [[DIRECT, 42]],
        "methods": [SAVED_DIALOGS],
    })
}

fn top_hole() -> Value {
    json!({"hole": {"group": 0, "index": [(MAX as i64) << 32, 1, MAX - 1]}})
}

#[test]
fn a_page_applies_a_direct_messages_topic_with_its_draft_and_view_modes() {
    for run_case in [top_hole(), json!({"pts": 40})] {
        let actual = run(threaded_input(run_case.clone()));
        assert_eq!(
            actual["requests"],
            json!({(SAVED_DIALOGS): [saved_dialogs_request()]}),
            "{run_case}"
        );
        let observed = &actual["runs"][0];
        assert_eq!(observed["completed"], json!(true), "{run_case}");
        assert_eq!(
            observed["threads"][0]["info"],
            json!(["", 2, 7, 3]),
            "{run_case}"
        );
        assert_eq!(
            observed["threads"][0]["draft"],
            json!(["topic draft", 600]),
            "{run_case}"
        );
        assert_eq!(
            observed["peers"][0]["cached"],
            json!({"type": "user", "ttl": null, "spam": null}),
            "{run_case}"
        );
        assert_eq!(
            observed["peers"][1]["cached"],
            json!({"type": "channel", "ttl": null, "asMessages": true}),
            "{run_case}"
        );
    }
}

#[test]
fn a_page_fetched_too_long_ago_is_asked_again_at_once_when_no_wait_is_due() {
    let root = page(&[dialog(41, 9)], &[message(41, 9, 900, "one")], &[], &[41]);
    let empty = page(&[], &[], &[], &[]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "staleDelays": [0.0],
        "replies": {
            (DIALOGS): [root.all(), root.all()],
            (PINNED): [empty.pinned(), empty.pinned()],
        },
        "runs": [top_hole()],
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
    assert_eq!(actual["runs"][0]["completed"], json!(true));
    assert_eq!(actual["runs"][0]["peers"][0]["ids"], json!([9]));
}

#[test]
fn a_second_reset_replaces_the_holes_the_first_one_left() {
    let root = page(&[dialog(41, 9)], &[message(41, 9, 900, "one")], &[], &[41]);
    let empty = page(&[], &[], &[], &[]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "replies": {
            (DIALOGS): [root.slice(), root.slice()],
            (PINNED): [empty.pinned(), empty.pinned()],
        },
        "runs": [{"pts": 40}, {"pts": 41}],
        "watch": [41],
    }));
    let archive = json!([[(MAX as i64) << 32, 1, MAX - 1]]);
    for index in [0, 1] {
        assert_eq!(
            actual["runs"][index]["listHoles"],
            json!([[[41, 9, 900]], archive]),
            "{index}"
        );
    }
}

#[test]
fn a_reset_drops_a_local_pin_of_a_chat_the_answers_archive() {
    let mut root = page(&[dialog(43, 8)], &[message(43, 8, 800, "two")], &[], &[43]);
    root.dialogs.push(folder(1, 1, 0));
    let archive = page(&[dialog(41, 9)], &[message(41, 9, 900, "one")], &[], &[41]);
    let empty = page(&[], &[], &[], &[]);
    let actual = run(json!({
        "state": [50, 60, 70, 80],
        "peers": [41],
        "messages": [{"peer": 41, "id": 9, "date": 900}],
        "listed": [{"peer": 41, "pin": 0}],
        "pinned": [41],
        "replies": {(DIALOGS): [root.all(), archive.all()], (PINNED): [empty.pinned()]},
        "runs": [{"pts": 40}],
        "watch": [41],
        "methods": [DIALOGS],
    }));
    assert_eq!(
        actual["requests"],
        json!({(DIALOGS): [dialogs_request(0, 50), dialogs_request(1, 32)]})
    );
    let observed = &actual["runs"][0];
    assert_eq!(observed["pinned"], json!([]));
    assert_eq!(observed["peers"][0]["list"], json!([1, null, 9, 900]));
}

#[test]
fn a_first_launch_batch_queues_every_unknown_topic_of_a_forum_together() {
    let forum = CHANNEL | 64;
    let mut topics = dialog(forum, 12);
    topics.pts = Some(200);
    let root = page(
        &[topics],
        &[
            topic_message(forum, 12, 9, 500, "second"),
            topic_message(forum, 11, 7, 450, "first"),
        ],
        &[channel(forum, (1 << 8) | (1 << 30))],
        &[],
    );
    let actual = run(json!({
        "state": null,
        "peers": [1000],
        "runs": [{"pts": 500, "install": [500, 1, 2, 3], "batch": {"root": root.slice(), "age": 0.0}, "register": true}],
        "watch": [forum],
    }));
    let observed = &actual["runs"][0];
    assert_eq!(observed["completed"], json!(true));
    assert_eq!(observed["state"], json!([500, 1, 2, 3]));
    assert_eq!(
        observed["pendingThreads"],
        json!([[forum, 7, 0], [forum, 9, 0]])
    );
}

#[test]
fn a_reset_with_proved_writes_keeps_history_of_channels_whose_dialog_has_no_top() {
    let listed = CHANNEL | 70;
    let fresh = CHANNEL | 71;
    let mut behind = dialog(listed, 0);
    behind.pts = Some(200);
    let mut stateless = dialog(fresh, 0);
    stateless.pts = Some(300);
    let root = page(
        &[behind, stateless],
        &[],
        &[channel(listed, 1 << 5), channel(fresh, 1 << 5)],
        &[],
    );
    let empty = page(&[], &[], &[], &[]);
    let messages =
        json!([{"peer": listed, "id": 5, "date": 105}, {"peer": fresh, "id": 6, "date": 106}]);
    for writes in ["swift", "lean"] {
        let actual = run(json!({
            "writes": writes,
            "state": [50, 60, 70, 80],
            "peers": [listed, fresh],
            "messages": messages,
            "listed": [{"peer": listed}, {"peer": fresh}],
            "channelStates": [[listed, 100, null]],
            "replies": {(DIALOGS): [root.all()], (PINNED): [empty.pinned()]},
            "runs": [{"pts": 40}],
            "watch": [listed, fresh],
        }));
        let peers = &actual["runs"][0]["peers"];
        assert_eq!(
            json!([
                peers[0]["ids"],
                peers[0]["holes"],
                peers[0]["channel"],
                peers[0]["anchor"]
            ]),
            json!([[5], [[1, MAX - 1]], [200, 200, null], null]),
            "{writes}"
        );
        assert_eq!(
            json!([
                peers[1]["ids"],
                peers[1]["holes"],
                peers[1]["channel"],
                peers[1]["anchor"]
            ]),
            json!([[6], [[1, MAX - 1]], [300, 300, null], null]),
            "{writes}"
        );
    }
}
