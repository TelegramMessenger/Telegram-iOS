use crate::common::batch;
use serde_json::{json, Value};

const LIVE: i32 = 2_000_000_000;

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn text(value: &str) -> Vec<u8> {
    data(value.as_bytes())
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn chat(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x41cbf256,
        &[
            int(0),
            long(id),
            text(title),
            tl(0x37c1011c, &[]),
            int(2),
            int(100),
            int(1),
        ],
    )
}

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn updates_at(date: i32, items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(date), int(0)],
    ))
}

fn updates(items: &[Vec<u8>]) -> String {
    updates_at(LIVE, items)
}

fn typing() -> Vec<u8> {
    tl(0x16bf744e, &[])
}

fn speaking() -> Vec<u8> {
    tl(0xd92c2285, &[])
}

fn entities_text(value: &str) -> Vec<u8> {
    tl(0x751f3146, &[text(value), list(&[])])
}

fn text_draft(flags: i32, id: i64, value: &str) -> Vec<u8> {
    tl(0x3630b85a, &[int(flags), long(id), entities_text(value)])
}

fn rich_draft(flags: i32, id: i64) -> Vec<u8> {
    tl(
        0x52564893,
        &[
            int(flags),
            long(id),
            tl(0xbaf39d8b, &[int(0), list(&[]), list(&[]), list(&[])]),
        ],
    )
}

fn stop_draft(id: i64) -> Vec<u8> {
    tl(0xfbf902b0, &[long(id)])
}

fn user_typing(id: i64, topic: Option<i32>, action: Vec<u8>) -> Vec<u8> {
    let mut parts = vec![int(topic.is_some() as i32), long(id)];
    if let Some(topic) = topic {
        parts.push(int(topic));
    }
    parts.push(action);
    tl(0x2a17bf5c, &parts)
}

fn chat_typing(chat: i64, from: i64, action: Vec<u8>) -> Vec<u8> {
    tl(0x83487af0, &[long(chat), peer_user(from), action])
}

fn channel_typing(channel: i64, topic: Option<i32>, from: i64, action: Vec<u8>) -> Vec<u8> {
    let mut parts = vec![int(topic.is_some() as i32), long(channel)];
    if let Some(topic) = topic {
        parts.push(int(topic));
    }
    parts.push(peer_user(from));
    parts.push(action);
    tl(0x8c88c923, &parts)
}

fn input_call(id: i64) -> Vec<u8> {
    tl(0xd8aa840f, &[long(id), long(1)])
}

fn push(wire: &[String]) -> Value {
    json!({"op":"push","wire":wire})
}

fn seeded() -> Vec<Value> {
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann")), hex(user(1002, "Bot"))],"chats":[
            hex(chat(300, "Room")),
            hex(channel(400, "News", 1 << 5)),
            hex(channel(401, "Group", 1 << 8)),
        ]}),
        json!({"op":"include","peers":["u:1001","u:1002","g:300","c:400","c:401"]}),
    ]
}

