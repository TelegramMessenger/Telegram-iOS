use serde_json::{json, Value};

const REVENUE: &str = "account.getPaidMessagesRevenue";
const EXCEPTION: &str = "account.toggleNoPaidMessagesException";
const PRICE: &str = "channels.updatePaidMessagesPrice";
const FULL_USER: &str = "users.getFullUser";
const ME: i64 = 1000;
const USER: i64 = 5;
const SCOPE: i64 = (2_i64 << 32) | 50;
const UNKNOWN: i64 = (2_i64 << 32) | 99;
const BROADCAST: i64 = (2_i64 << 32) | 60;
const MONOFORUM: i64 = (2_i64 << 32) | 61;
const PLAIN: i64 = (2_i64 << 32) | 62;
const SUPERGROUP: i64 = (2_i64 << 32) | 63;
const GROUP: i64 = (1_i64 << 32) | 9;

fn run(replies: Value, methods: &[&str], cases: Vec<(Value, Value)>, requests: Value) {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "replies": replies, "methods": methods})];
    let actual = crate::common::batch("linked-viewing_paid_messages", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    assert_eq!(actual["requests"], requests);
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn input_user() -> Vec<u8> {
    [words(&[0xf21158c6]), long(5), long(1005)].concat()
}

fn channel_peer(constructor: u32, id: i64, hash: i64) -> Vec<u8> {
    [words(&[constructor]), long(id), long(hash)].concat()
}

fn revenue(amount: i64) -> Vec<u8> {
    [words(&[0x1e109708]), long(amount)].concat()
}

fn updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0,
    ])
}

fn user(id: i64) -> Value {
    json!({"kind":"user","id":id})
}

