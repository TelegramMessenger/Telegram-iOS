use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const USER: i64 = 301;
const BOT: i64 = 302;
const MEMBER: i64 = 303;
const GROUP_ID: i64 = 401;
const GROUP: i64 = (2 << 32) + GROUP_ID;
const SECRET: i64 = (3 << 32) + 7;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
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

fn group_peer() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(GROUP_ID), long(GROUP_ID + 2000)])
}

fn input_group() -> Bytes {
    join(&[words(&[0xf35aec28]), long(GROUP_ID), long(GROUP_ID + 2000)])
}

fn formatted(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}

fn accepted(url: &str) -> Bytes {
    join(&[words(&[0x623a8fa0, 1]), text(url)])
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

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
    random: Vec<(&'static str, usize, usize)>,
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
    let actual = crate::common::batch("linked-msgfacade_rpc", &inputs);
    for (index, (mut actual, case)) in actual.into_iter().zip(cases).enumerate() {
        for (method, request, offset) in &case.random {
            let payload = actual["payloads"][*method][*request]
                .as_array_mut()
                .unwrap();
            for byte in &mut payload[*offset..*offset + 8] {
                *byte = json!(0);
            }
        }
        assert_eq!(
            actual,
            json!({"trace":case.trace,"payloads":case.payloads}),
            "case {index}"
        );
    }
}

fn case(replies: Value, steps: Vec<Value>, trace: Vec<Value>, payloads: Value) -> Case {
    Case {
        replies,
        steps,
        trace,
        payloads,
        random: Vec::new(),
    }
}

#[test]
fn stopping_a_draft_removes_it_and_tells_the_bot_and_a_scheduled_send_is_queued() {
    let stop = join(&[
        words(&[0x58943ee2, 0]),
        user_peer(USER),
        words(&[0xfbf902b0]),
        long(900),
    ]);
    run(vec![case(
        json!({"messages.setTyping":[words(&[BOOL_TRUE])]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["draft", USER, null, 1]),
            json!(["typing", USER, null]),
            json!(["draft", USER, null, 0]),
            json!(["typing", USER, null]),
            json!(["rows", [{"peer":USER,"id":12}]]),
            json!(["scheduledNow", USER, 12]),
        ],
        vec![
            done(),
            json!(null),
            done(),
            json!(false),
            done(),
            json!(true),
        ],
        json!({"messages.setTyping":[stop]}),
    )]);
}

#[test]
fn a_password_check_and_a_button_press_send_their_data_and_map_the_answer() {
    let check = join(&[
        words(&[0x9342ca07, 3]),
        user_peer(USER),
        words(&[9]),
        text("d"),
    ]);
    let press = join(&[
        words(&[0x9342ca07, 1]),
        user_peer(USER),
        words(&[9]),
        text("x"),
    ]);
    let answer = join(&[words(&[0x36585ea4, 3]), text("hi"), words(&[0])]);
    run(vec![case(
        json!({"messages.getBotCallbackAnswer":["PASSWORD_HASH_INVALID", answer]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["callbackCheck", USER, 9, 1, "d"]),
            json!(["callback", USER, 9, 0, "x"]),
        ],
        vec![failed("requestPassword"), value(json!(["alert", "hi"]))],
        json!({"messages.getBotCallbackAnswer":[check, press]}),
    )]);
}

#[test]
fn url_authorization_sends_each_subject_and_drops_permissions_for_a_message_button() {
    let request_url = join(&[words(&[0x894cc99c, 12]), text("u"), text("o")]);
    let request_message = join(&[words(&[0x894cc99c, 2]), user_peer(USER), words(&[9, 4])]);
    let accept_url = join(&[words(&[0x18dd4e92, 29]), text("u"), text("c1")]);
    let accept_message = join(&[words(&[0x18dd4e92, 2]), user_peer(USER), words(&[9, 4])]);
    let decline = join(&[words(&[0x35436bbc]), text("u")]);
    let matched = join(&[words(&[0xc9a47b0b]), text("u"), text("c2")]);
    let default = words(&[0xa9d6db1f]);
    run(vec![case(
        json!({"messages.requestUrlAuth":[accepted("https://a"), default.clone()],
            "messages.acceptUrlAuth":[accepted("https://b"), default, "URL_EXPIRED"],
            "messages.declineUrlAuth":[words(&[BOOL_TRUE])],
            "messages.checkUrlAuthMatchCode":[words(&[BOOL_TRUE]), words(&[BOOL_FALSE]), "URL_EXPIRED"]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["urlRequest", ["url", "u", "o"]]),
            json!(["urlRequest", ["message", USER, 9, 4]]),
            json!(["urlAccept", ["url", "u", null], 1, 1, "c1"]),
            json!(["urlAccept", ["message", USER, 9, 4], 1, 1, null]),
            json!(["urlAccept", ["message", USER, 9, 4], 0, 0, null]),
            json!(["urlDecline", "u"]),
            json!(["urlMatch", "u", "c2"]),
            json!(["urlMatch", "u", "c2"]),
            json!(["urlMatch", "u", "c2"]),
        ],
        vec![
            value(json!(["accepted", "https://a"])),
            value(json!("default")),
            value(json!(["accepted", "https://b"])),
            value(json!("default")),
            failed("generic"),
            done(),
            value(json!(true)),
            value(json!(false)),
            value(json!(false)),
        ],
        json!({"messages.requestUrlAuth":[request_url, request_message],
            "messages.acceptUrlAuth":[accept_url, accept_message.clone(), accept_message],
            "messages.declineUrlAuth":[decline],
            "messages.checkUrlAuthMatchCode":[matched.clone(), matched.clone(), matched]}),
    )]);
}

#[test]
fn searching_and_counting_name_the_chat_sender_and_topic() {
    let filter = 0x57e2f66c;
    let search = join(&[
        words(&[0x29ee847a, 0]),
        user_peer(USER),
        text("q"),
        words(&[
            filter,
            0,
            i32::MAX as u32 - 1,
            0,
            0,
            20,
            i32::MAX as u32 - 1,
            0,
        ]),
        long(0),
    ]);
    let count_topic = join(&[
        words(&[0x29ee847a, 3]),
        group_peer(),
        text("q"),
        user_peer(USER),
        words(&[5, filter, 0, 0, 0, 0, 1, 0, 0]),
        long(0),
    ]);
    let count_user = join(&[
        words(&[0x29ee847a, 0]),
        user_peer(USER),
        text("c"),
        words(&[filter, 0, 0, 0, 0, 1, 0, 0]),
        long(0),
    ]);
    let hashtag = join(&[
        words(&[0xf2c4f24d, 1]),
        text("tag"),
        words(&[0, 0x7f3b18ea, 0, 7]),
    ]);
    run(vec![case(
        json!({"messages.search":["PEER_ID_INVALID", words(&[0x74535f21, 3]), "PEER_ID_INVALID"],
            "channels.searchPosts":["HASHTAG_INVALID"]}),
        vec![
            json!(["peers", [user(USER), group()]]),
            json!(["search", USER, "q"]),
            json!(["count", GROUP, USER, 5, "q"]),
            json!(["count", USER, null, null, "c"]),
            json!(["count", USER, 999, null, "c"]),
            json!(["count", 998, null, null, "c"]),
            json!(["hashtag", "tag", 7]),
        ],
        vec![
            value(json!([[], 0, true])),
            value(json!(3)),
            value(json!(null)),
            value(json!(null)),
            value(json!(null)),
            value(json!([[], 0, true])),
        ],
        json!({"messages.search":[search, count_topic, count_user],"channels.searchPosts":[hashtag]}),
    )]);
}

#[test]
fn the_message_at_a_time_comes_from_the_topic_or_the_whole_history() {
    let replies = join(&[
        words(&[0x22ddd30c]),
        group_peer(),
        words(&[5, 0, 1000, u32::MAX, 1, 0, 0]),
        long(0),
    ]);
    let history = join(&[
        words(&[0x4423e6c5]),
        group_peer(),
        words(&[0, 1000, u32::MAX, 1, 0, 0]),
        long(0),
    ]);
    let message = join(&[
        words(&[0xf901a47e, 0, 0, 50, 0xa2a5371e]),
        long(GROUP_ID),
        words(&[900]),
        text("m"),
    ]);
    let found = join(&[
        words(&[0x1d73e7ea]),
        vector(&[message]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    run(vec![case(
        json!({"messages.getReplies":["MSG_ID_INVALID"],"messages.getHistory":[found]}),
        vec![
            json!(["peers", [group()]]),
            json!(["timestamp", GROUP, 5, 1000]),
            json!(["timestamp", GROUP, null, 1000]),
        ],
        vec![value(json!(null)), value(json!([GROUP, 50]))],
        json!({"messages.getReplies":[replies],"messages.getHistory":[history]}),
    )]);
}

#[test]
fn removing_reactions_asks_the_server_and_drops_them_from_stored_messages() {
    let one = join(&[
        words(&[0xe3b7f82c]),
        group_peer(),
        words(&[10]),
        user_peer(USER),
    ]);
    let all = join(&[words(&[0xa0b80cf8]), group_peer(), user_peer(MEMBER)]);
    run(vec![case(
        json!({"messages.deleteParticipantReaction":["MSG_ID_INVALID"],
            "messages.deleteParticipantReactions":[words(&[BOOL_TRUE])]}),
        vec![
            json!(["peers", [user(USER), user(MEMBER), group()]]),
            json!(["upperRows", [{"peer":GROUP,"id":10,"author":USER,"reactions":[["+",USER],["+",MEMBER],["!",MEMBER]]}]]),
            json!(["deleteOne", GROUP, 10, 999]),
            json!(["deleteOne", GROUP, 10, USER]),
            json!(["reactions", GROUP, 10]),
            json!(["deleteAll", GROUP, 999]),
            json!(["deleteAll", GROUP, MEMBER]),
            json!(["reactions", GROUP, 10]),
        ],
        vec![
            done(),
            done(),
            json!([[["+", 1], ["!", 1]], [MEMBER, MEMBER]]),
            done(),
            done(),
            json!([[], []]),
        ],
        json!({"messages.deleteParticipantReaction":[one],"messages.deleteParticipantReactions":[all]}),
    )]);
}

#[test]
fn clearing_calls_history_and_an_authors_messages_removes_the_stored_copies() {
    let calls = words(&[0xf9cbe409, 1]);
    let author = join(&[words(&[0x367544db]), input_group(), user_peer(MEMBER)]);
    let affected_calls = join(&[words(&[0xef8d3e6c, 0, 0, 0]), vector(&[])]);
    let location = join(&[
        words(&[0x56a3cbbd, 1 << 14]),
        user_peer(MEMBER),
        words(&[30, 0x971fa843, 1, 0x48222faf, 0]),
        1.0f64.to_le_bytes().to_vec(),
        2.0f64.to_le_bytes().to_vec(),
    ]);
    run(vec![case(
        json!({"messages.deletePhoneCallHistory":[affected_calls],
            "channels.deleteParticipantHistory":[words(&[0xb45c69d1, 0, 0, 0])],
            "messages.editMessage":["MESSAGE_ID_INVALID"]}),
        vec![
            json!(["peers", [user(USER), user(MEMBER), group()]]),
            json!(["clearCallHoles"]),
            json!(["upperRows", [{"peer":USER,"id":1,"text":"call","call":1},{"peer":USER,"id":2,"text":"keep","date":200}]]),
            json!(["clearCalls", 1]),
            json!(["history", USER]),
            json!(["clearHistory", USER, "everyone"]),
            json!(["history", USER]),
            json!(["upperRows", [{"peer":GROUP,"id":3,"author":MEMBER,"text":"gone"},{"peer":GROUP,"id":4,"author":USER,"text":"stays"}]]),
            json!(["clearAuthor", GROUP, MEMBER]),
            json!(["history", GROUP]),
            json!(["rows", [{"peer":MEMBER,"id":30,"location":1}]]),
            json!(["editLive", MEMBER, 30]),
        ],
        vec![
            done(),
            json!([[2, "keep"]]),
            value(json!("value")),
            json!([[2, "everyone"]]),
            json!([[2, ""]]),
            value(json!("value")),
            json!([[4, "stays"]]),
            value(json!("value")),
        ],
        json!({"messages.deletePhoneCallHistory":[calls],
            "channels.deleteParticipantHistory":[author],
            "messages.editMessage":[location]}),
    )]);
}

#[test]
fn game_sends_screenshots_and_cache_resets_reach_their_targets() {
    let forward = join(&[
        words(&[0x13704a7c, 0x2100]),
        user_peer(USER),
        vector(&[words(&[40])]),
        vector(&[long(0)]),
        group_peer(),
        user_peer(MEMBER),
    ]);
    let game = join(&[
        words(&[0x57af76ca, 0x81]),
        user_peer(USER),
        words(&[0x75c1ad70, 1, 5, 5, 0xd33f43f3, 0xc331e80a]),
        input_user(BOT),
        text("g"),
        text(""),
        long(0),
    ]);
    let resolve = |name: &str| join(&[words(&[0x725afbbc, 0]), text(name)]);
    let mut scenario = case(
        json!({"messages.forwardMessages":["MSG_ID_INVALID"],
            "messages.sendMedia":["GAME_INVALID"],
            "contacts.resolveUsername":["USERNAME_NOT_OCCUPIED","USERNAME_NOT_OCCUPIED"]}),
        vec![
            json!(["peers", [user(ME), user(USER), user(MEMBER), bot(), group(), {"id":SECRET,"kind":"secret","user":USER}]]),
            json!(["rows", [{"peer":USER,"id":40}]]),
            json!(["forwardGame", USER, 40, GROUP, 5, MEMBER]),
            json!(["forwardGame", USER, 41, GROUP, null, null]),
            json!(["sendGame", BOT, "g", USER, 5]),
            json!(["sendGame", BOT, "", USER, null]),
            json!(["screenshot", SECRET]),
            json!(["screenshot", USER]),
            json!(["resetDiscussion", "channel"]),
            json!(["resetForum", "forum"]),
        ],
        vec![
            done(),
            done(),
            failed("generic"),
            failed("generic"),
            done(),
            json!([true]),
            done(),
            json!(null),
            done(),
            done(),
        ],
        json!({"messages.forwardMessages":[forward],"messages.sendMedia":[game],
            "contacts.resolveUsername":[resolve("channel"), resolve("forum")]}),
    );
    scenario.random = vec![
        ("messages.forwardMessages", 0, 48),
        ("messages.sendMedia", 0, 80),
    ];
    run(vec![scenario]);
}

#[test]
fn bot_start_invite_and_mark_all_read_send_their_peers() {
    let invite = join(&[
        words(&[0x1db7effb]),
        input_user(BOT),
        vector(&[input_user(USER), input_user(MEMBER)]),
    ]);
    let start = join(&[
        words(&[0xe6df7378]),
        input_user(BOT),
        words(&[0x7f3b18ea]),
        long(0),
        text("p"),
    ]);
    let in_group = join(&[
        words(&[0xe6df7378]),
        input_user(BOT),
        group_peer(),
        long(0),
        text("s"),
    ]);
    let marks = words(&[0x21202222, 0]);
    let dialogs = vector(&[
        join(&[words(&[0xe56dbf05, 0x59511722]), long(USER)]),
        join(&[words(&[0xe56dbf05, 0xa2a5371e]), long(GROUP_ID)]),
    ]);
    let read_user = join(&[
        words(&[0x0e306d3a]),
        user_peer(USER),
        words(&[i32::MAX as u32 - 1]),
    ]);
    let read_group = join(&[
        words(&[0xcc104937]),
        input_group(),
        words(&[i32::MAX as u32 - 1]),
    ]);
    let mut scenario = case(
        json!({"messages.inviteUsersToBot":[words(&[BOOL_TRUE])],
            "messages.startBot":["BOT_INVALID","BOT_INVALID"],
            "messages.getDialogUnreadMarks":[dialogs],
            "messages.readHistory":["PEER_ID_INVALID"],
            "channels.readHistory":[words(&[BOOL_TRUE])]}),
        vec![
            json!([
                "peers",
                [user(ME), user(USER), user(MEMBER), bot(), group()]
            ]),
            json!(["invite", BOT, [USER, MEMBER]]),
            json!(["startBot", BOT, "p"]),
            json!(["startBot", BOT, null]),
            json!(["top", BOT]),
            json!(["startBotGroup", BOT, GROUP, "s"]),
            json!(["markAll"]),
        ],
        vec![
            value(json!("value")),
            done(),
            done(),
            json!("/start"),
            failed("generic"),
            value(json!("value")),
        ],
        json!({"messages.inviteUsersToBot":[invite],"messages.startBot":[start, in_group],
            "messages.getDialogUnreadMarks":[marks],"messages.readHistory":[read_user],
            "channels.readHistory":[read_group]}),
    );
    scenario.random = vec![("messages.startBot", 0, 28), ("messages.startBot", 1, 44)];
    run(vec![scenario]);
}

#[test]
fn poll_actions_send_the_chosen_options() {
    let vote = join(&[
        words(&[0x10ea6184]),
        user_peer(USER),
        words(&[50]),
        vector(&[text("a")]),
    ]);
    let answer = |option: &str| join(&[words(&[0x4b7d786a, 0]), formatted(option), text(option)]);
    let close = join(&[
        words(&[0x56a3cbbd, 1 << 14]),
        user_peer(USER),
        words(&[50, 0x883a4108, 0, 0x966e2dbf]),
        long(77),
        words(&[1]),
        formatted("Q"),
        vector(&[answer("a"), answer("b")]),
        long(0),
    ]);
    let add = join(&[
        words(&[0x19bc4b6d]),
        user_peer(USER),
        words(&[50, 0x199fed96, 0]),
        formatted("c"),
    ]);
    let delete = join(&[
        words(&[0xac8505a5]),
        user_peer(USER),
        words(&[50]),
        text("b"),
    ]);
    let votes = join(&[
        words(&[0xb86e380e, 1]),
        user_peer(USER),
        words(&[50]),
        text("a"),
        words(&[10]),
    ]);
    run(vec![case(
        json!({"messages.sendVote":["POLL_MEMBER_RESTRICTED"],
            "messages.editMessage":["MESSAGE_ID_INVALID"],
            "messages.addPollAnswer":["POLL_ANSWER_INVALID"],
            "messages.deletePollAnswer":["POLL_ANSWER_INVALID"],
            "messages.getPollVotes":["MSG_ID_INVALID"]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["rows", [{"peer":USER,"id":50,"poll":["a","b"]}]]),
            json!(["selectPoll", USER, 50, ["a"]]),
            json!(["closePoll", USER, 50]),
            json!(["addOption", USER, 50, "c"]),
            json!(["deleteOption", USER, 50, "b"]),
            json!(["pollResults", USER, 50, ["a"]]),
        ],
        vec![
            failed("restrictedToSubscribers"),
            done(),
            failed("generic"),
            failed("generic"),
            value(json!([["a", 0, 0, false]])),
        ],
        json!({"messages.sendVote":[vote],"messages.editMessage":[close],
            "messages.addPollAnswer":[add],"messages.deletePollAnswer":[delete],
            "messages.getPollVotes":[votes]}),
    )]);
}

#[test]
fn todo_edits_are_kept_locally_even_when_the_server_refuses_them() {
    let toggle = join(&[
        words(&[0xd3e03124]),
        user_peer(USER),
        words(&[60]),
        vector(&[words(&[1])]),
        vector(&[]),
    ]);
    let append = join(&[
        words(&[0x21a61057]),
        user_peer(USER),
        words(&[60]),
        vector(&[join(&[words(&[0xcba9a52f, 2]), formatted("b")])]),
    ]);
    run(vec![case(
        json!({"messages.toggleTodoCompleted":["MSG_ID_INVALID"],
            "messages.appendTodoList":["MSG_ID_INVALID"]}),
        vec![
            json!(["peers", [user(USER)]]),
            json!(["rows", [{"peer":USER,"id":60,"todo":1}]]),
            json!(["todo", USER, 60, [1], []]),
            json!(["appendTodo", USER, 60, "b", 2]),
            json!(["todoState", USER, 60]),
        ],
        vec![
            failed("generic"),
            failed("generic"),
            json!([[[1, "a"], [2, "b"]], [[1, ME, true]]]),
        ],
        json!({"messages.toggleTodoCompleted":[toggle],"messages.appendTodoList":[append]}),
    )]);
}

#[test]
fn an_empty_unseen_counter_queues_a_read_all_and_a_known_one_does_not() {
    run(vec![case(
        json!({}),
        vec![
            json!(["peers", [user(USER), user(MEMBER), group()]]),
            json!(["earliest", "mention", GROUP, 1]),
            json!(["earliest", "reaction", GROUP, 1]),
            json!(["earliest", "pollVote", GROUP, 1]),
            json!(["rows", [{"peer":USER,"id":5,"mention":1,"flags":4}]]),
            json!(["counter", "mention", USER, 0, [5]]),
            json!(["earliest", "mention", USER, 0]),
            json!(["counter", "mention", MEMBER, 100, []]),
            json!(["earliest", "mention", MEMBER, 0]),
            json!(["counter", "reaction", MEMBER, 100, []]),
            json!(["earliest", "reaction", MEMBER, 0]),
            json!(["counter", "pollVote", MEMBER, 100, []]),
            json!(["earliest", "pollVote", MEMBER, 0]),
        ],
        vec![
            value(json!(null)),
            json!(1),
            value(json!(null)),
            json!(1),
            value(json!(null)),
            json!(1),
            value(json!(5)),
            json!(0),
            value(json!("loading")),
            json!(0),
            value(json!("loading")),
            json!(0),
            value(json!("loading")),
            json!(0),
        ],
        json!({}),
    )]);
}
