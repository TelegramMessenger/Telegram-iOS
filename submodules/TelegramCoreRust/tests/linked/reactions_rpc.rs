use serde_json::{json, Value};

const DEFAULT: &str = "messages.setDefaultReaction";
const SETTINGS: &str = "messages.setChatAvailableReactions";
const LIST: &str = "messages.getMessageReactionsList";
const SEND: &str = "messages.sendReaction";
const PRIVACY: &str = "messages.togglePaidReactionPrivacy";
const PAID: &str = "messages.sendPaidReaction";
const VECTOR: u32 = 0x1cb5c415;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const STAR: u32 = 0x523da4eb;
const CUSTOM: i64 = 9_007_199_254_740_993;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-reactions_rpc", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{input}");
    }
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Vec<u8> {
    let mut result = vec![s.len() as u8];
    result.extend_from_slice(s.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn emoji(s: &str) -> Vec<u8> {
    [words(&[0x1b2286b8]), text(s)].concat()
}
fn custom(n: i64) -> Vec<u8> {
    [words(&[0x8935fc73]), n.to_le_bytes().to_vec()].concat()
}
fn user(n: u32) -> Vec<u8> {
    words(&[0xdde8a54c, n, 0, n + 1000, 0])
}
fn updates() -> Vec<u8> {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 0, 0])
}
fn users(ids: &[i64]) -> Vec<Value> {
    ids.iter()
        .map(|id| json!({"id":id,"kind":"user"}))
        .collect()
}

fn scenario(
    method: &str,
    peers: Vec<Value>,
    rows: Vec<Value>,
    replies: Value,
    actions: Value,
    trace: Value,
    payloads: Value,
) -> (Value, Value) {
    (
        json!({"methods":[method],"peers":peers,"rows":rows,"replies":{(method):replies},"actions":actions}),
        json!({"trace":trace,"rpc":{(method):payloads}}),
    )
}

fn message(peer: i64, id: i32, local: bool, reactions: Value) -> Value {
    json!({"peer":peer,"id":id,"local":local,"date":7200+id,"text":"Fixture message",
           "signature":"Fixture source","view":true,"tags":false,"reactions":reactions,"top":[]})
}

fn action(op: &str, peer: i64, id: i32, local: bool) -> Value {
    json!({"op":op,"peer":peer,"id":id,"local":local})
}

#[test]
fn default_reaction_completes_on_false_and_invalid_replies_and_preserves_each_constructor() {
    let requests = [emoji("👍"), custom(CUSTOM), words(&[STAR])]
        .map(|value| [words(&[0x4f47a016]), value].concat());
    check([scenario(
        DEFAULT,
        vec![],
        vec![],
        json!([words(&[TRUE]), "REACTION_INVALID", words(&[FALSE])]),
        json!([{"op":"default","value":{"v":"👍"}},{"op":"default","value":{"cfid":CUSTOM}},{"op":"default","value":{"star":0}}]),
        json!([true, true, true]),
        json!(requests),
    )]);
}

#[test]
fn peer_settings_persist_on_not_modified_and_keep_previous_values_after_rejections() {
    let channel = (2_i64 << 32) | 61;
    let group = (1_i64 << 32) | 62;
    let peers = vec![
        json!({"kind":"channel","id":channel,"title":"Channel","hash":2061,"cache":true}),
        json!({"kind":"group","id":group,"title":"Group","count":8,"cache":true}),
        json!({"kind":"user","id":63,"cache":true,"blocked":true}),
    ];
    let all = json!({"allowedReactions":{"_d":0},"maxReactionCount":4,"starsAllowed":true});
    let limited = json!({"allowedReactions":{"_d":1,"r":[{"v":"👋"},{"cfid":CUSTOM},{"star":0}]},"starsAllowed":false});
    let none = json!({"allowedReactions":{"_d":2}});
    let limit = json!({"allowedReactions":{"_d":0},"maxReactionCount":1});
    let set = |peer: i64, value: &Value| json!({"op":"settings","peer":peer,"value":value});
    let actions = json!([
        set(channel, &all),
        set(group, &limited),
        set(channel, &none),
        set(group, &none),
        set(999, &all),
        set(63, &none),
        set(channel, &none),
        set(group, &limit)
    ]);
    let trace = json!([
        [true, null, all, null],
        [true, null, limited, null],
        [false, "boostRequired", all, null],
        [false, "generic", limited, null],
        [false, "generic", null, null],
        [true, null, null, true],
        [true, null, none, null],
        [true, null, limit, null]
    ]);
    let channel_input = words(&[0x27bcbbfc, 61, 0, 2061, 0]);
    let group_input = words(&[0x35a95cb9, 62, 0]);
    let empty = words(&[0xeafc32bc]);
    let request = |flags: u32, peer: &[u8], body: &[u8]| {
        [words(&[0x864b2581, flags]).as_slice(), peer, body].concat()
    };
    let list = [
        words(&[0x661d4037, VECTOR, 3]),
        emoji("👋"),
        custom(CUSTOM),
        words(&[STAR, FALSE]),
    ]
    .concat();
    let payloads = json!([
        request(3, &channel_input, &words(&[0x52928bca, 0, 4, TRUE])),
        request(2, &group_input, &list),
        request(0, &channel_input, &empty),
        request(0, &group_input, &empty),
        request(0, &user(63), &empty),
        request(0, &channel_input, &empty),
        request(1, &group_input, &words(&[0x52928bca, 0, 1]))
    ]);
    check([scenario(
        SETTINGS,
        peers,
        vec![],
        json!([
            updates(),
            "CHAT_NOT_MODIFIED",
            "BOOSTS_REQUIRED",
            "UNRELATED",
            updates(),
            updates(),
            updates()
        ]),
        actions,
        trace,
        payloads,
    )]);
}

