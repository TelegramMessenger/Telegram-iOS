use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_exec", &[input])
        .pop()
        .unwrap()
        .as_array()
        .unwrap()
        .clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn difference_empty(date: u32, seq: u32) -> Vec<u8> {
    w(&[0x5d75a138, date, seq])
}
fn get_difference(pts: u32, date: u32, qts: u32) -> Vec<u8> {
    w(&[0x19c2f763, 1, pts, 10000, date, qts])
}
const DIFF: &str = "updates.getDifference";

#[test]
fn launch_polls_once_commits_the_empty_difference_and_goes_idle() {
    assert_eq!(
        run(json!({
            "seed": [["state", [100, 5, 1700000000, 10]]],
            "replies": {DIFF: [ok(difference_empty(1700000001, 10))]},
            "actions": [["reset"], ["idle"], ["state"], ["requests", [DIFF]], ["updating"]]
        })),
        vec![
            json!({"state":[100,5,1700000001,10],"invalidated":[]}),
            json!({DIFF: [get_difference(100, 1700000000, 5)]}),
            json!([true, false]),
        ]
    );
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
fn message(id: u32, from: i64, date: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(from),
        peer_user(from),
        w(&[date]),
        text(body),
    ])
}
fn state(pts: u32, qts: u32, date: u32, seq: u32) -> Vec<u8> {
    w(&[0xa56c2a3e, pts, qts, date, seq, 0])
}
fn difference(
    kind: u32,
    messages: &[Vec<u8>],
    other: &[Vec<u8>],
    chats: &[Vec<u8>],
    users: &[Vec<u8>],
    end: Vec<u8>,
) -> Vec<u8> {
    join(&[
        w(&[kind, 0]),
        vector(messages),
        vector(&[]),
        vector(other),
        vector(chats),
        vector(users),
        end,
    ])
}
const FULL: u32 = 0xb78fca40;
const SLICE: u32 = 0x07c52f53;
fn new_message(msg: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x1f2b0afd]), msg, w(&[pts, 1])])
}
fn channel_too_long(id: i64, top: Option<(u32, u32)>) -> Vec<u8> {
    let [a, b] = long(id);
    match top {
        Some((id, date)) => w(&[0x54dec275, 2, a, b, id, date]),
        None => w(&[0x54dec275, 0, a, b]),
    }
}
fn updates(list: &[Vec<u8>], users: &[Vec<u8>], date: u32, seq: u32) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(list),
        vector(users),
        vector(&[]),
        w(&[date, seq]),
    ])
}
fn short_message(id: u32, user: i64, pts: u32, date: u32) -> Vec<u8> {
    let [a, b] = long(user);
    join(&[
        w(&[0x313bc7f8, 0, id, a, b]),
        text("text"),
        w(&[pts, 1, date]),
    ])
}
fn peer_dialogs(users: &[Vec<u8>], end: Vec<u8>) -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(users),
        end,
    ])
}
fn get_channel_dialog(channel: i64) -> Vec<u8> {
    let [a, b] = long(channel);
    w(&[
        0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7, 0x27bcbbfc, a, b, 1, 0,
    ])
}
fn dialog(peer: i64, top: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 0]),
        peer_user(peer),
        w(&[top, 0, 0, 0, 0, 0, 0, 0x99622c0c, 0]),
    ])
}
const T: u32 = 1700000000;
fn launched(extra_replies: Value, actions: Value) -> Vec<Value> {
    seeded(json!([]), extra_replies, actions)
}
fn seeded(extra_seed: Value, extra_replies: Value, actions: Value) -> Vec<Value> {
    let mut replies = extra_replies;
    let list = replies
        .as_object_mut()
        .unwrap()
        .entry(DIFF)
        .or_insert(json!([]))
        .as_array_mut()
        .unwrap();
    list.insert(0, ok(difference_empty(T + 1, 10)));
    let mut all = vec![json!(["reset"]), json!(["idle"])];
    all.extend(actions.as_array().unwrap().clone());
    let mut seed = vec![json!(["state", [100, 5, T, 10]]), json!(["user", [0, 200]])];
    seed.extend(extra_seed.as_array().unwrap().clone());
    run(json!({
        "seed": seed,
        "replies": replies,
        "actions": all
    }))
}
fn stored(pts: u32, date: u32, seq: u32) -> Value {
    json!({"state":[pts,5,date,seq],"invalidated":[]})
}

