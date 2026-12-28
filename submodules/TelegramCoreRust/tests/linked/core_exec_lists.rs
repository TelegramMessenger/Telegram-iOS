use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}
fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}
fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_exec_lists", &[input])[0]
        .as_array()
        .unwrap()
        .clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn gated(bytes: Vec<u8>, gate: &str) -> Value {
    json!({ "ok": bytes, "gate": gate })
}
fn error(code: i32, description: &str) -> Value {
    json!({ "error": [code, description] })
}

const T: u32 = 1700000000;
const CHANNEL: [i64; 2] = [2, 300];
const ACCOUNT: [i64; 2] = [0, 1000];
const DIFF: &str = "updates.getDifference";
const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const TOPICS: &str = "messages.getForumTopics";
const TOPICS_BY_ID: &str = "messages.getForumTopicsByID";
const SAVED: &str = "messages.getSavedDialogs";
const SAVED_BY_ID: &str = "messages.getSavedDialogsByID";
const CHANNEL_DIFF: &str = "updates.getChannelDifference";

fn user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    join(&[w(&[0xb1b8cc83, 3, 0, a, b, 1, 0]), text("U")])
}
fn peer_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x59511722, a, b])
}
fn peer_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xa2a5371e, a, b])
}
fn input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    let [c, d] = long(1000 + id);
    w(&[0xdde8a54c, a, b, c, d])
}
fn fetched_input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xdde8a54c, a, b, 1, 0])
}
fn input_channel_peer(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x27bcbbfc, a, b, 1, 0])
}
fn channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    join(&[
        w(&[0x7ad15240, (1 << 8) | (1 << 13), 0, a, b, 1, 0]),
        text("Channel"),
        w(&[0x37c1011c, 0]),
    ])
}
fn message(id: u32, from: i64, date: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(from),
        peer_user(from),
        w(&[date]),
        text("top"),
    ])
}
fn channel_message(id: u32, channel: i64, date: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 14, 0, id]),
        peer_channel(channel),
        w(&[date]),
        text("post"),
    ])
}
fn saved_message(id: u32, saved: i64, date: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 28) | (1 << 8), 0, id]),
        peer_user(1000),
        peer_user(1000),
        peer_user(saved),
        w(&[date]),
        text("saved"),
    ])
}
fn settings() -> Vec<u8> {
    w(&[0x99622c0c, 0])
}
fn dialog(peer: i64, top: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 0]),
        peer_user(peer),
        w(&[top, 0, 0, 0, 0, 0, 0]),
        settings(),
    ])
}
fn channel_dialog(id: i64, top: u32, pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 1]),
        peer_channel(id),
        w(&[top, 0, 0, 0, 0, 0, 0]),
        settings(),
        w(&[pts]),
    ])
}
fn dialogs(
    head: &[u32],
    entries: &[Vec<u8>],
    messages: &[Vec<u8>],
    chats: &[Vec<u8>],
    users: &[Vec<u8>],
) -> Vec<u8> {
    join(&[
        w(head),
        vector(entries),
        vector(messages),
        vector(chats),
        vector(users),
    ])
}
const ALL: [u32; 2] = [0x2dfdd993, 0];
const SLICE: [u32; 3] = [0xd1747044, 0, 10];
fn no_dialogs() -> Vec<u8> {
    dialogs(&ALL, &[], &[], &[], &[])
}
fn not_modified() -> Vec<u8> {
    w(&[0xf0e3e596, 0])
}
fn no_pinned() -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[0xa56c2a3e, 100, 5, T, 10, 0]),
    ])
}
fn two_users_slice() -> Vec<u8> {
    dialogs(
        &SLICE,
        &[dialog(200, 50), dialog(201, 40)],
        &[message(50, 200, T), message(40, 201, T - 10)],
        &[],
        &[user(200), user(201)],
    )
}
fn pinned_request(folder: u32) -> Vec<u8> {
    w(&[0xd6b94df2, folder])
}
fn top_request() -> Vec<u8> {
    w(&[0xa0f4cb4f, 2, 0, 0, 0, 0x7f3b18ea, 50, 0, 0])
}
fn next_request(flags: u32, folder: u32, date: u32, id: u32, user: i64) -> Vec<u8> {
    join(&[
        w(&[0xa0f4cb4f, flags, folder, date, id]),
        input_user(user),
        w(&[100, 0, 0]),
    ])
}
fn difference_empty(date: u32) -> Vec<u8> {
    w(&[0x5d75a138, date, 10])
}
fn channel_answer(pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xd29de13d, 1, pts]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn channel_request(pts: u32) -> Vec<u8> {
    let limit = if cfg!(debug_assertions) { 2 } else { 100 };
    w(&[
        0x03173d78, 0, 0xf35aec28, 300, 0, 1, 0, 0x94d42ee7, pts, limit,
    ])
}
fn launched(replies: Value, seed: Vec<Value>, actions: Vec<Value>, variant: &str) -> Vec<Value> {
    let mut replies = replies;
    let list = replies
        .as_object_mut()
        .unwrap()
        .entry(DIFF)
        .or_insert(json!([]))
        .as_array_mut()
        .unwrap();
    list.insert(0, ok(difference_empty(T)));
    let mut all_seed = vec![json!(["state", [100, 5, T, 10]])];
    all_seed.extend(seed);
    let mut all = vec![json!(["reset"]), json!(["idle"])];
    all.extend(actions);
    run(json!({
        "replies": replies,
        "seed": all_seed,
        "actions": all,
        "variant": if variant == "lean" { "core" } else { variant },
        "writes": if variant == "lean" { "lean" } else { "swift" }
    }))
}

