use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const WIDE: i64 = 9_007_199_254_740_993;
const SIMPLE: &str = "messages.requestSimpleWebView";
const MAIN: &str = "messages.requestMainWebView";
const JOIN: &str = "messages.requestChatJoinWebView";
const WEB: &str = "messages.requestWebView";
const APP: &str = "messages.requestAppWebView";
const ALIVE: &str = "messages.prolongWebView";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let n = value.len();
    let mut result = if n < 254 {
        vec![n as u8]
    } else {
        vec![254, n as u8, (n >> 8) as u8, (n >> 16) as u8]
    };
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn vector(items: &[Bytes]) -> Bytes {
    let mut result = words(&[VECTOR, items.len() as u32]);
    result.extend(items.iter().flatten());
    result
}

fn user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn data_json(value: &str) -> Bytes {
    [words(&[0x7d748d04]), text(value)].concat()
}
fn theme() -> Bytes {
    data_json(r##"{"bg_color":"#101010"}"##)
}
fn platform() -> Bytes {
    text(
        if std::env::var_os("TELEGRAM_CORE_SIMULATOR").is_some_and(|id| !id.is_empty()) {
            "ios"
        } else {
            "macos"
        },
    )
}
fn updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}

fn response(url: &str, flags: u32, query: Option<i64>) -> Bytes {
    [
        words(&[0x4d22ff98, flags | u32::from(query.is_some())]),
        query.map(long).unwrap_or_default(),
        text(url),
    ]
    .concat()
}

fn view(url: &str, flags: i32, query: Option<i64>, alive: bool) -> Value {
    json!([true, [[url, flags, query, alive]]])
}

fn run(users: &[i64], replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"users":users,"replies":replies,"actions":actions})];
    batch("linked-web_views", &inputs).pop().unwrap()
}

fn check(
    users: &[i64],
    method: &str,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) {
    let result = run(users, json!({(method):replies,(ALIVE):[]}), actions);
    assert_eq!(
        result,
        json!({"trace":trace,"requests":{(method):requests,(ALIVE):[]}})
    );
}

#[test]
fn simple_sources_and_themes_control_wire_flags_and_queries_do_not_keep_alive() {
    let req = |flags: u32, params: Bytes| {
        [words(&[0x413a3e73, flags]), user(11), params, platform()].concat()
    };
    let url = "https://example.test/app";
    check(
        &[11],
        SIMPLE,
        json!([
            response("generic", 14, Some(WIDE)),
            response("inline", 2, None),
            response("settings", 8, None),
            "BOT_INVALID"
        ]),
        json!([
            {"op":"simple","source":"generic","bot":11,"url":url,"theme":{"bg_color":"#101010"}},
            {"op":"simple","source":"inline","bot":11},{"op":"simple","source":"settings","bot":11},
            {"op":"simple","source":"generic","bot":11},{"op":"simple","source":"generic","bot":99}
        ]),
        json!([
            view("generic", 7, Some(WIDE), false),
            view("inline", 1, None, false),
            view("settings", 4, None, false),
            [false, []],
            [false, []]
        ]),
        json!([
            req(9, [text(url), theme()].concat()),
            req(2, vec![]),
            req(4, vec![]),
            req(0, vec![])
        ]),
    );
}

#[test]
fn main_view_inline_start_and_sizing_survive_while_unresolved_peers_skip_transport() {
    let req = |flags: u32, params: Bytes| {
        [
            words(&[0xc9e01e7b, flags]),
            peer(12),
            user(11),
            params,
            platform(),
        ]
        .concat()
    };
    let generic = |bot: i64, id: i64| json!({"op":"main","source":"generic","bot":bot,"peer":id,"compact":false,"fullscreen":true});
    check(
        &[11, 12],
        MAIN,
        json!([
            response("main", 12, Some(-23)),
            response("settings", 0, None),
            "BOT_INVALID"
        ]),
        json!([
            {"op":"main","source":"inline","start":"start-📌","peer":12,"bot":11,"theme":{"bg_color":"#101010"},"compact":true,"fullscreen":true},
            {"op":"main","source":"settings","peer":12,"bot":11,"compact":false,"fullscreen":false},
            generic(11,99),generic(99,12),generic(11,12)
        ]),
        json!([
            view("main", 6, Some(-23), false),
            view("settings", 0, None, false),
            [false, []],
            [false, []],
            [false, []]
        ]),
        json!([
            req(0x183, [text("start-📌"), theme()].concat()),
            req(4, vec![]),
            req(0x100, vec![])
        ]),
    );
}

