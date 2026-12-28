use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const CID: i64 = 11;
const DEL: i64 = 12;
const ROBOT: i64 = 13;
const BOT: i64 = 30;
const FOREIGN_BOT: i64 = 31;
const ME: i64 = 1000;
const GROUP_RAW: i64 = 40;
const CHANNEL_RAW: i64 = 50;
const GROUP: i64 = (1 << 32) | GROUP_RAW;
const CHANNEL: i64 = (2 << 32) | CHANNEL_RAW;

const REPORT: &str = "messages.report";
const STORY_REPORT: &str = "stories.report";
const EPHEMERAL_REPORT: &str = "ephemeral.reportMessage";
const AD_REPORT: &str = "messages.reportSponsoredMessage";
const INVITE: &str = "messages.inviteUsersToBot";
const START: &str = "messages.startBot";
const PARTICIPANT: &str = "channels.getParticipant";
const PREPARED: &str = "messages.getPreparedInlineMessage";
const DOWNLOAD: &str = "bots.checkDownloadFileParams";
const SEND_MEDIA: &str = "messages.sendMedia";
const FORWARD: &str = "messages.forwardMessages";
const WIDGET: &str = "messages.getBotWidgetQueryAnswer";

const VECTOR: u32 = 0x1cb5c415;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn blob(value: &[u8]) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    vector(&values.iter().map(|x| words(&[*x])).collect::<Vec<_>>())
}

fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn peer_chat(raw: i64) -> Bytes {
    [words(&[0x35a95cb9]), long(raw)].concat()
}

fn peer_channel(raw: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(raw), long(raw + 200)].concat()
}

fn input_channel(raw: i64) -> Bytes {
    [words(&[0xf35aec28]), long(raw), long(raw + 200)].concat()
}

fn empty_updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1, 0]),
    ]
    .concat()
}

fn masked(payload: &Value, at: usize) -> Bytes {
    let mut bytes: Bytes = serde_json::from_value(payload.clone()).unwrap();
    bytes[at..at + 8].fill(0);
    bytes
}

fn masked_tail(payload: &Value) -> Bytes {
    let bytes: Bytes = serde_json::from_value(payload.clone()).unwrap();
    let length = bytes.len();
    masked(payload, length - 8)
}

fn user(id: i64) -> Value {
    json!({ "id": id })
}

fn bot(id: i64, flags: i32) -> Value {
    json!({"id": id, "bot": flags})
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_bot_requests", inputs)
}

fn done(value: Value) -> Value {
    json!([[value], "done"])
}

fn finished() -> Value {
    json!([[], "done"])
}

fn failed(error: &str) -> Value {
    json!([[], format!("error {error}")])
}

