use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "messages.getQuickReplies";
const EDIT: &str = "messages.editQuickReplyShortcut";
const REORDER: &str = "messages.reorderQuickReplies";
const DELETE: &str = "messages.deleteQuickReplyShortcut";
const DELETE_ROWS: &str = "messages.deleteQuickReplyMessages";
const SEND: &str = "messages.sendQuickReplyMessages";
const GREETING: &str = "account.updateBusinessGreetingMessage";
const AWAY: &str = "account.updateBusinessAwayMessage";
const INTRO: &str = "account.updateBusinessIntro";
const BOT: &str = "account.updateConnectedBot";
const PERSONAL: &str = "account.updatePersonalChannel";
const VECTOR: u32 = 0x1cb5c415;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-quick_replies", &inputs);
    assert_eq!(actual.len(), expected.len());
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}

fn case(
    users: &[i64],
    method: &str,
    replies: Value,
    actions: Value,
    trace: Value,
    rpc: Value,
) -> (Value, Value) {
    (
        json!({"users":users,"replies":{(method):replies},"routes":{},"actions":actions}),
        json!({"trace":trace,"rpc":{(method):rpc}}),
    )
}

fn w(words: &[u32]) -> Bytes {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let len = value.len();
    let mut bytes = if len < 254 {
        vec![len as u8]
    } else {
        vec![254, len as u8, (len >> 8) as u8, (len >> 16) as u8]
    };
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}
fn yes() -> Bytes {
    w(&[0x997275b5])
}
fn no() -> Bytes {
    w(&[0xbc799737])
}
fn updates() -> Bytes {
    w(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}
fn input_user(id: u32) -> Bytes {
    w(&[0xf21158c6, id, 0, id + 1000, 0])
}
fn shortcut(id: u32, name: &str, top: u32) -> Bytes {
    [w(&[0x0697102b, id]), text(name), w(&[top, 1])].concat()
}
fn message(id: u32, thread: u32, body: &str, edited: Option<u32>) -> Bytes {
    let flags = if edited.is_some() {
        0x40008002
    } else {
        0x40000002
    };
    [
        w(&[0xf901a47e, flags, 0, id, 0x59511722, 1000, 0, 7200]),
        text(body),
        edited.map(|date| w(&[date])).unwrap_or_default(),
        w(&[thread]),
    ]
    .concat()
}
fn snapshot(shortcuts: Vec<Bytes>, messages: Vec<Bytes>) -> Bytes {
    [
        w(&[0xc68d6695]),
        vector(shortcuts),
        vector(messages),
        w(&[VECTOR, 0, VECTOR, 0]),
    ]
    .concat()
}
fn refresh_request(hash: u64) -> Bytes {
    [w(&[0xd483f2a8]), hash.to_le_bytes().to_vec()].concat()
}

#[test]
fn refresh_hash_tracks_edits_and_replacement_preserves_only_retained_history() {
    let initial = snapshot(
        vec![shortcut(3, "faq", 80), shortcut(5, "intro", 81)],
        vec![
            message(80, 3, "Frequently asked", Some(7300)),
            message(81, 5, "Welcome", None),
        ],
    );
    let replacement = snapshot(vec![shortcut(5, "welcome", 81)], vec![]);
    let unchanged = w(&[0x5f91eb5b]);
    let refresh = json!({"op":"refresh"});
    let shortcuts = json!({"op":"shortcuts"});
    let list = json!({"op":"list","remote":true});
    let read = json!({"op":"messages","namespace":5,"ids":[80,81]});
    let entries = json!([[3, "faq"], [5, "intro"]]);
    let loaded = json!([
        false,
        [
            [3, "faq", 80, "Frequently asked", 1],
            [5, "intro", 81, "Welcome", 1]
        ]
    ]);
    let hash = refresh_request(0xfe601d00356abccf);
    check([case(
        &[1000],
        GET,
        json!([
            initial,
            unchanged,
            "SHORTCUT_INVALID",
            replacement,
            unchanged
        ]),
        json!([
            list, shortcuts, refresh, shortcuts, list, refresh, shortcuts, list, refresh,
            shortcuts, list, read, refresh, shortcuts, read, refresh, list
        ]),
        json!([
            [true, []],
            null,
            true,
            entries,
            loaded,
            true,
            entries,
            loaded,
            true,
            entries,
            loaded,
            [["Frequently asked", 3], ["Welcome", 5]],
            true,
            [[5, "welcome"]],
            [null, ["Welcome", 5]],
            true,
            [false, [[5, "welcome", 81, "Welcome", 1]]]
        ]),
        json!([
            refresh_request(0),
            hash,
            hash,
            hash,
            refresh_request(0x19a5485b50f622b8)
        ]),
    )]);
}

#[test]
fn failed_initial_refresh_leaves_state_absent_while_not_modified_initializes_empty_state() {
    let actions = json!([{"op":"refresh"},{"op":"shortcuts"},{"op":"list","remote":true}]);
    check([
        case(
            &[1000],
            GET,
            json!(["SHORTCUT_INVALID"]),
            actions.clone(),
            json!([true, null, [true, []]]),
            json!([refresh_request(0)]),
        ),
        case(
            &[1000],
            GET,
            json!([w(&[0x5f91eb5b])]),
            actions,
            json!([true, [], [false, []]]),
            json!([refresh_request(0)]),
        ),
    ]);
}

fn edit_wire(id: u32, name: &str) -> Bytes {
    [w(&[0x5c003cef, id]), text(name)].concat()
}

#[test]
fn optimistic_rename_keeps_local_changes_without_inserting_unknown_ids() {
    let state = json!({"op":"shortcuts"});
    let changed = json!([[3, "new 📌"], [7, "later"]]);
    check([case(
        &[],
        EDIT,
        json!(["SHORTCUT_INVALID", no(), yes()]),
        json!([
        {"op":"seed","rows":[{"id":3,"name":"old"},{"id":7,"name":"later"}]},
        {"op":"edit","id":3,"name":"new 📌"},state,{"op":"edit","id":99,"name":"missing"},state,
        {"op":"edit","id":7,"name":"followup"},state]),
        json!([
            true,
            changed,
            true,
            changed,
            true,
            [[3, "new 📌"], [7, "followup"]]
        ]),
        json!([
            edit_wire(3, "new 📌"),
            edit_wire(99, "missing"),
            edit_wire(7, "followup")
        ]),
    )]);
}

#[test]
fn rename_uses_utf8_byte_lengths_on_both_sides_of_the_long_string_boundary() {
    check([253, 254, 257].map(|size| {
        let name = format!("{}📌", "x".repeat(size - 4));
        case(
            &[],
            EDIT,
            json!([yes()]),
            json!([{"op":"seed","rows":[{"id":4,"name":"old"}]},
            {"op":"edit","id":4,"name":name},{"op":"shortcuts"}]),
            json!([true, [[4, name]]]),
            json!([edit_wire(4, &name)]),
        )
    }));
}

#[test]
fn reorder_reports_each_local_completion_and_appends_unlisted_shortcuts() {
    let state = json!({"op":"shortcuts"});
    let order = json!([[7, "bye"], [3, "faq"], [5, "greet"]]);
    check([case(
        &[],
        REORDER,
        json!(["SHORTCUT_INVALID", no(), yes()]),
        json!([
        {"op":"seed","rows":[{"id":3,"name":"faq"},{"id":5,"name":"greet"},{"id":7,"name":"bye"}]},
        {"op":"reorder","ids":[7,99,3]},state,{"op":"reorder","ids":[]},state,{"op":"reorder","ids":[5,5]},state]),
        json!([
            [true, 1],
            order,
            [true, 1],
            order,
            [true, 1],
            [[5, "greet"], [5, "greet"], [7, "bye"], [3, "faq"]]
        ]),
        json!([
            w(&[0x60331907, VECTOR, 3, 7, 99, 3]),
            w(&[0x60331907, VECTOR, 0]),
            w(&[0x60331907, VECTOR, 2, 5, 5])
        ]),
    )]);
}

#[test]
fn deletion_enqueues_history_and_shortcut_requests_and_removes_only_selected_preferences() {
    let initial = snapshot(
        vec![shortcut(3, "faq", 80), shortcut(5, "intro", 81)],
        vec![message(80, 3, "FAQ", None)],
    );
    let (mut input, mut expected) = case(
        &[1000],
        GET,
        json!([initial]),
        json!([
        {"op":"refresh"},{"op":"delete","ids":[3]},{"op":"shortcuts"},{"op":"wait","method":DELETE,"count":1}]),
        json!([true, true, [[5, "intro"]], 1]),
        json!([refresh_request(0)]),
    );
    input["routes"] = json!({(DELETE_ROWS):updates(),(DELETE):yes()});
    expected["rpc"][DELETE_ROWS] = json!([w(&[0xe105e910, 3, VECTOR, 1, 80])]);
    expected["rpc"][DELETE] = json!([w(&[0x3cc04740, 3])]);
    check([(input, expected)]);
}

#[test]
fn sending_uses_empty_id_vectors_and_skips_missing_peers_even_after_rpc_failure() {
    check([case(
        &[11, 12],
        SEND,
        json!([updates(), "SHORTCUT_INVALID"]),
        json!([
        {"op":"send","peer":11,"id":7},{"op":"send","peer":12,"id":19},{"op":"send","peer":99,"id":8},{"op":"shortcuts"}]),
        json!([true, true, true, null]),
        json!([
            w(&[0x6c750de1, 0xdde8a54c, 11, 0, 1011, 0, 7, VECTOR, 0, VECTOR, 0]),
            w(&[0x6c750de1, 0xdde8a54c, 12, 0, 1012, 0, 19, VECTOR, 0, VECTOR, 0])
        ]),
    )]);
}

fn recipients(categories: i32, additional: &[i64], excluded: &[i64], exclude: bool) -> Value {
    let peers = |ids: &[i64]| ids.iter().map(|id| json!({"iv":id})).collect::<Vec<_>>();
    json!({"categories":categories,"additionalPeers":peers(additional),"excludePeers":peers(excluded),"exclude":exclude})
}
fn change(field: &str, value: &Value) -> Value {
    json!({"op":field,"value":value})
}
fn cache(field: &str) -> Value {
    json!({"op":"cache","field":field})
}

#[test]
fn greeting_caches_unresolved_recipients_but_sends_only_available_users() {
    let greeting =
        json!({"shortcutId":17,"recipients":recipients(5,&[11,99],&[12],true),"inactivityDays":28});
    let read = cache("greeting");
    let wire = [
        w(&[0x66cdafc4, 1, 0x0194cb3b, 17, 0x6f8b32aa, 0x35]),
        vector(vec![input_user(11)]),
        w(&[28]),
    ]
    .concat();
    check([case(
        &[11, 1000],
        GREETING,
        json!(["SHORTCUT_INVALID", no()]),
        json!([change("greeting",&greeting),read,{"op":"greeting"},read]),
        json!([true, greeting, true, null]),
        json!([wire, w(&[0x66cdafc4, 0])]),
    )]);
}

#[test]
fn away_schedules_preserve_offline_flags_and_custom_bounds_across_rejections_and_clear() {
    let targets = recipients(10, &[11], &[], false);
    let always = json!({"shortcutId":21,"recipients":recipients(0,&[],&[],false),"schedule":{"discriminator":0},"sendWhenOffline":false});
    let outside = json!({"shortcutId":22,"recipients":targets,"schedule":{"discriminator":1},"sendWhenOffline":true});
    let custom = json!({"shortcutId":23,"recipients":targets,"schedule":{"discriminator":2,"customBeginTimestamp":10000,"customEndTimestamp":20000},"sendWhenOffline":false});
    let read = cache("away");
    let header = w(&[0xa26a7fa5, 1, 0x832175e0]);
    let mapped = [w(&[0x6f8b32aa, 0x1a]), vector(vec![input_user(11)])].concat();
    let first = [header.clone(), w(&[0, 21, 0xc9b9e2b9, 0x6f8b32aa, 0])].concat();
    let second = [header.clone(), w(&[1, 22, 0xc3f2f501]), mapped.clone()].concat();
    let third = [header, w(&[0, 23, 0xcc4d9ecc, 10000, 20000]), mapped].concat();
    check([case(
        &[11, 1000],
        AWAY,
        json!([yes(), "SHORTCUT_INVALID", no(), yes()]),
        json!([
        change("away",&always),read,change("away",&outside),read,change("away",&custom),read,{"op":"away"},read]),
        json!([true, always, true, outside, true, custom, true, null]),
        json!([first, second, third, w(&[0xa26a7fa5, 0])]),
    )]);
}

#[test]
fn intro_caches_stickers_without_references_but_only_sends_referenced_documents() {
    let id = 9_007_199_254_740_993_i64;
    let hash = -4_294_967_299_i64;
    let missing = json!({"title":"Welcome","text":"Ask us 📌","file":{"namespace":5,"id":id,"hash":hash,"dc":2,
        "size":15,"name":"sticker.webp","mime":"image/webp"}});
    let mut full = missing.clone();
    full["file"]["reference"] = json!([1, 254, 128]);
    let read = cache("intro");
    let header = |flag| w(&[0xa614d034, 1, 0x09c469cd, flag]);
    let strings = [text("Welcome"), text("Ask us 📌")].concat();
    let first = [
        header(1),
        strings.clone(),
        w(&[0x1abfb575]),
        long(id),
        long(hash),
        vec![3, 1, 254, 128],
    ]
    .concat();
    let second = [header(0), strings].concat();
    let third = [header(0), text("Hello"), text("")].concat();
    check([case(
        &[1000],
        INTRO,
        json!([yes(), "FILE_REFERENCE_EXPIRED", no(), yes()]),
        json!([
        change("intro",&full),read,change("intro",&missing),read,
        {"op":"intro","value":{"title":"Hello","text":""}},read,{"op":"intro"},read]),
        json!([
            true,
            [
                "known",
                "Welcome",
                "Ask us 📌",
                [5, id, hash, [1, 254, 128], "image/webp", 15]
            ],
            true,
            [
                "known",
                "Welcome",
                "Ask us 📌",
                [5, id, hash, null, "image/webp", 15]
            ],
            true,
            ["known", "Hello", "", null],
            true,
            ["known", null]
        ]),
        json!([first, second, third, w(&[0xa614d034, 0])]),
    )]);
}

#[test]
fn connected_bot_preserves_metadata_only_for_the_same_identity_and_filters_both_lists() {
    let empty = recipients(0, &[], &[], false);
    let selected = recipients(15, &[12, 99], &[13, 98], true);
    let initial = json!({"id":{"iv":11},"rights":{"v":0},"recipients":empty,
        "device":"Fixture Device","date":123,"location":"Fixture City"});
    let updated = json!({"id":{"iv":11},"rights":{"v":0x3fff},"recipients":selected});
    let mut retained = initial.clone();
    retained["rights"] = json!({"v":0x3fff});
    retained["recipients"] = selected;
    let new =
        json!({"id":{"iv":12},"rights":{"v":0x1002},"recipients":empty,"device":"New Device"});
    let read = cache("bot");
    let header = |flags| w(&[0x66a08c7e, 1, 0xa0624cf7, flags]);
    let none = w(&[0xc4e5921e, 0]);
    let first = [header(0), input_user(11), none.clone()].concat();
    let second = [
        header(0x3fff),
        input_user(11),
        w(&[0xc4e5921e, 0x7f]),
        vector(vec![input_user(12)]),
        vector(vec![input_user(13)]),
    ]
    .concat();
    let third = [header(0x1002), input_user(12), none.clone()].concat();
    let clear = [w(&[0x66a08c7e, 2, 0xb98886cf]), none].concat();
    check([case(
        &[11, 12, 13, 1000],
        BOT,
        json!([updates(), "BOT_INVALID", updates(), updates()]),
        json!([
        change("bot",&initial),read,change("bot",&updated),read,change("bot",&new),read,{"op":"bot"},read]),
        json!([true, initial, true, retained, true, new, true, null]),
        json!([first, second, third, clear]),
    )]);
}

#[test]
fn personal_channel_caches_missing_peers_and_distinguishes_known_clear_from_unknown() {
    let id = (2_i64 << 32) | 53;
    let hash = -9_007_199_254_740_993_i64;
    let seed = json!({"op":"channels","rows":[{"id":id,"hash":hash,"title":"Fixture","date":100,"version":1},
        {"id":id+1,"title":"Without hash","date":100,"version":1}]});
    let present = json!({"peerId":{"iv":id},"subscriberCount":500,"topMessageId":12});
    let unresolved = json!({"peerId":{"iv":id+1},"topMessageId":13});
    let absent = json!({"peerId":{"iv":id+2},"subscriberCount":80});
    let read = cache("personal");
    let wire = [w(&[0xd94305e0, 0xf35aec28]), long(53), long(hash)].concat();
    let empty = w(&[0xd94305e0, 0xee8c1e86]);
    check([case(
        &[1000],
        PERSONAL,
        json!([yes(), no(), "CHANNEL_INVALID", yes()]),
        json!([
        seed,change("personal",&present),read,change("personal",&unresolved),read,
        change("personal",&absent),read,{"op":"personal"},read]),
        json!([true,{"d":1,"v":present},true,{"d":1,"v":unresolved},true,{"d":1,"v":absent},true,{"d":1}]),
        json!([wire, empty, empty, empty]),
    )]);
}
