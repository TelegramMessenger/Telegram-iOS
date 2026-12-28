use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const EXPORT: &str = "chatlists.exportChatlistInvite";
const JOIN: &str = "chatlists.joinChatlistInvite";
const CHECK: &str = "chatlists.checkChatlistInvite";
const POLL: &str = "chatlists.getChatlistUpdates";
const JOIN_UPDATES: &str = "chatlists.joinChatlistUpdates";
const HIDE: &str = "chatlists.hideChatlistUpdates";
const SUGGESTIONS: &str = "chatlists.getLeaveChatlistSuggestions";
const LEAVE: &str = "chatlists.leaveChatlist";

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
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(id + 2000)])
}
fn peer(tag: u32, id: i64) -> Bytes {
    join(&[words(&[tag]), long(id)])
}
fn peer_user(id: i64) -> Bytes {
    peer(0x59511722, id)
}
fn peer_chat(id: i64) -> Bytes {
    peer(0x36c6019a, id)
}
fn peer_channel(id: i64) -> Bytes {
    peer(0xa2a5371e, id)
}
fn title(value: &str, bold: Option<u32>) -> Bytes {
    let entities: Vec<Bytes> = bold
        .iter()
        .map(|length| words(&[0xbd610bc9, 0, *length]))
        .collect();
    join(&[words(&[0x751f3146]), text(value), vector(&entities)])
}
fn channel(id: i64, name: &str, count: u32) -> Bytes {
    join(&[
        words(&[0x7ad15240, 0x00022024, 0]),
        long(id),
        long(id + 2000),
        text(name),
        words(&[0x37c1011c, 100, count]),
    ])
}
fn updates(items: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        words(&[0, 0]),
    ])
}
fn filter_request(head: u32, id: u32) -> Bytes {
    words(&[head, 0xf3e0da33, id])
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
    fn run(self, replies: Value, requests: Vec<(&str, Vec<Bytes>)>) {
        super::require_linked_backend();
        let methods: Vec<&str> = requests.iter().map(|(name, _)| *name).collect();
        let input = json!({"replies":replies,"actions":self.actions,"methods":methods});
        let output = crate::common::batch("linked-peers_folder_links", &[input]).remove(0);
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
fn user(id: i64) -> Value {
    json!({"id":[0,id],"kind":"user"})
}
fn me(premium: bool) -> Value {
    json!(["peers", [{"id":[0,1000],"kind":"user","premium":premium}]])
}
fn limits() -> Value {
    json!(["limits", {
        "channels_limit_default":6,"channels_limit_premium":16,
        "dialog_filters_limit_default":8,"dialog_filters_limit_premium":18,
        "dialog_filters_chats_limit_default":9,"dialog_filters_chats_limit_premium":19,
        "chatlists_joined_limit_default":10,"chatlists_joined_limit_premium":20,
        "chatlist_invites_limit_default":11,"chatlist_invites_limit_premium":21,
        "chatlist_update_period":3600
    }])
}
fn error(name: &str) -> Value {
    json!(["error", name])
}
fn limit(name: &str, limit: u32, premium: u32) -> Value {
    error(&format!("{name}(limit: {limit}, premiumLimit: {premium})"))
}

#[test]
fn export_and_join_limit_errors_report_the_account_tier_limits() {
    let export_errors = [
        "INVITES_TOO_MUCH",
        "CHATLISTS_TOO_MUCH",
        "CHANNELS_TOO_MUCH",
        "USER_CHANNELS_TOO_MUCH",
        "BAD",
    ];
    let join_errors = [
        "USER_CHANNELS_TOO_MUCH",
        "DIALOG_FILTERS_TOO_MUCH",
        "CHATLISTS_TOO_MUCH",
        "CHANNELS_TOO_MUCH",
        "BAD",
    ];
    let mut case = case();
    case.act(json!(["peers", [user(91)]]));
    case.act(limits());
    for premium in [false, true] {
        case.act(me(premium));
        let tier = |free: u32, paid: u32| if premium { paid } else { free };
        let exported = [
            limit("limitExceeded", tier(11, 21), 21),
            limit("sharedFolderLimitExceeded", tier(10, 20), 20),
            limit("tooManyChannelsInAccount", tier(6, 16), 16),
            error("someUserTooManyChannels"),
            error("generic"),
        ];
        for expected in exported {
            case.see(json!(["export", 74, "Limits", [[0, 91]]]), expected);
        }
        let joined = [
            limit("tooManyChannels", tier(9, 19), 19),
            limit("dialogFilterLimitExceeded", tier(8, 18), 18),
            limit("sharedFolderLimitExceeded", tier(10, 20), 20),
            limit("tooManyChannelsInAccount", tier(6, 16), 16),
            error("generic"),
        ];
        for expected in joined {
            case.see(json!(["join", "limited", [[0, 91], [0, 999]]]), expected);
        }
    }
    let export = join(&[
        filter_request(0x8472478e, 74),
        text("Limits"),
        vector(&[input_user(91)]),
    ]);
    let request = join(&[
        words(&[0xa6b1e39a]),
        text("limited"),
        vector(&[input_user(91)]),
    ]);
    case.run(
        json!({
            (EXPORT): export_errors.iter().chain(&export_errors).collect::<Vec<_>>(),
            (JOIN): join_errors.iter().chain(&join_errors).collect::<Vec<_>>()
        }),
        vec![(EXPORT, vec![export; 10]), (JOIN, vec![request; 10])],
    );
}

#[test]
fn join_counts_only_chats_that_can_be_joined_and_needs_the_folder_update() {
    let parsed = join(&[
        words(&[0x96537bd7, 0x10000000, 76]),
        title("Joined", Some(6)),
        vector(&[]),
        vector(&[]),
    ]);
    let update = join(&[words(&[0x26ffde7d, 1, 76]), parsed]);
    let mut case = case();
    case.act(json!(["peers", [user(101), user(102), {"id":[2,95],"kind":"kicked"}]]));
    case.act(json!(["member", [0, 101]]));
    case.act(json!(["folders", [{"id":76,"title":"Cached","animations":true,"shared":true,"include":[]}]]));
    case.see(
        json!(["join", "join", [[0, 101], [0, 102], [0, 103], [2, 95]]]),
        json!(["value", [76, "Joined", 1, false, 2]]),
    );
    case.see(json!(["join", "none", []]), error("generic"));
    let installed = json!([{"id":76,"title":"Cached","animations":true,"shared":true,"include":[]},
        {"id":77,"title":"Later","animations":true,"shared":true,"include":[]}]);
    let arrival = json!(["joinThenInstall", "late", installed, 3]);
    case.see(arrival.clone(), json!(true));
    case.trace.push((case.actions.len() - 1, json!(false)));
    case.trace
        .push((case.actions.len() - 1, json!(["value", [77, "Joined", 0]])));
    let later = join(&[
        words(&[0x96537bd7, 0x10000000, 77]),
        title("Joined", Some(6)),
        vector(&[]),
        vector(&[]),
    ]);
    let later = join(&[words(&[0x26ffde7d, 1, 77]), later]);
    let request =
        |slug: &str, peers: &[Bytes]| join(&[words(&[0xa6b1e39a]), text(slug), vector(peers)]);
    case.run(
        json!({(JOIN): [updates(&[update]), updates(&[]), updates(&[later])]}),
        vec![(
            JOIN,
            vec![
                request(
                    "join",
                    &[input_user(101), input_user(102), input_channel(95)],
                ),
                request("none", &[]),
                request("late", &[]),
            ],
        )],
    );
}

#[test]
fn invite_previews_report_membership_and_reject_empty_new_invites() {
    let chats = vector(&[channel(73, "Readers", 34)]);
    let preview = join(&[
        words(&[0xf10ece2f, 3]),
        title("Index", Some(5)),
        text("A"),
        vector(&[
            peer_channel(73),
            peer_chat(73),
            peer_user(71),
            peer_user(999),
        ]),
        chats.clone(),
        vector(&[]),
    ]);
    let already = join(&[
        words(&[0xfa87f659, 20]),
        vector(&[peer_user(71), peer_channel(73)]),
        vector(&[peer_user(71), peer_user(72), peer_user(999)]),
        chats,
        vector(&[]),
    ]);
    let absent = join(&[
        words(&[0xfa87f659, 98]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let empty = join(&[
        words(&[0xf10ece2f, 0]),
        title("Empty", None),
        vector(&[peer_user(999)]),
        vector(&[]),
        vector(&[]),
    ]);
    let mut case = case();
    case.act(json!(["peers", [user(71), user(72)]]));
    case.act(json!(["folders", [{"id":0},{"id":20,"title":"Local title","animations":false,"shared":false,"include":[]}]]));
    case.act(json!(["member", [0, 71]]));
    case.see(
        json!(["check", "fresh"]),
        json!(["value", {"id":null,"title":["Index",1,false],"peers":[[2,73],[0,71]],"members":[[0,71]],"counts":[[[2,73],34]]}]),
    );
    case.see(
        json!(["check", "installed"]),
        json!(["value", {"id":20,"title":["Local title",0,false],"peers":[[0,71],[2,73],[0,72]],
            "members":[[0,71],[0,72],[0,999]],"counts":[[[2,73],34]]}]),
    );
    case.see(
        json!(["check", "absent"]),
        json!(["value", {"id":98,"title":null,"peers":[],"members":[],"counts":[]}]),
    );
    case.see(json!(["check", "empty"]), error("generic"));
    case.see(json!(["check", "invalid"]), error("generic"));
    case.see(
        json!(["check", "all"]),
        json!(["value", {"id":0,"title":null,"peers":[[0,72]],"members":[],"counts":[]}]),
    );
    let all_chats = join(&[
        words(&[0xfa87f659, 0]),
        vector(&[peer_user(72)]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let requests = ["fresh", "installed", "absent", "empty", "invalid", "all"]
        .iter()
        .map(|slug| join(&[words(&[0x41c10fff]), text(slug)]))
        .collect();
    case.run(
        json!({(CHECK): [preview, already, absent, empty, "BAD_SLUG", all_chats]}),
        vec![(CHECK, requests)],
    );
}

#[test]
fn folder_updates_are_polled_once_per_period_joined_hidden_and_left() {
    let reply = |missing: &[Bytes], chats: &[Bytes]| {
        join(&[
            words(&[0x93bd878d]),
            vector(missing),
            vector(chats),
            vector(&[]),
        ])
    };
    let first = reply(
        &[
            peer_user(81),
            peer_channel(83),
            peer_user(82),
            peer_user(999),
        ],
        &[channel(83, "News", 47)],
    );
    let other = reply(&[peer_user(82)], &[]);
    let pending = json!([71, 2, {"id":71,"title":["Shared",0,true],"peers":[[2,83],[0,82]],"members":[],"counts":[[[2,83],47]]}]);
    let update71 = json!([71, [[0, 81], [2, 83], [0, 82], [0, 999]], [[[2, 83], 47]]]);
    let update72 = json!([72, [], []]);
    let update73 = json!([73, [[0, 82]], []]);
    let mut case = case();
    case.act(json!(["peers", [user(81), user(82), user(91)]]));
    case.act(limits());
    case.act(me(false));
    case.act(json!(["folders", [
        {"id":71,"title":"Shared","animations":true,"shared":true,"include":[[0,81]]},
        {"id":72,"title":"Private","animations":true,"shared":false,"include":[]},
        {"id":73,"title":"Other","animations":true,"shared":true,"include":[]}
    ]]));
    case.see(json!(["updates", 71]), Value::Null);
    case.see(json!(["poll", 71]), Value::Null);
    case.see(json!(["stored"]), json!([update71]));
    case.see(json!(["updates", 71]), pending.clone());
    case.act(json!(["remember", 71, "a"]));
    case.see(json!(["poll", 71]), Value::Null);
    case.see(json!(["stored"]), json!([update71]));
    case.act(json!(["ageUpdates"]));
    case.see(json!(["poll", 71]), Value::Null);
    case.see(json!(["stored"]), json!([update71]));
    case.see(json!(["poll", 72]), Value::Null);
    case.see(json!(["updates", 72]), Value::Null);
    case.see(json!(["poll", 73]), Value::Null);
    case.see(json!(["stored"]), json!([update71, update72, update73]));
    case.act(json!(["remember", 71, "b"]));
    case.act(json!(["remember", 73, "c"]));
    case.see(json!(["same", "a", "b"]), json!(true));
    case.see(json!(["same", "a", "c"]), json!(false));
    let folders = |first: Value, third: Value| {
        json!(["folders", [
            {"id":71,"title":"Shared","animations":true,"shared":true,"include":first},
            {"id":72,"title":"Private","animations":true,"shared":false,"include":[]},
            {"id":73,"title":"Other","animations":true,"shared":true,"include":third}
        ]])
    };
    case.act(folders(json!([[0, 81], [0, 82]]), json!([[0, 82]])));
    case.act(json!(["remember", 71, "d"]));
    case.see(json!(["same", "a", "d"]), json!(false));
    case.see(json!(["updates", 73]), Value::Null);
    case.act(folders(json!([[0, 81]]), json!([])));
    let selected = json!(["joinAvailable", "a", [[2, 83], [0, 999], [0, 82]]]);
    case.see(selected.clone(), limit("dialogFilterLimitExceeded", 8, 18));
    case.see(selected.clone(), limit("sharedFolderLimitExceeded", 10, 20));
    case.see(selected.clone(), error("generic"));
    case.see(selected.clone(), Value::Null);
    case.act(me(true));
    case.see(selected.clone(), limit("dialogFilterLimitExceeded", 18, 18));
    case.see(selected, limit("sharedFolderLimitExceeded", 20, 20));
    case.see(json!(["hide", 71]), Value::Null);
    case.see(json!(["updates", 71]), Value::Null);
    case.see(json!(["stored"]), json!([update72, update73]));
    case.see(json!(["hide", 72]), Value::Null);
    case.see(json!(["stored"]), json!([update73]));
    case.see(
        json!(["suggestions", 74]),
        json!([[1, 91], [0, 91], [2, 91]]),
    );
    case.see(json!(["suggestions", 74]), json!([]));
    case.see(json!(["leave", 74, [[1, 91], [0, 91]]]), Value::Null);
    case.see(json!(["leave", 74, []]), Value::Null);

    let join_updates = join(&[
        filter_request(0xe089f8f5, 71),
        vector(&[input_channel(83), input_user(82)]),
    ]);
    let leave = |peers: &[Bytes]| join(&[filter_request(0x74fae13a, 74), vector(peers)]);
    case.run(
        json!({
            (POLL): [first.clone(), first, "UNAVAILABLE", other],
            (JOIN_UPDATES): ["DIALOG_FILTERS_TOO_MUCH","FILTERS_TOO_MUCH","BAD",updates(&[]),
                "DIALOG_FILTERS_TOO_MUCH","FILTERS_TOO_MUCH"],
            (HIDE): ["BAD", words(&[0x997275b5])],
            (SUGGESTIONS): [vector(&[peer_chat(91), peer_user(91), peer_channel(91)]), "BAD"],
            (LEAVE): [updates(&[]), "BAD"]
        }),
        vec![
            (
                POLL,
                [71, 71, 72, 73]
                    .iter()
                    .map(|id| filter_request(0x89419521, *id))
                    .collect(),
            ),
            (JOIN_UPDATES, vec![join_updates; 6]),
            (
                HIDE,
                vec![
                    filter_request(0x66e486fb, 71),
                    filter_request(0x66e486fb, 72),
                ],
            ),
            (SUGGESTIONS, vec![filter_request(0xfdbcd714, 74); 2]),
            (LEAVE, vec![leave(&[input_user(91)]), leave(&[])]),
        ],
    );
}

#[test]
fn folder_links_accept_only_chats_the_account_may_invite_to() {
    let mut case = case();
    let rows = [
        (json!({"kind":"channel","creator":true}), true),
        (json!({"kind":"channel","admin":true,"invite":true}), true),
        (json!({"kind":"channel","admin":true}), false),
        (json!({"kind":"channel"}), false),
        (json!({"kind":"channel","username":"public"}), true),
        (json!({"kind":"channel","extraUsername":true}), true),
        (
            json!({"kind":"channel","username":"public","requestToJoin":true}),
            false,
        ),
        (json!({"kind":"group","role":"creator"}), true),
        (json!({"kind":"group","role":"admin","invite":true}), true),
        (json!({"kind":"group","role":"admin"}), false),
        (json!({"kind":"group","role":"member"}), false),
        (json!({"kind":"user"}), false),
    ];
    for (peer, allowed) in rows {
        case.see(json!(["canShare", peer]), json!(allowed));
    }
    case.run(json!({}), vec![]);
}
