use serde_json::{json, Value};

const DIFF: &str = "updates.getDifference";
const CHANNEL_DIFF: &str = "updates.getChannelDifference";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const T: u32 = 1700000000;
const C: i64 = 1000;
const LIMIT: u32 = if cfg!(debug_assertions) { 2 } else { 100 };

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}

fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn bytes(value: &[u8]) -> Vec<u8> {
    let mut r = vec![value.len() as u8];
    r.extend_from_slice(value);
    r.resize((r.len() + 3) & !3, 0);
    r
}

fn text(value: &str) -> Vec<u8> {
    bytes(value.as_bytes())
}

fn ok(data: Vec<u8>) -> Value {
    json!({ "ok": data })
}

fn gated(data: Vec<u8>, gate: &str) -> Value {
    json!({ "ok": data, "gate": gate })
}

fn rpc_error(code: i32, description: &str) -> Value {
    json!({"error": [code, description]})
}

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

fn channel_chat(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    join(&[
        w(&[0x7ad15240, (1 << 5) | (1 << 13), 0, a, b, 1, 0]),
        text("Channel"),
        w(&[0x37c1011c, 0]),
    ])
}

fn post(id: u32, channel: i64, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 14, 0, id]),
        peer_channel(channel),
        w(&[T + id]),
        text(body),
    ])
}

fn authored_post(id: u32, from: i64, channel: i64, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(from),
        peer_channel(channel),
        w(&[T + id]),
        text(body),
    ])
}

fn edited_post(id: u32, channel: i64, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 14) | (1 << 15), 0, id]),
        peer_channel(channel),
        w(&[T + id]),
        text(body),
        w(&[T + 500]),
    ])
}

fn photo_post(id: u32, channel: i64, photo: u32, cached: &[u8]) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 14) | (1 << 9), 0, id]),
        peer_channel(channel),
        w(&[T + id]),
        text(""),
        w(&[0xe216eb63, 1, 0xfb197a65, 0, photo, 0, 7, 0]),
        bytes(&[]),
        w(&[T]),
        vector(&[join(&[
            w(&[0x021e1ad6]),
            text("s"),
            w(&[9, 9]),
            bytes(cached),
        ])]),
        w(&[2]),
    ])
}

fn too_long(channel: i64, pts: Option<u32>) -> Vec<u8> {
    let [a, b] = long(channel);
    let mut words = vec![0x54dec275, pts.is_some() as u32, a, b];
    words.extend(pts);
    w(&words)
}

fn too_long_with_top(channel: i64, pts: u32, message: Vec<u8>) -> Vec<u8> {
    let [a, b] = long(channel);
    join(&[w(&[0x54dec275, 1 | 4, a, b, pts]), message])
}

fn update_new(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x62ba04d9]), message, w(&[pts, 1])])
}

fn update_edit(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x1b3f4df7]), message, w(&[pts, 1])])
}

fn update_channel(channel: i64) -> Vec<u8> {
    let [a, b] = long(channel);
    w(&[0x635b4c09, a, b])
}

fn update_reactions(channel: i64, message: u32, emoji: &str, chosen: bool, count: u32) -> Vec<u8> {
    let reaction = join(&[
        if chosen {
            w(&[0xa3d1cb80, 1, 0, 0x1b2286b8])
        } else {
            w(&[0xa3d1cb80, 0, 0x1b2286b8])
        },
        text(emoji),
        w(&[count]),
    ]);
    join(&[
        w(&[0x1e297bfa, 0]),
        peer_channel(channel),
        w(&[message, 0x0a339f0b, 0]),
        vector(&[reaction]),
    ])
}

fn updates(list: &[Vec<u8>], users: &[Vec<u8>], chats: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(list),
        vector(users),
        vector(chats),
        w(&[T + 2, 0]),
    ])
}

fn page(
    pts: u32,
    timeout: u32,
    messages: &[Vec<u8>],
    chats: &[Vec<u8>],
    users: &[Vec<u8>],
) -> Vec<u8> {
    join(&[
        w(&[0xd29de13d, 3, pts, timeout]),
        vector(messages),
        vector(&[]),
        vector(chats),
        vector(users),
    ])
}

fn empty_page(pts: u32, timeout: u32) -> Vec<u8> {
    w(&[0x3e11affb, 3, pts, timeout])
}

