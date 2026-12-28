use serde_json::{json, Value};

const FULL_USER: &str = "users.getFullUser";
const DIALOGS: &str = "messages.getPeerDialogs";
const PACKS: &str = "messages.getFeaturedStickers";
const EMOJI: &str = "messages.getFeaturedEmojiStickers";
const QUICK: &str = "messages.getQuickReplies";
const LINKS: &str = "account.getBusinessChatLinks";
const SEARCH: &str = "messages.search";
const FULL_CHAT: &str = "messages.getFullChat";
const FIRST: i64 = 5;
const SECOND: i64 = 6;
const THIRD: i64 = 7;
const CHANNEL: i64 = (2_i64 << 32) | 50;
const JOINED: i64 = (2_i64 << 32) | 51;
const LISTED: i64 = (2_i64 << 32) | 52;
const GROUP: i64 = (1_i64 << 32) | 9;

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let methods = [
        FULL_USER, DIALOGS, PACKS, EMOJI, QUICK, LINKS, SEARCH, FULL_CHAT,
    ];
    let inputs = [json!({"steps": steps, "replies": replies, "methods": methods})];
    let actual = crate::common::batch("linked-viewing_tracker_chats", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    actual["requests"].clone()
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn yes(step: Value) -> (Value, Value) {
    (step, Value::Bool(true))
}

fn peers(channels: Value) -> (Value, Value) {
    done(json!({"op":"peers","users":[FIRST, SECOND, THIRD],"channels":channels}))
}

fn cached(peer: i64, premium: bool, spam: bool) -> (Value, Value) {
    done(json!({"op":"cachedUser","peer":peer,"premium":premium,"spam":spam}))
}

fn view(name: &str, update: bool) -> (Value, Value) {
    yes(json!({"op":"peerView","name":name,"peer":FIRST,"update":update}))
}

fn dispose(name: &str) -> (Value, Value) {
    done(json!({"op":"dispose","name":name}))
}

fn requested(method: &str, count: usize) -> (Value, Value) {
    yes(json!({"op":"await","method":method,"count":count}))
}

fn after(seconds: f64, method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"idle","method":method,"seconds":seconds}),
        json!(count),
    )
}

#[test]
fn cached_user_data_is_fetched_once_until_it_is_asked_to_refresh() {
    let requests = run(
        json!({}),
        vec![
            peers(json!([])),
            cached(FIRST, false, false),
            view("a", false),
            requested(FULL_USER, 1),
            view("b", false),
            after(0.5, FULL_USER, 1),
            dispose("a"),
            dispose("b"),
            view("c", false),
            after(0.5, FULL_USER, 1),
            view("d", true),
            requested(FULL_USER, 2),
            done(json!({"op":"force","peer":FIRST})),
            requested(FULL_USER, 3),
            done(json!({"op":"reset"})),
            view("e", false),
            requested(FULL_USER, 4),
            after(0.3, FULL_USER, 4),
        ],
    );
    let request = [
        words(&[0xb60f5918, 0xf21158c6]),
        long(FIRST),
        long(FIRST + 1000),
    ]
    .concat();
    assert_eq!(requests[FULL_USER], json!(vec![request; 4]));
}

fn group() -> [(Value, Value); 2] {
    [
        done(json!({"op":"peers","users":[],"groups":[GROUP]})),
        done(json!({"op":"cachedGroup","peer":GROUP})),
    ]
}

fn group_view(name: &str) -> (Value, Value) {
    yes(json!({"op":"peerView","name":name,"peer":GROUP,"update":false}))
}

fn full_chat() -> Vec<u8> {
    [words(&[0xaeb00b34]), long(9)].concat()
}

#[test]
fn a_failed_cached_data_fetch_is_repeated_by_the_next_view() {
    let [peers, cached] = group();
    let requests = run(
        json!({FULL_CHAT: ["FROZEN_METHOD_INVALID", "FROZEN_METHOD_INVALID"]}),
        vec![
            peers,
            cached,
            group_view("a"),
            requested(FULL_CHAT, 1),
            after(0.5, FULL_CHAT, 1),
            group_view("b"),
            requested(FULL_CHAT, 2),
            after(0.5, FULL_CHAT, 2),
            done(json!({"op":"force","peer":GROUP})),
            requested(FULL_CHAT, 3),
        ],
    );
    assert_eq!(requests[FULL_CHAT], json!(vec![full_chat(); 3]));
}

