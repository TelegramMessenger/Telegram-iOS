use serde_json::{json, Value};

const HISTORY: &str = "messages.getHistory";
const MESSAGES: &str = "messages.getMessages";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const REPLIES: &str = "messages.getReplies";
const SEARCH: &str = "messages.search";
const DIALOGS: &str = "messages.getDialogs";
const TOPICS: &str = "messages.getForumTopics";
const READ: &str = "messages.readHistory";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const CHANNEL_READ: &str = "channels.readHistory";
const THREAD_READ: &str = "messages.readDiscussion";
const VECTOR: u32 = 0x1cb5c415;
const MAX: u32 = 0x7fffffff;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn ok(parts: &[u32]) -> Value {
    json!({"ok": words(parts)})
}

fn error(code: i32, text: &str) -> Value {
    json!({"error": [code, text]})
}

fn empty_page() -> Value {
    ok(&[0x1d73e7ea, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0])
}

fn user(id: u32) -> [u32; 5] {
    [0xdde8a54c, id, 0, id + 1000, 0]
}

fn channel(id: u32) -> [u32; 5] {
    [0x27bcbbfc, id, 0, id + 1000, 0]
}

fn request(constructor: u32, peer: [u32; 5], rest: &[u32]) -> Vec<u8> {
    let mut parts = vec![constructor];
    parts.extend(peer);
    parts.extend(rest);
    words(&parts)
}

fn history(peer: [u32; 5], rest: [u32; 8]) -> Vec<u8> {
    request(0x4423e6c5, peer, &rest)
}

fn newest_page(peer: [u32; 5]) -> Vec<u8> {
    history(peer, [MAX, 0, 0, 50, MAX, 0, 0, 0])
}

fn replies(thread: u32) -> Vec<u8> {
    request(
        0x22ddd30c,
        channel(9),
        &[thread, MAX, 0, 0, 50, MAX, 0, 0, 0],
    )
}

fn sent(method: &str, payloads: &[Vec<u8>]) -> Value {
    json!([method, payloads])
}

fn requests(method: &str) -> Value {
    json!({"op": "requests", "method": method})
}

fn wait_requests(method: &str, count: u64) -> Value {
    json!({"op": "waitRequests", "method": method, "count": count})
}

fn wait_log(event: &str) -> Value {
    json!({"op": "waitLog", "event": event})
}

fn count(method: &str) -> Value {
    json!({"op": "count", "method": method})
}