#[test]
fn pushed_message_in_order_is_committed_and_notified_without_a_request() {
    assert_eq!(
        launched(
            json!({}),
            json!([
                ["push", short_message(101, 200, 101, T + 2)],
                ["waitState", 101],
                ["state"],
                ["messages", [0, 200]],
                ["waitNotified", 1],
                ["notified"],
                ["requests", [DIFF]],
                ["updating"]
            ])
        ),
        vec![
            stored(101, T + 1, 10),
            json!([[101, "text", T + 2, 68, 0]]),
            json!([[0, 200, 101]]),
            json!({DIFF: [get_difference(100, T, 5)]}),
            json!([true, false]),
        ]
    );
}

#[test]
fn a_hole_in_a_push_commits_the_prefix_then_polls_from_it() {
    let pushed = updates(
        &[
            new_message(message(101, 200, T + 2, "one"), 101),
            new_message(message(103, 200, T + 2, "three"), 103),
        ],
        &[],
        T + 2,
        0,
    );
    let answer = difference(
        FULL,
        &[message(103, 200, T + 3, "three")],
        &[],
        &[],
        &[user(200)],
        state(103, 5, T + 3, 10),
    );
    assert_eq!(
        launched(
            json!({DIFF: [ok(answer)]}),
            json!([
                ["push", pushed],
                ["wait", DIFF, 2],
                ["waitState", 103],
                ["idle"],
                ["state"],
                ["messages", [0, 200]],
                ["requests", [DIFF]],
                ["updating"]
            ])
        ),
        vec![
            stored(103, T + 3, 10),
            json!([[101, "one", T + 2, 68, 0], [103, "three", T + 3, 68, 0]]),
            json!({DIFF: [get_difference(100, T, 5), get_difference(101, T + 1, 5)]}),
            json!([true, false, true, false]),
        ]
    );
}