fn run(mut setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    setup.extend(steps);
    let mut results = batch("linked-sync_replay_events", &[json!({"steps":setup})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

#[test]
fn typing_is_reported_per_space_only_while_the_batch_is_recent() {
    let mut setup = seeded();
    setup.push(json!({"op":"secretChat","peer":"s:77","regular":"u:1001"}));
    let batch = [
        user_typing(1001, None, typing()),
        user_typing(1002, None, speaking()),
        user_typing(1002, Some(5), typing()),
        chat_typing(300, 1001, typing()),
        chat_typing(300, 1002, speaking()),
        channel_typing(401, None, 1001, typing()),
        channel_typing(401, Some(9), 1002, typing()),
        channel_typing(401, None, 1002, speaking()),
        channel_typing(400, None, 1001, typing()),
        tl(0x1710f156, &[int(77)]),
        tl(0x1710f156, &[int(78)]),
    ];
    let results = run(
        setup,
        vec![push(&[updates(&batch)]), push(&[updates_at(1000, &batch)])],
    );
    let speaking_now = "speakingInGroupCall(timestamp: 2000000000)";
    assert_eq!(
        results,
        vec![
            json!({"typing":[
                "c:401 global u:1001 typingText",
                "c:401 thread(9) u:1002 typingText",
                format!("c:401 voiceChat u:1002 {speaking_now}"),
                "g:300 global u:1001 typingText",
                format!("g:300 voiceChat u:1002 {speaking_now}"),
                "s:77 global u:1001 typingText",
                "u:1001 global u:1001 typingText",
                "u:1002 global u:1002 typingText",
                format!("u:1002 voiceChat u:1002 {speaking_now}"),
            ]}),
            json!({}),
        ]
    );
}

#[test]
fn live_drafts_keep_the_latest_update_until_a_stop() {
    let drafts = |peer: &str, thread: Option<i64>| {
        let mut query = json!({"kind":"liveDraft","peer":peer});
        if let Some(thread) = thread {
            query["thread"] = json!(thread);
        }
        query
    };
    let observe = json!({"op":"observe","queries":[
        drafts("u:1001", None),
        drafts("u:1002", None),
        drafts("u:1002", Some(5)),
        drafts("c:401", None),
        drafts("c:401", Some(9)),
    ]});
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[
                user_typing(1001, None, text_draft(1, 51, "he")),
                user_typing(1002, Some(5), rich_draft(3, 52)),
                channel_typing(401, Some(9), 1002, text_draft(2, 53, "topic")),
                channel_typing(401, None, 1001, rich_draft(1, 54)),
            ])]),
            observe.clone(),
            push(&[updates_at(
                LIVE + 1,
                &[
                    user_typing(1001, None, text_draft(1, 51, "hello")),
                    user_typing(1002, Some(5), stop_draft(52)),
                    channel_typing(401, Some(9), 1002, stop_draft(53)),
                ],
            )]),
            observe.clone(),
            push(&[updates_at(
                LIVE + 2,
                &[
                    user_typing(1002, Some(5), text_draft(0, 52, "late")),
                    user_typing(1001, None, stop_draft(99)),
                ],
            )]),
            observe,
        ],
    );
    let draft = |id: i64, author: &str, body: &str, flags: &str, rich: bool| {
        let content = if rich {
            "RichTextMessageAttribute"
        } else {
            "entities:"
        };
        json!({"id":id,"author":author,"text":body,"date":LIVE,"attrs":[format!("draft:{id}:{flags}"), content]})
    };
    let first = draft(
        51,
        "u:1001",
        "he",
        "stop=true:keep=false:stopped=false",
        false,
    );
    let second = draft(
        51,
        "u:1001",
        "hello",
        "stop=true:keep=false:stopped=false",
        false,
    );
    let rich = draft(52, "u:1002", "", "stop=true:keep=true:stopped=false", true);
    let rich_stopped = draft(52, "u:1002", "", "stop=false:keep=true:stopped=true", true);
    let topic = draft(
        53,
        "u:1002",
        "topic",
        "stop=false:keep=true:stopped=false",
        false,
    );
    let topic_stopped = draft(
        53,
        "u:1002",
        "topic",
        "stop=false:keep=true:stopped=true",
        false,
    );
    let stopped = json!([
        second,
        rich_stopped,
        rich_stopped,
        topic_stopped,
        topic_stopped
    ]);
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([first, rich, rich, topic, topic]),
            json!({}),
            stopped.clone(),
            json!({}),
            stopped,
        ]
    );
}