fn peer_reaction(id: u32, time: u32, reaction: Vec<u8>) -> Vec<u8> {
    [words(&[0x8c79b63c, 0, 0x59511722, id, 0, time]), reaction].concat()
}

fn page(count: u32, rows: Vec<Vec<u8>>, next: Option<&str>) -> Vec<u8> {
    [
        words(&[
            0x31bd492d,
            u32::from(next.is_some()),
            count,
            VECTOR,
            rows.len() as u32,
        ]),
        rows.concat(),
        words(&[VECTOR, 0, VECTOR, 0]),
        next.map(text).unwrap_or_default(),
    ]
    .concat()
}

fn list(peer: i64, id: i32, local: bool, aggregate: Value) -> Value {
    let mut m = message(peer, id, local, aggregate);
    m["op"] = json!("list");
    m
}

#[test]
fn pagination_deduplicates_by_peer_and_reaction_and_preserves_the_first_timestamp() {
    let first = page(
        8,
        vec![
            peer_reaction(71, 10, emoji("👍")),
            peer_reaction(71, 11, emoji("👍")),
            peer_reaction(999, 12, emoji("👍")),
            peer_reaction(72, 13, words(&[0x79f5d419])),
        ],
        Some("next"),
    );
    let second = page(
        99,
        vec![
            peer_reaction(71, 20, emoji("👍")),
            peer_reaction(71, 21, custom(42)),
            peer_reaction(72, 22, words(&[STAR])),
        ],
        None,
    );
    let start = list(70, 31, false, json!([{"v":"👍","c":8,"cord":0}]));
    let mut filtered = start.clone();
    filtered["filter"] = json!({"v":"👍"});
    let item = json!([71,{"v":"👍"},10,true]);
    let trace = json!([[true,8,[item],true],[true,3,[item,[71,{"cfid":42},21,true],[72,{"star":0},22,true]],false],[true,0,[],false]]);
    let requests = vec![
        [words(&[0x461b3f48, 0]), user(70), words(&[31, 50])].concat(),
        [
            words(&[0x461b3f48, 2]),
            user(70),
            words(&[31]),
            text("next"),
            words(&[100]),
        ]
        .concat(),
        [
            words(&[0x461b3f48, 1]),
            user(70),
            words(&[31]),
            emoji("👍"),
            words(&[50]),
        ]
        .concat(),
    ];
    check([scenario(
        LIST,
        users(&[70, 71, 72]),
        vec![],
        json!([first, second, "MESSAGE_ID_INVALID"]),
        json!([start,{"op":"finishList"},filtered]),
        trace,
        json!(requests),
    )]);
}

#[test]
fn missing_peers_local_messages_and_absent_filters_finish_without_transport() {
    let aggregate = json!([{"v":"👍","c":1}]);
    let mut filtered = list(73, 32, false, aggregate.clone());
    filtered["filter"] = json!({"star":0});
    let closed = json!([false, 0, [], false]);
    check([scenario(
        LIST,
        users(&[73]),
        vec![],
        json!([]),
        json!([
            list(999, 32, false, aggregate.clone()),
            list(73, 32, true, aggregate),
            filtered
        ]),
        json!([closed, closed, closed]),
        json!([]),
    )]);
}

