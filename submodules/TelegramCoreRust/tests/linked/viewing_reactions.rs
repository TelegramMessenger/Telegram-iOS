use serde_json::{json, Value};

const SEND: &str = "messages.sendPaidReaction";
const REACT: &str = "messages.sendReaction";
const PAGE: &str = "messages.getMessageReactionsList";
const ME: i64 = 1000;
const FIRST: i64 = 5;
const SECOND: i64 = 6;
const HIDDEN: i64 = 7;
const ABSENT: i64 = 999;
const RANDOM_AT: std::ops::Range<usize> = 36..44;

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "replies": replies, "methods": [SEND, REACT, PAGE]})];
    let actual = crate::common::batch("linked-viewing_reactions", &inputs)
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

fn paid(peer: i64, message: u32, count: u32, privacy: Vec<u8>) -> Vec<u8> {
    [
        words(&[0x58bbcb50, 1]),
        input_user(peer),
        words(&[message, count]),
        long(0),
        privacy,
    ]
    .concat()
}

fn as_default() -> Vec<u8> {
    words(&[0x206ad49e])
}

fn anonymous() -> Vec<u8> {
    words(&[0x1f0c1ad9])
}

fn as_peer(id: i64) -> Vec<u8> {
    [words(&[0xdc6cfcf0]), input_user(id)].concat()
}

fn updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0,
    ])
}

fn masked(requests: &Value) -> (Vec<Vec<u8>>, Vec<Vec<u8>>) {
    let mut bodies = Vec::new();
    let mut ids = Vec::new();
    for request in requests[SEND].as_array().unwrap() {
        let mut bytes: Vec<u8> = serde_json::from_value(request.clone()).unwrap();
        ids.push(bytes[RANDOM_AT].to_vec());
        bytes[RANDOM_AT].fill(0);
        bodies.push(bytes);
    }
    (bodies, ids)
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn yes(step: Value) -> (Value, Value) {
    (step, Value::Bool(true))
}

fn peers(premium: bool) -> (Value, Value) {
    done(json!({"op":"peers","premium":premium,"users":[FIRST, SECOND],"noHash":[HIDDEN]}))
}

fn limit(premium: i64) -> (Value, Value) {
    done(json!({"op":"limit","premium":premium}))
}

fn message(peer: i64, id: i64, reactions: Value) -> (Value, Value) {
    done(json!({"op":"message","peer":peer,"id":id,"reactions":reactions}))
}

fn plain(peer: i64, id: i64) -> (Value, Value) {
    done(json!({"op":"message","peer":peer,"id":id}))
}

fn forwarded(peer: i64, id: i64, reactions: Value) -> (Value, Value) {
    done(json!({"op":"message","peer":peer,"id":id,"reactions":reactions,"forwardedFrom":SECOND}))
}

fn forward(peer: i64, id: i64) -> (Value, Value) {
    (
        json!({"op":"forward","peer":peer,"id":id}),
        json!([SECOND, 55]),
    )
}

fn react(
    peer: i64,
    id: i64,
    values: Value,
    large: bool,
    recent: bool,
    add: bool,
) -> (Value, Value) {
    yes(
        json!({"op":"react","peer":peer,"id":id,"values":values,"large":large,"recent":recent,"add":add}),
    )
}

fn row(peer: i64, id: i64, pending: Value, stars: Value, reactions: Value) -> (Value, Value) {
    (
        json!({"op":"row","peer":peer,"id":id}),
        json!({"pending":pending,"stars":stars,"reactions":reactions}),
    )
}

fn pending(values: &[Value], large: bool, recent: bool, tags: bool) -> Value {
    let values: Vec<Value> = values.iter().map(|v| json!([v, ME])).collect();
    json!([{"values":values,"large":large,"recent":recent,"tags":tags}])
}

fn action(peer: i64, id: i64, kind: &str, exists: bool) -> (Value, Value) {
    (
        json!({"op":"action","peer":peer,"id":id,"type":kind}),
        Value::Bool(exists),
    )
}

fn queue(peer: i64, id: i64, count: i64, privacy: Value, resolved: Value) -> (Value, Value) {
    let mut step = json!({"op":"queue","peer":peer,"id":id,"count":count});
    if !privacy.is_null() {
        step["privacy"] = privacy;
    }
    (step, resolved)
}

fn start(kind: &str) -> (Value, Value) {
    done(json!({"op":"start","type":kind}))
}

fn stop(kind: &str) -> (Value, Value) {
    done(json!({"op":"stop","type":kind}))
}

fn cleared(peer: i64, id: i64, kind: &str) -> (Value, Value) {
    yes(json!({"op":"awaitCleared","peer":peer,"id":id,"type":kind}))
}

fn force_cleared(peer: i64, id: i64) -> (Value, Value) {
    yes(json!({"op":"forceCleared","peer":peer,"id":id,"type":"stars"}))
}

fn force_until(peer: i64, id: i64, count: usize) -> (Value, Value) {
    yes(json!({"op":"forceUntil","peer":peer,"id":id,"method":SEND,"count":count}))
}

fn settle(method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"settle","method":method,"count":count}),
        json!(count),
    )
}

