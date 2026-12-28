use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const HISTORY_TTL: &str = "messages.setHistoryTTL";
const FORUM_PINS: &str = "messages.reorderPinnedForumTopics";
const INVITE: &str = "messages.importChatInvite";
const COLLECTIBLE: &str = "fragment.getCollectibleInfo";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn api_user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn api_chat(id: i64, photo: Bytes) -> Bytes {
    join(&[
        words(&[0x41cbf256, 0]),
        long(id),
        text("Group"),
        photo,
        words(&[2, 1, 2]),
    ])
}
fn no_photo() -> Bytes {
    words(&[0x37c1011c])
}
fn updates(chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[7, 0]),
    ])
}
fn user(id: i64) -> Value {
    json!({"id":[0,id],"kind":"user"})
}
fn group(id: i64, banned: bool) -> Value {
    json!({"id":[1,id],"kind":"group","flag":banned})
}
fn channel(id: i64) -> Value {
    json!({"id":[2,id],"kind":"channel"})
}
fn broadcast(id: i64) -> Value {
    json!({"id":[2,id],"kind":"broadcast"})
}
fn secret(id: i64, user: i64) -> Value {
    json!({"id":[3,id],"kind":"secret","user":[0,user]})
}
struct Case {
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<(usize, Value)>,
    requests: Vec<(&'static str, Vec<Bytes>)>,
}
impl Case {
    fn new(replies: Value) -> Self {
        Case {
            replies,
            actions: vec![],
            trace: vec![],
            requests: vec![],
        }
    }
    fn act(&mut self, action: Value) {
        self.actions.push(action);
    }
    fn see(&mut self, action: Value, expected: Value) {
        self.trace.push((self.actions.len(), expected));
        self.actions.push(action);
    }
    fn run(self) {
        super::require_linked_backend();
        let methods: Vec<&str> = self.requests.iter().map(|(name, _)| *name).collect();
        let input = json!({"replies":self.replies,"actions":self.actions,"methods":methods});
        let output = crate::common::batch("linked-peers_facade_local", &[input]).remove(0);
        let observed = output["trace"].as_array().unwrap();
        for (index, (step, expected)) in self.trace.iter().enumerate() {
            assert_eq!(
                &observed[index], expected,
                "step {step} {}",
                self.actions[*step]
            );
        }
        assert_eq!(observed.len(), self.trace.len());
        let requests: Map<String, Value> = self
            .requests
            .iter()
            .map(|(name, payloads)| (name.to_string(), json!(payloads)))
            .collect();
        assert_eq!(output["requests"], Value::Object(requests));
    }
}
fn done() -> Value {
    json!("done")
}

#[test]
fn collectible_info_parses_every_optional_field_and_equality_checks_each_one() {
    let full = join(&[
        words(&[0x6269af9f, 0x1f, 0x45c1d652, 3]),
        text("Sky"),
        words(&[1, 2, 3, 4, 0x59511722]),
        long(31),
        text("owner.ton"),
        words(&[100]),
        text("USD"),
        long(500),
        text("TON"),
        long(7),
        text("https://x"),
        vector(&[]),
        vector(&[api_user(31, "Ann")]),
    ]);
    let minimal = join(&[
        words(&[0x6269af9f, 0, 101]),
        text("EUR"),
        long(1),
        text("TON"),
        long(2),
        text("u"),
        vector(&[]),
        vector(&[]),
    ]);
    let parsed_full = json!({"subject":["username","gift"],"date":100,"currency":"USD","amount":500,"crypto":"TON","cryptoAmount":7,
        "url":"https://x","bot":true,"backdrop":[3,"Sky",1,2,3,4],"assigned":[0,31],"owner":"owner.ton","wallet":true});
    let parsed_minimal = json!({"subject":["phone","888"],"date":101,"currency":"EUR","amount":1,"crypto":"TON","cryptoAmount":2,
        "url":"u","bot":false,"backdrop":null,"assigned":null,"owner":null,"wallet":false});
    let variants: Vec<Value> = [
        ("", Value::Null),
        ("subject", json!(["phone", "gift"])),
        ("date", json!(99)),
        ("currency", json!("GBP")),
        ("amount", json!(501)),
        ("crypto", json!("BTC")),
        ("cryptoAmount", json!(8)),
        ("url", json!("https://y")),
        ("bot", json!(false)),
        ("backdrop", json!([3, "Sky", 1, 2, 3, 5])),
        ("assigned", json!([0, 32])),
        ("owner", Value::Null),
        ("wallet", json!(false)),
    ]
    .into_iter()
    .map(|(key, value)| {
        let mut variant = parsed_full.clone();
        if !key.is_empty() {
            variant[key] = value;
        }
        variant
    })
    .collect();
    let mut equal = vec![false; 14];
    equal[0] = true;
    equal[1] = true;
    let mut case = Case::new(json!({(COLLECTIBLE):[full, minimal, "USERNAME_NOT_FOUND"]}));
    case.see(
        json!(["collectible", ["username", "gift"]]),
        parsed_full.clone(),
    );
    case.see(json!(["peerNames", [[0, 31]]]), json!([[0, 31]]));
    case.see(json!(["collectible", ["phone", "888"]]), parsed_minimal);
    case.see(json!(["collectible", ["username", "none"]]), Value::Null);
    case.see(json!(["compare", parsed_full, variants]), json!(equal));
    case.requests.push((
        COLLECTIBLE,
        vec![
            join(&[words(&[0xbe1e85ba, 0xe39460a9]), text("gift")]),
            join(&[words(&[0xbe1e85ba, 0xa2e214a4]), text("888")]),
            join(&[words(&[0xbe1e85ba, 0xe39460a9]), text("none")]),
        ],
    ));
    case.run();
}

#[test]
fn bulk_autoremove_skips_unmanageable_and_unchanged_chats_and_updates_secret_chats_locally() {
    let chats = json!([
        [0, 31],
        [0, 32],
        [0, 33],
        [1, 41],
        [1, 42],
        [2, 51],
        [2, 52],
        [2, 53],
        [3, 61],
        [0, 99]
    ]);
    let mut case = Case::new(json!({(HISTORY_TTL): vec!["TEST_ERROR"; 4]}));
    case.act(json!([
        "peers",
        [
            user(31),
            user(32),
            {"id":[0,33],"kind":"bot"},
            group(41, true),
            group(42, false),
            channel(51),
            channel(52),
            broadcast(53),
            secret(61, 31)
        ]
    ]));
    case.act(json!(["cached", [0, 31], "user", 60]));
    case.act(json!(["cached", [1, 42], "group", 30]));
    case.act(json!(["cached", [2, 51], "channel", 60]));
    case.act(json!(["secretState", [3, 61]]));
    case.see(json!(["setTimeouts", chats, 60]), done());
    case.see(json!(["waitRequests", HISTORY_TTL, 3]), json!(3));
    case.see(json!(["secretInfo", [3, 61]]), json!([60, 60, false, 0]));
    case.see(json!(["setTimeouts", [[0, 31], [0, 32]], null]), done());
    case.see(json!(["waitRequests", HISTORY_TTL, 4]), json!(4));
    let request = |peer: Bytes, period: u32| join(&[words(&[0xb80e5fe4]), peer, words(&[period])]);
    let peer_user = |id: i64| join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)]);
    case.requests.push((
        HISTORY_TTL,
        vec![
            request(peer_user(32), 60),
            request(join(&[words(&[0x35a95cb9]), long(42)]), 60),
            request(join(&[words(&[0x27bcbbfc]), long(52), long(2052)]), 60),
            request(peer_user(31), 0),
        ],
    ));
    case.run();
}

