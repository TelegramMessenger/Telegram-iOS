use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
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
fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-core_exec_refs", &[input])[0]
        .as_array()
        .unwrap()
        .clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn gated(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes, "gate": "answer" })
}
fn error(code: i32, description: &str) -> Value {
    json!({ "error": [code, description] })
}

const T: u32 = 1700000000;
const ALICE: [i64; 2] = [0, 200];
const CHANNEL: [i64; 2] = [2, 300];
const DIFF: &str = "updates.getDifference";
const MESSAGES: &str = "messages.getMessages";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const STORIES: &str = "stories.getStoriesByID";
const EMOJI: &str = "messages.getCustomEmojiDocuments";
const TOPICS_BY_ID: &str = "messages.getForumTopicsByID";
const SAVED_BY_ID: &str = "messages.getSavedDialogsByID";

fn launched(replies: Value, seed: Vec<Value>, actions: Vec<Value>) -> Vec<Value> {
    let mut replies = replies;
    replies
        .as_object_mut()
        .unwrap()
        .insert(DIFF.to_string(), json!([ok(w(&[0x5d75a138, T, 10]))]));
    let mut all_seed = vec![json!(["state", [100, 5, T, 10]]), json!(["user", ALICE])];
    all_seed.extend(seed);
    let mut all = vec![json!(["reset"]), json!(["idle"])];
    all.extend(actions);
    run(json!({"replies": replies, "seed": all_seed, "actions": all}))
}

fn peer_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x59511722, a, b])
}
fn peer_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xa2a5371e, a, b])
}
fn input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    let [c, d] = long(1000 + id);
    w(&[0xdde8a54c, a, b, c, d])
}
fn fetched_input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xdde8a54c, a, b, 1, 0])
}
fn input_channel_peer(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x27bcbbfc, a, b, 1, 0])
}
fn user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    join(&[w(&[0xb1b8cc83, 3, 0, a, b, 1, 0]), text("U")])
}
fn private_message(id: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(200),
        peer_user(200),
        w(&[T]),
        text(body),
    ])
}
fn channel_message(id: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 14, 0, id]),
        peer_channel(300),
        w(&[T]),
        text(body),
    ])
}
fn messages(list: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x1d73e7ea]),
        vector(list),
        vector(&[]),
        vector(&[]),
        vector(&[user(200)]),
    ])
}
fn channel_messages(list: &[Vec<u8>]) -> Vec<u8> {
    channel_messages_with_topics(list, &[])
}
fn channel_messages_with_topics(list: &[Vec<u8>], topics: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xc776ba4e, 0, 50, list.len() as u32]),
        vector(list),
        vector(topics),
        vector(&[]),
        vector(&[]),
    ])
}
fn reply_to_ids(ids: &[u32]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| w(&[0xbad88395, *id])).collect();
    vector(&items)
}
fn message_ids(ids: &[u32]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| w(&[0xa676a322, *id])).collect();
    vector(&items)
}
fn ints(ids: &[u32]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| w(&[*id])).collect();
    vector(&items)
}
fn longs(ids: impl Iterator<Item = u32>) -> Vec<u8> {
    let items: Vec<_> = ids.map(|id| w(&[id, 0])).collect();
    vector(&items)
}
fn get_messages(ids: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0x63c66506]), ids])
}
fn get_channel_messages(ids: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0xad8c9a23, 0xf35aec28, 300, 0, 1, 0]), ids])
}
fn updates(update: Vec<u8>) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(&[update]),
        vector(&[user(200)]),
        vector(&[]),
        w(&[T + 1, 0]),
    ])
}
fn new_message(message: Vec<u8>) -> Vec<u8> {
    join(&[w(&[0x1f2b0afd]), message, w(&[101, 1])])
}

