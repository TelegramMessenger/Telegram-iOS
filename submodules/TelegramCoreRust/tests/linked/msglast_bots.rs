use serde_json::{json, Value};

type Bytes = Vec<u8>;

const SELF: i64 = 1000;
const ANN: i64 = 10;
const BOB: i64 = 20;
const OWN: i64 = 50;
const BOT: i64 = 60;
const HASHLESS: i64 = 70;
const HASHLESS_BOT: i64 = 71;
const DELETED: i64 = 80;
const UNKNOWN: i64 = 99;
const GROUP: i64 = 4_294_967_300;
const CHANNEL: i64 = 8_589_934_597;
const BARE_CHANNEL: i64 = 8_589_934_598;
const INVITE: &str = "messages.inviteUsersToBot";
const START: &str = "messages.startBot";
const PARTICIPANT: &str = "channels.getParticipant";
const SEND: &str = "messages.sendMedia";
const FORWARD: &str = "messages.forwardMessages";
const DIFFERENCE: &str = "updates.getDifference";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn peer_group() -> Bytes {
    [words(&[0x35a95cb9]), long(4)].concat()
}

fn peer_channel() -> Bytes {
    [words(&[0x27bcbbfc]), long(5), long(2005)].concat()
}

fn renamed(id: i64, name: &str) -> Bytes {
    let update = [
        words(&[0xa7848924]),
        long(id),
        string("Fixture"),
        string(""),
        vector(&[[words(&[0xb4073647, 1 << 1]), string(name)].concat()]),
    ]
    .concat();
    [
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[1001, 0]),
    ]
    .concat()
}

fn peer(id: i64, kind: &str, hash: bool) -> Value {
    json!({"id": id, "kind": kind, "hash": hash})
}

fn run(mut replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    replies[DIFFERENCE] = json!([words(&[0x5d75a138, 1, 0])]);
    crate::common::batch(
        "linked-msglast_bots",
        &[json!({
            "peers": [
                peer(SELF, "user", true),
                peer(ANN, "user", true),
                peer(BOB, "user", true),
                peer(OWN, "ownBot", true),
                peer(BOT, "bot", true),
                peer(HASHLESS, "user", false),
                peer(HASHLESS_BOT, "ownBot", false),
                peer(DELETED, "deleted", true),
                peer(GROUP, "group", true),
                peer(CHANNEL, "channel", true),
                peer(BARE_CHANNEL, "channel", false),
            ],
            "messages": [[ANN, 3]],
            "replies": replies,
            "actions": actions,
            "methods": [INVITE, START, PARTICIPANT, SEND, FORWARD],
        })],
    )
    .remove(0)
}

fn completed() -> Value {
    json!(["completed"])
}

fn failed(kind: &str) -> Value {
    json!([["error", kind]])
}

fn split(request: &Value, head: &Bytes, tail: &Bytes) {
    let bytes: Bytes = serde_json::from_value(request.clone()).unwrap();
    assert_eq!(bytes.len(), head.len() + 8 + tail.len());
    assert_eq!(&bytes[..head.len()], &head[..]);
    assert_eq!(&bytes[head.len() + 8..], &tail[..]);
}

#[test]
fn invitations_are_validated_locally_before_the_server_is_asked() {
    let invite = |bot: i64, users: Value| json!({"do": "invite", "bot": bot, "users": users});
    let yes = words(&[0x997275b5]);
    let no = words(&[0xbc799737]);
    let observed = run(
        json!({INVITE: [yes, no, "USER_PRIVACY_RESTRICTED", "FLOOD_WAIT_12"]}),
        vec![
            invite(OWN, json!([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])),
            invite(OWN, json!([])),
            invite(OWN, json!([ANN, ANN])),
            invite(OWN, json!([GROUP])),
            invite(OWN, json!([SELF])),
            invite(OWN, json!([ANN, OWN])),
            invite(BOT, json!([ANN])),
            invite(UNKNOWN, json!([ANN])),
            invite(HASHLESS_BOT, json!([ANN])),
            invite(OWN, json!([BOT])),
            invite(OWN, json!([DELETED])),
            invite(OWN, json!([UNKNOWN])),
            invite(OWN, json!([ANN, HASHLESS])),
            invite(OWN, json!([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])),
            invite(OWN, json!([BOB, ANN])),
            invite(OWN, json!([ANN])),
            invite(OWN, json!([ANN])),
            invite(OWN, json!([ANN])),
            json!({"do": "canInvite", "peers": [OWN, HASHLESS_BOT, BOT, ANN, GROUP, DELETED, UNKNOWN]}),
        ],
    );
    let invalid = || failed("invalidUsers");
    let owner = || failed("notOwner");
    assert_eq!(
        observed["trace"],
        json!([
            failed("tooManyUsers"),
            invalid(),
            invalid(),
            invalid(),
            invalid(),
            invalid(),
            owner(),
            owner(),
            owner(),
            invalid(),
            invalid(),
            invalid(),
            invalid(),
            invalid(),
            ["invited", "completed"],
            failed("failed"),
            failed("privacyRestricted"),
            failed("rateLimited"),
            [10, false, true, true, false, false, false, false, false],
        ])
    );
    let call = |users: &[i64]| {
        let users = users.iter().map(|id| input_user(*id)).collect::<Vec<_>>();
        [words(&[0x1db7effb]), input_user(OWN), vector(&users)].concat()
    };
    assert_eq!(
        observed["requests"][INVITE],
        json!([call(&[BOB, ANN]), call(&[ANN]), call(&[ANN]), call(&[ANN])])
    );
}

