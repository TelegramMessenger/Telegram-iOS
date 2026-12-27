use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHANNEL: i64 = (2_i64 << 32) | 101;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-admin_logs", &inputs);
    assert_eq!(actual.len(), expected.len());
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}

fn case(users: &[i64], replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"method":"channels.getAdminLog","channels":[
        {"peer":CHANNEL,"hash":1101,"title":"Original","date":12,"version":0},
        {"peer":CHANNEL+1,"hash":1102,"title":"Other","date":12,"version":0}],
        "users":users,"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}

fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut bytes = vec![s.len() as u8];
    bytes.extend_from_slice(s.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn user(id: i64, name: &str) -> Bytes {
    [
        w(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn channel(id: i64, name: &str) -> Bytes {
    [
        w(&[0x7ad15240, 0x2100, 0]),
        long(id),
        long(id + 1000),
        text(name),
        w(&[0x37c1011c, 12]),
    ]
    .concat()
}
fn page(events: Vec<Bytes>, chats: Vec<Bytes>, users: Vec<Bytes>) -> Bytes {
    [
        w(&[0xed8af74d]),
        vector(events),
        vector(chats),
        vector(users),
    ]
    .concat()
}
fn event(id: i64, date: u32, actor: i64, action: Bytes) -> Bytes {
    [w(&[0x1fad68cd]), long(id), w(&[date]), long(actor), action].concat()
}
fn request(max: i64, min: i64) -> Value {
    json!({"op":"request","peer":CHANNEL,"max":max,"min":min,"limit":100})
}
fn header(flags: u32, query: &str) -> Bytes {
    [
        w(&[0x33ddf480, flags, 0xf35aec28, 101, 0, 1101, 0]),
        text(query),
    ]
    .concat()
}
fn bounds(max: i64, min: i64, limit: u32) -> Bytes {
    [long(max), long(min), w(&[limit])].concat()
}
fn plain(max: i64, min: i64) -> Bytes {
    [header(0, ""), bounds(max, min, 100)].concat()
}
fn success(peers: Value, events: Value) -> Value {
    json!([true, [[CHANNEL, peers, events]]])
}

#[test]
fn resolves_only_user_admins_and_persists_response_peers_without_reordering_events() {
    let id = 9_007_199_254_740_999_i64;
    let reply = page(
        vec![
            event(
                id,
                91,
                105,
                [w(&[0xe6dfb825]), text("Previous"), text("Current")].concat(),
            ),
            event(id - 2, 88, 103, w(&[0x050c7ac8, 0, 0, 106, 0])),
            event(id - 1, 88, 104, w(&[0x183040d3])),
        ],
        vec![channel(106, "Discussion")],
        vec![user(105, "New actor")],
    );
    let read = json!({"op":"peers","ids":[105,CHANNEL+5]});
    let selected = json!({"op":"request","peer":CHANNEL,"max":id+1,"min":42,"limit":17,"query":"join 🔍",
        "filter":0x80201,"admins":[104,999,CHANNEL+1,103]});
    let wire = [
        header(3, "join 🔍"),
        w(&[0xea107ae4, 0x80201]),
        vector(vec![
            w(&[0xf21158c6, 104, 0, 1104, 0]),
            w(&[0xf21158c6, 103, 0, 1103, 0]),
        ]),
        bounds(id + 1, 42, 17),
    ]
    .concat();
    let actor = json!([105, "New actor"]);
    let linked = json!([CHANNEL + 5, "Discussion"]);
    let result = success(
        json!([actor, [CHANNEL, "Original"], linked]),
        json!([
            [id, 91, 105, ["title", "Previous", "Current"]],
            [id - 2, 88, 103, ["linked", null, linked]],
            [id - 1, 88, 104, ["join"]]
        ]),
    );
    check([case(
        &[103, 104],
        json!([reply]),
        json!([read, selected, read]),
        json!([[null, null], result, [actor, linked]]),
        json!([wire]),
    )]);
}

#[test]
fn explicit_empty_filters_have_wire_flags_and_unresolved_channels_complete_silently() {
    let empty = page(vec![], vec![], vec![]);
    let result = success(json!([[CHANNEL, "Original"]]), json!([]));
    let mut explicit = request(12, 0);
    explicit["query"] = json!("");
    explicit["filter"] = json!(0);
    explicit["admins"] = json!([]);
    let wire = [
        header(3, ""),
        w(&[0xea107ae4, 0]),
        vector(vec![]),
        bounds(12, 0, 100),
    ]
    .concat();
    let mut invalid = request(7, 0);
    invalid["peer"] = json!(103);
    let mut missing = request(7, 0);
    missing["peer"] = json!(999);
    check([
        case(
            &[103],
            json!([empty, empty, "CHAT_ADMIN_REQUIRED"]),
            json!([request(23, 7), explicit, request(5, 1), invalid, missing]),
            json!([result, result, [false, []], [true, []], [true, []]]),
            json!([plain(23, 7), wire, plain(5, 1)]),
        ),
        case(
            &[],
            json!([empty, empty]),
            json!([
            {"op":"request","peer":CHANNEL,"max":5,"min":0,"limit":4,"filter":512},
            {"op":"request","peer":CHANNEL,"max":6,"min":2,"limit":1,"admins":[999]}]),
            json!([result, result]),
            json!([
                ([header(1, ""), w(&[0xea107ae4, 512]), bounds(5, 0, 4)].concat()),
                ([header(2, ""), vector(vec![]), bounds(6, 2, 1)].concat())
            ]),
        ),
    ]);
}

fn message(id: u32, body: &str, reply: Option<u32>) -> Bytes {
    [
        w(&[
            0xf901a47e,
            if reply.is_some() { 264 } else { 256 },
            0,
            id,
            0x59511722,
            9,
            0,
            0xa2a5371e,
            101,
            0,
        ]),
        reply.map(|id| w(&[0xddb5ab75, 16, id])).unwrap_or_default(),
        w(&[46]),
        text(body),
    ]
    .concat()
}

#[test]
fn deleted_reply_precedes_local_copy_and_log_messages_are_never_stored() {
    let actions = vec![
        [w(&[0x278f2868]), message(3, "Sent", Some(1))].concat(),
        [w(&[0x42e047bb]), message(1, "Deleted", None)].concat(),
        [
            w(&[0x709b2405]),
            message(4, "Before", Some(2)),
            message(4, "After", Some(77)),
        ]
        .concat(),
        [w(&[0xe9e82c18]), message(5, "Pinned", None)].concat(),
        w(&[0xe9e82c18, 0x90a6ca84, 0, 5]),
        [w(&[0x8f079643]), message(6, "Poll", None)].concat(),
        w(&[0x42e047bb, 0x90a6ca84, 0, 99]),
    ];
    let reply = page(
        events(11, 51, actions),
        vec![channel(101, "Channel")],
        vec![user(9, "Author")],
    );
    let store = json!({"op":"store","peer":CHANNEL,"namespace":0,"rows":[
        {"id":1,"date":45,"author":9,"text":"Stale"},{"id":2,"date":45,"author":9,"text":"Stored"}]});
    let read = json!({"op":"messages","peer":CHANNEL,"namespace":0,"ids":[1,2,3,4,5,6,77,99]});
    let row = |id: i32, body: &str, target: Option<i32>, associated: Option<&str>| {
        json!([
            CHANNEL,
            id,
            46,
            body,
            [9, "Author"],
            [CHANNEL, "Channel"],
            target,
            associated
        ])
    };
    let result = success(
        json!([[9, "Author"], [CHANNEL, "Channel"]]),
        json!([
            [
                11,
                51,
                9,
                ["send", row(3, "Sent", Some(1), Some("Deleted"))]
            ],
            [12, 52, 9, ["delete", row(1, "Deleted", None, None)]],
            [
                13,
                53,
                9,
                [
                    "edit",
                    row(4, "Before", Some(2), Some("Stored")),
                    row(4, "After", Some(77), None)
                ]
            ],
            [14, 54, 9, ["pin", row(5, "Pinned", None, None)]],
            [15, 55, 9, ["pin", null]],
            [16, 56, 9, ["poll", row(6, "Poll", None, None)]]
        ]),
    );
    let stored = json!(["Stale", "Stored", null, null, null, null, null, null]);
    check([case(
        &[9],
        json!([reply]),
        json!([store, read, request(100, 0), read]),
        json!([stored, result, stored]),
        json!([plain(100, 0)]),
    )]);
}

fn events(id: i64, date: u32, actions: Vec<Bytes>) -> Vec<Bytes> {
    actions
        .into_iter()
        .enumerate()
        .map(|(i, a)| event(id + i as i64, date + i as u32, 9, a))
        .collect()
}

#[test]
fn participant_actions_require_response_peers_and_preserve_rights_and_expiration() {
    let member = |until| [w(&[0x1bd54456, 5, 42, 0, 50, until]), text("Member")].concat();
    let banned = w(&[
        0xd5f0ad91, 1, 0x59511722, 42, 0, 9, 0, 69, 0x9f120418, 1, 200,
    ]);
    let admin = [
        w(&[0x34c3bb53, 5, 42, 0, 9, 0, 55, 0x5fb224d5, 8]),
        text("Keeper"),
    ]
    .concat();
    let reply = page(
        events(
            21,
            91,
            vec![
                [w(&[0xe31c34d8]), member(90)].concat(),
                w(&[0xe31c34d8, 0x1bd54456, 0, 43, 0, 51]),
                [w(&[0xe6d83d7e]), member(90), banned].concat(),
                [w(&[0xd5676710]), member(90), admin].concat(),
                [w(&[0x64642db3]), member(90), member(150)].concat(),
                [w(&[0x5806b4ec, 42, 0]), text("Member"), text("Keeper")].concat(),
                w(&[0xf89777f2]),
            ],
        ),
        vec![],
        vec![user(42, "Participant")],
    );
    let peer = json!([42, "Participant"]);
    let old = json!([peer, 42, 50, "Member", 90, null, null]);
    let result = success(
        json!([peer, [CHANNEL, "Original"]]),
        json!([
            [21, 91, 9, ["invite", old]],
            [
                23,
                93,
                9,
                [
                    "ban",
                    old,
                    [peer, 42, 69, null, null, null, [9, false, 200, 1]]
                ]
            ],
            [
                24,
                94,
                9,
                [
                    "admin",
                    old,
                    [peer, 42, 55, "Keeper", null, [9, true, 8], null]
                ]
            ],
            [
                25,
                95,
                9,
                [
                    "subscription",
                    old,
                    [peer, 42, 50, "Member", 150, null, null]
                ]
            ],
            [26, 96, 9, ["rank", 42, "Member", "Keeper"]],
            [27, 97, 9, ["leave"]]
        ]),
    );
    check([case(
        &[43],
        json!([reply]),
        json!([request(100, 0)]),
        json!([result]),
        json!([plain(100, 0)]),
    )]);
}

fn settings_case(rows: Vec<Bytes>, expected: Value) -> (Value, Value) {
    let reply = page(rows, vec![], vec![]);
    let result = success(json!([[CHANNEL, "Original"]]), expected);
    case(
        &[],
        json!([reply]),
        json!([request(500, 0)]),
        json!([result]),
        json!([plain(500, 0)]),
    )
}

#[test]
fn settings_distinguish_cleared_colors_and_slowmode_from_zero_ttl_and_skip_collectibles() {
    let empty = w(&[0xb54b5acf, 0]);
    let blue = w(&[0xb54b5acf, 3, 5, 888, 0]);
    let collectible = [
        w(&[0xb9c0639a, 0, 11, 0, 12, 0, 13, 0, 4]),
        vector(vec![w(&[99])]),
    ]
    .concat();
    let rows = events(
        31,
        10,
        vec![
            w(&[0x53909779, 0, 30]),
            w(&[0x53909779, 60, 0]),
            w(&[0x6e941a38, 0, 3600]),
            [w(&[0x5796e780]), empty.clone(), blue.clone()].concat(),
            [w(&[0x5e477b25]), blue.clone(), empty].concat(),
            [w(&[0x5796e780]), collectible, blue].concat(),
            [
                w(&[0xf04fb3a9]),
                vector(vec![text("one"), text("two")]),
                vector(vec![text("new")]),
            ]
            .concat(),
        ],
    );
    check([settings_case(
        rows,
        json!([
            [31, 10, 9, ["slow", null, 30]],
            [32, 11, 9, ["slow", 60, null]],
            [33, 12, 9, ["ttl", 0, 3600]],
            [34, 13, 9, ["name", 0, null, 5, 888]],
            [35, 14, 9, ["profile", 5, 888, null, null]],
            [37, 16, 9, ["names", ["one", "two"], ["new"]]]
        ]),
    )]);
}

fn topic(title: &str, flags: u32, icon: Option<i64>) -> Bytes {
    [
        w(&[0xfcdad815, flags, 21, 97, 0xa2a5371e, 101, 0]),
        text(title),
        w(&[0x44aa66]),
        icon.map(long).unwrap_or_default(),
        w(&[25, 24, 23, 2, 0, 0, 0, 0x59511722, 9, 0, 0x99622c0c, 0]),
    ]
    .concat()
}

#[test]
fn topic_edits_retain_hidden_and_closed_flags_and_deleted_topics_differ_from_absent_pins() {
    let questions = topic("Questions", 0, None);
    let staff = topic("Staff", 69, Some(777));
    let deleted = w(&[0x023f109b, 21]);
    let rows = events(
        51,
        20,
        vec![
            [w(&[0x58707d28]), questions.clone()].concat(),
            [w(&[0xae168909]), deleted.clone()].concat(),
            [w(&[0xf06fe208]), questions, staff.clone()].concat(),
            [w(&[0x5d8d353b, 2]), staff].concat(),
            [w(&[0x5d8d353b, 1]), deleted].concat(),
        ],
    );
    let open = json!(["Questions", 0x44aa66, null]);
    let hidden = json!(["Staff", 0x44aa66, 777]);
    let removed = json!(["", 0, null]);
    check([settings_case(
        rows,
        json!([
            [51, 20, 9, ["create", open]],
            [52, 21, 9, ["remove", removed]],
            [53, 22, 9, ["topic", open, false, false, hidden, true, true]],
            [54, 23, 9, ["pinTopic", null, hidden]],
            [55, 24, 9, ["pinTopic", removed, null]]
        ]),
    )]);
}

#[test]
fn moderation_actions_decode_both_boolean_constructors() {
    check(
        [(0x997275b5_u32, true), (0xbc799737, false)].map(|(flag, value)| {
            let rows = events(
                56,
                25,
                [
                    0x02cc6383, 0x64f36dfc, 0xcb2ac766, 0xc517f77e, 0x60a79c79, 0x1b7907ae,
                    0x26ae0971, 0x5f5c95f1,
                ]
                .map(|tag| w(&[tag, flag]))
                .to_vec(),
            );
            settings_case(
                rows,
                json!([
                    [56, 25, 9, ["forum", value]],
                    [57, 26, 9, ["spam", value]],
                    [58, 27, 9, ["copy", value]],
                    [59, 28, 9, ["translation", value]],
                    [60, 29, 9, ["profiles", value]],
                    [61, 30, 9, ["invites", value]],
                    [62, 31, 9, ["signatures", value]],
                    [63, 32, 9, ["history", value]]
                ]),
            )
        }),
    );
}