#[test]
fn a_forced_refresh_that_fails_leaves_the_next_view_to_fetch_again() {
    let [peers, cached] = group();
    run(
        json!({FULL_CHAT: ["FROZEN_METHOD_INVALID"]}),
        vec![
            peers,
            cached,
            done(json!({"op":"force","peer":GROUP})),
            requested(FULL_CHAT, 1),
            after(0.5, FULL_CHAT, 1),
            group_view("a"),
            requested(FULL_CHAT, 2),
        ],
    );
}

#[test]
fn a_forced_refresh_still_in_flight_counts_as_the_fetch_of_the_next_view() {
    let [peers, cached] = group();
    run(
        json!({}),
        vec![
            peers,
            cached,
            done(json!({"op":"force","peer":GROUP})),
            requested(FULL_CHAT, 1),
            group_view("a"),
            after(0.5, FULL_CHAT, 1),
        ],
    );
}

fn seen(id: i64, mention: Value, unseen: Value, queued: bool) -> (Value, Value) {
    let state = json!({"mention":mention,"unseen":unseen,"queued":queued});
    (
        json!({"op":"seen","peer":FIRST,"id":id,"until":state}),
        state,
    )
}

fn mention(id: i64) -> Value {
    json!({"peer":FIRST,"id":id,"mention":true})
}

fn marked(ids: &[i64]) -> (Value, Value) {
    let ids: Vec<Value> = ids.iter().map(|id| json!({"peer":FIRST,"id":id})).collect();
    done(json!({"op":"mentions","ids":ids}))
}

#[test]
fn mentions_and_reactions_shown_on_screen_are_marked_once() {
    run(
        json!({}),
        vec![
            peers(json!([])),
            done(json!({"op":"counted","peer":FIRST})),
            done(json!({"op":"seed","messages":[
                mention(1),
                mention(2),
                {"peer":FIRST,"id":3,"reaction":true}
            ]})),
            marked(&[1, 4]),
            seen(1, json!([false, true]), Value::Null, true),
            seen(2, json!([false, false]), Value::Null, false),
            done(json!({"op":"seed","messages":[mention(4)]})),
            marked(&[4]),
            seen(4, json!([false, false]), Value::Null, false),
            done(json!({"op":"allMentions","peer":FIRST})),
            seen(2, json!([true, false]), Value::Null, false),
            seen(4, json!([true, false]), Value::Null, false),
            seen(3, Value::Null, json!(true), false),
            done(json!({"op":"allReactions","peer":FIRST})),
            seen(3, Value::Null, json!(false), false),
        ],
    );
}

#[test]
fn counters_are_asked_only_for_contexts_shown_long_enough() {
    let visible =
        |context: i64, peer: i64| done(json!({"op":"visible","context":context,"peers":[peer]}));
    let shown =
        |context: i64, shown: bool| done(json!({"op":"shown","context":context,"shown":shown}));
    let requests = run(
        json!({}),
        vec![
            peers(json!([])),
            visible(1, FIRST),
            visible(2, SECOND),
            shown(2, true),
            done(json!({"op":"end","context":2})),
            visible(3, THIRD),
            shown(3, true),
            shown(3, false),
            after(1.6, DIALOGS, 0),
            shown(1, true),
            requested(DIALOGS, 1),
            shown(1, false),
            after(0.3, DIALOGS, 1),
            shown(1, true),
            after(1.8, DIALOGS, 1),
            shown(1, false),
            after(2.0, DIALOGS, 1),
            shown(1, true),
            requested(DIALOGS, 2),
            done(json!({"op":"end","context":1})),
            shown(3, true),
            requested(DIALOGS, 3),
        ],
    );
    let ask = |id: i64| {
        [
            words(&[0xe470bcfd, 0x1cb5c415, 1, 0xfcaafeb7]),
            input_user(id),
        ]
        .concat()
    };
    assert_eq!(
        requests[DIALOGS],
        json!([ask(FIRST), ask(FIRST), ask(THIRD)])
    );
}