fn top_hole_pages(variant: &str) {
    let result = launched(
        json!({
            PINNED: [ok(no_pinned())],
            DIALOGS: [ok(two_users_slice()), ok(not_modified())]
        }),
        vec![json!(["user", [0, 200]]), json!(["message", [0, 200], 60])],
        vec![
            json!(["showChats", 0]),
            json!(["wait", DIALOGS, 2]),
            json!(["waitChatHoles", 0, 0]),
            json!(["settle"]),
            json!(["chatList", 0]),
            json!(["messages", [0, 200]]),
            json!(["messages", [0, 201]]),
            json!(["holes", [0, 200]]),
            json!(["requests", [PINNED, DIALOGS]]),
        ],
        variant,
    );
    assert_eq!(
        result,
        vec![
            json!([[0, 201, 40, -1], [0, 200, 50, -1]]),
            json!([[50, "top", T, 68, 0], [60, "seeded", 1060, 4, 0]]),
            json!([[40, "top", T - 10, 68, 0]]),
            json!([[1, i32::MAX - 1]]),
            json!({
                PINNED: [pinned_request(0)],
                DIALOGS: [
                    top_request(),
                    join(&[
                        w(&[0xa0f4cb4f, 2, 0, T - 10, 40]),
                        fetched_input_user(201),
                        w(&[100, 0, 0]),
                    ])
                ]
            }),
        ],
        "{variant}"
    );
}

#[test]
fn the_top_hole_stores_its_page_and_the_next_page_closes_the_list() {
    top_hole_pages("core");
}

#[test]
fn the_proved_writes_store_the_page_tops_the_same_way() {
    top_hole_pages("lean");
}

#[test]
fn a_refused_page_is_asked_again_with_the_same_request() {
    let result = launched(
        json!({
            PINNED: [ok(no_pinned()), ok(no_pinned())],
            DIALOGS: [error(400, "METHOD_INVALID"), ok(no_dialogs())]
        }),
        vec![],
        vec![
            json!(["showChats", 0]),
            json!(["wait", DIALOGS, 2]),
            json!(["waitChatHoles", 0, 0]),
            json!(["requests", [PINNED, DIALOGS]]),
        ],
        "core",
    );
    assert_eq!(
        result,
        vec![json!({
            PINNED: [pinned_request(0), pinned_request(0)],
            DIALOGS: [top_request(), top_request()]
        })]
    );
}