#[test]
fn a_push_naming_an_unknown_peer_is_rejected_and_polled_instead() {
    let pushed = updates(
        &[new_message(message(101, 999, T + 2, "who"), 101)],
        &[],
        T + 2,
        0,
    );
    let answer = difference(
        FULL,
        &[message(101, 999, T + 2, "who")],
        &[],
        &[],
        &[user(999)],
        state(101, 5, T + 3, 10),
    );
    let dialogs = peer_dialogs(&[user(999)], state(101, 5, T + 3, 10));
    assert_eq!(
        launched(
            json!({DIFF: [ok(answer)], "messages.getPeerDialogs": [ok(dialogs)]}),
            json!([
                ["push", pushed],
                ["wait", DIFF, 2],
                ["waitState", 101],
                ["idle"],
                ["state"],
                ["messages", [0, 999]],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            stored(101, T + 3, 10),
            json!([[101, "who", T + 2, 68, 0]]),
            json!({DIFF: [get_difference(100, T, 5), get_difference(100, T + 1, 5)]}),
        ]
    );
}

#[test]
fn a_slice_naming_unknown_channels_is_rejected_until_they_are_stored() {
    let first = difference(
        SLICE,
        &[message(101, 200, T + 2, "a")],
        &[channel_too_long(300, None)],
        &[],
        &[user(200)],
        state(101, 5, T + 2, 10),
    );
    let answers = json!({DIFF: [ok(first), ok(difference_empty(T + 4, 10))]});
    assert_eq!(
        launched(
            answers,
            json!([
                ["push", w(&[0xe317af7e])],
                ["wait", DIFF, 3],
                ["idle"],
                ["state"],
                ["messages", [0, 200]],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            stored(100, T + 4, 10),
            json!([]),
            json!({DIFF: [get_difference(100, T, 5), get_difference(100, T + 1, 5), get_difference(100, T + 1, 5)]}),
        ]
    );
}

#[test]
fn slices_are_continued_and_channels_too_long_are_recorded_as_owed_and_reset() {
    let first = difference(
        SLICE,
        &[message(101, 200, T + 2, "a")],
        &[channel_too_long(300, Some((7, T)))],
        &[],
        &[user(200)],
        state(101, 5, T + 2, 10),
    );
    let second = difference(
        FULL,
        &[message(102, 200, T + 3, "b")],
        &[channel_too_long(301, None)],
        &[],
        &[user(200)],
        state(102, 5, T + 3, 11),
    );
    assert_eq!(
        seeded(
            json!([["channel", [2, 300], {"pts": 5}], ["channel", [2, 301], {"pts": 6}]]),
            json!({DIFF: [ok(first), ok(second)]}),
            json!([
                ["push", w(&[0xe317af7e])],
                ["wait", DIFF, 3],
                ["waitState", 102],
                ["wait", "messages.getPeerDialogs", 2],
                ["state"],
                ["messages", [0, 200]],
                ["requests", [DIFF, "messages.getPeerDialogs"]]
            ])
        ),
        vec![
            json!({"state":[102,5,T + 3,11],"invalidated":[[[2,300],null],[[2,301],null]]}),
            json!([[101, "a", T + 2, 68, 0], [102, "b", T + 3, 68, 0]]),
            json!({
                DIFF: [get_difference(100, T, 5), get_difference(100, T + 1, 5), get_difference(101, T + 2, 5)],
                "messages.getPeerDialogs": [get_channel_dialog(300), get_channel_dialog(301)]
            }),
        ]
    );
}

#[test]
fn failed_polls_are_retried_with_the_same_request_until_one_answers() {
    assert_eq!(
        run(json!({
            "seed": [["state", [100, 5, T, 10]]],
            "replies": {DIFF: [{"error":[500,"X"]}, {"error":[400,"UNKNOWN"]}, ok(difference_empty(T + 1, 10))]},
            "actions": [["reset"], ["wait", DIFF, 3], ["idle"], ["state"], ["requests", [DIFF]], ["updating"]]
        })),
        vec![
            stored(100, T + 1, 10),
            json!({DIFF: [get_difference(100, T, 5), get_difference(100, T, 5), get_difference(100, T, 5)]}),
            json!([true, false]),
        ]
    );
}

#[test]
fn an_empty_difference_requested_from_the_foreground_reads_the_stored_state() {
    assert_eq!(
        launched(
            json!({}),
            json!([
                ["foreground", true],
                ["settle"],
                ["foreground", false],
                ["settle"],
                ["state"],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            stored(100, T + 1, 10),
            json!({DIFF: [get_difference(100, T, 5)]}),
        ]
    );
}

#[test]
fn a_barrier_completes_after_the_probe_answers_or_fails() {
    for reply in [ok(w(&[0x997275b5])), json!({"error":[400,"NOPE"]})] {
        assert_eq!(
            launched(
                json!({"help.test": [reply]}),
                json!([
                    ["barrier"],
                    ["barrierResult", 0],
                    ["requests", ["help.test"]]
                ])
            ),
            vec![json!([]), json!({"help.test": [w(&[0xc0e202f7])]})]
        );
    }
}

fn dialog_list(dialogs: &[Vec<u8>], messages: &[Vec<u8>], users: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x2dfdd993, 0]),
        vector(dialogs),
        vector(messages),
        vector(&[]),
        vector(users),
    ])
}
fn root_page() -> Vec<u8> {
    dialog_list(
        &[dialog(200, 50)],
        &[message(50, 200, T, "top")],
        &[user(200)],
    )
}
fn get_dialogs(folder: u32, limit: u32) -> Vec<u8> {
    w(&[0xa0f4cb4f, 2, folder, 0, 0, 0x7f3b18ea, limit, 0, 0])
}
fn get_state() -> Vec<u8> {
    w(&[0xedd4882a])
}
fn get_filters() -> Vec<u8> {
    w(&[0xefd48c89])
}
const STATE: &str = "updates.getState";
const DIALOGS: &str = "messages.getDialogs";
const FILTERS: &str = "messages.getDialogFilters";

fn first_launch(chain: bool, replies: Value, actions: Value) -> Vec<Value> {
    run(json!({
        "chain": chain,
        "seed": [["state", null]],
        "replies": replies,
        "actions": actions
    }))
}
fn no_folders() -> Vec<u8> {
    w(&[0x2ad93719, 0, 0x1cb5c415, 0])
}

#[test]
fn first_launch_installs_the_state_with_the_chained_batch_pages_then_polls() {
    let replies = json!({
        STATE: [ok(state(100, 5, T, 10))],
        DIALOGS: [ok(root_page()), ok(dialog_list(&[], &[], &[]))],
        FILTERS: [ok(no_folders())],
        DIFF: [ok(difference_empty(T + 1, 10))]
    });
    assert_eq!(
        first_launch(
            true,
            replies,
            json!([
                ["reset"],
                ["waitState", 100],
                ["wait", DIFF, 1],
                ["idle"],
                ["state"],
                ["messages", [0, 200]],
                [
                    "requests",
                    [STATE, DIALOGS, FILTERS, "messages.getPinnedDialogs", DIFF]
                ]
            ])
        ),
        vec![
            stored(100, T + 1, 10),
            json!([[50, "top", T, 68, 0]]),
            json!({
                STATE: [get_state()],
                DIALOGS: [get_dialogs(0, 50), get_dialogs(1, 32)],
                FILTERS: [get_filters()],
                "messages.getPinnedDialogs": [],
                DIFF: [get_difference(100, T, 5)]
            }),
        ]
    );
}

#[test]
fn first_launch_repeats_the_batch_after_unusable_root_answers_and_tolerates_archive_and_folder_errors(
) {
    let error = json!({"error":[400,"NOPE"]});
    let not_modified = ok(w(&[0xf0e3e596, 0]));
    let replies = json!({
        STATE: [error, ok(state(90, 5, T, 10)), ok(state(95, 5, T, 10)), ok(state(100, 5, T, 10))],
        DIALOGS: [
            ok(root_page()), ok(dialog_list(&[], &[], &[])),
            not_modified, ok(dialog_list(&[], &[], &[])),
            {"error":[400,"NOPE"]}, ok(dialog_list(&[], &[], &[])),
            ok(root_page()), {"error":[400,"NO_ARCHIVE"]}
        ],
        FILTERS: [ok(no_folders()), ok(no_folders()), ok(no_folders()), {"error":[400,"NOPE"]}],
        DIFF: [ok(difference_empty(T + 1, 10))]
    });
    let result = first_launch(
        true,
        replies,
        json!([
            ["reset"],
            ["wait", STATE, 4],
            ["waitState", 100],
            ["wait", DIFF, 1],
            ["idle"],
            ["state"],
            ["messages", [0, 200]],
            ["requests", [STATE, DIFF]]
        ]),
    );
    assert_eq!(
        result,
        vec![
            stored(100, T + 1, 10),
            json!([[50, "top", T, 68, 0]]),
            json!({
                STATE: [get_state(), get_state(), get_state(), get_state()],
                DIFF: [get_difference(100, T, 5)]
            }),
        ]
    );
}

#[test]
fn first_launch_pages_not_chained_to_the_state_are_never_used() {
    let replies = json!({
        STATE: [ok(state(100, 5, T, 10)), ok(state(101, 5, T, 10))],
        DIALOGS: [
            ok(root_page()), ok(dialog_list(&[], &[], &[])),
            ok(root_page()), ok(dialog_list(&[], &[], &[]))
        ],
        FILTERS: [ok(no_folders()), ok(no_folders())]
    });
    assert_eq!(
        first_launch(
            false,
            replies,
            json!([
                ["reset"],
                ["wait", STATE, 3],
                ["state"],
                ["messages", [0, 200]],
                ["requests", [DIFF]]
            ])
        ),
        vec![
            json!({"state":null,"invalidated":[]}),
            json!([]),
            json!({DIFF: []}),
        ]
    );
}

#[test]
fn a_too_long_difference_resets_from_its_pts_and_a_second_reset_waits_first() {
    let empty = dialog_list(&[], &[], &[]);
    let pinned = peer_dialogs(&[], state(999, 5, T, 10));
    let too_long = |pts| w(&[0x4afe8f6d, pts]);
    let replies = json!({
        DIFF: [ok(too_long(500)), ok(too_long(999)), ok(difference_empty(T + 5, 12))],
        DIALOGS: [ok(empty.clone()), ok(empty)],
        "messages.getPinnedDialogs": [ok(pinned.clone()), ok(pinned)]
    });
    assert_eq!(
        launched(
            replies,
            json!([
                ["push", w(&[0xe317af7e])],
                ["wait", DIFF, 4],
                ["idle"],
                ["state"],
                ["requests", [DIFF, DIALOGS, "messages.getPinnedDialogs"]],
                ["updating"]
            ])
        ),
        vec![
            stored(999, T + 5, 12),
            json!({
                DIFF: [
                    get_difference(100, T, 5),
                    get_difference(100, T + 1, 5),
                    get_difference(500, T + 1, 5),
                    get_difference(999, T + 1, 5)
                ],
                DIALOGS: [get_first_dialogs(), get_first_dialogs()],
                "messages.getPinnedDialogs": [w(&[0xd6b94df2, 0]), w(&[0xd6b94df2, 0])]
            }),
            json!([true, false, true, false]),
        ]
    );
}
fn get_first_dialogs() -> Vec<u8> {
    w(&[0xa0f4cb4f, 2, 0, 0, 0, 0x7f3b18ea, 50, 0, 0])
}

fn channel_post(id: u32, channel: i64, date: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 14, 0, id]),
        peer_channel(channel),
        w(&[date]),
        text(body),
    ])
}
fn channel_answer(pts: u32, messages: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xd29de13d, 1, pts]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn get_channel_difference(channel: i64, pts: u32) -> Vec<u8> {
    let [a, b] = long(channel);
    let limit = if cfg!(debug_assertions) { 2 } else { 100 };
    w(&[
        0x03173d78, 0, 0xf35aec28, a, b, 1, 0, 0x94d42ee7, pts, limit,
    ])
}
const CHANNEL_DIFF: &str = "updates.getChannelDifference";

