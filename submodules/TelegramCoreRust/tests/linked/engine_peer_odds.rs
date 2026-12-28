use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PROTECT: &str = "messages.toggleNoForwards";
const ASSIGN: &str = "fragment.assignUsername";
const USERS: &str = "users.getUsers";
const CHANNELS: &str = "channels.getChannels";
const EXCEPTIONS: &str = "account.getNotifyExceptions";
const SET: &str = "messages.getStickerSet";
const TERMS: &str = "help.getTermsOfServiceUpdate";
const ACCEPT: &str = "help.acceptTermsOfService";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn updates(list: &[Bytes], users: &[Bytes], chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(list),
        vector(users),
        vector(chats),
        words(&[7200, 0]),
    ])
}
fn user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn channel(id: u32, title: &str) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0, id, 0, id + 2000, 0]),
        text(title),
        words(&[0x37c1011c, 1]),
    ])
}
fn reply(bytes: Bytes) -> Value {
    json!({"bytes": bytes})
}
fn failure(message: &str) -> Value {
    json!({"error": message})
}
fn u(id: i64) -> Value {
    json!([0, id])
}
fn g(id: i64) -> Value {
    json!([1, id])
}
fn c(id: i64) -> Value {
    json!([2, id])
}
fn person(id: i64) -> Value {
    json!({"id": u(id), "hash": id + 100, "name": format!("u{id}")})
}
fn chan(id: i64) -> Value {
    json!({"id": c(id), "hash": id + 100, "name": format!("c{id}")})
}
fn done(value: Value) -> Value {
    json!([value, "done"])
}
fn error(kind: &str) -> Value {
    json!([["error", kind]])
}
fn run(replies: Value, actions: Vec<(Value, Value)>, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let (steps, trace): (Vec<_>, Vec<_>) = actions.into_iter().unzip();
    let input = json!({"replies": replies, "actions": steps, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_peer_odds", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn copy_protection_requests_and_applies() {
    let applied = updates(&[], &[], &[]);
    let request_notice = updates(
        &[join(&[
            words(&[0x1f2b0afd, 0x7a800e0a, 0, 1, 0x59511722]),
            long(11),
            words(&[100, 0x3e2793ba, 0, FALSE, TRUE, 1, 1]),
        ])],
        &[],
        &[],
    );
    let short = words(&[0xe317af7e]);
    let toggle = |flags: u32, value: u32, message: Option<u32>| {
        let mut data = join(&[
            words(&[0xb2081a35, flags, 0xdde8a54c]),
            long(11),
            long(111),
            words(&[value]),
        ]);
        if let Some(message) = message {
            data.extend(words(&[message]));
        }
        data
    };
    let protect = |enabled: bool, message: Value| json!(["protect", u(11), enabled, message]);
    let state = |value: Value| (json!(["protection", u(11)]), value);
    run(
        json!({PROTECT: [
            reply(applied.clone()),
            reply(short),
            reply(request_notice),
            failure("CHAT_ADMIN_REQUIRED"),
            reply(applied)
        ]}),
        vec![
            (json!(["seed", [person(11), person(12)]]), json!(true)),
            (protect(true, json!(null)), done(json!("applied"))),
            state(json!(null)),
            (json!(["cacheUser", u(11), false]), json!(true)),
            (protect(true, json!(null)), done(json!("applied"))),
            state(json!([true, "now"])),
            (protect(false, json!(7)), done(json!("requested"))),
            state(json!([true, "now"])),
            (protect(false, json!(null)), json!(["done"])),
            state(json!([true, "now"])),
            (protect(false, json!(null)), done(json!("applied"))),
            state(json!([false, null])),
            (json!(["protect", u(13), true, null]), json!(["done"])),
        ],
        json!({PROTECT: [
            toggle(0, TRUE, None),
            toggle(0, TRUE, None),
            toggle(1, FALSE, Some(7)),
            toggle(0, FALSE, None),
            toggle(0, FALSE, None)
        ]}),
    );
}

#[test]
fn collectible_username_assignment() {
    let assigned = words(&[0x5097fa34]);
    let wallet = join(&[
        words(&[0xf70de2b1]),
        text("EQ-nft"),
        text("boc"),
        long(1_000_000_000_000),
    ]);
    let input_channel = join(&[words(&[0x27bcbbfc]), long(61), long(161)]);
    let with_target = join(&[words(&[0x62c97de4, 1]), input_channel, text("gold")]);
    let without = join(&[words(&[0x62c97de4, 0]), text("gold")]);
    let assign = |to: Value, previous: Value| json!(["assign", "gold", to, previous]);
    run(
        json!({
            ASSIGN: [
                reply(wallet),
                failure("USERNAMES_ACTIVE_TOO_MUCH"),
                failure("FLOOD_WAIT_30"),
                failure("USERNAME_INVALID"),
                reply(assigned.clone()),
                reply(assigned.clone()),
                reply(assigned)
            ],
            CHANNELS: [failure("CHANNEL_PRIVATE"), failure("CHANNEL_PRIVATE"), failure("CHANNEL_PRIVATE")],
            USERS: [failure("USER_ID_INVALID")]
        }),
        vec![
            (json!(["seed", [person(11), chan(61)]]), json!(true)),
            (assign(json!(c(62)), json!(null)), error("generic")),
            (
                assign(json!(null), json!(u(11))),
                done(json!([
                    "wallet",
                    "EQ-nft",
                    [98, 111, 99],
                    1_000_000_000_000_i64
                ])),
            ),
            (
                assign(json!(c(61)), json!(null)),
                error("activeLimitReached"),
            ),
            (assign(json!(c(61)), json!(null)), error("floodWait")),
            (assign(json!(c(61)), json!(null)), error("generic")),
            (assign(json!(c(61)), json!(u(11))), done(json!("assigned"))),
            (assign(json!(c(61)), json!(c(61))), done(json!("assigned"))),
            (assign(json!(c(61)), json!(u(19))), done(json!("assigned"))),
        ],
        json!({
            ASSIGN: [
                without,
                with_target.clone(),
                with_target.clone(),
                with_target.clone(),
                with_target.clone(),
                with_target.clone(),
                with_target
            ],
            CHANNELS: [
                join(&[words(&[0x0a7f6bbb]), vector(&[join(&[words(&[0xf35aec28]), long(61), long(161)])])]),
                join(&[words(&[0x0a7f6bbb]), vector(&[join(&[words(&[0xf35aec28]), long(61), long(161)])])]),
                join(&[words(&[0x0a7f6bbb]), vector(&[join(&[words(&[0xf35aec28]), long(61), long(161)])])])
            ],
            USERS: [join(&[words(&[0x0d91a548]), vector(&[join(&[words(&[0xf21158c6]), long(11), long(111)])])])]
        }),
    );
}

#[test]
fn peer_commands_from_cached_data() {
    let seed = json!(["seed", [
        person(11),
        person(12),
        person(13),
        {"id": g(20), "name": "G"},
        chan(61)
    ]]);
    let commands = |id: Value, value: Value| (json!(["commands", id]), value);
    let command = |bot: i64, name: &str| json!([u(bot), name, format!("d-{name}")]);
    run(
        json!({}),
        vec![
            (seed, json!(true)),
            commands(u(11), json!([])),
            (json!(["commandsUser", u(11), null]), json!(true)),
            commands(u(11), json!([])),
            (
                json!(["commandsUser", u(11), ["start", "help"]]),
                json!(true),
            ),
            commands(u(11), json!([command(11, "start"), command(11, "help")])),
            (
                json!([
                    "commandsGroup",
                    g(20),
                    [[u(12), ["a"]], [u(99), ["x"]], [u(13), ["b", "c"]]]
                ]),
                json!(true),
            ),
            commands(
                g(20),
                json!([command(12, "a"), command(13, "b"), command(13, "c")]),
            ),
            (
                json!([
                    "commandsChannel",
                    c(61),
                    [[u(13), ["z"]], [u(98), ["x"]], [u(11), ["y"]]]
                ]),
                json!(true),
            ),
            commands(c(61), json!([command(13, "z"), command(11, "y")])),
        ],
        json!({}),
    );
}

fn notify(peer: Bytes, flags: u32, extra: &[u32]) -> Bytes {
    join(&[
        words(&[0xbec268ef]),
        peer,
        words(&[0x99622c0c, flags]),
        words(extra),
    ])
}
fn notify_peer(kind: u32, id: i64) -> Bytes {
    join(&[words(&[0x9fd40bd8, kind]), long(id)])
}

#[test]
fn notification_exceptions_for_messages_and_stories() {
    let messages = updates(
        &[
            notify(notify_peer(0x59511722, 11), 4, &[100]),
            notify(notify_peer(0x36c6019a, 20), 4, &[0]),
            notify(words(&[0xb4c83b4c]), 4, &[100]),
            join(&[words(&[0x1f2b0afd, 0x90a6ca84, 0, 1, 1, 1])]),
        ],
        &[user(11, "Ann")],
        &[],
    );
    let stories = updates(
        &[notify(notify_peer(0xa2a5371e, 61), 0, &[])],
        &[],
        &[channel(61, "News")],
    );
    let request = |flags: u32| words(&[0x53577479, flags]);
    run(
        json!({EXCEPTIONS: [
            reply(messages),
            reply(stories),
            reply(words(&[0xe317af7e])),
            failure("FROZEN_METHOD_INVALID")
        ]}),
        vec![
            (
                json!(["exceptions"]),
                done(json!([
                    [u(11), c(61)],
                    [
                        [u(11), "muted(until: 100)"],
                        [g(20), "unmuted"],
                        [c(61), "default"]
                    ]
                ])),
            ),
            (json!(["exceptions"]), done(json!([[], []]))),
        ],
        json!({EXCEPTIONS: [request(2), request(4), request(2), request(4)]}),
    );
}

#[test]
fn channel_sticker_and_emoji_packs() {
    let set = |id: i64, title: &str| {
        join(&[
            words(&[0x6e153f16, 0x2dd14edc, 0]),
            long(id),
            long(id + 500),
            text(title),
            text("short"),
            words(&[0, 1]),
            vector(&[]),
            vector(&[]),
            vector(&[]),
        ])
    };
    let request = |id: i64| {
        join(&[
            words(&[0xc8a0ec74, 0x9de7a269]),
            long(id),
            long(id + 500),
            words(&[0]),
        ])
    };
    let read = |kind: &str, id: Value, values: Value| {
        let mut events = values.as_array().unwrap().clone();
        let count = events.len();
        events.push(json!("done"));
        (json!([kind, id, count]), Value::Array(events))
    };
    let missing = |open: bool| json!([null, open]);
    run(
        json!({SET: [
            reply(set(7, "Seven")),
            failure("STICKERSET_INVALID"),
            reply(set(8, "Eight"))
        ]}),
        vec![
            (json!(["seed", [chan(61)]]), json!(true)),
            read("stickerPack", u(11), json!([missing(false)])),
            read("emojiPack", g(20), json!([missing(false)])),
            read("stickerPack", c(61), json!([missing(false)])),
            read("emojiPack", c(61), json!([missing(false)])),
            (json!(["cachePack", c(61), true, null, null]), json!(true)),
            read("stickerPack", c(61), json!([missing(true)])),
            read("emojiPack", c(61), json!([missing(true)])),
            (json!(["cachePack", c(61), true, 7, 9]), json!(true)),
            read(
                "stickerPack",
                c(61),
                json!([missing(true), [[7, "Seven", 0], true]]),
            ),
            read("emojiPack", c(61), json!([missing(true), missing(true)])),
            (json!(["cachePack", c(61), false, 7, 8]), json!(true)),
            read(
                "emojiPack",
                c(61),
                json!([missing(false), [[8, "Eight", 0], false]]),
            ),
        ],
        json!({SET: [request(7), request(9), request(8)]}),
    );
}

#[test]
fn terms_of_service_refresh_and_accept() {
    let update = join(&[
        words(&[0x28ecf961, 9000, 0x780a0310, 2, 0x7d748d04]),
        text("tos-1"),
        text("Be nice"),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
        words(&[16]),
    ]);
    let empty = words(&[0xe3309f7f, 9000]);
    let shown = json!(["tos-1", "Be nice", [[0, 2]], 16]);
    let ask = words(&[0x2ca51fd1]);
    let accept = join(&[words(&[0xee72f79a, 0x7d748d04]), text("tos-1")]);
    let sync = |result: &str, applied: Value| (json!(["syncTerms"]), json!([result, applied]));
    run(
        json!({
            TERMS: [
                reply(update.clone()),
                reply(empty),
                failure("TOS_UNAVAILABLE"),
                reply(update)
            ],
            ACCEPT: [failure("TOS_ID_INVALID"), reply(words(&[TRUE]))]
        }),
        vec![
            sync("answered(nextMillis: nil)", json!([shown])),
            sync("answered(nextMillis: nil)", json!([null])),
            sync("refused", json!([])),
            (json!(["pollTerms"]), shown.clone()),
            (json!(["acceptTerms", "tos-1"]), json!([["done"], shown])),
            (json!(["acceptTerms", "tos-1"]), json!([["done"], null])),
        ],
        json!({
            TERMS: [ask.clone(), ask.clone(), ask.clone(), ask],
            ACCEPT: [accept.clone(), accept]
        }),
    );
}