#[test]
fn join_view_retains_signed_query_boundaries_and_optional_theme() {
    let req = |flags: u32, id: i64, params: Bytes| {
        [words(&[0xba9ee679, flags]), long(id), params, platform()].concat()
    };
    check(
        &[],
        JOIN,
        json!([
            response("join", 14, Some(i64::MIN)),
            response("plain", 0, None),
            "QUERY_ID_INVALID"
        ]),
        json!([{"op":"join","query":WIDE,"theme":{"bg_color":"#101010"}},{"op":"join","query":-1},{"op":"join","query":42}]),
        json!([
            view("join", 7, Some(i64::MIN), false),
            view("plain", 0, None, false),
            [false, []]
        ]),
        json!([
            req(1, WIDE, theme()),
            req(0, -1, vec![]),
            req(0, 42, vec![])
        ]),
    );
}

#[test]
fn replies_clamp_thread_ids_and_only_queries_create_a_keep_alive_signal() {
    let req = |flags: u32, params: Bytes, reply: &[u32]| {
        [
            words(&[0x269dc2c1, flags]),
            peer(12),
            user(11),
            params,
            platform(),
            words(reply),
        ]
        .concat()
    };
    let plain = |id: i64, bot: i64| json!({"op":"web","peer":id,"bot":bot,"menu":true});
    let url = "https://example.test/app";
    check(
        &[11, 12],
        WEB,
        json!([
            response("reply", 14, Some(WIDE)),
            response("plain", 4, None),
            response("no-thread", 0, None),
            response("zero", 0, Some(0)),
            "BOT_WEBVIEW_DISABLED"
        ]),
        json!([
            {"op":"web","peer":12,"bot":11,"menu":true,"url":url,"payload":"payload","theme":{"bg_color":"#101010"},"reply":71,"thread":i64::MAX},
            {"op":"web","peer":12,"bot":11,"menu":false,"thread":55},
            {"op":"web","peer":12,"bot":11,"menu":false,"reply":71},
            {"op":"web","peer":12,"bot":11,"menu":false,"reply":72,"thread":i64::MIN},
            plain(99,11),plain(12,99),plain(12,11)
        ]),
        json!([
            view("reply", 7, Some(WIDE), true),
            view("plain", 2, None, false),
            view("no-thread", 0, None, false),
            view("zero", 0, Some(0), true),
            [false, []],
            [false, []],
            [false, []]
        ]),
        json!([
            req(
                31,
                [text(url), text("payload"), theme()].concat(),
                &[0x75c1ad70, 1, 71, 0x7fffffff]
            ),
            req(0, vec![], &[]),
            req(1, vec![], &[0x75c1ad70, 0, 71]),
            req(1, vec![], &[0x75c1ad70, 1, 72, 0x80000000]),
            req(16, vec![], &[])
        ]),
    );
}

#[test]
fn monoforum_replies_use_only_resolvable_thread_peers() {
    let id = (2_i64 << 32) + 23;
    let request = |thread: i64| json!({"op":"web","peer":id,"bot":11,"menu":false,"reply":77,"thread":thread});
    let header = [
        words(&[0x269dc2c1, 1, 0x27bcbbfc]),
        long(23),
        long(-42),
        user(11),
        platform(),
    ]
    .concat();
    let resolved = [header.clone(), words(&[0x75c1ad70, 32, 77]), peer(13)].concat();
    let missing = [header, words(&[0x75c1ad70, 0, 77])].concat();
    check(
        &[11, 13],
        WEB,
        json!([
            response("forum", 0, Some(10)),
            response("fallback", 0, None)
        ]),
        json!([{"op":"channel","peer":id,"hash":-42,"title":"Forum","version":1,"date":100,"flags":8192},request(13),request(99)]),
        json!([
            view("forum", 0, Some(10), true),
            view("fallback", 0, None, false)
        ]),
        json!([resolved, missing]),
    );
}

