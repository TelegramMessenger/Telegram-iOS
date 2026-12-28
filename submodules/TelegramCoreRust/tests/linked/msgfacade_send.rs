use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const USER: i64 = 301;
const BOT: i64 = 302;
const MEMBER: i64 = 303;
const GROUP_ID: i64 = 401;
const GROUP: i64 = (2 << 32) + GROUP_ID;
const FORUM_ID: i64 = 402;
const FORUM: i64 = (2 << 32) + FORUM_ID;
const SECRET: i64 = (3 << 32) + 7;
const BOOL_TRUE: u32 = 0x997275b5;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn user_peer(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn forum_peer() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(FORUM_ID), long(FORUM_ID + 2000)])
}

fn user(id: i64) -> Value {
    json!({"id":id,"kind":"user"})
}

fn bot() -> Value {
    json!({"id":BOT,"kind":"bot"})
}

fn group() -> Value {
    json!({"id":GROUP,"kind":"group"})
}

fn done() -> Value {
    json!({"values":[],"end":"done"})
}

fn value(value: Value) -> Value {
    json!({"values":[value],"end":"done"})
}

fn failed(error: &str) -> Value {
    json!({"values":[],"end":error})
}

fn pending() -> Value {
    json!({"values":[],"end":"pending"})
}

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
}

fn case(replies: Value, steps: Vec<Value>, trace: Vec<Value>, payloads: Value) -> Case {
    Case {
        replies,
        steps,
        trace,
        payloads,
    }
}

fn run(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|case| {
            json!({"replies":case.replies,"steps":case.steps,
                "methods":case.payloads.as_object().unwrap().keys().collect::<Vec<_>>()})
        })
        .collect();
    let actual = crate::common::batch("linked-msgfacade_send", &inputs);
    for (index, (actual, case)) in actual.into_iter().zip(cases).enumerate() {
        assert_eq!(
            actual,
            json!({"trace":case.trace,"payloads":case.payloads}),
            "case {index}"
        );
    }
}

#[test]
fn outgoing_content_is_stored_with_its_options() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(ME), user(USER), bot()]]),
            json!(["enqueue", {"peer":USER,"content":"text","text":"a","entities":[[0,1]],"silent":1,"stars":5,"reply":3}]),
            json!(["enqueue", {"peer":USER,"content":"file"}]),
            json!(["enqueue", {"peer":USER,"content":"context","bot":BOT,"query":11,"text":"c"}]),
            json!(["enqueue", {"peer":USER,"content":"prepared","bot":BOT,"query":12,"text":"d"}]),
            json!(["sent", USER, 4]),
            json!(["enqueue", {"peer":USER,"content":"text","text":"later","schedule":2000000000}]),
            json!(["sent", USER, 1, 4]),
            json!(["enqueue", {"peer":USER,"content":"context","bot":BOT,"query":13}]),
        ],
        vec![
            value(json!([true])),
            value(json!([true])),
            value(json!([true])),
            value(json!([true])),
            json!([
                ["", [], ["file"], null],
                [
                    "a",
                    ["entities 0-1", "muted", "reply 3", "stars 5 false"],
                    [],
                    null
                ],
                ["c", ["result 11 r11 true"], [], null],
                ["d", ["result 12 r12 true"], [], null],
            ]),
            value(json!([true])),
            json!([["later", ["schedule 2000000000"], [], null]]),
            done(),
        ],
        json!({}),
    )]);
}

#[test]
fn a_chat_context_result_becomes_a_message_only_when_it_has_content() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(ME), user(USER), bot()]]),
            json!(["outgoing", USER, BOT, 14, 9, "t"]),
            json!(["outgoing", USER, BOT, 15, null, null]),
            json!(["contextEnqueue", USER, BOT, 16, null, null]),
            json!(["contextEnqueue", USER, BOT, 17, null, "e"]),
            json!(["sent", USER, 1]),
        ],
        vec![
            json!([
                "t",
                ["muted", "result 14 r14 false", "stars 3 true", "via 302"],
                true,
                9,
                9
            ]),
            json!(null),
            json!(false),
            json!(true),
            json!([["e", ["result 17 r17 false", "via 302"], [], null]]),
        ],
        json!({}),
    )]);
}

