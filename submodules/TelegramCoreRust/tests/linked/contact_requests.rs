use serde_json::{json, Value};

const SYNC: &str = "contacts.getContacts";
const DELETE: &str = "contacts.deleteContacts";
const RESET: &str = "contacts.resetSaved";
const GROUPS: &str = "messages.getCommonChats";
const INFO: &str = "bots.setBotInfo";
const EMOJI: &str = "bots.toggleUserEmojiStatusPermission";
const VERIFY: &str = "bots.setCustomVerification";
const ERROR: &str = "CONTACTS_UNAVAILABLE";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Vec<u8> {
    let mut data = if s.len() < 254 {
        vec![s.len() as u8]
    } else {
        words(&[254 | ((s.len() as u32) << 8)])
    };
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn yes() -> Vec<u8> {
    words(&[0x997275b5])
}
fn no() -> Vec<u8> {
    words(&[0xbc799737])
}
fn updates() -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}
fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn user_wire(id: i64, name: &str) -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn contacts(count: u32, users: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0xeae87e42]),
        vector(&[]),
        words(&[count]),
        vector(users),
    ]
    .concat()
}
fn sync_request(hash: i64) -> Vec<u8> {
    [words(&[0x5dd69e12]), long(hash)].concat()
}
fn delete_request(ids: &[i64]) -> Vec<u8> {
    let users: Vec<_> = ids.iter().copied().map(input_user).collect();
    [words(&[0x096a0e00]), vector(&users)].concat()
}