#[test]
fn a_pushed_reply_to_a_missing_message_is_stored_first_and_the_target_follows() {
    let reply = join(&[
        w(&[0xf901a47e, (1 << 3) | (1 << 8), 0, 10]),
        peer_user(200),
        peer_user(200),
        w(&[0xddb5ab75, 1 << 4, 5]),
        w(&[T + 1]),
        text("reply"),
    ]);
    let result = launched(
        json!({ MESSAGES: [gated(messages(&[private_message(5, "target")]))] }),
        vec![json!(["message", ALICE, 3])],
        vec![
            json!(["references"]),
            json!(["push", updates(new_message(reply))]),
            json!(["wait", MESSAGES, 1]),
            json!(["refItems"]),
            json!(["loading", ALICE, 10]),
            json!(["messages", ALICE]),
            json!(["release", "answer"]),
            json!(["waitRefItems", 0]),
            json!(["pause"]),
            json!(["loading", ALICE, 10]),
            json!(["messages", ALICE]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[0, ALICE, ALICE, 10, 5, ALICE, true]]),
            json!(true),
            json!([[3, "seeded", 1003, 4, 0], [10, "reply", T + 1, 68, 0]]),
            json!(false),
            json!([
                [3, "seeded", 1003, 4, 0],
                [5, "target", T, 68, 0],
                [10, "reply", T + 1, 68, 0]
            ]),
            json!({MESSAGES: [get_messages(reply_to_ids(&[10]))]}),
        ]
    );
}

