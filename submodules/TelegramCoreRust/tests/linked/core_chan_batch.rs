use serde_json::{json, Value};

const DIFF: &str = "updates.getDifference";
const CHANNEL_DIFF: &str = "updates.getChannelDifference";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const T: u32 = 1700000000;
const C: i64 = 1000;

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

fn too_long_with_top(channel: i64, pts: u32, message: Vec<u8>) -> Vec<u8> {
    let [a, b] = long(channel);
    join(&[w(&[0x54dec275, 1 | 4, a, b, pts]), message])
}

fn channel_dialog(channel: i64, top: u32, pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 1]),
        peer_channel(channel),
        w(&[top, 0, 0, 0, 0, 0, 0, 0x99622c0c, 0, pts]),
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

fn dialog_request(channel: i64) -> Vec<u8> {
    let [a, b] = long(channel);
    w(&[
        0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7, 0x27bcbbfc, a, b, 1, 0,
    ])
}

fn run_one(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_chan_batch", &[input])
        .pop()
        .unwrap()
        .as_array()
        .unwrap()
        .clone()
}

fn channel_seed(pts: u32) -> Value {
    json!(["channel", [2, C], {"pts": pts}])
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

fn user_message(id: u32, from: i64, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(from),
        peer_user(from),
        w(&[T + id]),
        text(body),
    ])
}

fn user_photo(id: u32, from: i64, photo: u32, cached: &[u8]) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 8) | (1 << 9), 0, id]),
        peer_user(from),
        peer_user(from),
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

fn update_new_user(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x1f2b0afd]), message, w(&[pts, 1])])
}

fn sequenced(list: &[Vec<u8>], seq: u32) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(list),
        vector(&[user(200)]),
        vector(&[]),
        w(&[T + 2, seq]),
    ])
}

fn launched(seeds: Value, replies: Value, actions: Value) -> Vec<Value> {
    let mut seed = vec![json!(["user", [0, 200]]), json!(["state", [100, 5, T, 10]])];
    seed.extend(seeds.as_array().unwrap().clone());
    let mut all = vec![json!(["reset"])];
    all.extend(actions.as_array().unwrap().clone());
    run_one(json!({"seed": seed, "replies": replies, "actions": all}))
}

fn stored(pts: u32, date: u32, seq: u32) -> Value {
    json!({"state": [pts, 5, date, seq], "invalidated": []})
}

