use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TITLE: &str = "channels.editTitle";
const COLOR: &str = "channels.updateColor";
const ADD: &str = "contacts.addContact";
const SEARCH: &str = "messages.search";
const SPONSORED: &str = "contacts.getSponsoredPeers";
const FOUND: &str = "contacts.search";
const ASSIGN: &str = "fragment.assignUsername";
const CALL: &str = "phone.getGroupCall";
const RECOMMENDED: &str = "channels.getChannelRecommendations";
const APPS: &str = "bots.getPopularAppBots";
const DH: &str = "messages.getDhConfig";
const ENCRYPT: &str = "messages.requestEncryption";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn tl_bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let n = data.len();
        vec![254, n as u8, (n >> 8) as u8, (n >> 16) as u8]
    };
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn hex_bytes(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn bot(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3 | (1 << 14), 0]),
        long(id),
        long(id + 1000),
        text("B"),
        words(&[1]),
    ])
}
fn channel(id: i64, flags: u32, count: Option<u32>) -> Bytes {
    let mut data = join(&[
        words(&[
            0x7ad15240,
            flags | (1 << 13) | if count.is_some() { 1 << 17 } else { 0 },
            0,
        ]),
        long(id),
        long(id + 2000),
        text("C"),
        words(&[0x37c1011c, 1]),
    ]);
    if let Some(count) = count {
        data.extend(words(&[count]));
    }
    data
}
fn group(id: i64, migrated_to: Option<i64>) -> Bytes {
    let mut data = join(&[
        words(&[0x41cbf256, if migrated_to.is_some() { 1 << 6 } else { 0 }]),
        long(id),
        text("G"),
        words(&[0x37c1011c, 3, 1, 1]),
    ]);
    if let Some(target) = migrated_to {
        data.extend(words(&[0xf35aec28]));
        data.extend(long(target));
        data.extend(long(target + 2000));
    }
    data
}
fn peer(constructor: u32, id: i64) -> Bytes {
    join(&[words(&[constructor]), long(id)])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(id + 2000)])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}
fn reply(bytes: Bytes) -> Value {
    json!({"bytes": bytes})
}
fn failure(name: &str) -> Value {
    json!({"error": name})
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods = [
        TITLE,
        COLOR,
        ADD,
        SEARCH,
        SPONSORED,
        FOUND,
        ASSIGN,
        CALL,
        RECOMMENDED,
        APPS,
        DH,
        ENCRYPT,
    ];
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_small_replies", &[input])[0].clone()
}

fn requests(result: &Value, method: &str, expected: &[Bytes]) {
    assert_eq!(result["requests"][method], json!(expected), "{method}");
}

