use crate::common::batch;
use serde_json::{json, Value};
use std::time::{SystemTime, UNIX_EPOCH};

const CALLBACK: &str = "messages.getBotCallbackAnswer";
const EPHEMERAL: &str = "ephemeral.getCallbackAnswer";
const PASSWORD: &str = "account.getPassword";
const REQUEST_AUTH: &str = "messages.requestUrlAuth";
const ACCEPT_AUTH: &str = "messages.acceptUrlAuth";
const MATCH_CODE: &str = "messages.checkUrlAuthMatchCode";
const DECLINE_AUTH: &str = "messages.declineUrlAuth";
const SEND_AS: &str = "channels.getSendAs";
const SAVE_SEND_AS: &str = "messages.saveDefaultSendAs";
const USER: i64 = 11;
const LOCAL: i64 = 12;
const SELF: i64 = 1_000;
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const CLOUD: i32 = 0;
const EPHEMERAL_LOCAL: i32 = 7;
const EPHEMERAL_ANCHORED: i32 = 8;
const URL: &str = "https://example.test/login";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch("linked-message_actions", &inputs))
    {
        assert_eq!(&actual, expected, "{name}");
    }
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

fn check_cache(input: Value, expected: Value, fresh_cache_reads: &[usize]) {
    super::require_linked_backend();
    let before = now();
    let mut actual = batch("linked-message_actions", &[input]).pop().unwrap();
    let after = now();
    for &index in fresh_cache_reads {
        let timestamp = actual["trace"][index]
            .as_object_mut()
            .unwrap()
            .remove("timestamp")
            .unwrap()
            .as_i64()
            .unwrap();
        assert!(
            (before..=after).contains(&timestamp),
            "cache read {index}: {timestamp} outside {before}..={after}"
        );
    }
    assert_eq!(actual, expected);
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire<const N: usize>(parts: [Vec<u8>; N]) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut out = words(&[0x1cb5c415, records.len() as u32]);
    out.extend(records.iter().flatten().copied());
    out
}

fn bytes(value: &[u8]) -> Vec<u8> {
    let length = u32::try_from(value.len()).unwrap();
    assert!(length < 1 << 24);
    let length_bytes = length.to_le_bytes();
    let mut out = if length < 254 {
        vec![length_bytes[0]]
    } else {
        vec![254, length_bytes[0], length_bytes[1], length_bytes[2]]
    };
    out.extend(value);
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn text(value: &str) -> Vec<u8> {
    bytes(value.as_bytes())
}

fn user_input() -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(USER), long(1011)])
}

fn channel_input(id: i64, hash: i64) -> Vec<u8> {
    wire([words(&[0x27bcbbfc]), long(id), long(hash)])
}

fn message(peer: i64, id: i32, namespace: i32) -> Value {
    json!({"peer": peer, "id": id, "namespace": namespace})
}

fn callback_action(
    op: &str,
    peer: i64,
    id: i32,
    namespace: i32,
    game: bool,
    changes: Value,
) -> Value {
    overlay(
        json!({"op": op, "message": message(peer, id, namespace), "game": game}),
        changes,
    )
}

fn callback_answer(message: Option<&str>, url: Option<&str>, alert: bool) -> Vec<u8> {
    let flags =
        u32::from(message.is_some()) | (u32::from(alert) << 1) | (u32::from(url.is_some()) << 2);
    wire([
        words(&[0x36585ea4, flags]),
        message.map_or_else(Vec::new, text),
        url.map_or_else(Vec::new, text),
        words(&[15]),
    ])
}

fn callback_request(constructor: u32, flags: u32, id: u32, payload: Option<&[u8]>) -> Vec<u8> {
    wire([
        words(&[constructor, flags]),
        user_input(),
        words(&[id]),
        payload.map_or_else(Vec::new, bytes),
    ])
}

fn overlay(mut base: Value, changes: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(changes.as_object().unwrap().clone());
    base
}

fn user(id: i64, access_hash: Option<i64>, name: &str) -> Value {
    json!({"id": id, "accessHash": access_hash, "name": name})
}