#[test]
fn featured_packs_are_refreshed_at_most_once_an_hour_per_kind() {
    let packs =
        |name: &str, emoji: bool| (json!({"op":"packs","name":name,"emoji":emoji}), json!(0));
    run(
        json!({}),
        vec![
            packs("a", false),
            requested(PACKS, 1),
            packs("b", false),
            after(0.3, PACKS, 1),
            after(0.0, EMOJI, 0),
            packs("c", true),
            requested(EMOJI, 1),
            packs("d", true),
            dispose("a"),
            dispose("b"),
            dispose("c"),
            dispose("d"),
            packs("e", false),
            packs("f", true),
            after(0.3, PACKS, 1),
            after(0.0, EMOJI, 1),
        ],
    );
}

#[test]
fn quick_replies_and_business_links_are_kept_up_to_date_once_in_sixteen_hours() {
    run(
        json!({}),
        vec![
            done(json!({"op":"quick"})),
            requested(QUICK, 1),
            done(json!({"op":"links"})),
            requested(LINKS, 1),
            done(json!({"op":"quick"})),
            done(json!({"op":"links"})),
            after(0.5, QUICK, 1),
            after(0.0, LINKS, 1),
        ],
    );
}

#[test]
fn chat_lists_extract_the_spam_mark_and_optionally_the_premium_requirement() {
    let chats = |name: &str, around: bool, premium: bool, expected: Value| {
        (
            json!({"op":"chats","name":name,"around":around,"premium":premium,"until":expected}),
            expected,
        )
    };
    let full = || {
        json!([
            [FIRST, [true, true]],
            [SECOND, [true, false]],
            [THIRD, [false, false]]
        ])
    };
    let marks = || json!([[FIRST, [false, true]], [SECOND, null], [THIRD, null]]);
    let listed = |peer: i64| done(json!({"op":"list","peer":peer}));
    run(
        json!({}),
        vec![
            peers(json!([])),
            listed(FIRST),
            listed(SECOND),
            listed(THIRD),
            done(json!({"op":"seed","messages":[
                {"peer":FIRST,"id":1},
                {"peer":SECOND,"id":2},
                {"peer":THIRD,"id":3}
            ]})),
            cached(FIRST, true, true),
            cached(SECOND, true, false),
            cached(THIRD, false, false),
            chats("a", false, true, full()),
            chats("b", true, true, full()),
            chats("c", false, false, marks()),
            chats("d", true, false, marks()),
            dispose("a"),
            dispose("b"),
            dispose("c"),
            dispose("d"),
        ],
    );
}

#[test]
fn extracted_chat_data_compares_only_the_spam_mark_but_hashes_both() {
    run(
        json!({}),
        vec![(
            json!({"op":"extracted","values":[
                [false, true],
                [true, true],
                [false, false],
                [false, true]
            ]}),
            json!([[true, true], [true, false], [false, false], [true, true]]),
        )],
    );
}

#[test]
fn a_call_history_gap_on_screen_is_searched_once_for_all_views() {
    let calls = |name: &str| yes(json!({"op":"calls","name":name}));
    run(
        json!({}),
        vec![
            calls("a"),
            requested(SEARCH, 1),
            calls("b"),
            after(0.5, SEARCH, 1),
            dispose("a"),
            after(0.3, SEARCH, 1),
            dispose("b"),
            calls("c"),
            requested(SEARCH, 2),
        ],
    );
}

#[test]
fn an_unlisted_channel_is_cleared_once_per_unpolled_period_when_opened() {
    let channel = |peer: i64, member: bool| json!({"peer":peer,"member":member});
    let open = |name: &str, peer: i64| yes(json!({"op":"history","name":name,"peer":peer}));
    let forgotten = |peers: &[i64]| (json!({"op":"forgotten"}), json!(peers));
    let state = |peer: i64, state: Value| (json!({"op":"readState","peer":peer}), state);
    run(
        json!({}),
        vec![
            peers(json!([
                channel(CHANNEL, false),
                channel(JOINED, true),
                channel(LISTED, true)
            ])),
            done(json!({"op":"list","peer":LISTED})),
            done(json!({"op":"seed","messages":[{"peer":LISTED,"id":1}]})),
            open("a", CHANNEL),
            forgotten(&[CHANNEL]),
            state(CHANNEL, json!([0, false])),
            open("b", CHANNEL),
            dispose("a"),
            dispose("b"),
            open("c", CHANNEL),
            forgotten(&[CHANNEL]),
            open("d", JOINED),
            forgotten(&[CHANNEL]),
            open("e", LISTED),
            forgotten(&[CHANNEL]),
            state(LISTED, Value::Null),
        ],
    );
}