#[test]
fn calls_signaling_and_group_calls_are_handed_to_their_owners() {
    let phone_empty = tl(0xab0f6b1e, &[tl(0x5366c915, &[long(71)])]);
    let phone_discarded = tl(0xab0f6b1e, &[tl(0x50ca4de1, &[int(0), long(72)])]);
    let signaling = tl(0x2661bf09, &[long(72), data(&[1, 2, 3])]);
    let participant = tl(0x2a3dc7ac, &[int(0), peer_user(1001), int(500), int(42)]);
    let participants = tl(0xf2ebdb4e, &[input_call(9), list(&[participant]), int(3)]);
    let slug_participants = tl(
        0xf2ebdb4e,
        &[tl(0xfe06823f, &[text("s")]), list(&[]), int(4)],
    );
    let group_call = |flags: i32, id: i64| {
        let mut parts = vec![int(flags), long(id), long(1), int(4)];
        if flags & (1 << 3) != 0 {
            parts.push(text("Talk"));
        }
        parts.push(int(30));
        parts.push(int(2));
        tl(0xefb2b617, &parts)
    };
    let call_update = |call: Vec<u8>| tl(0x9d2216e0, &[int(2), peer_channel(401), call]);
    let discarded = tl(0x7780bcb4, &[long(9), long(1), int(60)]);
    let chain = tl(
        0xa477288f,
        &[
            input_call(9),
            int(1),
            list(&[data(&[4, 5]), data(&[6])]),
            int(7),
        ],
    );
    let message = tl(
        0x1a8afc7e,
        &[
            int(3),
            int(8),
            peer_user(1001),
            int(600),
            entities_text("hey"),
            long(5),
        ],
    );
    let plain = tl(0xd8326f0d, &[input_call(9), message]);
    let sealed = tl(0xc957a766, &[input_call(9), peer_user(1002), data(&[9, 9])]);
    let slug = tl(0xfe06823f, &[text("s")]);
    let ignored = [
        tl(0xa477288f, &[slug.clone(), int(1), list(&[]), int(1)]),
        tl(0xc957a766, &[slug, peer_user(1002), data(&[1])]),
    ];
    let mut setup = seeded();
    setup.push(json!({"op":"botData","peer":"c:401","bot":"u:1002"}));
    let cached = json!({"op":"observe","queries":[{"kind":"cached","peer":"c:401"}]});
    let results = run(
        setup,
        vec![
            push(&[updates(&[
                phone_empty,
                phone_discarded,
                signaling,
                participants,
                slug_participants,
                call_update(group_call(1 << 1 | 1 << 2 | 1 << 3 | 1 << 9 | 1 << 17, 9)),
                chain,
                plain,
                sealed,
                ignored[0].clone(),
                ignored[1].clone(),
            ])]),
            cached.clone(),
            push(&[updates(&[call_update(discarded)])]),
            cached,
        ],
    );
    let channel = |call: Value| json!([{"channel":true,"status":null,"requests":null,"autoremove":"unknown","theme":null,"bots":["u:1002 old"],"call":call,"minAvailable":null,"migration":null,"slowUntil":null}]);
    assert_eq!(
        results,
        vec![
            json!({
                "calls":["empty 71","discarded 72"],
                "signaling":["72 1.2.3"],
                "groupCalls":[
                    "9 state version=3 count=1 removal=0",
                    "9 call terminated=false muted=true/true messages=true/false/nil title=Talk record=- schedule=- video=true count=4 min=false",
                    "9 blocks 1 4.5|6 7"
                ],
                "groupCallMessages":[
                    "9 plain u:1001 admin=true id=8 hey entities=0 date=600 stars=5",
                    "9 opaque u:1002 9.9"
                ]
            }),
            channel(json!("9 Talk")),
            json!({"groupCalls":["9 call terminated=true muted=false/false messages=false/false/nil title=- record=- schedule=- video=false count=- min=false"]}),
            channel(Value::Null),
        ]
    );
}