#[test]
fn content_reports_follow_the_server_answer_for_messages_stories_and_peers() {
    let choose = [
        words(&[0xf0e4e0b6]),
        string("Why"),
        vector(&[
            [words(&[0x7903e3d9]), string("Spam"), blob(&[1])].concat(),
            [words(&[0x7903e3d9]), string("Other"), blob(&[2, 3])].concat(),
        ]),
    ]
    .concat();
    let reported = words(&[0x8db33c4b]);
    let optional_comment = [words(&[0x6f09ac31, 1]), blob(&[9])].concat();
    let required_comment = [words(&[0x6f09ac31, 0]), blob(&[8])].concat();
    let out = run(&[json!({
        "peers": [user(ANN)],
        "replies": {
            REPORT: [
                choose,
                optional_comment,
                reported,
                "MESSAGE_ID_REQUIRED",
                "CHAT_ADMIN_REQUIRED",
                reported
            ],
            STORY_REPORT: [required_comment]
        },
        "actions": [
            {"do": "report", "peer": ANN},
            {"do": "report", "messages": [[ANN, 0, 5], [ANN, 0, 6]], "option": "x", "comment": "note"},
            {"do": "report", "peer": ANN, "stories": [3, 4], "option": "s"},
            {"do": "report", "peer": ANN, "source": [ANN, 0, 7]},
            {"do": "report", "peer": ANN},
            {"do": "report", "peer": ANN},
            {"do": "report", "peer": 90},
            {"do": "report", "messages": [[ANN, 0, 5], [ANN, 7, 1]], "option": "y"}
        ],
        "methods": [REPORT, STORY_REPORT, EPHEMERAL_REPORT]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            done(json!([
                "options",
                "Why",
                [["Spam", [1]], ["Other", [2, 3]]]
            ])),
            done(json!(["addComment", true, [9]])),
            done(json!(["addComment", false, [8]])),
            done(json!(["reported"])),
            failed("messageIdRequired"),
            failed("generic"),
            failed("generic"),
            done(json!(["reported"]))
        ])
    );
    let request = |ids: &[u32], option: &str, comment: &str| {
        [
            words(&[0xfc78af9b]),
            peer_user(ANN),
            ints(ids),
            string(option),
            string(comment),
        ]
        .concat()
    };
    let story = [
        words(&[0x19d8eb45]),
        peer_user(ANN),
        ints(&[3, 4]),
        string("s"),
        string(""),
    ]
    .concat();
    assert_eq!(
        out[0]["requests"],
        json!({
            REPORT: [
                request(&[], "", ""),
                request(&[5, 6], "x", "note"),
                request(&[], "", ""),
                request(&[], "", ""),
                request(&[], "", ""),
                request(&[5, 1], "y", "")
            ],
            STORY_REPORT: [story],
            EPHEMERAL_REPORT: []
        })
    );
}

#[test]
fn ephemeral_reports_use_fixed_choices_and_report_each_ephemeral_message() {
    let reported = words(&[0x8db33c4b]);
    let out = run(&[json!({
        "peers": [{"id": CHANNEL}],
        "messages": [
            {"id": [CHANNEL, 7, 1], "ephemeral": 20},
            {"id": [CHANNEL, 7, 2], "ephemeral": 20},
            {"id": [CHANNEL, 7, 3]},
            {"id": [CHANNEL, 8, 4], "ephemeral": 20}
        ],
        "replies": {EPHEMERAL_REPORT: [reported, reported, reported, "CHAT_INVALID"]},
        "actions": [
            {"do": "report", "messages": [[CHANNEL, 7, 1]]},
            {"do": "report", "messages": [[CHANNEL, 7, 1]], "option": "other"},
            {"do": "report", "messages": [[CHANNEL, 7, 1], [CHANNEL, 8, 4]], "option": "spam"},
            {"do": "report", "messages": [[CHANNEL, 7, 3], [CHANNEL, 7, 2]], "option": "other", "comment": "why"},
            {"do": "report", "messages": [[CHANNEL, 7, 3]], "option": "spam"},
            {"do": "report", "messages": [[CHANNEL, 7, 1]], "option": "violence"},
            {"do": "report", "messages": [[(2i64 << 32) | 99, 7, 1]], "option": "spam"}
        ],
        "methods": [EPHEMERAL_REPORT, REPORT]
    })]);
    let choices: Vec<Value> = [
        ("Spam", "spam"),
        ("Violence", "violence"),
        ("Pornography", "pornography"),
        ("Child Abuse", "child_abuse"),
        ("Illegal Drugs", "illegal_drugs"),
        ("Personal Details", "personal_details"),
        ("Other", "other"),
    ]
    .iter()
    .map(|(title, value)| json!([title, value.as_bytes()]))
    .collect();
    assert_eq!(
        out[0]["trace"],
        json!([
            done(json!(["options", "Report", choices])),
            done(json!(["addComment", false, "other".as_bytes()])),
            done(json!(["reported"])),
            done(json!(["reported"])),
            failed("generic"),
            failed("generic"),
            failed("generic")
        ])
    );
    let request = |id: u32, option: &str, comment: &str| {
        [
            words(&[0x8704f2bf]),
            peer_channel(CHANNEL_RAW),
            words(&[id]),
            string(option),
            string(comment),
        ]
        .concat()
    };
    let mut sent: Vec<Bytes> =
        serde_json::from_value(out[0]["requests"][EPHEMERAL_REPORT].clone()).unwrap();
    sent[..2].sort();
    assert_eq!(
        sent,
        vec![
            request(1, "spam", ""),
            request(4, "spam", ""),
            request(2, "other", "why"),
            request(1, "violence", "")
        ]
    );
    assert_eq!(out[0]["requests"][REPORT], json!([]));
}

#[test]
fn ad_reports_translate_every_answer_and_the_premium_requirement() {
    let choose = [
        words(&[0x846f9e42]),
        string("Ad"),
        vector(&[[words(&[0x430d3150]), string("Scam"), blob(&[4])].concat()]),
    ]
    .concat();
    let out = run(&[json!({
        "replies": {AD_REPORT: [
            choose,
            words(&[0x3e3bcf2f]),
            words(&[0xad798849]),
            "PREMIUM_ACCOUNT_REQUIRED",
            "AD_EXPIRED"
        ]},
        "actions": [
            {"do": "reportAd", "id": "ab"},
            {"do": "reportAd", "id": "ab", "option": "c"},
            {"do": "reportAd", "id": "ab", "option": "d"},
            {"do": "reportAd", "id": "ab"},
            {"do": "reportAd", "id": "ab"}
        ],
        "methods": [AD_REPORT]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            done(json!(["options", "Ad", [["Scam", [4]]]])),
            done(json!(["adsHidden"])),
            done(json!(["reported"])),
            failed("premiumRequired"),
            failed("generic")
        ])
    );
    let request = |option: &str| [words(&[0x12cbf0c4]), string("ab"), string(option)].concat();
    assert_eq!(
        out[0]["requests"][AD_REPORT],
        json!([
            request(""),
            request("c"),
            request("d"),
            request(""),
            request("")
        ])
    );
}

#[test]
fn bot_invitations_validate_recipients_before_asking_and_classify_refusals() {
    let invite = |users: &[i64]| json!({"do": "invite", "bot": BOT, "users": users});
    let refusals = [
        ("BOT_INVITE_USERS_INVALID", 400, "invalidUsers"),
        ("BOT_INVITE_TOO_MANY", 400, "tooManyUsers"),
        ("BOT_INVITE_ALREADY_STARTED", 400, "alreadyStarted"),
        ("BOT_INVALID", 400, "notOwner"),
        ("BOT_OWNER_REQUIRED", 400, "notOwner"),
        ("BOT_INVITE_NOT_OWNER", 400, "notOwner"),
        ("USER_BOT_INVALID", 400, "notOwner"),
        ("USER_PRIVACY_RESTRICTED", 400, "privacyRestricted"),
        ("PEER_FLOOD", 400, "rateLimited"),
        ("FLOOD_WAIT_5", 420, "rateLimited"),
        ("FLOOD_PREMIUM_WAIT_5", 420, "rateLimited"),
        ("INTERNAL", 500, "failed"),
        ("SOMETHING_ELSE", 400, "failed"),
    ];
    let mut replies = vec![json!(words(&[BOOL_TRUE])), json!(words(&[BOOL_FALSE]))];
    replies.extend(
        refusals
            .iter()
            .map(|(error, code, _)| json!({"error": error, "code": code})),
    );
    let mut actions = vec![
        invite(&[10, 11, 14, 15, 16, 17, 18, 19, 20, 21, 22]),
        invite(&[]),
        invite(&[ANN, ANN]),
        invite(&[CHANNEL]),
        invite(&[ME]),
        invite(&[BOT]),
        json!({"do": "invite", "bot": FOREIGN_BOT, "users": [ANN]}),
        json!({"do": "invite", "bot": 99, "users": [ANN]}),
        json!({"do": "invite", "bot": CID, "users": [ANN]}),
        json!({"do": "invite", "bot": DEL, "users": [ANN]}),
        invite(&[ANN, DEL]),
        invite(&[ROBOT]),
        invite(&[98]),
        invite(&[ANN, CID]),
        invite(&[ANN]),
    ];
    actions.extend(refusals.iter().map(|_| invite(&[CID])));
    let out = run(&[json!({
        "peers": [
            user(ANN),
            user(CID),
            {"id": DEL, "deleted": true},
            bot(ROBOT, 0),
            bot(BOT, 32),
            bot(FOREIGN_BOT, 2)
        ],
        "replies": {INVITE: replies},
        "actions": actions,
        "methods": [INVITE]
    })]);
    let mut expected = vec![
        failed("tooManyUsers"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        failed("notOwner"),
        failed("notOwner"),
        failed("notOwner"),
        failed("notOwner"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        failed("invalidUsers"),
        done(json!("invited")),
        failed("failed"),
    ];
    expected.extend(refusals.iter().map(|(_, _, mapped)| failed(mapped)));
    assert_eq!(out[0]["trace"], json!(expected));
    let request = |users: &[i64]| {
        [
            words(&[0x1db7effb]),
            input_user(BOT),
            vector(&users.iter().map(|x| input_user(*x)).collect::<Vec<_>>()),
        ]
        .concat()
    };
    let mut sent = vec![request(&[ANN, CID]), request(&[ANN])];
    sent.extend(refusals.iter().map(|_| request(&[CID])));
    assert_eq!(out[0]["requests"][INVITE], json!(sent));
}

#[test]
fn starting_a_bot_sends_the_payload_or_a_start_message() {
    let out = run(&[json!({
        "peers": [user(ME), bot(BOT, 32), {"id": CHANNEL}],
        "replies": {START: [empty_updates(), "BOT_INVALID"]},
        "actions": [
            {"do": "start", "bot": BOT, "payload": "ref"},
            {"do": "start", "bot": BOT, "payload": "bad"},
            {"do": "start", "bot": CHANNEL, "payload": "x"},
            {"do": "start", "bot": 99, "payload": "x", "pending": true},
            {"do": "history", "peer": BOT},
            {"do": "start", "bot": BOT},
            {"do": "start", "bot": BOT, "payload": ""},
            {"do": "history", "peer": BOT}
        ],
        "methods": [START]
    })]);
    let start = json!([1, "/start", false, true]);
    assert_eq!(
        out[0]["trace"],
        json!([
            finished(),
            finished(),
            finished(),
            [[], "pending"],
            [],
            finished(),
            finished(),
            [start, start]
        ])
    );
    let sent = out[0]["requests"][START].as_array().unwrap();
    let request = |payload: &str| {
        [
            words(&[0xe6df7378]),
            input_user(BOT),
            words(&[0x7f3b18ea]),
            long(0),
            string(payload),
        ]
        .concat()
    };
    assert_eq!(
        sent.iter().map(|x| masked(x, 28)).collect::<Vec<_>>(),
        vec![request("ref"), request("bad")]
    );
}

#[test]
fn starting_a_bot_in_a_group_returns_the_channel_participant() {
    let participant = [
        words(&[0xdfb80317, 0x1bd54456, 0]),
        long(BOT),
        words(&[500]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let out = run(&[json!({
        "peers": [bot(BOT, 32), {"id": GROUP}, {"id": CHANNEL}],
        "replies": {
            START: [empty_updates(), empty_updates(), empty_updates(), "CHAT_ADMIN_REQUIRED"],
            PARTICIPANT: [participant, "USER_NOT_PARTICIPANT"]
        },
        "actions": [
            {"do": "startInGroup", "bot": BOT, "group": GROUP},
            {"do": "startInGroup", "bot": BOT, "group": CHANNEL, "payload": "p"},
            {"do": "startInGroup", "bot": BOT, "group": CHANNEL},
            {"do": "startInGroup", "bot": BOT, "group": GROUP},
            {"do": "startInGroup", "bot": BOT, "group": 99},
            {"do": "startInGroup", "bot": 99, "group": GROUP}
        ],
        "methods": [START, PARTICIPANT]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            done(json!("none")),
            done(json!(["participant", BOT, BOT, [BOT], 0])),
            done(json!("none")),
            failed("generic"),
            finished(),
            finished()
        ])
    );
    let request = |peer: Bytes, payload: &str| {
        [
            words(&[0xe6df7378]),
            input_user(BOT),
            peer,
            long(0),
            string(payload),
        ]
        .concat()
    };
    let sent = out[0]["requests"][START].as_array().unwrap();
    assert_eq!(
        vec![
            masked(&sent[0], 36),
            masked(&sent[1], 44),
            masked(&sent[2], 44),
            masked(&sent[3], 36)
        ],
        vec![
            request(peer_chat(GROUP_RAW), ""),
            request(peer_channel(CHANNEL_RAW), "p"),
            request(peer_channel(CHANNEL_RAW), ""),
            request(peer_chat(GROUP_RAW), "")
        ]
    );
    assert_eq!(sent.len(), 4);
    let fetch = [
        words(&[0xa0ab6cc6]),
        input_channel(CHANNEL_RAW),
        peer_user(BOT),
    ]
    .concat();
    assert_eq!(out[0]["requests"][PARTICIPANT], json!([fetch, fetch]));
}

#[test]
fn prepared_inline_messages_and_download_checks_need_a_known_bot() {
    let result = [
        words(&[0x11965f3a, 2]),
        string("r1"),
        string("article"),
        string("Title"),
        words(&[0x8c7f65e2, 0]),
        string("hello"),
    ]
    .concat();
    let zed = [
        words(&[0xb1b8cc83, 3, 0]),
        long(55),
        long(1055),
        string("Zed"),
    ]
    .concat();
    let prepared = [
        words(&[0xff57708d]),
        long(777),
        result,
        vector(&[words(&[0x833c0fac]), words(&[0x3081ed9d])]),
        words(&[60]),
        vector(&[zed]),
    ]
    .concat();
    let out = run(&[json!({
        "peers": [bot(BOT, 32)],
        "replies": {
            PREPARED: ["MESSAGE_ID_INVALID", prepared],
            DOWNLOAD: [words(&[BOOL_TRUE]), words(&[BOOL_FALSE]), "BOT_INVALID"]
        },
        "actions": [
            {"do": "prepared", "bot": 99, "id": "p0"},
            {"do": "prepared", "bot": BOT, "id": "p1"},
            {"do": "storedUsers", "users": [55]},
            {"do": "prepared", "bot": BOT, "id": "p2"},
            {"do": "storedUsers", "users": [55]},
            {"do": "checkDownload", "bot": BOT, "name": "a/b", "url": "u"},
            {"do": "checkDownload", "bot": BOT, "nameLength": 256, "url": "u"},
            {"do": "checkDownload", "bot": BOT, "name": "f", "urlLength": 32769},
            {"do": "checkDownload", "bot": 99, "name": "f", "url": "u"},
            {"do": "checkDownload", "bot": BOT, "name": "f", "url": "u"},
            {"do": "checkDownload", "bot": BOT, "name": "g", "url": "v"},
            {"do": "checkDownload", "bot": BOT, "name": "h", "url": "w"}
        ],
        "methods": [PREPARED, DOWNLOAD]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            done(Value::Null),
            done(Value::Null),
            [null],
            done(json!([BOT, 777, 777, "r1", "article", "Title", "hello", 1])),
            ["Zed"],
            done(json!(false)),
            done(json!(false)),
            done(json!(false)),
            done(json!(false)),
            done(json!(true)),
            done(json!(false)),
            done(json!(false))
        ])
    );
    let fetch = |id: &str| [words(&[0x857ebdb8]), input_user(BOT), string(id)].concat();
    let check = |name: &str, url: &str| {
        [
            words(&[0x50077589]),
            input_user(BOT),
            string(name),
            string(url),
        ]
        .concat()
    };
    assert_eq!(
        out[0]["requests"],
        json!({
            PREPARED: [fetch("p1"), fetch("p2")],
            DOWNLOAD: [check("f", "u"), check("g", "v"), check("h", "w")]
        })
    );
}

#[test]
fn games_are_sent_and_forwarded_with_their_thread_and_sender() {
    let out = run(&[json!({
        "peers": [user(ME), user(ANN), bot(BOT, 32)],
        "messages": [{"id": [ANN, 0, 5]}],
        "replies": {
            SEND_MEDIA: [empty_updates(), empty_updates(), "GAME_INVALID"],
            FORWARD: [empty_updates(), empty_updates(), "CHAT_WRITE_FORBIDDEN"]
        },
        "actions": [
            {"do": "game", "bot": BOT, "game": "", "to": ANN},
            {"do": "game", "bot": 99, "game": "chess", "to": ANN},
            {"do": "game", "bot": BOT, "game": "chess", "to": 98},
            {"do": "game", "bot": BOT, "game": "chess", "to": ANN},
            {"do": "game", "bot": BOT, "game": "chess", "to": ANN, "thread": 7},
            {"do": "game", "bot": BOT, "game": "chess", "to": ANN},
            {"do": "forwardGame", "message": [ANN, 0, 5], "to": ANN},
            {"do": "forwardGame", "message": [ANN, 0, 5], "to": ANN, "thread": 9, "as": ME},
            {"do": "forwardGame", "message": [ANN, 0, 5], "to": ANN, "as": 98},
            {"do": "forwardGame", "message": [ANN, 0, 6], "to": ANN}
        ],
        "methods": [SEND_MEDIA, FORWARD]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            failed("generic"),
            failed("generic"),
            failed("generic"),
            finished(),
            finished(),
            failed("generic"),
            finished(),
            finished(),
            finished(),
            finished()
        ])
    );
    let game = |flags: u32, reply: Bytes| {
        [
            words(&[0x57af76ca, flags]),
            peer_user(ANN),
            reply,
            words(&[0xd33f43f3, 0xc331e80a]),
            input_user(BOT),
            string("chess"),
            string(""),
            long(0),
        ]
        .concat()
    };
    let sends = out[0]["requests"][SEND_MEDIA].as_array().unwrap();
    assert_eq!(
        sends.iter().map(masked_tail).collect::<Vec<_>>(),
        vec![
            game(0x80, Vec::new()),
            game(0x81, words(&[0x75c1ad70, 1, 7, 7])),
            game(0x80, Vec::new())
        ]
    );
    let forward = |flags: u32, tail: Bytes| {
        [
            words(&[0x13704a7c, flags]),
            peer_user(ANN),
            ints(&[5]),
            vector(&[long(0)]),
            peer_user(ANN),
            tail,
        ]
        .concat()
    };
    let forwards = out[0]["requests"][FORWARD].as_array().unwrap();
    assert_eq!(
        forwards.iter().map(|x| masked(x, 48)).collect::<Vec<_>>(),
        vec![
            forward(0x100, Vec::new()),
            forward(0x2100, words(&[0x7da07ec9])),
            forward(0x100, Vec::new())
        ]
    );
}

#[test]
fn widget_queries_carry_the_wallet_and_classify_failures() {
    let answer = |text: &str| [words(&[0x95b73023, 1]), string(text)].concat();
    let query = |id: u32, message: u32| json!({"do": "widget", "message": [ANN, 0, message], "data": format!("d{id}")});
    let mut with_wallet = query(2, 6);
    with_wallet["query"] = json!({"kind": "data", "withWallet": true});
    let mut sign = query(3, 7);
    sign["query"] =
        json!({"kind": "sign", "json": "{}", "wallet": {"address": "EQ1", "balance": 5}});
    let mut sent_transaction = query(4, 8);
    sent_transaction["query"] = json!({"kind": "sent", "hash": "h", "wallet": {"address": "EQ2", "balance": 6, "key": "pk", "state": "si"}});
    let mut unanswered = query(8, 12);
    unanswered["timeout"] = json!(0.3);
    let out = run(&[json!({
        "peers": [user(ANN)],
        "replies": {WIDGET: [
            answer("ok"),
            words(&[0x95b73023, 0]),
            answer("s"),
            answer("t"),
            "WIDGET_RESPONSE_TIMEOUT",
            {"error": "FLOOD_WAIT_3", "code": 420},
            "DATA_INVALID"
        ]},
        "actions": [
            {"do": "widget", "message": [ANN, 1, 5]},
            {"do": "widget", "message": [90, 0, 5]},
            query(1, 5),
            with_wallet,
            sign,
            sent_transaction,
            query(5, 9),
            query(6, 10),
            query(7, 11),
            unanswered
        ],
        "methods": [WIDGET]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            failed("failed"),
            failed("failed"),
            done(json!("ok".as_bytes())),
            done(Value::Null),
            done(json!("s".as_bytes())),
            done(json!("t".as_bytes())),
            failed("timeout"),
            failed("rateLimited"),
            failed("failed"),
            failed("timeout")
        ])
    );
    let request = |message: u32, query_type: Bytes, data: &str| {
        [
            words(&[0x5c550579]),
            peer_user(ANN),
            words(&[message]),
            query_type,
            string(data),
        ]
        .concat()
    };
    let plain = words(&[0x16d8cf0b, 0]);
    let signing = [
        words(&[0x192047dc, 0x454d2737, 0]),
        string("EQ1"),
        long(5),
        words(&[0x7d748d04]),
        string("{}"),
    ]
    .concat();
    let transaction = [
        words(&[0xff3b33b4, 0x454d2737, 1]),
        string("EQ2"),
        long(6),
        string("pk"),
        string("si"),
        string("h"),
    ]
    .concat();
    assert_eq!(
        out[0]["requests"][WIDGET],
        json!([
            request(5, plain.clone(), "d1"),
            request(6, words(&[0x16d8cf0b, 1]), "d2"),
            request(7, signing, "d3"),
            request(8, transaction, "d4"),
            request(9, plain.clone(), "d5"),
            request(10, plain.clone(), "d6"),
            request(11, plain.clone(), "d7"),
            request(12, plain, "d8")
        ])
    );
}
