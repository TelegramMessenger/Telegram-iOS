use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ADMIN: &str = "messages.editChatAdmin";
const GET: &str = "channels.getParticipant";
const EDIT: &str = "channels.editAdmin";
const BAN: &str = "channels.editBanned";
const ONLINES: &str = "messages.getOnlines";
const SUGGEST: &str = "users.suggestBirthday";
const JOIN: &str = "channels.joinChannel";
const PHOTO: &str = "photos.uploadContactProfilePhoto";
const TRUE: u32 = 0x997275b5;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn updates_with(chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[0, 0]),
    ])
}
fn channel() -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0]),
        long(500),
        long(2500),
        words(&[0x00004301, 0x37c1011c, 1]),
    ])
}
fn input_channel() -> Bytes {
    join(&[words(&[0xf35aec28]), long(500), long(2500)])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}
fn peer_user(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn input_peer_channel() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(500), long(2500)])
}
fn wrapped(participant: Bytes) -> Bytes {
    join(&[words(&[0xdfb80317]), participant, vector(&[]), vector(&[])])
}
fn reply(bytes: Bytes) -> Value {
    json!({"bytes": bytes})
}
fn failure(name: &str) -> Value {
    json!({"error": name})
}
fn updates() -> Value {
    reply(updates_with(&[]))
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods = [ADMIN, GET, EDIT, BAN, ONLINES, SUGGEST, JOIN, PHOTO];
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_small_flows", &[input])[0].clone()
}

fn requests(result: &Value, method: &str, expected: &[Bytes]) {
    assert_eq!(result["requests"][method], json!(expected), "{method}");
}

fn done() -> Value {
    json!(["done"])
}