#[test]
fn reactions_and_star_reactions_are_queued_on_the_stored_message() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(ME), user(USER), user(MEMBER)]]),
            json!(["rows", [{"peer":USER,"id":10}]]),
            json!(["react", "set", USER, 10, ["a"], ["a"]]),
            json!(["react", "add", USER, 10, ["b"], ["a"]]),
            json!(["react", "set", USER, 10, ["b"], ["b"]]),
            json!(["react", "set", USER, 10, [], []]),
            json!(["stars", USER, 10, 2, null]),
            json!(["pendingStars", USER, 10]),
            json!(["stars", USER, 10, 3, "anonymous"]),
            json!(["stars", USER, 10, 1, null]),
            json!(["pendingStars", USER, 10]),
            json!(["forceStars", USER, 10]),
            json!(["forcePaid", USER]),
            json!(["cancelStars", USER, 10]),
            json!(["pendingStars", USER, 10]),
            json!(["stars", USER, 10, 4, MEMBER]),
        ],
        vec![
            json!(["a"]),
            json!(["a"]),
            json!(["b"]),
            json!([]),
            value(json!("default")),
            json!([[2, "default"], true]),
            value(json!("anonymous")),
            value(json!("anonymous")),
            json!([[6, "anonymous"], true]),
            json!([null, false]),
            value(json!("peer 303")),
        ],
        json!({}),
    )]);
}

#[test]
fn reaction_refetch_and_paid_privacy_reach_the_server_for_cloud_messages() {
    let refetch = join(&[
        words(&[0x8bba90e6]),
        user_peer(USER),
        vector(&[words(&[10])]),
    ]);
    let privacy = join(&[
        words(&[0x435885b5]),
        user_peer(USER),
        words(&[10, 0x1f0c1ad9]),
    ]);
    run(vec![case(
        json!({"messages.getMessagesReactions":["MSG_ID_INVALID"],
            "messages.togglePaidReactionPrivacy":[words(&[BOOL_TRUE])]}),
        vec![
            json!(["peers", [user(ME), user(USER)]]),
            json!(["rows", [{"peer":USER,"id":10}]]),
            json!(["refresh", USER, 10, 0]),
            json!(["refresh", USER, 10, 1]),
            json!(["privacy", USER, 10, "anonymous"]),
        ],
        vec![done(), done(), done(), json!("anonymous")],
        json!({"messages.getMessagesReactions":[refetch],
            "messages.togglePaidReactionPrivacy":[privacy]}),
    )]);
}

#[test]
fn hashtags_live_locations_and_read_dates_are_answered_from_their_sources() {
    let read_date = join(&[words(&[0x8c4bfe5d]), user_peer(USER), words(&[10])]);
    let prepared = join(&[words(&[0x857ebdb8]), input_user(BOT), text("id1")]);
    let download = join(&[words(&[0x50077589]), input_user(BOT), text("f"), text("u")]);
    run(vec![case(
        json!({"messages.getOutboxReadDate":[words(&[0x3bb842ac, 555])],
            "messages.getPreparedInlineMessage":["ID_INVALID"],
            "bots.checkDownloadFileParams":[words(&[BOOL_TRUE])]}),
        vec![
            json!(["peers", [user(ME), user(USER), user(MEMBER), bot()]]),
            json!(["seedHashtags", ["a", "b"]]),
            json!(["hashtags"]),
            json!(["removeHashtag", "b"]),
            json!(["hashtags"]),
            json!(["rows", [
                {"peer":SECRET,"id":1,"author":USER,"live":i32::MAX,"tags":64},
                {"peer":SECRET,"id":2,"author":USER,"live":60,"tags":64},
                {"peer":SECRET,"id":3,"author":USER}
            ]]),
            json!(["liveLocations", SECRET]),
            json!(["readStats", USER, 10]),
            json!(["prepared", BOT, "id1"]),
            json!(["prepared", 999, "id1"]),
            json!(["download", BOT, "a/b", "u"]),
            json!(["download", BOT, "f", "u"]),
            json!(["ads", USER]),
        ],
        vec![
            json!(["b", "a"]),
            value(json!("value")),
            json!(["a"]),
            value(json!([ME, [1]])),
            value(json!([0, [USER], [[USER, 555]]])),
            value(json!(null)),
            value(json!(null)),
            value(json!(false)),
            value(json!(true)),
            json!([null, 0, null, null]),
        ],
        json!({"messages.getOutboxReadDate":[read_date],
            "messages.getPreparedInlineMessage":[prepared],
            "bots.checkDownloadFileParams":[download]}),
    )]);
}

#[test]
fn a_reaction_list_asks_for_the_first_fifty() {
    let list = join(&[words(&[0x461b3f48, 0]), user_peer(USER), words(&[10, 50])]);
    run(vec![case(
        json!({"messages.getMessageReactionsList":["MSG_ID_INVALID"]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["rows", [{"peer":USER,"id":10,"reactions":["a"]}]]),
            json!(["reactionList", USER, 10]),
        ],
        vec![json!([0, 0, false])],
        json!({"messages.getMessageReactionsList":[list]}),
    )]);
}