#[test]
fn pushed_stories_and_custom_emoji_are_fetched_after_the_message() {
    let message = join(&[
        w(&[0xf901a47e, (1 << 7) | (1 << 8) | (1 << 9), 0, 10]),
        peer_user(200),
        peer_user(200),
        w(&[T + 1]),
        text("x"),
        w(&[0x68cb6283, 0]),
        peer_user(200),
        w(&[3]),
        vector(&[w(&[0xc8cf05f8, 0, 1, 77, 0])]),
    ]);
    let story = join(&[
        w(&[0x53a1f8f1, 0, 3, T, T + 86400, 0x70322949]),
        text("1"),
        text("a"),
        text(""),
        text(""),
        w(&[0, 0]),
    ]);
    let stories = join(&[
        w(&[0x63c3dd0a, 0, 1]),
        vector(&[story]),
        vector(&[]),
        vector(&[user(200)]),
    ]);
    let document = join(&[
        w(&[0x8fd4c4d8, 0, 77, 0, 1, 0]),
        w(&[0]),
        w(&[T]),
        text("application/x-tgsticker"),
        w(&[10, 0, 2]),
        vector(&[join(&[w(&[0xfd149899, 0]), text("x"), w(&[0xffb62b95])])]),
    ]);
    let result = launched(
        json!({
            STORIES: [ok(stories)],
            EMOJI: [ok(vector(&[document]))]
        }),
        vec![],
        vec![
            json!(["push", updates(new_message(message))]),
            json!(["wait", STORIES, 1]),
            json!(["wait", EMOJI, 1]),
            json!(["waitRefItems", 0]),
            json!(["story", ALICE, 3]),
            json!(["file", 77]),
            json!(["requests", [STORIES, EMOJI]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!(["item", 3, T, T + 86400]),
            json!("application/x-tgsticker"),
            json!({
                STORIES: [join(&[
                    w(&[0x5774ca74]),
                    fetched_input_user(200),
                    ints(&[3])
                ])],
                EMOJI: [join(&[w(&[0xd9ab0f54]), longs([77].into_iter())])]
            }),
        ]
    );
}

#[test]
fn a_deleted_story_and_one_the_answer_leaves_out_get_empty_entries() {
    let stories = join(&[
        w(&[0x63c3dd0a, 0, 1]),
        vector(&[w(&[0x51e6ee4f, 3])]),
        vector(&[]),
        vector(&[]),
    ]);
    let result = launched(
        json!({ STORIES: [ok(stories)] }),
        vec![],
        vec![
            json!([
                "seedRefs",
                [
                    [2, ALICE, ALICE, 1, 4, ALICE, false],
                    [2, ALICE, ALICE, 1, 3, ALICE, false]
                ]
            ]),
            json!(["waitRefItems", 0]),
            json!(["story", ALICE, 3]),
            json!(["story", ALICE, 4]),
            json!(["requests", [STORIES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!("empty"),
            json!("empty"),
            json!({STORIES: [join(&[w(&[0x5774ca74]), input_user(200), ints(&[3, 4])])]}),
        ]
    );
}

#[test]
fn a_definite_answer_settles_a_reference_as_missing_and_a_transient_one_is_retried() {
    let result = launched(
        json!({
            MESSAGES: [
                error(500, "INTERNAL"),
                error(400, "MESSAGE_ID_INVALID")
            ]
        }),
        vec![],
        vec![
            json!(["seedRefs", [[1, ALICE, ALICE, 1, 8, ALICE, false]]]),
            json!(["waitRefItems", 0]),
            json!(["messages", ALICE]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([]),
            json!({MESSAGES: [get_messages(message_ids(&[8])), get_messages(message_ids(&[8]))]}),
        ]
    );
}

#[test]
fn channel_targets_are_asked_through_the_channel_and_only_missing_ones_are_written() {
    let answer = channel_messages(&[channel_message(4, "changed"), channel_message(9, "found")]);
    let result = launched(
        json!({ CHANNEL_MESSAGES: [ok(answer)] }),
        vec![
            json!(["channel", CHANNEL, {"pts": 50}]),
            json!(["message", CHANNEL, 4]),
        ],
        vec![
            json!([
                "seedRefs",
                [
                    [1, CHANNEL, CHANNEL, 1, 9, CHANNEL, false],
                    [1, CHANNEL, CHANNEL, 1, 4, CHANNEL, false]
                ]
            ]),
            json!(["waitRefItems", 0]),
            json!(["messages", CHANNEL]),
            json!(["requests", [CHANNEL_MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[4, "seeded", 1004, 4, 0], [9, "found", T, 68, 0]]),
            json!({CHANNEL_MESSAGES: [get_channel_messages(message_ids(&[4, 9]))]}),
        ]
    );
}

#[test]
fn a_reference_of_a_chat_the_store_cannot_name_waits_until_it_can() {
    let result = launched(
        json!({ MESSAGES: [ok(w(&[0x1d73e7ea, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0]))] }),
        vec![],
        vec![
            json!(["seedRefs", [[1, [0, 777], ALICE, 1, 8, [0, 777], false]]]),
            json!(["pause"]),
            json!(["requests", [MESSAGES]]),
            json!(["seed", ["user", [0, 777]]]),
            json!(["waitRefItems", 0]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!({MESSAGES: []}),
            json!({MESSAGES: [get_messages(message_ids(&[8]))]}),
        ]
    );
}

#[test]
fn custom_emoji_are_asked_a_hundred_at_a_time() {
    let result = launched(
        json!({ EMOJI: [ok(vector(&[w(&[0x36f8c871, 1, 0])])), ok(vector(&[]))] }),
        vec![],
        vec![
            json!(["seedRefRange", 4, ALICE, 1, 101]),
            json!(["waitRefItems", 0]),
            json!(["file", 1]),
            json!(["requests", [EMOJI]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            Value::Null,
            json!({EMOJI: [
                join(&[w(&[0xd9ab0f54]), longs(1..101)]),
                join(&[w(&[0xd9ab0f54]), longs(101..102)])
            ]}),
        ]
    );
}

fn forum_topic(id: u32, title: &str) -> Vec<u8> {
    join(&[
        w(&[0xfcdad815, 0, id, T]),
        peer_channel(300),
        text(title),
        w(&[0, 70, 0, 0, 0, 0, 0, 0]),
        peer_user(200),
        w(&[0x99622c0c, 0]),
    ])
}
fn forum_topics(list: &[Vec<u8>]) -> Vec<u8> {
    let top = join(&[
        w(&[0xf901a47e, 1 << 3, 0, 70]),
        peer_channel(300),
        w(&[0xddb5ab75, (1 << 3) | (1 << 4), 7, T]),
        text("top"),
    ]);
    join(&[
        w(&[0xa9ce6e95, 0, list.len() as u32]),
        vector(list),
        vector(&[top]),
        vector(&[]),
        vector(&[user(200)]),
        w(&[50]),
    ])
}

#[test]
fn a_pending_topic_is_asked_by_id_and_its_record_stored() {
    let result = launched(
        json!({ TOPICS_BY_ID: [ok(forum_topics(&[forum_topic(7, "seven"), w(&[0x023f109b, 9])]))] }),
        vec![json!(["megagroup", CHANNEL, {"pts": 50, "forum": true}])],
        vec![
            json!([
                "seedThreadInfos",
                [[CHANNEL, 9, false], [CHANNEL, 7, false]]
            ]),
            json!(["waitThreadInfos", 0]),
            json!(["threadTitle", CHANNEL, 7]),
            json!(["threadTitle", CHANNEL, 9]),
            json!(["requests", [TOPICS_BY_ID]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!("seven"),
            Value::Null,
            json!({TOPICS_BY_ID: [join(&[w(&[0xaf0a4a08]), input_channel_peer(300), ints(&[7, 9])])]}),
        ]
    );
}

#[test]
fn a_direct_messages_topic_is_asked_as_a_saved_dialog() {
    let dialog = join(&[w(&[0x64407ea7, 0]), peer_user(200), w(&[1, 0, 0, 0, 0])]);
    let [a, b] = long(400);
    let top = join(&[
        w(&[0xf901a47e, 1 << 28, 0, 1]),
        peer_channel(400),
        peer_user(200),
        w(&[T]),
        text("top"),
    ]);
    let answer = join(&[
        w(&[0xf83ae221]),
        vector(&[w_saved_dialog(), dialog]),
        vector(&[top]),
        vector(&[]),
        vector(&[user(200)]),
    ]);
    let result = launched(
        json!({ SAVED_BY_ID: [ok(answer)] }),
        vec![],
        vec![
            json!(["monoforum", [2, 400]]),
            json!(["seedThreadInfos", [[[2, 400], 200, false]]]),
            json!(["waitThreadInfos", 0]),
            json!(["threadTitle", [2, 400], 200]),
            json!(["requests", [SAVED_BY_ID]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!(""),
            json!({SAVED_BY_ID: [join(&[
                w(&[0x6f6f9c96, 2, 0x27bcbbfc, a, b, 1, 0]),
                vector(&[input_user(200)])
            ])]}),
        ]
    );
}

fn w_saved_dialog() -> Vec<u8> {
    join(&[w(&[0xbd87cb6c, 0]), peer_user(200), w(&[1])])
}
fn reply_message(id: u32, to: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 3) | (1 << 8), 0, id]),
        peer_user(200),
        peer_user(200),
        w(&[0xddb5ab75, 1 << 4, to]),
        w(&[T + 1]),
        text(body),
    ])
}
fn story_message(id: u32, story: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, (1 << 8) | (1 << 9), 0, id]),
        peer_user(200),
        peer_user(200),
        w(&[T + 1]),
        text("s"),
        w(&[0x68cb6283, 0]),
        peer_user(200),
        w(&[story]),
    ])
}
fn update_list(list: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x74ae4240]),
        vector(list),
        vector(&[user(200)]),
        vector(&[]),
        w(&[T + 1, 0]),
    ])
}
fn new_message_at(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0x1f2b0afd]), message, w(&[pts, 1])])
}
fn edit_message_at(message: Vec<u8>, pts: u32) -> Vec<u8> {
    join(&[w(&[0xe40370a3]), message, w(&[pts, 1])])
}
fn contact_story(id: u32) -> Vec<u8> {
    join(&[
        w(&[0x53a1f8f1, 0, id, T, T + 86400, 0x70322949]),
        text("1"),
        text("a"),
        text(""),
        text(""),
        w(&[0, 0]),
    ])
}
fn story_answer(list: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x63c3dd0a, 0, list.len() as u32]),
        vector(list),
        vector(&[]),
        vector(&[user(200)]),
    ])
}
fn held(bytes: Vec<u8>, gate: &str) -> Value {
    json!({ "ok": bytes, "gate": gate })
}