#[test]
fn app_references_keep_full_width_ids_or_resolve_short_names_and_write_permission() {
    let hash = -4_294_967_299_i64;
    let named = |id: i64, bot: i64, write: bool| json!({"op":"app","peer":id,"bot":bot,"name":"tracker","compact":false,"fullscreen":false,"write":write});
    let request = |flags: u32, reference: Bytes| {
        [words(&[0x53618bce, flags]), peer(12), reference, platform()].concat()
    };
    let by_id = [
        words(&[0xa920bd7a]),
        long(WIDE),
        long(hash),
        text("hello"),
        theme(),
    ]
    .concat();
    let by_name = [words(&[0x908c0407]), user(11), text("tracker")].concat();
    check(
        &[11, 12],
        APP,
        json!([
            response("id", 6, Some(123)),
            response("name", 8, None),
            "BOT_APP_INVALID"
        ]),
        json!([{"op":"app","id":WIDE,"hash":hash,"peer":12,"payload":"hello","theme":{"bg_color":"#101010"},"compact":true,"fullscreen":true,"write":true},
               named(12,11,false),named(99,11,false),named(12,99,false),named(12,11,true)]),
        json!([
            view("id", 3, Some(123), false),
            view("name", 4, None, false),
            [false, []],
            [false, []],
            [false, []]
        ]),
        json!([
            request(0x187, by_id),
            request(0, by_name.clone()),
            request(1, by_name)
        ]),
    );
}

#[test]
fn bot_permission_checks_map_failures_to_false_while_allow_completes() {
    let can = "bots.canSendMessage";
    let allow = "bots.allowSendMessage";
    let query = json!({"op":"can","bot":11});
    let grant = json!({"op":"allow","bot":11});
    let result = run(
        &[11],
        json!({(can):[words(&[YES]),words(&[NO]),"BOT_INVALID"],(allow):[updates(),"BOT_INVALID"]}),
        json!([query,query,query,{"op":"can","bot":99},grant,grant]),
    );
    let check = [words(&[0x1359f4e6]), user(11)].concat();
    let write = [words(&[0xf132e3ef]), user(11)].concat();
    assert_eq!(
        result,
        json!({"trace":[true,false,false,false,true,true],"requests":{(can):vec![check;3],(allow):vec![write;2]}})
    );
}

#[test]
fn data_send_places_an_eight_byte_random_id_between_bot_and_exact_strings() {
    let method = "messages.sendWebViewData";
    let data = r#"{"value":7}"#;
    let result = run(
        &[11],
        json!({(method):[updates(),"DATA_INVALID"]}),
        json!([{"op":"send","bot":11,"button":"Send 🚀","data":data},{"op":"send","bot":11,"button":"","data":""},
               {"op":"send","bot":99,"button":"Unknown","data":"unused"}]),
    );
    assert_eq!(result["trace"], json!([true, false, false]));
    let requests: Vec<Bytes> = serde_json::from_value(result["requests"][method].clone()).unwrap();
    assert_eq!(requests.len(), 2);
    let header = [words(&[0xdc0242c8]), user(11)].concat();
    for (actual, (button, payload)) in requests.iter().zip([("Send 🚀", data), ("", "")]) {
        assert_eq!(&actual[..header.len()], header.as_slice());
        assert_eq!(
            &actual[header.len() + 8..],
            [text(button), text(payload)].concat().as_slice()
        );
    }
}

