use serde_json::{json, Value};

type Bytes = Vec<u8>;

const USER: i64 = 301;
const BOT: i64 = 302;
const UNKNOWN: i64 = 999;
const MONO_ID: i64 = 402;
const MONO: i64 = (2 << 32) + MONO_ID;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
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

fn channel_peer(id: i64) -> Bytes {
    let raw = id - (2 << 32);
    join(&[words(&[0x27bcbbfc]), long(raw), long(raw + 2000)])
}

fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn api_user(id: i64, bot: bool) -> Bytes {
    let flags = 3 | if bot { 1 << 14 } else { 0 };
    join(&[
        words(&[0xb1b8cc83, flags, 0]),
        long(id),
        long(id + 1000),
        text("User"),
        if bot { words(&[1]) } else { Vec::new() },
    ])
}

fn updates() -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0, 0]),
    ])
}

fn web_view(flags: u32, query: Option<i64>, url: &str) -> Bytes {
    join(&[
        words(&[0x4d22ff98, flags]),
        query.map(long).unwrap_or_default(),
        text(url),
    ])
}

fn data_json(value: &str) -> Bytes {
    join(&[words(&[0x7d748d04]), text(value)])
}

fn theme() -> Bytes {
    data_json(r##"{"bg_color":"#fff"}"##)
}

fn platform() -> Bytes {
    text(if super::reference_platform() == "macos" {
        "macos"
    } else {
        "ios"
    })
}

fn boolean(value: bool) -> Bytes {
    words(&[if value { BOOL_TRUE } else { BOOL_FALSE }])
}

fn peer(id: i64, kind: &str) -> Value {
    json!(["peer", id, kind])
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

fn pending() -> Value {
    json!({"values":[],"end":"pending"})
}

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
    random: Vec<(&'static str, usize, usize)>,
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

fn run(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|case| {
            json!({"replies":case.replies,"steps":case.steps,
                "methods":case.payloads.as_object().unwrap().keys().collect::<Vec<_>>()})
        })
        .collect();
    let actual = crate::common::batch("linked-msgfacade_bots", &inputs);
    for (index, (mut actual, case)) in actual.into_iter().zip(cases).enumerate() {
        for (method, request, offset) in &case.random {
            let bytes = actual["payloads"][*method][*request]
                .as_array_mut()
                .unwrap();
            for byte in &mut bytes[*offset..*offset + 8] {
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

fn menu_icon(name: &str) -> Bytes {
    join(&[
        words(&[0xb2a7386b, 0]),
        text(name),
        words(&[0x8fd4c4d8, 0]),
        long(9),
        long(8),
        text(""),
        words(&[1]),
        text("image/png"),
        long(10),
        words(&[2]),
        vector(&[]),
    ])
}

fn attach_bot(flags: u32, id: i64, name: &str, types: Option<&[u32]>, icons: &[Bytes]) -> Bytes {
    join(&[
        words(&[0xd90d8dfe, flags]),
        long(id),
        text(name),
        types
            .map(|x| vector(&x.iter().map(|y| words(&[*y])).collect::<Vec<_>>()))
            .unwrap_or_default(),
        vector(icons),
    ])
}

#[test]
fn web_view_requests_encode_reply_thread_and_theme() {
    let request = |flags: u32, peer: Bytes, tail: Vec<Bytes>| {
        join(&[
            words(&[0x269dc2c1, flags]),
            peer,
            input_user(BOT),
            join(&tail),
        ])
    };
    let thread_reply = join(&[words(&[0x75c1ad70, 1, 5, 7])]);
    let monoforum_reply = join(&[words(&[0x75c1ad70, 32, 5]), user_peer(USER)]);
    run(vec![case(
        json!({"messages.requestWebView":[
            web_view(15, Some(66), "w"), web_view(0, None, "v"), web_view(2, None, "m"), "OTHER"]}),
        vec![
            peer(USER, "user"),
            peer(BOT, "bot"),
            peer(MONO, "monoforum"),
            json!(["webView", USER, BOT, "u", "p", "#fff", true, 5, 7]),
            json!(["webView", USER, BOT, null, null, null, false, null, null]),
            json!(["webView", MONO, BOT, null, null, null, false, 5, USER]),
            json!(["webView", MONO, BOT, null, null, null, false, null, USER]),
            json!(["webView", USER, UNKNOWN, null, null, null, false, null, null]),
            json!(["webView", UNKNOWN, BOT, null, null, null, false, null, null]),
        ],
        vec![
            value(json!([7, 66, "w", true])),
            value(json!([0, null, "v", false])),
            value(json!([1, null, "m", false])),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ],
        json!({"messages.requestWebView":[
            request(31, user_peer(USER), vec![text("u"), text("p"), theme(), platform(), thread_reply]),
            request(0, user_peer(USER), vec![platform()]),
            request(1, channel_peer(MONO), vec![platform(), monoforum_reply]),
            request(0, channel_peer(MONO), vec![platform()])]}),
    )]);
}

#[test]
fn simple_main_join_and_app_web_views_encode_their_sources() {
    let simple = |flags: u32, tail: Vec<Bytes>| {
        join(&[words(&[0x413a3e73, flags]), input_user(BOT), join(&tail)])
    };
    let main = |flags: u32, tail: Vec<Bytes>| {
        join(&[
            words(&[0xc9e01e7b, flags]),
            user_peer(USER),
            input_user(BOT),
            join(&tail),
        ])
    };
    let joining =
        |flags: u32, tail: Vec<Bytes>| join(&[words(&[0xba9ee679, flags]), long(12), join(&tail)]);
    let app = |flags: u32, tail: Vec<Bytes>| {
        join(&[words(&[0x53618bce, flags]), user_peer(USER), join(&tail)])
    };
    let by_id = join(&[words(&[0xa920bd7a]), long(3), long(4)]);
    let by_name = join(&[words(&[0x908c0407]), input_user(BOT), text("app")]);
    run(vec![case(
        json!({
            "messages.requestSimpleWebView":[web_view(3, Some(1), "s"), "OTHER", web_view(8, None, "g")],
            "messages.requestMainWebView":[web_view(4, None, "main"), "OTHER"],
            "messages.requestChatJoinWebView":[web_view(15, Some(2), "j"), "OTHER"],
            "messages.requestAppWebView":[web_view(6, None, "app"), "OTHER"]
        }),
        vec![
            peer(USER, "user"),
            peer(BOT, "bot"),
            json!(["simpleWebView", BOT, "u", ["start"], "#fff"]),
            json!(["simpleWebView", BOT, null, "settings", null]),
            json!(["simpleWebView", BOT, null, "generic", null]),
            json!(["simpleWebView", UNKNOWN, null, "generic", null]),
            json!(["mainWebView", USER, BOT, ["go"], "#fff", true, true]),
            json!(["mainWebView", USER, BOT, "settings", null, false, false]),
            json!(["mainWebView", USER, UNKNOWN, "generic", null, false, false]),
            json!(["mainWebView", UNKNOWN, BOT, "generic", null, false, false]),
            json!(["joinWebView", 12, "#fff"]),
            json!(["joinWebView", 12, null]),
            json!([
                "appWebView",
                USER,
                ["id", 3, 4],
                "sp",
                "#fff",
                true,
                true,
                true
            ]),
            json!([
                "appWebView",
                USER,
                ["short", BOT, "app"],
                null,
                null,
                false,
                false,
                false
            ]),
            json!([
                "appWebView",
                USER,
                ["short", UNKNOWN, "app"],
                null,
                null,
                false,
                false,
                false
            ]),
            json!([
                "appWebView",
                UNKNOWN,
                ["id", 3, 4],
                null,
                null,
                false,
                false,
                false
            ]),
        ],
        vec![
            value(json!([1, 1, "s", false])),
            failed("generic"),
            value(json!([4, null, "g", false])),
            failed("generic"),
            value(json!([2, null, "main", false])),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            value(json!([7, 2, "j", false])),
            failed("generic"),
            value(json!([3, null, "app", false])),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ],
        json!({
            "messages.requestSimpleWebView":[
                simple(11, vec![text("u"), theme(), platform()]),
                simple(4, vec![platform()]),
                simple(0, vec![platform()])],
            "messages.requestMainWebView":[
                main(387, vec![text("go"), theme(), platform()]),
                main(4, vec![platform()])],
            "messages.requestChatJoinWebView":[
                joining(1, vec![theme(), platform()]),
                joining(0, vec![platform()])],
            "messages.requestAppWebView":[
                app(391, vec![by_id, text("sp"), theme(), platform()]),
                app(0, vec![by_name, platform()])]
        }),
    )]);
}

#[test]
fn bot_data_permissions_and_custom_methods_report_server_answers() {
    let data = join(&[
        words(&[0xdc0242c8]),
        input_user(BOT),
        long(0),
        text("b"),
        text("d"),
    ]);
    let can = join(&[words(&[0x1359f4e6]), input_user(BOT)]);
    let allow = join(&[words(&[0xf132e3ef]), input_user(BOT)]);
    let invoke = join(&[
        words(&[0x087fc5e7]),
        input_user(BOT),
        text("m"),
        data_json("{}"),
    ]);
    let mut single = case(
        json!({
            "messages.sendWebViewData":[updates(), "OTHER"],
            "bots.canSendMessage":[boolean(true), boolean(false), "OTHER"],
            "bots.allowSendMessage":[updates(), "OTHER"],
            "bots.invokeWebViewCustomMethod":[data_json("{\"a\":1}"), "OTHER"]
        }),
        vec![
            peer(BOT, "bot"),
            json!(["webViewData", BOT, "b", "d"]),
            json!(["webViewData", BOT, "b", "d"]),
            json!(["webViewData", UNKNOWN, "b", "d"]),
            json!(["canSend", BOT]),
            json!(["canSend", BOT]),
            json!(["canSend", BOT]),
            json!(["canSend", UNKNOWN]),
            json!(["allowSend", BOT, 5]),
            json!(["allowSend", BOT, 5]),
            json!(["allowSend", UNKNOWN, 1]),
            json!(["customMethod", BOT, "m", "{}"]),
            json!(["customMethod", BOT, "m", "{}"]),
            json!(["customMethod", UNKNOWN, "m", "{}"]),
        ],
        vec![
            done(),
            failed("generic"),
            failed("generic"),
            value(json!(true)),
            value(json!(false)),
            value(json!(false)),
            value(json!(false)),
            done(),
            done(),
            pending(),
            value(json!("{\"a\":1}")),
            failed("generic"),
            failed("generic"),
        ],
        json!({
            "messages.sendWebViewData":[data, data],
            "bots.canSendMessage":[can, can, can],
            "bots.allowSendMessage":[allow, allow],
            "bots.invokeWebViewCustomMethod":[invoke, invoke]
        }),
    );
    single.random = vec![
        ("messages.sendWebViewData", 0, 24),
        ("messages.sendWebViewData", 1, 24),
    ];
    run(vec![single]);
}

#[test]
fn attach_menu_bots_are_cached_toggled_and_refreshed() {
    let list = join(&[
        words(&[0x3c4301c0]),
        long(11),
        vector(&[
            attach_bot(
                63,
                BOT,
                "full",
                Some(&[0x7d6be90e, 0xc32bfa1a, 0xf146d31f, 0x0509113f, 0x7bfbdefc]),
                &[menu_icon("default_static"), menu_icon("unknown")],
            ),
            attach_bot(0, 303, "plain", None, &[menu_icon("unknown")]),
        ]),
        vector(&[api_user(BOT, true)]),
    ]);
    let answer = |bot: Bytes, users: &[Bytes]| join(&[words(&[0x93bf667f]), bot, vector(users)]);
    let toggle = |flags: u32, enabled: bool| {
        join(&[
            words(&[0x69f59d69, flags]),
            input_user(BOT),
            boolean(enabled),
        ])
    };
    let refresh = join(&[words(&[0x16fcc2cb]), long(0)]);
    let fetch = join(&[words(&[0x77216192]), input_user(BOT)]);
    let cached = json!([BOT, "cached", 0, 1, 17]);
    let refreshed = json!([BOT, "full", 1, 31, 63]);
    run(vec![
        case(
            json!({}),
            vec![
                peer(BOT, "bot"),
                json!(["attachBots"]),
                json!(["attachUpdates"]),
                json!(["acceptDisclaimer", BOT]),
                json!(["attachBots"]),
                json!([
                    "cacheBots",
                    [[BOT, "cached", 1, 17], [USER, "nobody", 4, 2]]
                ]),
                json!(["attachBots"]),
                json!(["attachUpdates"]),
                json!(["attachBot", BOT, true]),
                json!(["acceptDisclaimer", USER]),
                json!(["attachBots"]),
                json!(["acceptDisclaimer", BOT]),
                json!(["attachBots"]),
                json!(["acceptDisclaimer", UNKNOWN]),
                json!(["addBot", UNKNOWN, true]),
                json!(["removeBot", UNKNOWN]),
                json!(["attachBot", UNKNOWN, false]),
            ],
            vec![
                json!([]),
                json!([]),
                done(),
                json!([]),
                json!([cached]),
                json!([cached]),
                value(cached.clone()),
                done(),
                json!([cached]),
                done(),
                json!([[BOT, "cached", 0, 1, 1]]),
                done(),
                done(),
                done(),
                done(),
            ],
            json!({"messages.toggleBotInAttachMenu":[],"messages.getAttachMenuBot":[]}),
        ),
        case(
            json!({
                "messages.toggleBotInAttachMenu":[boolean(true), boolean(false), "OTHER"],
                "messages.getAttachMenuBots":[list]
            }),
            vec![
                peer(BOT, "bot"),
                json!(["addBot", BOT, true]),
                json!(["attachBots"]),
                json!(["addBot", BOT, false]),
                json!(["addBot", BOT, false]),
            ],
            vec![
                value(json!(true)),
                json!([refreshed]),
                failed("generic"),
                failed("generic"),
            ],
            json!({
                "messages.toggleBotInAttachMenu":[toggle(1, true), toggle(0, true), toggle(0, true)],
                "messages.getAttachMenuBots":[refresh]
            }),
        ),
        case(
            json!({"messages.toggleBotInAttachMenu":[boolean(true), "OTHER"]}),
            vec![
                peer(BOT, "bot"),
                json!(["cacheBots", [[BOT, "cached", 1, 17]]]),
                json!(["removeBot", BOT]),
                json!(["awaitRequest", "messages.getAttachMenuBots", 1]),
                json!(["attachBots"]),
                json!(["cacheBots", [[BOT, "cached", 1, 17]]]),
                json!(["removeBot", BOT]),
                json!(["awaitRequest", "messages.getAttachMenuBots", 2]),
            ],
            vec![value(json!(true)), json!([]), value(json!(false))],
            json!({
                "messages.toggleBotInAttachMenu":[toggle(0, false), toggle(0, false)],
                "messages.getAttachMenuBots":[refresh, refresh]
            }),
        ),
        case(
            json!({"messages.getAttachMenuBots":[list]}),
            vec![json!(["refreshBots"]), json!(["awaitBots", 1])],
            vec![json!([refreshed])],
            json!({"messages.getAttachMenuBots":[refresh]}),
        ),
        case(
            json!({"messages.getAttachMenuBot":[
                answer(attach_bot(63, BOT, "full", Some(&[0x7d6be90e, 0x7bfbdefc]), &[menu_icon("default_static")]), &[api_user(BOT, true)]),
                answer(attach_bot(0, BOT, "bare", None, &[]), &[api_user(BOT, true)]),
                answer(attach_bot(0, BOT, "bare", None, &[]), &[]),
                "OTHER"]}),
            vec![
                peer(BOT, "bot"),
                json!(["attachBot", BOT, false]),
                json!(["attachBot", BOT, true]),
                json!(["attachBot", BOT, false]),
                json!(["attachBot", BOT, false]),
                json!(["attachBots"]),
            ],
            vec![
                value(json!([BOT, "full", 1, 17, 31])),
                value(json!([BOT, "bare", 0, 0, 0])),
                failed("generic"),
                failed("generic"),
                json!([]),
            ],
            json!({"messages.getAttachMenuBot":[fetch, fetch, fetch, fetch]}),
        ),
    ]);
}

#[test]
fn bot_apps_are_resolved_by_short_name() {
    let app = |outer: u32, inner: u32| {
        join(&[
            words(&[0xeb50adf5, outer, 0x95fcd1d6, inner]),
            long(3),
            long(4),
            text("short"),
            text("Title"),
            text("About"),
            words(&[0x2331b22d]),
            long(0),
            long(5),
        ])
    };
    let request = join(&[
        words(&[0x34fdc5c3, 0x908c0407]),
        input_user(BOT),
        text("app"),
        long(0),
    ]);
    run(vec![case(
        json!({"messages.getBotApp":[
            app(7, 0), app(0, 0), words(&[0xeb50adf5, 0, 0x5da674b7]), "OTHER"]}),
        vec![
            peer(BOT, "bot"),
            json!(["botApp", BOT, "app"]),
            json!(["botApp", BOT, "app"]),
            json!(["botApp", BOT, "app"]),
            json!(["botApp", BOT, "app"]),
            json!(["botApp", UNKNOWN, "app"]),
        ],
        vec![
            value(json!([3, 4, "short", "Title", "About", false, false, 7, 5])),
            value(json!([3, 4, "short", "Title", "About", false, false, 0, 5])),
            done(),
            failed("generic"),
            failed("generic"),
        ],
        json!({"messages.getBotApp":[request, request, request, request]}),
    )]);
}