#[test]
fn an_edit_of_a_waiting_source_registers_nothing_twice_and_raises_its_visibility() {
    let result = launched(
        json!({ MESSAGES: [gated(messages(&[private_message(5, "target")]))] }),
        vec![],
        vec![
            json!(["push", updates(new_message(reply_message(10, 5, "reply")))]),
            json!(["wait", MESSAGES, 1]),
            json!(["refItems"]),
            json!([
                "push",
                update_list(&[edit_message_at(reply_message(10, 5, "edited"), 102)])
            ]),
            json!(["waitText", ALICE, 10, "edited"]),
            json!(["refItems"]),
            json!([
                "push",
                update_list(&[edit_message_at(reply_message(10, 5, "again"), 103)])
            ]),
            json!(["waitText", ALICE, 10, "again"]),
            json!(["refItems"]),
            json!(["release", "answer"]),
            json!(["waitRefItems", 0]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[0, ALICE, ALICE, 10, 5, ALICE, false]]),
            json!([[0, ALICE, ALICE, 10, 5, ALICE, true]]),
            json!([[0, ALICE, ALICE, 10, 5, ALICE, true]]),
            json!({MESSAGES: [get_messages(reply_to_ids(&[10]))]}),
        ]
    );
}

#[test]
fn a_sliced_answer_stores_its_target_and_a_not_modified_one_settles_with_nothing() {
    let slice = join(&[
        w(&[0x5f206716, 0, 1]),
        vector(&[private_message(8, "eight")]),
        vector(&[]),
        vector(&[]),
        vector(&[user(200)]),
    ]);
    let result = launched(
        json!({ MESSAGES: [ok(slice), ok(w(&[0x74535f21, 0]))] }),
        vec![],
        vec![
            json!(["seedRefs", [[1, ALICE, ALICE, 1, 8, ALICE, false]]]),
            json!(["waitRefItems", 0]),
            json!(["seedRefs", [[1, ALICE, ALICE, 1, 9, ALICE, false]]]),
            json!(["waitRefItems", 0]),
            json!(["messages", ALICE]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[8, "eight", T, 68, 0]]),
            json!({MESSAGES: [get_messages(message_ids(&[8])), get_messages(message_ids(&[9]))]}),
        ]
    );
}