#[test]
fn custom_method_preserves_json_whitespace_and_short_and_long_tl_string_boundaries() {
    let method = "bots.invokeWebViewCustomMethod";
    let first = format!("{{ \"name\": \"{}\" }}", "★".repeat(85));
    let answer = r#"{ "success" : true, "count" : 7 }"#;
    let short = "x".repeat(253);
    let long = "x".repeat(254);
    let call = |bot: i64, name: &str, params: &str| json!({"op":"custom","bot":bot,"method":name,"params":params});
    let request = |name: &str, params: &str| {
        [
            words(&[0x087fc5e7]),
            user(11),
            text(name),
            data_json(params),
        ]
        .concat()
    };
    check(
        &[11],
        method,
        json!([
            data_json(answer),
            data_json("[]"),
            data_json("{}"),
            "CUSTOM_METHOD_INVALID"
        ]),
        json!([
            call(11, "launch", &first),
            call(11, &short, "[]"),
            call(11, &long, "{}"),
            call(11, "unknown", "{}"),
            call(99, "launch", "{}")
        ]),
        json!([
            [true, [answer]],
            [true, ["[]"]],
            [true, ["{}"]],
            [false, []],
            [false, []]
        ]),
        json!([
            request("launch", &first),
            request(&short, "[]"),
            request(&long, "{}"),
            request("unknown", "{}")
        ]),
    );
}
fn program(bot: i64, commission: u32, flags: u32, extra: Bytes) -> Bytes {
    [
        words(&[0xdd0c66f2, flags]),
        long(bot),
        words(&[commission]),
        extra,
    ]
    .concat()
}

#[test]
fn referral_updates_store_server_values_and_preserve_them_when_the_rpc_fails() {
    let method = "bots.updateStarRefProgram";
    let details = [
        words(&[24, 54321, 0xbbb6b4a3]),
        long(WIDE),
        words(&[250000000]),
    ]
    .concat();
    let stored = json!([11, 190, 24, 54321, WIDE, 250000000]);
    let read = json!({"op":"programState","peer":11});
    let req = |flags: u32, values: &[u32]| {
        [words(&[0x778b5ab3, flags]), user(11), words(values)].concat()
    };
    check(
        &[11],
        method,
        json!([
            program(11, 190, 7, details),
            "BOT_INVALID",
            program(11, 225, 0, vec![]),
            program(11, 0, 0, vec![])
        ]),
        json!([{"op":"cache","peer":11},{"op":"update","bot":11,"commission":180,"months":12},read,
               {"op":"update","bot":11,"commission":200},read,{"op":"update","bot":11,"commission":220},read,
               {"op":"update","bot":11},read,{"op":"update","bot":99,"commission":250,"months":12}]),
        json!([
            true,
            stored,
            true,
            stored,
            true,
            [11, 225, null, null, null, null],
            true,
            [11, 0, null, null, null, null],
            true
        ]),
        json!([
            req(1, &[180, 12]),
            req(0, &[200]),
            req(0, &[220]),
            req(0, &[0])
        ]),
    );
}

fn connection(bot: i64, flags: u32, url: &str) -> Bytes {
    let mut bytes = [
        words(&[0x19a13f71, flags]),
        text(url),
        words(&[12345]),
        long(bot),
        words(&[185]),
    ]
    .concat();
    if flags & 1 != 0 {
        bytes.extend(words(&[12]));
    }
    bytes.extend(long(4_294_967_300));
    bytes.extend(long(WIDE));
    bytes
}

fn connections(total: u32, rows: &[Bytes]) -> Bytes {
    [words(&[0x98d5ea1d, total]), vector(rows), vector(&[])].concat()
}

fn item(bot: i64, url: &str, months: Option<u32>) -> Value {
    json!([bot, url, 12345, 185, months, 4294967300_i64, WIDE])
}

#[test]
fn lookup_uses_the_first_connection_and_filters_revoked_or_unresolvable_bots() {
    let method = "payments.getConnectedStarRefBot";
    let call = |bot: i64, id: i64| json!({"op":"lookup","bot":bot,"peer":id});
    let lookup = call(11, 12);
    let second = connection(13, 1, "second");
    let valid = connections(2, &[connection(11, 1, "first"), second.clone()]);
    let revoked = connections(2, &[connection(11, 2, "revoked"), second]);
    let unresolved = connections(1, &[connection(99, 1, "unknown")]);
    let req = [words(&[0xb7d998f0]), peer(12), user(11)].concat();
    check(
        &[11, 12, 13],
        method,
        json!([
            valid,
            revoked,
            unresolved,
            connections(0, &[]),
            "BOT_INVALID"
        ]),
        json!([
            lookup,
            lookup,
            lookup,
            lookup,
            lookup,
            call(99, 12),
            call(11, 99)
        ]),
        json!([
            item(11, "first", Some(12)),
            null,
            null,
            null,
            null,
            null,
            null
        ]),
        json!(vec![req; 5]),
    );
}

