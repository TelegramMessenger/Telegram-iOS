use serde_json::{json, Value};

#[path = "codec_wire.rs"]
mod codec_wire;
use codec_wire::*;

const SUITE: &str = "linked-codec_reviews";

fn ask(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

#[test]
fn reviews_compare_every_field() {
    let bot = json!([5, "d", "p", 7]);
    let session = json!([5, "d", "p", 7]);
    let out = ask(json!({
        "bots": [bot, bot, [6, "d", "p", 7], [5, "e", "p", 7], [5, "d", "q", 7], [5, "d", "p", 8], [5, null, "p", 7]],
        "sessions": [session, session, [6, "d", "p", 7], [5, "e", "p", 7], [5, "d", "q", 7], [5, "d", "p", 8]]
    }));
    assert_eq!(
        out,
        json!([
            ["1100000", "1100000", "0010000", "0001000", "0000100", "0000010", "0000001"],
            ["110000", "110000", "001000", "000100", "000010", "000001"]
        ])
    );
}

fn entry_id(value: i64) -> String {
    hex_of(&value.to_le_bytes())
}

fn stored(bot: i64, rest: Rec) -> String {
    let mut record = vec![("botId", o("PeerId", vec![("iv", l(bot))]))];
    record.extend(rest);
    root("NewBotConnectionReview", record)
}

#[test]
fn bot_connection_reviews_are_listed_newest_first_and_skip_unreadable_entries() {
    let group_bot: i64 = (2 << 32) | 9;
    let junk = hex(&vec![("botId", i(1))]);
    let out = ask(json!({"steps": [
        ["add", [5, "Mac", "Dubai", 100]],
        ["add", [group_bot, null, null, null]],
        ["junk", entry_id(77), junk],
        ["list"],
        ["entries"],
        ["add", [5, "Phone", null, 101]],
        ["list"],
        ["remove", [group_bot, 1234]],
        ["list"],
        ["entries"]
    ]}));
    let first = stored(
        5,
        vec![
            ("device", s("Mac")),
            ("location", s("Dubai")),
            ("timestamp", i(100)),
        ],
    );
    let second = stored(group_bot, vec![]);
    let updated = stored(5, vec![("device", s("Phone")), ("timestamp", i(101))]);
    assert_eq!(
        out,
        json!([
            true,
            true,
            true,
            [[group_bot, null, null, null], [5, "Mac", "Dubai", 100]],
            [
                [entry_id(77), junk],
                [entry_id(group_bot), second],
                [entry_id(5), first]
            ],
            true,
            [[5, "Phone", null, 101], [group_bot, null, null, null]],
            true,
            [[5, "Phone", null, 101]],
            [[entry_id(5), updated], [entry_id(77), junk]]
        ])
    );
}

#[test]
fn bot_connection_reviews_keep_only_the_newest_two_hundred() {
    let out = ask(json!({"steps": [
        ["fill", [1, 201]],
        ["ends"],
        ["add", [2, null, null, null]],
        ["ends"],
        ["add", [202, null, null, null]],
        ["ends"]
    ]}));
    assert_eq!(
        out,
        json!([true, [200, 201, 2], true, [200, 2, 3], true, [200, 202, 4]])
    );
}

#[test]
fn session_reviews_are_removed_by_their_identifiers() {
    let out = ask(json!({"steps": [
        ["sessions"],
        ["sessionAdd", [41, "First", "North", 7200]],
        ["sessionAdd", [42, "Second", "South", 7201]],
        ["sessions"],
        ["sessionRemove", [41, 99]],
        ["sessions"]
    ]}));
    assert_eq!(
        out,
        json!([
            [],
            true,
            true,
            [[42, "Second", "South", 7201], [41, "First", "North", 7200]],
            true,
            [[42, "Second", "South", 7201]]
        ])
    );
}