#[test]
fn group_admin_changes_without_a_cached_roster_leave_it_absent() {
    let result = run(
        json!({(ADMIN): [reply(words(&[TRUE])), reply(words(&[TRUE]))]}),
        json!([
            ["user", [0, 11]],
            ["group", [1, 600]],
            ["addAdmin", [1, 600], [0, 11]],
            ["cached", [1, 600]],
            ["removeAdmin", [1, 600], [0, 11]],
            ["cached", [1, 600]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([["value", "done"], null, ["value", "done"], null])
    );
    let request = |is_admin: u32| {
        join(&[
            words(&[0xa85bd1c2]),
            long(600),
            input_user(11),
            words(&[is_admin]),
        ])
    };
    requests(&result, ADMIN, &[request(TRUE), request(0xbc799737)]);
}

#[test]
fn removing_admin_rights_from_an_outsider_renders_a_plain_member() {
    let result = run(
        json!({(GET): [failure("USER_NOT_PARTICIPANT")], (EDIT): [updates()]}),
        json!([
            ["user", [0, 11]],
            ["presence", [0, 11], 700],
            ["channel", [2, 500], {}],
            ["cache", [2, 500], {"admins": 2, "members": 3, "banned": 0, "kicked": 0}],
            ["dropAdminRights", [2, 500], [0, 11]],
            ["counts", [2, 500]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [
                [
                    null,
                    [
                        ["member", [0, 11], "now", null, null],
                        [0, 11],
                        [[0, 11]],
                        [[0, 11]]
                    ]
                ],
                "done"
            ],
            [3, 2, 0, 0]
        ])
    );
    requests(
        &result,
        EDIT,
        &[join(&[
            words(&[0x9a98ad68, 0]),
            input_channel(),
            input_user(11),
            words(&[0x5fb224d5, 0]),
        ])],
    );
}

#[test]
fn banning_updates_counts_for_an_outside_bot_and_for_the_creator() {
    let creator = wrapped(join(&[
        words(&[0x2fe601d3, 0]),
        long(14),
        words(&[0x5fb224d5, 2]),
    ]));
    let result = run(
        json!({
            (GET): [failure("USER_NOT_PARTICIPANT"), reply(creator)],
            (BAN): [updates(), updates()]
        }),
        json!([
            ["user", [0, 1000]],
            ["user", [0, 12], true],
            ["user", [0, 14]],
            ["channel", [2, 500], {}],
            ["cache", [2, 500], {"admins": 2, "members": 3, "banned": 0, "kicked": 0}],
            ["ban", [2, 500], [0, 12], 0],
            ["counts", [2, 500]],
            ["ban", [2, 500], [0, 14], 10],
            ["counts", [2, 500]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [
                [
                    null,
                    [
                        ["member", [0, 12], "now", null, null],
                        [0, 12],
                        [[0, 12]],
                        []
                    ],
                    true
                ],
                "done"
            ],
            [4, 2, 0, 0],
            [
                [
                    ["creator", [0, 14]],
                    [
                        [
                            "member",
                            [0, 14],
                            "now",
                            null,
                            [10, 0, [0, 1000], "now", false]
                        ],
                        [0, 14],
                        [[0, 14], [0, 1000]],
                        []
                    ],
                    true
                ],
                "done"
            ],
            [5, 2, 1, 0]
        ])
    );
    let request = |user: i64, flags: u32| {
        join(&[
            words(&[0x96e6cd81]),
            input_channel(),
            peer_user(user),
            words(&[0x9f120418, flags, 0]),
        ])
    };
    requests(&result, BAN, &[request(12, 0), request(14, 8)]);
}

#[test]
fn a_member_that_cannot_be_named_is_not_removed() {
    let result = run(
        json!({}),
        json!([
            ["user", [0, 1000]],
            ["channel", [2, 500], {}],
            ["channel", [2, 501], {"noHash": true}],
            ["removeMember", [2, 500], [2, 501]]
        ]),
    );
    assert_eq!(result["trace"], json!([["error generic"]]));
    requests(&result, BAN, &[]);
}

#[test]
fn recently_searched_peers_show_presence_unread_and_member_counts() {
    let result = run(
        json!({}),
        json!([
            ["user", [0, 5]],
            ["presence", [0, 5], 900],
            ["secret", [3, 7], [0, 5]],
            ["channel", [2, 20], {"left": true}],
            ["cache", [2, 20], {"members": 4}],
            ["channel", [2, 30], {"monoforum": [2, 20]}],
            ["channel", [2, 40], {"monoforum": [2, 50]}],
            ["cache", [2, 40], {"members": 9}],
            ["channel", [2, 50], {}],
            ["unread", [2, 20], 3],
            ["unread", [2, 30], 2],
            ["searched", [3, 7]],
            ["searched", [2, 20]],
            ["searched", [2, 30]],
            ["searched", [2, 40]],
            ["recent"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([[
            [[2, 40], null, 0, null],
            [[2, 30], null, 2, 4],
            [[2, 20], null, 0, 4],
            [[3, 7], 900, 0, null]
        ]])
    );
}

#[test]
fn online_member_count_falls_back_to_zero() {
    let result = run(
        json!({(ONLINES): [reply(words(&[0xf041e250, 12])), failure("CHANNEL_PRIVATE")]}),
        json!([
            ["onlines", [2, 500]],
            ["channel", [2, 500], {}],
            ["onlines", [2, 500]],
            ["onlines", [2, 500]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([[0, "done"], [12, "done"], [0, "done"]])
    );
    let request = join(&[words(&[0x6e2be050]), input_peer_channel()]);
    requests(&result, ONLINES, &[request.clone(), request]);
}

#[test]
fn suggesting_a_birthday_needs_a_user_and_reports_refusals() {
    let result = run(
        json!({(SUGGEST): [updates(), failure("BIRTHDAY_INVALID")]}),
        json!([
            ["group", [1, 600]],
            ["user", [0, 11]],
            ["suggest", [1, 600], [3, 4, 1990]],
            ["suggest", [0, 11], [3, 4, 1990]],
            ["suggest", [0, 11], [5, 6, null]]
        ]),
    );
    assert_eq!(result["trace"], json!([done(), done(), ["error generic"]]));
    let request = |birthday: &[u32]| join(&[words(&[0xfc533372]), input_user(11), words(birthday)]);
    requests(
        &result,
        SUGGEST,
        &[
            request(&[0x6c8e1e06, 1, 3, 4, 1990]),
            request(&[0x6c8e1e06, 0, 5, 6]),
        ],
    );
}

#[test]
fn joining_before_the_own_user_is_stored_reports_no_participant() {
    let joined = join(&[words(&[0x445663a7]), updates_with(&[channel()])]);
    let own = wrapped(join(&[
        words(&[0xa9478a1a, 0]),
        long(1000),
        long(14),
        words(&[42]),
    ]));
    let result = run(
        json!({(JOIN): [reply(joined)], (GET): [reply(own)]}),
        json!([["channel", [2, 500], {"left": true}], ["join", [2, 500]]]),
    );
    assert_eq!(result["trace"], json!([[["joined", null], "done"]]));
    requests(
        &result,
        JOIN,
        &[join(&[words(&[0x416cb50c, 0]), input_channel()])],
    );
}

#[test]
fn a_refused_contact_photo_removal_fails_generically() {
    let result = run(
        json!({(PHOTO): [failure("PHOTO_INVALID")]}),
        json!([["user", [0, 11]], ["contactPhoto", [0, 11]]]),
    );
    assert_eq!(result["trace"], json!([["error generic"]]));
    requests(
        &result,
        PHOTO,
        &[join(&[words(&[0xe14c4a71, 16]), input_user(11)])],
    );
}

#[test]
fn a_local_news_choice_expires_after_ten_seconds() {
    let result = run(
        json!({}),
        json!([[
            "news",
            [
                ["read", 1, 100],
                ["record", 1, true, 100],
                ["read", 1, 105],
                ["read", 2, 105],
                ["read", 1, 110],
                ["read", 1, 105],
                ["record", 1, false, 200],
                ["read", 1, 209]
            ]
        ]]),
    );
    assert_eq!(
        result["trace"],
        json!([[null, true, null, null, null, false]])
    );
}

#[test]
fn small_public_values_compare_by_their_contents() {
    let result = run(json!({}), json!([["equality"]]));
    assert_eq!(
        result["trace"],
        json!([{
            "participant": [true, false, false],
            "inactive": [true, false, false, false],
            "exceptions": [true, false],
            "birthday": [true, true, false, false, false],
            "logEntry": [true, false, true, false, true, false]
        }])
    );
}
