use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const SET: &str = "messages.setShareTheme";
const BACKDROPS: &str = "messages.getShareThemeBackdrops";
const EMOJI: &str = "messages.getCustomEmojiDocuments";
const FULL_USER: &str = "users.getFullUser";
const QUERY: &str = "bots.getProfileWidgetQueryAnswer";
const PUBLIC: &str = "bots.getProfileWidgetPublicData";
const EDIT: &str = "bots.editProfileWidgetData";
const EDIT_CHAT: &str = "bots.editProfileWidgetChatData";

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
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}
fn peer_user(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn user(id: i64) -> Value {
    json!({"id":[0,id],"kind":"user"})
}
struct Case {
    actions: Vec<Value>,
    trace: Vec<(usize, Value)>,
}
impl Case {
    fn act(&mut self, action: Value) {
        self.actions.push(action);
    }
    fn see(&mut self, action: Value, expected: Value) {
        self.trace.push((self.actions.len(), expected));
        self.actions.push(action);
    }
    fn set(&mut self, action: Value, outcome: Value, theme: Value) {
        self.trace.push((self.actions.len(), outcome));
        self.trace.push((self.actions.len(), theme));
        self.actions.push(action);
    }
    fn run(self, replies: Value, requests: Vec<(&str, Vec<Bytes>)>) {
        super::require_linked_backend();
        let methods: Vec<&str> = requests.iter().map(|(name, _)| *name).collect();
        let input = json!({"replies":replies,"actions":self.actions,"methods":methods});
        let output = crate::common::batch("linked-peers_share_widget", &[input]).remove(0);
        let observed = output["trace"].as_array().unwrap();
        for (index, (step, expected)) in self.trace.iter().enumerate() {
            assert_eq!(
                &observed[index], expected,
                "step {step} {}",
                self.actions[*step]
            );
        }
        assert_eq!(observed.len(), self.trace.len());
        let requests: Map<String, Value> = requests
            .iter()
            .map(|(name, payloads)| (name.to_string(), json!(payloads)))
            .collect();
        assert_eq!(output["requests"], Value::Object(requests));
    }
}
fn case() -> Case {
    Case {
        actions: vec![],
        trace: vec![],
    }
}

#[test]
fn share_themes_are_read_from_cached_data_and_rolled_back_when_the_server_refuses() {
    let mut case = case();
    case.act(json!(["peers", [user(31), user(32), {"id":[2,81],"kind":"channel"}]]));
    case.see(json!(["local", [0, 31]]), Value::Null);
    case.act(json!(["cached", [0, 31], "user", null]));
    case.see(json!(["local", [0, 31]]), Value::Null);
    case.act(json!(["cached", [0, 31], "user", "default"]));
    case.see(json!(["local", [0, 31]]), json!("default"));
    case.see(json!(["get", [0, 31]]), json!("default"));
    case.act(json!(["cached", [2, 81], "channel", ["gift", "old"]]));
    case.see(json!(["local", [2, 81]]), json!(["gift", "old"]));
    case.act(json!(["cached", [1, 41], "group", null]));
    case.see(json!(["local", [1, 41]]), json!("default"));
    let both = json!(["emoji", ["A", 5], 3]);
    case.set(
        json!(["set", [0, 31], ["emoji", ["A", 5], 3], SET, 1]),
        json!(1),
        both.clone(),
    );
    case.set(
        json!(["set", [0, 31], ["emoji", [], null]]),
        json!("generic"),
        both.clone(),
    );
    case.set(
        json!(["set", [0, 31], ["emoji", null, 7]]),
        json!("generic"),
        both.clone(),
    );
    case.set(
        json!(["set", [0, 31], ["emoji", ["B"], null]]),
        json!("generic"),
        both.clone(),
    );
    case.set(
        json!(["set", [2, 81], "default"]),
        json!("generic"),
        json!(["gift", "old"]),
    );
    case.set(
        json!(["set", [2, 81], ["gift", "new", "abc"]]),
        json!("generic"),
        json!(["gift", "new"]),
    );
    case.set(
        json!(["set", [2, 81], ["gift", "new", [0, 99]]]),
        json!("generic"),
        json!(["gift", "new"]),
    );
    case.set(
        json!(["set", [0, 99], "default"]),
        json!("generic"),
        Value::Null,
    );
    case.set(
        json!(["set", [0, 32], "default", SET, 7]),
        json!(7),
        Value::Null,
    );
    let request = |peer: Bytes, theme: Bytes| join(&[words(&[0x698a9b1a]), peer, theme]);
    let channel = join(&[words(&[0x27bcbbfc]), long(81), long(2081)]);
    let emoji = |flags: u32, backdrop: Option<u32>, reactions: Vec<Bytes>| {
        let mut data = words(&[0x64b334e1, flags]);
        if let Some(value) = backdrop {
            data.extend(words(&[value]));
        }
        if !reactions.is_empty() {
            data.extend(vector(&reactions));
        }
        data
    };
    let builtin = |value: &str| join(&[words(&[0x1b2286b8]), text(value)]);
    let default = words(&[0x95ace84f]);
    case.run(
        json!({(SET): [yes(), "BAD", "BAD", "BAD", "BAD", "BAD"]}),
        vec![(
            SET,
            vec![
                request(
                    peer_user(31),
                    emoji(
                        3,
                        Some(3),
                        vec![builtin("A"), join(&[words(&[0x8935fc73]), long(5)])],
                    ),
                ),
                request(peer_user(31), default.clone()),
                request(peer_user(31), emoji(1, Some(7), vec![])),
                request(peer_user(31), emoji(2, None, vec![builtin("B")])),
                request(channel.clone(), default.clone()),
                request(
                    channel,
                    join(&[words(&[0x3fb92b5b, 0x2085c238]), text("abc")]),
                ),
                request(peer_user(32), default),
            ],
        )],
    );
}

#[test]
fn share_theme_backdrops_are_cached_by_hash_and_preloading_requests_theme_files() {
    let option = |id: u32, name: &str| {
        join(&[
            words(&[0x45c1d652, id]),
            text(name),
            words(&[id + 1, id + 2, id + 3, id + 4]),
        ])
    };
    let row = |id: u32, name: &str| json!([id, name, id + 1, id + 2, id + 3, id + 4]);
    let first = join(&[
        words(&[0xaaeadce0, 11]),
        vector(&[option(10, "One"), option(20, "Two")]),
    ]);
    let second = join(&[words(&[0xaaeadce0, 12]), vector(&[option(30, "Three")])]);
    let old = json!([row(10, "One"), row(20, "Two")]);
    let new = json!([row(30, "Three")]);
    let mut case = case();
    case.act(json!(["peers", [user(31)]]));
    case.see(json!(["backdrops"]), json!([old]));
    case.see(json!(["backdrops"]), json!([old]));
    case.see(json!(["backdrops"]), json!([old, new]));
    case.see(json!(["backdrops"]), json!([new]));
    case.act(json!([
        "cached",
        [0, 31],
        "user",
        ["emoji", ["A", 9], null]
    ]));
    case.see(json!(["preload", [0, 31], EMOJI, 1]), json!(1));
    case.act(json!(["cached", [0, 31], "user", ["emoji", ["A"], 2]]));
    case.see(json!(["preload", [0, 31], BACKDROPS, 6]), json!(6));
    case.act(json!(["cached", [0, 31], "user", "default"]));
    case.see(json!(["preload", [0, 31], BACKDROPS, 7]), json!(7));
    case.act(json!(["cached", [0, 31], "user", ["gift", "plain"]]));
    case.see(json!(["preload", [0, 31], BACKDROPS, 8]), json!(8));
    case.act(json!(["cached", [0, 31], "user", null]));
    case.see(json!(["preload", [0, 31], BACKDROPS, 9]), json!(9));
    let request = |hash: u32| words(&[0xf4599ef2, hash]);
    case.run(
        json!({
            (BACKDROPS): [first, words(&[0x7a3f6dff]), second, "BAD"],
            (EMOJI): [vector(&[])]
        }),
        vec![
            (
                BACKDROPS,
                [0, 11, 11, 12, 12, 12, 12, 12, 12]
                    .iter()
                    .map(|hash| request(*hash))
                    .collect(),
            ),
            (
                EMOJI,
                vec![join(&[words(&[0xd9ab0f54, 0x1cb5c415, 1]), long(9)])],
            ),
        ],
    );
}

#[test]
fn bot_widget_requests_map_answers_refusals_and_stored_public_data() {
    let answer = |value: Option<&str>| match value {
        Some(value) => join(&[words(&[0x95b73023, 1]), text(value)]),
        None => words(&[0x95b73023, 0]),
    };
    let updated = |hash: i64, data: &str, period: u32| {
        join(&[
            words(&[0x04493bff]),
            long(hash),
            text(data),
            words(&[period]),
        ])
    };
    let widget = |data: Value, hash: Value| json!([true, false, [1], data, hash, null]);
    let mut case = case();
    case.act(json!(["peers", [{"id":[0,700],"kind":"bot"}, user(31)]]));
    case.act(json!(["seedWidget", [0, 700]]));
    case.see(
        json!(["query", [0, 99], "q", false, 15]),
        json!(["error", "failed"]),
    );
    case.see(
        json!(["query", [0, 700], "q", true, 15]),
        json!(["value", "ok"]),
    );
    case.see(
        json!(["query", [0, 700], "q", false, 15]),
        json!(["value", null]),
    );
    case.see(
        json!(["query", [0, 700], "q", false, 15]),
        json!(["error", "timeout"]),
    );
    case.see(
        json!(["query", [0, 700], "q", false, 15]),
        json!(["error", "rateLimited"]),
    );
    case.see(
        json!(["query", [0, 700], "q", false, 15]),
        json!(["error", "failed"]),
    );
    case.see(
        json!(["query", [0, 700], "q", false, 1]),
        json!(["error", "timeout"]),
    );
    case.see(
        json!(["publicData", [0, 99], null]),
        json!(["error", "generic"]),
    );
    case.see(
        json!(["publicData", [0, 700], null]),
        json!(["value", ["notModified", 60]]),
    );
    case.see(
        json!(["widget", [0, 700]]),
        widget(Value::Null, Value::Null),
    );
    case.see(
        json!(["publicData", [0, 700], 4]),
        json!(["value", ["updated", 5, "{}", 30]]),
    );
    case.see(json!(["widget", [0, 700]]), widget(json!("{}"), json!(5)));
    case.see(
        json!(["publicData", [0, 700], 5]),
        json!(["value", ["updated", 6, "", 30]]),
    );
    case.see(json!(["widget", [0, 700]]), widget(Value::Null, json!(6)));
    case.see(
        json!(["publicData", [0, 31], 0]),
        json!(["value", ["updated", 8, "x", 30]]),
    );
    case.see(json!(["widget", [0, 31]]), Value::Null);
    case.see(
        json!(["publicData", [0, 700], 0]),
        json!(["error", "generic"]),
    );
    case.see(json!(["editData", "d", null]), Value::Null);
    case.see(json!(["editData", "d", 100]), json!(["error", "generic"]));
    case.see(json!(["editData", "d", null]), json!(["error", "generic"]));
    case.see(
        json!(["editChatData", [0, 99], "c"]),
        json!(["error", "generic"]),
    );
    case.see(json!(["editChatData", [0, 31], "c"]), Value::Null);
    case.see(
        json!(["editChatData", [0, 31], "c"]),
        json!(["error", "generic"]),
    );
    case.see(
        json!(["editChatData", [0, 31], "c"]),
        json!(["error", "generic"]),
    );
    case.see(
        json!(["pollDelays", [0, 5, 42, 100000]]),
        json!([5, 5, 42, 3600]),
    );
    case.see(json!(["poll", [0, 700], 7]), json!(7));

    let query = |flags: u32| {
        join(&[
            words(&[0x85748074]),
            input_user(700),
            words(&[0x16d8cf0b, flags]),
            text("q"),
        ])
    };
    let public = |hash: i64| join(&[words(&[0x72a0d773]), input_user(700), long(hash)]);
    let other = join(&[words(&[0x72a0d773]), input_user(31), long(0)]);
    let chat = join(&[words(&[0xfcc22359]), input_user(31), text("c")]);
    let edit = |flags: u32, cache: Option<u32>| {
        let mut data = words(&[0x35ff9572, flags]);
        if let Some(value) = cache {
            data.extend(words(&[value]));
        }
        data.extend(text("d"));
        data
    };
    case.run(
        json!({
            (QUERY): [answer(Some("ok")), answer(None), "WIDGET_RESPONSE_TIMEOUT", "FLOOD_WAIT_3", "BAD"],
            (PUBLIC): [words(&[0xb9196e57, 60]), updated(5, "{}", 30), updated(6, "", 30), updated(8, "x", 30), "BAD",
                updated(7, "p", 0), words(&[0xb9196e57, 100000])],
            (EDIT): [yes(), no(), "BAD"],
            (EDIT_CHAT): [yes(), no(), "BAD"]
        }),
        vec![
            (
                QUERY,
                vec![query(1), query(0), query(0), query(0), query(0), query(0)],
            ),
            (
                PUBLIC,
                vec![
                    public(0),
                    public(4),
                    public(5),
                    other,
                    public(0),
                    public(6),
                    public(7),
                ],
            ),
            (EDIT, vec![edit(0, None), edit(1, Some(100)), edit(0, None)]),
            (EDIT_CHAT, vec![chat; 3]),
        ],
    );
}

#[test]
fn bot_widget_updates_replace_the_widget_and_patch_only_its_chat_data() {
    let update = |widget: Option<Bytes>| {
        let body = match widget {
            Some(widget) => join(&[words(&[0x8ecbfbed, 1]), long(700), widget]),
            None => join(&[words(&[0x8ecbfbed, 0]), long(700)]),
        };
        join(&[
            words(&[0x74ae4240]),
            vector(&[body]),
            vector(&[]),
            vector(&[]),
            words(&[0, 0]),
        ])
    };
    let chat_data = |value: &str| {
        join(&[
            words(&[0x74ae4240]),
            vector(&[join(&[words(&[0xe8c61aa8]), long(700), text(value)])]),
            vector(&[]),
            vector(&[]),
            words(&[0, 0]),
        ])
    };
    let widget = join(&[
        words(&[0x7c1a8022, 15]),
        text("PL"),
        text("pub"),
        long(44),
        text("chat"),
    ]);
    let full = |chat: Value| json!([true, true, [80, 76], "pub", 44, chat]);
    let mut case = case();
    case.act(json!(["peers", [{"id":[0,700],"kind":"bot"}]]));
    case.act(json!(["seedWidget", [0, 700]]));
    case.act(json!(["startUpdates"]));
    case.act(json!(["updates", update(Some(widget))]));
    case.see(
        json!(["waitWidget", [0, 700], full(json!("chat"))]),
        full(json!("chat")),
    );
    case.act(json!(["updates", chat_data("next")]));
    case.see(
        json!(["waitWidget", [0, 700], full(json!("next"))]),
        full(json!("next")),
    );
    case.act(json!(["updates", chat_data("")]));
    case.see(
        json!(["waitWidget", [0, 700], full(Value::Null)]),
        full(Value::Null),
    );
    case.act(json!(["updates", update(None)]));
    case.see(json!(["waitWidget", [0, 700], null]), Value::Null);
    case.run(
        json!({
            "updates.getDifference": [words(&[0x5d75a138, 0, 0])]
        }),
        vec![(
            "updates.getDifference",
            vec![words(&[0x19c2f763, 1, 1, 10000, 1, 0])],
        )],
    );
}

#[test]
fn server_share_themes_drop_unusable_reactions_and_missing_themes_resolve_to_nothing() {
    let theme = |flags: u32, rest: Bytes| join(&[words(&[0x64b334e1, flags]), rest]);
    let empty = words(&[0x79f5d419]);
    let custom = join(&[words(&[0x8935fc73]), long(5)]);
    let builtin = join(&[words(&[0x1b2286b8]), text("A")]);
    let mut case = case();
    case.see(json!(["apiTheme", words(&[0x95ace84f])]), json!("default"));
    case.see(json!(["apiTheme", theme(0, vec![])]), json!("default"));
    case.see(
        json!(["apiTheme", theme(2, vector(std::slice::from_ref(&empty)))]),
        json!("default"),
    );
    case.see(
        json!([
            "apiTheme",
            theme(3, join(&[words(&[9]), vector(&[empty, custom, builtin])]))
        ]),
        json!(["emoji", [5, "A"], 9]),
    );
    case.see(
        json!(["apiTheme", theme(1, words(&[4]))]),
        json!(["emoji", null, 4]),
    );
    case.see(
        json!([
            "apiTheme",
            join(&[words(&[0x3fb92b5b, 0x2085c238]), text("abc")])
        ]),
        Value::Null,
    );
    case.act(json!(["peers", [user(31), {"id":[3,61],"kind":"secret"}]]));
    case.see(json!(["get", [3, 61]]), Value::Null);
    case.act(json!([
        "cached",
        [0, 31],
        "user",
        ["gift", "files", [61, 62]]
    ]));
    case.see(json!(["local", [0, 31]]), json!(["gift", "files"]));
    case.see(json!(["preload", [0, 31], "upload.getFile", 2]), json!(2));
    case.run(json!({}), vec![]);
}
