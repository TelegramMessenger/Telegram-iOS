use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "feed.getFeed";
const READ: &str = "feed.readFeed";
const VECTOR: u32 = 0x1cb5c415;
const CHANNEL: [i64; 2] = [2, 70];

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn channel() -> Bytes {
    let mut data = words(&[0x7ad15240, (1 << 5) | (1 << 13), 0, 70, 0, 2070, 0]);
    data.extend(text("News"));
    data.extend(words(&[0x37c1011c, 100]));
    data
}

fn message(id: u32, body: &str, album: Option<i64>) -> Bytes {
    let flags = if album.is_some() { 1 << 17 } else { 0 };
    let date = 7000 + id * 10;
    let mut data = words(&[0xf901a47e, flags, 0, id, 0xa2a5371e, 70, 0, date]);
    data.extend(text(body));
    if let Some(key) = album {
        data.extend(key.to_le_bytes());
    }
    data
}

fn post(id: u32) -> Bytes {
    message(id, &format!("p{id}"), None)
}

fn at(date: u32, peer: u32, id: u32) -> Bytes {
    words(&[0x5059dc73, date, peer, 70, 0, id])
}

fn channel_at(id: u32) -> Bytes {
    at(7000 + id * 10, 0xa2a5371e, id)
}

fn settings(filters: &[u32]) -> Bytes {
    words(&[&[0x721251fe, 0, VECTOR, filters.len() as u32], filters].concat())
}

fn page(messages: &[Bytes], read: Option<u32>) -> Bytes {
    let mut data = words(&[0xb5704d14, if read.is_some() { 4 } else { 0 }]);
    data.extend(settings(&[2]));
    if let Some(id) = read {
        data.extend(channel_at(id));
    }
    data.extend(vector(messages));
    data.extend(vector(&[channel()]));
    data.extend(vector(&[]));
    data
}

fn posts(ids: &[u32]) -> Bytes {
    page(&ids.iter().map(|id| post(*id)).collect::<Vec<_>>(), None)
}

fn request(flags: u32, offset: Option<u32>, add: i32, limit: u32) -> Bytes {
    let mut data = words(&[0x9be28f71, flags, 5]);
    if let Some(id) = offset {
        data.extend(channel_at(id));
    }
    data.extend(words(&[add as u32, limit, 0, 0]));
    data
}

fn read_request(position: Bytes) -> Bytes {
    [words(&[0xb436c1ff, 5]), position].concat()
}

fn no_updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}

fn row(id: u32) -> Value {
    json!([70, 7000 + id * 10, id, [id], null])
}

fn rows(ids: &[u32]) -> Value {
    json!(ids.iter().map(|id| row(*id)).collect::<Vec<_>>())
}

fn mark(id: u32) -> Value {
    json!([7000 + id * 10, 70, id])
}

fn point(id: u32) -> Value {
    json!([7000 + id * 10, CHANNEL, id])
}

struct State {
    entries: Value,
    newer: bool,
    older: bool,
    read: Value,
    newest: Value,
    loading: [bool; 3],
    error: bool,
    generation: u32,
    top: bool,
    mark: Value,
}

impl State {
    fn empty() -> Self {
        State {
            entries: json!([]),
            newer: false,
            older: true,
            read: json!(null),
            newest: json!(null),
            loading: [false; 3],
            error: false,
            generation: 0,
            top: false,
            mark: json!(null),
        }
    }

    fn value(&self) -> Value {
        json!({"entries": self.entries, "newer": self.newer, "older": self.older, "read": self.read, "newest": self.newest, "loading": self.loading, "error": self.error, "generation": self.generation, "top": self.top, "mark": self.mark, "snapshot": true})
    }
}

fn idle() -> Value {
    json!([false, false, false])
}