#[test]
fn adding_a_reaction_resends_every_shown_one_and_remembers_the_new_picks() {
    let requests = run(
        json!({}),
        vec![
            peers(true),
            limit(10),
            message(
                FIRST,
                1,
                json!([["👍", 2, 0], [55, 1, null], ["stars", 3, null]]),
            ),
            react(FIRST, 1, json!([{"v":77,"file":true}]), true, true, true),
            row(
                FIRST,
                1,
                pending(
                    &[json!(77), json!("👍"), json!(55), json!("stars")],
                    true,
                    true,
                    false,
                ),
                json!([]),
                json!([["👍", 2, 0], [55, 1, null], ["stars", 3, null]]),
            ),
            action(FIRST, 1, "update", true),
            (json!({"op":"media","file":77}), json!(true)),
            (json!({"op":"media","file":55}), json!(false)),
            (json!({"op":"recentList"}), json!(["stars", 77])),
            plain(SECOND, 2),
            react(SECOND, 2, json!([{"v":77}]), false, true, false),
            (json!({"op":"recentList"}), json!([77, "stars"])),
            row(
                SECOND,
                2,
                pending(&[json!(77)], false, true, false),
                json!([]),
                Value::Null,
            ),
        ],
    );
    assert_eq!(requests, json!({SEND: [], REACT: [], PAGE: []}));
}

#[test]
fn the_premium_limit_keeps_the_latest_picks_in_choice_order() {
    run(
        json!({}),
        vec![
            peers(true),
            limit(2),
            message(FIRST, 1, json!([["👍", 1, 0], ["🔥", 1, 1]])),
            react(FIRST, 1, json!([{"v":"❤"}]), false, false, true),
            row(
                FIRST,
                1,
                pending(&[json!("🔥"), json!("❤")], false, false, false),
                json!([]),
                json!([["👍", 1, 0], ["🔥", 1, 1]]),
            ),
            (json!({"op":"recentList"}), json!([])),
        ],
    );
}

#[test]
fn adding_over_other_peoples_reactions_without_premium_keeps_only_the_last_one() {
    run(
        json!({}),
        vec![
            peers(false),
            message(FIRST, 1, json!([["👍", 3, null]])),
            react(FIRST, 1, json!([{"v":"❤"}]), false, false, true),
            row(
                FIRST,
                1,
                pending(&[json!("👍")], false, false, false),
                json!([]),
                json!([["👍", 3, null]]),
            ),
            plain(ME, 2),
            react(ME, 2, json!([{"v":"❤"}]), false, true, false),
            row(
                ME,
                2,
                pending(&[json!("❤")], false, true, true),
                json!([]),
                Value::Null,
            ),
            (json!({"op":"recentList"}), json!([])),
        ],
    );
}