#[test]
fn channels_stories_and_topics_of_unusable_peers_wait_without_a_request() {
    let result = launched(
        json!({}),
        vec![json!(["channel", [2, 600], {"noHash": true}])],
        vec![
            json!([
                "seedRefs",
                [
                    [1, [2, 600], [2, 600], 1, 9, [2, 600], false],
                    [2, [0, 778], ALICE, 1, 3, [0, 778], false]
                ]
            ]),
            json!(["seedThreadInfos", [[[2, 999], 7, false]]]),
            json!(["pause"]),
            json!(["refItems"]),
            json!(["threadInfos"]),
            json!(["requests", [CHANNEL_MESSAGES, STORIES, TOPICS_BY_ID]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([
                [1, [2, 600], [2, 600], 1, 9, [2, 600], false],
                [2, [0, 778], ALICE, 1, 3, [0, 778], false]
            ]),
            json!([[[2, 999], 7, false]]),
            json!({CHANNEL_MESSAGES: [], STORIES: [], TOPICS_BY_ID: []}),
        ]
    );
}

#[test]
fn a_channel_answer_stores_the_topic_of_its_target_with_the_message() {
    let target = join(&[
        w(&[0xf901a47e, (1 << 3) | (1 << 14), 0, 9]),
        peer_channel(300),
        w(&[0xddb5ab75, (1 << 3) | (1 << 4), 7, T]),
        text("in topic"),
    ]);
    let answer = channel_messages_with_topics(&[target], &[forum_topic(7, "seven")]);
    let result = launched(
        json!({ CHANNEL_MESSAGES: [ok(answer)] }),
        vec![json!(["megagroup", CHANNEL, {"pts": 50, "forum": true}])],
        vec![
            json!(["seedRefs", [[1, CHANNEL, CHANNEL, 1, 9, CHANNEL, false]]]),
            json!(["waitRefItems", 0]),
            json!(["messages", CHANNEL]),
            json!(["threadTitle", CHANNEL, 7]),
            json!(["requests", [CHANNEL_MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[9, "in topic", T, 68, 0]]),
            json!("seven"),
            json!({CHANNEL_MESSAGES: [get_channel_messages(message_ids(&[9]))]}),
        ]
    );
}

#[test]
fn a_stored_or_known_missing_story_is_not_registered_again() {
    let stories = story_answer(&[w(&[0x51e6ee4f, 3]), contact_story(4)]);
    let result = launched(
        json!({ STORIES: [ok(stories)] }),
        vec![],
        vec![
            json!([
                "seedRefs",
                [
                    [2, ALICE, ALICE, 1, 3, ALICE, false],
                    [2, ALICE, ALICE, 1, 4, ALICE, false]
                ]
            ]),
            json!(["waitRefItems", 0]),
            json!([
                "push",
                update_list(&[
                    new_message_at(story_message(10, 3), 101),
                    new_message_at(story_message(11, 4), 102)
                ])
            ]),
            json!(["waitText", ALICE, 11, "s"]),
            json!(["refItems"]),
            json!(["requests", [STORIES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([]),
            json!({STORIES: [join(&[w(&[0x5774ca74]), input_user(200), ints(&[3, 4])])]}),
        ]
    );
}

#[test]
fn a_source_keeps_loading_until_its_last_reference_settles() {
    let message = join(&[
        w(&[0xf901a47e, (1 << 3) | (1 << 8) | (1 << 9), 0, 10]),
        peer_user(200),
        peer_user(200),
        w(&[0xddb5ab75, 1 << 4, 5]),
        w(&[T + 1]),
        text("both"),
        w(&[0x68cb6283, 0]),
        peer_user(200),
        w(&[3]),
    ]);
    let result = launched(
        json!({
            MESSAGES: [ok(messages(&[private_message(5, "target")]))],
            STORIES: [held(story_answer(&[contact_story(3)]), "story")]
        }),
        vec![],
        vec![
            json!(["references"]),
            json!(["push", updates(new_message(message))]),
            json!(["wait", STORIES, 1]),
            json!(["waitRefItems", 1]),
            json!(["refItems"]),
            json!(["loading", ALICE, 10]),
            json!(["release", "story"]),
            json!(["waitRefItems", 0]),
            json!(["pause"]),
            json!(["loading", ALICE, 10]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[2, ALICE, ALICE, 10, 3, ALICE, false]]),
            json!(true),
            json!(false),
        ]
    );
}

#[test]
fn an_answer_too_old_to_store_is_asked_again() {
    let answer = messages(&[private_message(8, "eight")]);
    let result = launched(
        json!({ MESSAGES: [held(answer.clone(), "old"), held(answer, "fresh")] }),
        vec![],
        vec![
            json!(["answerAge", -1.0]),
            json!(["seedRefs", [[1, ALICE, ALICE, 1, 8, ALICE, false]]]),
            json!(["wait", MESSAGES, 1]),
            json!(["release", "old"]),
            json!(["wait", MESSAGES, 2]),
            json!(["messages", ALICE]),
            json!(["refItems"]),
            json!(["answerAge", null]),
            json!(["release", "fresh"]),
            json!(["waitRefItems", 0]),
            json!(["messages", ALICE]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([]),
            json!([[1, ALICE, ALICE, 1, 8, ALICE, false]]),
            json!([[8, "eight", T, 68, 0]]),
        ]
    );
}

#[test]
fn a_source_deleted_or_edited_in_its_own_batch_registers_at_most_once() {
    let delete = join(&[w(&[0xa20db0e5]), ints(&[10]), w(&[102, 1])]);
    let result = launched(
        json!({ MESSAGES: [gated(messages(&[private_message(6, "six")]))] }),
        vec![],
        vec![
            json!([
                "push",
                update_list(&[
                    new_message_at(reply_message(10, 5, "gone"), 101),
                    delete,
                    new_message_at(reply_message(11, 6, "new"), 103),
                    edit_message_at(reply_message(11, 6, "edited"), 104)
                ])
            ]),
            json!(["wait", MESSAGES, 1]),
            json!(["refItems"]),
            json!(["release", "answer"]),
            json!(["waitRefItems", 0]),
            json!(["requests", [MESSAGES]]),
        ],
    );
    assert_eq!(
        result,
        vec![
            json!([[0, ALICE, ALICE, 11, 6, ALICE, false]]),
            json!({MESSAGES: [get_messages(reply_to_ids(&[11]))]}),
        ]
    );
}