#[test]
fn the_extension_pages_a_whole_chain_in_one_poll_and_keeps_the_stored_date_and_seq() {
    let first = difference(
        SLICE,
        &[message(101, 200, T + 2, "a")],
        &[],
        &[],
        &[user(200)],
        state(101, 5, T + 2, 11),
    );
    let second = difference(
        FULL,
        &[message(102, 200, T + 3, "b")],
        &[],
        &[],
        &[user(200)],
        state(102, 5, T + 3, 12),
    );
    assert_eq!(
        run(json!({
            "seed": [["state", [100, 5, T, 10]], ["user", [0, 200]]],
            "replies": {DIFF: [ok(first), ok(second), ok(difference_empty(T + 9, 20))]},
            "actions": [
                ["extensionPoll"], ["state"], ["messages", [0, 200]], ["notified"], ["updating"],
                ["extensionPoll"], ["state"], ["requests", [DIFF]]
            ]
        })),
        vec![
            json!(true),
            stored(102, T, 10),
            json!([[101, "a", T + 2, 68, 0], [102, "b", T + 3, 68, 0]]),
            json!([]),
            json!([true]),
            json!(true),
            stored(102, T, 10),
            json!({DIFF: [
                get_difference(100, i32::MAX as u32, 5),
                get_difference(101, i32::MAX as u32, 5),
                get_difference(102, i32::MAX as u32, 5)
            ]}),
        ]
    );
}