#[test]
fn an_undeliverable_reaction_is_dropped_but_a_foreign_action_only_clears_itself() {
    let heart = || json!([{"v":"❤"}]);
    let kept = || pending(&[json!("❤")], false, false, false);
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(ABSENT, 1),
            plain(HIDDEN, 2),
            plain(FIRST, 3),
            react(ABSENT, 1, heart(), false, false, false),
            react(HIDDEN, 2, heart(), false, false, false),
            react(FIRST, 3, heart(), false, false, false),
            done(json!({"op":"foreign","peer":FIRST,"id":3,"type":"update"})),
            start("update"),
            cleared(ABSENT, 1, "update"),
            cleared(HIDDEN, 2, "update"),
            cleared(FIRST, 3, "update"),
            row(ABSENT, 1, json!([]), json!([]), Value::Null),
            row(HIDDEN, 2, json!([]), json!([]), Value::Null),
            row(FIRST, 3, kept(), json!([]), Value::Null),
            stop("update"),
        ],
    );
    assert_eq!(requests[REACT], json!([]));
}

#[test]
fn a_reaction_in_flight_is_abandoned_when_its_action_is_replaced_or_the_worker_stops() {
    let heart = || json!([{"v":"❤"}]);
    let kept = || pending(&[json!("❤")], false, false, false);
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            plain(SECOND, 2),
            react(FIRST, 1, heart(), false, false, false),
            start("update"),
            settle(REACT, 1),
            done(json!({"op":"foreign","peer":FIRST,"id":1,"type":"update"})),
            cleared(FIRST, 1, "update"),
            row(FIRST, 1, kept(), json!([]), Value::Null),
            react(SECOND, 2, heart(), false, false, false),
            settle(REACT, 2),
            stop("update"),
            action(SECOND, 2, "update", true),
            row(SECOND, 2, kept(), json!([]), Value::Null),
        ],
    );
    assert_eq!(requests[REACT].as_array().unwrap().len(), 2);
}

#[test]
fn queued_stars_add_up_and_the_forced_send_folds_them_into_the_message() {
    let shown = || json!([["stars", 10, null], ["👍", 1, null]]);
    let requests = run(
        json!({SEND: [updates()]}),
        vec![
            peers(false),
            forwarded(FIRST, 1, shown()),
            queue(FIRST, 1, 5, Value::Null, json!("default")),
            row(FIRST, 1, json!([]), json!([[ME, 5, "default"]]), shown()),
            queue(FIRST, 1, 3, json!("anonymous"), json!("anonymous")),
            row(FIRST, 1, json!([]), json!([[ME, 8, "anonymous"]]), shown()),
            action(FIRST, 1, "stars", true),
            start("stars"),
            force_until(FIRST, 1, 1),
            cleared(FIRST, 1, "stars"),
            settle(SEND, 1),
            row(
                FIRST,
                1,
                json!([]),
                json!([]),
                json!([["stars", 18, -1], ["👍", 1, null]]),
            ),
            action(FIRST, 1, "stars", false),
            forward(FIRST, 1),
            stop("stars"),
        ],
    );
    assert_eq!(masked(&requests).0, vec![paid(FIRST, 1, 8, anonymous())]);
}

#[test]
fn a_message_deleted_before_its_reaction_leaves_is_not_asked_about() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            start("update"),
            (
                json!({"op":"pendThenDelete","peer":FIRST,"id":1,"method":REACT}),
                json!(0),
            ),
            action(FIRST, 1, "update", false),
        ],
    );
    assert_eq!(requests[REACT], json!([]));
}