fn request(changes: Value) -> Value {
    overlay(
        json!({
            "users": [user(USER, Some(1011), "Fixture 11"), user(LOCAL, None, "Local Peer")],
            "channels": [], "channelData": [], "userData": [], "sendAsCaches": [],
            "replies": {}, "methods": [], "actions": []
        }),
        changes,
    )
}

#[test]
fn callbacks_encode_game_data_and_both_binary_length_forms() {
    let data = [0, 128, 255];
    let long_data: Vec<_> = (0..254).map(|i| i as u8).collect();
    check(&[(
        "regular callbacks with independent flags",
        request(json!({
            "methods": [CALLBACK, PASSWORD], "replies": {(CALLBACK): [
                callback_answer(Some("Alert 📌"), Some("https://example.test/ignored"), true),
                callback_answer(Some("Toast"), Some("https://example.test/ignored"), false),
                callback_answer(None, Some("https://example.test/game"), false),
                callback_answer(None, None, false), callback_answer(Some("Long payload"), None, false)
            ]},
            "actions": [
                callback_action("callback", USER, 71, CLOUD, true, json!({"data": data})),
                callback_action("callback", USER, 72, CLOUD, false, json!({"password": "", "data": []})),
                callback_action("callback", USER, 73, CLOUD, true, json!({})),
                callback_action("callback", USER, 74, CLOUD, false, json!({})),
                callback_action("callback", LOCAL, 75, CLOUD, false, json!({})),
                callback_action("callback", USER, 76, CLOUD, false, json!({"data": long_data}))
            ]
        })),
        json!({
            "trace": ["alert/Alert 📌", "toast/Toast", "url/https://example.test/game", "none", "none", "toast/Long payload"],
            "payloads": {
                (CALLBACK): [
                    callback_request(0x9342ca07, 3, 71, Some(&data)), callback_request(0x9342ca07, 1, 72, Some(&[])),
                    callback_request(0x9342ca07, 2, 73, None), callback_request(0x9342ca07, 0, 74, None),
                    callback_request(0x9342ca07, 1, 76, Some(&long_data))
                ],
                (PASSWORD): []
            }
        }),
    )]);
}

#[test]
fn regular_callbacks_map_rpc_errors_and_validate_freshness_suffixes() {
    let errors = [
        ("FLOOD_WAIT_15", "limit"),
        ("PASSWORD_HASH_INVALID", "invalid-password"),
        ("PASSWORD_MISSING", "missing"),
        ("PASSWORD_TOO_FRESH_2147483647", "password-fresh/2147483647"),
        ("PASSWORD_TOO_FRESH_2147483648", "generic"),
        ("SESSION_TOO_FRESH_0", "session-fresh/0"),
        ("SESSION_TOO_FRESH_bad", "generic"),
        ("USER_PRIVACY_RESTRICTED", "restricted"),
        ("USER_BLOCKED", "blocked"),
        ("MESSAGE_ID_INVALID", "generic"),
    ];
    let baseline = callback_action("callback", USER, 71, CLOUD, false, json!({}));
    check(&[(
        "error classification and Int32 parsing",
        request(json!({
            "methods": [CALLBACK], "replies": {(CALLBACK): errors.map(|(error, _)| error)},
            "actions": vec![baseline; errors.len()]
        })),
        json!({
            "trace": errors.map(|(_, outcome)| outcome),
            "payloads": {(CALLBACK): vec![callback_request(0x9342ca07, 0, 71, None); errors.len()]}
        }),
    )]);
}