#[test]
fn every_invitation_refusal_has_its_own_reason() {
    let names = [
        ("BOT_INVITE_USERS_INVALID", "invalidUsers"),
        ("BOT_INVITE_TOO_MANY", "tooManyUsers"),
        ("BOT_INVITE_ALREADY_STARTED", "alreadyStarted"),
        ("BOT_INVALID", "notOwner"),
        ("BOT_OWNER_REQUIRED", "notOwner"),
        ("BOT_INVITE_NOT_OWNER", "notOwner"),
        ("USER_BOT_INVALID", "notOwner"),
        ("USER_PRIVACY_RESTRICTED", "privacyRestricted"),
        ("PEER_FLOOD", "rateLimited"),
        ("FLOOD_WAIT_5", "rateLimited"),
        ("FLOOD_PREMIUM_WAIT_5", "rateLimited"),
        ("FLOOD_WAIT", "failed"),
        ("SOMETHING", "failed"),
    ];
    let observed = run(
        json!({}),
        vec![json!({"do": "errors", "names": names.map(|x| x.0)})],
    );
    assert_eq!(observed["trace"], json!([names.map(|x| x.1)]));
}

#[test]
fn starting_a_bot_sends_the_parameter_or_queues_a_start_message() {
    let start = |bot: i64, payload: Value| json!({"do": "start", "bot": bot, "payload": payload});
    let observed = run(
        json!({START: [renamed(BOT, "started_bot"), "START_PARAM_INVALID"]}),
        vec![
            start(BOT, json!("ref-1")),
            json!({"do": "awaitUsername", "peer": BOT, "name": "started_bot"}),
            start(BOT, json!("ref-2")),
            start(HASHLESS, json!("ref-3")),
            start(GROUP, json!("ref-4")),
            json!({"do": "start", "bot": UNKNOWN, "payload": "ref-5", "seconds": 0.6}),
            json!({"do": "localMessage", "peer": BOT}),
            start(BOT, json!(null)),
            json!({"do": "localMessage", "peer": BOT}),
            start(OWN, json!("")),
            json!({"do": "localMessage", "peer": OWN}),
        ],
    );
    let queued = json!(["/start", false, SELF, 0]);
    assert_eq!(
        observed["trace"],
        json!([
            completed(),
            "started_bot",
            completed(),
            completed(),
            completed(),
            [],
            null,
            completed(),
            queued,
            completed(),
            queued,
        ])
    );
    let requests = observed["requests"][START].as_array().unwrap();
    assert_eq!(requests.len(), 2);
    let head = [words(&[0xe6df7378]), input_user(BOT), words(&[0x7f3b18ea])].concat();
    split(&requests[0], &head, &string("ref-1"));
    split(&requests[1], &head, &string("ref-2"));
}

#[test]
fn starting_a_bot_in_a_chat_returns_the_new_channel_participant() {
    let start = |bot: i64, group: i64, payload: Value| json!({"do": "startInGroup", "bot": bot, "group": group, "payload": payload});
    let participant = |id: i64| {
        [
            words(&[0xdfb80317, 0x1bd54456, 0]),
            long(id),
            words(&[77]),
            vector(&[]),
            vector(&[]),
        ]
        .concat()
    };
    let observed = run(
        json!({
            START: [renamed(ANN, "group_start"), renamed(ANN, "c1"), renamed(ANN, "c2"), renamed(ANN, "c3"), "CHAT_ADMIN_REQUIRED"],
            PARTICIPANT: [participant(BOT), participant(UNKNOWN), "USER_NOT_PARTICIPANT"],
        }),
        vec![
            start(BOT, GROUP, json!("g")),
            json!({"do": "awaitUsername", "peer": ANN, "name": "group_start"}),
            start(BOT, CHANNEL, json!(null)),
            start(BOT, CHANNEL, json!("x")),
            start(BOT, CHANNEL, json!("y")),
            start(BOT, GROUP, json!("z")),
            start(HASHLESS, GROUP, json!("a")),
            start(BOT, BARE_CHANNEL, json!("a")),
            start(UNKNOWN, GROUP, json!("a")),
            start(BOT, UNKNOWN, json!("a")),
        ],
    );
    let none = || json!(["none", "completed"]);
    assert_eq!(
        observed["trace"],
        json!([
            none(),
            "group_start",
            [["participant", BOT, BOT, [BOT], 0], "completed"],
            none(),
            none(),
            failed("generic"),
            completed(),
            completed(),
            completed(),
            completed(),
        ])
    );
    let requests = observed["requests"][START].as_array().unwrap();
    assert_eq!(requests.len(), 5);
    for (request, (target, payload)) in requests.iter().zip([
        (peer_group(), "g"),
        (peer_channel(), ""),
        (peer_channel(), "x"),
        (peer_channel(), "y"),
        (peer_group(), "z"),
    ]) {
        let head = [words(&[0xe6df7378]), input_user(BOT), target].concat();
        split(request, &head, &string(payload));
    }
    let lookup = [
        words(&[0xa0ab6cc6, 0xf35aec28]),
        long(5),
        long(2005),
        peer_user(BOT),
    ]
    .concat();
    assert_eq!(
        observed["requests"][PARTICIPANT],
        json!([lookup, lookup, lookup])
    );
}