#[test]
fn stories_payments_and_wallet_updates_surface_as_events() {
    let stars = |amount: Vec<u8>| tl(0x4e80a379, &[amount]);
    let revenue = tl(
        0xa584b019,
        &[
            peer_channel(400),
            tl(
                0xfebe5491,
                &[
                    int(1),
                    tl(0xbbb6b4a3, &[long(1), int(0)]),
                    tl(0xbbb6b4a3, &[long(2), int(0)]),
                    tl(0xbbb6b4a3, &[long(3), int(0)]),
                ],
            ),
        ],
    );
    let privacy = |value: Vec<u8>| tl(0x8b725fce, &[value]);
    let through = |input: Vec<u8>| privacy(tl(0xdc6cfcf0, &[input]));
    let transaction = tl(0xb1434d4a, &[int(0), text("hash")]);
    let gasless = tl(
        0xa8ae1cac,
        &[int(1), int(2), int(3), long(4), text("relay")],
    );
    let session = tl(
        0x50a38e0e,
        &[tl(
            0x126556c6,
            &[int(1), long(12), text("dapp"), data(&[1]), int(900)],
        )],
    );
    let disconnect = tl(0xd1ee8199, &[list(&[long(12), long(13)])]);
    let wallet = tl(0x6ac3f2aa, &[tl(0x9cb9b2ec, &[int(0)])]);
    let finished = tl(
        0x48e246c2,
        &[
            long(61),
            tl(0x972dabbf, &[int(0), int(100), int(200), long(50)]),
        ],
    );
    let unchanged = tl(0x48e246c2, &[long(62), tl(0xfe333952, &[])]);
    let mine = tl(0xdc58f31e, &[long(61), tl(0x2eeed1c4, &[int(0), int(2)])]);
    let dice = tl(
        0xfb9c547a,
        &[tl(
            0x44e56023,
            &[int(0), text("g"), long(5), int(2), list(&[int(1), int(2)])],
        )],
    );
    let story_deleted = tl(0x75b3b798, &[peer_user(1001), tl(0x51e6ee4f, &[int(3)])]);
    let story_skipped = tl(
        0x75b3b798,
        &[
            peer_user(1001),
            tl(0xffadc913, &[int(0), int(4), int(LIVE), int(LIVE + 100)]),
        ],
    );
    let read_stories = tl(0xf74e932b, &[peer_user(1001), int(6)]);
    let read_older = tl(0xf74e932b, &[peer_user(1001), int(2)]);
    let stealth = tl(0x2c084dc1, &[tl(0x712e27fd, &[int(3), int(10), int(20)])]);
    let reacted = tl(
        0x7d627683,
        &[peer_user(1001), int(4), tl(0x1b2286b8, &[text("x")])],
    );
    let privacy_query = json!({"op":"observe","queries":[{"kind":"starsPrivacy"}]});
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[
                stars(tl(0xbbb6b4a3, &[long(25), int(5)])),
                stars(tl(0x74aee3e0, &[long(77)])),
                revenue,
                transaction,
                gasless,
                session,
                disconnect,
                wallet,
                finished,
                unchanged,
                mine,
                dice,
                story_deleted,
                story_skipped,
                read_stories,
                stealth,
                reacted,
                privacy(tl(0x206ad49e, &[])),
            ])]),
            privacy_query.clone(),
            push(&[updates(&[
                read_older,
                tl(0xfb9c547a, &[tl(0x59e65335, &[])]),
                privacy(tl(0x1f0c1ad9, &[])),
            ])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(0x27bcbbfc, &[long(400), long(7)]))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(0x35a95cb9, &[long(300)]))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(0xdde8a54c, &[long(1001), long(9)]))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(0x7da07ec9, &[]))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(0x7f3b18ea, &[]))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(
                0xbd2a0840,
                &[tl(0x7da07ec9, &[]), int(1), long(400)],
            ))])]),
            privacy_query.clone(),
            push(&[updates(&[through(tl(
                0xa87b0a1c,
                &[tl(0x7da07ec9, &[]), int(1), long(1002)],
            ))])]),
            privacy_query,
        ],
    );
    let privacy = |value: &str| json!([value]);
    assert_eq!(
        results,
        vec![
            json!({
                "stars":["u:1000 25.5"],
                "ton":["u:1000 77.0"],
                "revenue":["c:400 current=1 available=2 overall=3 withdraw=true"],
                "walletTransfers":[
                    "sentTransaction(WalletSentTransfer(gasless: false, msgHash: \"hash\"), nil)",
                    "gaslessInfo(WalletGaslessInfo(available: true, left: 2, resetAt: 3, minAmount: 4, relayerAddress: \"relay\"))"
                ],
                "tonConnect":[
                    "session(WalletTonConnectSession(flags: 1, id: 12, dappClientId: \"dapp\", clientId: nil, nonce: 1 bytes, manifest: nil, manifestError: nil, date: 900))",
                    "pendingDisconnect(sessionIds: [12, 13])"
                ],
                "walletState":true,
                "auctions":[61],
                "myAuctions":["61 - 2"],
                "emojiGame":"available(EmojiGameInfo.Info(gameHash: \"g\", previousStake: 5, currentStreak: 2, parameters: [1, 2], playsLeft: nil))",
                "stories":["deleted u:1001 3","added u:1001 4","read u:1001 6","reaction u:1001 4 builtin(\"x\")"]
            }),
            privacy("default"),
            json!({"emojiGame":"unavailable","stories":["read u:1001 2"]}),
            privacy("anonymous"),
            json!({}),
            privacy("c:400"),
            json!({}),
            privacy("g:300"),
            json!({}),
            privacy("u:1001"),
            json!({}),
            privacy("u:1000"),
            json!({}),
            privacy("u:1000"),
            json!({}),
            privacy("c:400"),
            json!({}),
            privacy("u:1002"),
        ]
    );
}