fn channel_page_hint(variant: &str) {
    let page = dialogs(
        &ALL,
        &[channel_dialog(300, 7, 60)],
        &[channel_message(7, 300, T)],
        &[channel(300)],
        &[],
    );
    let result = launched(
        json!({
            PINNED: [ok(no_pinned())],
            DIALOGS: [ok(page)],
            CHANNEL_DIFF: [ok(channel_answer(60))]
        }),
        vec![json!(["megagroup", CHANNEL, {"pts": 50}])],
        vec![
            json!(["showChats", 0]),
            json!(["waitChannelPts", CHANNEL, 60]),
            json!(["waitChatHoles", 0, 0]),
            json!(["chatList", 0]),
            json!(["channelState", CHANNEL]),
            json!(["requests", [CHANNEL_DIFF]]),
        ],
        variant,
    );
    assert_eq!(
        result,
        vec![
            json!([[2, 300, 7, -1]]),
            json!([60]),
            json!({CHANNEL_DIFF: [channel_request(50)]}),
        ],
        "{variant}"
    );
}

#[test]
fn a_page_sends_its_channel_pts_to_the_channel_and_never_stores_them() {
    channel_page_hint("core");
}

#[test]
fn a_page_sends_its_channel_pts_to_the_channel_on_the_one_machine_variant() {
    channel_page_hint("oneMachine");
}

#[test]
fn an_answer_for_a_hole_the_store_does_not_have_writes_nothing() {
    let page = dialogs(
        &ALL,
        &[dialog(200, 50)],
        &[message(50, 200, T)],
        &[],
        &[user(200)],
    );
    let result = launched(
        json!({ DIALOGS: [ok(page), ok(not_modified())] }),
        vec![json!(["user", [0, 200]])],
        vec![
            json!(["chatHoleEntries", [[1, T, 3, 0, 200, 0]]]),
            json!(["wait", DIALOGS, 1]),
            json!(["quiet"]),
            json!(["chatHoleEntries", [[1, T, 2, 0, 200, 0]]]),
            json!(["wait", DIALOGS, 2]),
            json!(["quiet"]),
            json!(["messages", [0, 200]]),
            json!(["requests", [DIALOGS, PINNED]]),
        ],
        "core",
    );
    assert_eq!(
        result,
        vec![
            json!([]),
            json!({
                DIALOGS: [
                    next_request(3, 1, T, 3, 200),
                    next_request(3, 1, T, 2, 200)
                ],
                PINNED: []
            }),
        ]
    );
}

#[test]
fn a_page_sent_before_an_account_reset_writes_nothing() {
    let stale = dialogs(
        &ALL,
        &[dialog(200, 50)],
        &[message(50, 200, T)],
        &[],
        &[user(200)],
    );
    let result = launched(
        json!({
            DIFF: [ok(w(&[0x4afe8f6d, 500])), ok(difference_empty(T + 5))],
            PINNED: [ok(no_pinned()), ok(no_pinned())],
            DIALOGS: [gated(stale, "page"), ok(no_dialogs())]
        }),
        vec![],
        vec![
            json!(["showChats", 0]),
            json!(["wait", DIALOGS, 1]),
            json!(["push", w(&[0xe317af7e])]),
            json!(["wait", DIALOGS, 2]),
            json!(["wait", DIFF, 3]),
            json!(["waitState", 500]),
            json!(["release", "page"]),
            json!(["quiet"]),
            json!(["messages", [0, 200]]),
            json!(["chatHoles", 0]),
            json!(["requests", [DIALOGS]]),
        ],
        "core",
    );
    assert_eq!(
        result,
        vec![
            json!([]),
            json!([]),
            json!({DIALOGS: [top_request(), top_request()]}),
        ]
    );
}