fn channel(id: i64, hash: i64, broadcast: bool, linked: Value) -> Value {
    json!({"kind":"channel","id":id,"hash":hash,"broadcast":broadcast,"linked":linked,"stars":7})
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn peers(list: Vec<Value>) -> (Value, Value) {
    done(json!({"op":"peers","peers":list}))
}

#[test]
fn revenue_is_asked_with_the_parent_chat_only_for_a_foreign_scope() {
    let ask = |scope: i64, peer: i64, silent: bool| json!({"op":"revenue","scope":scope,"peer":peer,"silent":silent});
    let own = [words(&[0x19ba4a67, 0]), input_user()].concat();
    let scoped = [
        words(&[0x19ba4a67, 1]),
        channel_peer(0x27bcbbfc, 50, 77),
        input_user(),
    ]
    .concat();
    run(
        json!({(REVENUE):[revenue(250), "REVENUE_UNAVAILABLE", revenue(0), revenue(-3)]}),
        &[REVENUE],
        vec![
            peers(vec![
                user(USER),
                channel(SCOPE, 77, true, Value::Null),
                json!({"kind":"group","id":GROUP}),
            ]),
            (ask(ME, USER, false), json!([250, 0])),
            peers(vec![user(ME)]),
            (ask(ME, USER, false), Value::Null),
            (ask(SCOPE, USER, false), json!([0, 0])),
            (ask(SCOPE, USER, false), json!([-3, 0])),
            (ask(UNKNOWN, USER, true), json!(0)),
            (ask(ME, 404, false), Value::Null),
            (ask(SCOPE, GROUP, false), Value::Null),
        ],
        json!({(REVENUE):[own, own, scoped, scoped]}),
    );
}

#[test]
fn removing_the_fee_clears_the_stored_price_even_when_the_server_refuses() {
    let add = |scope: i64, peer: i64, refund: bool, silent: bool| json!({"op":"add","scope":scope,"peer":peer,"refund":refund,"silent":silent});
    let cached = |peer: i64| json!({"op":"cached","peer":peer});
    let thread = |peer: i64| json!({"op":"thread","scope":SCOPE,"peer":peer});
    let seed_cached = |peer: i64, settings: bool| {
        done(json!({"op":"seedCached","peer":peer,"stars":10,"settings":settings}))
    };
    let own = |flags: u32| [words(&[0xfe2eda76, flags]), input_user()].concat();
    let own_for = |id: i64| {
        [
            words(&[0xfe2eda76, 0, 0xf21158c6]),
            long(id),
            long(id + 1000),
        ]
        .concat()
    };
    let scoped = |flags: u32| {
        [
            words(&[0xfe2eda76, flags]),
            channel_peer(0x27bcbbfc, 50, 77),
            input_user(),
        ]
        .concat()
    };
    let boolean = words(&[0x997275b5]);
    run(
        json!({(EXCEPTION):[boolean, "FEE_ERROR", boolean, boolean, "FEE_ERROR", boolean]}),
        &[EXCEPTION],
        vec![
            peers(vec![
                user(ME),
                user(USER),
                user(6),
                user(7),
                channel(SCOPE, 77, true, Value::Null),
            ]),
            seed_cached(USER, true),
            seed_cached(6, false),
            (cached(USER), json!({"settings":true,"stars":10})),
            (add(ME, USER, true, false), json!("done")),
            (cached(USER), json!({"settings":true,"stars":null})),
            (cached(6), json!({"settings":false,"stars":null})),
            (add(ME, 6, false, false), json!("done")),
            (cached(6), json!({"settings":true,"stars":null})),
            (add(ME, 7, false, false), json!("done")),
            (cached(7), Value::Null),
            (add(SCOPE, USER, false, false), json!("done")),
            (thread(USER), Value::Null),
            done(json!({"op":"seedThread","scope":SCOPE,"peer":USER,"removed":false})),
            (thread(USER), json!(false)),
            (add(SCOPE, USER, true, false), json!("done")),
            (thread(USER), json!(true)),
            (add(UNKNOWN, USER, true, true), json!("silent")),
            (add(ME, 404, true, true), json!("silent")),
        ],
        json!({(EXCEPTION):[own(1), own_for(6), own_for(7), scoped(2), scoped(3)]}),
    );
}

#[test]
fn restoring_the_fee_refetches_a_private_peer_and_marks_a_monoforum_thread() {
    let restore = |scope: i64, peer: i64, silent: bool| json!({"op":"reinstate","scope":scope,"peer":peer,"silent":silent});
    let thread = |peer: i64| json!({"op":"thread","scope":SCOPE,"peer":peer});
    let own = [words(&[0xfe2eda76, 4]), input_user()].concat();
    let scoped = [
        words(&[0xfe2eda76, 6]),
        channel_peer(0x27bcbbfc, 50, 77),
        input_user(),
    ]
    .concat();
    let full = [words(&[0xb60f5918]), input_user()].concat();
    let threadless = [
        words(&[0xfe2eda76, 6]),
        channel_peer(0x27bcbbfc, 50, 77),
        words(&[0xf21158c6]),
        long(6),
        long(1006),
    ]
    .concat();
    let boolean = words(&[0x997275b5]);
    run(
        json!({(EXCEPTION):[boolean, "FEE_ERROR", boolean, boolean]}),
        &[EXCEPTION, FULL_USER],
        vec![
            peers(vec![
                user(ME),
                user(USER),
                user(6),
                channel(SCOPE, 77, true, Value::Null),
            ]),
            done(json!({"op":"seedThread","scope":SCOPE,"peer":USER,"removed":true})),
            (restore(ME, USER, false), json!("done")),
            (json!({"op":"awaitRequest","method":FULL_USER}), json!(true)),
            (thread(USER), json!(true)),
            (restore(SCOPE, USER, false), json!("done")),
            (thread(USER), json!(false)),
            (restore(SCOPE, USER, false), json!("done")),
            (restore(SCOPE, 6, false), json!("done")),
            (thread(6), Value::Null),
            (restore(UNKNOWN, USER, true), json!("silent")),
            (restore(SCOPE, 404, true), json!("silent")),
        ],
        json!({(EXCEPTION):[own, scoped, scoped, threadless], (FULL_USER):[full]}),
    );
}

#[test]
fn channel_price_updates_the_channel_and_its_monoforum_before_the_server_answers() {
    let price = |peer: i64, stars: Value, allowed: bool| {
        (
            json!({"op":"price","peer":peer,"stars":stars,"allowed":allowed}),
            json!("done"),
        )
    };
    let state = |peer: i64, flags: Value, stars: Value| {
        (
            json!({"op":"channel","peer":peer}),
            json!({"flags":flags,"stars":stars}),
        )
    };
    let request = |flags: u32, id: i64, hash: i64, stars: i64| {
        [
            words(&[0x4b12327b, flags]),
            channel_peer(0xf35aec28, id, hash),
            long(stars),
        ]
        .concat()
    };
    run(
        json!({(PRICE):[updates(), updates(), updates(), "PRICE_INVALID", updates(), updates()]}),
        &[PRICE],
        vec![
            peers(vec![
                channel(BROADCAST, 600, true, json!(MONOFORUM)),
                channel(MONOFORUM, 610, false, json!(BROADCAST)),
                channel(PLAIN, 620, true, Value::Null),
                channel(SUPERGROUP, 630, false, Value::Null),
                json!({"kind":"group","id":GROUP}),
            ]),
            price(UNKNOWN, json!(5), true),
            price(GROUP, json!(5), true),
            state(MONOFORUM, Value::Null, json!(7)),
            price(BROADCAST, Value::Null, true),
            state(BROADCAST, json!(8), json!(7)),
            state(MONOFORUM, Value::Null, json!(0)),
            price(BROADCAST, json!(25), true),
            state(MONOFORUM, Value::Null, json!(25)),
            price(BROADCAST, json!(30), false),
            state(BROADCAST, json!(0), json!(7)),
            state(MONOFORUM, Value::Null, json!(30)),
            price(BROADCAST, Value::Null, false),
            state(MONOFORUM, Value::Null, Value::Null),
            price(PLAIN, json!(3), true),
            state(PLAIN, json!(8), json!(7)),
            price(SUPERGROUP, json!(4), false),
            state(SUPERGROUP, Value::Null, json!(7)),
        ],
        json!({(PRICE):[
            request(1, 60, 600, 0),
            request(1, 60, 600, 25),
            request(0, 60, 600, 30),
            request(0, 60, 600, 0),
            request(1, 62, 620, 3),
            request(0, 63, 630, 4),
        ]}),
    );
}

#[test]
fn postponed_sends_commit_once_per_started_operation() {
    let pend = |peer: i64, id: i32, random: Value| {
        done(json!({"op":"pend","peer":peer,"id":id,"random":random}))
    };
    let actions = |entries: Value| {
        (
            json!({"op":"actions","count":entries.as_array().unwrap().len()}),
            entries,
        )
    };
    let force = |peer: i64| (json!({"op":"force","peer":peer}), json!("done"));
    let commits = |list: Value| {
        (
            json!({"op":"commits","count":list.as_array().unwrap().len()}),
            list,
        )
    };
    let start = done(json!({"op":"startWorker"}));
    let stop = done(json!({"op":"stopWorker"}));
    let compare = |second: Value, equal: bool| {
        (
            json!({"op":"compare","first":1,"second":second}),
            json!(equal),
        )
    };
    run(
        json!({}),
        &[],
        vec![
            compare(json!(1), true),
            compare(json!(2), false),
            compare(Value::Null, false),
            pend(6, 1, json!(21)),
            start.clone(),
            actions(json!([[6, 1, 21]])),
            pend(6, 1, json!(22)),
            actions(json!([[6, 1, 22]])),
            force(6),
            commits(json!([[6, 1]])),
            actions(json!([])),
            pend(5, 1, json!(11)),
            pend(5, 2, json!(12)),
            actions(json!([[5, 1, 11], [5, 2, 12]])),
            force(5),
            commits(json!([[5, 1], [5, 1]])),
            actions(json!([[5, 2, 12]])),
            force(5),
            commits(json!([[5, 2]])),
            actions(json!([])),
            pend(7, 1, json!(31)),
            pend(8, 1, json!(41)),
            stop,
            force(8),
            force(7),
            commits(json!([[7, 1]])),
            actions(json!([[8, 1, 41]])),
            start,
            pend(9, 1, Value::Null),
            actions(json!([[8, 1, 41]])),
            commits(json!([])),
        ],
        json!({}),
    );
}