#[test]
fn account_wide_notices_and_bot_changes_update_cached_data() {
    let command = |name: &str| tl(0x9852d6d2, &[int(0), text(name), text("Does")]);
    let commands =
        |peer: Vec<u8>, name: &str| tl(0x4d712f2e, &[peer, long(1002), list(&[command(name)])]);
    let button = tl(
        0x14b85813,
        &[
            long(1002),
            tl(0xc7b57ce6, &[text("Open"), text("https://a.b")]),
        ],
    );
    let peer_chat = tl(0x36c6019a, &[long(300)]);
    let notices = [
        tl(0x17b7a20b, &[]),
        tl(0x1592b79d, &[long(81)]),
        tl(
            0xbdac7e70,
            &[peer_channel(401), long(82), tl(0xae152a69, &[])],
        ),
        tl(0xa229dd06, &[]),
        tl(0x46560264, &[text("de")]),
        tl(
            0x56022f4d,
            &[tl(0xf385c1f6, &[text("de"), int(1), int(2), list(&[])])],
        ),
        tl(
            0x8216fba3,
            &[tl(
                0xa00e67d6,
                &[int(0), long(5), long(6), text("slug"), text("Theme")],
            )],
        ),
        tl(
            0x8951abef,
            &[int(1), long(91), int(900), text("Mac"), text("Here")],
        ),
        tl(0xb22083a6, &[int(1), long(1002)]),
        tl(0xc39a2ade, &[int(1)]),
        tl(
            0x140502d1,
            &[
                int(1),
                tl(0x997275b5, &[]),
                tl(
                    0x933ca597,
                    &[int(0), text("a.b"), text("https://a.b"), text("A")],
                ),
            ],
        ),
    ];
    let mut setup = seeded();
    setup.push(json!({"op":"botData","peer":"u:1002","bot":"u:1002"}));
    setup.push(json!({"op":"botData","peer":"g:300","bot":"u:1002"}));
    setup.push(json!({"op":"botData","peer":"c:401","bot":"u:1002"}));
    let observe = json!({"op":"observe","queries":[
        {"kind":"cached","peer":"u:1002"},
        {"kind":"cached","peer":"g:300"},
        {"kind":"cached","peer":"c:401"},
        {"kind":"preferences","key":49,"type":"web"},
    ]});
    let mut batch = vec![
        commands(peer_user(1002), "user"),
        commands(peer_chat, "group"),
        commands(peer_channel(401), "channel"),
        commands(peer_user(1001), "none"),
        button,
    ];
    batch.extend(notices);
    let exception = |flags: i32, value: Option<u32>| {
        let mut parts = vec![int(flags)];
        if let Some(value) = value {
            parts.push(tl(value, &[]));
        }
        parts.push(tl(
            0x933ca597,
            &[int(0), text("a.b"), text("https://a.b"), text("A")],
        ));
        tl(0x140502d1, &parts)
    };
    let results = run(
        setup,
        vec![
            push(&[updates(&batch)]),
            observe.clone(),
            push(&[updates(&[
                exception(1, Some(0xbc799737)),
                tl(0xc39a2ade, &[int(0)]),
            ])]),
            observe.clone(),
            push(&[updates(&[exception(0, None)])]),
            observe.clone(),
            push(&[updates(&[exception(2, None)])]),
            observe,
        ],
    );
    let cached = |web: &str| {
        json!([
            {"user":true,"blocked":false,"stories":false,"theme":null,"wallpaper":null,"autoremove":"unknown","status":null,"flags":0,"commands":["user:Does"],"menu":"webView(text: \"Open\", url: \"https://a.b\")"},
            {"group":true,"participants":null,"version":null,"status":null,"requests":null,"autoremove":"unknown","theme":null,"bots":["u:1002 group"],"call":null},
            {"channel":true,"status":null,"requests":null,"autoremove":"unknown","theme":null,"bots":["u:1002 channel"],"call":null,"minAvailable":null,"migration":null,"slowUntil":null},
            web
        ])
    };
    let settings = |open: bool, external: &str, in_app: &str| {
        format!("AccountWebBrowserSettings(openExternalBrowser: {open}, externalExceptions: [{external}], inAppExceptions: [{in_app}], hash: 0)")
    };
    let site = "AccountWebBrowserException(domain: \"a.b\", url: \"https://a.b\", title: \"A\", favicon: nil)";
    assert_eq!(
        results,
        vec![
            json!({"config":true}),
            cached(&settings(true, site, "")),
            json!({}),
            cached(&settings(false, site, site)),
            json!({}),
            cached(&settings(false, site, site)),
            json!({}),
            cached(&settings(false, "", "")),
        ]
    );
}