#[test]
fn connecting_maps_optional_duration_and_propagates_unresolved_empty_and_failed_replies() {
    let method = "payments.connectStarRefBot";
    let call = |bot: i64, id: i64| json!({"op":"connect","bot":bot,"peer":id});
    let connect = call(11, 12);
    let req = [words(&[0x7ed5348a]), peer(12), user(11)].concat();
    check(
        &[11, 12],
        method,
        json!([
            connections(1, &[connection(11, 0, "ref")]),
            connections(1, &[connection(99, 1, "missing")]),
            connections(0, &[]),
            "BOT_INVALID"
        ]),
        json!([
            connect,
            connect,
            connect,
            connect,
            call(11, 99),
            call(99, 12)
        ]),
        json!([
            [true, [item(11, "ref", None)]],
            [false, []],
            [false, []],
            [false, []],
            [false, []],
            [false, []]
        ]),
        json!(vec![req; 4]),
    );
}

#[test]
fn pause_and_resume_preserve_settings_and_enable_replies_even_when_network_resume_fails() {
    let method = "account.toggleConnectedBotPaused";
    let toggle = json!({"op":"toggle","peer":11});
    let read = json!({"op":"settings","peer":11});
    let req = |value: u32| [words(&[0x646e1097]), peer(11), words(&[value])].concat();
    check(
        &[11],
        method,
        json!([words(&[YES]), "BOT_INVALID"]),
        json!([{"op":"manager","peer":11,"flags":2,"title":"Keep this","bot":12,"url":"manage","paused":false,"reply":false},
               toggle,read,toggle,read,{"op":"toggle","peer":99}]),
        json!([
            true,
            [2, "Keep this", [12, "manage", true, false]],
            true,
            [2, "Keep this", [12, "manage", false, true]],
            true
        ]),
        json!([req(YES), req(NO)]),
    );
}

#[test]
fn removing_managing_bots_edits_both_recipient_modes_without_losing_other_fields() {
    let method = "account.disablePeerConnectedBot";
    let seed = json!({"op":"manager","peer":11,"flags":8,"title":"Keep this","bot":12,"paused":true,"reply":false});
    let recipients = |exclude: bool, ids: &[i64]| {
        json!({"op":"recipients","peer":1000,"bot":12,"categories":4,"include":ids,
        "omit":[14],"exclude":exclude,"rights":3,"device":"Fixture","date":123,"location":"Test"})
    };
    let remove = json!({"op":"remove","peer":11});
    let read = json!({"op":"settings","peer":11});
    let connected = json!({"op":"connected","peer":1000});
    let req = [words(&[0x5e437ed9]), peer(11)].concat();
    check(
        &[11, 12, 13, 14, 1000],
        method,
        json!([words(&[YES]), "BOT_INVALID"]),
        json!([
            seed,
            recipients(false, &[11, 13]),
            remove,
            read,
            connected,
            seed,
            recipients(true, &[13]),
            remove,
            read,
            connected
        ]),
        json!([
            true,
            [8, "Keep this", null],
            [12, 4, [13], [11, 14], false, 3, "Fixture", 123, "Test"],
            true,
            [8, "Keep this", null],
            [12, 4, [11, 13], [14], true, 3, "Fixture", 123, "Test"]
        ]),
        json!([req, req]),
    );
}