#[test]
fn password_check_classifies_errors_and_rejects_ephemeral_messages_before_rpc() {
    let errors = [
        ("PASSWORD_HASH_INVALID", "request-password"),
        ("PASSWORD_MISSING", "missing"),
        ("PASSWORD_TOO_FRESH_45", "password-fresh/45"),
        ("PASSWORD_TOO_FRESH_bad", "generic"),
        ("SESSION_TOO_FRESH_90", "session-fresh/90"),
        ("SESSION_TOO_FRESH_2147483648", "generic"),
        ("USER_PRIVACY_RESTRICTED", "restricted"),
        ("USER_BLOCKED", "blocked"),
        ("FLOOD_WAIT_15", "generic"),
    ];
    let data = [9, 0, 255];
    let mut actions = vec![callback_action(
        "passwordCheck",
        USER,
        71,
        CLOUD,
        true,
        json!({"data": data}),
    )];
    actions.extend(vec![
        callback_action(
            "passwordCheck",
            USER,
            71,
            CLOUD,
            false,
            json!({})
        );
        errors.len()
    ]);
    actions.extend([
        callback_action("passwordCheck", LOCAL, 71, CLOUD, false, json!({})),
        callback_action("passwordCheck", USER, 71, EPHEMERAL_LOCAL, false, json!({})),
        callback_action(
            "passwordCheck",
            USER,
            71,
            EPHEMERAL_ANCHORED,
            false,
            json!({}),
        ),
    ]);
    let mut replies = vec![json!(callback_answer(Some("Ignored"), None, false))];
    replies.extend(errors.map(|(error, _)| json!(error)));
    let mut trace = vec!["complete"];
    trace.extend(errors.map(|(_, outcome)| outcome));
    trace.extend(["generic", "generic", "generic"]);
    let mut payloads = vec![callback_request(0x9342ca07, 3, 71, Some(&data))];
    payloads.extend(vec![
        callback_request(0x9342ca07, 0, 71, None);
        errors.len()
    ]);
    check(&[(
        "password precheck",
        request(
            json!({"methods": [CALLBACK, EPHEMERAL, PASSWORD], "replies": {(CALLBACK): replies}, "actions": actions}),
        ),
        json!({"trace": trace, "payloads": {(CALLBACK): payloads, (EPHEMERAL): [], (PASSWORD): []}}),
    )]);
}

#[test]
fn nonempty_password_checks_auth_state_before_sending_the_callback() {
    let no_challenge = wire([words(&[0x957b50fb, 0, 0xd45ab096, 0x004a8537]), bytes(&[])]);
    let action = callback_action(
        "callback",
        USER,
        71,
        CLOUD,
        false,
        json!({"password": "fixture"}),
    );
    check(&[(
        "missing challenge and auth-data errors stop the callback",
        request(json!({
            "methods": [PASSWORD, CALLBACK],
            "replies": {(PASSWORD): [no_challenge, "FLOOD_WAIT_4", "PASSWORD_SETTINGS_UNAVAILABLE"]},
            "actions": [action, action, action]
        })),
        json!({"trace": ["missing", "limit", "generic"], "payloads": {(PASSWORD): vec![words(&[0x548a30f5]); 3], (CALLBACK): []}}),
    )]);
}

#[test]
fn ephemeral_callbacks_use_their_own_constructor_and_reject_game_or_password() {
    let data = [7, 0, 2, 255];
    let baseline = callback_action("callback", USER, 71, EPHEMERAL_ANCHORED, false, json!({}));
    let request_payload = callback_request(0x3fa464c8, 0, 71, None);
    check(&[(
        "local and anchored messages use the ephemeral endpoint",
        request(json!({
            "methods": [EPHEMERAL, CALLBACK, PASSWORD],
            "replies": {(EPHEMERAL): [
                callback_answer(Some("Alert"), None, true), callback_answer(Some("Toast"), None, false),
                callback_answer(None, Some("https://example.test/message"), false), callback_answer(None, None, false),
                "FLOOD_WAIT_1", "MESSAGE_ID_INVALID"
            ]},
            "actions": [
                callback_action("callback", USER, 71, EPHEMERAL_ANCHORED, false, json!({"data": data})),
                callback_action("callback", USER, 72, EPHEMERAL_LOCAL, false, json!({})),
                baseline, baseline, baseline, baseline,
                callback_action("callback", LOCAL, 71, EPHEMERAL_ANCHORED, false, json!({})),
                callback_action("callback", USER, 71, EPHEMERAL_ANCHORED, true, json!({})),
                callback_action("callback", USER, 71, EPHEMERAL_ANCHORED, false, json!({"password": ""}))
            ]
        })),
        json!({
            "trace": ["alert/Alert", "toast/Toast", "url/https://example.test/message", "none", "limit", "generic", "none", "generic", "generic"],
            "payloads": {
                (EPHEMERAL): [
                    callback_request(0x3fa464c8, 2, 71, Some(&data)), callback_request(0x3fa464c8, 0, 72, None),
                    request_payload, request_payload, request_payload, request_payload
                ],
                (CALLBACK): [], (PASSWORD): []
            }
        }),
    )]);
}