fn channel_dialog(channel: i64, top: u32, pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 1]),
        peer_channel(channel),
        w(&[top, 0, 0, 0, 0, 0, 0, 0x99622c0c, 0, pts]),
    ])
}

fn too_long_page(
    timeout: u32,
    dialog: Vec<u8>,
    messages: &[Vec<u8>],
    chats: &[Vec<u8>],
) -> Vec<u8> {
    join(&[
        w(&[0x15b37781, 3, timeout]),
        dialog,
        vector(messages),
        vector(chats),
        vector(&[]),
    ])
}

fn state(pts: u32, qts: u32, date: u32, seq: u32) -> Vec<u8> {
    w(&[0xa56c2a3e, pts, qts, date, seq, 0])
}

fn peer_dialogs(dialogs: &[Vec<u8>], messages: &[Vec<u8>], chats: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(dialogs),
        vector(messages),
        vector(chats),
        vector(&[]),
        state(100, 5, T, 10),
    ])
}

fn difference(
    other: &[Vec<u8>],
    chats: &[Vec<u8>],
    users: &[Vec<u8>],
    end: Vec<u8>,
    slice: bool,
) -> Vec<u8> {
    join(&[
        w(&[if slice { 0x07c52f53 } else { 0xb78fca40 }, 0]),
        vector(&[]),
        vector(&[]),
        vector(other),
        vector(chats),
        vector(users),
        end,
    ])
}

fn difference_empty(date: u32, seq: u32) -> Vec<u8> {
    w(&[0x5d75a138, date, seq])
}

fn channel_request(channel: i64, pts: u32) -> Vec<u8> {
    let [a, b] = long(channel);
    w(&[
        0x03173d78, 0, 0xf35aec28, a, b, 1, 0, 0x94d42ee7, pts, LIMIT,
    ])
}

fn dialog_request(channel: i64) -> Vec<u8> {
    let [a, b] = long(channel);
    w(&[
        0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7, 0x27bcbbfc, a, b, 1, 0,
    ])
}

fn run_one(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_chan", &[input])
        .pop()
        .unwrap()
        .as_array()
        .unwrap()
        .clone()
}

fn channel_seed(pts: u32) -> Value {
    json!(["channel", [2, C], {"pts": pts}])
}

fn launched_with(first: Vec<u8>, seeds: Value, replies: Value, actions: Value) -> Vec<Value> {
    let mut replies = replies;
    replies
        .as_object_mut()
        .unwrap()
        .entry(DIFF)
        .or_insert(json!([]))
        .as_array_mut()
        .unwrap()
        .insert(0, ok(first));
    let mut all = vec![json!(["reset"]), json!(["idle"])];
    all.extend(actions.as_array().unwrap().clone());
    let mut seed = vec![json!(["user", [0, 200]])];
    let extra = seeds.as_array().unwrap().clone();
    if !extra.iter().any(|x| x[0] == "state") {
        seed.push(json!(["state", [100, 5, T, 10]]));
    }
    seed.extend(extra);
    run_one(json!({"seed": seed, "replies": replies, "actions": all}))
}

fn launched(seeds: Value, replies: Value, actions: Value) -> Vec<Value> {
    launched_with(difference_empty(T + 1, 10), seeds, replies, actions)
}

fn owed(pts: u32) -> Value {
    json!(["state", [100, 5, T, 10], [[[2, C], pts, 1]]])
}

fn ch() -> Value {
    json!([2, C])
}

fn difference_request(pts: u32, date: u32) -> Vec<u8> {
    w(&[0x19c2f763, 1, pts, 10000, date, 5])
}

fn message(id: u32, body: &str) -> Value {
    json!([id, body, T + id, 68, 0])
}

fn no_requests() -> Value {
    json!({PEER_DIALOGS: [], CHANNEL_DIFF: []})
}

fn too_long_push() -> Vec<u8> {
    updates(&[too_long(C, None)], &[], &[])
}

fn owed_state(date: u32) -> Value {
    json!({"state": [100, 5, date, 10], "invalidated": []})
}

fn reset_answer(top: u32, pts: u32, body: &str) -> Vec<u8> {
    peer_dialogs(
        &[channel_dialog(C, top, pts)],
        &[post(top, C, body)],
        &[channel_chat(C)],
    )
}