fn group_id(id: i64) -> i64 {
    (1_i64 << 32) + id
}
fn channel_id(id: i64) -> i64 {
    (2_i64 << 32) + id
}
fn group(id: i64) -> Value {
    json!({"type":"group","id":group_id(id),"title":format!("Local {id}"),"members":7,"date":12,"version":1})
}
fn user(id: i64) -> Value {
    json!({"type":"user","id":id})
}
fn scenario(
    peers: Value,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    (
        json!({"peers":peers,"replies":replies,"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-contact_requests", &inputs),
        expected
    );
}

#[test]
fn sync_sorts_user_ids_for_the_hash_ignores_groups_and_preserves_roster_on_failure() {
    let initial = contacts(10, &[user_wire(13, "Thirteen"), user_wire(12, "Twelve")]);
    let replacement = contacts(20, &[user_wire(14, "Fourteen")]);
    let sync = json!({"op":"sync"});
    let roster = json!({"op":"roster"});
    let names = json!({"op":"names","ids":[12,13,14]});
    let unchanged = json!([[12, 13, group_id(11)], 10]);
    let hash = sync_request(5_652_500_426_424_996);
    check(vec![scenario(
        json!([group(11)]),
        json!({(SYNC):[initial,words(&[0xb74ba9d2]),ERROR,replacement]}),
        json!([sync,roster,names,{"op":"seedRoster","ids":[13,group_id(11),12]},sync,roster,sync,roster,sync,roster,names]),
        json!([
            true,
            [[12, 13], 10],
            ["Twelve", "Thirteen", null],
            true,
            unchanged,
            true,
            unchanged,
            true,
            [[14], 20],
            ["Twelve", "Thirteen", null]
        ]),
        json!({(SYNC):[sync_request(0),hash,hash,hash]}),
    )]);
}

#[test]
fn initial_sync_persists_every_user_across_the_five_hundred_record_batch_boundary() {
    let mut cases = Vec::new();
    for count in [499_i64, 500, 501] {
        let ids: Vec<_> = (2000..2000 + count).collect();
        let users: Vec<_> = ids
            .iter()
            .rev()
            .map(|&id| user_wire(id, &format!("User {id}")))
            .collect();
        let names: Vec<_> = ids.iter().map(|id| format!("User {id}")).collect();
        cases.push(scenario(
            json!([]),
            json!({(SYNC):[contacts(700,&users)]}),
            json!([{"op":"sync"},{"op":"roster"},{"op":"names","ids":ids}]),
            json!([true, [ids, 700], names]),
            json!({(SYNC):[sync_request(0)]}),
        ));
    }
    check(cases);
}

#[test]
fn deletion_filters_wire_users_but_removes_requested_local_ids_and_story_subscriptions() {
    let g = group_id(25);
    let roster = json!({"op":"roster"});
    let stories = json!({"op":"stories"});
    let mut cases = Vec::new();
    for replies in [
        json!(["CONTACT_ID_INVALID", updates()]),
        json!([updates(), ERROR]),
    ] {
        cases.push(scenario(json!([{"type":"user","id":21,"hidden":false},{"type":"user","id":22,"hidden":true},user(23),user(24),group(25)]),
            json!({(DELETE):replies}),
            json!([{"op":"seedRoster","ids":[21,22,23,24,g],"count":8},{"op":"seedStories","filtered":[21,24],"hidden":[22]},
                {"op":"delete","peer":21},roster,stories,{"op":"batchDelete","ids":[23,g,999,22]},roster,stories,
                {"op":"batchDelete","ids":[g,999]},{"op":"delete","peer":999},roster]),
            json!([true,[[22,23,24,g],8],[[24],[22]],true,[[24],8],[[24],[]],true,true,[[24],8]]),
            json!({(DELETE):[delete_request(&[21]),delete_request(&[23,22])]})));
    }
    check(cases);
}

#[test]
fn batch_delete_with_no_input_users_leaves_membership_intact_and_duplicates_reach_the_wire() {
    let g = group_id(26);
    let roster = json!({"op":"roster"});
    check(vec![scenario(
        json!([group(26), user(27)]),
        json!({(DELETE):[updates()]}),
        json!([{"op":"seedRoster","ids":[g,27],"count":3},{"op":"batchDelete","ids":[g,999]},roster,
            {"op":"delete","peer":g},roster,{"op":"batchDelete","ids":[27,27]},roster]),
        json!([true, [[27, g], 3], true, [[27, g], 3], true, [[g], 3]]),
        json!({(DELETE):[delete_request(&[27,27])]}),
    )]);
}

#[test]
fn delete_all_clears_import_records_even_on_errors_and_reset_accepts_both_boolean_replies() {
    let phone = "+10005550031";
    let imports = json!({"op":"imports","phone":phone});
    let mut cases = Vec::new();
    for (deleted, reset) in [
        (json!(ERROR), json!(ERROR)),
        (json!(updates()), json!(no())),
    ] {
        cases.push(scenario(json!([user(31)]),json!({(DELETE):[deleted],(RESET):[reset,yes(),no()]}),
            json!([{"op":"seedRoster","ids":[31],"count":7},{"op":"retryLater","phone":phone},imports,
            {"op":"deleteAll"},{"op":"roster"},imports,{"op":"reset"},{"op":"reset"}]),
            json!([[1,true],true,[[],7],[0,false],true,true]),
            json!({(DELETE):[delete_request(&[31])],(RESET):vec![words(&[0x879537f1]);3]})));
    }
    check(cases);
}

fn group_wire(id: i64, title: &str) -> Vec<u8> {
    [
        words(&[0x41cbf256, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 7, 12, 2]),
    ]
    .concat()
}
fn channel_wire(id: i64, title: &str) -> Vec<u8> {
    [
        words(&[0x7ad15240, 0x2100, 0]),
        long(id),
        long(id + 1000),
        text(title),
        words(&[0x37c1011c, 12]),
    ]
    .concat()
}
fn common_request(id: i64, max: i64) -> Vec<u8> {
    [
        words(&[0xe40ca104]),
        input_user(id),
        long(max),
        words(&[32]),
    ]
    .concat()
}
fn ready() -> Value {
    json!({"op":"page","loading":false,"minimum":0})
}

#[test]
fn common_groups_deduplicate_pages_and_cache_only_the_first_page() {
    let first = [
        words(&[0x9cd81144, 3]),
        vector(&[group_wire(49, "First"), channel_wire(47, "Second")]),
    ]
    .concat();
    let next = [
        words(&[0x64ff9fd5]),
        vector(&[channel_wire(47, "Server duplicate"), group_wire(45, "Last")]),
    ]
    .concat();
    let cache = json!({"op":"cachedGroups","peer":41});
    let known = group_id(49);
    let channel = channel_id(47);
    let last = group_id(45);
    let saved = json!([[known, channel], 3]);
    let more = json!({"op":"more"});
    check(vec![scenario(
        json!([user(41)]),
        json!({(GROUPS):[first,next]}),
        json!([{"op":"open","peer":41},ready(),cache,more,more,ready(),more,{"op":"titles","ids":[known,last]},cache]),
        json!([
            [[[known, "First"], [channel, "Second"]], 3, "ready", true],
            saved,
            [
                [[known, "First"], [channel, "Second"], [last, "Last"]],
                3,
                "ready",
                false
            ],
            ["First", "Last"],
            saved
        ]),
        json!({(GROUPS):[common_request(41,0),common_request(41,47)]}),
    )]);
}

#[test]
fn cached_and_hint_groups_are_visible_during_refresh_and_only_remote_rows_are_cached() {
    let mut cases = Vec::new();
    let remote = [words(&[0x64ff9fd5]), vector(&[group_wire(55, "Remote")])].concat();
    let loading = json!({"op":"page","loading":true,"minimum":1});
    let release = json!({"op":"release","gate":1});
    let replies = json!({(GROUPS):[{"gate":1,"bytes":remote}]});
    let cached = group_id(53);
    let hint = group_id(54);
    let new = group_id(55);
    cases.push(scenario(json!([user(51),group(53)]),replies.clone(),
        json!([{"op":"seedGroups","peer":51,"ids":[group_id(99),cached],"count":8},{"op":"open","peer":51},
            loading,release,ready(),{"op":"cachedGroups","peer":51}]),
        json!([[[[cached,"Local 53"]],8,"loading"],[[[cached,"Local 53"],[new,"Remote"]],2,"ready",false],[[new],0]]),
        json!({(GROUPS):[common_request(51,0)]})));
    cases.push(scenario(json!([user(52),group(54)]),replies,
        json!([{"op":"open","peer":52,"hint":hint},loading,release,ready(),{"op":"cachedGroups","peer":52}]),
        json!([[[[hint,"Local 54"]],null,"loading"],[[[hint,"Local 54"],[new,"Remote"]],2,"ready",false],[[new],0]]),
        json!({(GROUPS):[common_request(52,0)]})));
    check(cases);
}

#[test]
fn unavailable_users_and_server_errors_finish_with_an_empty_common_groups_cache() {
    let mut cases = Vec::new();
    for (id, peers, replies, requests) in [
        (
            61,
            json!([user(61)]),
            json!(["USER_ID_INVALID"]),
            json!([common_request(61, 0)]),
        ),
        (999, json!([]), json!([]), json!([])),
        (group_id(62), json!([group(62)]), json!([]), json!([])),
    ] {
        cases.push(scenario(
            peers,
            json!({(GROUPS):replies}),
            json!([{"op":"open","peer":id},ready(),{"op":"cachedGroups","peer":id}]),
            json!([[[], 0, "ready", false], [[], 0]]),
            json!({(GROUPS):requests}),
        ));
    }
    check(cases);
}

fn bot_request(id: i64, flags: u32, value: &str) -> Vec<u8> {
    [
        words(&[0xb8dc973e, flags]),
        input_user(id),
        words(&[0]),
        text(value),
    ]
    .concat()
}
fn bot_op(op: &str, peer: i64, value: &str) -> Value {
    json!({"op":op,"peer":peer,"text":value})
}
fn snapshot(peer: i64) -> Value {
    json!({"op":"bot","peer":peer})
}

#[test]
fn public_bot_fields_survive_successful_edits_after_editable_info_is_lost() {
    let privacy = "https://example.invalid/policy";
    let public = |description: &str| {
        json!({"description":description,"menu":"commands","privacy":privacy,
        "commands":[{"text":"start","description":"Start the bot","ephemeral":true}]})
    };
    let mirrored = json!({"type":"user","id":71,"cache":{"editable":["Fixture 71","Original bio","Original description"],
        "about":"Original bio","info":public("Original description")}});
    let localized = json!({"type":"user","id":72,"names":{"first":"Localized","last":"Agent"},
        "cache":{"editable":["Original name","Original bio","Original description"],"about":"Localized bio","info":public("Localized description")}});
    let editable = json!({"type":"user","id":73,"cache":{"editable":["Fixture 73","","Old"]}});
    let other = json!({"type":"user","id":74,"cache":{"about":"Existing"}});
    let original = json!([
        "Fixture 71",
        null,
        null,
        "Original bio",
        [
            "Original description",
            [["start", "Start the bot", true]],
            ["commands"],
            privacy
        ],
        0
    ]);
    let translated = json!([
        "Localized",
        "Agent",
        null,
        "Localized bio",
        [
            "Localized description",
            [["start", "Start the bot", true]],
            ["commands"],
            privacy
        ],
        0
    ]);
    let requests = vec![
        bot_request(71, 12, "Renamed"),
        bot_request(71, 5, "Updated bio"),
        bot_request(71, 6, "Updated description"),
        bot_request(72, 12, "New default name"),
        bot_request(72, 5, "New default bio"),
        bot_request(72, 6, "New default description"),
        bot_request(73, 6, "Only editable"),
        bot_request(74, 5, "Ignored"),
    ];
    check(vec![scenario(
        json!([mirrored, localized, editable, other]),
        json!({(INFO):vec![yes();8]}),
        json!([
            snapshot(71),
            snapshot(72),
            bot_op("name", 71, "Renamed"),
            bot_op("about", 71, "Updated bio"),
            bot_op("description", 71, "Updated description"),
            bot_op("name", 72, "New default name"),
            bot_op("about", 72, "New default bio"),
            bot_op("description", 72, "New default description"),
            bot_op("description", 73, "Only editable"),
            bot_op("about", 74, "Ignored"),
            snapshot(71),
            snapshot(72),
            snapshot(73),
            snapshot(74)
        ]),
        json!([
            original,
            translated,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            original,
            translated,
            ["Fixture 73", null, null, null, null, 0],
            ["Fixture 74", null, null, "Existing", null, 0]
        ]),
        json!({(INFO):requests}),
    )]);
}

#[test]
fn bot_info_false_replies_complete_but_rpc_and_peer_failures_do_not_mutate_cache() {
    let bot = json!({"type":"user","id":81,"cache":{"editable":["Fixture 81","Bio","Description"],"about":"Bio"}});
    let unchanged = json!(["Fixture 81", null, null, "Bio", null, 0]);
    check(vec![scenario(
        json!([bot, group(82)]),
        json!({(INFO):[no(),"BOT_INVALID",no()]}),
        json!([
            snapshot(81),
            bot_op("name", 81, "False result"),
            bot_op("about", 81, "RPC error"),
            bot_op("description", 81, "Not changed"),
            bot_op("name", group_id(82), "Not a user"),
            bot_op("about", 999, "Missing"),
            bot_op("description", 999, "Missing"),
            snapshot(81)
        ]),
        json!([unchanged, true, false, true, false, false, false, unchanged]),
        json!({(INFO):[bot_request(81,12,"False result"),bot_request(81,5,"RPC error"),bot_request(81,6,"Not changed")]}),
    )]);
}

#[test]
fn bot_info_preserves_web_menu_and_encodes_utf8_byte_lengths_at_the_long_string_boundary() {
    let url = "https://example.invalid/menu";
    let bot = json!({"type":"user","id":83,"cache":{"info":{"description":"Keep","commands":[],"menu":"webView","label":"Open","url":url}}});
    let mut cases = Vec::new();
    for value in [String::new(), "é".repeat(126) + "a", "é".repeat(127)] {
        cases.push(scenario(
            json!([bot]),
            json!({(INFO):[yes()]}),
            json!([bot_op("description", 83, &value), snapshot(83)]),
            json!([
                true,
                [
                    "Fixture 83",
                    null,
                    null,
                    null,
                    ["Keep", [], ["webView", "Open", url], null],
                    0
                ]
            ]),
            json!({(INFO):[bot_request(83,6,&value)]}),
        ));
    }
    check(cases);
}

#[test]
fn emoji_permission_requires_true_preserves_other_flags_and_creates_absent_cache() {
    let first = json!({"type":"user","id":91,"cache":{"flags":4,"about":"Keep"}});
    let toggle = |peer, enabled| json!({"op":"emoji","peer":peer,"enabled":enabled});
    let enabled = json!(["Fixture 91", null, null, "Keep", null, 68]);
    let disabled = json!(["Fixture 91", null, null, "Keep", null, 4]);
    let request = |id, value| [words(&[0x06de6392]), input_user(id), value].concat();
    let revoke = request(91, no());
    check(vec![scenario(
        json!([first, user(92), group(93)]),
        json!({(EMOJI):[yes(),no(),"BOT_INVALID",yes(),yes()]}),
        json!([
            toggle(91, true),
            snapshot(91),
            toggle(91, false),
            snapshot(91),
            toggle(91, false),
            snapshot(91),
            toggle(91, false),
            toggle(92, true),
            toggle(group_id(93), true),
            snapshot(91),
            snapshot(92)
        ]),
        json!([
            true,
            enabled,
            false,
            enabled,
            false,
            enabled,
            true,
            true,
            false,
            disabled,
            ["Fixture 92", null, null, null, null, 64]
        ]),
        json!({(EMOJI):[request(91,yes()),revoke,revoke,revoke,request(92,yes())]}),
    )]);
}

#[test]
fn verification_resolves_only_known_mentions_and_omits_empty_or_absent_descriptions() {
    let g = group_id(103);
    let entities = json!([{"start":0,"end":3,"_rawValue":11,"peerId":102},{"start":4,"end":7,"_rawValue":11,"peerId":999},
        {"start":0,"end":7,"_rawValue":6}]);
    let disable = |bot, peer| json!({"op":"verify","bot":bot,"peer":peer,"enabled":false});
    let prefix = |flags| {
        [
            words(&[0xf4946757, flags]),
            input_user(101),
            words(&[0x35a95cb9]),
            long(103),
        ]
        .concat()
    };
    let mention = [words(&[0x208e68c9, 0, 3]), input_user(102)].concat();
    let formatted = [
        prefix(7),
        words(&[0x751f3146]),
        text("Ada Bob"),
        vector(&[mention, words(&[0xbd610bc9, 0, 7])]),
    ]
    .concat();
    let plain = [
        prefix(7),
        words(&[0x751f3146]),
        text("Verified"),
        vector(&[]),
    ]
    .concat();
    check(vec![scenario(
        json!([user(101), user(102), group(103)]),
        json!({(VERIFY):[yes(),no(),yes(),yes(),yes(),"CHAT_ADMIN_REQUIRED"]}),
        json!([{"op":"verify","bot":101,"peer":g,"enabled":true,"text":"Ada Bob","entities":entities},
            {"op":"verify","bot":101,"peer":g,"enabled":true,"text":"","entities":entities},
            {"op":"verify","bot":101,"peer":g,"enabled":true},
            {"op":"verify","bot":101,"peer":g,"enabled":true,"text":"Verified"},
            disable(101,g),disable(101,g),disable(g,g),disable(101,999)]),
        json!([true, true, true, true, true, false, false, false]),
        json!({(VERIFY):[formatted,prefix(3),prefix(3),plain,prefix(1),prefix(1)]}),
    )]);
}