#[test]
fn unread_marks_toggle_and_mark_all_read_clears_the_count() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(ME), user(MEMBER)]]),
            json!(["rows", [{"peer":MEMBER,"id":2,"flags":4},{"peer":MEMBER,"id":3,"flags":4,"date":101}]]),
            json!(["unreadSeed", MEMBER, 2]),
            json!(["readState", MEMBER]),
            json!(["markAllRead"]),
            json!(["readState", MEMBER]),
            json!(["toggleUnread", [MEMBER], null]),
            json!(["readState", MEMBER]),
            json!(["toggleUnread", [MEMBER], 0]),
            json!(["readState", MEMBER]),
        ],
        vec![
            json!([2, false]),
            done(),
            json!([0, false]),
            done(),
            json!([0, true]),
            done(),
            json!([0, false]),
        ],
        json!({}),
    )]);
}

#[test]
fn forum_topic_pages_and_searches_name_their_filters() {
    let page = join(&[
        words(&[0xc68c219a, 7]),
        forum_peer(),
        text("q"),
        long(5),
        words(&[BOOL_TRUE, 0, 0, 0, 9]),
    ]);
    let search = join(&[
        words(&[0xc68c219a, 1]),
        forum_peer(),
        text("s"),
        words(&[0, 0, 0, 100]),
    ]);
    run(vec![case(
        json!({"messages.getForumTopics":["BOT_FORUM_FILTER_NOT_SUPPORTED","CHANNEL_INVALID"]}),
        vec![
            json!(["peers", [{"id":FORUM,"kind":"forum"}, group()]]),
            json!(["forumTopics", FORUM, "q", 5, 1]),
            json!(["forumTopics", GROUP, null, null, null]),
            json!(["searchTopics", FORUM, "s"]),
        ],
        vec![
            failed("botForumFilterNotSupported"),
            failed("invalidPeer"),
            value(json!(0)),
        ],
        json!({"messages.getForumTopics":[page, search]}),
    )]);
}

#[test]
fn fact_checks_and_widget_queries_send_the_message_and_data() {
    let edit = join(&[
        words(&[0x589ee75]),
        user_peer(USER),
        words(&[10, 0x751f3146]),
        text("f"),
        vector(&[]),
    ]);
    let delete = join(&[words(&[0xd1da940c]), user_peer(USER), words(&[10])]);
    let get = join(&[
        words(&[0xb9cdc5ee]),
        user_peer(USER),
        vector(&[words(&[10])]),
    ]);
    let query = |flags: u32| {
        join(&[
            words(&[0x5c550579]),
            user_peer(USER),
            words(&[10, 0x16d8cf0b, flags]),
            text("d"),
        ])
    };
    let answer = join(&[words(&[0x95b73023, 1]), text("ok")]);
    run(vec![case(
        json!({"messages.editFactCheck":["CHAT_ADMIN_REQUIRED"],
            "messages.deleteFactCheck":["CHAT_ADMIN_REQUIRED"],
            "messages.getFactCheck":["MSG_ID_INVALID"],
            "messages.getBotWidgetQueryAnswer":[answer, "BOT_RESPONSE_TIMEOUT"]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["factEdit", USER, 10, "f"]),
            json!(["factDelete", USER, 10]),
            json!(["factGet", USER, 10]),
            json!(["factGet", 999, 10]),
            json!(["widgetAnswer", USER, 10, "d", 0]),
            json!(["widgetAnswer", USER, 10, "d", 1]),
            json!(["widgetPoll", USER, 10]),
            json!(["counters", USER, null]),
            json!(["counters", USER, 5]),
        ],
        vec![
            done(),
            done(),
            done(),
            pending(),
            value(json!("ok")),
            failed("failed"),
            pending(),
            pending(),
            pending(),
        ],
        json!({"messages.editFactCheck":[edit],"messages.deleteFactCheck":[delete],
            "messages.getFactCheck":[get],
            "messages.getBotWidgetQueryAnswer":[query(0), query(1)]}),
    )]);
}

#[test]
fn local_widget_posts_read_metric_lines_and_search_quota_equality() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(ME), user(USER)]]),
            json!(["localWidgets", USER, ["c"]]),
            json!(["sent", USER, 1]),
            json!(["metric", USER, 10, 5]),
            json!(["metric", USER, 10, null]),
            json!([
                "postSearch",
                [
                    [1, 2, 3, null],
                    [1, 2, 3, null],
                    [9, 2, 3, null],
                    [1, 9, 3, null],
                    [1, 2, 9, null],
                    [1, 2, 3, 9]
                ]
            ]),
        ],
        vec![
            value(json!(1)),
            json!([["c", [], ["other"], null]]),
            json!("301:10 1000/500ms 500/250‰ - -#0 - @5"),
            json!("301:10 1000/500ms 500/250‰ - -#0 - @-"),
            json!([true, true, false, false, false, false]),
        ],
        json!({}),
    )]);
}