#[test]
fn a_pushed_too_long_channel_is_asked_for_its_difference_from_the_stored_pts() {
    assert_eq!(
        launched(
            json!([channel_seed(10)]),
            json!({CHANNEL_DIFF: [ok(page(12, 45, &[post(5, C, "hi")], &[channel_chat(C)], &[]))]}),
            json!([
                ["channelPolls", ch()],
                ["push", too_long_push()],
                ["waitChannelState", ch(), 12],
                ["channelPollLog", 0, 1],
                ["messages", ch()],
                ["channelChatState", ch()],
                ["holes", ch()],
                ["requests", [CHANNEL_DIFF]]
            ])
        ),
        vec![
            json!([45]),
            json!([message(5, "hi")]),
            json!([12, null]),
            json!([[1, 4]]),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

#[test]
fn an_empty_channel_difference_reports_its_timeout_and_stores_nothing() {
    assert_eq!(
        launched(
            json!([channel_seed(10)]),
            json!({CHANNEL_DIFF: [ok(empty_page(10, 20))]}),
            json!([
                ["channelPolls", ch()],
                ["push", too_long_push()],
                ["channelPollLog", 0, 1],
                ["settle"],
                ["channelChatState", ch()],
                ["messages", ch()],
                ["requests", [CHANNEL_DIFF]]
            ])
        ),
        vec![
            json!([20]),
            json!([10, null]),
            json!([]),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

#[test]
fn a_too_long_channel_answer_moves_to_the_dialog_pts_and_holes_below_the_top() {
    assert_eq!(
        launched(
            json!([channel_seed(10), ["message", ch(), 5]]),
            json!({CHANNEL_DIFF: [ok(too_long_page(
                33,
                channel_dialog(C, 40, 50),
                &[post(40, C, "top")],
                &[channel_chat(C)]
            ))]}),
            json!([
                ["channelPolls", ch()],
                ["push", too_long_push()],
                ["waitChannelState", ch(), 50],
                ["channelPollLog", 0, 1],
                ["messages", ch()],
                ["channelChatState", ch()],
                ["holes", ch()],
                ["requests", [CHANNEL_DIFF]]
            ])
        ),
        vec![
            json!([33]),
            json!([[5, "seeded", 1005, 4, 0], message(40, "top")]),
            json!([50, 50]),
            json!([[1, 39]]),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

#[test]
fn an_owed_reset_is_asked_at_launch_and_its_answer_settles_the_record() {
    assert_eq!(
        launched(
            json!([owed(15), channel_seed(10), ["message", ch(), 5]]),
            json!({PEER_DIALOGS: [ok(reset_answer(40, 50, "top"))]}),
            json!([
                ["channelPolls", ch()],
                ["waitChannelState", ch(), 50],
                ["waitOwed", 0],
                ["state"],
                ["channelChatState", ch()],
                ["messages", ch()],
                ["holes", ch()],
                ["polledSoFar", 0],
                ["requests", [PEER_DIALOGS, CHANNEL_DIFF]]
            ])
        ),
        vec![
            owed_state(T + 1),
            json!([50, 50]),
            json!([[5, "seeded", 1005, 4, 0], message(40, "top")]),
            json!([[1, 39]]),
            json!([]),
            json!({PEER_DIALOGS: [dialog_request(C)], CHANNEL_DIFF: []}),
        ]
    );
}

#[test]
fn a_reset_that_excludes_the_channel_drops_its_record_without_moving_it() {
    let asked = json!({PEER_DIALOGS: [dialog_request(C)], CHANNEL_DIFF: []});
    for reply in [
        ok(peer_dialogs(&[], &[], &[])),
        rpc_error(400, "CHANNEL_PRIVATE"),
    ] {
        assert_eq!(
            launched(
                json!([owed(15), channel_seed(10)]),
                json!({PEER_DIALOGS: [reply]}),
                json!([
                    ["waitOwed", 0],
                    ["settle"],
                    ["state"],
                    ["channelChatState", ch()],
                    ["requests", [PEER_DIALOGS, CHANNEL_DIFF]]
                ])
            ),
            vec![owed_state(T + 1), json!([10, null]), asked.clone()]
        );
    }
}

#[test]
fn a_channel_without_an_access_hash_is_never_requested() {
    let hashless = json!(["channel", ch(), {"pts": 10, "noHash": true}]);
    assert_eq!(
        launched(
            json!([owed(15), hashless]),
            json!({}),
            json!([
                ["waitOwed", 0],
                ["settle"],
                ["state"],
                ["channelChatState", ch()],
                ["requests", [PEER_DIALOGS, CHANNEL_DIFF]]
            ])
        ),
        vec![owed_state(T + 1), json!([10, null]), no_requests()]
    );
    assert_eq!(
        launched(
            json!([hashless]),
            json!({}),
            json!([
                ["push", too_long_push()],
                ["settle"],
                ["push", updates(&[update_channel(C)], &[], &[])],
                ["settle"],
                ["channelChatState", ch()],
                ["requests", [PEER_DIALOGS, CHANNEL_DIFF]]
            ])
        ),
        vec![json!([10, null]), no_requests()]
    );
}

#[test]
fn a_failed_reset_is_repeated_with_the_same_request() {
    assert_eq!(
        launched(
            json!([owed(15), channel_seed(10)]),
            json!({PEER_DIALOGS: [rpc_error(500, "BOOM"), ok(reset_answer(40, 50, "top"))]}),
            json!([
                ["waitOwed", 0],
                ["state"],
                ["channelChatState", ch()],
                ["requests", [PEER_DIALOGS]]
            ])
        ),
        vec![
            owed_state(T + 1),
            json!([50, 50]),
            json!({PEER_DIALOGS: [dialog_request(C), dialog_request(C)]}),
        ]
    );
}

#[test]
fn an_invalid_channel_difference_leaves_the_channel_where_it_was() {
    assert_eq!(
        launched(
            json!([channel_seed(10)]),
            json!({CHANNEL_DIFF: [rpc_error(400, "CHANNEL_INVALID")]}),
            json!([
                ["push", too_long_push()],
                ["wait", CHANNEL_DIFF, 1],
                ["settle"],
                ["channelChatState", ch()],
                ["state"],
                ["requests", [CHANNEL_DIFF]]
            ])
        ),
        vec![
            json!([10, null]),
            owed_state(T + 1),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

#[test]
fn pushed_reactions_of_an_edited_post_survive_its_newest_edit() {
    let pushed = updates(
        &[
            update_edit(edited_post(5, C, "new"), 11),
            update_edit(edited_post(5, C, "newer"), 12),
            update_reactions(C, 5, "👍", true, 3),
        ],
        &[],
        &[channel_chat(C)],
    );
    assert_eq!(
        launched(
            json!([channel_seed(10), ["message", ch(), 5, {"text": "old"}]]),
            json!({}),
            json!([
                ["push", pushed],
                ["waitText", ch(), 5, "newer"],
                ["waitChannelState", ch(), 12],
                ["reactions", ch(), 5],
                ["messages", ch()],
                ["requests", [CHANNEL_DIFF, DIFF]]
            ])
        ),
        vec![
            json!([["👍", 3, 0]]),
            json!([[5, "newer", T + 5, 68, 0]]),
            json!({CHANNEL_DIFF: [], DIFF: [difference_request(100, T)]}),
        ]
    );
}

#[test]
fn a_push_commit_that_needs_the_channel_polled_asks_for_its_difference() {
    let unknown_author = updates(
        &[update_new(authored_post(11, 999, C, "who"), 11)],
        &[],
        &[channel_chat(C)],
    );
    let channel_update = updates(&[update_channel(C)], &[], &[channel_chat(C)]);
    let answers = [
        (
            unknown_author,
            page(
                11,
                30,
                &[authored_post(11, 999, C, "who")],
                &[channel_chat(C)],
                &[user(999)],
            ),
            "who",
        ),
        (
            channel_update,
            page(11, 30, &[post(11, C, "x")], &[channel_chat(C)], &[]),
            "x",
        ),
    ];
    for (pushed, answer, body) in answers {
        assert_eq!(
            launched(
                json!([channel_seed(10)]),
                json!({CHANNEL_DIFF: [ok(answer)]}),
                json!([
                    ["push", pushed],
                    ["wait", CHANNEL_DIFF, 1],
                    ["waitText", ch(), 11, body],
                    ["channelChatState", ch()],
                    ["requests", [CHANNEL_DIFF, DIFF]]
                ])
            ),
            vec![
                json!([11, null]),
                json!({
                    CHANNEL_DIFF: [channel_request(C, 10)],
                    DIFF: [difference_request(100, T)]
                }),
            ]
        );
    }
}

#[test]
fn a_push_for_an_unstored_channel_asks_its_difference_from_pts_one() {
    let other = 2000;
    let pushed = updates(
        &[update_new(post(1, other, "u"), 5)],
        &[],
        &[channel_chat(other)],
    );
    assert_eq!(
        launched(
            json!([]),
            json!({CHANNEL_DIFF: [ok(page(
                8,
                30,
                &[post(1, other, "u")],
                &[channel_chat(other)],
                &[]
            ))]}),
            json!([
                ["push", pushed],
                ["waitText", [2, other], 1, "u"],
                ["channelChatState", [2, other]],
                ["messages", [2, other]],
                ["requests", [CHANNEL_DIFF, PEER_DIALOGS]]
            ])
        ),
        vec![
            json!([8, null]),
            json!([message(1, "u")]),
            json!({CHANNEL_DIFF: [channel_request(other, 1)], PEER_DIALOGS: []}),
        ]
    );
}

#[test]
fn an_answer_for_a_channel_state_that_moved_meanwhile_is_refused_and_asked_again() {
    assert_eq!(
        launched(
            json!([channel_seed(10)]),
            json!({CHANNEL_DIFF: [
                gated(page(12, 45, &[post(5, C, "hi")], &[channel_chat(C)], &[]), "g"),
                ok(page(100, 30, &[post(6, C, "later")], &[channel_chat(C)], &[]))
            ]}),
            json!([
                ["push", too_long_push()],
                ["wait", CHANNEL_DIFF, 1],
                ["seed", channel_seed(99)],
                ["release", "g"],
                ["wait", CHANNEL_DIFF, 2],
                ["waitChannelState", ch(), 100],
                ["messages", ch()],
                ["requests", [CHANNEL_DIFF]]
            ])
        ),
        vec![
            json!([message(6, "later")]),
            json!({CHANNEL_DIFF: [channel_request(C, 10), channel_request(C, 99)]}),
        ]
    );
}

fn photo_difference(actions: Vec<Value>) -> Vec<Value> {
    let mut schedule = vec![
        json!(["push", too_long_push()]),
        json!(["wait", CHANNEL_DIFF, 1]),
    ];
    schedule.extend(actions);
    schedule.push(json!(["requests", [CHANNEL_DIFF]]));
    let answer = page(
        12,
        45,
        &[photo_post(5, C, 77, &[1, 2, 3])],
        &[channel_chat(C)],
        &[],
    );
    launched(
        json!([channel_seed(10)]),
        json!({CHANNEL_DIFF: [gated(answer, "photo")]}),
        json!(schedule),
    )
}

#[test]
fn a_photo_post_in_a_channel_difference_keeps_its_inline_thumbnail() {
    assert_eq!(
        photo_difference(vec![
            json!(["release", "photo"]),
            json!(["waitChannelState", ch(), 12]),
            json!(["drainMediaQueue"]),
            json!(["resource", 2, 77, 0, "s"]),
            json!(["messages", ch()]),
        ]),
        vec![
            json!([1, 2, 3]),
            json!([[5, "", T + 5, 68, 257]]),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

#[test]
fn a_channel_photo_post_commits_while_its_inline_thumbnail_write_is_held() {
    assert_eq!(
        photo_difference(vec![
            json!([
                "withMediaQueueHeld",
                [
                    ["release", "photo"],
                    ["waitChannelState", ch(), 12],
                    ["channelChatState", ch()],
                    ["messages", ch()],
                    ["resource", 2, 77, 0, "s"],
                ]
            ]),
            json!(["drainMediaQueue"]),
            json!(["resource", 2, 77, 0, "s"]),
        ]),
        vec![
            json!([12, null]),
            json!([[5, "", T + 5, 68, 257]]),
            Value::Null,
            json!([1, 2, 3]),
            json!({CHANNEL_DIFF: [channel_request(C, 10)]}),
        ]
    );
}

enum ChannelLookupPeer {
    Missing,
    Hashless,
    Usable,
}

fn channel_lookup_before_account_replay(initial_peer: ChannelLookupPeer, push_has_chat: bool) {
    let channel = 2000;
    let peer = json!([2, channel]);
    let usable_peer = json!([true, 1]);
    let (seed, initial) = match initial_peer {
        ChannelLookupPeer::Missing => (json!([]), json!([false, null])),
        ChannelLookupPeer::Hashless => (
            json!([["channel", peer, {"noHash": true, "unlisted": true}]]),
            json!([true, null]),
        ),
        ChannelLookupPeer::Usable => (
            json!([["channel", peer, {"unlisted": true}]]),
            usable_peer.clone(),
        ),
    };
    let pushed_chats = if push_has_chat {
        vec![channel_chat(channel)]
    } else {
        vec![]
    };
    let pushed = updates(&[update_new(post(1, channel, "u"), 5)], &[], &pushed_chats);
    let reply = page(
        8,
        30,
        &[post(1, channel, "from-difference")],
        &[channel_chat(channel)],
        &[],
    );
    let observe = [
        json!(["channelPeer", peer]),
        json!(["channelChatState", peer]),
        json!(["messages", peer]),
        json!(["requests", [DIFF, CHANNEL_DIFF, PEER_DIALOGS]]),
    ];
    let requests = |channel_calls: Value| {
        json!({
            DIFF: [difference_request(100, T)],
            CHANNEL_DIFF: channel_calls,
            PEER_DIALOGS: []
        })
    };

    let mut held = vec![json!(["push", pushed]), json!(["drainChannel"])];
    held.extend(observe.clone());
    let mut actions = observe.to_vec();
    actions.extend([json!(["holdAccount", held]), json!(["settle"])]);
    actions.extend(observe);

    let reachable = push_has_chat || matches!(initial_peer, ChannelLookupPeer::Usable);
    let (peer_after_push, state, messages, calls) = if reachable {
        (
            usable_peer,
            json!([8, null]),
            json!([message(1, "from-difference")]),
            requests(json!([channel_request(channel, 1)])),
        )
    } else {
        (initial.clone(), Value::Null, json!([]), requests(json!([])))
    };
    let actual = launched(seed, json!({CHANNEL_DIFF: [ok(reply)]}), json!(actions));
    assert_eq!(
        actual,
        vec![
            initial,
            Value::Null,
            json!([]),
            requests(json!([])),
            peer_after_push.clone(),
            state.clone(),
            messages.clone(),
            calls.clone(),
            peer_after_push,
            state,
            messages,
            calls,
        ]
    );
}

#[test]
fn channel_lookup_before_replay_missing_peer_fetches_from_one() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Missing, true);
}

#[test]
fn channel_lookup_before_replay_hashless_peer_fetches_from_one() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Hashless, true);
}

#[test]
fn channel_lookup_before_replay_usable_peer_fetches_from_one() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Usable, true);
}

#[test]
fn channel_lookup_before_replay_missing_peer_without_pushed_chat_sends_nothing() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Missing, false);
}

#[test]
fn channel_lookup_before_replay_hashless_peer_without_pushed_chat_sends_nothing() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Hashless, false);
}

#[test]
fn channel_lookup_before_replay_usable_peer_without_pushed_chat_fetches_from_one() {
    channel_lookup_before_account_replay(ChannelLookupPeer::Usable, false);
}

#[test]
fn a_stored_hash_takes_priority_and_an_unrelated_push_cannot_supply_one() {
    let channel = 2000;
    let peer = json!([2, channel]);
    let alternate = 0x1_0000_0042_i64;
    for (stored, pushed_id, expected) in [
        (true, channel, Some(1_i64)),
        (false, channel, Some(alternate)),
        (false, channel + 1, None),
    ] {
        let seed = if stored {
            json!([["channel", peer, {"unlisted": true}]])
        } else {
            json!([])
        };
        let mut chat = channel_chat(pushed_id);
        chat[20..28].copy_from_slice(&alternate.to_le_bytes());
        let push = updates(&[update_new(post(1, channel, "u"), 5)], &[], &[chat]);
        let mut calls = Vec::new();
        let mut replies = Vec::new();
        if let Some(hash) = expected {
            let mut request = channel_request(channel, 1);
            request[20..28].copy_from_slice(&hash.to_le_bytes());
            calls.push(request);
            replies.push(ok(page(
                8,
                30,
                &[post(1, channel, "from-difference")],
                &[channel_chat(channel)],
                &[],
            )));
        }
        let actual = launched(
            seed,
            json!({CHANNEL_DIFF: replies}),
            json!([
                [
                    "holdAccount",
                    [
                        ["push", push],
                        ["drainChannel"],
                        ["requests", [CHANNEL_DIFF]],
                        ["channelChatState", peer],
                        ["messages", peer]
                    ]
                ],
                ["settle"],
                ["requests", [CHANNEL_DIFF]],
                ["channelChatState", peer],
                ["messages", peer]
            ]),
        );
        let observations = if expected.is_some() {
            vec![
                json!({CHANNEL_DIFF: calls}),
                json!([8, null]),
                json!([message(1, "from-difference")]),
            ]
        } else {
            vec![json!({CHANNEL_DIFF: []}), Value::Null, json!([])]
        };
        assert_eq!(
            actual,
            [observations.clone(), observations].concat(),
            "stored={stored}, pushed={pushed_id}"
        );
    }
}

#[test]
fn exclusion_discards_only_the_pushed_peer_that_started_the_request() {
    let channel = 2000;
    let peer = json!([2, channel]);
    let push = |hash: i64, id: u32| {
        let mut chat = channel_chat(channel);
        chat[20..28].copy_from_slice(&hash.to_le_bytes());
        json!([
            "push",
            updates(&[update_new(post(id, channel, "u"), 4 + id)], &[], &[chat])
        ])
    };
    for newer in [None, Some(0x1_0000_0042_i64), Some(1_i64)] {
        let mut held = vec![
            push(1, 1),
            json!(["wait", CHANNEL_DIFF, 1]),
            json!(["pushedPeer", peer]),
        ];
        let mut expected = vec![json!([0, 1])];
        if let Some(hash) = newer {
            held.extend([push(hash, 2), json!(["pushedPeer", peer, 0])]);
            expected.push(json!([1, hash]));
        }
        held.extend([
            json!(["release", "old"]),
            json!(["drainChannel"]),
            json!(["pushedPeer", peer]),
            json!(["channelPeer", peer]),
            json!(["requests", [CHANNEL_DIFF]]),
        ]);
        expected.extend([
            newer.map_or(Value::Null, |hash| json!([1, hash])),
            json!([false, null]),
            json!({CHANNEL_DIFF: [channel_request(channel, 1)]}),
        ]);
        let actual = launched(
            json!([]),
            json!({CHANNEL_DIFF: [{"error": [400, "CHANNEL_PRIVATE"], "gate": "old"}]}),
            json!([["holdAccount", held], ["settle"]]),
        );
        assert_eq!(actual, expected, "newer={newer:?}");
    }
}

#[test]
fn retry_uses_the_newly_stored_hash_while_the_pushed_peer_is_still_cached() {
    let channel = 2000;
    let peer = json!([2, channel]);
    let alternate = 0x1_0000_0042_i64;
    let mut chat = channel_chat(channel);
    chat[20..28].copy_from_slice(&alternate.to_le_bytes());
    let push = updates(&[update_new(post(1, channel, "u"), 5)], &[], &[chat]);
    let mut first = channel_request(channel, 1);
    first[20..28].copy_from_slice(&alternate.to_le_bytes());
    let stored = channel_request(channel, 1);
    let answer = page(
        8,
        30,
        &[post(1, channel, "from-difference")],
        &[channel_chat(channel)],
        &[],
    );
    let actual = launched(
        json!([]),
        json!({CHANNEL_DIFF: [{"error": [500, "BOOM"], "gate": "retry"}, gated(answer, "answer")]}),
        json!([["holdAccount", [
            ["push", push], ["wait", CHANNEL_DIFF, 1],
            ["pushedPeer", peer], ["channelPeer", peer],
            ["seed", ["channel", peer, {"unlisted": true}]],
            ["release", "retry"], ["wait", CHANNEL_DIFF, 2],
            ["pushedPeer", peer], ["channelPeer", peer], ["requests", [CHANNEL_DIFF]],
            ["release", "answer"], ["drainChannel"],
            ["pushedPeer", peer], ["channelChatState", peer], ["messages", peer]
        ]], ["settle"], ["requests", [CHANNEL_DIFF]]]),
    );
    let requests = json!({CHANNEL_DIFF: [first, stored]});
    assert_eq!(
        actual,
        vec![
            json!([0, alternate]),
            json!([false, null]),
            json!([0, alternate]),
            json!([true, 1]),
            requests.clone(),
            Value::Null,
            json!([8, null]),
            json!([message(1, "from-difference")]),
            requests,
        ]
    );
}