#[test]
fn a_message_deleted_after_its_stars_are_forced_out_pays_nothing() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            queue(FIRST, 1, 2, Value::Null, json!("default")),
            start("stars"),
            (
                json!({"op":"forceThenDelete","peer":FIRST,"id":1,"method":SEND}),
                json!(0),
            ),
            action(FIRST, 1, "stars", false),
        ],
    );
    assert_eq!(requests[SEND], json!([]));
}

#[test]
fn a_stars_send_carries_the_chosen_identity() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            plain(SECOND, 2),
            queue(FIRST, 1, 2, json!(SECOND), json!(SECOND)),
            start("stars"),
            force_until(FIRST, 1, 1),
            stop("stars"),
            queue(SECOND, 2, 4, json!("default"), json!("default")),
            start("stars"),
            force_until(SECOND, 2, 2),
            stop("stars"),
        ],
    );
    let bodies = masked(&requests).0;
    assert_eq!(bodies[0], paid(FIRST, 1, 2, as_peer(SECOND)));
    assert_eq!(bodies[1], paid(SECOND, 2, 4, as_default()));
}

#[test]
fn a_stars_send_that_cannot_reach_the_server_is_forgotten() {
    let requests = run(
        json!({SEND: ["BALANCE_TOO_LOW"]}),
        vec![
            peers(false),
            plain(ABSENT, 1),
            forwarded(HIDDEN, 2, Value::Null),
            done(json!({"op":"message","peer":FIRST,"id":3,"local":true})),
            plain(SECOND, 4),
            plain(FIRST, 5),
            start("stars"),
            queue(ABSENT, 1, 1, Value::Null, json!("default")),
            force_cleared(ABSENT, 1),
            row(ABSENT, 1, json!([]), json!([]), Value::Null),
            queue(HIDDEN, 2, 1, Value::Null, json!("default")),
            force_cleared(HIDDEN, 2),
            row(HIDDEN, 2, json!([]), json!([]), Value::Null),
            forward(HIDDEN, 2),
            (
                json!({"op":"queue","peer":FIRST,"id":3,"local":true,"count":1}),
                json!("default"),
            ),
            (
                json!({"op":"forceCleared","peer":FIRST,"id":3,"local":true,"type":"stars"}),
                json!(true),
            ),
            (
                json!({"op":"row","peer":FIRST,"id":3,"local":true}),
                json!({"pending":[],"stars":[],"reactions":null}),
            ),
            done(json!({"op":"stop","type":"stars"})),
            queue(SECOND, 4, 1, json!(ABSENT), json!(ABSENT)),
            start("stars"),
            force_cleared(SECOND, 4),
            row(SECOND, 4, json!([]), json!([]), Value::Null),
            stop("stars"),
            queue(FIRST, 5, 0, json!("default"), json!("default")),
            start("stars"),
            force_cleared(FIRST, 5),
            row(
                FIRST,
                5,
                json!([]),
                json!([[ME, 0, "default"]]),
                Value::Null,
            ),
            settle(SEND, 0),
            queue(FIRST, 5, 6, Value::Null, json!("default")),
            force_until(FIRST, 5, 1),
            cleared(FIRST, 5, "stars"),
            row(FIRST, 5, json!([]), json!([]), Value::Null),
            stop("stars"),
        ],
    );
    assert_eq!(masked(&requests).0, vec![paid(FIRST, 5, 6, as_default())]);
}

#[test]
fn more_stars_for_the_same_message_replace_the_waiting_send() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            queue(FIRST, 1, 2, Value::Null, json!("default")),
            start("stars"),
            queue(FIRST, 1, 3, Value::Null, json!("default")),
            settle(SEND, 0),
            force_until(FIRST, 1, 1),
            settle(SEND, 1),
            stop("stars"),
        ],
    );
    assert_eq!(masked(&requests).0, vec![paid(FIRST, 1, 5, as_default())]);
}