#[test]
fn removing_chats_clears_list_entries_and_interface_state_and_terminates_secret_chats() {
    let mut case = Case::new(json!({}));
    case.act(json!(["peers", [user(31), secret(61, 31), secret(62, 31)]]));
    case.act(json!(["chat", [0, 31], false, 20, 0, false]));
    case.act(json!(["chat", [3, 61], false, 30, 0, false]));
    case.act(json!(["secretState", [3, 61]]));
    case.act(json!(["secretState", [3, 62]]));
    case.see(json!(["index", [0, 31]]), json!(0));
    case.see(json!(["index", [3, 61]]), json!(0));
    case.see(json!(["setState", [0, 31], null, {"opaque":[5]}]), done());
    case.see(json!(["removeChats", [[0, 31], [3, 61]], false]), done());
    case.see(json!(["index", [0, 31]]), Value::Null);
    case.see(json!(["index", [3, 61]]), Value::Null);
    case.see(json!(["state", [0, 31], null]), Value::Null);
    case.see(json!(["secretInfo", [3, 61]]), json!([null, null, true, 1]));
    case.see(json!(["terminate", [3, 62]]), done());
    case.see(json!(["secretInfo", [3, 62]]), json!([null, null, true, 1]));
    case.see(json!(["terminate", [3, 62]]), done());
    case.see(json!(["secretInfo", [3, 62]]), json!([null, null, true, 1]));
    case.run();
}