#[test]
fn a_too_long_difference_ends_the_extension_poll_without_a_reset() {
    assert_eq!(
        run(json!({
            "seed": [["state", [100, 5, T, 10]]],
            "replies": {DIFF: [ok(w(&[0x4afe8f6d, 999]))]},
            "actions": [["extensionPoll"], ["state"], ["requests", [DIFF, "messages.getDialogs"]]]
        })),
        vec![
            json!(true),
            stored(100, T, 10),
            json!({DIFF: [get_difference(100, i32::MAX as u32, 5)], "messages.getDialogs": []}),
        ]
    );
}

#[test]
fn the_extension_polls_one_channel_from_its_stored_pts_and_commits_the_answer() {
    let answer = channel_answer(52, &[channel_post(11, 300, T + 2, "post")]);
    let result = run(json!({
        "seed": [["state", [100, 5, T, 10]], ["channel", [2, 300], {"pts": 50}]],
        "replies": {CHANNEL_DIFF: [ok(answer)]},
        "actions": [
            ["extensionChannel", [2, 300]], ["channelState", [2, 300]], ["messages", [2, 300]],
            ["state"], ["requests", [CHANNEL_DIFF, DIFF]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!(true),
            json!([52]),
            json!([[11, "post", T + 2, 68, 0]]),
            stored(100, T, 10),
            json!({CHANNEL_DIFF: [get_channel_difference(300, 50)], DIFF: []}),
        ]
    );
}

#[test]
fn ranked_first_page_merges_named_channel_tops_with_the_stored_order() {
    let store = json!([
        [[2, 1], 0, 5, 100],
        [[0, 7], null, 6, 900],
        [[2, 2], null, 7, 800],
        [[2, 3], null, 8, 300]
    ]);
    let actions = json!([
        ["rankedFirstPage", store, [], [], 20],
        [
            "rankedFirstPage",
            store,
            [4, 5, 1, 3],
            [[4, 9, 850, false], [1, 50, 999, false], [3, 60, 950, false]],
            3
        ],
        [
            "rankedFirstPage",
            store,
            [2, 6, 7, 2],
            [[2, 7, 800, true], [6, 3, 1000, true]],
            20
        ]
    ]);
    assert_eq!(
        run(json!({"actions": actions})),
        vec![json!([1, 2, 3]), json!([1, 3, 5]), json!([1, 3, 7])]
    );
}

#[test]
fn first_page_lists_the_top_root_chats_and_reports_a_hole_above_the_last() {
    let result = run(json!({
        "seed": [
            ["user", [0, 200]], ["user", [0, 201]], ["user", [0, 202]],
            ["message", [0, 200], 1, {"date": 100}],
            ["message", [0, 201], 2, {"date": 300}],
            ["message", [0, 202], 3, {"date": 200}]
        ],
        "actions": [["firstPage", 2], ["firstPage", 20]]
    }));
    assert_eq!(
        result,
        vec![
            json!([[[0, 201, 2]], true]),
            json!([[[0, 201, 2], [0, 202, 3], [0, 200, 1]], true]),
        ]
    );
}

#[test]
fn channel_tops_come_from_the_difference_updates_with_stored_messages_taking_precedence() {
    let updates_list = [
        channel_too_long(300, Some((7, 70))),
        channel_too_long(301, None),
        channel_too_long(302, Some((8, 80))),
        new_message(message(1, 200, T, "x"), 1),
    ];
    let full = difference(FULL, &[], &updates_list, &[], &[], state(1, 1, T, 1));
    let slice = difference(SLICE, &[], &updates_list[2..3], &[], &[], state(1, 1, T, 1));
    assert_eq!(
        run(json!({"actions": [
            ["tooLongTops", full, [[302, 90, 900], [303, 1, 1]]],
            ["tooLongTops", slice, []],
            ["tooLongTops", difference_empty(T, 1), []],
            ["tooLongTops", w(&[0x4afe8f6d, 5]), []]
        ]})),
        vec![
            json!([[300, 7, 70, 0], [302, 90, 900, 1]]),
            json!([[302, 8, 80, 0]]),
            json!([]),
            json!([]),
        ]
    );
}