#[test]
fn filtered_pages_keep_both_flags_and_retry_with_the_small_limit_when_no_peer_resolved() {
    let mut start = list(70, 45, false, json!([{"cfid":CUSTOM,"c":4}]));
    start["filter"] = json!({"cfid":CUSTOM});
    let first = page(
        4,
        vec![peer_reaction(999, 10, custom(CUSTOM))],
        Some("cursor"),
    );
    let second = page(4, vec![peer_reaction(71, 13, custom(CUSTOM))], None);
    let requests = vec![
        [
            words(&[0x461b3f48, 1]),
            user(70),
            words(&[45]),
            custom(CUSTOM),
            words(&[50]),
        ]
        .concat(),
        [
            words(&[0x461b3f48, 3]),
            user(70),
            words(&[45]),
            custom(CUSTOM),
            text("cursor"),
            words(&[50]),
        ]
        .concat(),
    ];
    check([scenario(
        LIST,
        users(&[70, 71]),
        vec![],
        json!([first, second]),
        json!([start,{"op":"finishList"}]),
        json!([[false,4,[],true],[false,1,[[71,{"cfid":CUSTOM},13,true]],false]]),
        json!(requests),
    )]);
}

#[test]
fn managed_sends_commit_clear_or_roll_back_preserving_forward_info_and_removing_pending_actions() {
    let baseline = json!([{"v":"👋","c":1,"cord":0}]);
    let rows = vec![
        message(81, 40, false, baseline.clone()),
        message(81, 41, false, baseline.clone()),
        message(81, 42, true, baseline),
    ];
    let mut actions = vec![json!({"op":"worker"})];
    let mut trace = Vec::new();
    for (id, local, values, large, stored, top) in [
        (
            40,
            false,
            json!([{"v":"👍"}]),
            true,
            json!([[{"v":"👍"},1,true]]),
            json!([]),
        ),
        (
            41,
            false,
            json!([{"cfid":209}]),
            false,
            json!([[{"v":"👋"},1,true]]),
            json!([]),
        ),
        (40, false, json!([]), true, json!(null), json!(null)),
        (
            42,
            true,
            json!([{"v":"👍"}]),
            false,
            json!([[{"v":"👋"},1,true]]),
            json!([]),
        ),
    ] {
        actions.push(json!({"op":"react","ids":[action("id",81,id,local)],"values":values,"large":large,"recent":large,"add":false}));
        actions.push(action("wait", 81, id, local));
        actions.push(action("row", 81, id, local));
        trace.push(json!(true));
        trace.push(json!(["Fixture source", stored, top, [], false, [], false]));
    }
    let requests = vec![
        [
            words(&[0xd30d78d4, 7]),
            user(81),
            words(&[40, VECTOR, 1]),
            emoji("👍"),
        ]
        .concat(),
        [
            words(&[0xd30d78d4, 1]),
            user(81),
            words(&[41, VECTOR, 1]),
            custom(209),
        ]
        .concat(),
        [words(&[0xd30d78d4, 0]), user(81), words(&[40])].concat(),
    ];
    check([scenario(
        SEND,
        users(&[81, 1000]),
        rows,
        json!([updates(), "REACTION_INVALID", updates()]),
        json!(actions),
        json!(trace),
        json!(requests),
    )]);
}

fn plain_message(peer: i64, id: i32) -> Value {
    let mut row = message(peer, id, false, json!([]));
    row.as_object_mut().unwrap().remove("reactions");
    row
}

#[test]
fn privacy_updates_only_my_top_peer_and_skips_requests_for_unresolved_peers() {
    let mut row = message(85, 55, false, json!([{"star":0,"c":5,"cord":-1}]));
    let other = json!([85, 3, true, false, false]);
    row["top"] = json!([other, [1000, 2, true, true, false]]);
    let mut actions = Vec::new();
    let mut trace = Vec::new();
    for (value, peer, anonymous, preference) in [
        (json!("anonymous"), json!(null), true, json!({"a":null})),
        (json!("default"), json!(1000), false, json!({"d":null})),
        (json!(86), json!(86), false, json!({"p":86})),
        (json!(999), json!(999), false, json!({"p":999})),
    ] {
        let mut change = action("privacy", 85, 55, false);
        change["value"] = value;
        actions.extend([
            change,
            action("row", 85, 55, false),
            json!({"op":"preference"}),
        ]);
        trace.extend([json!(true),json!(["Fixture source",[[{"star":0},5,true]],[other,[peer,2,true,true,anonymous]],[],false,[],false]),preference]);
    }
    let mut absent = action("privacy", 999, 56, false);
    absent["value"] = json!("default");
    actions.extend([absent, json!({"op":"preference"})]);
    trace.extend([json!(true), json!({"d":null})]);
    let prefix = [words(&[0x435885b5]), user(85), words(&[55])].concat();
    let payloads = [
        words(&[0x1f0c1ad9]),
        words(&[0x206ad49e]),
        [words(&[0xdc6cfcf0]), user(86)].concat(),
    ]
    .map(|privacy| [prefix.clone(), privacy].concat());
    check([scenario(
        PRIVACY,
        users(&[85, 86, 1000]),
        vec![row],
        json!([words(&[TRUE]), "UNRELATED", words(&[FALSE])]),
        json!(actions),
        json!(trace),
        json!(payloads),
    )]);
}

