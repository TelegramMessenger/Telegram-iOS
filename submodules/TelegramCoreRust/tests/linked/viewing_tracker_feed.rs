use serde_json::{json, Value};

const BY_ID: &str = "messages.getMessages";
const CHANNEL_BY_ID: &str = "channels.getMessages";
const QUICK: &str = "messages.getQuickReplyMessages";
const POLL: &str = "messages.getPollResults";
const VIEWS: &str = "messages.getMessagesViews";
const REACTIONS: &str = "messages.getMessagesReactions";
const READ: &str = "messages.readMessageContents";
const CHANNEL_READ: &str = "channels.readMessageContents";
const EXTENDED: &str = "messages.getExtendedMedia";
const FULL_CHANNEL: &str = "channels.getFullChannel";
const SEARCH: &str = "messages.search";
const DIFFERENCE: &str = "updates.getChannelDifference";
const ACCOUNT_DIFFERENCE: &str = "updates.getDifference";
const USER: i64 = 5;
const SECOND: i64 = 6;
const HIDDEN: i64 = 8;
const MISSING: i64 = 404;
const CHANNEL: i64 = (2_i64 << 32) | 50;
const LOCKED: i64 = (2_i64 << 32) | 60;
const SECRET: i64 = (3_i64 << 32) | 4;
const QUICK_CLOUD: i32 = 5;
const DATE: u32 = 1_700_000_000;

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let methods = [
        BY_ID,
        CHANNEL_BY_ID,
        QUICK,
        POLL,
        VIEWS,
        REACTIONS,
        READ,
        CHANNEL_READ,
        EXTENDED,
        FULL_CHANNEL,
        SEARCH,
        DIFFERENCE,
        ACCOUNT_DIFFERENCE,
    ];
    let inputs = [json!({"steps": steps, "replies": replies, "methods": methods})];
    let actual = crate::common::batch("linked-viewing_tracker_feed", &inputs)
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

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn text(value: &str) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn ids(numbers: &[u32]) -> Vec<u8> {
    let items: Vec<_> = numbers.iter().map(|id| words(&[*id])).collect();
    vector(&items)
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn input_peer_channel() -> Vec<u8> {
    [words(&[0x27bcbbfc]), long(50), long(77)].concat()
}

fn input_channel() -> Vec<u8> {
    [words(&[0xf35aec28]), long(50), long(77)].concat()
}

fn peer_user(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn peer_channel() -> Vec<u8> {
    [words(&[0xa2a5371e]), long(50)].concat()
}

fn web_page(id: i64) -> Vec<u8> {
    [
        words(&[0xe89c45b2, 0]),
        long(id),
        text("u"),
        text("u"),
        words(&[0]),
    ]
    .concat()
}

fn api_message(id: u32, peer: Vec<u8>, body: &str, page: Option<i64>) -> Vec<u8> {
    let flags = if page.is_some() { 1 << 9 } else { 0 };
    let mut bytes = [
        words(&[0xf901a47e, flags, 0, id]),
        peer,
        words(&[DATE]),
        text(body),
    ]
    .concat();
    if let Some(page) = page {
        bytes.extend(words(&[0xddf10c3b, 0]));
        bytes.extend(web_page(page));
    }
    bytes
}

fn lists(items: &[Vec<u8>]) -> Vec<u8> {
    [vector(items), vector(&[]), vector(&[]), vector(&[])].concat()
}

fn slice(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x5f206716, 0, 1]), lists(items)].concat()
}

fn channel_messages(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0xc776ba4e, 0, 1, 1]), lists(items)].concat()
}

fn not_modified() -> Vec<u8> {
    words(&[0x74535f21, 1])
}

fn updates(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        words(&[0, 0]),
    ]
    .concat()
}

fn message_views(record: Vec<u8>) -> Vec<u8> {
    [
        words(&[0xb6c4f543]),
        vector(&[[words(&[0x455b853d]), record].concat()]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn peers(step: Value) -> (Value, Value) {
    let mut step = step;
    step["op"] = json!("peers");
    done(step)
}

fn seed(messages: Value) -> (Value, Value) {
    done(json!({"op":"seed","messages":messages}))
}

fn at(peer: i64, id: i64) -> Value {
    json!({"peer":peer,"id":id})
}

fn act(op: &str, ids: Value) -> (Value, Value) {
    done(json!({"op":op,"ids":ids}))
}

fn views(id: i64, client: i64) -> (Value, Value) {
    done(json!({"op":"views","ids":[at(CHANNEL, id)],"client":client}))
}

fn row(peer: i64, id: i64, field: &str, expected: Value) -> (Value, Value) {
    (
        json!({"op":"row","peer":peer,"id":id,"field":field,"until":expected}),
        expected,
    )
}

fn open(name: &str, peer: i64, keeps_chat_state: bool) -> (Value, Value) {
    (
        json!({"op":"open","name":name,"peer":peer}),
        json!(keeps_chat_state),
    )
}

fn close(name: &str) -> (Value, Value) {
    done(json!({"op":"close","name":name}))
}

fn requested(method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"await","method":method,"count":count}),
        json!(true),
    )
}