#[test]
fn next_unread_channel_takes_only_the_newest_unread_match_of_each_list() {
    let result = |id: i64, count: i64, location: Value| json!([[2, id], count, location]);
    let filters = json!([
        null,
        {"id":2,"title":"Work","peers":[[2,71]]},
        {"id":3,"title":"News","peers":[[2,72]]},
        {"id":4,"title":"Empty","peers":[[0,31]]}
    ]);
    let mut case = Case::new(json!({}));
    case.act(json!([
        "peers",
        [
            user(31),
            broadcast(71),
            broadcast(72),
            broadcast(73),
            broadcast(74),
            broadcast(76),
            channel(75)
        ]
    ]));
    case.see(json!(["nextChannel", [0, 31], null]), Value::Null);
    case.act(json!(["chat", [2, 71], false, 10, 2, false]));
    case.act(json!(["chat", [2, 72], false, 20, 5, false]));
    case.act(json!(["chat", [2, 75], false, 30, 3, false]));
    case.act(json!(["chat", [2, 73], true, 40, 4, false]));
    case.act(json!(["chat", [2, 76], true, 5, 1, false]));
    case.act(json!(["chat", [0, 31], false, 60, 1, false]));
    case.see(
        json!(["nextChannel", [0, 31], null]),
        result(72, 5, json!("same")),
    );
    case.see(
        json!(["nextChannel", [2, 72], null]),
        result(73, 4, json!("archived")),
    );
    case.see(
        json!(["nextChannel", [2, 76], null]),
        result(73, 4, json!("same")),
    );
    case.see(
        json!(["nextChannel", [2, 73], null]),
        result(72, 5, json!("unarchived")),
    );
    case.see(json!(["filters", filters]), json!(4));
    case.see(
        json!(["nextChannel", [0, 31], 2]),
        result(71, 2, json!("same")),
    );
    case.see(
        json!(["nextChannel", [0, 31], 3]),
        result(72, 5, json!("same")),
    );
    case.see(
        json!(["nextChannel", [0, 31], 4]),
        result(71, 2, json!(["folder", 2, "Work"])),
    );
    case.see(
        json!(["nextChannel", [2, 71], 2]),
        result(72, 5, json!(["folder", 3, "News"])),
    );
    case.see(json!(["nextChannel", [0, 31], 9]), Value::Null);
    case.act(json!(["chat", [2, 74], false, 50, 0, true]));
    case.see(
        json!(["nextChannel", [0, 31], null]),
        result(73, 4, json!("archived")),
    );
    case.see(json!(["nextChannel", [2, 73], null]), Value::Null);
    case.see(
        json!(["filters", [{"id":4,"title":"Empty","peers":[[0,31]]}]]),
        json!(1),
    );
    case.see(json!(["nextChannel", [0, 31], 4]), Value::Null);
    case.run();
}