#[test]
fn a_batch_planned_on_a_state_the_store_no_longer_holds_is_refused_and_polled() {
    let pushed = sequenced(&[update_new_user(user_message(101, 200, "x"), 101)], 11);
    assert_eq!(
        launched(
            json!([]),
            json!({DIFF: [ok(difference_empty(T + 1, 10)), ok(difference_empty(T + 3, 12))]}),
            json!([
                ["idle"],
                ["seed", ["state", [500, 5, T, 10]]],
                ["push", pushed],
                ["wait", DIFF, 2],
                ["idle"],
                ["state"],
                ["messages", [0, 200]],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            stored(500, T + 3, 12),
            json!([]),
            json!({DIFF: [difference_request(100, T), difference_request(500, T)]}),
        ]
    );
}

#[test]
fn a_difference_requested_from_a_state_that_moved_meanwhile_is_refused_and_asked_again() {
    assert_eq!(
        launched(
            json!([]),
            json!({DIFF: [
                gated(difference_empty(T + 1, 10), "g"),
                ok(difference_empty(T + 3, 12))
            ]}),
            json!([
                ["wait", DIFF, 1],
                ["seed", ["state", [200, 5, T, 10]]],
                ["release", "g"],
                ["wait", DIFF, 2],
                ["idle"],
                ["state"],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            stored(200, T + 3, 12),
            json!({DIFF: [difference_request(100, T), difference_request(200, T)]}),
        ]
    );
}

#[test]
fn inline_thumbnails_of_a_difference_and_of_a_push_are_kept() {
    let answer = join(&[
        w(&[0xb78fca40, 0]),
        vector(&[user_photo(101, 200, 88, &[4, 5])]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[user(200)]),
        state(101, 5, T + 1, 10),
    ]);
    assert_eq!(
        launched(
            json!([]),
            json!({DIFF: [ok(answer)]}),
            json!([
                ["idle"],
                ["resource", 2, 88, 0, "s"],
                [
                    "push",
                    sequenced(&[update_new_user(user_photo(102, 200, 89, &[6]), 102)], 11)
                ],
                ["waitState", 102],
                ["resource", 2, 89, 0, "s"]
            ])
        ),
        vec![json!([4, 5]), json!([6])]
    );
}

#[test]
fn a_state_built_off_the_queue_is_replayed_without_moving_the_account_state() {
    let built = sequenced(&[update_new_user(user_photo(101, 200, 90, &[7]), 101)], 0);
    assert_eq!(
        launched(
            json!([]),
            json!({DIFF: [ok(difference_empty(T + 1, 10))]}),
            json!([
                ["idle"],
                ["prebuilt", built],
                ["settle"],
                ["resource", 2, 90, 0, "s"],
                ["messages", [0, 200]],
                ["state"],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            json!(true),
            json!([7]),
            json!([[101, "", T + 101, 68, 257]]),
            stored(100, T + 1, 10),
            json!({DIFF: [difference_request(100, T)]}),
        ]
    );
}

#[test]
fn the_first_page_reports_a_hole_above_while_the_chat_list_has_one() {
    let first = json!([0, 200, 7]);
    let second = json!([2, C, 5]);
    assert_eq!(
        launched(
            json!([
                ["message", [0, 200], 7],
                channel_seed(10),
                ["message", ch(), 5]
            ]),
            json!({DIFF: [ok(difference_empty(T + 1, 10))]}),
            json!([
                ["idle"],
                ["firstPage", 1],
                ["firstPage", 2],
                ["firstPage", 3],
                ["closeChatList"],
                ["firstPage", 1],
                ["firstPage", 3]
            ])
        ),
        vec![
            json!([[], true]),
            json!([[first], true]),
            json!([[first, second], true]),
            json!([[first], false]),
            json!([[first, second], false]),
        ]
    );
    assert_eq!(
        launched(
            json!([]),
            json!({DIFF: [ok(difference_empty(T + 1, 10))]}),
            json!([["idle"], ["closeChatList"], ["firstPage", 0]])
        ),
        vec![json!([[], false])]
    );
}

#[test]
fn an_extension_poll_waits_until_a_state_is_stored() {
    assert_eq!(
        run_one(json!({
            "seed": [["user", [0, 200]]],
            "replies": {DIFF: [ok(difference_empty(T + 1, 10))]},
            "actions": [
                ["startExtensionPoll"],
                ["settle"],
                ["requests", [DIFF]],
                ["seed", ["state", [100, 5, T, 10]]],
                ["finishExtensionPoll"],
                ["state"],
                ["requests", [DIFF]]
            ]
        })),
        vec![
            json!({DIFF: []}),
            json!(true),
            stored(100, T, 10),
            json!({DIFF: [w(&[0x19c2f763, 1, 100, 10000, 0x7fffffff, 5])]}),
        ]
    );
}

fn carried_difference(pts: u32, top: u32, body: &str, date: u32, slice: bool) -> Vec<u8> {
    difference(
        &[too_long_with_top(C, pts, post(top, C, body))],
        &[channel_chat(C)],
        &[],
        state(100, 5, date, 10),
        slice,
    )
}

fn carried(replies: Value, actions: Value) -> Vec<Value> {
    let mut all = vec![json!(["online"]), json!(["reset"])];
    all.extend(actions.as_array().unwrap().clone());
    run_one(json!({
        "cap": 300,
        "seed": [["user", [0, 200]], ["state", [100, 5, T, 10]], channel_seed(10)],
        "replies": replies,
        "actions": all
    }))
}

#[test]
fn a_carried_top_is_notified_by_the_channel_reset_that_stores_it() {
    assert_eq!(
        carried(
            json!({
                DIFF: [ok(carried_difference(50, 40, "carried", T + 1, false))],
                PEER_DIALOGS: [ok(reset_answer(40, 50, "carried"))]
            }),
            json!([
                ["waitText", ch(), 40, "carried"],
                ["wait", PEER_DIALOGS, 1],
                ["waitChannelState", ch(), 50],
                ["waitNotified", 2],
                ["notified"],
                ["messages", ch()],
                ["state"],
                ["channelChatState", ch()],
                ["requests", [PEER_DIALOGS, CHANNEL_DIFF, DIFF]]
            ])
        ),
        vec![
            json!([[], [2, C, 40]]),
            json!([message(40, "carried")]),
            owed_state(T + 1),
            json!([50, 50]),
            json!({
                PEER_DIALOGS: [dialog_request(C)],
                CHANNEL_DIFF: [],
                DIFF: [difference_request(100, T)]
            }),
        ]
    );
}

#[test]
fn a_reset_storing_a_newer_top_notifies_it_instead_of_the_carried_one() {
    assert_eq!(
        carried(
            json!({
                DIFF: [ok(carried_difference(50, 40, "carried", T + 1, false))],
                PEER_DIALOGS: [ok(reset_answer(41, 50, "newest"))]
            }),
            json!([
                ["wait", PEER_DIALOGS, 1],
                ["waitText", ch(), 41, "newest"],
                ["waitNotified", 2],
                ["notified"],
                ["messages", ch()]
            ])
        ),
        vec![
            json!([[], [2, C, 41]]),
            json!([message(40, "carried"), message(41, "newest")]),
        ]
    );
}

#[test]
fn of_the_carried_tops_of_a_chain_only_the_newest_waits_for_the_reset() {
    assert_eq!(
        carried(
            json!({
                DIFF: [
                    ok(carried_difference(50, 40, "carried", T + 1, true)),
                    ok(carried_difference(51, 30, "older", T + 2, true)),
                    ok(carried_difference(52, 42, "newer", T + 3, false))
                ],
                PEER_DIALOGS: [ok(reset_answer(42, 52, "newer"))]
            }),
            json!([
                ["waitText", ch(), 42, "newer"],
                ["waitNotified", 2],
                ["wait", PEER_DIALOGS, 2],
                ["channelChatState", ch()],
                ["notified"],
                ["messages", ch()],
                ["requests", [PEER_DIALOGS, DIFF]]
            ])
        ),
        vec![
            json!([52, 52]),
            json!([[], [2, C, 42]]),
            json!([
                message(30, "older"),
                message(40, "carried"),
                message(42, "newer")
            ]),
            json!({
                PEER_DIALOGS: [dialog_request(C), dialog_request(C)],
                DIFF: [
                    difference_request(100, T),
                    difference_request(100, T + 1),
                    difference_request(100, T + 2)
                ]
            }),
        ]
    );
}