fn url_subject(origin: Option<&str>) -> Value {
    json!({"kind": "url", "url": URL, "origin": origin})
}

fn message_subject(peer: i64, id: i32, button: i32) -> Value {
    json!({"kind": "message", "message": message(peer, id, CLOUD), "button": button})
}

fn accepted(url: Option<&str>) -> Vec<u8> {
    wire([
        words(&[0x623a8fa0, u32::from(url.is_some())]),
        url.map_or_else(Vec::new, text),
    ])
}

fn default_auth() -> Vec<u8> {
    words(&[0xa9d6db1f])
}

#[test]
fn url_auth_request_preserves_optional_metadata_match_codes_and_wide_user_hint() {
    let origin = "https://example.test/webview";
    let bot = wire([
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(31),
        long(1031),
        text("Login Bot"),
        words(&[0]),
    ]);
    let complete = wire([
        words(&[0xbdca6167, 0xff]),
        bot.clone(),
        text("example.test"),
        text("Browser"),
        text("Platform"),
        text("192.0.2.44"),
        text("Region"),
        vector(&[text("042"), text("117")]),
        long(9_007_199_254_740_993),
        text("Verified App"),
    ]);
    let minimal = wire([words(&[0xbdca6167, 0]), bot, text("minimal.example.test")]);
    let direct = wire([words(&[0x894cc99c, 4]), text(URL)]);
    check(&[(
        "full and minimal request replies, acceptance and defaults",
        request(json!({
            "methods": [REQUEST_AUTH],
            "replies": {(REQUEST_AUTH): [complete, minimal, accepted(Some(URL)), default_auth(), "URL_INVALID"]},
            "actions": [
                {"op": "requestAuth", "subject": url_subject(Some(origin))},
                {"op": "requestAuth", "subject": message_subject(USER, 71, 17)},
                {"op": "requestAuth", "subject": url_subject(None)},
                {"op": "requestAuth", "subject": url_subject(None)},
                {"op": "requestAuth", "subject": url_subject(None)},
                {"op": "requestAuth", "subject": message_subject(LOCAL, 71, 17)}
            ]
        })),
        json!({
            "trace": [
                {"kind": "request", "domain": "example.test", "bot": 31, "botName": "Login Bot", "flags": 7,
                 "client": {"browser": "Browser", "platform": "Platform", "ip": "192.0.2.44", "region": "Region",
                            "isApp": true, "appName": "Verified App"},
                 "codes": ["042", "117"], "hint": {"namespace": 0, "id": "9007199254740993"}},
                {"kind": "request", "domain": "minimal.example.test", "bot": 31, "botName": "Login Bot",
                 "flags": 0, "client": null, "codes": null, "hint": null},
                {"kind": "accepted", "url": URL}, {"kind": "default"}, {"kind": "default"}, {"kind": "default"}
            ],
            "payloads": {(REQUEST_AUTH): [
                wire([words(&[0x894cc99c, 12]), text(URL), text(origin)]),
                wire([words(&[0x894cc99c, 2]), user_input(), words(&[71, 17])]),
                direct, direct, direct
            ]}
        }),
    )]);
}