#[test]
fn next_unread_topic_skips_the_current_read_empty_and_unreadable_threads() {
    let mut case = Case::new(json!({}));
    case.act(json!(["peers", [channel(81)]]));
    case.act(json!(["thread", [2, 81], 1, 2, [11, 100], false]));
    case.act(json!(["thread", [2, 81], 2, 0, [12, 500], false]));
    case.act(json!(["thread", [2, 81], 3, 1, null, false]));
    case.act(json!(["thread", [2, 81], 4, 4, [14, 300], false]));
    case.act(json!(["thread", [2, 81], 5, 3, [15, 400], true]));
    case.act(json!(["thread", [2, 81], 6, 1, [16, 250], false]));
    case.act(json!(["thread", [2, 81], 7, 5, [17, 450, 1], false]));
    case.see(json!(["nextTopic", [2, 81], 4]), json!([6, 1]));
    case.see(json!(["nextTopic", [2, 81], 6]), json!([4, 4]));
    case.see(json!(["nextTopic", [2, 99], 6]), Value::Null);
    case.run();
}

#[test]
fn interface_state_keeps_clear_times_override_timestamps_and_queues_cloud_drafts_only() {
    let draft = json!(["hi", 100, 4]);
    let full = json!([[1, 2], [[0, 31], 5, 90], [0, 50], draft]);
    let media_only = json!([null, null, [1, 200], null]);
    let empty = json!([null, null, null, null]);
    let mut case = Case::new(json!({}));
    case.act(json!(["peers", [user(31), channel(81), secret(61, 31)]]));
    case.see(json!(["state", [0, 31], null]), Value::Null);
    case.see(
        json!(["stored", [0, 31], null]),
        json!([["none", []], false]),
    );
    case.see(
        json!(["setState", [0, 31], null, {"opaque":[1,2],"scroll":[5,90],"media":[0,50],"input":{"text":"hi","time":100,"reply":4}}]),
        done(),
    );
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[100, [4], full, false, [[0, null]]], false]),
    );
    case.see(json!(["state", [0, 31], null]), full.clone());
    case.see(
        json!(["setState", [0, 31], null, {"opaque":[1,2],"scroll":[5,90],"media":[0,50],"input":{"text":"hi","time":100,"reply":4}}]),
        done(),
    );
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[100, [4], full, false, [[0, null]]], false]),
    );
    case.see(
        json!(["setState", [0, 31], null, {"media":[1,200]}]),
        done(),
    );
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[200, [], media_only, true, [[1, null]]], false]),
    );
    case.see(json!(["setState", [0, 31], null, {}]), done());
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[null, [], empty, true, [[1, null]]], true]),
    );
    case.see(
        json!(["setState", [0, 31], null, {"media":[1,150],"input":{"text":"new","time":120}}]),
        done(),
    );
    case.see(
        json!(["stored", [0, 31], null]),
        json!([
            [
                150,
                [],
                [null, null, [1, 150], ["new", 120, null]],
                false,
                [[2, null]]
            ],
            false
        ]),
    );
    case.see(
        json!(["setState", [2, 81], 7, {"input":{"text":"t","time":30}}]),
        done(),
    );
    case.see(
        json!(["stored", [2, 81], 7]),
        json!([
            [30, [], [null, null, null, ["t", 30, null]], false, [[0, 7]]],
            false
        ]),
    );
    case.see(
        json!(["state", [2, 81], 7]),
        json!([null, null, null, ["t", 30, null]]),
    );
    case.see(json!(["setState", [2, 81], 7, {}]), done());
    case.see(
        json!(["stored", [2, 81], 7]),
        json!([[null, [], empty, true, [[1, 7]]], false]),
    );
    case.see(json!(["setState", [2, 81], 7, {}]), done());
    case.see(
        json!(["stored", [2, 81], 7]),
        json!([[null, [], empty, true, [[1, 7]]], true]),
    );
    case.see(
        json!(["setState", [3, 61], null, {"input":{"text":"s","time":40}}]),
        done(),
    );
    case.see(
        json!(["stored", [3, 61], null]),
        json!([
            [40, [], [null, null, null, ["s", 40, null]], false, []],
            false
        ]),
    );
    case.see(
        json!(["setState", [3, 61], 3, {"input":{"text":"s","time":41}}]),
        done(),
    );
    case.see(
        json!(["stored", [3, 61], 3]),
        json!([
            [41, [], [null, null, null, ["s", 41, null]], false, []],
            false
        ]),
    );
    case.act(json!(["corruptState", [0, 31], [1, 2, 3]]));
    case.see(json!(["state", [0, 31], null]), empty.clone());
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[null, [], empty, false, [[2, null]]], false]),
    );
    case.act(json!(["corruptState", [0, 31], []]));
    case.see(json!(["state", [0, 31], null]), empty.clone());
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[null, [], empty, false, [[2, null]]], false]),
    );
    case.act(json!(["corruptState", [0, 31], null]));
    case.see(json!(["state", [0, 31], null]), Value::Null);
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[null, [], null, false, [[2, null]]], false]),
    );
    case.act(json!(["untypedDraftState", [0, 31]]));
    case.see(json!(["state", [0, 31], null]), Value::Null);
    case.see(
        json!(["stored", [0, 31], null]),
        json!([[null, [], null, false, [[2, null]]], false]),
    );
    case.see(json!(["persistent", [0, 31]]), Value::Null);
    case.act(json!(["setPersistent", [0, 31], [9, 8]]));
    case.see(json!(["persistent", [0, 31]]), json!([9, 8]));
    case.act(json!(["setPersistent", [0, 31], null]));
    case.see(json!(["persistent", [0, 31]]), Value::Null);
    case.run();
}