fn after(seconds: f64, method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"idle","method":method,"seconds":seconds}),
        json!(count),
    )
}

#[test]
fn chats_that_cannot_be_addressed_are_never_asked_about_their_messages() {
    let unaddressable = || json!([at(HIDDEN, 1), at(LOCKED, 3), at(MISSING, 5)]);
    run(
        json!({}),
        vec![
            peers(json!({"users":[USER],"hidden":[HIDDEN],"locked":[LOCKED]})),
            seed(json!([
                {"peer":HIDDEN,"id":1,"media":[{"kind":"pending","page":11,"url":"u"}]},
                {"peer":HIDDEN,"id":2,"media":[{"kind":"poll","poll":31}]},
                {"peer":LOCKED,"id":3,"media":[{"kind":"pending","page":13,"url":"u"}]}
            ])),
            open("h", HIDDEN, false),
            open("l", LOCKED, true),
            act("live", unaddressable()),
            act("extended", unaddressable()),
            act("reactions", unaddressable()),
            act("unsupported", json!([at(LOCKED, 3), at(MISSING, 5)])),
            act("stickers", json!([at(HIDDEN, 1)])),
            done(json!({"op":"views","ids":[at(HIDDEN, 1)],"client":1})),
            done(json!({"op":"views","ids":[at(LOCKED, 3)],"client":1})),
            after(1.5, BY_ID, 0),
            after(0.0, CHANNEL_BY_ID, 0),
            after(0.0, POLL, 0),
            after(0.0, READ, 0),
            after(0.0, CHANNEL_READ, 0),
            after(0.0, EXTENDED, 0),
            after(0.0, REACTIONS, 0),
            after(0.0, VIEWS, 0),
        ],
    );
}

#[test]
fn view_counts_are_asked_again_for_a_newer_client_or_after_half_a_minute() {
    let comments = (2_i64 << 32) | 73;
    let counted = message_views(words(&[1, 10]));
    let discussed = message_views(
        [
            words(&[5, 10, 0x83d60fc2, 13, 3, 1]),
            long(73),
            words(&[40, 7]),
        ]
        .concat(),
    );
    let replied = message_views(words(&[4, 0x83d60fc2, 0, 5, 1]));
    let requests = run(
        json!({VIEWS: ["MSG_ID_INVALID", counted, discussed, replied]}),
        vec![
            peers(json!({"channels":[CHANNEL]})),
            seed(json!([
                {"peer":CHANNEL,"id":1,"views":3},
                {"peer":CHANNEL,"id":2,"views":3,"thread":1},
                {"peer":CHANNEL,"id":3,"thread":1}
            ])),
            views(1, 1),
            requested(VIEWS, 1),
            views(1, 1),
            after(0.5, VIEWS, 1),
            row(CHANNEL, 1, "views", json!(3)),
            views(1, 2),
            requested(VIEWS, 2),
            row(CHANNEL, 1, "views", json!(10)),
            views(2, 1),
            requested(VIEWS, 3),
            row(
                CHANNEL,
                2,
                "thread",
                json!({"count":3,"users":[],"comments":comments,"max":40,"read":7}),
            ),
            row(CHANNEL, 2, "views", json!(10)),
            views(3, 1),
            requested(VIEWS, 4),
            row(
                CHANNEL,
                3,
                "thread",
                json!({"count":5,"users":[],"comments":null,"max":null,"read":null}),
            ),
            views(2, 1),
            after(31.0, VIEWS, 4),
            views(2, 1),
            requested(VIEWS, 5),
        ],
    );
    let ask = |id: u32| {
        [
            words(&[0x5784d3e1]),
            input_peer_channel(),
            ids(&[id]),
            words(&[0x997275b5]),
        ]
        .concat()
    };
    assert_eq!(
        requests[VIEWS],
        json!([ask(1), ask(1), ask(2), ask(3), ask(2)])
    );
}