#[test]
fn url_auth_acceptance_uses_subject_specific_consent_bits() {
    check(&[(
        "direct URLs carry write/phone flags, message buttons carry only the match code",
        request(json!({
            "methods": [ACCEPT_AUTH],
            "replies": {(ACCEPT_AUTH): [accepted(Some(URL)), accepted(None), default_auth(), "URL_AUTH_EXPIRED"]},
            "actions": [
                {"op": "acceptAuth", "subject": url_subject(Some("https://example.test/source")), "write": true, "phone": true, "code": "042"},
                {"op": "acceptAuth", "subject": message_subject(USER, 71, 17), "write": true, "phone": true, "code": "117"},
                {"op": "acceptAuth", "subject": message_subject(USER, 72, 18), "write": true, "phone": true},
                {"op": "acceptAuth", "subject": url_subject(None), "write": false, "phone": false},
                {"op": "acceptAuth", "subject": message_subject(LOCAL, 71, 17), "write": false, "phone": false}
            ]
        })),
        json!({
            "trace": [
                {"kind": "accepted", "url": URL}, {"kind": "accepted", "url": null}, {"kind": "default"},
                {"kind": "error", "error": "generic"}, {"kind": "default"}
            ],
            "payloads": {(ACCEPT_AUTH): [
                wire([words(&[0x18dd4e92, 29]), text(URL), text("042")]),
                wire([words(&[0x18dd4e92, 18]), user_input(), words(&[71, 17]), text("117")]),
                wire([words(&[0x18dd4e92, 2]), user_input(), words(&[72, 18])]),
                wire([words(&[0x18dd4e92, 4]), text(URL)])
            ]}
        }),
    )]);
}

#[test]
fn match_code_and_decline_requests_have_exact_payloads_and_swallow_errors() {
    let codes = ["042", "117", "bad"];
    let mut actions: Vec<_> = codes
        .map(|code| json!({"op": "matchCode", "url": URL, "code": code}))
        .into();
    actions.extend(vec![json!({"op": "declineAuth", "url": URL}); 2]);
    check(&[(
        "URL auth match-code and decline",
        request(json!({
            "users": [], "methods": [MATCH_CODE, DECLINE_AUTH],
            "replies": {(MATCH_CODE): [words(&[TRUE]), words(&[FALSE]), "CODE_INVALID"],
                        (DECLINE_AUTH): [words(&[TRUE]), "URL_INVALID"]},
            "actions": actions
        })),
        json!({
            "trace": [true, false, false, true, true],
            "payloads": {
                (MATCH_CODE): codes.map(|code| wire([words(&[0xc9a47b0b]), text(URL), text(code)])),
                (DECLINE_AUTH): vec![wire([words(&[0x35436bbc]), text(URL)]); 2]
            }
        }),
    )]);
}

fn channel(id: i64, is_group: bool, flags: i32, admin: Option<i32>, hash: Option<i64>) -> Value {
    json!({
        "id": CHANNEL + id, "accessHash": hash, "title": "Fixture channel", "isGroup": is_group,
        "flags": flags, "adminRights": admin, "creationDate": 100, "version": 1
    })
}

fn wire_channel(id: i64, title: &str, subscribers: Option<u32>) -> Vec<u8> {
    let with_count = subscribers.map_or(0, |_| 1 << 17);
    wire([
        words(&[0x7ad15240, 0x2020 | with_count, 0]),
        long(id),
        long(-42),
        text(title),
        words(&[0x37c1011c, 7200]),
        subscribers.map_or_else(Vec::new, |count| words(&[count])),
    ])
}

fn wire_group(id: i64, title: &str, subscribers: u32) -> Vec<u8> {
    wire([
        words(&[0x41cbf256, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, subscribers, 7200, 1]),
    ])
}

fn send_as_wire_peer(constructor: u32, id: i64, premium: bool) -> Vec<u8> {
    wire([
        words(&[0xb81c7034, u32::from(premium), constructor]),
        long(id),
    ])
}

fn send_as_reply(chats: &[Vec<u8>], peers: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0xf496b0c6]),
        vector(peers),
        vector(chats),
        vector(&[]),
    ])
}