#[test]
fn pinning_topics_enforces_saved_message_and_forum_limits_before_reordering() {
    let mut case = Case::new(json!({(FORUM_PINS):["TEST_ERROR","TEST_ERROR"]}));
    case.act(json!(["peers", [user(1000), channel(81), channel(82)]]));
    case.act(json!(["pins", [0, 1000], [1, 2, 3, 4, 5]]));
    case.see(json!(["togglePin", [0, 1000], 6]), json!("limitReached(5)"));
    case.see(json!(["togglePin", [0, 1000], 3]), done());
    case.see(json!(["pinned", [0, 1000]]), json!([1, 2, 4, 5]));
    case.see(json!(["togglePin", [0, 1000], 9]), done());
    case.see(json!(["pinned", [0, 1000]]), json!([9, 1, 2, 4, 5]));
    case.act(json!(["pins", [2, 82], [1, 2, 3, 4, 5]]));
    case.see(json!(["togglePin", [2, 82], 6]), json!("limitReached(5)"));
    case.act(json!(["appConfig", {"topics_pinned_limit":2}]));
    case.act(json!(["pins", [2, 81], [1, 2]]));
    case.see(json!(["togglePin", [2, 81], 3]), json!("limitReached(2)"));
    case.see(json!(["togglePin", [2, 81], 2]), json!("generic"));
    case.see(json!(["pinned", [2, 81]]), json!([1]));
    case.see(json!(["togglePin", [2, 81], 5]), json!("generic"));
    case.see(json!(["pinned", [2, 81]]), json!([5, 1]));
    case.see(json!(["togglePin", [2, 99], 1]), json!("generic"));
    case.see(json!(["pinned", [2, 99]]), json!([]));
    let request = |order: &[u32]| {
        let mut data = join(&[
            words(&[0x0e7841f0, 1, 0x27bcbbfc]),
            long(81),
            long(2081),
            words(&[0x1cb5c415, order.len() as u32]),
        ]);
        data.extend(words(order));
        data
    };
    case.requests
        .push((FORUM_PINS, vec![request(&[1]), request(&[5, 1])]));
    case.run();
}

