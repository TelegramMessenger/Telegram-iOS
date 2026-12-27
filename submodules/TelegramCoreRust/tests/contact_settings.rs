mod common;

use common::{batch, invoke};
use serde_json::json;

#[test]
fn server_permissions_have_distinct_storage_bits() {
    let inputs = [0, 1, 2, 4, 8, 16, 32, 128, 256, 2097152, 2097567, i32::MIN]
        .map(|flags| json!({"flags":flags}));
    let expected = [0, 2, 16, 8, 4, 32, 0, 128, 256, 512, 958, 0]
        .map(|flags| json!({"flags":flags,"channel":false}));
    assert_eq!(batch("contact-settings", &inputs), expected);
}

#[test]
fn request_broadcast_is_independent_of_chat_metadata() {
    let inputs = [512, 1536].map(|flags| json!({"flags":flags,"title":"News","date":0}));
    assert_eq!(
        batch("contact-settings", &inputs),
        [
            json!({"flags":0,"channel":false,"title":"News","date":0}),
            json!({"flags":0,"channel":true,"title":"News","date":0}),
        ]
    );
}

#[test]
fn managing_bot_permissions_require_a_bot_and_do_not_grant_contact_permissions() {
    let inputs = [8192, 10240, 12288, 14336]
        .map(|flags| json!({"flags":flags,"bot":"9007199254740993","url":"manage"}));
    let expected =
        [(false, false), (true, false), (false, true), (true, true)].map(|(paused, reply)| {
            json!({
                "flags": 0, "channel": false, "bot": "9007199254740993",
                "url": "manage", "paused": paused, "canReply": reply
            })
        });
    assert_eq!(batch("contact-settings", &inputs), expected);
    assert_eq!(
        invoke("contact-settings", json!({"flags":6144})),
        json!({"flags":0,"channel":false})
    );
}

#[test]
fn paid_messages_keep_whole_stars_and_separate_inviter_from_owner() {
    let input =
        json!({"flags":1589248,"stars":"9223372036854775807","inviter":"101","owner":"202"});
    assert_eq!(
        invoke("contact-settings", input),
        json!({"flags":0,"channel":false,"stars":"9223372036854775807","nanos":0,"inviter":"101","owner":"202"})
    );
}

#[test]
fn account_history_stays_distinct_from_the_spam_marker() {
    let input =
        json!({"flags":2588672,"month":"2023-07","country":"AE","nameDate":11,"photoDate":22});
    assert_eq!(
        invoke("contact-settings", input),
        json!({"flags":512,"channel":false,"month":"2023-07","country":"AE","nameDate":11,"photoDate":22})
    );
}

#[test]
fn default_settings_are_empty_and_combined_masks_require_every_flag() {
    let inputs = [0, 2, 10].map(|flags| json!({"flags":flags,"membership":[0,2,8,10,512]}));
    let expected = [
        [true, false, false, false, false],
        [true, true, false, false, false],
        [true, true, true, true, false],
    ]
    .map(|matches| json!({"empty":true,"reportedBefore":false,"matches":matches}));
    assert_eq!(batch("contact-settings", &inputs), expected);
}
