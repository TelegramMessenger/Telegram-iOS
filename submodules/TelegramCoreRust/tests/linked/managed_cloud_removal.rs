use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SCHEDULED: &str = "messages.deleteScheduledMessages";
const QUICK: &str = "messages.deleteQuickReplyMessages";
const CHANNEL_DELETE: &str = "channels.deleteMessages";
const DELETE: &str = "messages.deleteMessages";
const DELETE_CHANNEL: &str = "channels.deleteChannel";
const LEAVE: &str = "channels.leaveChannel";
const SPAM: &str = "messages.reportSpam";
const DELETE_CHAT: &str = "messages.deleteChat";
const DELETE_CHAT_USER: &str = "messages.deleteChatUser";
const HISTORY: &str = "messages.deleteHistory";
const SHORTCUT: &str = "messages.deleteQuickReplyShortcut";
const SAVED: &str = "messages.deleteSavedHistory";
const TOPIC: &str = "messages.deleteTopicHistory";
const CHANNEL_HISTORY: &str = "channels.deleteHistory";
const DIFFERENCE: &str = "updates.getDifference";
const MAX: u32 = 0x7fffffff;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn ints(ids: impl IntoIterator<Item = u32>) -> Bytes {
    let ids: Vec<_> = ids.into_iter().map(|id| words(&[id])).collect();
    vector(&ids)
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn user(id: i64) -> Value {
    json!(["user", id])
}
fn group(id: i64) -> Value {
    json!(["group", id])
}
fn channel(id: i64) -> Value {
    json!(["channel", id])
}
fn bare(id: i64) -> Value {
    json!(["bare", id])
}
fn mono(id: i64) -> Value {
    json!(["mono", id])
}
fn secret(id: i64) -> Value {
    json!(["secret", id])
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn input_group(id: i64) -> Bytes {
    [words(&[0x35a95cb9]), long(id)].concat()
}
fn input_channel_peer(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn input_channel(id: i64) -> Bytes {
    [words(&[0xf35aec28]), long(id), long(id + 2000)].concat()
}
fn affected(pts: u32, count: u32) -> Bytes {
    words(&[0x84d19185, pts, count])
}
fn affected_history(pts: u32, offset: u32) -> Bytes {
    words(&[0xb45c69d1, pts, 1, offset])
}
fn updates(pts: Option<u32>) -> Bytes {
    let list: Vec<_> = pts
        .into_iter()
        .map(|pts| [words(&[0xa20db0e5]), ints([900]), words(&[pts, 1])].concat())
        .collect();
    [
        words(&[0x74ae4240]),
        vector(&list),
        vector(&[]),
        vector(&[]),
        words(&[2, 0]),
    ]
    .concat()
}
fn idle_difference() -> Bytes {
    words(&[0x5d75a138, 700, 1])
}
fn delete_messages(revoke: bool, ids: impl IntoIterator<Item = u32>) -> Bytes {
    [words(&[0xe58e95d2, revoke as u32]), ints(ids)].concat()
}
fn delete_channel_messages(id: i64, ids: &[u32]) -> Bytes {
    [
        words(&[0x84c1fd4e]),
        input_channel(id),
        ints(ids.iter().copied()),
    ]
    .concat()
}
fn delete_scheduled(peer: Bytes, ids: &[u32]) -> Bytes {
    [words(&[0x59ae2b16]), peer, ints(ids.iter().copied())].concat()
}
fn delete_quick(shortcut: u32, ids: &[u32]) -> Bytes {
    [words(&[0xe105e910, shortcut]), ints(ids.iter().copied())].concat()
}
fn delete_history(flags: u32, peer: Bytes, max: u32, dates: &[u32]) -> Bytes {
    [
        words(&[0xb08f922a, flags]),
        peer,
        words(&[max]),
        words(dates),
    ]
    .concat()
}
fn delete_saved(flags: u32, parent: Option<Bytes>, peer: Bytes, max: u32, dates: &[u32]) -> Bytes {
    [
        words(&[0x4dc5085f, flags]),
        parent.unwrap_or_default(),
        peer,
        words(&[max]),
        words(dates),
    ]
    .concat()
}
fn delete_topic(peer: Bytes, thread: u32) -> Bytes {
    [words(&[0xd2816f10]), peer, words(&[thread])].concat()
}
fn channel_history(flags: u32, id: i64, max: u32) -> Bytes {
    [
        words(&[0x9baa9647, flags]),
        input_channel(id),
        words(&[max]),
    ]
    .concat()
}
fn leave(id: i64) -> Bytes {
    [words(&[0xf836aa95]), input_channel(id)].concat()
}
fn delete_channel(id: i64) -> Bytes {
    [words(&[0xc0111fe3]), input_channel(id)].concat()
}
fn report(peer: Bytes) -> Bytes {
    [words(&[0xcf1592db]), peer].concat()
}
fn delete_chat(id: i64) -> Bytes {
    [words(&[0x5bd0ee50]), long(id)].concat()
}
fn delete_chat_user(id: i64) -> Bytes {
    [words(&[0xa2185cab, 0]), long(id), words(&[0xf7c1b13f])].concat()
}

fn stored(peer: Value, namespace: &str, id: u32) -> Value {
    json!(["message", peer, namespace, id])
}
fn has(peer: Value, namespace: &str, id: u32) -> Value {
    json!(["has", peer, namespace, id])
}
fn remove(peer: Value, namespace: &str, ids: &[u32], thread: Value, everyone: bool) -> Value {
    json!(["remove", peer, namespace, ids, thread, everyone])
}
fn remove_chat(peer: Value, spam: bool, everyone: bool) -> Value {
    json!(["removeChat", peer, spam, everyone])
}
fn clear(peer: Value, thread: Value, top: Value, dates: [Value; 2], kind: &str) -> Value {
    let [minimum, maximum] = dates;
    json!(["clear", peer, thread, top, minimum, maximum, kind])
}
fn no_dates() -> [Value; 2] {
    [Value::Null, Value::Null]
}
fn start() -> Value {
    json!(["start"])
}
fn done() -> Value {
    json!(["done"])
}
fn queued() -> Value {
    json!(["queued"])
}
fn pts(value: u32) -> Value {
    json!(["pts", value])
}
fn requests(method: &str, count: u32) -> Value {
    json!(["requests", method, count])
}
fn count(method: &str) -> Value {
    json!(["count", method])
}
fn sleep(millis: u32) -> Value {
    json!(["sleep", millis])
}
fn stop() -> Value {
    json!(["stop"])
}

fn check_on(
    core: bool,
    peers: &[Value],
    mut replies: Value,
    actions: Vec<Value>,
    trace: Value,
    expected: Value,
) {
    super::require_linked_backend();
    let methods: Vec<_> = expected.as_object().unwrap().keys().cloned().collect();
    replies[DIFFERENCE] = json!([idle_difference()]);
    let input =
        json!({"core":core,"peers":peers,"replies":replies,"actions":actions,"methods":methods});
    let actual = crate::common::batch("linked-managed_cloud_removal", &[input]);
    assert_eq!(actual[0], json!({"trace":trace,"requests":expected}));
}
fn check(peers: &[Value], replies: Value, actions: Vec<Value>, trace: Value, expected: Value) {
    check_on(false, peers, replies, actions, trace, expected);
}

#[test]
fn messages_are_removed_in_batches_of_a_hundred_and_the_points_are_applied() {
    let ids: Vec<u32> = (1..=201).collect();
    check(
        &[user(2001)],
        json!({DELETE:[affected(2, 1), affected(3, 1), affected(4, 1), affected(5, 1)]}),
        vec![
            remove(user(2001), "cloud", &ids, json!(null), true),
            done(),
            pts(4),
            remove(user(2001), "cloud", &[7], json!(null), false),
            done(),
            pts(5),
            stop(),
        ],
        json!([4, 5]),
        json!({DELETE:[
            delete_messages(true, 1..=100),
            delete_messages(true, 101..=200),
            delete_messages(true, [201]),
            delete_messages(false, [7])
        ]}),
    );
}

#[test]
fn a_refused_removal_is_dropped_and_the_next_one_of_the_chat_waits_its_turn() {
    check(
        &[user(2001)],
        json!({DELETE:["MESSAGE_DELETE_FORBIDDEN", affected(2, 1)]}),
        vec![
            remove(user(2001), "cloud", &[1], json!(null), false),
            remove(user(2001), "cloud", &[2], json!(null), false),
            done(),
            pts(2),
            queued(),
            stop(),
        ],
        json!([2, 0]),
        json!({DELETE:[delete_messages(false, [1]), delete_messages(false, [2])]}),
    );
    check(
        &[user(2001)],
        json!({DELETE:[{"held":affected(2, 1)}, affected(3, 1)]}),
        vec![
            remove(user(2001), "cloud", &[1], json!(null), false),
            remove(user(2001), "cloud", &[2], json!(null), false),
            requests(DELETE, 1),
            sleep(200),
            count(DELETE),
            json!(["release"]),
            done(),
            count(DELETE),
            stop(),
        ],
        json!([1, 2]),
        json!({}),
    );
}

#[test]
fn channel_messages_are_removed_through_the_channel_and_move_its_points() {
    check(
        &[channel(4001), bare(4005)],
        json!({CHANNEL_DELETE:[affected(11, 1), "CHANNEL_PRIVATE"]}),
        vec![
            json!(["channelState", channel(4001), 10]),
            remove(bare(4005), "cloud", &[1], json!(null), true),
            remove(channel(4001), "cloud", &[3, 4], json!(null), true),
            done(),
            json!(["channelPts", channel(4001), 11]),
            remove(channel(4001), "cloud", &[5], json!(null), false),
            done(),
            json!(["channelPts", channel(4001), 11]),
            stop(),
        ],
        json!([11, 11]),
        json!({CHANNEL_DELETE:[
            delete_channel_messages(4001, &[3, 4]),
            delete_channel_messages(4001, &[5])
        ], DELETE:[]}),
    );
}

#[test]
fn scheduled_and_quick_reply_messages_have_their_own_requests() {
    check(
        &[user(2001), secret(5)],
        json!({SCHEDULED:[updates(Some(2)), "MESSAGE_ID_INVALID", updates(Some(4))], QUICK:[updates(Some(3)), "SHORTCUT_INVALID"]}),
        vec![
            remove(user(2001), "scheduled", &[7, 8], json!(null), false),
            done(),
            pts(2),
            remove(user(2001), "quick", &[9], json!(44), false),
            done(),
            pts(3),
            remove(user(2001), "scheduled", &[10], json!(null), false),
            remove(user(2001), "quick", &[11], json!(44), false),
            done(),
            remove(user(2001), "quick", &[12], json!(null), false),
            remove(secret(5), "scheduled", &[13], json!(null), false),
            done(),
            pts(3),
            stored(user(2001), "scheduled", 21),
            stored(user(2001), "scheduled", 22),
            clear(
                user(2001),
                json!(null),
                json!(null),
                no_dates(),
                "scheduled",
            ),
            done(),
            pts(4),
            stop(),
        ],
        json!([2, 3, 3, 4]),
        json!({SCHEDULED:[
            delete_scheduled(input_user(2001), &[7, 8]),
            delete_scheduled(input_user(2001), &[10]),
            delete_scheduled(input_user(2001), &[21, 22])
        ], QUICK:[delete_quick(44, &[9]), delete_quick(44, &[11])], DELETE:[]}),
    );
}

#[test]
fn leaving_a_channel_deletes_it_when_asked_and_reports_spam() {
    check(
        &[channel(4001), bare(4005)],
        json!({DELETE_CHANNEL:[updates(Some(2))], SPAM:["PEER_ID_INVALID"]}),
        vec![
            remove_chat(channel(4001), true, true),
            done(),
            pts(2),
            remove_chat(bare(4005), true, true),
            done(),
            stop(),
        ],
        json!([2]),
        json!({
            DELETE_CHANNEL:[delete_channel(4001)],
            LEAVE:[],
            SPAM:[report(input_channel_peer(4001))]
        }),
    );
    check(
        &[channel(4001), channel(4004)],
        json!({DELETE_CHANNEL:["CHAT_ADMIN_REQUIRED"], LEAVE:[updates(Some(2)), "USER_NOT_PARTICIPANT"]}),
        vec![
            remove_chat(channel(4001), false, true),
            done(),
            pts(2),
            remove_chat(channel(4004), false, false),
            done(),
            queued(),
            stop(),
        ],
        json!([2, 0]),
        json!({
            DELETE_CHANNEL:[delete_channel(4001)],
            LEAVE:[leave(4001), leave(4004)],
            SPAM:[]
        }),
    );
}

#[test]
fn leaving_a_group_clears_its_history_first_and_then_removes_the_local_messages() {
    check(
        &[group(3001)],
        json!({
            HISTORY:[affected_history(2, 5), affected_history(3, 0)],
            DELETE_CHAT_USER:[updates(Some(4))],
            SPAM:[yes()]
        }),
        vec![
            stored(group(3001), "cloud", 5),
            stored(group(3001), "cloud", 9),
            remove_chat(group(3001), true, false),
            done(),
            pts(4),
            has(group(3001), "cloud", 5),
            has(group(3001), "cloud", 9),
            stop(),
        ],
        json!([4, false, false]),
        json!({
            HISTORY:[
                delete_history(0, input_group(3001), 9, &[]),
                delete_history(0, input_group(3001), 9, &[])
            ],
            DELETE_CHAT_USER:[delete_chat_user(3001)],
            DELETE_CHAT:[],
            SPAM:[report(input_group(3001))]
        }),
    );
    check(
        &[group(3001), group(3002)],
        json!({
            HISTORY:["PEER_ID_INVALID"],
            DELETE_CHAT:["CHAT_ADMIN_REQUIRED", yes()],
            SPAM:["PEER_ID_INVALID"]
        }),
        vec![
            stored(group(3001), "cloud", 9),
            remove_chat(group(3001), true, true),
            done(),
            has(group(3001), "cloud", 9),
            remove_chat(group(3002), false, true),
            done(),
            queued(),
            stop(),
        ],
        json!([false, 0]),
        json!({
            HISTORY:[delete_history(2, input_group(3001), 9, &[])],
            DELETE_CHAT:[delete_chat(3001), delete_chat(3002)],
            DELETE_CHAT_USER:[],
            SPAM:[report(input_group(3001))]
        }),
    );
    check(
        &[group(3001)],
        json!({DELETE_CHAT_USER:["USER_NOT_PARTICIPANT"]}),
        vec![
            remove_chat(group(3001), false, false),
            done(),
            queued(),
            stop(),
        ],
        json!([0]),
        json!({DELETE_CHAT_USER:[delete_chat_user(3001)], HISTORY:[]}),
    );
}

#[test]
fn removing_a_private_chat_deletes_its_history_and_keeps_scheduled_messages() {
    check(
        &[user(2001), user(2004), secret(5)],
        json!({
            HISTORY:[affected_history(2, 0), affected_history(3, 0)],
            SPAM:[yes(), "PEER_ID_INVALID"]
        }),
        vec![
            stored(user(2001), "cloud", 9),
            stored(user(2001), "scheduled", 3),
            remove_chat(user(2001), true, true),
            done(),
            pts(2),
            has(user(2001), "cloud", 9),
            has(user(2001), "scheduled", 3),
            remove_chat(user(2004), true, false),
            done(),
            pts(3),
            remove_chat(secret(5), true, true),
            done(),
            queued(),
            stop(),
        ],
        json!([2, false, true, 3, 0]),
        json!({
            HISTORY:[
                delete_history(2, input_user(2001), 9, &[]),
                delete_history(0, input_user(2004), MAX - 1, &[])
            ],
            SPAM:[report(input_user(2001)), report(input_user(2004))]
        }),
    );
}

#[test]
fn clearing_history_repeats_until_the_server_is_done_and_passes_the_date_range() {
    check(
        &[user(2001), group(3001)],
        json!({HISTORY:[
            affected_history(2, 7),
            affected_history(3, 0),
            affected_history(4, 0),
            "PEER_ID_INVALID"
        ]}),
        vec![
            clear(user(2001), json!(null), json!(9), no_dates(), "local"),
            done(),
            pts(3),
            clear(
                group(3001),
                json!(null),
                json!(8),
                [json!(100), json!(200)],
                "everyone",
            ),
            done(),
            pts(4),
            clear(user(2001), json!(null), json!(6), no_dates(), "everyone"),
            done(),
            queued(),
            stop(),
        ],
        json!([3, 4, 0]),
        json!({HISTORY:[
            delete_history(1, input_user(2001), 9, &[]),
            delete_history(1, input_user(2001), 9, &[]),
            delete_history(15, input_group(3001), 0, &[100, 200]),
            delete_history(3, input_user(2001), 6, &[])
        ]}),
    );
}

#[test]
fn clearing_without_a_known_top_message_only_queues_a_clear_for_everyone() {
    check(
        &[user(2001), user(2004)],
        json!({HISTORY:[{"held":affected_history(2, 0)}]}),
        vec![
            clear(user(2001), json!(null), json!(null), no_dates(), "local"),
            queued(),
            clear(user(2004), json!(null), json!(null), no_dates(), "everyone"),
            queued(),
            requests(HISTORY, 1),
            json!(["release"]),
            done(),
            queued(),
        ],
        json!([0, 1, 0]),
        json!({HISTORY:[delete_history(3, input_user(2004), MAX, &[])]}),
    );
}

#[test]
fn saved_chats_topics_and_quick_reply_shortcuts_are_cleared_with_their_own_requests() {
    check(
        &[user(1000), user(2001), user(2004)],
        json!({
            SAVED:[affected_history(2, 7), affected_history(3, 0), affected_history(4, 0), "PEER_ID_INVALID"],
            TOPIC:[affected_history(5, 3), "TOPIC_ID_INVALID"],
            SHORTCUT:[yes(), "SHORTCUT_INVALID"]
        }),
        vec![
            clear(
                user(1000),
                json!(["user", 2001]),
                json!(9),
                no_dates(),
                "local",
            ),
            done(),
            pts(3),
            clear(
                user(1000),
                json!(["user", 2004]),
                json!(9),
                [json!(100), json!(200)],
                "local",
            ),
            done(),
            pts(4),
            clear(
                user(1000),
                json!(["user", 2001]),
                json!(9),
                no_dates(),
                "local",
            ),
            done(),
            clear(
                user(1000),
                json!(["user", 2002]),
                json!(9),
                no_dates(),
                "local",
            ),
            done(),
            clear(user(2001), json!(30), json!(9), no_dates(), "local"),
            done(),
            pts(5),
            clear(user(2001), json!(31), json!(9), no_dates(), "local"),
            done(),
            clear(user(2001), json!(44), json!(9), no_dates(), "quick"),
            done(),
            clear(user(2001), json!(45), json!(9), no_dates(), "quick"),
            done(),
            clear(user(2001), json!(null), json!(9), no_dates(), "quick"),
            done(),
            queued(),
            stop(),
        ],
        json!([3, 4, 5, 0]),
        json!({
            SAVED:[
                delete_saved(0, None, input_user(2001), 9, &[]),
                delete_saved(0, None, input_user(2001), 9, &[]),
                delete_saved(12, None, input_user(2004), 0, &[100, 200]),
                delete_saved(0, None, input_user(2001), 9, &[])
            ],
            TOPIC:[delete_topic(input_user(2001), 30), delete_topic(input_user(2001), 31)],
            SHORTCUT:[words(&[0x3cc04740, 44]), words(&[0x3cc04740, 45])],
            HISTORY:[]
        }),
    );
}

#[test]
fn channel_history_topics_and_monoforum_threads_are_cleared() {
    check(
        &[user(2001), channel(4001), bare(4005), mono(4007)],
        json!({
            CHANNEL_HISTORY:[updates(Some(2)), "CHANNEL_PRIVATE"],
            TOPIC:[affected_history(9, 0), "TOPIC_ID_INVALID"],
            SAVED:[affected_history(3, 7), affected_history(4, 0), affected_history(5, 0), "PEER_ID_INVALID"]
        }),
        vec![
            clear(channel(4001), json!(null), json!(9), no_dates(), "everyone"),
            done(),
            pts(2),
            clear(channel(4001), json!(null), json!(8), no_dates(), "local"),
            done(),
            clear(channel(4001), json!(30), json!(9), no_dates(), "local"),
            done(),
            clear(channel(4001), json!(31), json!(9), no_dates(), "local"),
            done(),
            pts(2),
            clear(
                mono(4007),
                json!(["user", 2001]),
                json!(9),
                no_dates(),
                "local",
            ),
            done(),
            pts(4),
            clear(
                mono(4007),
                json!(["user", 2001]),
                json!(9),
                [json!(null), json!(200)],
                "local",
            ),
            done(),
            pts(5),
            clear(
                mono(4007),
                json!(["user", 2001]),
                json!(9),
                no_dates(),
                "local",
            ),
            done(),
            clear(
                mono(4007),
                json!(["user", 2002]),
                json!(9),
                no_dates(),
                "local",
            ),
            clear(bare(4005), json!(null), json!(9), no_dates(), "local"),
            done(),
            clear(
                channel(4001),
                json!(null),
                json!(9),
                [json!(100), json!(null)],
                "local",
            ),
            done(),
            queued(),
            stop(),
        ],
        json!([2, 2, 4, 5, 0]),
        json!({
            CHANNEL_HISTORY:[channel_history(1, 4001, 9), channel_history(0, 4001, 8)],
            TOPIC:[delete_topic(input_channel_peer(4001), 30), delete_topic(input_channel_peer(4001), 31)],
            SAVED:[
                delete_saved(1, Some(input_channel_peer(4007)), input_user(2001), 9, &[]),
                delete_saved(1, Some(input_channel_peer(4007)), input_user(2001), 9, &[]),
                delete_saved(9, Some(input_channel_peer(4007)), input_user(2001), 0, &[200]),
                delete_saved(1, Some(input_channel_peer(4007)), input_user(2001), 9, &[])
            ]
        }),
    );
}

#[test]
fn operations_of_unknown_chats_are_dropped_without_requests() {
    check(
        &[json!(["hashless", 2010])],
        json!({}),
        vec![
            remove(user(2099), "cloud", &[1], json!(null), true),
            remove_chat(user(2098), false, false),
            clear(user(2097), json!(null), json!(9), no_dates(), "local"),
            remove_chat(json!(["hashless", 2010]), true, true),
            clear(
                json!(["hashless", 2010]),
                json!(null),
                json!(9),
                no_dates(),
                "local",
            ),
            remove(
                json!(["hashless", 2010]),
                "scheduled",
                &[1],
                json!(null),
                false,
            ),
            done(),
            queued(),
            stop(),
        ],
        json!([0]),
        json!({DELETE:[], HISTORY:[], SCHEDULED:[], SPAM:[]}),
    );
}

#[test]
fn the_core_path_sends_the_same_requests_through_the_outbox() {
    let unanswered = json!({"held":yes()});
    check_on(
        true,
        &[user(2001), channel(4001)],
        json!({
            DELETE:[unanswered, affected(2, 1)],
            LEAVE:[unanswered, updates(Some(3))],
            HISTORY:[unanswered, affected_history(4, 0)]
        }),
        vec![
            remove(user(2001), "cloud", &[1], json!(null), true),
            requests(DELETE, 1),
            start(),
            done(),
            pts(2),
            remove_chat(channel(4001), false, false),
            done(),
            pts(3),
            clear(user(2001), json!(null), json!(9), no_dates(), "local"),
            done(),
            pts(4),
            queued(),
            stop(),
        ],
        json!([2, 3, 4, 0]),
        json!({
            DELETE:[delete_messages(true, [1]), delete_messages(true, [1])],
            LEAVE:[leave(4001), leave(4001)],
            HISTORY:[
                delete_history(1, input_user(2001), 9, &[]),
                delete_history(1, input_user(2001), 9, &[])
            ]
        }),
    );
}