fn queue(id: i32, count: i32) -> Value {
    let mut send = action("queue", 83, id, false);
    send["count"] = json!(count);
    send
}

#[test]
fn paid_drafts_accumulate_counts_and_retain_the_override_until_cancellation() {
    let mut first = queue(54, 4);
    first["value"] = json!(84);
    let mut second = queue(54, 2);
    second["value"] = json!("anonymous");
    let read = action("row", 83, 54, false);
    let preference = json!({"op":"preference"});
    let anonymous = json!({"a":null});
    let actions = json!([
        preference,
        first,
        preference,
        second,
        queue(54, 1),
        read,
        preference,
        action("cancel", 83, 54, false),
        read,
        preference
    ]);
    let trace = json!([{"d":null},{"p":84},{"p":84},anonymous,anonymous,
        ["Fixture source",null,null,[],false,[[1000,7,anonymous]],true],anonymous,true,
        ["Fixture source",null,null,[],false,[],false],anonymous]);
    check([scenario(
        PAID,
        users(&[83, 84, 1000]),
        vec![plain_message(83, 54)],
        json!([]),
        actions,
        trace,
        json!([]),
    )]);
}

#[test]
fn my_existing_top_peer_overrides_saved_privacy_without_changing_the_preference() {
    let mut seed = queue(54, 1);
    seed["value"] = json!(84);
    let mut actions = vec![seed, action("cancel", 83, 54, false)];
    let mut trace = vec![json!({"p":84}), json!(true)];
    let mut rows = vec![plain_message(83, 54)];
    for (id, peer, anonymous, privacy) in [
        (50, json!(1000), true, json!({"a":null})),
        (51, json!(1000), false, json!({"d":null})),
        (52, json!(83), false, json!({"p":83})),
        (53, json!(null), false, json!({"a":null})),
    ] {
        let mut row = message(83, id, false, json!([{"star":0,"c":2,"cord":-1}]));
        let top = json!([[peer, 2, true, true, anonymous]]);
        row["top"] = top.clone();
        rows.push(row);
        let read = action("row", 83, id, false);
        actions.extend([
            queue(id, 3),
            read.clone(),
            action("cancel", 83, id, false),
            read,
            json!({"op":"preference"}),
        ]);
        let values = json!([[{"star":0},2,true]]);
        trace.extend([
            privacy.clone(),
            json!([
                "Fixture source",
                values,
                top,
                [],
                false,
                [[1000, 3, privacy]],
                true
            ]),
            json!(true),
            json!(["Fixture source", values, top, [], false, [], false]),
            json!({"p":84}),
        ]);
    }
    check([scenario(
        PAID,
        users(&[83, 84, 1000]),
        rows,
        json!([]),
        json!(actions),
        json!(trace),
        json!([]),
    )]);
}

#[test]
fn album_representative_and_solo_keep_only_the_last_reaction_with_the_channel_send_as_peer() {
    let channel = (2_i64 << 32) | 41;
    let mut peers = users(&[42]);
    peers.push(json!({"kind":"channel","id":channel,"title":"Channel","hash":2041,"cache":true,"sendAs":42}));
    let mut rows = vec![
        plain_message(channel, 10),
        plain_message(channel, 11),
        plain_message(channel, 12),
    ];
    rows[0]["album"] = json!(80);
    rows[1]["album"] = json!(80);
    let ids = [11, 12, 10, 90].map(|id| action("id", channel, id, false));
    let read = |id| action("row", channel, id, false);
    let values = json!([{"v":"👍"},{"cfid":600},{"star":0}]);
    let actions = json!([
        {"op":"react","ids":[],"values":values,"large":true,"recent":true,"add":false},
        {"op":"react","ids":ids,"values":values,"large":true,"recent":true,"add":false},
        read(10),read(11),read(12),read(90),
        {"op":"react","ids":[ids[2]],"values":[{"v":"👋"}],"large":false,"recent":false,"add":false},
        read(10),read(12)
    ]);
    let pending = json!(["Fixture source",null,null,[[1000,[[{"star":0},42]],true,true,false]],true,[],false]);
    let replaced = json!(["Fixture source",null,null,[[1000,[[{"v":"👋"},42]],false,false,false]],true,[],false]);
    let trace = json!([
        true,
        true,
        pending,
        ["Fixture source", null, null, [], false, [], false],
        pending,
        null,
        true,
        replaced,
        pending
    ]);
    check([scenario(
        SEND,
        peers,
        rows,
        json!([]),
        actions,
        trace,
        json!([]),
    )]);
}