fn send_as_peer(peer: i64, subscribers: Option<i32>, premium: bool) -> Value {
    json!({"peer": peer, "subscribers": subscribers, "premium": premium})
}

fn send_as_action(op: &str, peer: i64, live: bool) -> Value {
    json!({"op": op, "peer": peer, "live": live})
}

fn get_send_as_channel(id: i64) -> Vec<u8> {
    wire([words(&[0xe785a43f, 0]), channel_input(id, -42)])
}

#[test]
fn send_as_requires_an_eligible_channel_and_keeps_remote_chat_order() {
    let response = send_as_reply(
        &[
            wire_channel(31, "Broadcast", Some(1234)),
            wire_group(32, "Group", 37),
            wire_channel(33, "No count", None),
        ],
        &[
            send_as_wire_peer(0x36c6019a, 32, false),
            send_as_wire_peer(0xa2a5371e, 31, true),
            send_as_wire_peer(0xa2a5371e, 99, true),
        ],
    );
    let list = json!([
        send_as_peer(CHANNEL + 31, Some(1234), true),
        send_as_peer(GROUP + 32, Some(37), false),
        send_as_peer(CHANNEL + 33, None, false)
    ]);
    let mut actions: Vec<_> = [
        CHANNEL + 21,
        CHANNEL + 22,
        CHANNEL + 23,
        CHANNEL + 24,
        CHANNEL + 25,
        CHANNEL + 99,
        USER,
        LOCAL,
        CHANNEL + 21,
    ]
    .map(|peer| send_as_action("sendAs", peer, false))
    .into();
    actions.push(json!({"op": "chatTitles", "peers": [CHANNEL + 31, GROUP + 32, CHANNEL + 33, CHANNEL + 99]}));
    check(&[(
        "eligibility, chat ordering and stored peers",
        request(json!({
            "channels": [
                channel(21, true, 0, None, Some(-42)), channel(22, false, 2, None, Some(-42)),
                channel(23, false, 0, Some(1), Some(-42)), channel(24, false, 0, None, Some(-42)),
                channel(25, true, 0, None, None)
            ],
            "methods": [SEND_AS], "replies": {(SEND_AS): [response, response, response, "CHAT_ADMIN_REQUIRED"]},
            "actions": actions
        })),
        json!({
            "trace": [list, list, list, [], [], [], [], [], [], ["Broadcast", "Group", "No count", null]],
            "payloads": {(SEND_AS): ([21, 22, 23, 21].map(get_send_as_channel))}
        }),
    )]);
}

#[test]
fn message_send_as_cache_emits_stored_peers_then_replaces_and_clears() {
    let target = CHANNEL + 21;
    let old = CHANNEL + 22;
    let new = CHANNEL + 31;
    let cached = send_as_action("cachedSendAs", target, false);
    let read_cache = send_as_action("cache", target, false);
    let reply = send_as_reply(
        &[wire_channel(31, "New", Some(81))],
        &[send_as_wire_peer(0xa2a5371e, 31, true)],
    );
    check_cache(
        request(json!({
            "channels": [channel(21, true, 0, None, Some(-42)), channel(22, false, 0, None, Some(-42))],
            "channelData": [{"peer": old, "members": 321}],
            "sendAsCaches": [{"peer": target, "live": false, "data": {"peerIds": [99, USER, old], "premiumRequiredPeerIds": [old], "timestamp": 100}}],
            "methods": [SEND_AS], "replies": {(SEND_AS): [reply, "CHAT_ADMIN_REQUIRED"]},
            "actions": [read_cache, cached, read_cache, cached, read_cache]
        })),
        json!({
            "trace": [
                {"peers": [99, USER, old], "premium": [old], "timestamp": 100},
                [[send_as_peer(USER, None, false), send_as_peer(old, Some(321), true)], [send_as_peer(new, Some(81), true)]],
                {"peers": [new], "premium": [new]},
                [[send_as_peer(new, None, true)], []],
                {"peers": [], "premium": []}
            ],
            "payloads": {(SEND_AS): vec![get_send_as_channel(21); 2]}
        }),
        &[2, 4],
    );
}