fn check(actions: Vec<Value>, trace: Vec<Value>, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let inputs = [json!({"filter": 5, "actions": actions, "methods": methods})];
    assert_eq!(
        crate::common::batch("linked-feed_added", &inputs),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn window_pages_both_ways_merges_albums_and_jumps_to_the_newest_post() {
    let first = page(
        &[
            post(13),
            message(12, "album b", Some(9)),
            message(11, "album a", Some(9)),
            post(10),
        ],
        Some(11),
    );
    let album = json!([70, 7120, 12, [11, 12], 9]);
    let opened = State {
        entries: json!([row(13), album, row(10)]),
        newer: true,
        read: mark(11),
        newest: mark(20),
        generation: 1,
        mark: mark(11),
        ..State::empty()
    };
    let newer = State {
        entries: json!([row(20), row(13), album, row(10)]),
        newer: false,
        read: mark(11),
        newest: mark(20),
        generation: 1,
        mark: mark(11),
        ..State::empty()
    };
    let older = State {
        entries: json!([row(20), row(13), album, row(10), row(9)]),
        read: mark(11),
        newest: mark(20),
        generation: 1,
        mark: mark(11),
        ..State::empty()
    };
    let exhausted = State {
        entries: older.entries.clone(),
        older: false,
        read: mark(11),
        newest: mark(20),
        generation: 1,
        mark: mark(11),
        ..State::empty()
    };
    let jumped = State {
        entries: rows(&[31, 30]),
        older: true,
        read: mark(11),
        newest: mark(31),
        generation: 2,
        top: true,
        ..State::empty()
    };
    let emptied = State {
        older: false,
        read: mark(11),
        newest: mark(31),
        generation: 3,
        top: true,
        ..State::empty()
    };
    check(
        vec![
            json!(["enqueue", GET, [first, posts(&[20])]]),
            json!(["open", false]),
            json!(["wait", {"loading": idle(), "newestId": 20, "generation": 1}]),
            json!(["cache"]),
            json!(["stored", CHANNEL, [10, 11, 12, 13, 20]]),
            json!(["enqueue", GET, [posts(&[20, 13])]]),
            json!(["newer", false]),
            json!(["wait", {"loading": idle(), "newer": false}]),
            json!(["newer", false]),
            json!(["enqueue", GET, [posts(&[10, 9])]]),
            json!(["older"]),
            json!(["wait", {"loading": idle()}]),
            json!(["enqueue", GET, [posts(&[9])]]),
            json!(["older"]),
            json!(["wait", {"loading": idle(), "older": false}]),
            json!(["older"]),
            json!(["enqueue", GET, ["FIXTURE_REFUSED"]]),
            json!(["newer", true]),
            json!(["wait", {"loading": idle()}]),
            json!([
                "enqueue",
                GET,
                ["FIXTURE_REFUSED", posts(&[31, 30]), posts(&[])]
            ]),
            json!(["jump"]),
            json!(["now"]),
            json!(["jump"]),
            json!(["now"]),
            json!(["cache"]),
            json!(["jump"]),
            json!(["now"]),
            json!(["cache"]),
        ],
        vec![
            opened.value(),
            json!({"entries": opened.entries, "read": mark(11)}),
            json!([null, [2], ["p10", "album a", "album b", "p13", "p20"]]),
            newer.value(),
            older.value(),
            exhausted.value(),
            exhausted.value(),
            json!(false),
            exhausted.value(),
            json!(true),
            jumped.value(),
            json!({"entries": jumped.entries, "read": mark(11)}),
            json!(true),
            emptied.value(),
            json!({"entries": [], "read": mark(11)}),
        ],
        json!({(GET): [
            request(8, None, -50, 100),
            request(0, None, 0, 1),
            request(1, Some(13), -40, 40),
            request(1, Some(10), 0, 40),
            request(1, Some(9), 0, 40),
            request(1, Some(20), -40, 40),
            request(0, None, 0, 40),
            request(0, None, 0, 40),
            request(0, None, 0, 40)
        ]}),
    );
}

#[test]
fn held_window_sends_nothing_until_release_and_read_marks_only_move_forward() {
    let held = State {
        loading: [true, false, false],
        ..State::empty()
    };
    let opened = State {
        entries: rows(&[13, 10]),
        read: mark(14),
        newest: mark(13),
        generation: 1,
        mark: mark(14),
        ..State::empty()
    };
    let user = json!([9000, 9, 1]);
    let group = json!([9001, 8, 2]);
    let marked = State {
        entries: opened.entries.clone(),
        read: user.clone(),
        newest: mark(13),
        generation: 1,
        mark: mark(14),
        ..State::empty()
    };
    let grouped = State {
        entries: opened.entries.clone(),
        read: group.clone(),
        newest: mark(13),
        generation: 1,
        mark: mark(14),
        ..State::empty()
    };
    let remote = State {
        entries: opened.entries.clone(),
        read: json!([9500, 70, 3]),
        newest: mark(13),
        generation: 1,
        mark: mark(14),
        ..State::empty()
    };
    check(
        vec![
            json!(["open", true]),
            json!(["wait", {"snapshot": true}]),
            json!(["newer", true]),
            json!(["older"]),
            json!(["revalidate"]),
            json!(["read", point(14)]),
            json!(["readAll"]),
            json!(["settle"]),
            json!(["count", GET]),
            json!(["enqueue", GET, [posts(&[13, 10]), posts(&[13])]]),
            json!([
                "enqueue",
                READ,
                [no_updates(), "FIXTURE_REFUSED", no_updates()]
            ]),
            json!(["release"]),
            json!(["release"]),
            json!(["wait", {"loading": idle(), "newestId": 13, "generation": 1}]),
            json!(["waitRequests", READ, 1]),
            json!(["read", point(14)]),
            json!(["read", point(12)]),
            json!(["readAll"]),
            json!(["read", point(15)]),
            json!(["read", [9000, [0, 9], 1]]),
            json!(["now"]),
            json!(["waitRequests", READ, 2]),
            json!(["read", [9001, [1, 8], 2]]),
            json!(["waitRequests", READ, 3]),
            json!(["now"]),
            json!(["stored", CHANNEL, []]),
            json!(["remoteRead", [9500, CHANNEL, 3]]),
            json!(["wait", {"readId": 3}]),
            json!(["remoteRead", [100, CHANNEL, 4]]),
            json!(["settle"]),
            json!(["now"]),
        ],
        vec![
            held.value(),
            json!(0),
            opened.value(),
            marked.value(),
            grouped.value(),
            json!([group, [2], []]),
            remote.value(),
            remote.value(),
        ],
        json!({
            (GET): [request(8, None, -50, 100), request(0, None, 0, 1)],
            (READ): [
                read_request(channel_at(14)),
                read_request(words(&[0x5059dc73, 9000, 0x59511722, 9, 0, 1])),
                read_request(words(&[0x5059dc73, 9001, 0x36c6019a, 8, 0, 2]))
            ]
        }),
    );
}

#[test]
fn reopened_window_shows_the_snapshot_and_revalidation_picks_reload_probe_or_newer_page() {
    let opened = State {
        entries: rows(&[13]),
        read: mark(13),
        newest: mark(13),
        generation: 1,
        mark: mark(13),
        older: true,
        ..State::empty()
    };
    let cached = State {
        entries: rows(&[13]),
        read: mark(13),
        generation: 1,
        mark: mark(13),
        loading: [true, false, false],
        ..State::empty()
    };
    let failed = State {
        entries: rows(&[13]),
        read: mark(13),
        generation: 1,
        mark: mark(13),
        error: true,
        ..State::empty()
    };
    let reloaded = State {
        entries: rows(&[14, 13]),
        read: mark(13),
        newest: mark(14),
        generation: 2,
        mark: mark(13),
        ..State::empty()
    };
    let caught_up = State {
        entries: rows(&[15, 14, 13]),
        read: mark(13),
        newest: mark(15),
        generation: 2,
        mark: mark(13),
        ..State::empty()
    };
    let behind = State {
        entries: rows(&[15, 14, 13]),
        newer: true,
        read: mark(13),
        newest: mark(18),
        generation: 2,
        mark: mark(13),
        ..State::empty()
    };
    let not_modified = [words(&[0xc7a196e2]), settings(&[7])].concat();
    let emptied = State {
        older: false,
        read: mark(13),
        newest: mark(18),
        generation: 3,
        mark: mark(13),
        ..State::empty()
    };
    let refilled = State {
        entries: rows(&[19]),
        read: mark(18),
        newest: mark(19),
        generation: 4,
        mark: mark(18),
        ..State::empty()
    };
    check(
        vec![
            json!(["enqueue", GET, [page(&[post(13)], Some(13)), posts(&[13])]]),
            json!(["open", false]),
            json!(["wait", {"loading": idle(), "newestId": 13, "generation": 1}]),
            json!(["close"]),
            json!(["open", true]),
            json!(["wait", {"snapshot": true, "generation": 1}]),
            json!(["enqueue", GET, ["FIXTURE_REFUSED", "FIXTURE_REFUSED"]]),
            json!(["release"]),
            json!(["wait", {"loading": idle(), "error": true}]),
            json!(["waitRequests", GET, 4]),
            json!(["enqueue", GET, [posts(&[14, 13]), posts(&[14])]]),
            json!(["reload"]),
            json!(["wait", {"loading": idle(), "newestId": 14, "generation": 2}]),
            json!(["enqueue", GET, [posts(&[15]), posts(&[15, 14])]]),
            json!(["revalidate"]),
            json!(["wait", {"loading": idle(), "newestId": 15, "newer": false}]),
            json!(["waitRequests", GET, 8]),
            json!(["enqueue", GET, [posts(&[18]), "FIXTURE_REFUSED"]]),
            json!(["revalidate"]),
            json!(["wait", {"loading": idle(), "newestId": 18, "newer": true}]),
            json!(["settle"]),
            json!(["now"]),
            json!(["enqueue", GET, [posts(&[18])]]),
            json!(["revalidate"]),
            json!(["waitRequests", GET, 11]),
            json!(["settle"]),
            json!(["now"]),
            json!(["enqueue", GET, [not_modified, "FIXTURE_REFUSED"]]),
            json!(["reload"]),
            json!(["wait", {"loading": idle(), "generation": 3}]),
            json!(["stored", CHANNEL, []]),
            json!(["newer", true]),
            json!(["older"]),
            json!(["readAll"]),
            json!(["settle"]),
            json!(["enqueue", GET, [posts(&[19]), posts(&[19])]]),
            json!(["revalidate"]),
            json!(["wait", {"loading": idle(), "newestId": 19, "generation": 4}]),
            json!(["revalidate"]),
            json!(["reload"]),
            json!(["revalidate"]),
            json!(["newer", true]),
            json!(["older"]),
            json!(["waitRequests", GET, 19]),
            json!(["settle"]),
            json!(["count", GET]),
        ],
        vec![
            opened.value(),
            cached.value(),
            failed.value(),
            reloaded.value(),
            caught_up.value(),
            behind.value(),
            behind.value(),
            behind.value(),
            emptied.value(),
            json!([null, [7], []]),
            refilled.value(),
            json!(19),
        ],
        json!({}),
    );
}

fn held(gate: &str, data: Bytes) -> Value {
    json!({"gate": gate, "data": data})
}

fn supergroup(id: u32, forum: bool) -> Bytes {
    let flags = (1 << 8) | (1 << 13) | if forum { 1 << 30 } else { 0 };
    let mut data = words(&[0x7ad15240, flags, 0, id, 0, 2070, 0]);
    data.extend(text("Group"));
    data.extend(words(&[0x37c1011c, 100]));
    data
}

fn reply(peer: u32, id: u32) -> Bytes {
    let date = 7000 + id * 10;
    let header = [0xddb5ab75, (1 << 4) | (1 << 1), 5, 4];
    let mut data = words(&[0xf901a47e, 1 << 3, 0, id, 0xa2a5371e, peer, 0]);
    data.extend(words(&header));
    data.extend(words(&[date]));
    data.extend(text("answer"));
    data
}

fn first_page_state() -> State {
    State {
        entries: rows(&[13, 10]),
        newest: mark(13),
        generation: 1,
        ..State::empty()
    }
}

#[test]
fn a_jump_asked_while_held_is_dropped_when_the_first_page_lands_before_its_answer() {
    check(
        vec![
            json!([
                "enqueue",
                GET,
                [posts(&[13, 10]), posts(&[13]), posts(&[31])]
            ]),
            json!(["open", true]),
            json!(["wait", {"snapshot": true}]),
            json!(["jumpAsync"]),
            json!(["release"]),
            json!(["wait", {"loading": idle(), "newestId": 13, "generation": 1}]),
            json!(["waitRequests", GET, 3]),
            json!(["barrier"]),
            json!(["jumps", 0]),
            json!(["now"]),
        ],
        vec![
            State {
                loading: [true, false, false],
                ..State::empty()
            }
            .value(),
            first_page_state().value(),
            json!([]),
            first_page_state().value(),
        ],
        json!({(GET): [
            request(8, None, -50, 100),
            request(0, None, 0, 1),
            request(0, None, 0, 40)
        ]}),
    );
}

#[test]
fn a_jump_answered_before_the_held_first_page_completes_and_is_then_replaced_by_it() {
    let jumped = State {
        entries: rows(&[31, 30]),
        newest: mark(31),
        loading: [true, false, false],
        generation: 1,
        top: true,
        ..State::empty()
    };
    let replaced = State {
        entries: rows(&[13, 10]),
        newer: true,
        newest: mark(31),
        generation: 2,
        ..State::empty()
    };
    check(
        vec![
            json!([
                "enqueue",
                GET,
                [
                    held("first", posts(&[13, 10])),
                    posts(&[13]),
                    posts(&[31, 30])
                ]
            ]),
            json!(["open", true]),
            json!(["wait", {"snapshot": true}]),
            json!(["jumpAsync"]),
            json!(["release"]),
            json!(["jumps", 1]),
            json!(["now"]),
            json!(["open reply", "first"]),
            json!(["wait", {"loading": idle(), "generation": 2}]),
        ],
        vec![
            State {
                loading: [true, false, false],
                ..State::empty()
            }
            .value(),
            json!([true]),
            jumped.value(),
            replaced.value(),
        ],
        json!({(GET): [
            request(8, None, -50, 100),
            request(0, None, 0, 1),
            request(0, None, 0, 40)
        ]}),
    );
}

#[test]
fn a_refused_older_page_keeps_the_window_and_the_other_half_of_an_album_joins_its_entry() {
    let opened = State {
        entries: json!([row(13), [70, 7120, 12, [12], 9]]),
        newest: mark(13),
        generation: 1,
        ..State::empty()
    };
    let joined = State {
        entries: json!([row(13), [70, 7120, 12, [11, 12], 9]]),
        newest: mark(13),
        generation: 1,
        older: false,
        ..State::empty()
    };
    let jumped = State {
        entries: rows(&[30]),
        newest: mark(30),
        generation: 2,
        top: true,
        ..State::empty()
    };
    check(
        vec![
            json!([
                "enqueue",
                GET,
                [
                    page(&[post(13), message(12, "half b", Some(9))], None),
                    posts(&[13])
                ]
            ]),
            json!(["open", false]),
            json!(["wait", {"loading": idle(), "newestId": 13, "generation": 1}]),
            json!(["enqueue", GET, ["FIXTURE_REFUSED"]]),
            json!(["older"]),
            json!(["wait", {"loading": idle()}]),
            json!([
                "enqueue",
                GET,
                [page(&[message(11, "half a", Some(9))], None)]
            ]),
            json!(["older"]),
            json!(["wait", {"loading": idle(), "older": false}]),
            json!(["older"]),
            json!(["enqueue", GET, [posts(&[30, 30])]]),
            json!(["jump"]),
            json!(["now"]),
        ],
        vec![
            opened.value(),
            opened.value(),
            joined.value(),
            json!(true),
            jumped.value(),
        ],
        json!({(GET): [
            request(8, None, -50, 100),
            request(0, None, 0, 1),
            request(1, Some(12), 0, 40),
            request(1, Some(12), 0, 40),
            request(0, None, 0, 40)
        ]}),
    );
}

#[test]
fn a_forum_reply_without_the_topic_flag_is_stored_in_the_general_topic() {
    let mut data = words(&[0xb5704d14, 0]);
    data.extend(settings(&[2]));
    data.extend(vector(&[reply(70, 20), reply(71, 21)]));
    data.extend(vector(&[supergroup(70, false), supergroup(71, true)]));
    data.extend(vector(&[]));
    check(
        vec![
            json!(["enqueue", GET, [data, posts(&[])]]),
            json!(["open", false]),
            json!(["wait", {"loading": idle(), "generation": 1}]),
            json!(["threads", CHANNEL, [20]]),
            json!(["threads", [2, 71], [21]]),
        ],
        vec![
            State {
                entries: json!([[71, 7210, 21, [21], null], [70, 7200, 20, [20], null]]),
                generation: 1,
                ..State::empty()
            }
            .value(),
            json!([4]),
            json!([1]),
        ],
        json!({(GET): [
            request(8, None, -50, 100),
            request(0, None, 0, 1)
        ]}),
    );
}