fn topic(id: u32, date: u32, top: u32) -> Vec<u8> {
    join(&[
        w(&[0xfcdad815, 0, id, date]),
        peer_channel(300),
        text("t"),
        w(&[0, top, 0, 0, 0, 0, 0, 0]),
        peer_user(200),
        settings(),
    ])
}
fn deleted_topic(id: u32) -> Vec<u8> {
    w(&[0x023f109b, id])
}
fn topic_message(thread: u32, id: u32, date: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 3, 0, id]),
        peer_channel(300),
        w(&[0xddb5ab75, (1 << 3) | (1 << 4), thread, date]),
        text("t"),
    ])
}
fn forum_answer(topics: &[Vec<u8>], messages: &[Vec<u8>], pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xa9ce6e95, 0, topics.len() as u32]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[user(200)]),
        w(&[pts]),
    ])
}
fn forum_topics(specs: &[(u32, u32, u32)], pts: u32) -> Vec<u8> {
    let topics: Vec<_> = specs
        .iter()
        .map(|(id, date, top)| topic(*id, *date, *top))
        .collect();
    let messages: Vec<_> = specs
        .iter()
        .map(|(id, date, top)| topic_message(*id, *top, *date))
        .collect();
    forum_answer(&topics, &messages, pts)
}
fn topics_request(date: u32, id: u32, thread: u32) -> Vec<u8> {
    join(&[
        w(&[0xc68c219a, 0]),
        input_channel_peer(300),
        w(&[date, id, thread, 100]),
    ])
}
fn topics_by_id_request(ids: &[u32]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| w(&[*id])).collect();
    join(&[w(&[0xaf0a4a08]), input_channel_peer(300), vector(&items)])
}
fn forum_seed() -> Vec<Value> {
    vec![
        json!(["user", [0, 200]]),
        json!(["megagroup", CHANNEL, {"pts": 50, "forum": true}]),
        json!(["message", CHANNEL, 31, {"thread": 99, "date": T + 30}]),
        json!(["message", CHANNEL, 30, {"thread": 98, "date": T + 1}]),
    ]
}

fn forum_pages(variant: &str) {
    let first = forum_topics(&[(7, T + 20, 17), (5, T + 10, 15)], 60);
    let result = launched(
        json!({
            TOPICS: [
                error(500, "INTERNAL"),
                ok(first.clone()),
                ok(first),
                ok(forum_topics(&[], 60))
            ],
            TOPICS_BY_ID: [
                error(500, "INTERNAL"),
                ok(forum_answer(&[deleted_topic(99)], &[], 60)),
                ok(forum_topics(&[(98, T + 1, 30)], 60))
            ],
            CHANNEL_DIFF: [gated(channel_answer(60), "poll"), ok(channel_answer(60))]
        }),
        forum_seed(),
        vec![
            json!(["seedTopic", CHANNEL, 99, 31]),
            json!(["seedTopic", CHANNEL, 98, 30]),
            json!(["showTopics", CHANNEL]),
            json!(["waitBoundary", CHANNEL, 1]),
            json!(["release", "poll"]),
            json!(["waitChannelPts", CHANNEL, 60]),
            json!(["quiet"]),
            json!(["topics", CHANNEL]),
            json!(["requests", [TOPICS, TOPICS_BY_ID, CHANNEL_DIFF]]),
        ],
        variant,
    );
    assert_eq!(
        result,
        vec![
            json!([
                [[7, T + 20, 17], [5, T + 10, 15], [98, T + 1, 30]],
                [0, 0, 1]
            ]),
            json!({
                TOPICS: [
                    topics_request(0, 0, 0),
                    topics_request(0, 0, 0),
                    topics_request(0, 0, 0),
                    topics_request(T + 10, 15, 5)
                ],
                TOPICS_BY_ID: [
                    topics_by_id_request(&[99]),
                    topics_by_id_request(&[99]),
                    topics_by_id_request(&[98])
                ],
                CHANNEL_DIFF: [channel_request(50), channel_request(60)]
            }),
        ],
        "{variant}"
    );
}