#[test]
fn games_are_sent_by_short_name_and_failures_are_generic() {
    let game = |bot: i64, name: &str, to: i64, thread: Value| json!({"do": "game", "bot": bot, "game": name, "to": to, "thread": thread});
    let observed = run(
        json!({SEND: [renamed(BOB, "sent_game"), "GAME_INVALID", renamed(BOB, "third")]}),
        vec![
            game(BOT, "", ANN, json!(null)),
            game(GROUP, "snake", ANN, json!(null)),
            game(HASHLESS, "snake", ANN, json!(null)),
            game(UNKNOWN, "snake", ANN, json!(null)),
            game(BOT, "snake", UNKNOWN, json!(null)),
            game(BOT, "snake", HASHLESS, json!(null)),
            game(BOT, "snake", ANN, json!(null)),
            json!({"do": "awaitUsername", "peer": BOB, "name": "sent_game"}),
            game(BOT, "snake", CHANNEL, json!(42)),
            game(BOT, "snake", GROUP, json!(4_294_967_296_i64)),
        ],
    );
    let refused = || failed("generic");
    assert_eq!(
        observed["trace"],
        json!([
            refused(),
            refused(),
            refused(),
            refused(),
            refused(),
            refused(),
            completed(),
            "sent_game",
            refused(),
            completed(),
        ])
    );
    let requests = observed["requests"][SEND].as_array().unwrap();
    assert_eq!(requests.len(), 3);
    let media = [
        words(&[0xd33f43f3, 0xc331e80a]),
        input_user(BOT),
        string("snake"),
    ]
    .concat();
    let reply = |thread: u32| words(&[0x75c1ad70, 1, thread, thread]);
    for (request, (flags, target, reply)) in requests.iter().zip([
        (1 << 7, peer_user(ANN), vec![]),
        ((1 << 7) | 1, peer_channel(), reply(42)),
        ((1 << 7) | 1, peer_group(), reply(i32::MAX as u32)),
    ]) {
        let head = [
            words(&[0x57af76ca, flags]),
            target,
            reply,
            media.clone(),
            string(""),
        ]
        .concat();
        split(request, &head, &vec![]);
    }
}

#[test]
fn forwarding_a_game_keeps_the_score_and_optionally_the_sender() {
    let forward = |message: i64, to: i64, thread: Value, send_as: Value| json!({"do": "forward", "message": [message, 3], "to": to, "thread": thread, "as": send_as});
    let observed = run(
        json!({FORWARD: [renamed(BOB, "forwarded"), "CHAT_WRITE_FORBIDDEN", renamed(BOB, "again"), renamed(BOB, "plain")]}),
        vec![
            forward(BOB, GROUP, json!(null), json!(null)),
            forward(ANN, UNKNOWN, json!(null), json!(null)),
            forward(ANN, HASHLESS, json!(null), json!(null)),
            forward(ANN, GROUP, json!(null), json!(null)),
            json!({"do": "awaitUsername", "peer": BOB, "name": "forwarded"}),
            forward(ANN, CHANNEL, json!(9), json!(SELF)),
            forward(ANN, BOB, json!(null), json!(CHANNEL)),
            forward(ANN, BOB, json!(null), json!(UNKNOWN)),
        ],
    );
    assert_eq!(
        observed["trace"],
        json!([
            completed(),
            completed(),
            completed(),
            completed(),
            "forwarded",
            completed(),
            completed(),
            completed(),
        ])
    );
    let requests = observed["requests"][FORWARD].as_array().unwrap();
    assert_eq!(requests.len(), 4);
    let base = 1 << 8;
    let send_as = base | (1 << 13);
    for (request, (flags, to, tail)) in requests.iter().zip([
        (base, peer_group(), vec![]),
        (send_as, peer_channel(), words(&[0x7da07ec9])),
        (send_as, peer_user(BOB), peer_channel()),
        (base, peer_user(BOB), vec![]),
    ]) {
        let head = [
            words(&[0x13704a7c, flags]),
            peer_user(ANN),
            vector(&[words(&[3])]),
            words(&[0x1cb5c415, 1]),
        ]
        .concat();
        split(request, &head, &[to, tail].concat());
    }
}