#[test]
fn removing_forum_threads_deletes_history_and_resets_only_listed_thread_settings() {
    let mut case = Case::new(json!({}));
    case.act(json!(["peers", [channel(81)]]));
    for (thread, message) in [(5, 11), (6, 12), (7, 13)] {
        case.act(json!(["thread", [2, 81], thread, 1, [message, 100], false]));
    }
    for thread in [5, 6, 7] {
        case.see(json!(["threadMute", [2, 81], thread, 2147483647]), done());
    }
    case.see(
        json!(["threadData", [2, 81], 5]),
        json!([true, 1, 0, ["muted", 2147483647]]),
    );
    case.see(json!(["removeThreadSettings", [2, 81], [5, 6]]), done());
    case.see(
        json!(["threadData", [2, 81], 5]),
        json!([true, 1, 0, "default"]),
    );
    case.see(
        json!(["threadData", [2, 81], 6]),
        json!([true, 1, 0, "default"]),
    );
    case.see(
        json!(["threadData", [2, 81], 7]),
        json!([true, 1, 0, ["muted", 2147483647]]),
    );
    case.see(json!(["removeThread", [2, 81], 5]), done());
    case.see(
        json!(["threadData", [2, 81], 5]),
        json!([false, 0, 1, null]),
    );
    case.see(
        json!(["threadData", [2, 81], 6]),
        json!([true, 1, 0, "default"]),
    );
    case.see(json!(["removeThreads", [2, 81], [6, 7]]), done());
    case.see(
        json!(["threadData", [2, 81], 6]),
        json!([false, 0, 1, null]),
    );
    case.see(
        json!(["threadData", [2, 81], 7]),
        json!([false, 0, 1, null]),
    );
    case.run();
}

#[test]
fn moving_chats_between_lists_and_resetting_all_notification_settings() {
    let mut case = Case::new(json!({}));
    case.act(json!(["peers", [user(31), user(32)]]));
    case.act(json!(["chat", [0, 31], false, 20, 0, false]));
    case.act(json!(["chat", [0, 32], false, 30, 0, false]));
    case.see(json!(["move", [[0, 31], [0, 32]], true]), done());
    case.see(json!(["index", [0, 31]]), json!(1));
    case.see(json!(["index", [0, 32]]), json!(1));
    case.see(json!(["move", [[0, 31]], false]), done());
    case.see(json!(["index", [0, 31]]), json!(0));
    case.see(json!(["index", [0, 32]]), json!(1));
    case.see(json!(["mute", [0, 31], 2147483647]), done());
    case.see(
        json!(["settings", [0, 31]]),
        json!([["muted", 2147483647], ["muted", 2147483647]]),
    );
    case.see(json!(["resetSettings"]), done());
    case.see(
        json!(["settings", [0, 31]]),
        json!([["muted", 2147483647], ["muted", 2147483647]]),
    );
    case.run();
}

#[test]
fn joining_by_link_resolves_web_views_missing_chats_and_stored_groups() {
    let web_view = join(&[
        words(&[0x61ca29d3]),
        long(700),
        long(55),
        vector(&[api_user(700, "Gate")]),
    ]);
    let empty = join(&[words(&[0x445663a7]), updates(&[])]);
    let joined = join(&[words(&[0x445663a7]), updates(&[api_chat(42, no_photo())])]);
    let mut case = Case::new(json!({(INVITE):[web_view, empty, joined, "INVITE_REQUEST_SENT"]}));
    case.act(json!(["peers", [group(42, false)]]));
    case.see(json!(["join", "a"]), json!(["webView", [0, 700], 55]));
    case.see(json!(["join", "b"]), json!(["joined", null]));
    case.see(json!(["join", "c"]), json!(["joined", [1, 42]]));
    case.see(json!(["join", "d"]), json!(["error", "requestSent"]));
    let request = |hash: &str| join(&[words(&[0xde91436e]), text(hash)]);
    case.requests.push((
        INVITE,
        ["a", "b", "c", "d"].iter().map(|x| request(x)).collect(),
    ));
    case.run();
}

