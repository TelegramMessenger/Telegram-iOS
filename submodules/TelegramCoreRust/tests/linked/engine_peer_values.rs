use serde_json::{json, Value};

const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const CHECK: &str = "bots.checkUsername";
const SECRET: &str = "messages.reportEncryptedSpam";
const SPAM: &str = "messages.reportSpam";
const NOT_SPAM: &str = "messages.reportNotSpam";
const FULL: &str = "users.getFullUser";

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn bool_reply(value: u32) -> Value {
    json!({"bytes": words(&[value])})
}

fn failure(name: &str) -> Value {
    json!({"error": name})
}

fn input(constructor: u32, id: i64) -> Vec<u8> {
    [words(&[constructor]), long(id), long(id + 1000)].concat()
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods = [CHECK, SECRET, SPAM, NOT_SPAM, FULL];
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_peer_values", &[input])[0].clone()
}

#[test]
fn invite_and_command_values_compare_by_their_visible_fields() {
    let result = run(
        json!({}),
        json!([
            [
                "forbidden",
                [
                    [5, true, false],
                    [5, true, false],
                    [6, true, false],
                    [5, false, false],
                    [5, true, true]
                ]
            ],
            ["commands", [[5, "a"], [5, "a"], [6, "a"], [5, "b"]]],
            ["webView"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [
                [true, true],
                [true, true],
                [false, true],
                [false, true],
                [false, true]
            ],
            [[true, true, false, false], 3, true, false],
            ["approved", "declined", "queued", ["webView", "u"]]
        ])
    );
}

#[test]
fn bot_username_errors_are_classified_by_keyword() {
    let errors = [
        "USERNAME_OCCUPIED",
        "USERNAME_PURCHASE_AVAILABLE",
        "USERNAME_SUFFIX_MISSING",
        "USERNAME_SUFFIX_LIMIT_3",
        "usernames_too_many",
        "SUFFIX_PREMIUM_REQUIRED",
        "BOT_LIMIT",
        "PREMIUM_ACCOUNT_REQUIRED",
        "USERNAME_INVALID",
    ];
    let mut replies = vec![bool_reply(TRUE), bool_reply(FALSE)];
    replies.extend(errors.iter().map(|name| failure(name)));
    let mut actions = vec![json!(["usernameErrors", errors])];
    actions.extend((0..replies.len()).map(|_| json!(["botUsername", "ab"])));
    let count = replies.len();
    let result = run(json!({(CHECK): replies}), Value::Array(actions));
    assert_eq!(
        result["trace"][0],
        json!([
            "occupied",
            "purchase",
            "suffix",
            ["limit", 3],
            ["limit", null],
            "premium",
            null,
            "premium",
            null
        ])
    );
    let outcomes = [
        json!("available"),
        json!("taken"),
        json!("taken"),
        json!("purchase"),
        json!("suffix"),
        json!(["limit", 3]),
        json!(["limit", null]),
        json!("premium"),
        json!("invalid"),
        json!("premium"),
        json!("invalid"),
    ];
    let expected: Vec<_> = outcomes
        .iter()
        .map(|value| json!([value, "done"]))
        .collect();
    assert_eq!(result["trace"].as_array().unwrap()[1..], expected[..]);
    let request = [words(&[0xe3ac4c61, 0]), text("ab")].concat();
    assert_eq!(result["requests"][CHECK], json!(vec![request; count]));
}

#[test]
fn reporting_a_secret_chat_hides_the_bar_in_whatever_details_it_has() {
    let shown = json!({"flags": 2});
    let result = run(
        json!({(SECRET): [
            bool_reply(TRUE), bool_reply(TRUE), bool_reply(TRUE), bool_reply(TRUE), bool_reply(TRUE), failure("X")
        ]}),
        json!([
            ["user", [0, 5]],
            ["secret", [3, 7], [0, 5]],
            ["cache", [3, 7], "user", shown],
            ["report", [3, 7]],
            ["read", [3, 7]],
            ["cache", [3, 7], "group", shown],
            ["report", [3, 7]],
            ["read", [3, 7]],
            ["cache", [3, 7], "channel", shown],
            ["report", [3, 7]],
            ["read", [3, 7]],
            ["cache", [3, 7], "secret", shown],
            ["report", [3, 7]],
            ["read", [3, 7]],
            ["cache", [3, 7], "user", null],
            ["report", [3, 7]],
            ["read", [3, 7]],
            ["cache", [3, 7], "user", shown],
            ["report", [3, 7]],
            ["read", [3, 7]]
        ]),
    );
    let reported = json!(["value", "done"]);
    assert_eq!(
        result["trace"],
        json!([
            reported,
            ["user", 0],
            reported,
            ["group", 0],
            reported,
            ["channel", 0],
            reported,
            ["secret"],
            reported,
            ["user", 0],
            reported,
            ["user", 2]
        ])
    );
    let request = [words(&[0x4b0c8c0f, 0xf141b5e1, 7]), long(9)].concat();
    assert_eq!(result["requests"][SECRET], json!(vec![request; 6]));
}

#[test]
fn a_bot_invitation_report_leaves_details_that_changed_while_it_was_pending() {
    let result = run(
        json!({(SPAM): [{"bytes": words(&[TRUE]), "gated": true}]}),
        json!([
            ["user", [0, 8], true],
            ["cache", [0, 8], "user", {"flags": 2, "inviter": [0, 5]}],
            ["startBotReport", [0, 8]],
            ["sent", SPAM, 1],
            ["cache", [0, 8], "user", {"flags": 2}],
            ["open"],
            ["finishBotReport"],
            ["read", [0, 8]]
        ]),
    );
    assert_eq!(result["trace"], json!([[true], ["user", 2]]));
    let report = [words(&[0xcf1592db]), input(0xdde8a54c, 8)].concat();
    assert_eq!(result["requests"][SPAM], json!([report]));
}

#[test]
fn not_spam_clears_the_local_marks_and_refetches_the_user() {
    let result = run(
        json!({(NOT_SPAM): [bool_reply(TRUE), bool_reply(TRUE)]}),
        json!([
            ["user", [0, 9]],
            ["cache", [0, 9], "user", null],
            ["notSpam", [0, 9], 1],
            ["read", [0, 9]],
            ["cache", [0, 9], "user", {"flags": 642}],
            ["notSpam", [0, 9], 2],
            ["read", [0, 9]]
        ]),
    );
    assert_eq!(result["trace"], json!([["user", null], ["user", 2]]));
    let report = [words(&[0xcbc097bb]), input(0xdde8a54c, 9)].concat();
    assert_eq!(result["requests"][NOT_SPAM], json!([report, report]));
    let full = [words(&[0xb60f5918]), input(0xf21158c6, 9)].concat();
    assert_eq!(result["requests"][FULL], json!([full, full]));
}