#[test]
fn a_live_location_seen_in_a_channel_is_marked_through_the_channel() {
    let requests = run(
        json!({CHANNEL_READ: ["CHANNEL_PRIVATE", words(&[0x997275b5])]}),
        vec![
            peers(json!({"users":[USER],"channels":[CHANNEL]})),
            act("live", json!([at(CHANNEL, 1)])),
            requested(CHANNEL_READ, 1),
            act("live", json!([at(CHANNEL, 1)])),
            after(0.5, CHANNEL_READ, 1),
            act("live", json!([at(CHANNEL, 2)])),
            requested(CHANNEL_READ, 2),
            act("live", json!([at(USER, 3)])),
            requested(READ, 1),
        ],
    );
    let channel = |id: u32| [words(&[0xeab5dc38]), input_channel(), ids(&[id])].concat();
    assert_eq!(requests[CHANNEL_READ], json!([channel(1), channel(2)]));
    let user = [words(&[0x36a73f77]), ids(&[3])].concat();
    assert_eq!(requests[READ], json!([user]));
}

#[test]
fn a_channel_update_in_an_answer_refreshes_its_cached_data_again() {
    let changed = updates(&[[words(&[0x635b4c09]), long(50)].concat()]);
    let difference = words(&[0x5d75a138, 2, 0]);
    let requests = run(
        json!({EXTENDED: [changed], ACCOUNT_DIFFERENCE: [difference]}),
        vec![
            peers(json!({"channels":[CHANNEL]})),
            done(json!({"op":"authorize"})),
            done(json!({"op":"launch"})),
            requested(ACCOUNT_DIFFERENCE, 1),
            done(json!({"op":"profile","name":"p","peer":CHANNEL})),
            requested(FULL_CHANNEL, 1),
            act("extended", json!([at(CHANNEL, 1)])),
            requested(EXTENDED, 1),
            requested(FULL_CHANNEL, 2),
        ],
    );
    let ask = [words(&[0x84f80814]), input_peer_channel(), ids(&[1])].concat();
    assert_eq!(requests[EXTENDED], json!([ask]));
}

#[test]
fn unsupported_messages_are_replaced_from_every_answer_shape_and_kept_on_errors() {
    let empty = words(&[0x90a6ca84, 0, 2]);
    let in_channel =
        channel_messages(&[empty, api_message(1, peer_channel(), "from channel", None)]);
    let sliced = slice(&[api_message(1, peer_user(USER), "from slice", None)]);
    let requests = run(
        json!({CHANNEL_BY_ID: [in_channel], BY_ID: [sliced, "MSG_ID_INVALID"]}),
        vec![
            peers(json!({"users":[USER, SECOND],"channels":[CHANNEL],"secret":[SECRET]})),
            seed(json!([
                {"peer":CHANNEL,"id":1},
                {"peer":USER,"id":1},
                {"peer":SECOND,"id":1}
            ])),
            act("unsupported", json!([at(CHANNEL, 1)])),
            requested(CHANNEL_BY_ID, 1),
            row(CHANNEL, 1, "text", json!("from channel")),
            act("unsupported", json!([at(USER, 1)])),
            requested(BY_ID, 1),
            row(USER, 1, "text", json!("from slice")),
            act("unsupported", json!([at(SECOND, 1)])),
            requested(BY_ID, 2),
            act(
                "unsupported",
                json!([{"peer":USER,"namespace":QUICK_CLOUD,"id":9}]),
            ),
            act("unsupported", json!([at(SECRET, 1)])),
            after(0.8, BY_ID, 2),
            after(0.0, QUICK, 0),
            after(0.0, CHANNEL_BY_ID, 1),
            row(SECOND, 1, "text", json!("m")),
        ],
    );
    let ask = [words(&[0x63c66506]), vector(&[words(&[0xa676a322, 1])])].concat();
    assert_eq!(requests[BY_ID], json!([ask.clone(), ask]));
}

#[test]
fn a_reaction_refresh_applies_only_the_reaction_updates_it_is_answered_with() {
    let outbox = [words(&[0x2f2f21bf]), peer_user(USER), words(&[1, 1, 1])].concat();
    let counted = [words(&[0xa3d1cb80, 0, 0x1b2286b8]), text("👍"), words(&[2])].concat();
    let reacted = [
        words(&[0x1e297bfa, 0]),
        peer_user(USER),
        words(&[7, 0x0a339f0b, 0]),
        vector(&[counted]),
    ]
    .concat();
    let requests = run(
        json!({REACTIONS: [updates(&[outbox, reacted])]}),
        vec![
            peers(json!({"users":[USER]})),
            seed(json!([{"peer":USER,"id":7}])),
            act("reactions", json!([at(USER, 7)])),
            row(USER, 7, "reactions", json!([2])),
        ],
    );
    let ask = [words(&[0x8bba90e6]), input_user(USER), ids(&[7])].concat();
    assert_eq!(requests[REACTIONS], json!([ask]));
}