#[test]
fn premium_requirement_needs_a_flagged_user_and_no_incoming_history() {
    let mut case = Case::new(json!({}));
    case.act(json!([
        "peers",
        [
            {"id":[0,32],"kind":"user","requirePremium":true},
            user(33),
            {"id":[0,34],"kind":"user","requirePremium":true},
            group(42, false)
        ]
    ]));
    case.see(json!(["premium", [0, 32]]), json!(false));
    case.act(json!(["peers", [user(1000)]]));
    case.see(json!(["premium", [0, 1000]]), json!(false));
    case.see(json!(["premium", [1, 42]]), json!(false));
    case.see(json!(["premium", [0, 99]]), json!(false));
    case.see(json!(["premium", [0, 33]]), json!(false));
    case.see(json!(["premium", [0, 32]]), json!(true));
    case.act(json!(["cachedPremium", [0, 32], false]));
    case.see(json!(["premium", [0, 32]]), json!(false));
    case.act(json!(["cachedPremium", [0, 32], true]));
    case.see(json!(["premium", [0, 32]]), json!(true));
    case.act(json!(["message", [0, 32], 4, false]));
    case.see(json!(["premium", [0, 32]]), json!(true));
    case.act(json!(["message", [0, 32], 5, true]));
    case.see(json!(["premium", [0, 32]]), json!(false));
    case.act(json!(["observePremium", [0, 34]]));
    case.see(json!(["liveValues", 1]), json!([true]));
    case.act(json!(["message", [0, 34], 6, true]));
    case.see(json!(["liveValues", 2]), json!([true, false]));
    case.act(json!(["peers", [{"id":[0,1000],"kind":"user","premium":true}]]));
    case.act(json!(["peers", [{"id":[0,35],"kind":"user","requirePremium":true}]]));
    case.see(json!(["premium", [0, 35]]), json!(false));
    case.see(json!(["viewAsTopics", true]), json!(true));
    case.see(json!(["viewAsTopics", false]), json!(false));
    case.run();
}

#[test]
fn discussion_groups_and_group_photo_uploads_are_mapped_through_the_facade() {
    let chats = join(&[words(&[0x64ff9fd5]), vector(&[api_chat(42, no_photo())])]);
    let photo = join(&[words(&[0x1c6e1c11, 0]), long(555), words(&[4])]);
    let edited = updates(&[api_chat(42, photo)]);
    let full = join(&[
        words(&[0xe5d7d19c, 0x2633421b, 0]),
        long(42),
        text("about"),
        words(&[0x8763d3e1, 0]),
        long(42),
        words(&[0x99622c0c, 0]),
        vector(&[]),
        vector(&[]),
    ]);
    let mut case = Case::new(json!({
        "channels.getGroupsForDiscussion":[chats],
        "messages.editChatPhoto":[edited],
        "messages.getFullChat":[full]
    }));
    case.act(json!(["peers", [group(42, false)]]));
    case.see(json!(["discussionGroups"]), json!([[1, 42]]));
    case.see(
        json!(["groupPhoto", [1, 42]]),
        json!([[[1, 2]], [[[80, 80], [640, 640]]]]),
    );
    case.requests.push((
        "channels.getGroupsForDiscussion",
        vec![words(&[0xf5dad378])],
    ));
    case.requests.push((
        "messages.getFullChat",
        vec![join(&[words(&[0xaeb00b34]), long(42)])],
    ));
    case.requests.push((
        "messages.editChatPhoto",
        vec![join(&[
            words(&[0x35ddd674]),
            long(42),
            words(&[0xbdcdaec0, 1, 0xf52ff27f]),
            long(0),
            words(&[0]),
            text(""),
            text(""),
        ])],
    ));
    case.run();
}