#[test]
fn forum_topic_pages_confirm_the_topics_they_leave_out_and_hint_the_channel() {
    forum_pages("core");
}

#[test]
fn forum_topic_pages_behave_the_same_on_the_one_machine_variant() {
    forum_pages("oneMachine");
}

#[test]
fn a_page_from_a_boundary_that_moved_writes_nothing_and_is_not_asked_again() {
    let result = launched(
        json!({
            TOPICS: [
                ok(forum_topics(&[(7, T + 20, 11)], 50)),
                ok(forum_topics(&[(5, T + 10, 15)], 50))
            ],
            TOPICS_BY_ID: [ok(forum_topics(&[(7, T + 20, 11)], 50))]
        }),
        vec![
            json!(["user", [0, 200]]),
            json!(["megagroup", CHANNEL, {"pts": 50, "forum": true}]),
        ],
        vec![
            json!(["topicHoleEntries", [[CHANNEL, null]]]),
            json!(["waitBoundary", CHANNEL, 11]),
            json!(["quiet"]),
            json!(["topicHoleEntries", []]),
            json!(["topicHoleEntries", [[CHANNEL, null]]]),
            json!(["wait", TOPICS, 2]),
            json!(["quiet"]),
            json!(["topics", CHANNEL]),
            json!(["requests", [TOPICS, TOPICS_BY_ID]]),
        ],
        "core",
    );
    assert_eq!(
        result,
        vec![
            json!([[[7, T + 20, 11]], [T + 20, 7, 11]]),
            json!({
                TOPICS: [topics_request(0, 0, 0), topics_request(0, 0, 0)],
                TOPICS_BY_ID: [topics_by_id_request(&[7])]
            }),
        ]
    );
}

#[test]
fn a_topic_page_sent_before_an_account_reset_writes_nothing_and_is_asked_again() {
    let result = launched(
        json!({
            DIFF: [ok(w(&[0x4afe8f6d, 500])), ok(difference_empty(T + 5))],
            PINNED: [ok(no_pinned())],
            DIALOGS: [ok(no_dialogs())],
            TOPICS: [
                gated(forum_topics(&[(7, T + 20, 17)], 50), "page"),
                ok(forum_topics(&[], 50))
            ]
        }),
        vec![
            json!(["user", [0, 200]]),
            json!(["megagroup", CHANNEL, {"pts": 50, "forum": true}]),
        ],
        vec![
            json!(["topicHoleEntries", [[CHANNEL, null]]]),
            json!(["wait", TOPICS, 1]),
            json!(["push", w(&[0xe317af7e])]),
            json!(["wait", DIFF, 3]),
            json!(["waitState", 500]),
            json!(["release", "page"]),
            json!(["wait", TOPICS, 2]),
            json!(["waitBoundary", CHANNEL, 1]),
            json!(["topics", CHANNEL]),
            json!(["requests", [TOPICS]]),
        ],
        "core",
    );
    assert_eq!(
        result,
        vec![
            json!([[], [0, 0, 1]]),
            json!({TOPICS: [topics_request(0, 0, 0), topics_request(0, 0, 0)]}),
        ]
    );
}