#[test]
fn a_poll_shown_twice_is_polled_until_the_last_view_leaves() {
    let requests = run(
        json!({}),
        vec![
            peers(json!({"users":[USER]})),
            seed(json!([{"peer":USER,"id":1,"media":[{"kind":"poll","poll":31}]}])),
            open("a", USER, false),
            open("b", USER, false),
            requested(POLL, 1),
            close("a"),
            open("c", USER, false),
            after(0.8, POLL, 1),
            close("b"),
            close("c"),
            open("d", USER, false),
            requested(POLL, 2),
        ],
    );
    let ask = [words(&[0xeda3e33b]), input_user(USER), words(&[1]), long(0)].concat();
    assert_eq!(requests[POLL], json!([ask.clone(), ask]));
}

#[test]
fn a_preview_refetch_accepts_every_answer_shape_and_keeps_an_unchanged_one_pending() {
    let sliced = slice(&[api_message(1, peer_user(USER), "m", Some(11))]);
    let in_channel = channel_messages(&[api_message(3, peer_channel(), "m", Some(13))]);
    run(
        json!({BY_ID: [sliced, not_modified()], CHANNEL_BY_ID: [in_channel]}),
        vec![
            peers(json!({"users":[USER, SECOND],"channels":[CHANNEL]})),
            seed(json!([
                {"peer":USER,"id":1,"media":[{"kind":"pending","page":11,"url":"u"}]},
                {"peer":SECOND,"id":2,"media":[{"kind":"pending","page":12,"url":"u"}]},
                {"peer":CHANNEL,"id":3,"media":[{"kind":"pending","page":13,"url":"u"}]}
            ])),
            open("a", USER, false),
            requested(BY_ID, 1),
            row(USER, 1, "media", json!(["page 11"])),
            open("b", SECOND, false),
            requested(BY_ID, 2),
            after(0.8, BY_ID, 2),
            row(SECOND, 2, "media", json!(["pending 12"])),
            open("c", CHANNEL, true),
            requested(CHANNEL_BY_ID, 1),
            row(CHANNEL, 3, "media", json!(["page 13"])),
        ],
    );
}

#[test]
fn a_thread_view_keeps_the_chat_state_only_in_a_channel() {
    let thread = |name: &str, peer: i64, keeps: bool| {
        (
            json!({"op":"thread","name":name,"peer":peer,"topic":1}),
            json!(keeps),
        )
    };
    run(
        json!({}),
        vec![
            peers(json!({"users":[USER],"channels":[CHANNEL]})),
            thread("c", CHANNEL, true),
            thread("u", USER, false),
            close("c"),
            close("u"),
            (json!({"op":"preload","name":"p"}), json!(0)),
        ],
    );
}

#[test]
fn a_call_history_gap_answered_as_unchanged_is_closed() {
    let calls = |name: &str| (json!({"op":"calls","name":name,"holes":0}), json!(0));
    run(
        json!({SEARCH: [not_modified()]}),
        vec![
            calls("a"),
            requested(SEARCH, 1),
            calls("b"),
            after(0.5, SEARCH, 1),
        ],
    );
}

#[test]
fn a_call_history_gap_the_answer_leaves_open_is_asked_again_only_after_it_left_the_screen() {
    let same_gap = slice(&[api_message(10, peer_user(USER), "m", None)]);
    let calls = |name: &str| (json!({"op":"calls","name":name,"holes":0}), json!(0));
    let requests = run(
        json!({SEARCH: [same_gap]}),
        vec![
            peers(json!({"users":[USER]})),
            done(json!({"op":"callHole","peer":USER,"id":10,"date":DATE})),
            calls("a"),
            requested(SEARCH, 1),
            after(1.0, SEARCH, 1),
            calls("b"),
            after(0.5, SEARCH, 1),
            close("a"),
            close("b"),
            calls("c"),
            requested(SEARCH, 2),
        ],
    );
    let ask = [
        words(&[0x29ee847a, 0, 0x7f3b18ea, 0, 0x80c99768, 0, 0, DATE]),
        words(&[0, 0, 100, 10, 0]),
        long(0),
    ]
    .concat();
    assert_eq!(requests[SEARCH], json!([ask.clone(), ask]));
}

#[test]
fn a_channel_polled_successfully_is_not_cleared_when_opened() {
    let empty = words(&[0x3e11affb, 3, 1, 30]);
    run(
        json!({DIFFERENCE: [empty]}),
        vec![
            peers(json!({"outside":[CHANNEL]})),
            seed(json!([{"peer":CHANNEL,"id":1}])),
            done(json!({"op":"authorize"})),
            done(json!({"op":"channelState","peer":CHANNEL,"pts":1})),
            done(json!({"op":"poll","name":"p","peer":CHANNEL})),
            requested(DIFFERENCE, 1),
            after(1.0, DIFFERENCE, 1),
            open("a", CHANNEL, true),
            (json!({"op":"forgotten"}), json!([])),
        ],
    );
}