#[test]
fn stars_queued_in_a_second_chat_duplicate_the_first_chats_waiting_send() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            plain(SECOND, 2),
            queue(FIRST, 1, 2, Value::Null, json!("default")),
            start("stars"),
            queue(SECOND, 2, 7, Value::Null, json!("default")),
            settle(SEND, 0),
            force_until(FIRST, 1, 2),
            settle(SEND, 2),
            stop("stars"),
        ],
    );
    let (bodies, ids) = masked(&requests);
    assert_eq!(bodies, vec![paid(FIRST, 1, 2, as_default()); 2]);
    assert_ne!(ids[0], ids[1]);
}

#[test]
fn a_complete_recent_list_is_shown_without_loading() {
    let list = |reaction: Value| {
        let mut step = json!({"op":"list","peer":FIRST,"id":1,"read":[[SECOND, 40], [FIRST, 30]]});
        if !reaction.is_null() {
            step["reaction"] = reaction;
        }
        step
    };
    let state = |own: bool, total: i64, more: bool, items: Value, without: bool| json!({"state":{"own":own,"total":total,"more":more,"items":items},"same":true,"sameWithoutRead":without});
    run(
        json!({}),
        vec![
            peers(false),
            done(json!({"op":"message","peer":FIRST,"id":1,
                "reactions":[["👍", 2, null], [55, 1, 0]],
                "recent":[[FIRST, "👍", 111], [SECOND, "👍", null], [FIRST, 55, null]]})),
            (
                list(Value::Null),
                state(
                    true,
                    3,
                    false,
                    json!([
                        [FIRST, "👍", 111, true],
                        [SECOND, "👍", 40, false],
                        [FIRST, 55, 30, false]
                    ]),
                    false,
                ),
            ),
            (
                list(json!("👍")),
                state(
                    false,
                    2,
                    false,
                    json!([[FIRST, "👍", 111, true], [SECOND, "👍", 40, false]]),
                    false,
                ),
            ),
            (list(json!("🔥")), state(false, 0, false, json!([]), true)),
            (
                json!({"op":"items","items":[
                    [FIRST, "👍", 10, true],
                    [SECOND, "👍", 10, true],
                    [FIRST, "🔥", 10, true],
                    [FIRST, "👍", 11, true],
                    [FIRST, "👍", 10, false],
                    [FIRST, "👍", 10, true]
                ]}),
                json!([true, false, false, false, false, true]),
            ),
        ],
    );
}

#[test]
fn an_incomplete_recent_list_loads_one_page_at_a_time() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            done(json!({"op":"message","peer":FIRST,"id":1,
                "reactions":[["👍", 5, null]],
                "recent":[[FIRST, "👍", 111]]})),
            (
                json!({"op":"list","peer":FIRST,"id":1}),
                json!({"state":{"own":false,"total":5,"more":true,"items":[]},"same":true,"sameWithoutRead":true}),
            ),
            (
                json!({"op":"pages","peer":FIRST,"id":1,"method":PAGE}),
                json!([true, 1]),
            ),
        ],
    );
    let page = [words(&[0x461b3f48, 0]), input_user(FIRST), words(&[1, 50])].concat();
    assert_eq!(requests[PAGE], json!([page]));
}

#[test]
fn stars_queued_in_a_second_chat_pay_the_first_chat_again_under_a_new_random_id() {
    let requests = run(
        json!({}),
        vec![
            peers(false),
            plain(FIRST, 1),
            plain(SECOND, 2),
            queue(FIRST, 1, 5, Value::Null, json!("default")),
            start("stars"),
            force_until(FIRST, 1, 1),
            queue(SECOND, 2, 3, Value::Null, json!("default")),
            force_until(FIRST, 1, 2),
            stop("stars"),
        ],
    );
    let (bodies, ids) = masked(&requests);
    assert_eq!(bodies[0], paid(FIRST, 1, 5, as_default()));
    assert_eq!(bodies[1], paid(FIRST, 1, 5, as_default()));
    assert_ne!(ids[0], ids[1]);
}