fn saved_dialog(peer: i64, top: u32) -> Vec<u8> {
    join(&[w(&[0xbd87cb6c, 0]), peer_user(peer), w(&[top])])
}
fn monoforum_dialog(peer: i64, top: u32) -> Vec<u8> {
    join(&[w(&[0x64407ea7, 0]), peer_user(peer), w(&[top, 0, 0, 0, 0])])
}
fn saved_page() -> Vec<u8> {
    dialogs(
        &[0xf83ae221],
        &[saved_dialog(200, 5)],
        &[saved_message(5, 200, T + 10)],
        &[],
        &[user(200)],
    )
}
fn no_saved() -> Vec<u8> {
    dialogs(&[0xf83ae221], &[], &[], &[], &[])
}
fn saved_request(date: u32, id: u32) -> Vec<u8> {
    w(&[0x1e91fc99, 0, date, id, 0x7f3b18ea, 100, 0, 0])
}
fn saved_by_id_request(ids: &[i64]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| input_user(*id)).collect();
    join(&[w(&[0x6f6f9c96, 0]), vector(&items)])
}
fn saved_left_out(confirmation: Vec<u8>, seeded: &[(i64, u32)]) -> Vec<Value> {
    let mut seed = vec![json!(["user", [0, 200]]), json!(["user", [0, 201]])];
    let mut actions = vec![];
    for (thread, id) in seeded {
        seed.push(json!(["message", ACCOUNT, id, {"thread": thread, "date": T + 40}]));
        actions.push(json!(["seedTopic", ACCOUNT, thread, id]));
    }
    actions.extend([
        json!(["showTopics", ACCOUNT]),
        json!(["waitBoundary", ACCOUNT, 1]),
        json!(["quiet"]),
        json!(["messages", ACCOUNT]),
        json!(["requests", [SAVED, SAVED_BY_ID]]),
    ]);
    launched(
        json!({
            SAVED: [ok(saved_page()), ok(no_saved())],
            SAVED_BY_ID: [ok(confirmation)]
        }),
        seed,
        actions,
        "core",
    )
}
fn saved_requests(by_id: Vec<Vec<u8>>) -> Value {
    json!({
        SAVED: [saved_request(0, 0), saved_request(T + 10, 5)],
        SAVED_BY_ID: by_id
    })
}
fn stored(id: u32, body: &str, date: u32, flags: u32) -> Value {
    json!([id, body, date, flags, 0])
}

#[test]
fn a_saved_dialog_the_server_no_longer_holds_loses_its_messages() {
    let result = saved_left_out(no_saved(), &[(201, 30), (202, 31)]);
    assert_eq!(
        result,
        vec![
            json!([
                stored(5, "saved", T + 10, 68),
                stored(31, "seeded", T + 40, 4)
            ]),
            saved_requests(vec![saved_by_id_request(&[201])]),
        ]
    );
}

#[test]
fn a_saved_dialog_the_confirmation_lists_keeps_its_messages() {
    let present = dialogs(
        &[0x44ba9dd9, 1],
        &[monoforum_dialog(201, 30)],
        &[],
        &[],
        &[user(201)],
    );
    let result = saved_left_out(present, &[(201, 30)]);
    assert_eq!(
        result,
        vec![
            json!([
                stored(5, "saved", T + 10, 68),
                stored(30, "seeded", T + 40, 4)
            ]),
            saved_requests(vec![saved_by_id_request(&[201])]),
        ]
    );
}

#[test]
fn a_not_modified_confirmation_deletes_nothing() {
    let result = saved_left_out(w(&[0xc01f6fe8, 1]), &[(201, 30)]);
    assert_eq!(
        result,
        vec![
            json!([
                stored(5, "saved", T + 10, 68),
                stored(30, "seeded", T + 40, 4)
            ]),
            saved_requests(vec![saved_by_id_request(&[201])]),
        ]
    );
}

#[test]
fn a_left_out_dialog_without_a_stored_peer_is_not_asked_about() {
    let result = saved_left_out(no_saved(), &[(202, 31)]);
    assert_eq!(
        result,
        vec![
            json!([
                stored(5, "saved", T + 10, 68),
                stored(31, "seeded", T + 40, 4)
            ]),
            saved_requests(vec![]),
        ]
    );
}