#[test]
fn a_refused_title_and_an_unparsed_color_answer() {
    let result = run(
        json!({
            (TITLE): [failure("CHAT_ADMIN_REQUIRED")],
            (COLOR): [reply(words(&[0xe317af7e])), reply(words(&[0xe317af7e]))]
        }),
        json!([
            ["channel", [2, 500]],
            ["title", [2, 500], "New"],
            ["color", [2, 500], 3]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([["error generic"], ["value", "done"]])
    );
    requests(
        &result,
        TITLE,
        &[join(&[
            words(&[0x566decd0]),
            input_channel(500),
            text("New"),
        ])],
    );
    requests(
        &result,
        COLOR,
        &[
            join(&[words(&[0xd8aa3671, 4]), input_channel(500), words(&[3])]),
            join(&[words(&[0xd8aa3671, 2]), input_channel(500)]),
        ],
    );
}

#[test]
fn adding_a_contact_takes_users_from_combined_updates_only() {
    let combined = join(&[
        words(&[0x725b04c3]),
        vector(&[]),
        vector(&[user(11, "Ann")]),
        vector(&[]),
        words(&[0, 0, 0]),
    ]);
    let result = run(
        json!({(ADD): [reply(combined), reply(words(&[0xe317af7e]))]}),
        json!([
            ["user", [0, 11]],
            ["user", [0, 12]],
            ["addContact", [0, 11]],
            ["contact", [0, 11]],
            ["addContact", [0, 12]],
            ["contact", [0, 12]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([["done"], ["Ann", true], ["done"], ["U", true]])
    );
    let request = |id: i64| {
        join(&[
            words(&[0xd9ba2e54, 0]),
            input_user(id),
            text("F"),
            text("L"),
            text("123"),
        ])
    };
    requests(&result, ADD, &[request(11), request(12)]);
}

#[test]
fn group_photo_history_is_read_from_service_messages_with_their_chats() {
    let photo = join(&[
        words(&[0xfb197a65, 0]),
        long(70),
        long(71),
        text("r"),
        words(&[1000]),
        vector(&[join(&[
            words(&[0x75c78e60]),
            text("s"),
            words(&[90, 80, 1234]),
        ])]),
        words(&[2]),
    ]);
    let message = join(&[
        words(&[0x7a800e0a, 0, 5]),
        peer(0x36c6019a, 60),
        words(&[2000, 0x7fcb13a8]),
        photo,
    ]);
    let found = join(&[
        words(&[0x1d73e7ea]),
        vector(&[message]),
        vector(&[]),
        vector(&[group(60, None)]),
        vector(&[user(11, "Ann")]),
    ]);
    let result = run(
        json!({(SEARCH): [reply(found)]}),
        json!([["group", [1, 60]], ["photos", [1, 60]]]),
    );
    assert_eq!(result["trace"], json!([[[70, 2000, 0, 1, 5]]]));
    let request = join(&[
        words(&[0x29ee847a, 0, 0x35a95cb9]),
        long(60),
        text(""),
        words(&[0x3a20ecb8, 0, 0, 0, 0, 1000, 0, 0, 0, 0]),
    ]);
    requests(&result, SEARCH, &[request]);
}

#[test]
fn sponsored_peers_ignore_chats_that_are_not_channels() {
    let answer = join(&[
        words(&[0xeb032884]),
        vector(&[]),
        vector(&[group(60, None)]),
        vector(&[]),
    ]);
    let result = run(
        json!({(SPONSORED): [reply(answer)]}),
        json!([["adPeers", "gr"], ["title", [1, 60]]]),
    );
    assert_eq!(result["trace"], json!([[0, "done"]]));
    requests(
        &result,
        SPONSORED,
        &[join(&[words(&[0xb6c8c393]), text("gr")])],
    );
}

#[test]
fn remote_search_drops_migrated_groups_and_filters_by_scope() {
    let found = join(&[
        words(&[0xb3134d9d]),
        vector(&[
            peer(0x36c6019a, 61),
            peer(0x36c6019a, 60),
            peer(0x59511722, 40),
            peer(0xa2a5371e, 50),
            peer(0xa2a5371e, 51),
        ]),
        vector(&[
            peer(0x59511722, 41),
            peer(0xa2a5371e, 50),
            peer(0xa2a5371e, 51),
            peer(0x36c6019a, 60),
            peer(0x36c6019a, 61),
        ]),
        vector(&[
            channel(50, 1 << 5, Some(9)),
            channel(51, 1 << 8, None),
            group(60, None),
            group(61, Some(51)),
        ]),
        vector(&[bot(40), user(41, "Bo")]),
    ]);
    let scopes = [
        "everywhere",
        "channels",
        "groups",
        "privateChats",
        "bots",
        "posts",
    ];
    let result = run(
        json!({(FOUND): scopes.map(|_| reply(found.clone()))}),
        json!(scopes.map(|scope| json!(["search", scope]))),
    );
    let broadcast = json!([[2, 50], 9]);
    let supergroup = json!([[2, 51], null]);
    let basic = json!([[1, 60], null]);
    let robot = json!([[0, 40], null]);
    let person = json!([[0, 41], null]);
    assert_eq!(
        result["trace"],
        json!([
            [
                [basic, robot, broadcast, supergroup],
                [person, broadcast, supergroup, basic]
            ],
            [[broadcast], [broadcast]],
            [[basic, supergroup], [supergroup, basic]],
            [[robot], [person]],
            [[robot], []],
            [[], []]
        ])
    );
    let request = |flags: u32| join(&[words(&[0x05f58d0f, flags]), text("qq"), words(&[20])]);
    requests(&result, FOUND, &[0, 1, 0, 0, 2, 0].map(request));
}

#[test]
fn assigning_a_username_away_from_every_peer_reloads_nothing() {
    let result = run(
        json!({(ASSIGN): [reply(words(&[0x5097fa34]))]}),
        json!([["assign", "gift"]]),
    );
    assert_eq!(result["trace"], json!([["assigned", "done"]]));
    requests(
        &result,
        ASSIGN,
        &[join(&[words(&[0x62c97de4, 0]), text("gift")])],
    );
}

#[test]
fn call_link_members_come_from_the_top_participants() {
    let participant = |id: i64| {
        join(&[
            words(&[0x2a3dc7ac, 0]),
            peer(0x59511722, id),
            words(&[10, 1]),
        ])
    };
    let call = join(&[
        words(&[0x9e727aad, 0xefb2b617, 0]),
        long(30),
        long(31),
        words(&[2, 5, 1]),
        vector(&[participant(1000), participant(7)]),
        text(""),
        vector(&[]),
        vector(&[user(1000, "Me"), user(7, "Gu")]),
    ]);
    let result = run(
        json!({(CALL): [reply(call.clone()), reply(call)]}),
        json!([["callLink", "live"], ["callInvite", [0, 5], 44]]),
    );
    assert_eq!(
        result["trace"],
        json!([[[[0, 1000], [0, 7]], "done"], [[[0, 7]], "done"]])
    );
}

#[test]
fn recommendation_caches_without_timestamps_or_entries_are_refreshed() {
    let empty = join(&[words(&[0x64ff9fd5]), vector(&[])]);
    let result = run(
        json!({
            (RECOMMENDED): [reply(empty)],
            (APPS): [failure("X")]
        }),
        json!([
            ["channel", [2, 500]],
            ["recommended", [2, 500]],
            ["cacheRecommended", [2, 500], []],
            ["recommended", [2, 500]],
            ["recommended", null],
            ["refreshGlobal"],
            ["recommended", null],
            ["cacheApps", [[0, 9]]],
            ["refreshApps"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([null, null, null, ["done"], [0, 0, false], "sent"])
    );
    requests(&result, RECOMMENDED, &[words(&[0x25a71742, 0])]);
    requests(
        &result,
        APPS,
        &[join(&[words(&[0xc2510192]), text(""), words(&[100])])],
    );
}

#[test]
fn a_secret_chat_is_refused_when_the_shared_value_is_unsafe() {
    let prime = hex_bytes(concat!(
        "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d2",
        "2530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc97465129693284",
        "54f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a69581",
        "1051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d",
        "169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850c",
        "e929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b"
    ));
    let config = join(&[
        words(&[0x2c221edd, 3]),
        tl_bytes(&prime),
        words(&[1]),
        vec![0, 0, 0, 0],
    ]);
    let result = run(
        json!({(DH): [reply(config)]}),
        json!([["user", [0, 11]], ["secretChat", [0, 11]]]),
    );
    assert_eq!(result["trace"], json!([["error generic"]]));
    requests(&result, ENCRYPT, &[]);
}

#[test]
fn a_collectible_status_without_artwork_is_refused() {
    let result = run(
        json!({}),
        json!([["user", [0, 11]], ["giftStatus", [0, 11]]]),
    );
    assert_eq!(result["trace"], json!([["error generic"]]));
}