#[test]
fn live_story_send_as_refreshes_its_own_cache_and_accepts_user_targets() {
    let old = CHANNEL + 22;
    let broadcast = CHANNEL + 31;
    let group = GROUP + 32;
    let reply = send_as_reply(
        &[
            wire_channel(31, "Show", Some(18)),
            wire_group(32, "Audience", 5),
        ],
        &[send_as_wire_peer(0xa2a5371e, 31, true)],
    );
    let rpc = wire([words(&[0xe785a43f, 2]), user_input()]);
    check_cache(
        request(json!({
            "channels": [channel(22, false, 0, None, Some(-42))],
            "channelData": [{"peer": old, "members": 75}],
            "sendAsCaches": [
                {"peer": USER, "live": false, "data": {"peerIds": [USER], "timestamp": 120}},
                {"peer": USER, "live": true, "data": {"peerIds": [old, 99], "premiumRequiredPeerIds": [old], "timestamp": 123}}
            ],
            "methods": [SEND_AS], "replies": {(SEND_AS): [reply, "PEER_ID_INVALID"]},
            "actions": [
                send_as_action("cachedSendAs", USER, true), send_as_action("cache", USER, true),
                send_as_action("cache", USER, false), send_as_action("sendAs", USER, true),
                send_as_action("sendAs", LOCAL, true), send_as_action("sendAs", 99, true),
                send_as_action("cache", USER, false)
            ]
        })),
        json!({
            "trace": [
                [[send_as_peer(old, Some(75), true)], [send_as_peer(broadcast, Some(18), true), send_as_peer(group, Some(5), false)]],
                {"peers": [broadcast, group], "premium": [broadcast]}, {"peers": [USER], "premium": [], "timestamp": 120},
                [], [], [], {"peers": [USER], "premium": [], "timestamp": 120}
            ],
            "payloads": {(SEND_AS): [rpc, rpc]}
        }),
        &[1],
    );
}

#[test]
fn saving_default_send_as_is_optimistic_and_uses_the_self_constructor() {
    let target = CHANNEL + 21;
    let next = CHANNEL + 22;
    let state = json!({"op": "selection", "peer": target});
    let saved = |peer| json!({"kind": "channel", "about": "Keep this", "sendAs": peer});
    let header = words(&[0xccfddf96]);
    check(&[(
        "self, alternate channel, invalid peers, and non-channel cache",
        request(json!({
            "users": [user(USER, Some(1011), "Fixture 11"), user(LOCAL, None, "Local Peer"), user(SELF, Some(2000), "Fixture 1000")],
            "channels": [channel(21, true, 0, None, Some(-42)), channel(22, false, 0, None, Some(-53))],
            "channelData": [{"peer": target, "about": "Keep this", "sendAs": USER}], "userData": [USER],
            "methods": [SAVE_SEND_AS], "replies": {(SAVE_SEND_AS): [words(&[TRUE]), "SEND_AS_PEER_INVALID", words(&[FALSE])]},
            "actions": [
                state, {"op": "saveSendAs", "peer": target, "sendAs": SELF}, state,
                {"op": "saveSendAs", "peer": target, "sendAs": next}, state,
                {"op": "saveSendAs", "peer": target, "sendAs": LOCAL}, state,
                {"op": "saveSendAs", "peer": 99, "sendAs": next},
                {"op": "saveSendAs", "peer": USER, "sendAs": next}, {"op": "selection", "peer": USER}, state
            ]
        })),
        json!({
            "trace": [saved(USER), true, saved(SELF), false, saved(next), false, saved(next), false, true, {"kind": "user"}, saved(next)],
            "payloads": {(SAVE_SEND_AS): [
                wire([header.clone(), channel_input(21, -42), words(&[0x7da07ec9])]),
                wire([header.clone(), channel_input(21, -42), channel_input(22, -53)]),
                wire([header, user_input(), channel_input(22, -53)])
            ]}
        }),
    )]);
}