fn sleep(ms: u64) -> Value {
    json!({"op": "sleep", "ms": ms})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn mark(name: &str) -> Value {
    json!({"op": "mark", "name": name})
}

fn holes(peer: [u64; 2]) -> Value {
    json!({"op": "holes", "peer": peer})
}

fn range(peer: [u64; 2]) -> Value {
    json!({"peer": peer, "range": [2147483646u32, 1], "count": 50})
}

fn thread_range(thread: u64) -> Value {
    json!({"peer": [2, 9], "thread": thread, "range": [2147483646u32, 1], "count": 50})
}

fn when_ended(id: u64, entry: Value) -> Value {
    json!({"op": "whenEnded", "id": id, "entry": entry})
}

fn show(name: &str, entries: Vec<Value>) -> Value {
    json!({"op": name, "entries": entries})
}

fn check(mut spec: Value, actions: Vec<Value>, expected: Value) {
    super::require_linked_backend();
    spec["actions"] = Value::Array(actions);
    let inputs = [false, true].map(|single| {
        let mut input = spec.clone();
        input["single"] = json!(single);
        input
    });
    let outputs = crate::common::batch("linked-core_host_views", &inputs);
    for (single, output) in [false, true].into_iter().zip(outputs) {
        assert_eq!(output, expected, "single machine {single}");
    }
}

#[test]
fn a_view_hole_is_filled_once_and_a_definite_error_ends_the_fill_keeping_the_hole() {
    let around = json!({"peer": [2, 9], "around": 40, "count": 50});
    check(
        json!({
            "seed": {"users": [7], "channels": [{"peer": [2, 9], "pts": 5}]},
            "replies": {HISTORY: [empty_page(), error(400, "CHAT_ADMIN_REQUIRED")]}
        }),
        vec![
            op("startOthers"),
            holes([0, 7]),
            when_ended(1, range([0, 7])),
            json!({"op": "history", "entries": [range([0, 7])], "references": true}),
            wait_log("ended:1"),
            holes([0, 7]),
            op("openPeers"),
            when_ended(2, around.clone()),
            show("history", vec![around]),
            wait_log("ended:2"),
            holes([2, 9]),
            op("openPeers"),
            requests(HISTORY),
            show("history", vec![]),
            sleep(1500),
            op("openPeers"),
        ],
        json!([
            ["holes", [[1, 2147483646u32]]],
            "ended:1",
            ["holes", []],
            ["openPeers", [7]],
            "ended:2",
            ["holes", [[1, 2147483646u32]]],
            ["openPeers", [7, 9]],
            sent(
                HISTORY,
                &[
                    newest_page(user(7)),
                    history(channel(9), [40, 0, (-25i32) as u32, 50, MAX, 0, 0, 0])
                ]
            ),
            ["openPeers", []]
        ]),
    );
}

#[test]
fn a_transient_page_or_confirmation_failure_fetches_the_page_again_before_anything_is_deleted() {
    check(
        json!({
            "seed": {"users": [7], "messages": [{"peer": [0, 7], "id": 5}, {"peer": [0, 7], "id": 6}]},
            "replies": {
                HISTORY: [error(500, "INTERNAL"), empty_page(), empty_page()],
                MESSAGES: [error(500, "INTERNAL"), empty_page()]
            }
        }),
        vec![
            op("startOthers"),
            holes([0, 7]),
            when_ended(1, range([0, 7])),
            show("history", vec![range([0, 7])]),
            wait_log("ended:1"),
            holes([0, 7]),
            requests(HISTORY),
            requests(MESSAGES),
        ],
        json!([
            ["holes", [[1, 5]]],
            "ended:1",
            ["holes", []],
            sent(
                HISTORY,
                &[
                    newest_page(user(7)),
                    newest_page(user(7)),
                    newest_page(user(7))
                ]
            ),
            sent(
                MESSAGES,
                &[
                    words(&[0x63c66506, VECTOR, 2, 0xa676a322, 5, 0xa676a322, 6]),
                    words(&[0x63c66506, VECTOR, 2, 0xa676a322, 5, 0xa676a322, 6])
                ]
            )
        ]),
    );
}

#[test]
fn preload_thread_opener_sparse_and_validation_sources_each_build_their_own_request() {
    let mut sparse = range([0, 8]);
    sparse["tag"] = json!(2);
    let mut slow_page = empty_page();
    slow_page["delay"] = json!(500);
    check(
        json!({
            "seed": {
                "users": [7, 8],
                "channels": [{"peer": [2, 9], "pts": 5, "group": true}],
                "messages": [{"peer": [2, 9], "id": 30, "thread": 30}]
            },
            "replies": {
                HISTORY: [empty_page(), empty_page(), error(400, "PEER_ID_INVALID")],
                REPLIES: [slow_page, empty_page(), error(400, "MSG_ID_INVALID")],
                CHANNEL_MESSAGES: [empty_page()],
                SEARCH: [empty_page()]
            }
        }),
        vec![
            op("startOthers"),
            when_ended(1, range([0, 7])),
            show("preload", vec![range([0, 7])]),
            wait_log("ended:1"),
            holes([0, 7]),
            show("preload", vec![]),
            json!({"op": "opener", "id": 2, "entry": thread_range(30), "occupied": true}),
            json!({"op": "opener", "id": 3, "entry": thread_range(30), "occupied": true}),
            op("openPeers"),
            wait_log("opener:3:[]"),
            op("openPeers"),
            json!({"op": "thread", "id": 1, "entry": thread_range(31)}),
            wait_requests(REPLIES, 2),
            sleep(200),
            op("openPeers"),
            json!({"op": "thread", "id": 1}),
            json!({"op": "sparse", "id": 4, "entry": sparse}),
            wait_log("sparse:4:[]"),
            json!({"op": "opener", "id": 5, "entry": thread_range(32)}),
            wait_log("opener:5:nil"),
            when_ended(6, range([0, 99])),
            show("history", vec![range([0, 99])]),
            wait_log("ended:6"),
            json!({"op": "resetPeer", "peer": [0, 99]}),
            json!({"op": "validations", "id": 1, "batches": [{"peer": [2, 9], "ids": [30, 31]}]}),
            wait_requests(CHANNEL_MESSAGES, 1),
            sleep(200),
            json!({"op": "validations", "id": 1, "batches": []}),
            sleep(1500),
            op("openPeers"),
            requests(HISTORY),
            requests(REPLIES),
            requests(CHANNEL_MESSAGES),
            requests(SEARCH),
        ],
        json!([
            "ended:1",
            ["holes", []],
            ["openPeers", [9]],
            "opener:2:[]",
            "opener:3:[]",
            ["openPeers", []],
            ["openPeers", [9]],
            "sparse:4:[]",
            "opener:5:nil",
            "ended:6",
            ["openPeers", [99]],
            sent(
                HISTORY,
                &[
                    newest_page(user(7)),
                    history(channel(9), [32, 0, 0, 2, 32, 29, 1061, 255])
                ]
            ),
            sent(REPLIES, &[replies(30), replies(31), replies(32)]),
            sent(
                CHANNEL_MESSAGES,
                &[words(&[
                    0xad8c9a23, 0xf35aec28, 9, 0, 1009, 0, VECTOR, 1, 0xa676a322, 30
                ])]
            ),
            sent(
                SEARCH,
                &[words(&[
                    0x29ee847a, 0, 0xdde8a54c, 8, 0, 1008, 0, 0, 0x9eddf188, 0, 0, MAX, 0, 50, MAX,
                    0, 0, 0
                ])]
            )
        ]),
    );
}

#[test]
fn background_history_waits_for_the_hold_to_release_and_stops_at_teardown() {
    check(
        json!({
            "cap": 2500,
            "seed": {"users": [7, 8]},
            "replies": {HISTORY: [empty_page()]}
        }),
        vec![
            op("launch"),
            wait_requests("updates.getDifference", 1),
            show("preload", vec![range([0, 7])]),
            show("preload", vec![]),
            sleep(1500),
            show("preload", vec![range([0, 8])]),
            count(HISTORY),
            wait_requests(HISTORY, 1),
            sleep(200),
            requests(HISTORY),
            requests("updates.getDifference"),
            op("stop"),
            show("history", vec![range([0, 7])]),
            sleep(100),
            count(HISTORY),
        ],
        json!([
            "messages.getHistory:0",
            sent(HISTORY, &[newest_page(user(8))]),
            sent(
                "updates.getDifference",
                &[words(&[0x19c2f763, 1, 10, 10000, 100, 1])]
            ),
            "messages.getHistory:1"
        ]),
    );
}

#[test]
fn a_chat_list_hole_reads_the_stored_state_first_retries_and_is_wanted_again_only_while_shown() {
    let shown = |holes: Value| json!({"op": "chatList", "holes": holes});
    let again = json!({"op": "chatListAgain", "hole": [0, 500, 3, 7]});
    let empty = ok(&[0x2dfdd993, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0]);
    let page = |flags: u32, folder: u32, date: u32, id: u32| {
        let mut parts = vec![0xa0f4cb4f, flags, folder, date, id];
        parts.extend(user(7));
        parts.extend([100, 0, 0]);
        words(&parts)
    };
    check(
        json!({
            "seed": {"users": [7]},
            "replies": {DIALOGS: [error(500, "INTERNAL"), empty]}
        }),
        vec![
            shown(json!([[0, 500, 3, 7]])),
            wait_requests(DIALOGS, 2),
            op("settle"),
            again.clone(),
            wait_requests(DIALOGS, 3),
            shown(json!([])),
            again,
            shown(json!([[1, 400, 2, 7]])),
            wait_requests(DIALOGS, 4),
            shown(json!([])),
            sleep(100),
            requests(DIALOGS),
        ],
        json!([sent(
            DIALOGS,
            &[
                page(2, 0, 500, 3),
                page(2, 0, 500, 3),
                page(2, 0, 500, 3),
                page(3, 1, 400, 2)
            ]
        )]),
    );
}

#[test]
fn a_topic_list_hole_retries_and_pages_from_its_boundary() {
    let shown = |holes: Value| json!({"op": "topics", "holes": holes});
    let again = json!({"op": "topicsAgain", "hole": {"peer": [2, 11]}});
    let empty = ok(&[
        0xa9ce6e95, 0, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0, 1,
    ]);
    let page = |date: u32, id: u32, topic: u32| {
        let mut parts = vec![0xc68c219a, 0];
        parts.extend(channel(11));
        parts.extend([date, id, topic, 100]);
        words(&parts)
    };
    check(
        json!({
            "seed": {
                "users": [7],
                "channels": [{"peer": [2, 11], "pts": 3, "group": true, "forum": true}]
            },
            "replies": {TOPICS: [error(500, "INTERNAL"), empty]}
        }),
        vec![
            op("startOthers"),
            shown(json!([{"peer": [2, 11]}])),
            wait_requests(TOPICS, 2),
            op("settle"),
            again.clone(),
            wait_requests(TOPICS, 3),
            shown(json!([])),
            again,
            shown(json!([{"peer": [2, 11], "index": [500, 42, 43]}])),
            wait_requests(TOPICS, 4),
            shown(json!([])),
            sleep(100),
            requests(TOPICS),
        ],
        json!([sent(
            TOPICS,
            &[
                page(0, 0, 0),
                page(0, 0, 0),
                page(0, 0, 0),
                page(500, 43, 42)
            ]
        )]),
    );
}

#[test]
fn reads_push_and_retry_while_validations_wait_for_the_launch_release() {
    let chats = |entries: Value| json!({"op": "readStates", "threads": false, "entries": entries});
    let pushed = json!({"peer": [0, 7], "mark": 5, "push": true});
    let validated = json!({"peer": [0, 8], "mark": 0, "push": false});
    let top = ok(&[
        0x1d73e7ea, VECTOR, 1, 0xf901a47e, 0, 0, 5, 0x59511722, 8, 0, 900, 0, VECTOR, 0, VECTOR, 0,
        VECTOR, 0,
    ]);
    let read = request(0x0e306d3a, user(7), &[5]);
    let thread = request(0xf731a9f4, channel(9), &[30, 31]);
    let mut validation = vec![0xe470bcfd, VECTOR, 1, 0xfcaafeb7];
    validation.extend(user(8));
    check(
        json!({
            "cap": 200,
            "seed": {
                "users": [7, 8],
                "channels": [{"peer": [2, 9], "pts": 5}],
                "messages": [{"peer": [0, 7], "id": 5}, {"peer": [0, 8], "id": 5}],
                "reads": [
                    {"peer": [0, 7], "read": 5, "known": 5},
                    {"peer": [0, 8], "read": 0, "known": 5},
                    {"peer": [2, 9], "read": 4, "known": 4}
                ]
            },
            "replies": {
                READ: [error(500, "INTERNAL"), ok(&[0x84d19185, 11, 0])],
                PEER_DIALOGS: [error(400, "PEER_ID_INVALID")],
                CHANNEL_READ: [ok(&[0x997275b5])],
                THREAD_READ: [error(500, "INTERNAL"), ok(&[0x997275b5])],
                HISTORY: [top]
            }
        }),
        vec![
            op("startOthers"),
            chats(json!([pushed])),
            wait_requests(READ, 2),
            sleep(200),
            chats(json!([pushed, validated])),
            sleep(200),
            count(PEER_DIALOGS),
            chats(json!([{"peer": [2, 9], "mark": 4, "push": true}])),
            wait_requests(CHANNEL_READ, 1),
            sleep(200),
            json!({"op": "readStates", "threads": true, "entries": [
                {"peer": [2, 9], "thread": 30, "mark": 31, "push": true},
                {"peer": [2, 9], "thread": 32, "mark": 0, "push": false}
            ]}),
            wait_requests(THREAD_READ, 2),
            sleep(200),
            json!({"op": "readCommitEnded", "entry": pushed}),
            wait_requests(READ, 3),
            json!({"op": "readCommitEnded", "entry": {"peer": [0, 7]}}),
            sleep(200),
            chats(json!([validated])),
            count(PEER_DIALOGS),
            op("launch"),
            wait_requests(PEER_DIALOGS, 1),
            sleep(200),
            requests(READ),
            requests(HISTORY),
            requests(PEER_DIALOGS),
            requests(CHANNEL_READ),
            requests(THREAD_READ),
            count(READ),
        ],
        json!([
            "messages.getPeerDialogs:0",
            "messages.getPeerDialogs:0",
            sent(READ, &[read.clone(), read.clone(), read]),
            sent(HISTORY, &[history(user(8), [MAX, MAX, 0, 1, MAX, 1, 0, 0])]),
            sent(PEER_DIALOGS, &[words(&validation)]),
            sent(
                CHANNEL_READ,
                &[words(&[0xcc104937, 0xf35aec28, 9, 0, 1009, 0, 4])]
            ),
            sent(THREAD_READ, &[thread.clone(), thread]),
            "messages.readHistory:3"
        ]),
    );
}

#[test]
fn reference_wants_go_out_per_chat_and_kind_and_are_sent_again_for_new_items() {
    let item = |kind: u64, peer: [u64; 2], id: u64, target: u64, visible: bool| {
        json!({
            "kind": kind, "key": peer, "source": peer, "id": id,
            "target": target, "targetPeer": peer, "visible": visible
        })
    };
    let work = |items: Vec<Value>| json!({"op": "refs", "work": items});
    check(
        json!({
            "seed": {"users": [7], "channels": [{"peer": [2, 9], "pts": 5}]},
            "replies": {
                MESSAGES: [empty_page()],
                CHANNEL_MESSAGES: [error(400, "CHANNEL_PRIVATE")]
            }
        }),
        vec![
            op("startOthers"),
            op("references"),
            work(vec![
                item(0, [0, 7], 5, 3, false),
                item(1, [2, 9], 9, 2, true),
            ]),
            wait_requests(MESSAGES, 1),
            wait_requests(CHANNEL_MESSAGES, 1),
            sleep(200),
            work(vec![
                item(0, [0, 7], 5, 3, true),
                item(0, [0, 7], 6, 4, false),
            ]),
            wait_requests(MESSAGES, 2),
            sleep(200),
            work(vec![]),
            sleep(200),
            requests(MESSAGES),
            requests(CHANNEL_MESSAGES),
        ],
        json!([
            "references:true",
            sent(
                MESSAGES,
                &[
                    words(&[0x63c66506, VECTOR, 1, 0xbad88395, 5]),
                    words(&[0x63c66506, VECTOR, 2, 0xbad88395, 5, 0xbad88395, 6])
                ]
            ),
            sent(
                CHANNEL_MESSAGES,
                &[words(&[
                    0xad8c9a23, 0xf35aec28, 9, 0, 1009, 0, VECTOR, 1, 0xa676a322, 2
                ])]
            )
        ]),
    );
}

#[test]
fn an_extension_ignores_every_view_feed_and_answers_a_fill_with_nothing() {
    let pushed = json!({"peer": [0, 7], "mark": 5, "push": true});
    check(
        json!({
            "extension": true,
            "seed": {
                "users": [7],
                "channels": [{"peer": [2, 9], "pts": 5}],
                "reads": [{"peer": [0, 7], "read": 5, "known": 5}]
            }
        }),
        vec![
            op("startOthers"),
            show("history", vec![range([0, 7])]),
            show("preload", vec![range([0, 7])]),
            json!({"op": "thread", "id": 1, "entry": thread_range(31)}),
            json!({"op": "opener", "id": 2, "entry": thread_range(30), "occupied": true}),
            json!({"op": "sparse", "id": 3, "entry": range([0, 7])}),
            mark("filled"),
            json!({"op": "resetPeer", "peer": [0, 7]}),
            json!({"op": "validations", "id": 1, "batches": [{"peer": [2, 9], "ids": [30]}]}),
            json!({"op": "chatList", "holes": [[0, 500, 3, 7]]}),
            json!({"op": "topics", "holes": [{"peer": [2, 9]}]}),
            json!({"op": "readStates", "threads": false, "entries": [pushed]}),
            json!({"op": "refs", "work": [{
                "kind": 0, "key": [0, 7], "source": [0, 7], "id": 5,
                "target": 3, "targetPeer": [0, 7], "visible": true
            }]}),
            sleep(1500),
            op("openPeers"),
            count(HISTORY),
            count(REPLIES),
            count(CHANNEL_MESSAGES),
            count(DIALOGS),
            count(TOPICS),
            count(READ),
            count(MESSAGES),
        ],
        json!([
            "opener:2:nil",
            "sparse:3:nil",
            "mark:filled",
            ["openPeers", []],
            "messages.getHistory:0",
            "messages.getReplies:0",
            "channels.getMessages:0",
            "messages.getDialogs:0",
            "messages.getForumTopics:0",
            "messages.readHistory:0",
            "messages.getMessages:0"
        ]),
    );
}

#[test]
fn a_reference_want_off_screen_waits_for_the_release_and_a_transient_error_retries_it() {
    let request = words(&[0x63c66506, VECTOR, 1, 0xbad88395, 5]);
    check(
        json!({
            "cap": 1500,
            "seed": {"users": [7]},
            "replies": {
                "updates.getDifference": [error(500, "INTERNAL")],
                MESSAGES: [error(500, "INTERNAL"), empty_page()]
            }
        }),
        vec![
            op("launch"),
            wait_requests("updates.getDifference", 1),
            sleep(500),
            json!({"op": "refs", "work": [{
                "kind": 0, "key": [0, 7], "source": [0, 7], "id": 5,
                "target": 3, "targetPeer": [0, 7], "visible": false
            }]}),
            sleep(100),
            count(MESSAGES),
            wait_requests(MESSAGES, 2),
            requests(MESSAGES),
        ],
        json!([
            "messages.getMessages:0",
            sent(MESSAGES, &[request.clone(), request])
        ]),
    );
}

#[test]
fn a_fill_in_flight_whose_hole_stays_gone_past_the_grace_is_cancelled_and_asked_anew() {
    check(
        json!({"seed": {"users": [7]}}),
        vec![
            op("startOthers"),
            show("preload", vec![range([0, 7])]),
            wait_requests(HISTORY, 1),
            show("preload", vec![]),
            show("preload", vec![range([0, 7])]),
            sleep(1500),
            count(HISTORY),
            show("preload", vec![]),
            sleep(1500),
            show("preload", vec![range([0, 7])]),
            wait_requests(HISTORY, 2),
            requests(HISTORY),
        ],
        json!([
            "messages.getHistory:1",
            sent(HISTORY, &[newest_page(user(7)), newest_page(user(7))])
        ]),
    );
}
