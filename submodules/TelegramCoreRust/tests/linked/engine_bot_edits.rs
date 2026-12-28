use serde_json::{json, Value};

const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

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

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn bot() -> Vec<u8> {
    [words(&[0xf21158c6]), long(5), long(1005)].concat()
}

fn bool_reply(value: u32) -> Value {
    json!({"bytes": words(&[value])})
}

fn failure() -> Value {
    json!({"error": "BOT_INVALID"})
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_bot_edits", &[input])[0].clone()
}

fn value_done() -> Value {
    json!(["value", "done"])
}

fn done() -> Value {
    json!(["done"])
}

fn generic() -> Value {
    json!(["error generic"])
}

fn set_info(flags: u32, value: &str) -> Vec<u8> {
    [words(&[0xb8dc973e, flags]), bot(), text(""), text(value)].concat()
}

#[test]
fn bot_edits_leave_local_values_alone_because_the_editable_details_are_not_persisted() {
    let replies = json!({"bots.setBotInfo": [
        bool_reply(TRUE), bool_reply(TRUE), bool_reply(TRUE),
        bool_reply(FALSE), failure(), failure(), failure()
    ]});
    let result = run(
        replies,
        json!([
            ["peer", [0, 5], "Old"],
            ["cache", [0, 5], {"about": "bio", "editable": ["Old", "bio", "text"], "botDescription": "text"}],
            ["read", [0, 5]],
            ["botName", [0, 5], "New"],
            ["botAbout", [0, 5], "bio2"],
            ["botDescription", [0, 5], "text2"],
            ["read", [0, 5]],
            ["botName", [0, 5], "no"],
            ["botName", [0, 5], "no"],
            ["botAbout", [0, 5], "no"],
            ["botDescription", [0, 5], "no"],
            ["read", [0, 5]],
            ["botName", [0, 9], "x"],
            ["botAbout", [0, 9], "x"],
            ["botDescription", [0, 9], "x"]
        ]),
    );
    let unchanged = json!(["Old", [null, "bio", "text", false]]);
    assert_eq!(
        result["trace"],
        json!([
            unchanged,
            value_done(),
            value_done(),
            value_done(),
            unchanged,
            value_done(),
            generic(),
            generic(),
            generic(),
            unchanged,
            generic(),
            generic(),
            generic()
        ])
    );
    assert_eq!(
        result["requests"]["bots.setBotInfo"],
        json!([
            set_info(12, "New"),
            set_info(5, "bio2"),
            set_info(6, "text2"),
            set_info(12, "no"),
            set_info(12, "no"),
            set_info(5, "no"),
            set_info(6, "no")
        ])
    );
}

#[test]
fn emoji_status_access_is_recorded_on_user_details_only() {
    let result = run(
        json!({"bots.toggleUserEmojiStatusPermission": [
            bool_reply(TRUE), bool_reply(TRUE), bool_reply(FALSE), failure(), bool_reply(TRUE), bool_reply(TRUE)
        ]}),
        json!([
            ["peer", [0, 5], "Bot"],
            ["emojiAccess", [0, 5], true],
            ["read", [0, 5]],
            ["emojiAccess", [0, 5], false],
            ["read", [0, 5]],
            ["emojiAccess", [0, 5], true],
            ["emojiAccess", [0, 5], true],
            ["cache", [0, 5], null],
            ["emojiAccess", [0, 5], true],
            ["read", [0, 5]],
            ["emojiAccess", [0, 9], true]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            done(),
            ["Bot", [null, null, null, true]],
            done(),
            ["Bot", [null, null, null, false]],
            generic(),
            generic(),
            done(),
            ["Bot", "group"],
            generic()
        ])
    );
    let toggle = |value| [words(&[0x6de6392]), bot(), words(&[value])].concat();
    assert_eq!(
        result["requests"]["bots.toggleUserEmojiStatusPermission"],
        json!([
            toggle(TRUE),
            toggle(FALSE),
            toggle(TRUE),
            toggle(TRUE),
            toggle(TRUE)
        ])
    );
}

#[test]
fn channel_usernames_are_reordered_locally_once_the_server_accepts() {
    let result = run(
        json!({"channels.reorderUsernames": [bool_reply(TRUE), bool_reply(FALSE)]}),
        json!([
            ["peer", [2, 82], "C"],
            ["reorder", [2, 82], ["b", "a"]],
            ["reorder", [2, 82], ["a", "b"]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([value_done(), ["b", "a"], value_done(), ["b", "a"]])
    );
    let request = |first, second| {
        [
            words(&[0xb45ced1d, 0xf35aec28]),
            long(82),
            long(2082),
            vector(&[text(first), text(second)]),
        ]
        .concat()
    };
    assert_eq!(
        result["requests"]["channels.reorderUsernames"],
        json!([request("b", "a"), request("a", "b")])
    );
}

#[test]
fn admined_channels_and_code_details_compare_by_every_field() {
    let result = run(
        json!({}),
        json!([
            [
                "sameChannels",
                [
                    [5, "a", 1],
                    [5, "a", 1],
                    [6, "a", 1],
                    [5, "a", 2],
                    [5, "a", null]
                ]
            ],
            [
                "sameCodes",
                [
                    ["sms", 5, "h", 30, 1],
                    ["sms", 5, "h", 30, 1],
                    ["call", 5, "h", 30, 1],
                    ["sms", 5, "i", 30, 1],
                    ["sms", 5, "h", null, 1],
                    ["sms", 5, "h", 30, null]
                ]
            ]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [true, true, false, false, false],
            [true, true, false, false, false, false]
        ])
    );
}

#[test]
fn a_forced_config_refresh_returns_the_stored_configuration() {
    let result = run(
        json!({"help.getAppConfig": [{"bytes": words(&[0x7cde641d])}]}),
        json!([["appConfig", "{\"k\":\"stored\"}", 9]]),
    );
    assert_eq!(result["trace"], json!([[[9, "stored"], "done"]]));
    assert_eq!(
        result["requests"]["help.getAppConfig"],
        json!([words(&[0x61e3f854, 0])])
    );
}