#[test]
fn affiliate_targets_merge_both_chat_shapes_and_persist_returned_users_and_groups() {
    let bots = "bots.getAdminedBots";
    let chats = "channels.getAdminedPublicChannels";
    let bot = [
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(11),
        long(9011),
        text("Affiliate Bot"),
        words(&[0]),
    ]
    .concat();
    let chat = [
        words(&[0x41cbf256, 1]),
        long(33),
        text("Affiliate Chat"),
        words(&[0x37c1011c, 7, 7200, 1]),
    ]
    .concat();
    let group = (1_i64 << 32) + 33;
    let full = [words(&[0x64ff9fd5]), vector(std::slice::from_ref(&chat))].concat();
    let slice = [words(&[0x9cd81144, 123]), vector(&[chat])].concat();
    let targets = json!({"op":"targets"});
    let result = run(
        &[1000],
        json!({(bots):[vector(&[bot]),"BOT_INVALID","BOT_INVALID"],(chats):[full,slice,"CHAT_ADMIN_REQUIRED"]}),
        json!([targets,targets,targets,{"op":"peer","peer":11},{"op":"peer","peer":group}]),
    );
    assert_eq!(
        result,
        json!({"trace":[[1000,11,group],[1000,group],[1000],["Affiliate Bot",null],[null,"Affiliate Chat"]],
                             "requests":{(bots):vec![words(&[0xb0711d83]);3],(chats):vec![words(&[0xf8b036af,0]);3]}})
    );
}

#[test]
fn connected_pages_use_last_resolved_link_and_deduplicate_by_url() {
    let first = connection(11, 1, "first");
    let second = connection(13, 0, "second");
    let unresolved = connection(99, 1, "unresolved");
    let page1 = connections(45, &[first.clone(), unresolved]);
    let page2 = connections(2, &[first, second]);
    let a = item(11, "first", Some(12));
    let b = item(13, "second", None);
    let read = json!({"op":"connectionState"});
    let more = json!({"op":"moreConnections"});
    let start = [words(&[0x5869a553, 0]), peer(12), words(&[100])].concat();
    let next = |link: &str| {
        [
            words(&[0x5869a553, 4]),
            peer(12),
            words(&[12345]),
            text(link),
            words(&[100]),
        ]
        .concat()
    };
    check(
        &[11, 12, 13],
        "payments.getConnectedStarRefBots",
        json!([page1, page2, connections(0, &[])]),
        json!([{"op":"connections","peer":12},read,more,read,more,read]),
        json!([[[a], 45, true], [[a, b], 2, true], [[a, b], 2, false]]),
        json!([start, next("first"), next("second")]),
    );
}

#[test]
fn suggested_pages_encode_sort_flags_forward_opaque_offsets_and_deduplicate_resolved_peers() {
    let offset = "opaque-next-🔑";
    let first = program(11, 190, 0, vec![]);
    let unknown = program(99, 500, 0, vec![]);
    let second = program(13, 225, 1, words(&[18]));
    let page1 = [
        words(&[0xb4d5d859, 1, 45]),
        vector(&[first.clone(), unknown]),
        vector(&[]),
        text(offset),
    ]
    .concat();
    let page2 = [
        words(&[0xb4d5d859, 0, 45]),
        vector(&[first, second]),
        vector(&[]),
    ]
    .concat();
    let empty = words(&[0xb4d5d859, 0, 0, VECTOR, 0, VECTOR, 0]);
    let a = json!([11, 190, null, null, null, null]);
    let b = json!([13, 225, 18, null, null, null]);
    let open = |sort: &str| json!({"op":"suggestions","peer":12,"sort":sort});
    let read = json!({"op":"suggestionState"});
    let req = |flags: u32, offset: &str| {
        [
            words(&[0x0d6b48f7, flags]),
            peer(12),
            text(offset),
            words(&[100]),
        ]
        .concat()
    };
    check(
        &[11, 12, 13],
        "payments.getSuggestedStarRefBots",
        json!([page1, page2, "PEER_ID_INVALID", empty]),
        json!([open("revenue"),read,{"op":"moreSuggestions"},read,open("date"),read,open("profitability"),read]),
        json!([
            [[a], 45, offset],
            [[a, b], 2, null],
            [[], 0, null],
            [[], 0, null]
        ]),
        json!([req(1, ""), req(1, offset), req(2, ""), req(0, "")]),
    );
}
